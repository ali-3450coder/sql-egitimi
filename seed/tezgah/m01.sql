-- M01 tezgâhı — İlişkisel Model
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m01.sql   (tekrar çalıştırılabilir)
DROP SCHEMA IF EXISTS test_m01 CASCADE;
CREATE SCHEMA test_m01;

-- §10 Desen 1: ödeme sağlayıcısının gönderdiği liste (bir kayıt eksik, bir kayıt fazla)
CREATE TABLE test_m01.saglayici_mutabakat (siparis_id INT);
INSERT INTO test_m01.saglayici_mutabakat
SELECT siparis_id FROM egitim.odemeler
WHERE durum = 'basarili'
  AND siparis_id <> (SELECT max(siparis_id) FROM egitim.odemeler WHERE durum = 'basarili');
INSERT INTO test_m01.saglayici_mutabakat VALUES (999);

-- §10 Desen 3: taşıma sonrası tablo (bir doğal anahtar tekrarlı)
CREATE TABLE test_m01.yeni_tablo (id INT, dogal_anahtar TEXT);
INSERT INTO test_m01.yeni_tablo VALUES (1,'A'),(2,'B'),(3,'C'),(4,'C');
