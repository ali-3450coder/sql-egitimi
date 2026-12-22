-- CAPSTONE — Helpdesk SaaS v2 · Kabul testleri
-- Önkoşul: kontrol_verisi.sql yüklü + senin çözümün kurulu (hd_api sözleşmesi, gereksinimler.md §6).
-- Çalıştır (süper kullanıcı ya da BYPASSRLS yetkili sahip rolüyle):
--   psql -d hd_capstone -f CAPSTONE/kabul/kabul_testleri.sql
-- Sonuç: en altta T01–T12 için GECTI / KALDI tablosu. "calismadi" = test ifadesi hata verdi
-- (genellikle sözleşmedeki bir nesne eksik ya da imzası farklı); psql çıktısındaki ERROR satırına bak.
--
-- Testler beklenen değerleri hd_girdi'den KENDİLERİ hesaplar (ör. mesai dakikası dakika dakika sayılır).
-- Senin şemanın iç yapısına bakılmaz; yalnız hd_api sözleşmesi kullanılır. T10 ve T11 veriyi değiştirir:
-- testleri tekrar koşmadan önce SELECT hd_api.kontrol_verisini_yukle(); yeterlidir (T02 bunu zaten yapar).

RESET ROLE;
DROP SCHEMA IF EXISTS hd_kabul CASCADE;
CREATE SCHEMA hd_kabul;
CREATE TABLE hd_kabul.sonuc (no text PRIMARY KEY, ad text NOT NULL, gecti boolean NOT NULL, ayrinti text);

-- Referans hesaplar (kaba kuvvet: bilerek yavaş ve basit)
CREATE FUNCTION hd_kabul.mesai_dk(a timestamptz, b timestamptz) RETURNS int
LANGUAGE sql STABLE AS $$
  SELECT count(*)::int
  FROM generate_series(a, b - interval '1 minute', interval '1 minute') m
  WHERE b > a
    AND extract(isodow FROM m AT TIME ZONE 'Europe/Istanbul') BETWEEN 1 AND 5
    AND (m AT TIME ZONE 'Europe/Istanbul')::time >= time '09:00'
    AND (m AT TIME ZONE 'Europe/Istanbul')::time <  time '18:00'
    AND (m AT TIME ZONE 'Europe/Istanbul')::date NOT IN (SELECT tarih FROM hd_girdi.tatil)
$$;

CREATE VIEW hd_kabul.beklenen_sla AS
WITH p AS (SELECT deger::timestamptz AS rapor FROM hd_girdi.parametre WHERE ad = 'rapor_zamani'),
ilk AS (
  SELECT o.ticket_id, min(o.zaman) AS zaman
  FROM hd_girdi.ticket_olay o JOIN hd_girdi.kullanici k ON k.id = o.yapan_id
  WHERE o.tur = 'yanit' AND k.rol <> 'musteri'
  GROUP BY o.ticket_id
),
son_durum AS (
  SELECT DISTINCT ON (ticket_id) ticket_id, deger, zaman
  FROM hd_girdi.ticket_olay WHERE tur = 'durum'
  ORDER BY ticket_id, zaman DESC
),
t AS (
  SELECT t.id, t.kiraci_id, t.oncelik, t.olusturma, i.zaman AS ilk_yanit,
         CASE WHEN s.deger = 'cozuldu' THEN s.zaman END AS cozum
  FROM hd_girdi.ticket t
  LEFT JOIN ilk i ON i.ticket_id = t.id
  LEFT JOIN son_durum s ON s.ticket_id = t.id
)
SELECT t.id AS ticket_id, t.kiraci_id, t.oncelik,
       CASE WHEN t.cozum IS NOT NULL THEN 'cozuldu' ELSE 'acik' END AS durum,
       CASE WHEN t.ilk_yanit IS NOT NULL THEN hd_kabul.mesai_dk(t.olusturma, t.ilk_yanit) END AS ilk_yanit_mesai_dk,
       CASE WHEN t.cozum     IS NOT NULL THEN hd_kabul.mesai_dk(t.olusturma, t.cozum)     END AS cozum_mesai_dk,
       hd_kabul.mesai_dk(t.olusturma, coalesce(t.ilk_yanit, p.rapor)) > s.ilk_yanit_dk AS ilk_yanit_ihlal,
       hd_kabul.mesai_dk(t.olusturma, coalesce(t.cozum, p.rapor))     > s.cozum_dk     AS cozum_ihlal
