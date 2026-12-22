-- M12 tezgâhı — Window Functions
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m12.sql   (tekrar çalıştırılabilir; ölçek tablosu 1M satır, ~1 dk)
-- Modül oturumu: aşağıdaki SET satırını psql oturumunda bir kez çalıştır; örneklerdeki öneksiz tablolar test_m12'den okunur.
DROP SCHEMA IF EXISTS test_m12 CASCADE;
CREATE SCHEMA test_m12;

-- Semantik tezgâhı: 10 satır (§5)
CREATE TABLE test_m12.satis (id int PRIMARY KEY, bolge text NOT NULL, satici text NOT NULL, ay int NOT NULL, tutar numeric(10,2) NOT NULL);
INSERT INTO test_m12.satis VALUES
 (1,'Kuzey','Ali',1,100),(2,'Kuzey','Ali',2,150),(3,'Kuzey','Ayse',1,100),(4,'Kuzey','Ayse',2,300),(5,'Kuzey','Mehmet',1,200),
 (6,'Guney','Fatma',1,400),(7,'Guney','Fatma',2,250),(8,'Guney','Zeynep',1,400),(9,'Guney','Emre',1,50),(10,'Guney','Emre',2,600);

-- §4.3-4.4 (SQLite/MySQL) ve §5 Örnek 9: 5 satırlık alt küme = Kuzey bölgesi
CREATE TABLE test_m12.satis5 AS SELECT * FROM test_m12.satis WHERE bolge = 'Kuzey';

-- §5 Örnek 8: RANGE / GROUPS sayısal offset tezgâhı
CREATE TABLE test_m12.f (v int NOT NULL);
INSERT INTO test_m12.f VALUES (1),(1),(2),(5);

-- §8.1: sayfalama (aynı saniyede birden çok kayıt)
CREATE TABLE test_m12.kayit (id int PRIMARY KEY, olusturma timestamptz NOT NULL);
INSERT INTO test_m12.kayit SELECT g, timestamptz '2026-01-01 00:00' + ((g / 3) || ' seconds')::interval FROM generate_series(1, 100) g;

-- §10.1 ve §12 S6: küçük top-N tablosu
CREATE TABLE test_m12.gruplar (id int PRIMARY KEY);
INSERT INTO test_m12.gruplar VALUES (1),(2),(3);
CREATE TABLE test_m12.t (id int PRIMARY KEY, g int NOT NULL REFERENCES test_m12.gruplar, skor int NOT NULL, v int NOT NULL);
INSERT INTO test_m12.t SELECT i, 1 + i % 3, (i * 37) % 100, i % 6 FROM generate_series(1, 30) i;

-- §10.2: zaman serileri
CREATE TABLE test_m12.aylik (ay int PRIMARY KEY, ciro numeric(12,2) NOT NULL);
INSERT INTO test_m12.aylik VALUES (1,1000),(2,1200),(3,900),(4,1500),(5,1500),(6,1800);
CREATE TABLE test_m12.gunluk (gun date PRIMARY KEY, deger numeric(10,2) NOT NULL, ciro numeric(12,2) NOT NULL);
INSERT INTO test_m12.gunluk
SELECT d::date, 10 + (extract(doy FROM d)::int % 7), 100 + (extract(doy FROM d)::int % 11) * 10
FROM generate_series(date '2025-12-20', date '2026-01-20', interval '1 day') d
WHERE extract(isodow FROM d) < 6;                      -- hafta sonları eksik: RANGE ile ROWS farkı görünür
CREATE TABLE test_m12.fiyat_serisi (gun date PRIMARY KEY, fiyat numeric(10,2) NOT NULL);
INSERT INTO test_m12.fiyat_serisi VALUES ('2026-01-01',50),('2026-01-02',55),('2026-01-03',48),('2026-01-04',60);
CREATE TABLE test_m12.aktif_gunler (gun date PRIMARY KEY);
INSERT INTO test_m12.aktif_gunler VALUES ('2026-03-01'),('2026-03-02'),('2026-03-03'),('2026-03-07'),('2026-03-08'),('2026-03-12');

-- Ölçek tezgâhı (§5 Örnek 10-12, SV3): 1 000 000 satır / 200 000 grup (grup başına 5)
SELECT setseed(0.12);
CREATE TABLE test_m12.olay (id int PRIMARY KEY, grup_id int NOT NULL, skor int NOT NULL, tarih date NOT NULL);
INSERT INTO test_m12.olay
SELECT g, 1 + (g % 200000), (random() * 1000000)::int, date '2025-01-01' + (g % 365)
FROM generate_series(1, 1000000) g;
ANALYZE test_m12.olay;

SET search_path = test_m12, egitim, public;  -- modül oturumu
