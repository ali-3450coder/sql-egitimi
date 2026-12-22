-- M13a Örnek 6-7 — write skew. İKİ terminalde aynı anda (1 sn içinde):
--   psql -d sql_egitim -v seviye='REPEATABLE READ' -v doktor=Ali  -v kosullu=0 -f seed/oturum/m13a_nobet.sql
--   psql -d sql_egitim -v seviye='REPEATABLE READ' -v doktor=Ayse -v kosullu=0 -f seed/oturum/m13a_nobet.sql
-- seviye: 'READ COMMITTED' | 'REPEATABLE READ' | 'SERIALIZABLE';  kosullu=1 → koşul UPDATE'in içinde (Örnek 7 düzeltmesi)
-- Retry'ı elle dene: SERIALIZABLE'da 40001 alan terminalde aynı komutu tekrar çalıştır.
-- Her denemeden önce: UPDATE test_m13a.nobet SET nobette = true;
BEGIN ISOLATION LEVEL :seviye;
SELECT :'doktor' || ' okudu: nobetci sayisi = ' || count(*) AS durum FROM test_m13a.nobet WHERE nobette;
SELECT pg_sleep(2);
\if :kosullu
  UPDATE test_m13a.nobet SET nobette = false
   WHERE doktor = :'doktor' AND (SELECT count(*) FROM test_m13a.nobet WHERE nobette) > 1;
\else
  UPDATE test_m13a.nobet SET nobette = false WHERE doktor = :'doktor';
\endif
COMMIT;
SELECT 'SONUC: ' || count(*) || ' doktor nobette' AS sonuc FROM test_m13a.nobet WHERE nobette;
