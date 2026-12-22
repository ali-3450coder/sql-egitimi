-- CAPSTONE referans çözümü · 2/3 API (hd_api sözleşmesi, gereksinimler.md §6)
-- Önkoşul: 01_sema.sql
-- Çalıştır: psql -d hd_capstone -f CAPSTONE/cozum/02_api.sql

DROP SCHEMA IF EXISTS hd_api CASCADE;
CREATE SCHEMA hd_api;

-- Görünümler security_invoker: RLS çağıranın kimliğiyle uygulanır (sahibinin değil). ADR-004.
CREATE VIEW hd_api.v_ticket WITH (security_invoker = true) AS
SELECT t.id AS ticket_id, t.kiraci_id, t.acan_id, t.konu, t.oncelik, t.olusturma,
       CASE WHEN d.cozum IS NOT NULL THEN 'cozuldu' ELSE 'acik' END AS durum
FROM hd.ticket t JOIN hd.v_ticket_durum d ON d.ticket_id = t.id;

CREATE VIEW hd_api.v_ticket_arsiv WITH (security_invoker = true) AS
SELECT id AS ticket_id, kiraci_id, acan_id, konu, oncelik, olusturma, cozum, arsiv_zamani
FROM hd.ticket_arsiv;

-- SLA: aktif + arşiv. Yanıtsız/çözümsüzler için ihlal, sabit rapor anına göre değerlendirilir.
CREATE VIEW hd_api.v_sla WITH (security_invoker = true) AS
WITH r AS (SELECT deger::timestamptz AS rapor FROM hd.ayar WHERE ad = 'rapor_zamani'),
tum AS (
  SELECT t.id, t.kiraci_id, t.oncelik, t.olusturma, d.ilk_yanit, d.cozum
  FROM hd.ticket t JOIN hd.v_ticket_durum d ON d.ticket_id = t.id
  UNION ALL
  SELECT a.id, a.kiraci_id, a.oncelik, a.olusturma, a.ilk_yanit, a.cozum
  FROM hd.ticket_arsiv a
)
SELECT tum.id AS ticket_id, tum.kiraci_id, tum.oncelik,
       CASE WHEN tum.ilk_yanit IS NOT NULL THEN hd.mesai_dk(tum.olusturma, tum.ilk_yanit) END AS ilk_yanit_mesai_dk,
       CASE WHEN tum.cozum     IS NOT NULL THEN hd.mesai_dk(tum.olusturma, tum.cozum)     END AS cozum_mesai_dk,
       hd.mesai_dk(tum.olusturma, coalesce(tum.ilk_yanit, r.rapor)) > p.ilk_yanit_dk AS ilk_yanit_ihlal,
       hd.mesai_dk(tum.olusturma, coalesce(tum.cozum, r.rapor))     > p.cozum_dk     AS cozum_ihlal
FROM tum CROSS JOIN r
JOIN hd.sla_politika p ON p.kiraci_id = tum.kiraci_id AND p.oncelik = tum.oncelik;

-- Kiracı × öncelik ihlal özeti (raporlama örneği; sözleşme dışı ama kullanışlı)
CREATE VIEW hd_api.v_sla_ozet WITH (security_invoker = true) AS
SELECT kiraci_id, oncelik, count(*) AS ticket_sayisi,
       round(100.0 * avg(ilk_yanit_ihlal::int), 1) AS ilk_yanit_ihlal_yuzde,
       round(100.0 * avg(cozum_ihlal::int), 1)     AS cozum_ihlal_yuzde,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY ilk_yanit_mesai_dk) AS ilk_yanit_medyan_dk
FROM hd_api.v_sla
GROUP BY kiraci_id, oncelik;

-- Kontrol verisini hd_girdi'den aktarır. Tekrar çağrılabilir: önce her şeyi boşaltır.
CREATE FUNCTION hd_api.kontrol_verisini_yukle() RETURNS text
LANGUAGE plpgsql AS $$
BEGIN
  TRUNCATE hd.ticket_olay, hd.ticket, hd.ticket_arsiv, hd.sla_politika, hd.kullanici,
           hd.kiraci, hd.tatil, hd.ayar, hd.kvkk_islem;
  INSERT INTO hd.ayar SELECT ad, deger FROM hd_girdi.parametre;
  INSERT INTO hd.kiraci SELECT id, ad FROM hd_girdi.kiraci;
  -- Tek ifade: öz-referanslı (ve döngülü) FK, ifade sonunda denetlenir.
  INSERT INTO hd.kullanici (id, kiraci_id, ad, eposta, rol, yonetici_id)
  SELECT id, kiraci_id, ad, eposta, rol, yonetici_id FROM hd_girdi.kullanici;
  INSERT INTO hd.sla_politika SELECT kiraci_id, oncelik, ilk_yanit_dk, cozum_dk FROM hd_girdi.sla_politika;
  INSERT INTO hd.tatil SELECT tarih, ad FROM hd_girdi.tatil;
  INSERT INTO hd.ticket (id, kiraci_id, acan_id, konu, oncelik, olusturma)
  SELECT id, kiraci_id, acan_id, konu, oncelik, olusturma FROM hd_girdi.ticket;
  INSERT INTO hd.ticket_olay (id, kiraci_id, ticket_id, zaman, tur, yapan_id, deger)
  SELECT o.id, t.kiraci_id, o.ticket_id, o.zaman, o.tur, o.yapan_id, o.deger
  FROM hd_girdi.ticket_olay o JOIN hd_girdi.ticket t ON t.id = o.ticket_id;
  ANALYZE hd.ticket; ANALYZE hd.ticket_olay; ANALYZE hd.kullanici;
  RETURN format('yuklendi: %s ticket, %s olay',
                (SELECT count(*) FROM hd.ticket), (SELECT count(*) FROM hd.ticket_olay));
