-- CMP-01 tezgâhı — Window functions: PostgreSQL / MySQL farkları (PostgreSQL tarafı)
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/cmp01.sql   (tekrar çalıştırılabilir; ölçek tablosu 1M satır)
-- Veri formülle üretilir (random() yok): MySQL tarafında aynı formülle kurulursa iki motor birebir aynı veriyi görür.
-- Not: ölçek tablosunun skor formülü yeniden kurulmuştur; mutlak süre ve buffer sayıları modül metnindekinden farklı çıkabilir.
DROP SCHEMA IF EXISTS test_cmp01 CASCADE;
CREATE SCHEMA test_cmp01;

-- Semantik tezgâhı: M12 ile aynı 10 satır
CREATE TABLE test_cmp01.satis (id int PRIMARY KEY, bolge text NOT NULL, satici text NOT NULL, ay int NOT NULL, tutar numeric(10,2) NOT NULL);
INSERT INTO test_cmp01.satis VALUES
 (1,'Kuzey','Ali',1,100),(2,'Kuzey','Ali',2,150),(3,'Kuzey','Ayse',1,100),(4,'Kuzey','Ayse',2,300),(5,'Kuzey','Mehmet',1,200),
 (6,'Guney','Fatma',1,400),(7,'Guney','Fatma',2,250),(8,'Guney','Zeynep',1,400),(9,'Guney','Emre',1,50),(10,'Guney','Emre',2,600);

-- NULL tezgâhı (Bölüm D): 5 satır, ikisi NULL
CREATE TABLE test_cmp01.olcum (id int PRIMARY KEY, ad text NOT NULL, skor int);
INSERT INTO test_cmp01.olcum VALUES (1,'Ali',90),(2,'Ayse',NULL),(3,'Mehmet',70),(4,'Fatma',NULL),(5,'Emre',85);

-- RANGE + INTERVAL hücresi (E.6): boşluklu tarihler
CREATE TABLE test_cmp01.gunluk (g date PRIMARY KEY, adet int NOT NULL);
INSERT INTO test_cmp01.gunluk VALUES ('2026-01-01',10),('2026-01-02',20),('2026-01-05',30),('2026-01-06',40);

-- Ölçek tezgâhı (Bölüm E): 1 000 000 satır / 200 000 grup (grup başına 5). Index YOK — E.2'de kurulur.
CREATE TABLE test_cmp01.olay (id int PRIMARY KEY, grup_id int NOT NULL, skor int NOT NULL);
INSERT INTO test_cmp01.olay
SELECT g, 1 + (g % 200000), ((g::bigint * 7919) % 1000000)::int
FROM generate_series(1, 1000000) g;
VACUUM ANALYZE test_cmp01.olay;

SET search_path = test_cmp01, egitim, public;  -- modül oturumu
