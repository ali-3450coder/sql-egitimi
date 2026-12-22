---
id: CMP-02
title: "CMP-02: Transaction İzolasyon & MVCC Farkları"
subtitle: "PostgreSQL vs MySQL — Snapshot vs Gap Lock"
phase: "CMP Karşılaştırma"
difficulty: uzman
motors: [postgresql, mysql]
tags:
  - karşılaştırma
  - postgresql
  - mysql
  - mvcc
  - izolasyon
  - gap-lock
  - şişme
prereqs: ["[[M13a_transaction_acid_izolasyon|M13a]]", "[[M13b_mvcc_icten_disa|M13b]]", "[[M14_kilitler_deadlock|M14]]"]
next: ["[[CMP01_window_functions_farklari|CMP-01]]", "[[CMP03a_plan_dili_fiziksel_yerlesim|CMP-03a]]", "[[CMP03b_indexin_ikinci_yuzu|CMP-03b]]"]
kavramlar: ["snapshot-vs-kilit", "gap-lock", "dirty-read", "şişme-karşılaştırma", "SKIP LOCKED vs gap", "deadlock-gecikme", "history_len"]
ozet: "Deadlock tespiti: MySQL ~11-17ms (anında) / PG ~1025ms (deadlock_timeout). PG tablo ~5.9× şişti; MySQL tablo sabit, history_len birikti. RR'de PG eşzamanlı UPDATE'te 40001 verir, InnoDB current read ile devam eder (lost update riski)."
type: modül
---

# MODÜL [CMP-02](CMP02_izolasyon_mvcc_farklari.md): TRANSACTION İZOLASYON & MVCC FARKLARI — PostgreSQL vs MySQL
## Faz: Uzmanlık (Karşılaştırma) | Motor: PostgreSQL 17 · MySQL 8.4 | Süre: ~3.5 saat

---

### META
- **Bağımlılık:** [M13a](M13a_transaction_acid_izolasyon.md) (izolasyon + ACID), [M13b](M13b_mvcc_icten_disa.md) (MVCC mekaniği), [M14](M14_kilitler_deadlock.md) (kilitler + deadlock)
- **Sonraki:** [CMP-01](CMP01_window_functions_farklari.md) / [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md) → [CMP-03b](CMP03b_indexin_ikinci_yuzu.md) (birbirinden bağımsız)
- **Tezgâh / önce çalıştır:** PostgreSQL tarafı için `seed/schema_pg.sql` + `seed/fixtures.sql`; deney tabloları (`test_cmp02`) modül içinde kurulur. MySQL tarafı ayrı bir MySQL 8.4 sunucusu ister (bu denetimde yeniden çalıştırılmadı).
- **Anahtar kavramlar:** varsayılan izolasyon seviyesi, dirty read, next-key lock, gap lock, insert intention lock, kilit görünürlüğü, deadlock kurban seçimi, undo log, `history_len`, purge ↔ VACUUM

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** İki motorun varsayılan izolasyon seviyelerini; `data_locks`/`INNODB_TRX` ile `pg_locks`/`pg_stat_activity` karşılıklarını.
- **Anlar:** Aynı SQL'in neden iki motorda farklı sonuç verdiğini — iki motor da düz `SELECT`'te **snapshot** okur; ama **kilitli okuma ve yazma** anında PG çakışmayı hata (`40001`) ile, InnoDB **next-key kilit** ve **current read** ile ele alır; aynı seviye adı, farklı mekanizma, farklı bedel.
- **Uygular:** Her iki motorda bloke olmuş bir işlemi teşhis eder; kimin kimi beklettiğini ve hangi kaynağı beklediğini bulur.
- **Analiz eder:** Bir eşzamanlılık hatasının kök nedeninin izolasyon seviyesi mi, kilit modu mu, yoksa uygulama mantığı mı olduğunu ayırır.
- **Değerlendirir:** PG'de yazılmış bir eşzamanlılık desenini MySQL'e taşırken hangi varsayımların kırılacağını öngörür (ve tersi).
- **Yeni durumda üretir:** İki motorda da doğru çalışan, taşınabilir bir eşzamanlılık deseni tasarlar.

---

### 2. NEDEN BU MODÜL VAR?

[M13a](M13a_transaction_acid_izolasyon.md), [M13b](M13b_mvcc_icten_disa.md) ve [M14](M14_kilitler_deadlock.md) boyunca ölçülen her davranış **tek motorda** ölçüldü ve karşı motora dair birkaç iddia not düşülüp bırakıldı. Bu modül o defteri kapatıyor.

Somut acı şu: bir ekip PostgreSQL'de yazılmış bir sipariş servisini MySQL'e taşıyor. Kod satır satır aynı, izolasyon seviyesi hiçbir yerde yazılmamış, testler yeşil. Üretimde iki hafta sonra iki şey oluyor — bazı raporlar "eski" veri gösteriyor ve daha önce hiç görülmemiş `ERROR 1205 Lock wait timeout` hataları başlıyor. Hiçbir sorgu değişmedi. Değişen tek şey, **hiç yazılmamış olan varsayılan** ve altındaki kilit mekanizması.

Bu modül o iki haftayı bir saate indiriyor.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

İki motor da MVCC kullanır ve ikisi de aynı ANSI izolasyon seviyelerini **isimlendirir**. Ama isim aynılığı davranış aynılığı değildir; üç kök fark var:

**(a) Varsayılan farklı.** PG `read committed`, MySQL `REPEATABLE READ`. İzolasyon seviyesini hiç yazmayan bir uygulama, iki motorda **farklı anomali kümesine** maruz kalır. Bu bir yapılandırma detayı değil, semantik bir farktır.

**(b) Phantom'a karşı savunma farklı — ama yalnız kilitli okumada.** Düz `SELECT`'te iki motor da **snapshot** okur: PG `REPEATABLE READ` işlem başındaki görüntüyü, InnoDB `REPEATABLE READ` ilk okumada kurulan görüntüyü (**consistent read**) kullanır; ikisi de başkasının eklediği satırı *görmez* ve eklemesini *engellemez*. Fark **kilitli okuma** (`SELECT ... FOR UPDATE/FOR SHARE`) ve **DML**'de başlar: InnoDB orada snapshot'ı değil, **en son commit'li hâli** okur (**current read**) ve taradığı kayıtlarla aralarındaki boşluklara **next-key lock** koyar — kimse o aralığa satır ekleyemez (Örnek 5). PG kilitli okumada da yalnız var olan satırları kilitler; boşluk kilitlemez, yazarı bloke etmez.