END $$;

-- Eskalasyon: doğrudan yönetici seviye 1. Yol dizisi döngüyü keser (202 -> 203 -> 202).
CREATE FUNCTION hd_api.eskalasyon_zinciri(p_kullanici bigint)
RETURNS TABLE (seviye int, kullanici_id bigint)
LANGUAGE sql STABLE AS $$
  WITH RECURSIVE z(sev, kid, yol) AS (
    SELECT 1, k.yonetici_id, ARRAY[k.id, k.yonetici_id]
    FROM hd.kullanici k
    WHERE k.id = p_kullanici AND k.yonetici_id IS NOT NULL
    UNION ALL
    SELECT z.sev + 1, k.yonetici_id, z.yol || k.yonetici_id
    FROM z JOIN hd.kullanici k ON k.id = z.kid
    WHERE k.yonetici_id IS NOT NULL AND k.yonetici_id <> ALL (z.yol)
  )
  SELECT sev, kid FROM z ORDER BY sev
$$;

-- KVKK: kişinin verisini tek belge olarak döndürür (aktif + arşiv ticket'lar ve kendi mesajları).
CREATE FUNCTION hd_api.musteri_disa_aktar(p_kullanici bigint) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE sonuc jsonb;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hd.kullanici WHERE id = p_kullanici) THEN
    RAISE EXCEPTION 'kullanici % yok', p_kullanici USING ERRCODE = 'no_data_found';
  END IF;
  SELECT jsonb_build_object(
    'kullanici', (SELECT jsonb_build_object('id', id, 'kiraci_id', kiraci_id, 'ad', ad, 'eposta', eposta, 'rol', rol)
                  FROM hd.kullanici WHERE id = p_kullanici),
    'ticketlar', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
               'ticket_id', t.id, 'konu', t.konu, 'oncelik', t.oncelik, 'olusturma', t.olusturma, 'arsivde', t.arsivde,
               'mesajlar', (SELECT coalesce(jsonb_agg(jsonb_build_object('zaman', o.zaman, 'metin', o.deger) ORDER BY o.zaman), '[]')
                            FROM hd.ticket_olay o
                            WHERE o.ticket_id = t.id AND o.tur = 'yanit' AND o.yapan_id = p_kullanici))
             ORDER BY t.id)
      FROM (SELECT id, konu, oncelik, olusturma, false AS arsivde FROM hd.ticket WHERE acan_id = p_kullanici
            UNION ALL
            SELECT id, konu, oncelik, olusturma, true FROM hd.ticket_arsiv WHERE acan_id = p_kullanici) t), '[]'::jsonb)
  ) INTO sonuc;
  INSERT INTO hd.kvkk_islem (kullanici_id, islem) VALUES (p_kullanici, 'disa_aktarim');
  RETURN sonuc;
END $$;

-- KVKK silme = anonimleştirme: ticket'lar ve SLA istatistiği kalır, kişiyi tanımlayan her şey gider.
CREATE FUNCTION hd_api.musteri_sil(p_kullanici bigint) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  UPDATE hd.kullanici
     SET ad = 'silinmis-kullanici-' || id, eposta = NULL, silindi_zaman = now()
   WHERE id = p_kullanici AND rol = 'musteri';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'musteri % yok ya da personel', p_kullanici USING ERRCODE = 'no_data_found';
  END IF;
  -- Serbest metin kişisel veri taşıyabilir (imza, telefon): kişinin yazdığı mesajların metni silinir.
  UPDATE hd.ticket_olay SET deger = '[kisisel veri silindi]'
   WHERE yapan_id = p_kullanici AND tur = 'yanit';
  INSERT INTO hd.kvkk_islem (kullanici_id, islem) VALUES (p_kullanici, 'silme');
END $$;

-- Arşivleme: p_once'den önce açılmış ve çözülmüş ticket'ları tek ifadede taşır. Taşınan sayıyı döndürür.
CREATE FUNCTION hd_api.arsivle(p_once timestamptz) RETURNS int
LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  WITH secilen AS (
    SELECT t.*, d.ilk_yanit, d.cozum
    FROM hd.ticket t JOIN hd.v_ticket_durum d ON d.ticket_id = t.id
    WHERE t.olusturma < p_once AND d.cozum IS NOT NULL
    FOR UPDATE OF t
  ), silinen AS (
    DELETE FROM hd.ticket t USING secilen s WHERE t.id = s.id RETURNING s.*
  )
  INSERT INTO hd.ticket_arsiv (id, kiraci_id, acan_id, konu, oncelik, olusturma, ilk_yanit, cozum)
  SELECT id, kiraci_id, acan_id, konu, oncelik, olusturma, ilk_yanit, cozum FROM silinen;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
