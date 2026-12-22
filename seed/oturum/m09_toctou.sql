-- M09 Örnek 7 — TOCTOU yarışı. İKİ terminalde, birkaç saniye arayla AYNI ANDA çalıştır:
--   psql -d sql_egitim -v tbl=test_m09.uye_kontrolsuz -f seed/oturum/m09_toctou.sql
--   psql -d sql_egitim -v tbl=test_m09.uye_korumali   -f seed/oturum/m09_toctou.sql
-- Her deneyden önce: TRUNCATE test_m09.uye_kontrolsuz, test_m09.uye_korumali;
-- Önkoşul: seed/tezgah/m09.sql
\set ON_ERROR_STOP off
\echo === Oturum basladi: :tbl ===
BEGIN;
  -- 1. ADIM (uygulamanın "var mı?" kontrolü)
  SELECT count(*) AS gordugu FROM :tbl WHERE email = 'ayni@ornek.com';
  -- 2. ADIM (kontrol ile eylem arasındaki pencere; ikinci oturumu bu sürede başlat)
  SELECT pg_sleep(5);
  -- 3. ADIM (uygulama "yok" gördüğü için kör INSERT eder)
  INSERT INTO :tbl (email) VALUES ('ayni@ornek.com');
COMMIT;
SELECT count(*) AS satir_sayisi FROM :tbl WHERE email = 'ayni@ornek.com';