FROM t CROSS JOIN p
JOIN hd_girdi.sla_politika s ON s.kiraci_id = t.kiraci_id AND s.oncelik = t.oncelik;

CREATE TABLE hd_kabul.beklenen_sla_sabit AS SELECT * FROM hd_kabul.beklenen_sla;

-- [T01] Sözleşme nesneleri mevcut
INSERT INTO hd_kabul.sonuc
SELECT 'T01', 'Sözleşme nesneleri mevcut', count(*) FILTER (WHERE NOT var) = 0,
       nullif(string_agg(ad, ', ') FILTER (WHERE NOT var), '')
FROM (VALUES
  ('hd_api.v_ticket',        to_regclass('hd_api.v_ticket') IS NOT NULL),
  ('hd_api.v_ticket_arsiv',  to_regclass('hd_api.v_ticket_arsiv') IS NOT NULL),
  ('hd_api.v_sla',           to_regclass('hd_api.v_sla') IS NOT NULL),
  ('kontrol_verisini_yukle()', to_regprocedure('hd_api.kontrol_verisini_yukle()') IS NOT NULL),
  ('eskalasyon_zinciri(bigint)', to_regprocedure('hd_api.eskalasyon_zinciri(bigint)') IS NOT NULL),
  ('musteri_disa_aktar(bigint)', to_regprocedure('hd_api.musteri_disa_aktar(bigint)') IS NOT NULL),
  ('musteri_sil(bigint)',        to_regprocedure('hd_api.musteri_sil(bigint)') IS NOT NULL),
  ('arsivle(timestamptz)',       to_regprocedure('hd_api.arsivle(timestamptz)') IS NOT NULL),
  ('rol hd_uygulama',            EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'hd_uygulama'))
) AS s(ad, var);

-- [T02] Yükleme tekrar çalıştırılabilir (iki kez çağrı, aynı sonuç)
SELECT hd_api.kontrol_verisini_yukle();
SELECT hd_api.kontrol_verisini_yukle();
INSERT INTO hd_kabul.sonuc
SELECT 'T02', 'Yükleme idempotent (2 çağrı → 30 ticket)',
       (SELECT count(*) FROM hd_api.v_ticket) = 30 AND (SELECT count(*) FROM hd_api.v_ticket_arsiv) = 0,
       'v_ticket=' || (SELECT count(*) FROM hd_api.v_ticket) || ', v_ticket_arsiv=' || (SELECT count(*) FROM hd_api.v_ticket_arsiv);

-- [T03] Ticket durumu (son durum olayı; yeniden açılanlar dahil)
INSERT INTO hd_kabul.sonuc
WITH s AS (SELECT ticket_id::bigint, kiraci_id::bigint, oncelik::text, durum::text FROM hd_api.v_ticket),
     b AS (SELECT ticket_id::bigint, kiraci_id::bigint, oncelik, durum FROM hd_kabul.beklenen_sla_sabit),
     f AS ((SELECT * FROM s EXCEPT SELECT * FROM b) UNION ALL (SELECT * FROM b EXCEPT SELECT * FROM s))
SELECT 'T03', 'v_ticket durumları', count(*) = 0, 'fark satırı=' || count(*) FROM f;

-- [T04] İlk yanıt mesai dakikası (yalnız personel yanıtı; atama ve müşteri mesajı sayılmaz)
INSERT INTO hd_kabul.sonuc
WITH s AS (SELECT ticket_id::bigint, ilk_yanit_mesai_dk::int AS dk FROM hd_api.v_sla),
     b AS (SELECT ticket_id::bigint, ilk_yanit_mesai_dk::int AS dk FROM hd_kabul.beklenen_sla_sabit),
     f AS ((SELECT * FROM s EXCEPT SELECT * FROM b) UNION ALL (SELECT * FROM b EXCEPT SELECT * FROM s))
SELECT 'T04', 'İlk yanıt mesai dakikası', count(*) = 0,
       'fark satırı=' || count(*) || coalesce(' örn. ticket ' || min(ticket_id), '') FROM f;

-- [T05] Çözüm mesai dakikası (tatil ve hafta sonu hariç)
INSERT INTO hd_kabul.sonuc
WITH s AS (SELECT ticket_id::bigint, cozum_mesai_dk::int AS dk FROM hd_api.v_sla),
     b AS (SELECT ticket_id::bigint, cozum_mesai_dk::int AS dk FROM hd_kabul.beklenen_sla_sabit),
     f AS ((SELECT * FROM s EXCEPT SELECT * FROM b) UNION ALL (SELECT * FROM b EXCEPT SELECT * FROM s))
