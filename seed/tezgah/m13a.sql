-- M13a tezgâhı — Transaction, ACID, İzolasyon
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m13a.sql   (tekrar çalıştırılabilir; her deneyden önce yeniden çalıştırmak başlangıç durumunu geri getirir)
-- İki oturumlu deneyler: seed/oturum/m13a_*.sql (her dosyanın başında kullanım yazar)
-- Modül oturumu: aşağıdaki SET satırını psql oturumunda bir kez çalıştır.
DROP SCHEMA IF EXISTS test_m13a CASCADE;
CREATE SCHEMA test_m13a;

CREATE TABLE test_m13a.hesap (id int PRIMARY KEY, sahip text NOT NULL, bakiye numeric(12,2) NOT NULL CHECK (bakiye >= 0));
INSERT INTO test_m13a.hesap VALUES (1,'Ali',1000),(2,'Ayse',500),(3,'Mehmet',0);

CREATE TABLE test_m13a.nobet (doktor text PRIMARY KEY, nobette boolean NOT NULL);
INSERT INTO test_m13a.nobet VALUES ('Ali',true),('Ayse',true);

-- §5 Örnek 9 ve §10.2: iş kuyruğu
CREATE TABLE test_m13a.kuyruk (
  id bigserial PRIMARY KEY,
  yuk jsonb NOT NULL,
  durum text NOT NULL DEFAULT 'beklemede' CHECK (durum IN ('beklemede','isleniyor','bitti','hata')),
  deneme int NOT NULL DEFAULT 0,
  alinma timestamptz
);
INSERT INTO test_m13a.kuyruk (yuk) SELECT jsonb_build_object('is', g) FROM generate_series(1, 20) g;

-- §8.1: oturum sınırı ve tek kullanımlık davet kodu
CREATE TABLE test_m13a.oturum (id bigserial PRIMARY KEY, kullanici_id int NOT NULL, acilis timestamptz NOT NULL DEFAULT now());
INSERT INTO test_m13a.oturum (kullanici_id) VALUES (1),(1);
CREATE TABLE test_m13a.davet (id int PRIMARY KEY, kod text NOT NULL UNIQUE, kullanildi boolean NOT NULL DEFAULT false, kullanan int);
INSERT INTO test_m13a.davet (id, kod) VALUES (1,'HOSGELDIN-1'),(2,'HOSGELDIN-2');

-- §10.3 iyimser kilitleme, §10.4 rapor işlemi
CREATE TABLE test_m13a.urun (id int PRIMARY KEY, ad text NOT NULL, fiyat numeric(10,2) NOT NULL);
INSERT INTO test_m13a.urun VALUES (1,'Klavye',3500),(2,'Mouse',900);
CREATE TABLE test_m13a.siparis (id int PRIMARY KEY, tutar numeric(10,2) NOT NULL, tarih date NOT NULL);
INSERT INTO test_m13a.siparis SELECT g, 100 * g, date '2025-12-25' + g FROM generate_series(1, 12) g;

SET search_path = test_m13a, egitim, public;  -- modül oturumu
