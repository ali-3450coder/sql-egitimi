-- M13a §11 — transfer (düzeltilmiş hâli). Paralel denemek için birden çok terminalde aynı anda:
--   psql -d sql_egitim -v kaynak=1 -v hedef=2 -v tutar=200 -f seed/oturum/m13a_transfer.sql
--   psql -d sql_egitim -v kaynak=2 -v hedef=1 -v tutar=300 -f seed/oturum/m13a_transfer.sql
-- Sonra: SELECT sum(bakiye) FROM test_m13a.hesap;   -- tezgâh başlangıcında 1500
BEGIN;
  SELECT id FROM test_m13a.hesap WHERE id IN (:kaynak, :hedef) ORDER BY id FOR UPDATE;
  WITH borc AS (
    UPDATE test_m13a.hesap SET bakiye = bakiye - :tutar
     WHERE id = :kaynak AND bakiye >= :tutar
     RETURNING id
  )
  UPDATE test_m13a.hesap SET bakiye = bakiye + :tutar
   WHERE id = :hedef AND EXISTS (SELECT 1 FROM borc);
COMMIT;
SELECT id, sahip, bakiye FROM test_m13a.hesap ORDER BY id;