SELECT 'T05', 'Çözüm mesai dakikası', count(*) = 0,
       'fark satırı=' || count(*) || coalesce(' örn. ticket ' || min(ticket_id), '') FROM f;

-- [T06] SLA ihlal bayrakları (yanıtsız/çözümsüzler rapor_zamani'na göre)
INSERT INTO hd_kabul.sonuc
WITH s AS (SELECT ticket_id::bigint, ilk_yanit_ihlal, cozum_ihlal FROM hd_api.v_sla),
     b AS (SELECT ticket_id::bigint, ilk_yanit_ihlal, cozum_ihlal FROM hd_kabul.beklenen_sla_sabit),
     f AS ((SELECT * FROM s EXCEPT SELECT * FROM b) UNION ALL (SELECT * FROM b EXCEPT SELECT * FROM s))
SELECT 'T06', 'SLA ihlal bayrakları', count(*) = 0, 'fark satırı=' || count(*) FROM f;

-- [T07] Eskalasyon zinciri (doğrudan yönetici seviye 1; döngüde durur; zirvede boş)
INSERT INTO hd_kabul.sonuc
WITH s AS (
  SELECT 101 AS bas, seviye::int, kullanici_id::bigint FROM hd_api.eskalasyon_zinciri(101)
  UNION ALL SELECT 201, seviye::int, kullanici_id::bigint FROM hd_api.eskalasyon_zinciri(201)
  UNION ALL SELECT 104, seviye::int, kullanici_id::bigint FROM hd_api.eskalasyon_zinciri(104)
), b(bas, seviye, kullanici_id) AS (VALUES (101, 1, 103::bigint), (101, 2, 104), (201, 1, 202), (201, 2, 203)),
f AS ((SELECT * FROM s EXCEPT ALL SELECT * FROM b) UNION ALL (SELECT * FROM b EXCEPT ALL SELECT * FROM s))
SELECT 'T07', 'Eskalasyon zinciri (döngü korumalı)', count(*) = 0, 'fark satırı=' || count(*) FROM f;

-- [T08] Kiracı izolasyonu: uygulama rolüyle, app.kiraci ayarına göre
SET ROLE hd_uygulama;
SELECT set_config('app.kiraci', '1', false);
CREATE TEMP TABLE t08 AS
SELECT 1 AS adim, count(*) AS n, count(*) FILTER (WHERE kiraci_id::int <> 1) AS yabanci FROM hd_api.v_ticket
UNION ALL SELECT 2, count(*), count(*) FILTER (WHERE kiraci_id::int <> 1) FROM hd_api.v_sla;
SELECT set_config('app.kiraci', '2', false);
INSERT INTO t08 SELECT 3, count(*), count(*) FILTER (WHERE kiraci_id::int <> 2) FROM hd_api.v_ticket;
SELECT set_config('app.kiraci', '', false);
INSERT INTO t08 SELECT 4, count(*), 0 FROM hd_api.v_ticket;
RESET ROLE;
INSERT INTO hd_kabul.sonuc
SELECT 'T08', 'Kiracı izolasyonu (RLS, fail-closed)',
       bool_and(CASE adim WHEN 4 THEN n = 0 ELSE n = 15 AND yabanci = 0 END) AND count(*) = 4,
       string_agg(adim || ':' || n || '/' || yabanci, ' ' ORDER BY adim) FROM t08;
DROP TABLE IF EXISTS t08;

-- [T09] KVKK dışa aktarım: kullanıcının tüm ticket'ları
INSERT INTO hd_kabul.sonuc
WITH j AS (SELECT hd_api.musteri_disa_aktar(211) AS d),
s AS (SELECT (e->>'ticket_id')::bigint AS id FROM j, jsonb_array_elements(j.d->'ticketlar') e),
b AS (SELECT id::bigint FROM hd_girdi.ticket WHERE acan_id = 211),
f AS ((SELECT * FROM s EXCEPT SELECT * FROM b) UNION ALL (SELECT * FROM b EXCEPT SELECT * FROM s))
SELECT 'T09', 'KVKK dışa aktarım (ticketlar[].ticket_id)', count(*) = 0
       AND (SELECT d->'kullanici'->>'eposta' FROM j) = 'nil.aksoy@musteri.example.org',
       'fark satırı=' || count(*) FROM f;

-- [T10] KVKK silme: kişisel veri hiçbir tabloda kalmaz, istatistik korunur
SELECT hd_api.musteri_sil(211);
CREATE TEMP TABLE t10 (tablo text, n bigint);
DO $$
DECLARE r record; n bigint;
BEGIN
  -- Tüm sıradan ve bölümlenmiş tablolar (bölümler üst tablo üzerinden taranır; iki kez sayılmaz)
  FOR r IN SELECT n.nspname AS schemaname, c.relname AS tablename
           FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition
             AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'hd_girdi', 'hd_kabul')
             AND n.nspname NOT LIKE 'pg_temp%' AND n.nspname NOT LIKE 'pg_toast%'
  LOOP
    EXECUTE format('SELECT count(*) FROM %I.%I x WHERE x::text ILIKE %L OR x::text ILIKE %L',
                   r.schemaname, r.tablename, '%nil.aksoy@musteri%', '%Nil Aksoy%') INTO n;
    IF n > 0 THEN INSERT INTO t10 VALUES (r.schemaname || '.' || r.tablename, n); END IF;
  END LOOP;
