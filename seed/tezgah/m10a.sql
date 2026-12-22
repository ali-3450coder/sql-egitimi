-- M10a tezgâhı — B-tree ve index seçim stratejisi
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü.
--          §5 Örnek 1 ve §9.5 için superuser + postgresql-contrib (pageinspect, pgstattuple).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m10a.sql   (tekrar çalıştırılabilir; ~2M satır kopyalar)
-- test_m10       : §5-§10 deneyleri (test_perf'in index'siz kopyası; index'leri örnekler kurar)
-- test_m10_proje : §11 mini proje (1 000 002 satır, 5 durum; yalnız PRIMARY KEY)
CREATE EXTENSION IF NOT EXISTS pageinspect;
CREATE EXTENSION IF NOT EXISTS pgstattuple;
DROP SCHEMA IF EXISTS test_m10 CASCADE;
DROP SCHEMA IF EXISTS test_m10_proje CASCADE;
CREATE SCHEMA test_m10;
CREATE SCHEMA test_m10_proje;

CREATE TABLE test_m10.musteri AS SELECT * FROM test_perf.musteri;
ALTER TABLE test_m10.musteri ADD PRIMARY KEY (id);
CREATE TABLE test_m10.siparis AS SELECT * FROM test_perf.siparis;
VACUUM ANALYZE test_m10.musteri;
VACUUM ANALYZE test_m10.siparis;

CREATE TABLE test_m10_proje.siparis (id int PRIMARY KEY, musteri_id int NOT NULL, tutar numeric(10,2) NOT NULL,
                                     tarih date NOT NULL, durum text NOT NULL);
INSERT INTO test_m10_proje.siparis
SELECT g, 1 + (g % 200000), ((g::bigint * 7919) % 100000)::numeric / 100, DATE '2024-01-01' + (g % 730),
       (ARRAY['beklemede','iptal','kargolandi','odendi','teslim_edildi'])[(g + 2) % 5 + 1]
FROM generate_series(1, 1000002) g;
VACUUM ANALYZE test_m10_proje.siparis;

SET search_path = test_m10, egitim, public;  -- modül oturumu
