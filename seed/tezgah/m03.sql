-- M03 tezgâhı — JOIN Türleri
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m03.sql   (tekrar çalıştırılabilir)
DROP SCHEMA IF EXISTS test_m03 CASCADE;
CREATE SCHEMA test_m03;

-- §8.1 Güvenlik: kiracı filtresinin LEFT JOIN + OR IS NULL ile atlatılması
DROP SCHEMA IF EXISTS test_m03_sec CASCADE;
CREATE SCHEMA test_m03_sec;
CREATE TABLE test_m03_sec.adres   (id INT PRIMARY KEY, kullanici_id INT NOT NULL);
CREATE TABLE test_m03_sec.siparis (id INT PRIMARY KEY, adres_id INT REFERENCES test_m03_sec.adres(id), gizli TEXT);
INSERT INTO test_m03_sec.adres VALUES (10, 100), (20, 200);
INSERT INTO test_m03_sec.siparis VALUES
  (1, 10,   'kullanici-100-verisi'),
  (2, 20,   'kullanici-200-verisi'),
  (3, NULL, 'ADRESSIZ-kullanici-999-verisi'),
  (4, NULL, 'ADRESSIZ-kullanici-777-verisi');
