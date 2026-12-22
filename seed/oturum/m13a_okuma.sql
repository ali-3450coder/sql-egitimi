-- M13a Örnek 4-5 (non-repeatable read / phantom) ve Örnek 3b (dirty read). İKİ terminal:
--   A: psql -d sql_egitim -v seviye='READ COMMITTED'  -f seed/oturum/m13a_okuma.sql
--   B: (A başladıktan hemen sonra, 2 sn içinde) psql -d sql_egitim -v kip=guncelle -f seed/oturum/m13a_yazici.sql
-- seviye: 'READ UNCOMMITTED' | 'READ COMMITTED' | 'REPEATABLE READ' | 'SERIALIZABLE'
-- Önkoşul: seed/tezgah/m13a.sql (her denemeden önce yeniden çalıştır)
BEGIN ISOLATION LEVEL :seviye;
SELECT 'A 1. okuma: ' || bakiye AS a FROM test_m13a.hesap WHERE id = 1;
SELECT 'A 1. sayim: ' || count(*) || ' satir, toplam ' || sum(bakiye) AS a FROM test_m13a.hesap;
SELECT pg_sleep(4);
SELECT 'A 2. okuma: ' || bakiye AS a FROM test_m13a.hesap WHERE id = 1;
SELECT 'A 2. sayim: ' || count(*) || ' satir, toplam ' || sum(bakiye) AS a FROM test_m13a.hesap;
COMMIT;