**(b′) Eşzamanlı güncellemede davranış farklı.** PG `REPEATABLE READ`'de, snapshot'tan sonra başka bir işlemin değiştirip commit ettiği satırı `UPDATE` etmeye çalışırsan **`ERROR: could not serialize access due to concurrent update` (40001)** alırsın — işlem tekrar denenmelidir ([M13a](M13a_transaction_acid_izolasyon.md)). InnoDB `REPEATABLE READ` aynı durumda **hata vermez**: `UPDATE` current read ile en yeni değeri okuyup üzerine yazar. Uygulama değeri önce düz `SELECT` ile (snapshot'tan) okuyup sonra `UPDATE ... SET bakiye = <okunan + 100>` yazıyorsa, araya giren commit **sessizce kaybolur (lost update)**. PG'de bu desen hata ile durur; MySQL'de ancak `SELECT ... FOR UPDATE` ya da `SET bakiye = bakiye + 100` (göreli güncelleme) ile korunur. Taşıma sırasında en sık kırılan varsayım budur.

**(c) Eski sürümün yeri farklı.** PG eski satır sürümlerini **tablonun kendi sayfalarında** tutar → tablo şişer, `VACUUM` temizler. InnoDB eski sürümleri **undo log'da** tutar → tablo şişmez, undo şişer, **purge** temizler. "InnoDB şişmez" yanlış bir rahatlamadır: aynı hastalık, farklı organ.

**Anahtar sezgi:** İki motor da aynı garantileri verir, farklı mekanizmalarla. Taşıma sırasında kırılan şey garanti değil, **garantinin bedeli** — kimin bloke olduğu, neyin şiştiği ve hatanın hangi katmanda görüldüğü.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
ANSI SQL dört izolasyon seviyesi tanımlar (`READ UNCOMMITTED`, `READ COMMITTED`, `REPEATABLE READ`, `SERIALIZABLE`) ve her birinin **hangi anomaliye izin verdiğini** belirtir — ama uygulamayı (kilit mi, snapshot mı) belirtmez. Standart ayrıca varsayılanı `SERIALIZABLE` olarak tanımlar; **iki motor da bu varsayılanı uygulamaz.** Gap lock, next-key lock, insert intention lock standartta **yoktur**; InnoDB'ye özgü uygulama detaylarıdır.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- Varsayılan `read committed`. `REPEATABLE READ` = snapshot isolation, **phantom'ı da önler** (standarttan katı). Tek boşluk: write skew → `SERIALIZABLE` (SSI, iyimser, sonda `40001` ile iptal).
- `READ UNCOMMITTED` **kabul edilir ve raporlanır** ama `READ COMMITTED` gibi davranır.
- Satır kilidi satırın `xmax` alanında yaşar; `pg_locks`'ta **satır girdisi yoktur** ([M14](M14_kilitler_deadlock.md)). Teşhis `pg_stat_activity.wait_event` ve `pg_blocking_pids()` üzerinden yapılır.
- Eski sürümler tabloda; temizlik `VACUUM`; şişme teşhisi `n_dead_tup` + `backend_xmin`.

#### 4.3 MySQL / InnoDB Davranışı [MySQL]
- Varsayılan `REPEATABLE READ`. Düz `SELECT` **consistent read**'tir (snapshot, kilitsiz). Kilitli okuma ve DML **current read**'tir (en son commit'li değer) ve phantom'ı **next-key lock** ile önler.
- RR'de eşzamanlı güncellenmiş satıra `UPDATE` **hata vermez** (PG `40001` verir); düz `SELECT` + mutlak `UPDATE` deseni **lost update** üretebilir. Kaynak: MySQL 8.4 Reference Manual, *Consistent Nonlocking Reads* ve *Locking Reads* bölümleri (bu modülün MySQL çıktıları yazarın MySQL 8.4 kurulumundan alınmıştır).
- `READ UNCOMMITTED` **gerçek dirty read** yapar.
- `SERIALIZABLE` kilit tabanlıdır (kötümser): düz `SELECT`'leri örtük olarak `LOCK IN SHARE MODE`'a çevirir.
- Satır kilitleri `performance_schema.data_locks`'ta **satır değeriyle birlikte** görünür; bekleme `data_lock_waits`'te.
- Eski sürümler undo log'da; temizlik **purge** (asenkron); şişme teşhisi `INNODB_METRICS.trx_rseg_history_len` + `INNODB_TRX`.
- `innodb_lock_wait_timeout` varsayılanı **50 sn** (PG'nin `lock_timeout`'u varsayılan **0 = sınırsız**).

#### 4.4 SQLite Davranışı [SQLite]
Karşılaştırmaya **kontrast** olarak girer, ölçüm tekrarlanmaz: izolasyon seviyesi kavramı yoktur (`SET TRANSACTION ISOLATION LEVEL` → Parse error), `FOR UPDATE` yoktur, **tek yazıcı** olduğu için deadlock **oluşamaz**; eşzamanlılık `BEGIN DEFERRED/IMMEDIATE/EXCLUSIVE` + `busy_timeout` ile yönetilir. Üçü de [M13a](M13a_transaction_acid_izolasyon.md) ve [M14](M14_kilitler_deadlock.md)'te ölçüldü; bu modül onlara atıf verir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

**Tezgah (iki motorda simetrik, `id` değerleri kasıtlı boşluklu):**

```sql
-- PostgreSQL: test_cmp02 ŞEMASI          -- MySQL: test_cmp02 VERİTABANI
CREATE TABLE hesap (id int PRIMARY KEY, sahip text NOT NULL, bakiye int NOT NULL);
INSERT INTO hesap VALUES (1,'ali',1000),(5,'veli',1000),(10,'ayse',1000);
```
```
PG   : 1:1000 5:1000 10:1000
MySQL: 1:1000 5:1000 10:1000
```

Boşluklar (`2-4`, `6-9`) kasıtlıdır — gap lock ancak boşluk varsa gözlenebilir.

---

#### BÖLÜM A — VARSAYILAN SEVİYE: AYNI KOD, ZIT DAVRANIŞ

```sql
-- [Örnek 1]: İzolasyon seviyesi HİÇ YAZILMADAN, iki motorda aynı senaryo
-- Oturum A: oku → bekle → tekrar oku
BEGIN;                                  -- MySQL: START TRANSACTION;
  SELECT bakiye FROM hesap WHERE id=1;  -- 1. okuma
  -- (bu sırada B: UPDATE hesap SET bakiye=7777 WHERE id=1;  + COMMIT)
  SELECT bakiye FROM hesap WHERE id=1;  -- 2. okuma
COMMIT;
```

**Çıktı — PostgreSQL 17.10:**
```
     an     | bakiye 
 A 1. okuma |   1000
     an     | bakiye 
 A 2. okuma |   7777
```

**Çıktı — MySQL 8.4.10:**
```
+------------+--------+          +------------+--------+
| an         | bakiye |          | an         | bakiye |
+------------+--------+          +------------+--------+
| A 1. okuma |   1000 |          | A 2. okuma |   1000 |
+------------+--------+          +------------+--------+

(A bittikten sonra) SELECT bakiye FROM hesap WHERE id=1;  ->  7777
```

**Yorum:** Tek satır izolasyon kodu yazılmadan, **aynı senaryo iki motorda zıt sonuç veriyor.** PG'de non-repeatable read *oldu* (1000 → 7777), MySQL'de *olmadı* (1000 → 1000). Ve MySQL'in okuduğu değer bayat değil **tutarlı**: B'nin yazdığı 7777 gerçekten kalıcı, A sadece kendi snapshot'ını görüyor.

Buradaki tuzak ince: MySQL'de çalışan bir "önce oku, sonra karar ver" kodu PG'de **aynı işlem içinde farklı iki değer** görebilir.

---

```sql
-- [Örnek 2]: KONTROL — fark motordan mı, varsayılandan mı?
-- PG'yi açıkça RR yap, MySQL'i açıkça RC yap; roller takas olmalı.
BEGIN ISOLATION LEVEL REPEATABLE READ;                        -- PG
SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED;       -- MySQL
```

**Çıktı:**
```
=== KONTROL 1: PG ACIKCA REPEATABLE READ ===
 A 1. okuma |   1000
 A 2. okuma |   1000          <-- MySQL'in varsayilan davranisi

=== KONTROL 2: MySQL ACIKCA READ COMMITTED ===
| A 1. okuma |   1000 |
| A 2. okuma |   7777 |        <-- PG'nin varsayilan davranisi
```

**Yorum:** Roller **tam takas oldu**. Yani Örnek 1'deki fark motorların yeteneğinden değil, yalnızca **hiç yazılmamış varsayılandan** geliyor. Bu kontrol deneyi olmadan "PG tutarsız okuma yapar" gibi yanlış ve haksız bir sonuca varılırdı — [M13a](M13a_transaction_acid_izolasyon.md)'nın kuralı: bir eşzamanlılık farkı görüldüğünde **önce deneyin kendisini sorgula**.

**Pratik sonuç:** İzolasyon seviyesine bağımlı kod yazıyorsan onu **açıkça yaz**. Varsayılana güvenmek, taşınabilirliği motorun yapılandırmasına emanet etmektir.

---

```sql
-- [Örnek 3]: READ UNCOMMITTED — ayarın RAPORU ile DAVRANIŞI ayrışıyor mu?
-- A: commit ETMEDEN 55555 yazar, sonra ROLLBACK eder
-- B: READ UNCOMMITTED ile okur
```

**Çıktı — PostgreSQL:**
```
 raporlanan_seviye | b_okudu 
 read uncommitted  |    1000
PG son deger (A ROLLBACK etti): 1000
```

**Çıktı — MySQL:**
```
+-------------------+---------+
| raporlanan_seviye | B_okudu |
+-------------------+---------+
| READ-UNCOMMITTED  |   55555 |
+-------------------+---------+
MySQL son deger (A ROLLBACK etti): 1000
```

**Yorum:** MySQL **hiç commit edilmemiş ve sonradan geri alınmış** bir değeri (55555) okudu — gerçek dirty read. PG aynı isteği kabul etti, `current_setting` ile "read uncommitted" **raporladı**, ama `READ COMMITTED` gibi davrandı.

Bu, [M09](M09_veri_butunlugu.md)'un "sözdizimi kabulü ≠ semantik uygulaması" kuralının izolasyon seviyelerindeki karşılığıdır — ve bir adım ötesi: burada **ayarın kendi raporu bile** davranışı yansıtmıyor. Bir seviyenin gerçekten uygulandığını `SHOW`/`current_setting` ile değil, **davranışsal bir testle** doğrula.

---

#### BÖLÜM B — GAP LOCK: AYNI SQL, AYNI SEVİYE, ZIT SONUÇ

Bu modülün manşeti. Her iki oturum da `REPEATABLE READ`'de; SQL birebir aynı.

```sql
-- [Örnek 4]: A bir ARALIĞI kilitler, B o aralıktaki BOŞLUĞA satır ekler
-- Oturum A
BEGIN ISOLATION LEVEL REPEATABLE READ;      -- MySQL: RR zaten varsayılan
  SELECT id FROM hesap WHERE id BETWEEN 1 AND 10 FOR UPDATE;
  -- (işlemi açık tut)
-- Oturum B
INSERT INTO hesap VALUES (6,'yeni',500);    -- 5 ile 10 arasındaki BOŞLUK
```

**Çıktı — PostgreSQL:**
```
--- A kilit tutarken pg_locks ---
 locktype |      nesne       |     mode     
----------+------------------+--------------
 relation | test_cmp02.hesap | RowShareLock
(1 row)

--- B: INSERT id=6 ---
INSERT 0 1

pg_son_durum: 1,5,6,10
```

**Çıktı — MySQL:**
```
--- B: INSERT id=6 (innodb_lock_wait_timeout=3) ---
ERROR 1205 (HY000) at line 1: Lock wait timeout exceeded; try restarting transaction
>>> B suresi: 4409 ms

son durum: 1,5,10
```

**Yorum:** **Aynı SQL, aynı izolasyon seviyesi, zıt sonuç.** PG'de satır eklendi; MySQL'de ekleme reddedildi. PG'nin `pg_locks` çıktısında tablo düzeyinde tek bir `RowShareLock` var — ne satır ne boşluk kavramı görünüyor. PG phantom'ı snapshot ile önler, bu yüzden **yazarı bloke etmesine gerek yoktur**.

> [!info]- Deney günlüğü (açmak için tıkla)
> **★ SÜREÇ NOTU — ilk koşum YANLIŞ NEGATİF verdi.** İlk denememde A işlemi 4 sn tutuyordu ve B'nin `innodb_lock_wait_timeout` değeri 3 sn'ydi. B ~3 sn bekledi, tam o sırada A commit etti ve **INSERT başarılı oldu** — MySQL sanki gap lock almıyormuş gibi göründü. Deneyi A'yı 8 sn tutacak biçimde tekrarlayınca `ERROR 1205` deterministik olarak geldi. **Zamanlama penceresi ölçümün parçasıdır**; eşzamanlılık deneyinde bekleme süresi ile timeout birbirine yakınsa sonuç yazı-tura olur ([M13a](M13a_transaction_acid_izolasyon.md) T10 ve [M14](M14_kilitler_deadlock.md)'ün tekrarı).

---

```sql
-- [Örnek 5]: MEKANİZMA — B beklerken InnoDB kilit tablosu
SELECT ENGINE_TRANSACTION_ID AS trx, LOCK_TYPE, LOCK_MODE, LOCK_STATUS, LOCK_DATA
FROM performance_schema.data_locks ORDER BY LOCK_STATUS DESC, trx, LOCK_DATA;
```

**Çıktı:**
```
+-------+-----------+------------------------+-------------+------------------------+
| trx   | LOCK_TYPE | LOCK_MODE              | LOCK_STATUS | LOCK_DATA              |
+-------+-----------+------------------------+-------------+------------------------+
| 13363 | RECORD    | X,GAP,INSERT_INTENTION | WAITING     | 10                     |
| 13362 | TABLE     | IX                     | GRANTED     | NULL                   |
| 13362 | RECORD    | X                      | GRANTED     | 1                      |
| 13362 | RECORD    | X                      | GRANTED     | 10                     |
| 13362 | RECORD    | X                      | GRANTED     | 5                      |
| 13362 | RECORD    | X                      | GRANTED     | supremum pseudo-record |
| 13363 | TABLE     | IX                     | GRANTED     | NULL                   |
+-------+-----------+------------------------+-------------+------------------------+
```
```
+--------+-----------+-----------------+-----------------------------------------+
| trx_id | trx_state | trx_rows_locked | sorgu                                   |
+--------+-----------+-----------------+-----------------------------------------+
|  13363 | LOCK WAIT |               1 | INSERT INTO hesap VALUES (6,'yeni',500) |
|  13362 | RUNNING   |               4 | SELECT SLEEP(9) INTO @x                 |
+--------+-----------+-----------------+-----------------------------------------+
```

**Yorum — çatışma tam olarak burada okunuyor:**

- **A (`trx 13362`)** dört `RECORD X` kilidi tutuyor: `1`, `5`, `10` ve `supremum pseudo-record`. `data_locks`'ta çıplak `X`, **next-key lock** demektir: kaydın kendisi **ve kendinden önceki boşluk**. `supremum` ise "son kayıttan sonsuza kadar" olan boşluğu temsil eden sanal kayıttır. Yani A yalnız üç satırı değil, `1`'den sonsuza kadar olan **aralığın tamamını** kilitlemiş durumda — `trx_rows_locked = 4`.
- **B (`trx 13363`)** `X,GAP,INSERT_INTENTION` kilidini **`WAITING`** durumunda bekliyor, hedef `LOCK_DATA = 10`. Insert intention lock, "şu boşluğa satır ekleyeceğim" niyetini bildirir ve A'nın `10` üzerindeki next-key kilidiyle — yani `(5,10]` boşluğuyla — çakışır.

`id=6` fiziksel olarak var olmayan bir satır; **kilitlenen şey satır değil, satırın olmadığı yer.** PG'de kilitlenebilecek böyle bir nesne yoktur, çünkü PG phantom'ı okuma tarafında (snapshot) çözer.

---

#### BÖLÜM C — KİLİT GÖRÜNÜRLÜĞÜ: İKİ FARKLI TEŞHİS AKIŞI

Aynı çatışmayı (iki oturum **aynı satırı** güncellemek istiyor) her iki motorda teşhis edelim.

```sql
-- [Örnek 6]: PG — satır kilidi kataloğda GÖRÜNMEZ
-- A: SELECT ... WHERE id=5 FOR UPDATE (işlem açık) · B: UPDATE ... WHERE id=5
SELECT locktype, relation::regclass AS nesne, mode, granted
FROM pg_locks WHERE relation='test_cmp02.hesap'::regclass;
```

**Çıktı:**
```
 locktype |      nesne       |       mode       | granted 
----------+------------------+------------------+---------
 tuple    | test_cmp02.hesap | ExclusiveLock    | t
 relation | test_cmp02.hesap | RowExclusiveLock | t
 relation | test_cmp02.hesap | RowShareLock     | t
(3 rows)
```
```
 pid  | state  | wait_event_type |  wait_event   |                   sorgu                    
------+--------+-----------------+---------------+--------------------------------------------
 1221 | active | Timeout         | PgSleep       | BEGIN; SELECT id FROM test_cmp02.hesap WHE
 1224 | active | Lock            | transactionid | BEGIN; UPDATE test_cmp02.hesap SET bakiye=
(2 rows)
```

**Yorum:** `pg_locks` **hangi satırın kilitli olduğunu söylemiyor.** Görünen üç kilidin ikisi tablo düzeyinde (`RowShareLock` = A'nın `FOR UPDATE`'i, `RowExclusiveLock` = B'nin `UPDATE`'i); `tuple ExclusiveLock` ise satır kilidinin kendisi değil, o satır için **kuyruğa girme** kilididir. Gerçek satır kilidi [M14](M14_kilitler_deadlock.md)'te ölçüldüğü gibi satırın `xmax` alanında yaşar ve katalogda yoktur.

Bu yüzden PG'de teşhis **beklemeye** bakar: `wait_event_type='Lock'`, `wait_event='transactionid'` — B bir satırı değil, **A'nın işlem kimliğini** bekliyor.

```sql
-- [Örnek 7]: Pratik teşhis — "kim kimi bekletiyor?"
-- PG
SELECT pid AS bekleyen, pg_blocking_pids(pid) AS engelleyenler, LEFT(query,38) AS sorgu
FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0;

-- MySQL
SELECT REQUESTING_ENGINE_TRANSACTION_ID AS bekleyen, BLOCKING_ENGINE_TRANSACTION_ID AS engelleyen,
       (SELECT LOCK_DATA FROM performance_schema.data_locks d
        WHERE d.ENGINE_LOCK_ID = w.REQUESTING_ENGINE_LOCK_ID) AS beklenen_satir
FROM performance_schema.data_lock_waits w;
```

**Çıktı — PostgreSQL:**
```
 bekleyen | engelleyenler |                 sorgu                  
----------+---------------+----------------------------------------
     1257 | {1254}        | BEGIN; UPDATE test_cmp02.hesap SET bak
```

**Çıktı — MySQL:**
```
+----------+------------+----------------+
| bekleyen | engelleyen | beklenen_satir |
+----------+------------+----------------+
|    13365 |      13364 | 5              |
+----------+------------+----------------+
```

**Yorum:** İkisi de "kim kimi bekletiyor"u cevaplıyor ama **farklı çözünürlükte**. PG PID verir (`1254` engelliyor) — hangi satır olduğunu bulmak için sorgu metnine bakmak gerekir. MySQL hem işlem kimliğini hem **beklenen satırın değerini** (`5`) verir.

Pratik sonuç: MySQL'de kilit teşhisi daha doğrudan; PG'de daha az ayrıntılı ama `pg_blocking_pids()` zincirin tamamını (A→B→C) tek çağrıda verdiği için kuyruk analizi daha kolaydır. İkisi rakip değil, farklı sorulara iyi cevap veren araçlar.

---

#### BÖLÜM D — DEADLOCK: AYNI SENARYO, İKİ POLİTİKA

[M14](M14_kilitler_deadlock.md) deadlock'u yalnız PG'de ölçmüş, MySQL tarafını [CMP-02](CMP02_izolasyon_mvcc_farklari.md)'ye bırakmıştı. Aynı tezgahta, aynı kod şekliyle ölçüyoruz.

```sql
-- [Örnek 8]: Ters sırada kilitleme — klasik deadlock
-- Oturum A                                  -- Oturum B
BEGIN;                                       BEGIN;
  UPDATE hesap SET bakiye=bakiye-1 WHERE id=1;   UPDATE hesap SET bakiye=bakiye-1 WHERE id=10;
  <1 sn bekle>                                   <1 sn bekle>
  UPDATE hesap SET bakiye=bakiye-1 WHERE id=10;  UPDATE hesap SET bakiye=bakiye-1 WHERE id=1;
COMMIT;                                      COMMIT;
```

**Çıktı — MySQL (3 koşum):**
```
  A: ERROR 1213 (40001) at line 2: Deadlock found when trying to get lock; try restarting transaction
kosum 1: toplam 1017 ms
  B: ERROR 1213 (40001) ...
kosum 2: toplam 1011 ms
  B: ERROR 1213 (40001) ...
kosum 3: toplam 1012 ms

son bakiyeler: 1:997 5:1000 10:997
```

**Çıktı — PostgreSQL (3 koşum, `deadlock_timeout = 1s`):**
```
  B: ERROR:  deadlock detected
kosum 1: toplam 2029 ms
  A: ERROR:  deadlock detected
kosum 2: toplam 2026 ms
  B: ERROR:  deadlock detected
kosum 3: toplam 2025 ms

son bakiyeler: 1:997 5:1000 10:997
```

**Yorum — üç bulgu:**

**(1) Kurban ikisinde de BELİRLENİMSİZ.** MySQL `A, B, B`; PG `B, A, B`. [M14](M14_kilitler_deadlock.md) PG için "kurban değişkendir" demişti; MySQL'in belgelenmiş politikası "daha az satır değiştiren işlemi seç"tir, ama bu tezgahta iki işlem **simetrik** olduğu için politika bir tercih üretemiyor ve sonuç yine değişken çıkıyor. Tek koşumla ölçseydim "MySQL hep A'yı öldürür" gibi yanlış bir kural yazacaktım.

**(2) Tespit gecikmesi bir büyüklük mertebesi farklı.** İki tarafta da uyku 1000 ms. MySQL toplamı **1011–1017 ms** → tespit ~**11–17 ms**, yani pratikte anında. PG toplamı **2025–2029 ms** → tespit ~**1025–1029 ms**, yani tam olarak `deadlock_timeout` kadar. Sebep tasarım tercihi: InnoDB her kilit beklemesinde wait-for grafiğini **hemen** kontrol eder; PG grafiği taramayı `deadlock_timeout` kadar erteler, çünkü normal (deadlock olmayan) beklemelerde bu tarama boşa maliyettir. [M14](M14_kilitler_deadlock.md) bu ~1.03 s'lik sabit bileşeni ölçmüştü; buradaki ölçüm onu bağımsız olarak doğruluyor. **Ölçüm notu:** iki taraf farklı istemcilerle (`mysql` ve `psql`) zamanlandı; bu yüzden milisaniyelik farkları oranlamak ("60×") anlamlı değildir. Anlamlı olan, PG tarafındaki ~1 s'nin bir **ayar** (`deadlock_timeout`) olmasıdır: değeri düşürürsen fark da küçülür ([M14](M14_kilitler_deadlock.md) S5).

**(3) Sonuç bütünlüğü ikisinde de korundu.** Üç koşumun her birinde **tam olarak bir** işlem hayatta kaldı: `1000 - 3 = 997`, iki hesapta da. Deadlock veri kaybettirmez; kurban tamamen geri alınır.

```sql
-- [Örnek 9]: Adli rapor — aynı olay, iki farklı yerde
SHOW ENGINE INNODB STATUS\G     -- MySQL
```

**Çıktı — MySQL (`LATEST DETECTED DEADLOCK` bölümü, kısaltıldı):**
```
*** (1) TRANSACTION:
TRANSACTION 13384, ACTIVE 1 sec starting index read
LOCK WAIT 3 lock struct(s), heap size 1128, 2 row lock(s), undo log entries 1
UPDATE hesap SET bakiye=bakiye-1 WHERE id=10

*** (1) HOLDS THE LOCK(S):
RECORD LOCKS space id 98 page no 4 ... index PRIMARY of table `test_cmp02`.`hesap`
trx id 13384 lock_mode X locks rec but not gap
 0: len 4; hex 80000001; asc     ;;
 3: len 3; hex 616c69; asc ali;;

*** (1) WAITING FOR THIS LOCK TO BE GRANTED:
RECORD LOCKS ... trx id 13384 lock_mode X locks rec but not gap waiting
 0: len 4; hex 8000000a; asc     ;;
 3: len 4; hex 61797365; asc ayse;;

*** (2) TRANSACTION:
TRANSACTION 13383, ACTIVE 1 sec starting index read
UPDATE hesap SET bakiye=bakiye-1 WHERE id=1
...
*** WE ROLL BACK TRANSACTION (2)
```

**Çıktı — PostgreSQL (istemciye dönen tam hata):**
```
ERROR:  deadlock detected
DETAIL:  Process 1524 waits for ShareLock on transaction 23514; blocked by process 1525.
Process 1525 waits for ShareLock on transaction 23513; blocked by process 1524.
HINT:  See server log for query details.
CONTEXT:  while updating tuple (0,35) in relation "hesap"
```

**Yorum:** İki motor da tam bilgi veriyor ama **farklı yerde ve farklı biçimde**:

| | MySQL | PostgreSQL |
|---|---|---|
| İstemciye dönen | Yalnız `ERROR 1213` | Döngünün **tamamı** (`DETAIL`) + `ctid` (`tuple (0,35)`) |
| Ayrıntılı rapor | `SHOW ENGINE INNODB STATUS` | Sunucu günlüğü |
| Satır içeriği | **Var** (hex + ascii: `ali`, `ayse`) | Yok (yalnız `ctid`) |
| Kaç olay saklanır | **Yalnız SONUNCUSU** (`LATEST DETECTED DEADLOCK`) | Günlüğe **her biri** yazılır |
| Kurban ilanı | `*** WE ROLL BACK TRANSACTION (2)` | Örtük (hatayı alan taraf kurbandır) |

Operasyonel sonuç kritik: MySQL'de yalnız **son** deadlock saklanır — arka arkaya iki deadlock olursa ilki kaybolur. Sistematik izleme istiyorsan `innodb_print_all_deadlocks=ON` ile hata günlüğüne yazdırmak gerekir. PG'de her deadlock zaten günlüktedir. Ama PG'nin istemci hatası MySQL'inkinden **daha zengindir**: döngüyü ve satırın fiziksel adresini doğrudan verir; MySQL'de uygulama tarafında yalnız "deadlock oldu" bilgisi vardır.

`lock_mode X locks rec but not gap` satırına dikkat: burada eşitlikle (`WHERE id=1`) tek kayıt hedeflendiği için InnoDB **gap lock almadı** — Örnek 5'teki `X` (next-key) ile karşılaştır. Gap lock InnoDB'nin her zaman yaptığı bir şey değil; **aralık taramasına** özgüdür.

---

#### BÖLÜM E — MVCC ŞİŞMESİ: AYNI HASTALIK, FARKLI ORGAN

[M13b](M13b_mvcc_icten_disa.md) PG'yi ölçmüş, MySQL için "undo şişer" iddiasını not düşmüştü. Simetrik tezgah: 50.000 satır, ~7 MB, açık bir uzun işlem temizliği engellerken tam tablo `UPDATE`'leri.

```sql
-- [Örnek 10]: Uzun açık işlem + tekrarlı tam tablo UPDATE
-- Engelleyici oturum:
BEGIN ISOLATION LEVEL REPEATABLE READ; SELECT count(*) FROM sisme;   -- PG
START TRANSACTION WITH CONSISTENT SNAPSHOT; SELECT count(*) FROM sisme;  -- MySQL
-- Diğer oturum: UPDATE sisme SET v=v+1;  (tekrarlı)
```

**Çıktı — PostgreSQL (5 UPDATE, işlem açıkken):**
```
 tablo | olu_satir_sayaci 
-------+------------------
 40 MB |           250000
```
```
--- açık işlem VARKEN VACUUM ---
tuples: 0 removed, 300000 remain, 250000 are dead but not yet removable
removable cutoff: 23517, which was 5 XIDs old when operation ended

--- oturum kapandı, AYNI VACUUM tekrar ---
pages: 0 removed, 5173 remain, 5173 scanned (100.00% of total)
tuples: 250000 removed, 50000 remain, 0 are dead but not yet removable

VACUUM sonrasi tablo: 40 MB
```

**Çıktı — MySQL (10 UPDATE, işlem açıkken; `history_len` temiz tabandan):**
```
purge boşalması bekleniyor...
13 13 13 13 13 13 13 13 13 13 13 0        <-- ~55 sn 13'te sabit, sonra ANIDA 0
TABAN history_len=0

10 UPDATE sonrası (işlem AÇIK): history_len=11

işlem kapandı; purge izleniyor:
12 12 12 12 12 12                          <-- 30 sn boyunca boşalmadı
```
```
MySQL tablo (18 UPDATE sonrası): 7.5 MB   satir: 50000
PG    tablo ( 5 UPDATE sonrası): 40 MB    satir: 50000
```

**Yorum — bu tablo modülün en pratik sonucu:**

| | PostgreSQL | MySQL / InnoDB |
|---|---|---|
| Eski sürüm nerede? | **Tablonun kendi sayfalarında** | **Undo log'da** |
| Tablo boyutu | 6904 kB → **40 MB** (~5.9x, 5 UPDATE) | **7.5 MB → 7.5 MB** (sabit, 18 UPDATE) |
| Şişme metriği | `n_dead_tup` = 250000 | `trx_rseg_history_len` = 0 → 11 |
| Açık işlemin etkisi | `VACUUM`: *"250000 dead but **not yet removable**"* | purge ilerleyemez, `history_len` birikir |
| Temizlik nasıl tetiklenir? | `VACUUM` — **elle çağrılabilir**, senkron | **purge thread** — çağrılamaz, asenkron |
| Temizlik dosyayı küçültür mü? | **HAYIR** (40 MB'ta kaldı) → `VACUUM FULL`/`pg_repack` | Tablo zaten şişmedi; undo tablespace ayrı yönetilir |

**"InnoDB şişmez" yanlış bir rahatlamadır** — bu ölçümde tablo gerçekten şişmedi, ama şişen yer değişti: `history_len` 0'dan 11'e çıktı ve **işlem kapandıktan sonra 30 saniye boyunca boşalmadı**. Tabanı ölçerken de aynı davranış görüldü: `history_len` 55 saniye boyunca 13'te sabit kaldı, sonra bir anda 0'a düştü. Purge **kümeli ve gecikmelidir**; PG'nin `VACUUM`'u gibi "şimdi çalıştır" diyemezsin.

Operasyonel sonuç: iki motorda da **teşhisin ilk adımı aynı** — açık uzun işlem var mı? (`pg_stat_activity.backend_xmin` ↔ `INNODB_TRX`). Ama izlenecek metrik ve alınacak aksiyon farklı: PG'de tablo boyutu + `n_dead_tup`, MySQL'de `history_len` + undo tablespace boyutu.

> **Süreç notu:** `history_len` ilk iki ölçümümde anlamlı bir sinyal vermedi (14 → 10 → 13). Sebep, önceki deneyin purge'ünün hâlâ boşalıyor olmasıydı — yani **taban kirliydi**. `history_len` 0'a düşene kadar beklenip ölçüm tekrarlanınca sinyal netleşti (0 → 11). Asenkron bir sayaçla çalışırken tabanın gerçekten taban olduğunu doğrulamadan delta raporlanmaz ([M13b](M13b_mvcc_icten_disa.md)'nin `n_dead_tup` dersinin kardeşi: **sayaç fiziksel gerçeklik değildir**).

---

#### BÖLÜM F — KUYRUK DESENİ: `SKIP LOCKED` İKİ MOTORDA

[M18b](M18b_capstone_analitik_tuning.md) `SKIP LOCKED`'ı PG'de ölçmüş (ikinci işçi `2042 ms → 39 ms`, 4 işçi `~3.4x`), MySQL tarafı için "`SKIP LOCKED` var ama gap lock'un etkisi ölçülmedi" notunu bırakmıştı. Bu bölüm o soruyu cevaplıyor.

**Tezgah:** `kuyruk(id PK, durum)`, 10 satır.

```sql
-- [Örnek 11]: Tüketici üreticiyi bloke ediyor mu?
-- İŞÇİ (işlemi açık tutar)
BEGIN;  SELECT id FROM kuyruk WHERE durum='acik' ORDER BY id LIMIT 1 FOR UPDATE SKIP LOCKED;
-- ÜRETİCİ (aynı anda)
INSERT INTO kuyruk (id) VALUES (11);
```

**Çıktı — MySQL, tüm satırlar `acik` (tarama ilk satırda durur):**
```
  >>> uretici suresi: 9 ms
+-------+-----------+-------------+-----------+
| trx   | LOCK_MODE | LOCK_STATUS | LOCK_DATA |
+-------+-----------+-------------+-----------+
| 13506 | X         | GRANTED     | 1         |
+-------+-----------+-------------+-----------+
```

**Çıktı — MySQL, ilk 9 satır `alindi` (tarama 9 satırı GEÇMEK zorunda):**
```
kuyruk durumu: 1:alindi 2:alindi ... 9:alindi 10:acik

  >>> uretici suresi: 8 ms
+-------+-----------+-------------+-----------+
| trx   | LOCK_MODE | LOCK_STATUS | LOCK_DATA |
+-------+-----------+-------------+-----------+
| 13516 | X         | GRANTED     | 1         |
| 13516 | X         | GRANTED     | 10        |
| 13516 | X         | GRANTED     | 2         |
...      (1'den 10'a kadar ONUNU DA)          |
+-------+-----------+-------------+-----------+
```

**Yorum (1):** Üretici **iki durumda da engellenmedi** (8–9 ms). Sebep `LIMIT 1`: tarama eşleşen ilk satırda durduğu için `10`'dan sonraki boşluk (`supremum`) kilitlenmiyor ve `id=11` oraya rahatça giriyor. Otomatik artan kimliklerle çalışan bir kuyrukta yeni işler **hep taranan aralığın dışına** düşer — bu yüzden MySQL'de kuyruk deseni pratikte üreticiyi bloke etmez.

**Yorum (2) — ama bedel kilit hacminde.** İkinci ölçümde işçi **tek bir iş almak için on satırın hepsini** kilitledi (`1`'den `10`'a). Bu, PG'de olmayan bir maliyettir ve doğrudan gözlenebilir:

```sql
-- [Örnek 12]: İşçi iş alırken, başkası GEÇİLEN bir satırı (id=5) güncelleyebilir mi?
UPDATE kuyruk SET durum='iptal' WHERE id=5;
```

**Çıktı:**
```
--- PostgreSQL ---
  PG: UPDATE 1
  >>> PG suresi: 22 ms

--- MySQL ---
  MySQL: ERROR 1205 (HY000): Lock wait timeout exceeded; try restarting transaction
  >>> MySQL suresi: 3010 ms
```

**Yorum — [M18b](M18b_capstone_analitik_tuning.md)'nin açık sorusunun cevabı:** Aynı kuyruk kodu, aynı `SKIP LOCKED`, aynı izolasyon seviyesi → **PG geçilen satırı kilitlemez, InnoDB kilitler.** PG'de `FOR UPDATE ... LIMIT 1` tam olarak **döndürdüğü satırı** kilitler; InnoDB ise taramada **dokunduğu her kaydı** next-key lock ile kilitler.

Üretimdeki anlamı şu: MySQL'de bir kuyruk tablosu işlenmiş satır biriktirdikçe, her yeni iş talebi giderek **daha çok satırı** kilitler ve o satırlarla ilgisiz işlemleri (iptal, yeniden kuyruğa alma, raporlama `FOR UPDATE`'leri) bloke etmeye başlar. Bu, PG'den taşınan bir kuyruk servisinde "MySQL'de aynı kod neden yavaşladı?" sorusunun tipik cevabıdır.

**Savunma (MySQL tarafında):** (a) işlenmiş satırları kuyruk tablosundan **taşı/sil** ki tarama kısa kalsın · (b) `durum` üzerine index koy ki tarama `alindi` satırlarını hiç dokunmadan atlasın · (c) mümkünse `READ COMMITTED`'a geç — bu seviyede InnoDB gap lock almaz ve eşleşmeyen satırların kilidini serbest bırakır.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle: iki motorun varsayılanını gör.**
```sql
SHOW default_transaction_isolation;                                   -- PG
SELECT @@transaction_isolation, @@innodb_lock_wait_timeout;           -- MySQL
SHOW lock_timeout; SHOW deadlock_timeout;                             -- PG
```
```
PG   : read committed · lock_timeout = 0 (SINIRSIZ) · deadlock_timeout = 1s
MySQL: REPEATABLE-READ · innodb_lock_wait_timeout = 50
```
Gözlem: PG bekleme süresinde **sınırsız**, MySQL'de 50 sn tavan var. [M14](M14_kilitler_deadlock.md)'ün kuralı burada motor farkıyla birleşiyor — PG'de üretim DDL'i `lock_timeout` olmadan çalıştırılmaz, çünkü varsayılan koruma **yoktur**.

**SV2 — Modifiye Et & Hipotez Kur.**
Örnek 4'ü (gap lock) tekrarla, ama MySQL oturumunu **`READ COMMITTED`**'a al. **Önce tahmin et:** `INSERT id=6` geçer mi? Sonra çalıştır ve `data_locks` çıktısını Örnek 5'le karşılaştır — `X` (next-key) kilitleri `X,REC_NOT_GAP`'e dönüşmüş mü?

**SV3 — Sıfırdan Yaz.**
Bir "bakiye transferi" işlemi yaz (iki `UPDATE`, ters sırada çalışırsa deadlock üretir). Görevler: (a) iki motorda da deadlock üret, **üçer koşum**, kurbanı kaydet · (b) `ORDER BY id` ile kilit sırasını sabitleyip deadlock'u sıfıra indir ([M14](M14_kilitler_deadlock.md)'ün kuralı) · (c) her iki motorda da toplam bakiyenin korunduğunu **ayrı bir sorguyla** doğrula ([M13a](M13a_transaction_acid_izolasyon.md)'nın "toplamı ölç" dersi).

**SV4 — Üretim Senaryosu (ZORUNLU):**

Elinde PostgreSQL'de çalışan bir iş kuyruğu servisi var ([M18b](M18b_capstone_analitik_tuning.md)'nin deseni: `ORDER BY oncelik, acilis LIMIT 1 FOR UPDATE SKIP LOCKED` + iş + `COMMIT`). MySQL'e taşınacak.

Teslim edeceklerin:
1. Kodu **değiştirmeden** MySQL'de çalıştır; işçi sayısını 1 ve 4 yapıp süreleri ölç (üçer koşum).
2. Kuyruk tablosuna 1000 işlenmiş (`alindi`) satır ekle ve **aynı ölçümü tekrarla**. Ne değişti? `data_locks`'taki kilit sayısını her iki durumda da raporla.
3. İşçi iş alırken, işlenmiş bir satırı güncellemeye çalış. İki motorda da sonucu ölç (Örnek 12 deseni).
4. Bölüm F'deki üç savunmadan (temizlik / index / `READ COMMITTED`) birini uygula ve **kazancı ölç**.
5. `READ COMMITTED`'a geçtiysen: bu değişikliğin kuyruk dışındaki hangi sorguları etkileyeceğini yaz — çünkü seviye **oturum genelindedir**, yalnız kuyruk sorgusuna özgü değildir.
6. Taşıma notu yaz: bu servis için hangi varsayımlar kırıldı, hangi ayar açıkça yazılmalı?

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

| # | Tuzak | Neden yanlış | Doğrusu | Kanıt |
|---|---|---|---|---|
| T1 | İzolasyon seviyesini yazmamak | Varsayılan motora göre değişir; aynı kod farklı anomali kümesine maruz kalır | Seviyeye bağımlı kodda seviyeyi **açıkça yaz** | Örnek 1: 7777 vs 1000 |
| T2 | Bir motorun "tutarsız" olduğu sonucuna varmak | Fark yetenekte değil varsayılanda olabilir | Kontrol deneyi yap: seviyeleri takas et | Örnek 2: roller tam takas oldu |
| T3 | Seviyenin uygulandığını `SHOW`/`current_setting` ile doğrulamak | PG "read uncommitted" raporlar ama RC gibi davranır | **Davranışsal** test yaz | Örnek 3: 1000 vs 55555 |
| T4 | "RR her yerde aynıdır" varsaymak | PG snapshot ile, InnoDB kilitle önler; biri yazarı bloke etmez, diğeri eder | Phantom savunmasının **mekanizmasını** bil | Örnek 4: `INSERT 0 1` vs `ERROR 1205` |
| T5 | Eşzamanlılık deneyinde timeout'u bekleme süresine yakın seçmek | Sonuç yazı-tura olur; yanlış negatif üretir | Tutucu süreyi timeout'un **belirgin üstünde** tut | Örnek 4 süreç notu: 4 sn/3 sn → yanlış negatif |
| T6 | PG'de kilitli satırı `pg_locks`'ta aramak | Satır kilidi `xmax`'ta yaşar, katalogda yoktur | `pg_stat_activity.wait_event` + `pg_blocking_pids()` | Örnek 6–7 |
| T7 | MySQL'de deadlock geçmişine güvenmek | `LATEST DETECTED DEADLOCK` yalnız **sonuncusunu** tutar | `innodb_print_all_deadlocks=ON` | Örnek 9 |
| T8 | Deadlock kurbanının belirli olduğunu sanmak | İki motorda da simetrik yükte **değişken** çıktı | Her iki taraf da `40001`/`40P01` yakalayıp yeniden denemeli | Örnek 8: `A,B,B` ve `B,A,B` |
| T9 | "InnoDB şişmez" rahatlaması | Tablo şişmez ama undo/`history_len` şişer; purge **çağrılamaz** | `history_len` + undo tablespace izle | Örnek 10: tablo 7.5 MB sabit, `history_len` 0→11 |
| T10 | Asenkron sayaçla kirli tabandan delta raporlamak | Önceki deneyin purge'ü hâlâ boşalıyor olabilir | Tabanın gerçekten taban olduğunu doğrula | Örnek 10 süreç notu: 14→10→13 (gürültü) vs 0→11 (temiz) |
| T11 | `SKIP LOCKED` kuyruğunu MySQL'e olduğu gibi taşımak | InnoDB **geçilen her satırı** kilitler; PG yalnız döndürdüğünü | Kuyruğu kısa tut / `durum` indexle / `READ COMMITTED` | Örnek 12: 22 ms vs `ERROR 1205` |
| T12 | PG'de üretim DDL'ini `lock_timeout` olmadan çalıştırmak | PG varsayılanı **0 = sınırsız**; MySQL'in 50 sn'lik ağı PG'de yok | `SET lock_timeout` zorunlu | SV1 |

---

### 8. GÜVENLİK GÖZÜYLE

İzolasyon farkları doğrudan bir güvenlik açığı değildir, ama **iki dolaylı yolla** güvenliğe dokunur:

**(a) TOCTOU penceresi motora göre değişir — ama hiçbir varsayılan onu kapatmaz.** "Önce kontrol et, sonra yaz" deseni (yetki kontrolü, kota kontrolü, tek-kullanımlık kupon) PG'nin varsayılan `READ COMMITTED`'ında aynı işlem içinde iki okumanın farklı sonuç vermesine izin verir (Örnek 1). MySQL'in `REPEATABLE READ`'i okumaları **tutarlı** kılar ama bu bir güvence değildir: kontrol snapshot'tan (consistent read) okunur, yazma ise en son değere (current read) uygulanır — kontrol ile yazma arasında başkası commit ederse kontrol **bayat** veriyle yapılmış olur ve yazma hata vermeden geçer (§3 (b′)). İki motorda da doğru çözüm aynıdır ve izolasyon seviyesi değildir: kontrolü **sorgunun içine** koy (`WHERE ... AND kullanildi = false`) ve etkilenen satır sayısını denetle — [M13a](M13a_transaction_acid_izolasyon.md)'nın kuralı.

**(b) Kilit tabanlı savunma bir DoS yüzeyidir.** InnoDB'nin gap lock'u, kötü niyetli ya da yalnızca kötü yazılmış bir işlemin **var olmayan satırların** yerini kilitlemesine izin verir; geniş bir aralık `FOR UPDATE`'i tüm tabloya yazmayı durdurabilir (Örnek 5: `supremum` dahil dört kilit, aralığın tamamı). PG'de aynı sorgu hiçbir yazarı durdurmaz. Karşılığında PG'nin zayıf noktası [M13b](M13b_mvcc_icten_disa.md)'de ölçülmüştü: tek bir açık işlem `VACUUM`'u durdurup diski şişirir. **İki motorun DoS yüzeyi farklıdır:** MySQL'de kilit, PG'de şişme.

Her iki motorda da savunma aynı yerden başlar: `idle_in_transaction_session_timeout` (PG) ve uzun işlem izleme (`INNODB_TRX`, MySQL) — uzun açık işlem her iki mimaride de birinci sorundur.

---

### 9. PERFORMANS BOYUTU

Bu modülün performans tezi tek cümle: **aynı garantinin bedeli iki motorda farklı yere düşer.**

| Ölçüm | PostgreSQL | MySQL / InnoDB |
|---|---|---|
| Phantom savunması | Snapshot — yazar **bloke olmaz** | Next-key lock — yazar **bloke olur** (`ERROR 1205`) |
| Aralık `FOR UPDATE`'in yan etkisi | Yok | Aralığın tamamı + `supremum` kilitli |
| Kuyrukta tek iş almanın kilit maliyeti | **1 satır** | **Taranan her satır** (ölçüldü: 10) |
| Deadlock tespit gecikmesi | ~1025–1029 ms (`deadlock_timeout`) | ~11–17 ms (anında) |
| Deadlock'un normal beklemeye maliyeti | Yok (tarama ertelenir) | Her kilit beklemesinde graf kontrolü |
| Aynı iş yükünde tablo boyutu | 6904 kB → **40 MB** | **7.5 MB → 7.5 MB** |
| Şişen yer | Tablo (+ index) | Undo log (`history_len`) |
| Temizlik denetimi | `VACUUM` — **elle çağrılabilir** | purge — **çağrılamaz**, kümeli/gecikmeli |
| Temizlik dosyayı küçültür mü? | Hayır → `VACUUM FULL` / `pg_repack` | Tablo şişmediği için soru doğmaz |

Karar açısından okunuşu: **yazma-ağırlıklı, uzun aralık kilitleri kullanan** bir iş yükü MySQL'de kilit çatışmasıyla; **güncelleme-ağırlıklı, uzun işlemler barındıran** bir iş yükü PG'de şişmeyle cezalandırılır. İkisi de yönetilebilir, ama izlenecek metrik ve alınacak aksiyon farklıdır.

---

### 10. GERÇEK DÜNYA DESENLERİ + KARAR MATRİSİ + TAŞIMA NOTLARI

#### 10.1 Karar matrisi — hangi ayar ne zaman?

| Durum | PostgreSQL | MySQL |
|---|---|---|
| Rapor/analitik, tutarlı anlık görüntü isteniyor | `REPEATABLE READ` (açıkça yaz) | Varsayılan yeterli (RR) |
| OLTP, kısa işlemler, yüksek eşzamanlılık | Varsayılan `READ COMMITTED` | **`READ COMMITTED`'a geç** — gap lock'tan kurtulur |
| İş kuyruğu | `FOR UPDATE SKIP LOCKED` (doğrudan) | `SKIP LOCKED` + `READ COMMITTED` + kuyruğu kısa tut |
| Küme-düzeyi invaryant (write skew riski) | `SERIALIZABLE` (SSI) + `40001` retry | `SERIALIZABLE` (kilit tabanlı, daha pahalı) veya açık `FOR UPDATE` |
| Toplu güncelleme / bakım penceresi | `lock_timeout` **zorunlu**, sonra `VACUUM` planla | `history_len` izle, purge'e zaman tanı |

#### 10.2 Taşıma notları — PG → MySQL

1. **İzolasyon seviyesini açıkça yaz.** Yazmazsan RC'den RR'ye geçmiş olursun (Örnek 1).
2. **Geniş aralık `FOR UPDATE`'lerini daralt.** PG'de zararsız olan `WHERE tarih BETWEEN ...  FOR UPDATE`, MySQL'de o aralığa yazmayı durdurur ve deadlock üretir (Örnek 4–5).
3. **`ERROR 1205` için retry ekle.** PG'de hiç görülmemiş bir hata sınıfıdır; `innodb_lock_wait_timeout`'u da bilinçli ayarla.
4. **Kuyrukları gözden geçir** (Örnek 11–12): işlenmiş satırları temizle, `durum`'u indexle.
5. **İzleme değişir:** `n_dead_tup`/tablo boyutu yerine `history_len`/undo tablespace.

#### 10.3 Taşıma notları — MySQL → PG

1. **RR'den RC'ye düşersin** — "aynı işlemde aynı sorgu aynı sonucu verir" varsayımı kırılır (Örnek 1). Seviyeyi açıkça yaz veya kodu tekrarlı okumaya dayanmayacak biçimde düzelt.
2. **`lock_timeout` ayarla.** PG varsayılanı sınırsızdır; MySQL'in 50 sn'lik güvenlik ağı yoktur (SV1).
3. **`VACUUM`/autovacuum'u planla.** MySQL'de hiç düşünmediğin şişme PG'de birinci operasyonel sorundur (Örnek 10).
4. **Deadlock'lar daha geç tespit edilir** (~1 sn). Kısa işlemlerde bu gecikme kullanıcıya yansıyabilir; `deadlock_timeout`'u düşürmeden önce [M14](M14_kilitler_deadlock.md)'ün uyarısını oku — düşürmek deadlock'u önlemez, her normal beklemeye graf taraması ekler.
5. **Kilit teşhisi araç değiştirir:** `data_locks` → `pg_locks` + `pg_stat_activity` + `pg_blocking_pids()`.

---

### 11. MİNİ PROJE

**"Taşınabilir stok rezervasyonu"** — iki motorda da doğru çalışan tek bir desen.

Gereksinim: `stok(urun_id, adet)` tablosunda, aynı anda gelen N istek toplam stoktan fazlasını rezerve **edemeyecek**.

Teslim edilecekler:
1. Deseni yaz. İzolasyon seviyesine **bağımlı olmayan** bir çözüm hedefle (ipucu: kontrolü sorguya göm, `UPDATE ... WHERE adet >= :istenen` + etkilenen satır sayısını denetle).
2. İki motorda da 5 eşzamanlı istekle **üçer koşum** çalıştır. Hiçbir koşumda stok negatife düşmemeli.
3. Aynı testi bilinçli olarak **yanlış** bir sürümle tekrarla (önce `SELECT`, sonra uygulamada karar, sonra `UPDATE`) ve iki motorda da bozulmayı **göster**. Bozulma biçimleri aynı mı?
4. `data_locks` / `pg_stat_activity` ile her iki motorda kilit davranışını raporla.
5. Sonuç: deseninin hangi kısmı motordan bağımsız, hangi kısmı değil?

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/CMP02](../cevaplar/CMP02_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. Bir uygulama MySQL'den PG'ye taşındı, kod değişmedi ve bazı raporlar artık aynı işlem içinde tutarsız sayılar gösteriyor. Sebebi **iki sorguyla** kanıtla ve iki farklı çözüm öner (biri kod, biri yapılandırma).
2. `WHERE id BETWEEN 1 AND 10 FOR UPDATE` çalıştıran bir işlem varken `INSERT ... VALUES (6, ...)` iki motorda ne yapar? **Önce tahmin et**, sonra çalıştır, sonra `data_locks`/`pg_locks` ile mekanizmayı göster.
3. MySQL'de bir deadlock oldu ama `SHOW ENGINE INNODB STATUS` başka bir deadlock gösteriyor. Neden? Bu bilgiyi kalıcı olarak nasıl toplarsın?
4. PG'de `n_dead_tup` yüksek ve `VACUUM` "0 removed" diyor. İlk bakacağın **tek** şey nedir? MySQL'deki karşılığı hangi sorgudur?
5. Bir kuyruk servisi PG'de sorunsuz, MySQL'de "iptal" isteklerinde zaman aşımı alıyor. Hipotez kur, **ölçerek** doğrula, üç savunmadan birini uygulayıp kazancı raporla.
6. **Hatayı bul:** Bir ekip MySQL'de `READ UNCOMMITTED` kullanıp "raporlar hızlansın" diyor. Bu kararın PG'ye taşındığında **neden hiçbir şey değiştirmeyeceğini**, MySQL'de ise **ne kırdığını** çalıştırarak göster.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| İki motorun varsayılan seviyesini ve sonucunu biliyorum | ☐ Evet ☐ Hayır | Örnek 1 |
| Bir farkın motordan mı varsayılandan mı geldiğini ayırırım | ☐ Evet ☐ Hayır | Örnek 2 |
| Bir seviyenin gerçekten uygulandığını davranışla test ederim | ☐ Evet ☐ Hayır | Örnek 3 |
| Gap lock'un ne zaman alındığını ve neyi engellediğini açıklarım | ☐ Evet ☐ Hayır | Örnek 4–5 |
| Her iki motorda bloke olmuş işlemi teşhis ederim | ☐ Evet ☐ Hayır | Örnek 6–7 |
| Deadlock üretir, kurbanı ve tespit gecikmesini ölçerim | ☐ Evet ☐ Hayır | Örnek 8–9 |
| Şişmeyi doğru metrikle izlerim (motora göre) | ☐ Evet ☐ Hayır | Örnek 10 |
| Kuyruk desenini MySQL'e taşırken riski öngörür ve ölçerim | ☐ Evet ☐ Hayır | Örnek 11–12 |
| İki yönlü taşıma notlarını uygularım | ☐ Evet ☐ Hayır | §10.2–10.3 · SV4 |

---

### 14. ÖZET KART

```
CMP-02 — İZOLASYON & MVCC: PostgreSQL vs MySQL
──────────────────────────────────────────────────────────
Temel Kavram : Aynı garanti, iki mekanizma, farklı bedel.
               PG phantom'ı SNAPSHOT ile, InnoDB KİLİT ile önler.
Varsayılan   : PG read committed  |  MySQL REPEATABLE READ
Anahtar Fark :
  READ UNCOMMITTED : PG raporlar/uygulamaz | MySQL GERÇEK dirty read
  Boşluğa INSERT   : PG "INSERT 0 1"       | MySQL ERROR 1205
  Satır kilidi     : PG xmax (katalogda YOK)| MySQL data_locks (satırla)
  Deadlock tespiti : PG ~1025 ms            | MySQL ~11-17 ms
  RR'de eşzamanlı UPDATE: PG 40001 hatası | MySQL current read, devam (lost update riski)
  Şişme            : PG tablo 6904kB→40MB   | MySQL tablo SABİT, history_len↑
  Kuyrukta kilit   : PG 1 satır             | MySQL taranan HER satır
Altın Kural  : Seviyeye bağımlı kodda seviyeyi AÇIKÇA yaz;
               varsayılana güvenmek taşınabilirliği motora emanet etmektir.
Tuzak        : Eşzamanlılık deneyinde timeout'u bekleme süresine
               yakın seçmek — sonuç yazı-tura olur (yanlış negatif).
──────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- PostgreSQL 17 — *Transaction Isolation*: https://www.postgresql.org/docs/17/transaction-iso.html
- PostgreSQL 17 — *Explicit Locking*: https://www.postgresql.org/docs/17/explicit-locking.html
- PostgreSQL 17 — *Routine Vacuuming*: https://www.postgresql.org/docs/17/routine-vacuuming.html
- PostgreSQL 17 — *The Statistics Views* (`pg_stat_activity`, `pg_locks`): https://www.postgresql.org/docs/17/monitoring-stats.html
- MySQL 8.4 — *Transaction Isolation Levels*: https://dev.mysql.com/doc/refman/8.4/en/innodb-transaction-isolation-levels.html
- MySQL 8.4 — *InnoDB Locking* (record / gap / next-key / insert intention): https://dev.mysql.com/doc/refman/8.4/en/innodb-locking.html
- MySQL 8.4 — *Deadlocks in InnoDB*: https://dev.mysql.com/doc/refman/8.4/en/innodb-deadlocks.html
- MySQL 8.4 — *InnoDB Multi-Versioning* (undo, purge): https://dev.mysql.com/doc/refman/8.4/en/innodb-multi-versioning.html
- MySQL 8.4 — *The data_locks / data_lock_waits Tables*: https://dev.mysql.com/doc/refman/8.4/en/performance-schema-data-locks-table.html
- SQLite — *Isolation*: https://www.sqlite.org/isolation.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M13a](M13a_transaction_acid_izolasyon.md), [M13b](M13b_mvcc_icten_disa.md) ve [M14](M14_kilitler_deadlock.md)'ün tek motorda bıraktığı defter kapandı: varsayılan seviye farkı, gerçek dirty read, gap lock'un mekanizması, kilit görünürlüğü, MySQL deadlock adli raporu, undo/`history_len` şişmesi ve [M18b](M18b_capstone_analitik_tuning.md)'nin bıraktığı `SKIP LOCKED` × gap lock sorusu — hepsi ölçüldü.

Geriye iki bağımsız karşılaştırma kalıyor:

| Modül | Konu | Devraldığı borç |
|---|---|---|
| **[CMP-01](CMP01_window_functions_farklari.md)** | Window Functions farkları | [M12](M12_window_functions.md): `GROUPS` ve `EXCLUDE` MySQL 8.4'te **yok** (ERROR 1235) ama SQLite'ta **var** ve PG ile birebir; plan düğümü `WindowAgg` / `CO-ROUTINE` / `Window aggregate` |
| **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)** | `EXPLAIN` biçimleri + index davranışı | [M11](M11_query_planner_explain.md)/[M17](M17_performans_tuning.md)/[M10a](M10a_btree_secim_stratejisi.md)/[M18b](M18b_capstone_analitik_tuning.md): `EXPLAIN` çıktı biçimleri · secondary index'ten PK istemek MySQL'de **bedava**, PG'de 109x · MySQL FK child sütununa index'i **otomatik** yaratır → [M18b](M18b_capstone_analitik_tuning.md)'nin ~150x ve ~29x bulguları MySQL'de hiç oluşmaz |

Bu modülün **ölçmediği** ve [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'e devrettiği bir bağ var: gap lock'un kilit hacmi doğrudan **taranan satır sayısına** bağlıdır, yani bir index'in varlığı yalnız hızı değil **kilit davranışını** da değiştirir. Bölüm F'deki üçüncü savunma (`durum`'u indexle) bu yüzden hem bir performans hem bir eşzamanlılık müdahalesidir — ama bu modülde **ölçülmedi**, yalnız öneri olarak yazıldı.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)

### 🗂️ Aynı Faz: CMP Karşılaştırma
- [CMP-01 — CMP-01: Window Functions Farkları](CMP01_window_functions_farklari.md)
- [CMP-03a — CMP-03a: Planın Dili ve Fiziksel Yerleşim](CMP03a_plan_dili_fiziksel_yerlesim.md)
- [CMP-03b — CMP-03b: Index'in İkinci Yüzü ⭐ MÜFREDAT SONU](CMP03b_indexin_ikinci_yuzu.md)

### 💡 Temel Kavramlar
- `snapshot-vs-kilit`
- `gap-lock`
- `dirty-read`
- `şişme-karşılaştırma`
- `SKIP LOCKED vs gap`
- `deadlock-gecikme`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
