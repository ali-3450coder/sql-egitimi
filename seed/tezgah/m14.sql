-- M14 tezgâhı — Kilitler ve Deadlock
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü. Örnek 4-5 için superuser + postgresql-contrib (pageinspect).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m14.sql   (tekrar çalıştırılabilir)
-- Eşzamanlı deneyler iki/üç terminal ister; modüldeki A/B/C oturum adımlarını ayrı psql pencerelerinde uygula.
-- Modül oturumu: aşağıdaki SET satırını her psql penceresinde bir kez çalıştır.
DROP SCHEMA IF EXISTS test_m14 CASCADE;
CREATE SCHEMA test_m14;
CREATE EXTENSION IF NOT EXISTS pageinspect SCHEMA test_m14;

CREATE TABLE test_m14.hesap (id int PRIMARY KEY, sahip text NOT NULL, bakiye numeric(12,2) NOT NULL);
INSERT INTO test_m14.hesap VALUES (1,'Ali',1000.00),(2,'Ayse',500.00),(3,'Mehmet',250.00);

-- Örnek 4-6: satır kilidinin tuple'daki izi
CREATE TABLE test_m14.kilit (id int PRIMARY KEY, deger text NOT NULL);
INSERT INTO test_m14.kilit VALUES (1,'bir'),(2,'iki'),(3,'uc');

-- Örnek 11: 300 tabloyu tek işlemde kilitlemek
DO $$ BEGIN FOR i IN 1..300 LOOP EXECUTE format('CREATE TABLE test_m14.t%s (id int)', i); END LOOP; END $$;

-- Örnek 14: kuyruk (100 iş)
CREATE TABLE test_m14.kuyruk (id int PRIMARY KEY, durum text NOT NULL DEFAULT 'bekliyor', alan_pid int);
INSERT INTO test_m14.kuyruk (id) SELECT g FROM generate_series(1, 100) g;

-- Örnek 15: boşluklu anahtarlar (1, 5, 10)
CREATE TABLE test_m14.bosluk (id int PRIMARY KEY, ad text NOT NULL);
INSERT INTO test_m14.bosluk VALUES (1,'bir'),(5,'bes'),(10,'on');

-- §2, §8, §10, §12: üretim desenlerinin örnek tabloları
CREATE TABLE test_m14.siparis (id int PRIMARY KEY, tutar numeric(12,2) NOT NULL);
INSERT INTO test_m14.siparis SELECT g, g * 10 FROM generate_series(1, 1000) g;
CREATE TABLE test_m14.kritik_tablo (id int PRIMARY KEY, deger text);
INSERT INTO test_m14.kritik_tablo VALUES (1,'a'),(2,'b');
CREATE TABLE test_m14.is_kuyrugu (
  id int PRIMARY KEY, durum text NOT NULL DEFAULT 'bekliyor', oncelik int NOT NULL DEFAULT 0,
  calisma_zamani timestamptz NOT NULL DEFAULT now(), alan_pid int, baslangic timestamptz
);
INSERT INTO test_m14.is_kuyrugu (id, oncelik) SELECT g, g % 3 FROM generate_series(1, 20) g;
CREATE TABLE test_m14.isler (id int PRIMARY KEY, durum text NOT NULL DEFAULT 'bekliyor');
INSERT INTO test_m14.isler (id) SELECT g FROM generate_series(1, 20) g;
CREATE TABLE test_m14.rezervasyon (id int PRIMARY KEY, oda_id int NOT NULL, tarih date NOT NULL);
INSERT INTO test_m14.rezervasyon VALUES (1,5,'2026-08-02'),(2,5,'2026-08-05'),(3,6,'2026-08-03');
CREATE INDEX ON test_m14.rezervasyon (oda_id, tarih);

SET search_path = test_m14, egitim, public;  -- modül oturumu
