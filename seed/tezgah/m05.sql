-- M05 tezgâhı — Aggregate + GROUP BY
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql (+ §9 ölçümleri için seed/perf_harness.sql) yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m05.sql   (tekrar çalıştırılabilir)
-- Modülün kendi deney tabloları (test_m05.anket, test_m05.calisan) örneklerde kurulur;
-- bu betik yalnız boş şemayı hazırlar.
DROP SCHEMA IF EXISTS test_m05 CASCADE;
CREATE SCHEMA test_m05;

SET search_path = egitim, public;  -- modül oturumu
