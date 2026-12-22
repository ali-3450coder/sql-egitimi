-- M13a Örnek 3b/4/5 — yazıcı oturum (B). m13a_okuma.sql ile birlikte kullanılır.
--   kip=guncelle : id=1'i 7777 yapar ve COMMIT eder         (non-repeatable read)
--   kip=ekle     : yeni satır ekler ve COMMIT eder           (phantom)
--   kip=kirli    : id=1'i 55555 yapar, 6 sn bekler, ROLLBACK (dirty read denemesi)
\if :{?kip}
\else
  \set kip guncelle
\endif
SELECT pg_sleep(1);
BEGIN;
SELECT :'kip' = 'guncelle' AS guncelle, :'kip' = 'ekle' AS ekle, :'kip' = 'kirli' AS kirli \gset
\if :guncelle
  UPDATE test_m13a.hesap SET bakiye = 7777 WHERE id = 1;
  COMMIT;
  \echo B: 7777 yazdi ve COMMIT etti
\elif :ekle
  INSERT INTO test_m13a.hesap VALUES (99, 'Hayalet', 5000);
  COMMIT;
  \echo B: yeni satir ekledi ve COMMIT etti
\else
  UPDATE test_m13a.hesap SET bakiye = 55555 WHERE id = 1;
  \echo B: 55555 yazdi, COMMIT ETMEDI
  SELECT pg_sleep(6);
  ROLLBACK;
  \echo B: geri aldi
\endif
