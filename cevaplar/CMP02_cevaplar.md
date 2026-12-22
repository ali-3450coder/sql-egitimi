---
title: "CMP-02 — Cevap Anahtarı"
type: cevap
modul: "[[CMP02_izolasyon_mvcc_farklari|CMP02]]"
---

# CMP-02 — Cevap Anahtarı

> MySQL cevapları modülün MySQL 8.4 ölçümlerine dayanır; bu cevap anahtarı hazırlanırken MySQL yeniden çalıştırılmadı.

## Kontrol soruları

**1.** MySQL varsayılanı `REPEATABLE READ`: işlemdeki tüm düz `SELECT`'ler aynı snapshot'ı görür. PG varsayılanı `READ COMMITTED`: her ifade yeni snapshot. Kanıt (PG, iki oturum): A `BEGIN; SELECT sum(bakiye) FROM hesap;` → B bir transfer commit eder → A aynı sorguyu tekrar çalıştırır, farklı sonuç. Çözümler: kod — rapor işlemini `BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY` ile aç ya da raporu tek bir sorguya indir; yapılandırma — rapor rolü için `ALTER ROLE rapor SET default_transaction_isolation = 'repeatable read'` (veritabanı geneline yaymak yazan işlemlere `40001` getirir).

**2.** MySQL (RR, `id` PK): `FOR UPDATE` 1–10 aralığındaki kayıtları **ve aralıklarını** (next-key/gap) kilitler → `INSERT id=6` **bekler** (`data_locks`: `X,GAP`/`X` kilitleri, bekleyen `INSERT_INTENTION`). PostgreSQL: yalnız var olan satırları kilitler (`xmax`), boşluğu kilitlemez → `id=6` yoksa `INSERT` **hemen** başarılı olur; varsa PK ihlali beklemesi/hatası. `pg_locks`'ta tablo için `RowShareLock`/`RowExclusiveLock`, satır kilitleri `transactionid` beklemesi olarak görünür.

**3.** `SHOW ENGINE INNODB STATUS` yalnız **son** deadlock'u tutar; arada başka bir deadlock olduysa ilki silinmiştir. Kalıcı toplamak için `innodb_print_all_deadlocks = ON` (tümü hata loguna yazılır) ve `performance_schema` / izleme aracına aktarım.

**4.** PG: xmin ufkunu geride tutan şey — `pg_stat_activity`'de en eski `backend_xmin`/`xact_start` (uzun açık ya da `idle in transaction` işlem; ayrıca replication slot ve hazırlanmış işlemler). MySQL karşılığı: `SELECT trx_id, trx_started, trx_mysql_thread_id FROM information_schema.innodb_trx ORDER BY trx_started;` (eski açık işlem) ve `History list length`.

**5.** Hipotez: MySQL'de "iptal" isteği `UPDATE ... WHERE durum = 'bekliyor'` gibi index'siz/aralık koşuluyla çalışıyor ve kuyruk işçilerinin next-key/gap kilitlerine takılıyor (taranan satırlar kilitlenir), PG'de yalnız hedef satır kilitlenir. Ölçüm: `performance_schema.data_lock_waits` + `innodb_lock_wait_timeout` hataları; iptal sorgusunun `EXPLAIN`'i (taranan satır). Savunmalar: (1) iptali PK ile hedefle (`WHERE id = ?`), (2) kuyruk sorgusuna uygun index (`(durum, id)`) ve `SKIP LOCKED`, (3) oturumu `READ COMMITTED` yap (gap kilitleri büyük ölçüde kalkar). Kazancı bekleme sayısı ve p95 süresiyle raporla.

**6.** PG'de `READ UNCOMMITTED` `READ COMMITTED` ile aynıdır — davranış ve hız değişmez (iki oturumlu deneyde commit edilmemiş değer görünmez). MySQL'de gerçekten commit edilmemiş değerleri okur: B `UPDATE hesap SET bakiye = bakiye - 500` yapıp commit etmeden A'nın raporu düşmüş bakiyeyi görür; B `ROLLBACK` ederse rapor hiç var olmamış bir durumu göstermiştir (kirli okuma).

## Laboratuvar çözüm notları

- İki oturumlu adımları `seed/oturum/` betik çiftleriyle ya da iki terminalde çalıştır; her adımda **beklenen** sonucu önceden yaz.
- Her farkta mekanizmayı göster: PG'de `pg_locks` + `pg_stat_activity`, MySQL'de `performance_schema.data_locks` / `data_lock_waits`.
- Lost update deneyini iki motorda aynı izolasyon seviyesiyle tekrarla ve sonuçları (PG RR: `40001`; MySQL RR: kilitli okuma en güncel sürümü görür) tablola.

[⬅️ Modül](../modules/CMP02_izolasyon_mvcc_farklari.md) · [Cevap dizini](README.md)
