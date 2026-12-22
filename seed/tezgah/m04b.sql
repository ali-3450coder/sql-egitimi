-- M04b tezgâhı — Planner seçimi / maliyet modeli
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m04b.sql   (tekrar çalıştırılabilir)
-- Modülün kendi deney tabloları (test_m04b.adres, test_m04b.buyuyen) §5'teki örneklerde kurulur;
-- bu betik yalnız boş şemayı hazırlar. Ölçüm tabloları test_perf'tedir.
DROP SCHEMA IF EXISTS test_m04b CASCADE;
CREATE SCHEMA test_m04b;

SET search_path = test_perf, egitim, public;  -- modül oturumu
