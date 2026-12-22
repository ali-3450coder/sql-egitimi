-- CAPSTONE referans çözümü · 1/3 Şema
-- UYARI: Bu bir REFERANS çözümdür. Kendi çözümünü bitirmeden açma; kabul testlerini geçen her tasarım geçerlidir.
-- Çalıştır: psql -d hd_capstone -f CAPSTONE/cozum/01_sema.sql   (tekrar çalıştırılabilir; hd ve hd_api'yi sıfırlar)
-- Sıra: kabul/kontrol_verisi.sql → cozum/01_sema.sql → 02_api.sql → 03_guvenlik.sql → kabul/kabul_testleri.sql

DROP SCHEMA IF EXISTS hd_api CASCADE;
DROP SCHEMA IF EXISTS hd CASCADE;
CREATE SCHEMA hd;

-- Sistem ayarları (rapor anı, saat dilimi, mesai). Tek satırlık "anahtar = değer" tablosu.
CREATE TABLE hd.ayar (
  ad    text PRIMARY KEY,
  deger text NOT NULL
);

CREATE TABLE hd.kiraci (
  id bigint PRIMARY KEY,
  ad text NOT NULL UNIQUE
);

-- (kiraci_id, id) benzersizliği: alt tablolar kiracıyı bileşik FK ile taşır → çapraz kiracı bağlantısı imkânsız.
CREATE TABLE hd.kullanici (
  id            bigint PRIMARY KEY,
  kiraci_id     bigint NOT NULL REFERENCES hd.kiraci (id),
  ad            text   NOT NULL,
  eposta        text,
  rol           text   NOT NULL CHECK (rol IN ('musteri', 'ajan', 'yonetici')),
  yonetici_id   bigint,
  silindi_zaman timestamptz,
  UNIQUE (kiraci_id, id),
  FOREIGN KEY (kiraci_id, yonetici_id) REFERENCES hd.kullanici (kiraci_id, id),
  CHECK (eposta IS NOT NULL OR silindi_zaman IS NOT NULL),          -- e-postasız kullanıcı yalnız silinmiş olabilir
  CHECK (yonetici_id IS NULL OR rol <> 'musteri')                   -- müşterinin eskalasyon zinciri olmaz
);
CREATE UNIQUE INDEX ux_kullanici_eposta ON hd.kullanici (lower(eposta)) WHERE eposta IS NOT NULL;

CREATE TABLE hd.sla_politika (
  kiraci_id    bigint NOT NULL REFERENCES hd.kiraci (id),
  oncelik      text   NOT NULL CHECK (oncelik IN ('P1', 'P2', 'P3')),
  ilk_yanit_dk int    NOT NULL CHECK (ilk_yanit_dk > 0),
  cozum_dk     int    NOT NULL,
  PRIMARY KEY (kiraci_id, oncelik),
  CHECK (cozum_dk >= ilk_yanit_dk)
);

CREATE TABLE hd.tatil (
  tarih date PRIMARY KEY,
  ad    text NOT NULL
);

-- Aktif ticket'lar. Durum ve SLA anları olay günlüğünden türetilir (ADR-002).
CREATE TABLE hd.ticket (
  id        bigint PRIMARY KEY,
  kiraci_id bigint NOT NULL,
  acan_id   bigint NOT NULL,
  konu      text   NOT NULL CHECK (length(konu) BETWEEN 1 AND 200),
  oncelik   text   NOT NULL,
  olusturma timestamptz NOT NULL,
  UNIQUE (kiraci_id, id),
  FOREIGN KEY (kiraci_id, acan_id)  REFERENCES hd.kullanici (kiraci_id, id),
  FOREIGN KEY (kiraci_id, oncelik)  REFERENCES hd.sla_politika (kiraci_id, oncelik)
);
CREATE INDEX ix_ticket_kiraci_olusturma ON hd.ticket (kiraci_id, olusturma);
CREATE INDEX ix_ticket_acan ON hd.ticket (acan_id);

-- Arşiv: çözülmüş eski ticket'lar; SLA sonuçları taşıma anında dondurulur.
CREATE TABLE hd.ticket_arsiv (
  id            bigint PRIMARY KEY,
  kiraci_id     bigint NOT NULL REFERENCES hd.kiraci (id),
  acan_id       bigint NOT NULL,
  konu          text   NOT NULL,
  oncelik       text   NOT NULL,
  olusturma     timestamptz NOT NULL,
  ilk_yanit     timestamptz,
  cozum         timestamptz NOT NULL,
  arsiv_zamani  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_ticket_arsiv_acan ON hd.ticket_arsiv (acan_id);

-- Olay günlüğü: yalnız eklenir, aylık bölümlenir (ADR-003). Bölüm anahtarı PK'da olmak zorunda.
CREATE TABLE hd.ticket_olay (
  id        bigint NOT NULL,
  kiraci_id bigint NOT NULL,
  ticket_id bigint NOT NULL,
  zaman     timestamptz NOT NULL,
  tur       text   NOT NULL CHECK (tur IN ('yanit', 'durum', 'atama')),
  yapan_id  bigint NOT NULL,
  deger     text,
  PRIMARY KEY (id, zaman),
  CHECK (tur <> 'durum' OR deger IN ('cozuldu', 'yeniden_acildi'))
) PARTITION BY RANGE (zaman);
CREATE TABLE hd.ticket_olay_2026_02 PARTITION OF hd.ticket_olay FOR VALUES FROM ('2026-02-01 00:00+03') TO ('2026-03-01 00:00+03');
CREATE TABLE hd.ticket_olay_2026_03 PARTITION OF hd.ticket_olay FOR VALUES FROM ('2026-03-01 00:00+03') TO ('2026-04-01 00:00+03');
CREATE TABLE hd.ticket_olay_varsayilan PARTITION OF hd.ticket_olay DEFAULT;
CREATE INDEX ix_olay_ticket ON hd.ticket_olay (ticket_id, tur, zaman);
CREATE INDEX ix_olay_yapan ON hd.ticket_olay (yapan_id);

-- KVKK işlem kaydı: kişisel veri içermez (yalnız kimlik numarası ve işlem).
CREATE TABLE hd.kvkk_islem (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kullanici_id bigint NOT NULL,
  islem        text   NOT NULL CHECK (islem IN ('disa_aktarim', 'silme')),
  zaman        timestamptz NOT NULL DEFAULT now()
);

-- Mesai dakikası: [a, b) aralığının hafta içi, tatil dışı, yerel 09:00–18:00'e düşen dakikaları.
-- Gün gün kesişim hesabı (dakika dakika saymaz; kabul testi kaba kuvvetle doğrular).
CREATE FUNCTION hd.mesai_dk(a timestamptz, b timestamptz) RETURNS int
LANGUAGE sql STABLE AS $$
  WITH ay AS (
    SELECT max(deger) FILTER (WHERE ad = 'saat_dilimi')       AS tz,
           max(deger) FILTER (WHERE ad = 'mesai_basla')::time AS bas,
           max(deger) FILTER (WHERE ad = 'mesai_bitis')::time AS bit
    FROM hd.ayar
  )
  SELECT coalesce(sum(greatest(0, extract(epoch FROM least(b, (g.gun + ay.bit) AT TIME ZONE ay.tz)
                                                 - greatest(a, (g.gun + ay.bas) AT TIME ZONE ay.tz)) / 60)), 0)::int
  FROM ay,
       -- timestamp (saat dilimsiz) üret: date argümanlı generate_series timestamptz döndürür ve oturumun
       -- saat dilimine kayar — gün sınırları yanlış olur (ADR-005).
       generate_series((a AT TIME ZONE ay.tz)::date::timestamp, (b AT TIME ZONE ay.tz)::date::timestamp,
                       interval '1 day') AS g(gun)
  WHERE b > a
    AND extract(isodow FROM g.gun) BETWEEN 1 AND 5
    AND g.gun::date NOT IN (SELECT tarih FROM hd.tatil)
$$;

-- Ticket başına türetilmiş durum ve SLA anları (aktif ticket'lar için).
CREATE VIEW hd.v_ticket_durum WITH (security_invoker = true) AS
SELECT t.id AS ticket_id,
       (SELECT min(o.zaman)
          FROM hd.ticket_olay o JOIN hd.kullanici k ON k.id = o.yapan_id
         WHERE o.ticket_id = t.id AND o.tur = 'yanit' AND k.rol <> 'musteri') AS ilk_yanit,
       sd.cozum
FROM hd.ticket t
LEFT JOIN LATERAL (
  SELECT CASE WHEN o.deger = 'cozuldu' THEN o.zaman END AS cozum
  FROM hd.ticket_olay o
  WHERE o.ticket_id = t.id AND o.tur = 'durum'
  ORDER BY o.zaman DESC, o.id DESC
  LIMIT 1
) sd ON true;