END $$;
INSERT INTO hd_kabul.sonuc
SELECT 'T10', 'KVKK silme (iz yok, SLA satırları korunur)',
       NOT EXISTS (SELECT 1 FROM t10) AND (SELECT count(*) FROM hd_api.v_sla) = 30,
       coalesce('kalan iz: ' || (SELECT string_agg(tablo || '=' || n, ', ') FROM t10), 'iz yok')
       || ', v_sla=' || (SELECT count(*) FROM hd_api.v_sla);
DROP TABLE IF EXISTS t10;

-- [T11] Arşivleme: verilen andan önce açılmış ve ÇÖZÜLMÜŞ ticket'lar arşive taşınır
CREATE TEMP TABLE t11 AS SELECT hd_api.arsivle('2026-03-02 00:00:00+03') AS donen;
INSERT INTO hd_kabul.sonuc
WITH b AS (SELECT b.ticket_id FROM hd_kabul.beklenen_sla_sabit b JOIN hd_girdi.ticket t ON t.id = b.ticket_id
           WHERE t.olusturma < '2026-03-02 00:00:00+03' AND b.durum = 'cozuldu'),
     a AS (SELECT ticket_id::bigint FROM hd_api.v_ticket_arsiv)
SELECT 'T11', 'Arşivleme (sayı + doğru ticketlar)',
       (SELECT donen FROM t11) = (SELECT count(*) FROM b)
       AND (SELECT count(*) FROM hd_api.v_ticket) = 30 - (SELECT count(*) FROM b)
       AND NOT EXISTS ((SELECT ticket_id::bigint FROM b EXCEPT SELECT * FROM a) UNION ALL (SELECT * FROM a EXCEPT SELECT ticket_id::bigint FROM b)),
       'beklenen=' || (SELECT count(*) FROM b) || ', donen=' || (SELECT donen FROM t11)
       || ', v_ticket=' || (SELECT count(*) FROM hd_api.v_ticket);
DROP TABLE IF EXISTS t11;

-- [T12] En az bir bölümlenmiş tablo (arşiv/olay verisi için)
INSERT INTO hd_kabul.sonuc
SELECT 'T12', 'Bölümlenmiş tablo var', count(*) > 0, coalesce(string_agg(c.oid::regclass::text, ', '), 'yok')
FROM pg_partitioned_table p JOIN pg_class c ON c.oid = p.partrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname NOT IN ('hd_girdi', 'hd_kabul');

-- ── ÖZET ────────────────────────────────────────────────────────────────
SELECT b.no, coalesce(s.ad, '(test çalışmadı)') AS test,
       CASE WHEN s.gecti THEN 'GECTI' ELSE 'KALDI' END AS sonuc,
       CASE WHEN s.no IS NULL THEN 'calismadi — psql çıktısındaki ERROR satırına bak' ELSE coalesce(s.ayrinti, '') END AS ayrinti
FROM (SELECT 'T' || lpad(g::text, 2, '0') AS no FROM generate_series(1, 12) g) b
LEFT JOIN hd_kabul.sonuc s USING (no)
ORDER BY b.no;
