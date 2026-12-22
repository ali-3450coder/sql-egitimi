-- M00b tezgâhı — Veri Tipleri, DDL, DML
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü (Örnek 9 ve 14 egitim.urunler'i okur).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m00b.sql   (tekrar çalıştırılabilir; test_m00b'yi sıfırlar)
-- Modülün tüm tabloları test_m00b şemasında, modül içinde CREATE TABLE ile kurulur.
-- Bu betik yalnız boş bir çalışma şeması hazırlar; egitim şemasına dokunmaz.
DROP SCHEMA IF EXISTS test_m00b CASCADE;
CREATE SCHEMA test_m00b;

SET search_path = test_m00b, egitim, public;  -- modül oturumu
