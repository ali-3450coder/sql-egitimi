---
title: "M14 — Cevap Anahtarı"
type: cevap
modul: "[[M14_kilitler_deadlock|M14]]"
---

# M14 — Cevap Anahtarı

## Kontrol soruları

**S1.** `SELECT` yalnız `ACCESS SHARE` ister; onunla çatışan tek tablo modu **`ACCESS EXCLUSIVE`**'dir. Karşıda ya `ACCESS EXCLUSIVE` tutan bir işlem (çoğu `ALTER TABLE`, `DROP`, `TRUNCATE`, `VACUUM FULL`, `CLUSTER`, `REINDEX` değil — o `SHARE` alır) ya da **kuyrukta bekleyen** bir `ACCESS EXCLUSIVE` isteği vardır (kendisi de başka bir işlemi bekliyordur). Bul: `SELECT pid, pg_blocking_pids(pid) FROM pg_stat_activity WHERE pid = <bekleyen>;` → zinciri yukarı izle (`pg_locks` + `pg_stat_activity.query`, `xact_start`). Ne yaparsın: zincirin başındaki işlemi bitir/iptal et (`pg_cancel_backend`, gerekirse `pg_terminate_backend`); tekrarını önlemek için DDL'leri `lock_timeout` ile çalıştır.

**S2.** `CREATE INDEX` **`SHARE`** kilidi alır: okumalarla (`ACCESS SHARE`) uyumlu, yazmalarla (`ROW EXCLUSIVE`) **uyumsuz** → `SELECT`'ler devam eder, `INSERT/UPDATE/DELETE` index bitene kadar bekler. A "sadece okuma" diyerek yazmaların bloklandığını, B "tamamen kilitler" diyerek okumaların sürdüğünü atlıyor. Doğru komut: `CREATE INDEX CONCURRENTLY` (`SHARE UPDATE EXCLUSIVE`: yazmalar da devam eder).

**S3.** Her işçi aynı ilk satırı kilitlemeye çalışır; ilki kilitler, diğer dokuzu **sırayla bekler** → seri çalışma. Tek kelime: **`SKIP LOCKED`** (`... FOR UPDATE SKIP LOCKED`). Kazanç: işin kendisi kilit dışında baskınsa, işçi sayısıyla yaklaşık doğrusal (10 işçi → ~10×'e yakın; modüldeki ölçüme bak).

**S4.** Satır kilitleri `pg_locks`'ta tablo satırı olarak değil, satırın **`xmax`**'ında tutulur. Bekleyen oturum, kilit sahibinin **işlem kimliği** (`transactionid`) üzerinde ShareLock bekler. Teşhis:
```sql
SELECT pid, pg_blocking_pids(pid), wait_event_type, wait_event, query FROM pg_stat_activity WHERE wait_event_type = 'Lock';
SELECT locktype, transactionid, pid, mode, granted FROM pg_locks WHERE locktype IN ('transactionid', 'tuple');
```
(Ayrıca `advisory` kilitleri ve kilit dışı beklemeler — `LWLock`, `IO` — `wait_event_type`'ta görünür.)

**S5.** `deadlock_timeout` deadlock'u **önlemez**, yalnız tespitin ne zaman yapılacağını belirler — deadlock sayısı kod yolundaki kilit sırasına bağlıdır, bu yüzden değişmedi. Yavaşlık: her kilit beklemesi 100 ms'yi aşınca deadlock dedektörü çalışır; dedektör paylaşılan kilit tablosunu kilitleyerek bekleme grafiğini tarar — normal (deadlock olmayan) kısa beklemelerde bile bu maliyet artık çok sık ödenir. Ayrıca `log_lock_waits` açıksa log hacmi büyür.

**S6.** InnoDB `REPEATABLE READ`'de `FOR UPDATE` taranan aralığa **next-key/gap kilitleri** koyar: `tarih` için index yoksa (ya da aralık taraması) eşleşmeyen satırlar ve aralıktaki boşluklar da kilitlenir; iki işlem gap kilitlerini alıp birbirinin boşluğuna `INSERT` etmeye çalışınca deadlock oluşur (gap kilitleri birbiriyle uyumludur, insert-intention ile değil). PostgreSQL yalnız bulunan satırları kilitler. MySQL düzeltmesi: `(oda_id, tarih)` index'i (taranan aralığı daraltır), oturumda `READ COMMITTED` (gap kilitlerini çoğu durumda kapatır), işlemleri tutarlı sırada çalıştırmak ve `1213` hatasında yeniden denemek.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m14.sql`; iki/üç oturumlu adımlar için ayrı `psql` pencereleri (ya da `seed/oturum/` betikleri).
- Her senaryoda: bekleyen oturumu `pg_stat_activity` + `pg_blocking_pids` ile göster, kilidin modunu `pg_locks`'tan oku ve **çatışma matrisinde** hangi hücrenin bunu öngördüğünü yaz.
- SV4: deadlock'u yeniden üret (`40P01` hata metni), sonra kilit sırasını sabitleyerek (`ORDER BY id FOR UPDATE`) aynı yükte sıfır deadlock'u göster; `lock_timeout` ile DDL kuyruğunun trafiği durdurmadığını kanıtla.

[⬅️ Modül](../modules/M14_kilitler_deadlock.md) · [Cevap dizini](README.md)
