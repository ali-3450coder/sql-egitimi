-- M13a Örnek 8 — lost update. İKİ terminalde aynı anda (0.5 sn içinde):
--   psql -d sql_egitim -v delta=100  -v kilit=0 -f seed/oturum/m13a_lost_update.sql
--   psql -d sql_egitim -v delta=-100 -v kilit=0 -f seed/oturum/m13a_lost_update.sql
-- kilit=1 → okuma SELECT ... FOR UPDATE ile yapılır. Doğru sonuç: 1000 (net sıfır).
-- Her denemeden önce: UPDATE test_m13a.hesap SET bakiye = 1000 WHERE id = 1;
BEGIN;
\if :kilit
  SELECT bakiye AS okunan FROM test_m13a.hesap WHERE id = 1 FOR UPDATE \gset
\else
  SELECT bakiye AS okunan FROM test_m13a.hesap WHERE id = 1 \gset
\endif
\echo okudu: :okunan
SELECT pg_sleep(1.5);
UPDATE test_m13a.hesap SET bakiye = :okunan + :delta WHERE id = 1;
COMMIT;
SELECT 'bakiye: ' || bakiye AS sonuc FROM test_m13a.hesap WHERE id = 1;
