-- M08b tezgâhı — ER Tasarımı, 4NF/5NF, Migration
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü (Örnek 1 egitim kataloğunu okur).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m08b.sql   (tekrar çalıştırılabilir; test_m08b'yi sıfırlar)
-- Tabloların çoğu modül içinde kurulur; burada yalnız migration bölümünün (§5 C) 10 000 + 20 000 satırlık
-- başlangıç tabloları hazırlanır ki C bölümünü A/B'den bağımsız çalıştırabilesin.
DROP SCHEMA IF EXISTS test_m08b CASCADE;
CREATE SCHEMA test_m08b;

CREATE TABLE test_m08b.musteri (
  id    integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ad    varchar(50) NOT NULL,
  puan  integer
);
INSERT INTO test_m08b.musteri (ad, puan)
SELECT 'm' || g, g % 100 FROM generate_series(1, 10000) g;

CREATE TABLE test_m08b.siparis (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  musteri_id  integer
);
INSERT INTO test_m08b.siparis (musteri_id)
SELECT 1 + g % 10000 FROM generate_series(1, 20000) g;

ANALYZE test_m08b.musteri;
ANALYZE test_m08b.siparis;

SET search_path = test_m08b, egitim, public;  -- modül oturumu
