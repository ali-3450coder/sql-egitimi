-- M16a tezgâhı — SQL Injection (yalnız bu izole şemada; gerçek sisteme saldırı ETİK DEĞİLDİR)
-- Önkoşul: seed/schema_pg.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m16a.sql   (tekrar çalıştırılabilir)
-- Not: test_security şemasını M06b tezgâhı da kullanır; bu betik yalnız KENDİ tablolarını yeniden kurar.
-- Anahtarlar ve hash'ler SAHTEDİR (DUMMY); gerçek sır içermez.
CREATE SCHEMA IF NOT EXISTS test_security;
DROP TABLE IF EXISTS test_security.kullanicilar, test_security.gizli_anahtarlar, test_security.urunler CASCADE;
DROP FUNCTION IF EXISTS test_security.ara_using(text);

CREATE TABLE test_security.kullanicilar (
  id serial PRIMARY KEY, eposta text NOT NULL, parola_hash text NOT NULL,
  rol text NOT NULL DEFAULT 'uye', bakiye numeric(12,2) NOT NULL DEFAULT 0
);
INSERT INTO test_security.kullanicilar (eposta, parola_hash, rol, bakiye) VALUES
  ('ali@ornek.com',   'DUMMY_HASH_a1b2c3', 'uye',   100),
  ('veli@ornek.com',  'DUMMY_HASH_d4e5f6', 'uye',   250),
  ('admin@ornek.com', '9DUMMY_HASH_admin', 'admin',   0);   -- ilk harf '9': Örnek 6-7 tahmin oyunu

CREATE TABLE test_security.gizli_anahtarlar (servis text PRIMARY KEY, anahtar text NOT NULL);
INSERT INTO test_security.gizli_anahtarlar VALUES
  ('odeme_ag', 'sk_test_DUMMY_odeme'), ('mail_api', 'mail_test_DUMMY_key');

CREATE TABLE test_security.urunler (id serial PRIMARY KEY, ad text NOT NULL, fiyat numeric(10,2) NOT NULL);
INSERT INTO test_security.urunler (ad, fiyat) VALUES ('Klavye', 450), ('Mouse', 300), ('Monitor', 4500);

SET search_path = test_security, public;  -- modül oturumu
