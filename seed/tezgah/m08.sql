-- M08 tezgâhı — Normalizasyon
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m08.sql   (tekrar çalıştırılabilir; Örnek 1 tabloyu değiştirir, baştan almak için yeniden çalıştır)
DROP SCHEMA IF EXISTS test_m08 CASCADE;
CREATE SCHEMA test_m08;

-- Örnek 1: anomali gösterimi için denormalize tablo (bu tablo Örnek 1'de bilerek bozulur)
CREATE TABLE test_m08.siparis_flat (
  siparis_id INT, musteri_email TEXT, musteri_isim TEXT, musteri_sehir TEXT,
  urun_id INT, urun_ad TEXT, kategori_id INT, kategori_ad TEXT,
  birim_fiyat NUMERIC(10,2), miktar INT
);
INSERT INTO test_m08.siparis_flat VALUES
  (1,'mehmet@x.io','Mehmet Demir','Istanbul',1,'Dell XPS',  4,'Laptop',  45000,1),
  (1,'mehmet@x.io','Mehmet Demir','Istanbul',5,'USB-C Hub', 6,'Aksesuar', 1500,2),
  (2,'fatma@x.io', 'Fatma Celik', 'Ankara',  1,'Dell XPS',  4,'Laptop',  45000,1),
  (3,'mehmet@x.io','Mehmet Demir','Istanbul',7,'Galaxy S24',5,'Telefon', 35000,1);

-- Örnek 6: aynı verinin bozulmamış kopyası (ayrıştırma ve kayıpsızlık kontrolü buradan yapılır)
CREATE TABLE test_m08.flat_orijinal AS SELECT * FROM test_m08.siparis_flat;

-- §11 mini proje: ayrı şema, küçük flat tablo
DROP SCHEMA IF EXISTS test_m08_proje CASCADE;
CREATE SCHEMA test_m08_proje;
CREATE TABLE test_m08_proje.siparis_flat (LIKE test_m08.siparis_flat);
INSERT INTO test_m08_proje.siparis_flat VALUES
  (10,'ayse@x.io', 'Ayse Yilmaz','Izmir',1,'Dell XPS',  4,'Laptop', 45000,1),
  (10,'ayse@x.io', 'Ayse Yilmaz','Izmir',7,'Galaxy S24',5,'Telefon',35000,2),
  (11,'burak@x.io','Burak Kaya', 'Bursa',7,'Galaxy S24',5,'Telefon',35000,1);
