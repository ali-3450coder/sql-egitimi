-- M07 tezgâhı — CTE
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m07.sql   (tekrar çalıştırılabilir)
DROP SCHEMA IF EXISTS test_m07 CASCADE;
CREATE SCHEMA test_m07;

-- Örnek 7: writable CTE (sil ve arşivle)
CREATE TABLE test_m07.aktif (id INT PRIMARY KEY, ad TEXT);
CREATE TABLE test_m07.arsiv (id INT PRIMARY KEY, ad TEXT);
INSERT INTO test_m07.aktif VALUES (1,'kayit-1'),(2,'kayit-2'),(3,'kayit-3');

-- Örnek 8-10: çevrimli graf (veriyi örnekteki INSERT ekler)
CREATE TABLE test_m07.dugum (id INT PRIMARY KEY, ust_id INT);

-- §9.1: 10 000 düğümlü tek zincir, ust_id index'li
CREATE TABLE test_m07.zincir (id INT PRIMARY KEY, ust_id INT);
INSERT INTO test_m07.zincir SELECT g, CASE WHEN g = 1 THEN NULL ELSE g - 1 END FROM generate_series(1, 10000) g;
CREATE INDEX zincir_ust_idx ON test_m07.zincir (ust_id);
ANALYZE test_m07.zincir;
