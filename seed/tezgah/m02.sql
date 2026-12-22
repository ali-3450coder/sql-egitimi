-- M02 tezgâhı — SELECT Temelleri
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- §9'daki OFFSET/keyset ölçümü ayrıca seed/perf_harness.sql ister.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m02.sql   (tekrar çalıştırılabilir)
DROP SCHEMA IF EXISTS test_m02 CASCADE;
CREATE SCHEMA test_m02;

-- Örnek 12 (LIMIT determinizmi): siparisler'in birebir kopyası
CREATE TABLE test_m02.sip AS SELECT * FROM egitim.siparisler ORDER BY id;
ANALYZE test_m02.sip;

-- §10 Desen 3: ifade index'i için 200 000 satırlık ürün tablosu
DROP SCHEMA IF EXISTS test_m02_idx CASCADE;
CREATE SCHEMA test_m02_idx;
CREATE TABLE test_m02_idx.urun (id INT PRIMARY KEY, ad TEXT NOT NULL);
INSERT INTO test_m02_idx.urun SELECT g, 'Urun_' || g FROM generate_series(1, 200000) g;
ANALYZE test_m02_idx.urun;
