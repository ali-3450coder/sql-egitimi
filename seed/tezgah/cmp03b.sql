-- CMP-03b tezgâhı — Index'in ikinci yüzü (PostgreSQL tarafı)
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/cmp03b.sql   (tekrar çalıştırılabilir; ~1M satır)
-- Veri formülle üretilir (random() yok); MySQL tarafında aynı formül kullanılır.
-- Not: siparis/musteri formülü cmp03a.sql ile aynıdır (yeniden kurulmuş; toplam metinden ~%0.0003 farklı).
DROP SCHEMA IF EXISTS test_cmp03b CASCADE;
CREATE SCHEMA test_cmp03b;

-- Elle doğrulanabilir: 5 depo × 4 satır; depo toplamları 340/380/420/460/500
CREATE TABLE test_cmp03b.stok (id int PRIMARY KEY, urun text NOT NULL, depo int NOT NULL, adet int NOT NULL);
INSERT INTO test_cmp03b.stok
SELECT g, 'urun_' || g, 1 + (g - 1) / 4, 70 + 10 * ((g - 1) / 4) + 10 * ((g - 1) % 4)
FROM generate_series(1, 20) g;

CREATE TABLE test_cmp03b.musteri (id int PRIMARY KEY, ad text NOT NULL, sehir_id int NOT NULL);
INSERT INTO test_cmp03b.musteri SELECT g, 'musteri_' || g, g % 1000 FROM generate_series(1, 200000) g;

CREATE TABLE test_cmp03b.siparis (id int PRIMARY KEY, musteri_id int NOT NULL, tutar numeric(10,2) NOT NULL, tarih date NOT NULL);
INSERT INTO test_cmp03b.siparis
SELECT g, 1 + (g % 200000), 10 + ((g::bigint * 7919) % 112888) / 100.0, DATE '2024-01-01' + (g % 730)
FROM generate_series(1, 1000000) g;

CREATE TABLE test_cmp03b.gun (tarih date PRIMARY KEY);
INSERT INTO test_cmp03b.gun SELECT DATE '2024-01-01' + g FROM generate_series(0, 729) g;
VACUUM ANALYZE test_cmp03b.stok; VACUUM ANALYZE test_cmp03b.musteri;
VACUUM ANALYZE test_cmp03b.siparis; VACUUM ANALYZE test_cmp03b.gun;

SET search_path = test_cmp03b, egitim, public;  -- modül oturumu
