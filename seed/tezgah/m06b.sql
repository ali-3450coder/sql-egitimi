-- M06b tezgâhı — Küme Operatörleri + LATERAL
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü (§9.1 ve §9.3 ayrıca seed/perf_harness.sql ister).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m06b.sql   (tekrar çalıştırılabilir)
DROP SCHEMA IF EXISTS test_m06b CASCADE;
CREATE SCHEMA test_m06b;

-- Örnek 4: a = {1×3, 2×2, 3×1},  b = {1×2, 2×1, 4×1}
CREATE TABLE test_m06b.a (x INT);
CREATE TABLE test_m06b.b (x INT);
INSERT INTO test_m06b.a VALUES (1),(1),(1),(2),(2),(3);
INSERT INTO test_m06b.b VALUES (1),(1),(2),(4);

-- §9.2: 5 grup × 200 000 olay, (grup_id, skor DESC) index'i
SELECT setseed(0.42);
CREATE TABLE test_m06b.grup (id INT PRIMARY KEY);
INSERT INTO test_m06b.grup SELECT g FROM generate_series(1,5) g;
CREATE TABLE test_m06b.olay (id INT PRIMARY KEY, grup_id INT NOT NULL REFERENCES test_m06b.grup(id), skor INT NOT NULL);
INSERT INTO test_m06b.olay
SELECT g, 1 + (g % 5), (random() * 1000000)::int FROM generate_series(1, 1000000) g;
CREATE INDEX olay_grup_skor_idx ON test_m06b.olay (grup_id, skor DESC);
ANALYZE test_m06b.grup; ANALYZE test_m06b.olay;

-- §8: UNION tabanlı injection demosu
DROP SCHEMA IF EXISTS test_security CASCADE;
CREATE SCHEMA test_security;
CREATE TABLE test_security.urun (id INT PRIMARY KEY, ad TEXT, fiyat INT);
INSERT INTO test_security.urun VALUES (1,'Laptop',45000),(2,'Telefon',55000),(3,'Klavye',3500);
CREATE TABLE test_security.gizli_kullanici (id INT PRIMARY KEY, email TEXT, sifre_hash TEXT);
INSERT INTO test_security.gizli_kullanici VALUES
  (1,'admin@egitim.io','$2b$12$ornek.hash.degeri.yalniz.egitim.icin.aaaaaaaaaaaaa'),
  (2,'user1@egitim.io','$2b$12$ornek.hash.degeri.yalniz.egitim.icin.bbbbbbbbbbbbb');
