-- M11 tezgâhı — Query planner + EXPLAIN ANALYZE
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m11.sql   (tekrar çalıştırılabilir)
-- musteri.sehir_id perf_harness'ten gelir: 0..999. sehir tablosunda id 1..1000 vardır →
-- sehir_id = 0 olan müşteriler join'de eşleşmez (§5 Örnek 2'deki "999 grup"un sebebi).
DROP SCHEMA IF EXISTS test_m11 CASCADE;
CREATE SCHEMA test_m11;

CREATE TABLE test_m11.musteri AS SELECT * FROM test_perf.musteri;
ALTER TABLE test_m11.musteri ADD PRIMARY KEY (id);
CREATE TABLE test_m11.siparis AS SELECT * FROM test_perf.siparis;
CREATE INDEX siparis_musteri_id_idx ON test_m11.siparis (musteri_id);

CREATE TABLE test_m11.bolge (id int PRIMARY KEY, ad text NOT NULL);
INSERT INTO test_m11.bolge VALUES (1,'Marmara'),(2,'Ege'),(3,'Akdeniz'),(4,'Ic Anadolu'),
                                  (5,'Karadeniz'),(6,'Dogu Anadolu'),(7,'Guneydogu Anadolu');
CREATE TABLE test_m11.sehir (id int PRIMARY KEY, ad text NOT NULL, bolge_id int NOT NULL REFERENCES test_m11.bolge);
INSERT INTO test_m11.sehir SELECT g, 'sehir_' || g, 1 + g % 7 FROM generate_series(1, 1000) g;

VACUUM ANALYZE test_m11.musteri; VACUUM ANALYZE test_m11.siparis;
VACUUM ANALYZE test_m11.bolge;   VACUUM ANALYZE test_m11.sehir;

SET search_path = test_m11, egitim, public;  -- modül oturumu
