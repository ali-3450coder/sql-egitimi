-- M16b tezgâhı — Yetkilendirme ve RLS
-- Önkoşul: seed/schema_pg.sql yüklü; SUPERUSER ile çalıştırılır (roller kurulur, Örnek 5-6 superuser farkını ölçer).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m16b.sql   (tekrar çalıştırılabilir; m16_* rolleri ve sahip oldukları her şey silinip yeniden kurulur)
-- Not: test_security şemasını M06b/M16a tezgâhları da kullanır; bu betik yalnız KENDİ tablolarını yeniden kurar. Anahtar/hash değerleri SAHTEDİR.
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['m16_okuyucu','m16_saldirgan','m16_uygulama','m16_kiraci_a','m16_kiraci_b'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('DROP OWNED BY %I CASCADE', r);
      EXECUTE format('DROP ROLE %I', r);
    END IF;
  END LOOP;
END $$;

CREATE SCHEMA IF NOT EXISTS test_security;
DROP TABLE IF EXISTS test_security.kullanicilar, test_security.gizli_anahtarlar, test_security.urunler,
  test_security.belgeler, test_security.belgeler2, test_security.herkes_gorur, test_security.sonradan, test_security.p_test CASCADE;
DROP MATERIALIZED VIEW IF EXISTS test_security.belge_mv;
DROP FUNCTION IF EXISTS test_security.kiraci_belge_sayisi(text);
DROP FUNCTION IF EXISTS test_security.sizdir(text);
ALTER DEFAULT PRIVILEGES IN SCHEMA test_security REVOKE ALL ON TABLES FROM PUBLIC;

-- Roller: hiçbiri superuser değil; başlangıçta HİÇBİR yetkileri yok (Örnek 1 bunu ölçer)
CREATE ROLE m16_okuyucu   LOGIN;
CREATE ROLE m16_saldirgan LOGIN;
CREATE ROLE m16_uygulama  LOGIN;
CREATE ROLE m16_kiraci_a  LOGIN;
CREATE ROLE m16_kiraci_b  LOGIN;

-- M16a ile aynı tablolar
CREATE TABLE test_security.kullanicilar (
  id serial PRIMARY KEY, eposta text NOT NULL, parola_hash text NOT NULL,
  rol text NOT NULL DEFAULT 'uye', bakiye numeric(12,2) NOT NULL DEFAULT 0
);
INSERT INTO test_security.kullanicilar (eposta, parola_hash, rol, bakiye) VALUES
  ('ali@ornek.com','DUMMY_HASH_a1b2c3','uye',100), ('veli@ornek.com','DUMMY_HASH_d4e5f6','uye',250),
  ('admin@ornek.com','9DUMMY_HASH_admin','admin',0);
CREATE TABLE test_security.gizli_anahtarlar (servis text PRIMARY KEY, anahtar text NOT NULL);
INSERT INTO test_security.gizli_anahtarlar VALUES ('odeme_ag','sk_test_DUMMY_odeme'), ('mail_api','mail_test_DUMMY_key');
CREATE TABLE test_security.urunler (id serial PRIMARY KEY, ad text NOT NULL, fiyat numeric(10,2) NOT NULL);
INSERT INTO test_security.urunler (ad, fiyat) VALUES ('Klavye',450), ('Mouse',300), ('Monitor',4500);

-- Örnek 5-16: çok kiracılı belge tablosu (kiracı a: 3 satır, kiracı b: 2 satır)
CREATE TABLE test_security.belgeler (
  id serial PRIMARY KEY, kiraci text NOT NULL, sahip text NOT NULL, baslik text NOT NULL, icerik text
);
INSERT INTO test_security.belgeler (kiraci, sahip, baslik, icerik) VALUES
  ('a','m16_kiraci_a','A-gizli-1','...'), ('a','m16_kiraci_a','A-gizli-2','...'),
  ('b','m16_kiraci_b','B-gizli-1','...'), ('b','m16_kiraci_b','B-gizli-2','...'),
  ('a','m16_kiraci_a','A-gizli-3','...');

SET search_path = test_security, public;  -- modül oturumu
