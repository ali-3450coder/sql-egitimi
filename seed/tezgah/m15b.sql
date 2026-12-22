-- M15b tezgâhı — Trigger ve PL/pgSQL
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü. Rol oluşturma yetkisi (CREATEROLE/superuser) gerekir.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m15b.sql   (tekrar çalıştırılabilir; modülün kurduğu trigger/fonksiyonlar da silinir)
DROP SCHEMA IF EXISTS saldirgan_alani CASCADE;
DROP SCHEMA IF EXISTS test_m15b CASCADE;
DROP ROLE IF EXISTS m15b_saldirgan;
DROP ROLE IF EXISTS m15b_yabanci;
CREATE SCHEMA test_m15b;

CREATE TABLE test_m15b.kategori (
  id int PRIMARY KEY, ad text NOT NULL, tavan_fiyat numeric(10,2) NOT NULL, urun_sayisi int NOT NULL DEFAULT 0
);
INSERT INTO test_m15b.kategori VALUES (1,'Cevre Birimi',1000,0),(2,'Ekran',20000,0);

-- Örnek 1'den itibaren dolan temel tablo (boş başlar)
CREATE TABLE test_m15b.urun (
  id serial PRIMARY KEY, ad text NOT NULL, fiyat numeric(10,2) NOT NULL, stok int NOT NULL DEFAULT 0,
  guncelleme timestamptz, kategori_id int NOT NULL DEFAULT 1 REFERENCES test_m15b.kategori(id)
);

-- Örnek 6: trigger sırasını kaydeden iz tablosu ve fonksiyonu
CREATE TABLE test_m15b.iz (sira serial PRIMARY KEY, etiket text NOT NULL);
CREATE FUNCTION test_m15b.iz_birak() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO test_m15b.iz (etiket) VALUES (TG_NAME || ' / ' || TG_WHEN || ' / ' || TG_OP);
  RETURN NEW;
END $$;

-- Örnek 13-16, SV4: hesap
CREATE TABLE test_m15b.hesap (id int PRIMARY KEY, bakiye numeric(12,2) NOT NULL, etiket text NOT NULL);
INSERT INTO test_m15b.hesap VALUES (1,1000,'hesap-1'),(2,1000,'hesap-2');

-- Örnek 17-18: özyineleme ve TRUNCATE
CREATE TABLE test_m15b.log_deneme (id serial PRIMARY KEY, mesaj text NOT NULL);

-- Örnek 15-16: saldırgan rolü ve kendi şeması; Örnek 16b: hiç yetki verilmemiş rol
CREATE ROLE m15b_saldirgan LOGIN;
CREATE ROLE m15b_yabanci LOGIN;
GRANT USAGE ON SCHEMA test_m15b TO m15b_saldirgan, m15b_yabanci;
CREATE SCHEMA saldirgan_alani AUTHORIZATION m15b_saldirgan;

SET search_path = test_m15b, egitim, public;  -- modül oturumu
