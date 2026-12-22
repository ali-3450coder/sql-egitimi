-- M09b tezgâhı — UPSERT, MERGE, JSON
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü (Örnek 14 egitim.urunler'i okur).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m09b.sql   (tekrar çalıştırılabilir; test_m09b'yi sıfırlar)
-- Örnekler sırayla çalıştırılmak üzere yazıldı: stok tablosunun durumu bir örnekten diğerine taşınır.
DROP SCHEMA IF EXISTS test_m09b CASCADE;
CREATE SCHEMA test_m09b;

-- §5 A–B: stok ve dış sistemden gelen değişiklik listeleri
CREATE TABLE test_m09b.stok (
  sku          text PRIMARY KEY,
  ad           text NOT NULL,
  adet         integer NOT NULL CHECK (adet >= 0),
  guncellendi  timestamptz NOT NULL DEFAULT '2026-01-01'
);
INSERT INTO test_m09b.stok VALUES
  ('A1', 'Kalem',  10, '2026-01-01'),
  ('B2', 'Defter',  5, '2026-01-01'),
  ('C3', 'Silgi',   0, '2026-01-01');

CREATE TABLE test_m09b.gelen (sku text, ad text, adet integer, sil boolean NOT NULL DEFAULT false);
INSERT INTO test_m09b.gelen VALUES ('A1', 'Kalem', 7, false), ('B2', 'Defter', 0, true), ('D4', 'Cetvel', 12, false);

CREATE TABLE test_m09b.tam_liste (sku text, ad text, adet integer);
INSERT INTO test_m09b.tam_liste VALUES ('A1', 'Kalem', 9), ('D4', 'Cetvel', 12), ('G7', 'Makas', 3);

-- §5 C Örnek 16: 200 000 olay (jsonb), index yok
CREATE TABLE test_m09b.olay AS
SELECT g AS id,
       jsonb_build_object('tur', (ARRAY['tik', 'satin', 'iade'])[1 + g % 3],
                          'musteri', g % 5000,
                          'tutar', g % 900) AS veri
FROM generate_series(1, 200000) g;
ANALYZE test_m09b.olay;

SET search_path = test_m09b, egitim, public;  -- modül oturumu
