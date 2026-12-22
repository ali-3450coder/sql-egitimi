-- M06a tezgâhı — Subquery / EXISTS
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m06a.sql   (tekrar çalıştırılabilir)
DROP SCHEMA IF EXISTS test_m06 CASCADE;
CREATE SCHEMA test_m06;

-- Örnek 8 ölçek merdiveni: ilk N müşteri (hepsinin siparişi var → NOT IN sonucu 0)
CREATE TABLE test_m06.m_2000 AS SELECT id FROM test_perf.musteri WHERE id <= 2000;
CREATE TABLE test_m06.m_4000 AS SELECT id FROM test_perf.musteri WHERE id <= 4000;
CREATE TABLE test_m06.m_8000 AS SELECT id FROM test_perf.musteri WHERE id <= 8000;

-- §9.1 Hipotez 1: her iki tarafı NOT NULL olan kopyalar
CREATE TABLE test_m06.m_nn (id INT NOT NULL);
INSERT INTO test_m06.m_nn SELECT id FROM test_m06.m_2000;
CREATE TABLE test_m06.siparis_nn (musteri_id INT NOT NULL);
INSERT INTO test_m06.siparis_nn SELECT musteri_id FROM test_perf.siparis;

ANALYZE test_m06.m_2000; ANALYZE test_m06.m_4000; ANALYZE test_m06.m_8000;
ANALYZE test_m06.m_nn;   ANALYZE test_m06.siparis_nn;
