---
id: M14
title: "Concurrency + Kilitler + Deadlock"
subtitle: "64 Hücreli Çatışma Matrisi, Kilit Kuyruğu, Deadlock"
phase: "Faz-3 Uzmanlık"
difficulty: uzman
motors: [postgresql, sqlite, mysql]
tags:
  - kilitler
  - deadlock
  - concurrency
  - pg_locks
  - kilit-kuyruğu
  - advisory-lock
  - skip-locked
prereqs: ["[[M13a_transaction_acid_izolasyon|M13a]]", "[[M13b_mvcc_icten_disa|M13b]]"]
next: ["[[M15a_view_materialized_view|M15a]]", "[[M15b_trigger_plpgsql|M15b]]"]
kavramlar: ["tablo-kilitleri", "satır-kilitleri", "pg_locks", "deadlock", "deadlock_timeout", "lock_timeout", "SKIP LOCKED", "advisory-lock"]
ozet: "64 hücreli çatışma matrisi ölçülerek türetildi. KUYRUK TUZAĞI: uyumlu SELECT bile bloke oldu. SKIP LOCKED ~4.7× hız farkı."
type: modül
---

# MODÜL [M14](M14_kilitler_deadlock.md): CONCURRENCY + KİLİTLER + DEADLOCK — TESPİT & ÇÖZÜM
## Faz: Uzmanlık | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~6 saat

---

### META
- **Bağımlılık:** [M13a](M13a_transaction_acid_izolasyon.md) (Transaction + İzolasyon) **ve** [M13b](M13b_mvcc_icten_disa.md) (MVCC İçten Dışa)
- **Sonraki:** [M15a](M15a_view_materialized_view.md) (View + Materialized View) → [M15b](M15b_trigger_plpgsql.md) (Trigger + PL/pgSQL)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m14.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: superuser, postgresql-contrib eklentileri.
- **Anahtar kavramlar:** 8 tablo kilidi modu, çatışma matrisi, `pg_locks`, kilit kuyruğu, `AccessExclusiveLock`, satır kilidi ve `xmax`, `HEAP_XMAX_LOCK_ONLY`, dört satır kilidi modu, `HEAP_KEYS_UPDATED`, `transactionid` kilidi, `pg_blocking_pids()`, `wait_event_type`, deadlock, `40P01`, `deadlock_timeout`, kilit sırası, `lock_timeout`, `SKIP LOCKED` verimi, `SIReadLock`, advisory lock, `max_locks_per_transaction`, InnoDB gap/next-key lock, `SQLITE_BUSY`

> **Bu modül M13'ün üçüncü ayağıdır.** [M13a](M13a_transaction_acid_izolasyon.md) *hangi seviye hangi anomaliye izin verir* sorusunu, [M13b](M13b_mvcc_icten_disa.md) *satır versiyonları nasıl yaşar ve ölür* sorusunu cevapladı. Burada üçüncü soru var: **iki işlem aynı kaynağı istediğinde tam olarak ne olur?** Derin PG↔MySQL izolasyon karşılaştırması **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)**'ye aittir.

> **⚠️ Bu modülün neredeyse tamamı eş zamanlı oturum gerektirir.** [M13a](M13a_transaction_acid_izolasyon.md)'nın iki-paralel-süreç tezgahı ve [M13b](M13b_mvcc_icten_disa.md)'nin **"karşı tarafın o durumda olduğunu ayrı bir sorguyla doğrula, sonra ölç"** disiplini burada zorunludur (§7 T11).

> **★ Bu modül SÜRE ölçer.** [M13b](M13b_mvcc_icten_disa.md) tüm ölçümlerini bilinçli olarak yapısal tuttu ve zaman boyutunu buraya bıraktı ([M13b](M13b_mvcc_icten_disa.md) §9.1). Buradaki üç süre iddiasının hepsi **3 koşumluk, örtüşmeyen bant**tır.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** Sekiz tablo kilidi modunu ve dört satır kilidi modunu; `40P01`'i; `deadlock_timeout`, `lock_timeout` ve `statement_timeout` arasındaki farkı.
- **Anlar:** Neden bekleyen bir `ALTER TABLE`'ın arkasındaki **masum `SELECT`'lerin de** bloke olduğunu; satır kilidinin neden `pg_locks`'ta **görünmediğini**; deadlock'un bir kilitleme değil bir **sıralama** hatası olduğunu.
- **Uygular:** `pg_locks` + `pg_blocking_pids()` ile bir tıkanmayı dakikalar içinde teşhis eder; `lock_timeout` ile üretim DDL'ini güvenli hâle getirir.
- **Analiz eder:** Bir tıkanmanın kaynağını üçe ayırır — (a) uzun süren işlem, (b) **kuyruk arkasında kalma**, (c) deadlock — ve her birine farklı müdahale uygular.
- **Değerlendirir:** `SKIP LOCKED` mi sıra bekleme mi, retry mi kilit sırası mı — bedelini ölçümle savunur.
- **Yeni durumda üretir:** Deadlock üreten bir iş akışını yeniden sıralayarak deadlock'suz hâle getirir ve **kanıtlar**.

---

### 2. NEDEN BU MODÜL VAR?

Cuma 14:00. Bir geliştirici üretimde tek satırlık bir DDL çalıştırıyor:

```sql
ALTER TABLE siparis ADD COLUMN kampanya_kodu text;
```

Bu komut **milisaniyeler** sürer — tabloyu taramaz, veri yazmaz, sadece katalog günceller. Ama o anda bir rapor sorgusu 40 saniyedir çalışıyor. `ALTER TABLE` sıraya giriyor.

14:00:03'te **tüm site çöküyor.** Ürün sayfaları açılmıyor, sepet çalışmıyor, giriş yapılamıyor. Hiçbiri yazma yapmıyor — hepsi sadece `SELECT`. Ve `SELECT`'ler birbirini asla engellemez.

Geliştirici `ALTER TABLE`'ı iptal ediyor; site **anında** düzeliyor.

Ne oldu? §5 Örnek 3'te bu olayı üç oturumla birebir üretiyoruz: A ile uyumlu olan C, **B kuyruğa girdiği için** `lock timeout` yiyor. Kilit uyumluluğu ikili bir ilişki değildir — **kuyruk vardır**, ve kuyruğun arkasındakiler öndekinin bedelini öder.

Sonra Örnek 7'de daha rahatsız edici bir şey buluyoruz: iki işlem aynı iki satırı **ters sırayla** güncelleyince PostgreSQL birini **öldürüyor** — ve hangisini öldüreceği **belirlenimsiz**. Üç koşumda kurban B, A, A çıktı.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Kilit bir yavaşlatıcı değil, bir **uyumluluk sözleşmesidir**

"Kilit" kelimesi yanıltıcıdır; kapı kilidi çağrıştırır (biri girer, diğerleri bekler). PostgreSQL'de kilit **modludur**: her mod, hangi modlarla **bir arada var olabileceğini** ilan eder. İki `SELECT` aynı tabloyu aynı anda okur çünkü ikisinin de aldığı `ACCESS SHARE` kendisiyle uyumludur.

Bu yüzden doğru soru "kim kilitli?" değil, **"hangi iki mod çakışıyor?"**dur. Cevap 8×8'lik bir matristir — ve §5 Örnek 1'de bu matrisi belgeden kopyalamak yerine **64 hücrenin tamamını ölçerek** türeteceğiz.

#### 3.2 İki ayrı dünya: tablo kilitleri ve satır kilitleri

```
TABLO KİLİDİ                        SATIR KİLİDİ
────────────────────                ────────────────────
paylaşılan bellekte                 SATIRIN İÇİNDE (xmax)
pg_locks'ta GÖRÜNÜR                 pg_locks'ta GÖRÜNMEZ
sayısı sınırlı (bellek)             sayısı SINIRSIZ
8 mod                               4 mod
komut otomatik alır                 FOR UPDATE vb. ile istenir
```

**Bu ayrım modülün omurgasıdır.** Bir tablonun milyonlarca satırını kilitleyebilirsin ve `pg_locks` boş kalır — çünkü kilit bilgisi [M13b](M13b_mvcc_icten_disa.md)'de tanıdığımız **tuple header'ında** taşınır (§5 Örnek 4). Bekleyen taraf satırı okur, `xmax`'taki xid'i görür ve **o işlemin bitmesini** bekler. Yani satır kilidi beklemesi aslında bir **`transactionid` kilidi** beklemesidir — Örnek 10'da `wait_event = transactionid` olarak ölçülüyor.

#### 3.3 Kuyruk: uyumluluk ikili değil, sıralıdır

Sezgi der ki: "C, A ile uyumluysa geçer." **Yanlış.** PostgreSQL kilit taleplerini **kuyruğa** alır ve açlığı (starvation) önlemek için sırayı korur. Kuyrukta bekleyen bir `ACCESS EXCLUSIVE` varsa, arkasına gelen `ACCESS SHARE` **onun arkasında** bekler — A ile uyumlu olması hiçbir şeyi değiştirmez.

```
A: ACCESS SHARE     [VERİLDİ]
B: ACCESS EXCLUSIVE [BEKLİYOR]  ← A'yı bekliyor
C: ACCESS SHARE     [BEKLİYOR]  ← B'yi bekliyor (A ile uyumlu olmasına RAĞMEN)
```

**Anahtar sezgi:** Üretimde tehlikeli olan DDL'in **süresi** değil, **kuyruğa girmesidir.** Kısa bir `ALTER TABLE` uzun bir `SELECT`'in arkasına düşerse tüm trafiği kendi arkasında biriktirir.

#### 3.4 Deadlock bir kilitleme hatası değil, bir **sıralama** hatasıdır

Deadlock'un koşulu iki işlemin **aynı kaynakları farklı sırayla** istemesidir:

```
A: 1'i kilitle → 2'yi iste        B: 2'yi kilitle → 1'i iste
   └──────────── döngü ────────────┘
```

Hiçbir işlem "yanlış" bir şey yapmıyor; ikisi de geçerli. Hata **ilişkidedir**. Bu yüzden çözümü de ilişkiseldir: **herkes aynı sırayla kilitlesin** ([M13a](M13a_transaction_acid_izolasyon.md) §7 T8'in kuralı — §5 Örnek 8'de kanıtlanıyor).

Ve bu, PostgreSQL'in bir tarafı **öldürerek** çözdüğü tek eşzamanlılık arızasıdır. Diğerlerinde bekletir; burada bekleme sonsuza kadar sürecektir, o yüzden birini iptal eder.

#### 3.5 Tıkanmanın üç sebebi

[M13a](M13a_transaction_acid_izolasyon.md)'nın (izolasyon) ve [M13b](M13b_mvcc_icten_disa.md)'nin (şişme) üçlü teşhis kalıbının kilit karşılığı:

```
(a) UZUN İŞLEM      → biri kaynağı çok uzun tutuyor
                      müdahale: işlemi kısalt, harici çağrıyı dışarı al

(b) KUYRUK ARKASI   → kimse uzun değil, ama önde bir AE bekliyor
                      müdahale: DDL'e lock_timeout + retry

(c) DEADLOCK        → döngü; PG birini öldürür (40P01)
                      müdahale: kilit SIRASINI deterministik yap
```

Üçünün belirtisi aynıdır ("uygulama yanıt vermiyor"), müdahalesi **tamamen farklıdır**.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Standart yalnız `LOCK TABLE`'ın varlığından ve satır kilidi cümlelerinden (`FOR UPDATE`, `FOR SHARE`) söz eder; **mod isimleri, çatışma kuralları ve deadlock davranışı tamamen motora aittir.** Bu yüzden §4.5'in karşılaştırma tablosu bu modülün en taşınamaz bilgisidir — ve §5 Örnek 15'te aynı SQL'in iki motorda **zıt** sonuç verdiğini ölçüyoruz.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**Sekiz tablo kilidi modu** (zayıftan güçlüye):

| Mod | Alan komut (ölçüldü — Örnek 2) |
|---|---|
| `ACCESS SHARE` | `SELECT` |
| `ROW SHARE` | `SELECT ... FOR UPDATE/SHARE` |
| `ROW EXCLUSIVE` | `INSERT`, `UPDATE`, `DELETE` |
| `SHARE UPDATE EXCLUSIVE` | `VACUUM`, `ANALYZE`, `CREATE INDEX CONCURRENTLY`, `REINDEX CONCURRENTLY` |
| `SHARE` | `CREATE INDEX` (düz) |
| `SHARE ROW EXCLUSIVE` | `CREATE TRIGGER`, bazı `ALTER TABLE` biçimleri |
| `EXCLUSIVE` | `REFRESH MATERIALIZED VIEW CONCURRENTLY` |
| **`ACCESS EXCLUSIVE`** | **`ALTER TABLE` (çoğu biçimi), `DROP`, `TRUNCATE`, `VACUUM FULL`, `CLUSTER`** |

`REINDEX` (düz) iki kilit alır: **tabloya `SHARE`** (yazmayı engeller, okumayı engellemez) ve yeniden kurulan **index'e `ACCESS EXCLUSIVE`** (o index'i kullanmak isteyen sorgular bekler). Örnek 2'de tablo tarafı `ShareLock` olarak ölçüldü. `REINDEX ... CONCURRENTLY` tabloya `SHARE UPDATE EXCLUSIVE` alır.

**Dört satır kilidi modu** (zayıftan güçlüye): `FOR KEY SHARE` → `FOR SHARE` → `FOR NO KEY UPDATE` → `FOR UPDATE`.
Bunların **kullanımı [M13a](M13a_transaction_acid_izolasyon.md)'nın konusudur**; burada **kilit modu** tarafını alıyoruz: hangisi hangisiyle çakışır (Örnek 6) ve tuple'da nasıl temsil edilir (Örnek 4-5).

**Üç zaman aşımı — üçü farklı şey:**

| Ayar | Ne sayar | Varsayılan | Ne yapar |
|---|---|---|---|
| `deadlock_timeout` | kilit beklerken **döngü kontrolü** başlatma gecikmesi | **1s** | süreyi doldurunca grafiği tarar |
| `lock_timeout` | tek bir kilit için bekleme üst sınırı | **0** (sınırsız) | `55P03` ile iptal |
| `statement_timeout` | ifadenin **toplam** süresi | 0 | ifadeyi iptal |

> `deadlock_timeout` bir **tespit gecikmesidir**, çözüm süresi değil. Örnek 9'da bu maliyet ayrıştırılıp ölçülüyor.

**Teşhis takımı:**
```sql
SELECT pid, pg_blocking_pids(pid), wait_event_type, wait_event, state, query
FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0;
```

#### 4.3 SQLite Davranışı [SQLite]

**Satır kilidi sözdizimi YOKTUR:**
```sql
SELECT * FROM hesap WHERE id=1 FOR UPDATE;
```
```
Parse error near line 1: near "FOR": syntax error
```

Kilit **veritabanı düzeyindedir** ve tek yazıcı vardır ([M13a](M13a_transaction_acid_izolasyon.md) §4.3). Ölçülen (Örnek 16): A yazma kilidini tutarken B'nin **yazması** `database is locked` verir, **okuması çalışır** ve A'nın commit etmemiş değerini görmez.

**Deadlock yerine `SQLITE_BUSY`.** Tek yazıcı olduğu için döngü oluşamaz; bekleme `PRAGMA busy_timeout` ile yönetilir. `busy_timeout=0` → anında hata; `busy_timeout=6000` → A bitene kadar bekler ve başarır (ölçüldü: **3.07 s** bekledi, sonra yazdı).

#### 4.4 MySQL Davranışı [MySQL]

InnoDB satır kilidi kullanır ama kritik bir fazlası vardır: **`REPEATABLE READ`'de boşlukları da kilitler.**

| Kilit türü | Neyi kilitler |
|---|---|
| Record lock | var olan bir index kaydını |
| **Gap lock** | iki kayıt **arasındaki boşluğu** (var olmayan satırlar) |
| **Next-key lock** | kayıt **+** öncesindeki boşluk (RR'nin varsayılanı) |
| Insert intention | boşluğa `INSERT` niyeti |

**Sonuç:** `SELECT ... FOR UPDATE` ile bir **aralık** okursan, o aralığa başkasının `INSERT` yapmasını da engellersin. PostgreSQL bunu **yapmaz**. §5 Örnek 15'te aynı SQL iki motorda zıt sonuç veriyor.

Teşhis: `performance_schema.data_locks` / `data_lock_waits`, `information_schema.INNODB_TRX`, `SHOW ENGINE INNODB STATUS` → `LATEST DETECTED DEADLOCK`. Bekleme sınırı `innodb_lock_wait_timeout` (varsayılan 50 s — PG'nin `lock_timeout=0`'ından farklı olarak **açıktır**).

#### 4.5 Motor karşılaştırma tablosu

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| Satır kilidi | ✅ (`xmax`'ta) | ❌ `Parse error` | ✅ (index kaydında) |
| Tablo kilidi modu sayısı | **8** | — (DB düzeyi) | 2 (`IS`/`IX`) + metadata |
| **Gap lock** | ❌ **yok** | — | ✅ **RR'de varsayılan** |
| Satır kilidi `pg_locks`'ta | ❌ görünmez | — | ✅ `data_locks`'ta görünür |
| Deadlock tespiti | ✅ graf taraması | — (tek yazıcı) | ✅ graf taraması |
| Deadlock hata kodu | `40P01` | — | `1213` |
| Bekleme sınırı varsayılanı | `lock_timeout=0` (**sınırsız**) | `busy_timeout=0` | `innodb_lock_wait_timeout=50` |
| Kilit bekleme aşımı kodu | `55P03` | `SQLITE_BUSY` | `1205` |
| Teşhis | `pg_locks`, `pg_blocking_pids()` | — | `data_locks`, `INNODB_TRX` |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

**Tezgah:** izole `test_m14` şeması. Tüm örneklerin tabloları (`kilit`, `t1`…`t300`, `kuyruk`, `bosluk` ve §10'un desen tabloları) `psql -d sql_egitim -f seed/tezgah/m14.sql` ile kurulur; her psql penceresinde `SET search_path = test_m14, egitim, public;` çalıştır. Betiğin çekirdeği:
```sql
CREATE SCHEMA test_m14;
CREATE EXTENSION pageinspect SCHEMA test_m14;
CREATE TABLE test_m14.hesap (id int PRIMARY KEY, sahip text NOT NULL, bakiye numeric(12,2) NOT NULL);
INSERT INTO test_m14.hesap VALUES (1,'Ali',1000.00),(2,'Ayse',500.00),(3,'Mehmet',250.00);
```

---

#### Örnek 1 — ★ Çatışma matrisini ÖLÇEREK türetmek

Belgedeki 8×8 matrisi kopyalamak yerine **64 hücrenin tamamını** ölçüyoruz. Yöntem: bir oturum A modunu tutar; ikinci oturum B modunu `lock_timeout='400ms'` ile dener. Zaman aşımı = **çakışma var**.

```bash
# her hücre için:
#   tutucu : BEGIN; LOCK TABLE test_m14.hesap IN <A> MODE; pg_sleep(...)
#   deneyen: SET lock_timeout='400ms'; BEGIN; LOCK TABLE ... IN <B> MODE; ROLLBACK;
```

> **Ölçüm hijyeni:** Her turda tutucunun kilidi **gerçekten aldığı** `pg_locks`'tan doğrulandı, sonra 8 deneme yapıldı ([M13b](M13b_mvcc_icten_disa.md)'nin kuralı — §7 T11).

**Gerçek çıktı:**
```
A\B    AS   RS   RE  SUE    S  SRE    E   AE
AS      .    .    .    .    .    .    .    X
RS      .    .    .    .    .    .    X    X
RE      .    .    .    .    X    X    X    X
SUE     .    .    .    X    X    X    X    X
S       .    .    X    X    .    X    X    X
SRE     .    .    X    X    X    X    X    X
E       .    X    X    X    X    X    X    X
AE      X    X    X    X    X    X    X    X
( X = BLOKE  ·  . = gecti )
```

**Yorum — matristen okunan dört kural:**

1. **`ACCESS SHARE` satırında tek bir `X` var: `ACCESS EXCLUSIVE`.** Yani okumayı **yalnız** en güçlü mod engeller. `SELECT`'in bloke olması demek, karşıda mutlaka `ALTER`/`DROP`/`TRUNCATE`/`VACUUM FULL` sınıfı bir şey olması demektir.
2. **`ACCESS EXCLUSIVE` satırı ve sütunu tamamen `X`.** Kendisi dahil hiçbir şeyle uyumlu değil.
3. **`SHARE` kendisiyle uyumlu (`S`/`S` hücresi `.`)** — iki `CREATE INDEX` aynı anda çalışabilir. Ama `SHARE UPDATE EXCLUSIVE` kendisiyle **uyumsuz** (`X`) — iki `VACUUM` aynı tabloda sıraya girer.
4. **Matris simetrik.** A'yı tutup B'yi denemekle B'yi tutup A'yı denemek aynı sonucu verdi — çakışma bir **ilişkidir**, yön taşımaz.

**Bu ölçülen matris PostgreSQL belgesindeki tabloyla birebir aynı çıktı** — ama artık öğrenci onu ezberlemiyor, **türetiyor**.

---

#### Örnek 2 — Hangi komut hangi kilidi alır? (üç eski borcun buluştuğu yer)

İşlem içinde koşabilen komutlar için **yarış yok** — `BEGIN; <komut>;` sonrası `pg_locks` okunur:

```sql
BEGIN;
  <komut>;
  SELECT string_agg(DISTINCT l.mode, ', ') FROM pg_locks l
    JOIN pg_class c ON l.relation=c.oid WHERE c.relname='hesap' AND l.granted;
ROLLBACK;
```

**Gerçek çıktı:**
```
SELECT                     -> AccessShareLock
SELECT ... FOR SHARE       -> RowShareLock
SELECT ... FOR UPDATE      -> RowShareLock
INSERT                     -> RowExclusiveLock
UPDATE                     -> RowExclusiveLock
DELETE                     -> RowExclusiveLock
CREATE INDEX               -> ShareLock
ALTER TABLE ADD CHECK      -> AccessExclusiveLock
ALTER ... NOT VALID        -> AccessExclusiveLock
TRUNCATE                   -> AccessExclusiveLock, ShareLock
```

İşlem içinde koşamayanlar için tabloyu 283 MB'a büyütüp kilit `pg_locks`'tan **yakalandı**:
```
VACUUM                     -> ShareUpdateExclusiveLock
VACUUM FULL                -> AccessExclusiveLock
ANALYZE                    -> ShareUpdateExclusiveLock
CREATE INDEX CONCURRENTLY  -> ShareUpdateExclusiveLock
REINDEX INDEX CONCURRENTLY -> ShareUpdateExclusiveLock
REINDEX INDEX (duz)        -> ShareLock
```

**★ Üç modülün borcu burada kapanıyor.** Öğrenci bu üç kilide ayrı ayrı çarpmıştı; şimdi hepsi tek matrisin hücresi:

| Nerede görülmüştü | Komut | Modu | Matristen okunan sonuç |
|---|---|---|---|
| **[M09](M09_veri_butunlugu.md) §9.3** | `ALTER TABLE ADD CONSTRAINT` | `ACCESS EXCLUSIVE` | **her şeyi** bloke eder |
| **[M10a](M10a_btree_secim_stratejisi.md) §5 Ör.10** | `CREATE INDEX` (düz) | `SHARE` | `RowExclusive` ile çakışır → **yazma durur**, okuma sürer |
| **[M13b](M13b_mvcc_icten_disa.md) Ör.12** | `VACUUM FULL` | `ACCESS EXCLUSIVE` | düz `SELECT` bile geçemez |
| — | `CREATE INDEX CONCURRENTLY` | `SHARE UPDATE EXCLUSIVE` | `RowExclusive` ile **çakışmaz** → yazma **sürer** |

[M10a](M10a_btree_secim_stratejisi.md) "`CONCURRENTLY` kullan" demişti; **neden** işe yaradığı matristeki `SUE`/`RE` hücresinin `.` olmasıdır.

**İki ince ayrıntı:**
```
-- TRUNCATE, iliski basina AYRI kilit alir:
hesap      [r] -> AccessExclusiveLock
hesap      [r] -> ShareLock              ← index yeniden kurulumu icin
hesap_pkey [i] -> AccessExclusiveLock

-- CREATE INDEX tabloyu paylasimli, YENI index'i ozel kilitler:
hesap [r] -> ShareLock
ix_t  [i] -> AccessExclusiveLock
```

---

#### Örnek 3 — ★★ Kilit kuyruğu: masum `SELECT` neden bloke olur

**Önce kontrol.** A uzun bir rapor sorgusu çalıştırıyor (`ACCESS SHARE` tutuyor), C okumaya çalışıyor:

```
A'nin AccessShareLock'u dogrulandi (granted=1)
 C_okudu 
---------
       3
```

C **sorunsuz okudu** — matristeki `AS`/`AS` hücresi `.` olduğu için beklenen buydu.

**Şimdi araya B giriyor:** küçücük bir `ALTER TABLE` (`ACCESS EXCLUSIVE` istiyor).

```
1) A: AccessShareLock VERILDI (granted=1)
2) B: AccessExclusiveLock BEKLIYOR (granted=false, sayi=1)
3) C: A ile UYUMLU olan duz bir SELECT deniyor (lock_timeout=3s)...
ERROR:  canceling statement due to lock timeout
```

**C, hiçbir şeyi değişmediği hâlde artık bloke.** Kilit kuyruğunun fotoğrafı:

```
 pid  |        mode         | granted |                   sorgu                    
------+---------------------+---------+--------------------------------------------
 8965 | AccessShareLock     | t       | BEGIN; SELECT * FROM test_m14.hesap; SELEC
 8970 | AccessExclusiveLock | f       | BEGIN; ALTER TABLE test_m14.hesap ADD COLU
```

**Yorum:** C'nin istediği `ACCESS SHARE`, A'nın `ACCESS SHARE`'i ile **uyumlu**. Yine de bekliyor — çünkü PostgreSQL kilit kuyruğunu **sıralı** işler. Aksi hâlde sürekli gelen `SELECT` akışı `ALTER TABLE`'ı sonsuza kadar aç bırakırdı (starvation). Adalet, yan etki olarak **tıkanmayı yayıyor**.

**Üretimdeki karşılığı §2'nin senaryosudur:** 40 saniyelik bir rapor + 1 milisaniyelik bir DDL = **tüm site 40 saniye kapalı**. DDL'in kendi süresi tamamen alakasız.

**Savunma** (§10.1'de tam desen):
```sql
SET lock_timeout = '2s';                    -- kuyruğa girip takılma
ALTER TABLE siparis ADD COLUMN kampanya_kodu text;
```
Alamazsan hata alırsın ve **tekrar denersin** — sitenin kapanmasındansa DDL'in başarısız olması iyidir.

---

#### Örnek 4 — ★ Satır kilidi nerede saklanıyor? ([M13b](M13b_mvcc_icten_disa.md)'nin tuple header'ı)

[M13b](M13b_mvcc_icten_disa.md)'de `xmax`'ın "bu versiyonu geçersizleştiren işlem" olduğunu öğrendik. Satır kilidi **aynı alanı** kullanır — ama bir bit farkla.

**Kilitsiz satır:**
```
xmin=21035 xmax=0 infomask=2050 LOCK_ONLY=false
```

Şimdi bir oturum `FOR UPDATE` ile kilitliyor ve açık kalıyor:

```sql
BEGIN;
SELECT * FROM test_m14.kilit WHERE id=1 FOR UPDATE;   -- xid 21036
```

**Aynı satır, tekrar:**
```
xmin=21035 xmax=21036 infomask=450 LOCK_ONLY=true
```

**Üç gözlem:**

1. **`xmax` 0 → 21036** — kilitleyen işlemin xid'i yazıldı. Satır **silinmedi, güncellenmedi**; sadece işaretlendi.
2. **`infomask` 2050 → 450.** Çözümü: `450 = 256 + 128 + 64 + 2` → `XMIN_COMMITTED` + **`XMAX_LOCK_ONLY`** + `XMAX_EXCL_LOCK` + `HASVARWIDTH`. Ve `2048` (`XMAX_INVALID`) **söndü**.
3. **`HEAP_XMAX_LOCK_ONLY` (128) biti işin sırrı:** okuyucuya *"`xmax` dolu ama bu bir silme değil, bir kilit — satır hâlâ geçerli"* der. Bu bit olmasaydı her kilit satırı görünmez yapardı.

**Peki `pg_locks` ne diyor?**
```
   locktype    |     iliski     | transactionid |     mode      | granted 
---------------+----------------+---------------+---------------+---------
 relation      | test_m14.kilit |               | RowShareLock  | t
 transactionid |                | 21036         | ExclusiveLock | t
```

**★ Satır için TEK BİR SATIR YOK.** Yalnız (a) tablo üzerinde `RowShareLock` ve (b) işlemin **kendi xid'i** üzerinde `ExclusiveLock` var.

**Mekanizma:** Bekleyen taraf satırı okur, `xmax`'ta 21036'yı görür, `HEAP_XMAX_LOCK_ONLY`'den bunun kilit olduğunu anlar ve **21036 numaralı transaction'ın kilidini** beklemeye başlar. Kilit tablosunda satır başına yer harcanmaz — **bu yüzden PostgreSQL milyonlarca satırı kilitleyebilir.**

---

#### Örnek 5 — Dört satır kilidi modu tuple'da nasıl ayrışıyor

```
FOR KEY SHARE      infomask=402   LOCK_ONLY|EXCL|KEYSHR = true|false|true    tablo=RowShareLock
FOR SHARE          infomask=466   LOCK_ONLY|EXCL|KEYSHR = true|true|true     tablo=RowShareLock
FOR NO KEY UPDATE  infomask=450   LOCK_ONLY|EXCL|KEYSHR = true|true|false    tablo=RowShareLock
FOR UPDATE         infomask=450   LOCK_ONLY|EXCL|KEYSHR = true|true|false    tablo=RowShareLock
```

**Son ikisi `t_infomask`'ta AYNI.** Ayrım başka bir alanda:

```
FOR NO KEY UPDATE  infomask2=2      KEYS_UPDATED=false
FOR UPDATE         infomask2=8194   KEYS_UPDATED=true
```

`HEAP_KEYS_UPDATED` (8192) biti ayırıyor. Anlamı pratikte şudur: **`FOR NO KEY UPDATE`, "anahtar sütunlara dokunmayacağım" taahhüdüdür.** Bu sayede bir FK kontrolü (`FOR KEY SHARE`) onunla çakışmadan geçebilir — Örnek 6'nın matrisinde `NO KEY UPD`/`KEY SHARE` hücresinin `.` olmasının sebebi budur.

**Dördü de tabloda aynı `RowShareLock`'u alıyor** — modlar arasındaki fark tamamen **satır düzeyindedir**.

---

#### Örnek 6 — Satır kilidi çatışma matrisi (4×4, ölçüldü)

```
A\B            KEY SHARE       SHARE  NO KEY UPD      UPDATE
KEY SHARE              .           .           .           X
SHARE                  .           .           X           X
NO KEY UPD             .           X           X           X
UPDATE                 X           X           X           X
( X = BLOKE · . = gecti )
```

**Yorum:**
- **`FOR KEY SHARE` neredeyse hiçbir şeyi engellemez** — yalnız `FOR UPDATE`'i. Bunun sebebi FK kontrolüdür: bir alt tabloya `INSERT` yaparken PostgreSQL üst satırı `FOR KEY SHARE` ile kilitler. Bu mod bu kadar zayıf olmasaydı **her FK'lı `INSERT` üst satırı kilitleyip trafiği durdururdu.**
- **`FOR UPDATE` satırı/sütunu tamamen `X`** — tablo matrisindeki `ACCESS EXCLUSIVE`'in satır düzeyi karşılığı.
- Yine **simetrik**.

---

#### Örnek 7 — ★★ Deadlock üretmek ve kurbanı ölçmek

```
A: BEGIN; UPDATE ... WHERE id=1; <1 sn>; UPDATE ... WHERE id=2; COMMIT;
B: BEGIN; UPDATE ... WHERE id=2; <1 sn>; UPDATE ... WHERE id=1; COMMIT;
```

Her ikisi de tek başına doğru. Birlikte çalışınca:

**3 koşum:**
```
R1  kurban=B   toplam_sure=2.029246061s
R2  kurban=A   toplam_sure=2.028734425s
R3  kurban=A   toplam_sure=2.027765191s
```

**★ Kurban BELİRLENİMSİZ** — B, A, A. "A ölür" veya "sonra gelen ölür" gibi bir kural **yoktur**; PostgreSQL döngüyü kimin tespit ettiğine göre karar verir. **Uygulaman her iki tarafın da ölebileceğini varsaymalıdır.**

**Hata mesajının tamamı:**
```
ERROR:  deadlock detected
DETAIL:  Process 9388 waits for ShareLock on transaction 21058; blocked by process 9389.
Process 9389 waits for ShareLock on transaction 21057; blocked by process 9388.
HINT:  See server log for query details.
CONTEXT:  while updating tuple (0,10) in relation "hesap"
```

**`DETAIL` satırı döngüyü birebir çiziyor:** 9388 → 21058 (sahibi 9389) → 21057 (sahibi 9388) → başa. İki satır, kapalı bir halka.

**Ve Örnek 4'ün kanıtı burada tekrar görünüyor:** bekleme **`ShareLock on transaction`** üzerinedir — satır üzerinde değil. Satır kilidi beklemesi her zaman bir `transactionid` beklemesidir.

---

#### Örnek 8 — Düzeltme: aynı sıra ([M13a](M13a_transaction_acid_izolasyon.md) §7 T8'in kanıtı)

Tek değişiklik: **her iki işlem de önce 1'i, sonra 2'yi** güncelliyor.

```
R1  deadlock=0   sure=2.062295081s
R2  deadlock=0   sure=2.027320538s
R3  deadlock=0   sure=2.028110331s
```

**3 koşumda da sıfır deadlock.** Ama "deadlock yok" yetmez — işler gerçekten yapıldı mı? Kayıp güncelleme olmadığını ayrıca doğruladım:

```
baslangic: 1=1000.00 2=1000.00
oturum-1 son satiri: COMMIT
oturum-2 son satiri: COMMIT
bitis    : 1=1002.00 2=1002.00
```

**İkisi de commit etti ve her iki artış da yazıldı.** İşlemler seri çalıştı (biri diğerini bekledi) ama hiçbiri ölmedi.

**Kural:** Çok satır kilitlerken **daima deterministik bir sıra dayat.**
```sql
SELECT * FROM hesap WHERE id = ANY($1) ORDER BY id FOR UPDATE;
```
`ORDER BY id` burada kozmetik değil, **deadlock önleme mekanizmasıdır**.

---

#### Örnek 9 — `deadlock_timeout` bir tespit gecikmesidir

Örnek 7'de toplam süre ~2.03 s çıktı. Bunun ne kadarı deadlock'un "maliyeti"? Uyku süresini 1.0 s'den 0.3 s'ye indirip tekrar ölçelim:

```
R1  uyku=0.3s  toplam=1.324368185s
R2  uyku=0.3s  toplam=1.329532729s
R3  uyku=0.3s  toplam=1.327848986s
```

| uyku | toplam | fark |
|---|---|---|
| 1.0 s | 2.027 – 2.029 s | **~1.03 s** |
| 0.3 s | 1.324 – 1.330 s | **~1.03 s** |

**Sabit ~1.0 saniyelik bileşen = `deadlock_timeout`.** PostgreSQL bir kilit beklemeye başladığında **hemen** döngü aramaz — graf taraması pahalıdır ve beklemelerin çoğu normaldir. Önce 1 saniye bekler, hâlâ bloke ise *o zaman* arar.

**Sonuç:** Her deadlock uygulamana **en az `deadlock_timeout` kadar** gecikme yazar. Sık deadlock alan bir sistemde bu değeri düşürmek cazip gelir — ama o zaman **her normal kilit beklemesi** graf taraması tetikler. Doğru müdahale değeri düşürmek değil, **deadlock'u ortadan kaldırmaktır** (Örnek 8).

---

#### Örnek 10 — Teşhis: kim kimi bekletiyor?

```sql
SELECT a.pid, pg_blocking_pids(a.pid) AS bekleten_pidler,
       a.wait_event_type, a.wait_event,
       round(extract(epoch from now()-a.state_change)::numeric,1) AS bekliyor_sn
FROM pg_stat_activity a WHERE cardinality(pg_blocking_pids(a.pid)) > 0;
```

**Gerçek çıktı:**
```
 pid  | bekleten_pidler | wait_event_type |  wait_event   | bekliyor_sn 
------+-----------------+-----------------+---------------+-------------
 9586 | {9582}          | Lock            | transactionid |         0.0
```

**Üç sütun üç soruyu cevaplıyor:** kim bekliyor (9586), kim bekletiyor (9582), ne bekleniyor (`transactionid` → **satır kilidi**).

`wait_event` değeri teşhisi doğrudan daraltır:

| `wait_event` | Anlamı |
|---|---|
| `transactionid` | satır kilidi — biri o satırı tutuyor |
| `relation` | **tablo kilidi** — DDL/`VACUUM FULL` sınıfı bir şey (Örnek 3'ün vakası) |
| `tuple` | aynı satır için kuyrukta sıra bekleme |
| `advisory` | uygulama kilidi (Örnek 13) |

---

#### Örnek 11 — ★ FOLKLOR KIRILDI: `max_locks_per_transaction` bir üst sınır değil

"Bir işlemde en fazla `max_locks_per_transaction` kadar nesne kilitleyebilirsin" yaygın bir inanıştır. Bu ortamda değer **64**. 300 tabloyu tek işlemde kilitleyelim:

```sql
BEGIN;
DO $$ BEGIN FOR i IN 1..300 LOOP
  EXECUTE format('LOCK TABLE test_m14.t%s IN ACCESS EXCLUSIVE MODE', i);
END LOOP; END $$;
SELECT count(*) FROM pg_locks WHERE pid = pg_backend_pid();
```
```
 bu_islemin_kilidi 
               303
```

**Hata yok. 64 değil 303.** Parametre işlem başına **tavan değil**, paylaşılan kilit tablosunun **boyutlandırma** çarpanıdır:

```
Paylasilan kilit tablosu kapasitesi ≈ 64 x (100 + 0) = 6400 kilit   (yaklasik: gercekte max_connections yerine
                                      tum arka uclar sayilir — autovacuum isci, wal sender vb.)
                                      ↑    ↑     ↑
              max_locks_per_transaction  max_connections  max_prepared_transactions
```

Peki 6400 sert bir duvar mı? 25 paralel oturum × 300 kilit:
```
toplam aktif kilit: 7527
=== hata alan oturum sayisi: 0 / 25 ===
```

**6400'ü aştı ve hata yok.** Daha sert: 60 oturum × 300:
```
zirve kilit sayisi: 18062
=== 'out of shared memory' alan: 0 / 60 ===
=== baska hata alan  : 0 / 60 ===
```

**18.062 eşzamanlı kilit — hesaplanan kapasitenin 2.8 katı — sıfır hata.**

> **⚠️ NE ÖLÇÜLDÜ, NE ÖLÇÜLMEDİ:** İki yanlış inanış ölçümle çürütüldü — (1) parametre işlem başına tavan değil, (2) hesaplanan kapasite sert duvar değil; kilit tablosu boştaki paylaşılan bellekte büyüyebiliyor. **`out of shared memory` hatasını bu ortamda ÜRETEMEDİM** ve üretmiş gibi yazmıyorum. Hatanın var olduğu ve `max_locks_per_transaction` artırmayı önerdiği belgelidir (§15); **bu modülde gözlenmedi.**

**Pratik sonuç:** Bu parametreyi "işlem başına kaç kilit" diye ayarlama. Doğru sezgi: **paylaşılan bir havuz** var, partition'lı tablolara veya yüzlerce tabloya dokunan işlemler onu hızlı tüketir, ve tükendiğinde hata **kilidi son isteyene** gelir — suçlu olana değil.

---

#### Örnek 12 — `SIReadLock`: [M13a](M13a_transaction_acid_izolasyon.md)'nın SSI'sının kilit ayağı

[M13a](M13a_transaction_acid_izolasyon.md) `SERIALIZABLE`'ın **SSI** (iyimser) olduğunu söyledi. Kilit tarafı şöyle görünür:

```sql
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT count(*) FROM test_m14.hesap WHERE bakiye > 0;
```
```
 locktype |     iliski     | page | tuple |    mode    | granted 
----------+----------------+------+-------+------------+---------
 relation | test_m14.hesap |      |       | SIReadLock | t
```

**`SERIALIZABLE` OKUDUĞUNU da kilitler.** Aynı sorgu `READ COMMITTED`'de:
```
READ COMMITTED'de SIReadLock sayisi = 0
```

**Ama `SIReadLock` diğerlerinden farklıdır: hiçbir şeyi ENGELLEMEZ.** Bir *iz*dir — "bu işlem bunu okudu" kaydı. PostgreSQL bu izleri kullanarak `COMMIT` anında tehlikeli bir desen oluşup oluşmadığına bakar ve gerekirse `40001` verir ([M13a](M13a_transaction_acid_izolasyon.md) §5 Örnek 6'nın write skew tespiti).

**Bedeli bellek:** `max_pred_locks_per_transaction` (bu ortamda 64) dolarsa PostgreSQL izleri **kabalaştırır** (satır → sayfa → tablo). Kabalaşma yanlış pozitif `40001` üretir: gerçekte çakışmayan işlemler iptal edilir. `SERIALIZABLE` kullanan sistemlerde retry oranı beklenmedik şekilde yükseliyorsa buraya bakılır.

---

#### Örnek 13 — Advisory lock: veritabanının bilmediği kaynağı korumak

Bazen korunacak şey bir satır değildir: "aynı anda yalnız bir sunucu gecelik raporu üretsin" gibi.

```sql
SELECT pg_advisory_lock(42);
```
```
 locktype | objid |     mode      | granted 
----------+-------+---------------+---------
 advisory |    42 | ExclusiveLock | t
```

İkinci oturum **beklemeden** denerse:
```sql
SELECT pg_try_advisory_lock(42);
```
```
 alabildi_mi 
-------------
 f
```

**`false` döndü — bloke olmadı, hata da vermedi.** Cron/işçi koordinasyonu için doğru desen budur: alamadıysan sessizce çık.

**İki tuzak:** (1) `pg_advisory_lock` **oturum** ömürlüdür — `COMMIT`/`ROLLBACK` onu bırakmaz; bağlantı havuzu kullanıyorsan kilit bir sonraki isteğe sızar. İşlem ömürlü isteyen `pg_advisory_xact_lock` kullanmalı. (2) Anahtar uzayı **global**dır; kütüphaneler ve senin kodun aynı sayıyı seçebilir — sabitleri tek yerde topla.

---

#### Örnek 14 — ★ `SKIP LOCKED` verimi ([M13a](M13a_transaction_acid_izolasyon.md) §9.3'ün ölçümsüz borcu)

[M13a](M13a_transaction_acid_izolasyon.md) kuyruk desenini gösterdi ama ölçmedi. 100 iş, 5 işçi; her iş 20 ms sürüyor ve **transaction açık tutuluyor**.

```sql
BEGIN;
WITH is_al AS (
  SELECT id FROM test_m14.kuyruk WHERE durum='bekliyor'
  ORDER BY id LIMIT 1 FOR UPDATE SKIP LOCKED     -- ← tek fark
)
UPDATE test_m14.kuyruk k SET durum='alindi', alan_pid=pg_backend_pid()
FROM is_al WHERE k.id = is_al.id;
SELECT pg_sleep(0.02);    -- isin suresi
COMMIT;
```

**3'er koşum:**
```
--- SKIP LOCKED ---
  R1  sure=0.46s      R2  sure=0.47s      R3  sure=0.46s
--- (SKIP LOCKED YOK) ---
  R1  sure=2.20s      R2  sure=2.20s      R3  sure=2.18s
```

| | süre bandı |
|---|---|
| `SKIP LOCKED` | **0.46 – 0.47 s** |
| `SKIP LOCKED` yok | **2.18 – 2.20 s** |

Bantlar örtüşmüyor → **~4.7×**. Ve sayı tesadüf değil: **5 işçi** var, `SKIP LOCKED`'sız süre tek işçininkinin **tam 5 katı** — yani paralellik **tamamen** çökmüş, işçiler seri çalışmış. Hepsi `ORDER BY id LIMIT 1` ile **aynı** satırı istedi, dördü bekledi.

Her iki durumda da 100 işin tamamı alındı ve 5 işçiye 20'şer dağıldı (dağılım işçi başına 20 iterasyonla sabitlendiği için buradaki fark **süredir**, dağılım değil):
```
 alinan_is | isci_sayisi | en_az | en_cok 
       100 |           5 |    20 |     20
```

> **★ İLK ÖLÇÜMÜM ANLAMSIZDI ve modüle ders olarak girdi.** İşçileri her iş için ayrı bir `psql` çağrısı olarak yazmıştım. Her çağrı yeni bağlantı, her ifade kendi işlemi → kilit hiç tutulmadı → iki sürüm de 0.47 s çıktı ve "`SKIP LOCKED` işe yaramıyor" gibi göründü. İşçileri **tek oturumda, işlemi açık tutan** hâle çevirince gerçek fark ortaya çıktı. [M13a](M13a_transaction_acid_izolasyon.md) §7 T10'un tekrarı: *deney beklenen olguyu göstermiyorsa önce deneyi sorgula.*

---

#### Örnek 15 — ★★ [MySQL] Aynı SQL, aynı izolasyon seviyesi, ZIT sonuç

Tezgah: `id` değerleri **1, 5, 10** — arada **boşluklar** var. Her iki motorda da aynı senaryo, `REPEATABLE READ`:

```
A: BEGIN; SELECT * FROM t WHERE id BETWEEN 2 AND 8 FOR UPDATE;   (açık kalır)
B: INSERT INTO t VALUES (6, 'alti');                              (id=6 YOK, boşluk)
```

**MySQL 8.4 — A'nın aldığı kilitler:**
```
+-----------+-----------+-------------+-----------+
| LOCK_TYPE | LOCK_MODE | LOCK_STATUS | LOCK_DATA |
+-----------+-----------+-------------+-----------+
| TABLE     | IX        | GRANTED     | NULL      |
| RECORD    | X,GAP     | GRANTED     | 10        |
| RECORD    | X         | GRANTED     | 5         |
+-----------+-----------+-------------+-----------+
```
**B'nin `INSERT`'i:**
```
ERROR 1205 (HY000): Lock wait timeout exceeded; try restarting transaction
```

**PostgreSQL 17 — A'nın aldığı kilitler:**
```
 locktype |     iliski      |     mode     | granted 
----------+-----------------+--------------+---------
 relation | test_m14.bosluk | RowShareLock | t
```
**B'nin `INSERT`'i:**
```
INSERT 0 1
```

**Son durum:**
```
PG son durum   : 1,5,6,10        ← 6 eklendi
MySQL son durum: 1,5,10          ← 6 EKLENEMEDI
```

| | PostgreSQL | MySQL |
|---|---|---|
| Var **olmayan** satır kilitlenir mi | ❌ | ✅ `X,GAP` |
| Boşluğa `INSERT` | **geçer** | **bloke** |
| A'nın kilit sayısı | 1 (tablo düzeyi) | 3 (tablo + 2 kayıt) |

**Yorum:** MySQL boşluğu kilitler çünkü `REPEATABLE READ`'de **phantom'ı kilitle** önler. PostgreSQL aynı sonucu **snapshot** ile elde eder ([M13b](M13b_mvcc_icten_disa.md) Örnek 5) ve kilide ihtiyaç duymaz — [M13a](M13a_transaction_acid_izolasyon.md) §5 Örnek 5'te PG'nin RR'sinin phantom'ı zaten önlediğini ölçmüştük. **Aynı garanti, iki farklı mekanizma; biri bedeli kilitle, diğeri versiyonla ödüyor.**

**Taşıma sonucu:** PostgreSQL'de yazılıp iyi çalışan aralık-kilitleyen kod MySQL'e taşınınca **sebepsiz bloke olur ve deadlock üretir**. MySQL'de aralık `FOR UPDATE`'lerini dar tut; mümkünse tekil anahtarla kilitle. Derin karşılaştırma **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)**'ye aittir.

---

#### Örnek 16 — [SQLite] Kilit yok, deadlock da yok

```sql
SELECT * FROM hesap WHERE id=1 FOR UPDATE;
```
```
Parse error near line 1: near "FOR": syntax error
```

A yazma kilidini tutarken (`BEGIN IMMEDIATE` + `UPDATE`) B'nin yazma denemesi — **ham çıktının tamamı**:
```
0
Error near line 2: database is locked
Error near line 3: database is locked
Error near line 4: cannot commit - no transaction is active
```

B'nin **okuma** denemesi:
```
0
B okudu bakiye=1002
```

**Okuma çalıştı ve A'nın commit etmemiş değerini görmedi** — [M13a](M13a_transaction_acid_izolasyon.md) §4.3'ün doğrulaması.

**`busy_timeout` davranışı:**

| ayar | sonuç |
|---|---|
| `busy_timeout=0` | anında `database is locked` |
| `busy_timeout=6000` | **3.07 s bekledi**, A commit edince yazdı |

**Sonuç:** SQLite'ta deadlock **oluşamaz** (tek yazıcı → döngü imkânsız). Uygulamada yapılacak tek şey `busy_timeout` ayarlamak ve `SQLITE_BUSY`'yi retry etmektir.

> **★ Bu ölçüm kolayca yanlış okunur.** `PRAGMA busy_timeout=0` kendi çıktısını (`0`) basar; çıktıyı `head -1` gibi bir filtreyle kesersen ilk satırda bu `0`'ı görür, ardından gelen `database is locked` hatasını kaçırırsın. Deneyi tek SQL bloğu olarak çalıştır ve **filtresiz** ham çıktıya bak. [M13a](M13a_transaction_acid_izolasyon.md)'nın "`head -1` hatayı maskeledi" dersinin tekrarı.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

Kendi ortamında koştur:

```sql
-- 1) su an bekleyen var mi?
SELECT a.pid, pg_blocking_pids(a.pid) AS bekleten, a.wait_event_type, a.wait_event,
       now()-a.state_change AS suredir, left(a.query,60)
FROM pg_stat_activity a WHERE cardinality(pg_blocking_pids(a.pid)) > 0;

-- 2) hangi kilitler tutuluyor?
SELECT l.mode, count(*) FROM pg_locks l GROUP BY 1 ORDER BY 2 DESC;

-- 3) uc zaman asimi ayarin
SELECT name, setting FROM pg_settings
WHERE name IN ('deadlock_timeout','lock_timeout','statement_timeout',
               'max_locks_per_transaction','max_pred_locks_per_transaction');
```

**Gerçek çıktı (bu ortam, modül sonu — tezgahlar düşürüldükten sonra):**
```
 pid | bekleten | wait_event_type | wait_event 
-----+----------+-----------------+------------
(0 rows)

      mode       | count 
-----------------+-------
 ExclusiveLock   |     1
 AccessShareLock |     1

              name              | setting 
--------------------------------+---------
 deadlock_timeout               | 1000
 lock_timeout                   | 0
 max_connections                | 100
 max_locks_per_transaction      | 64
 max_pred_locks_per_transaction | 64
 statement_timeout              | 0
```

**Üç gözlem:**

1. **Birinci sorgu boş** — bekleyen yok, sistem sağlıklı. Üretimde bu sorgunun **sürekli** boş dönmesi beklenir; dolu dönüyorsa §10.4'ün protokolüne gir.
2. **İkinci sorgudaki iki kilit sorgunun KENDİSİNE ait** — `AccessShareLock` (`pg_locks`'u okuyor) ve kendi xid'i üzerindeki `ExclusiveLock` (Örnek 4). Yani "boş sistem" bile iki kilit gösterir; sayarken bunu çıkar.
3. **`lock_timeout = 0` — sınırsız.** Bu varsayılan üretimde tehlikelidir.

**Soru:** `lock_timeout=0` üretimde ne anlama gelir? Örnek 3'ün C oturumu `lock_timeout='3s'` ayarlı olmasaydı ne kadar beklerdi? (Cevap: A bitene kadar — yani **belirsiz**. Ve o süre boyunca arkasında biriken her istek de bekler; §9.2'nin eğrisi.)

#### SV2 — Modifiye Et & Hipotez Kur

Örnek 1'in matris ölçümünü **satır kilitleri için** tekrarla — ama önce **tahmin yaz**.

`FOR KEY SHARE` tutulurken `UPDATE` (düz, `FOR UPDATE` değil) denenirse ne olur? Peki `UPDATE`, **anahtar olmayan** bir sütunu değiştiriyorsa? Ya anahtarı değiştiriyorsa?

Tahminini yaz, sonra ölç. Sonucu Örnek 5'in `HEAP_KEYS_UPDATED` bitiyle açıkla.

#### SV3 — Sıfırdan Yaz

Bir **tıkanma teşhis view'ı** yaz. Şunları tek sorguda versin:

- bekleyen her oturum ve onu bekleten **kök** oturum (zincirin en başındaki — `pg_blocking_pids()` yalnız bir adım gösterir; **özyinelemeli CTE gerekiyor**, [M07](M07_cte.md))
- bekleme süresi ve `wait_event`
- kök oturumun ne yaptığı (`query`, `state`, `xact_start`)
- kök oturum `idle in transaction` ise **işaretle** ([M13b](M13b_mvcc_icten_disa.md) §8.3'ün DoS vektörü)

**Doğrulama ölçütü:** Örnek 3'ün üç oturumlu tezgahını kur; view C'yi B'ye, B'yi A'ya bağlamalı ve **kök olarak A'yı** göstermeli.

#### SV4 — Üretim Senaryosu **(ZORUNLU)**

> **Bu bölüm tamamlanmadan modül bitmiş sayılmaz.**

Elinde şu var:

```
- siparis tablosu: 400 GB, 7/24 yazma trafigi
- Gorev: yeni bir sutun ekle + o sutuna index kur + bir CHECK constraint koy
- Bakim penceresi: YOK. Kesinti butcesi: 5 saniye.
- Gecen ay ayni islem denendi, site 4 dakika kapandi.
- Ayrica: gunde ~200 deadlock aliniyor, hepsi ayni iki tabloda.
```

Üret:

1. **Gecen ay ne oldu?** Örnek 3'ün mekanizmasıyla açıkla — 4 dakika nereden geldi? (İpucu: DDL'in süresi değildi.)
2. **Adım adım güvenli plan.** Her adım için: alınan kilit modu (Örnek 2'nin tablosundan), süresi, ve o modun neyi engellediği (Örnek 1'in matrisinden). `lock_timeout` değerlerini **sayıyla** ver ve gerekçelendir. `NOT VALID` + `VALIDATE` ayrımını kullan ([M09](M09_veri_butunlugu.md)).
3. **Başarısızlık planı.** `lock_timeout` dolarsa ne olur? Retry kaç kez, hangi aralıkla? ([M13a](M13a_transaction_acid_izolasyon.md) §10.1'in iskeleti + jitter.)
4. **200 deadlock/gün.** Önce **teşhis** sorgusunu yaz (hangi iki tablo, hangi sıra?), sonra müdahaleyi. Örnek 8'in kuralını uygula ve **düzeldiğini nasıl kanıtlayacağını** söyle.
5. **Hangi adım `ACCESS EXCLUSIVE` alıyor ve kaç milisaniye tutuyor?** 5 saniyelik bütçeye sığdığını göster.

**Savunma ölçütü:** Her kararın yanında onu doğrulayan bir ölçüm veya matris hücresi olmalı. "`CONCURRENTLY` kullanırım" yetersiz; "`SUE`/`RE` hücresi `.` olduğu için yazma sürer" gerekli.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — ★ Kilit uyumluluğunu ikili bir ilişki sanmak

**Kanıt:** Örnek 3 — C'nin `ACCESS SHARE`'i A'nın `ACCESS SHARE`'iyle **uyumlu**, yine de `lock timeout` yedi; çünkü araya bekleyen bir `ACCESS EXCLUSIVE` girmişti.
**Kural:** Kuyruk vardır ve sıralıdır. "Benim sorgum sadece okuyor, engellenemez" **yanlıştır**.

#### T2 — ★ Üretimde `lock_timeout` ayarlamadan DDL çalıştırmak

**Kanıt:** Varsayılan `lock_timeout = 0` — **sınırsız**. Örnek 3'ün B oturumu, C'yi ve arkasından gelen her şeyi A bitene kadar bekletir.
**Doğrusu:** `SET lock_timeout='2s';` sonra DDL. Alamazsan **başarısız ol ve tekrar dene** — sitenin kapanmasından iyidir (§10.1).

#### T3 — Deadlock'ta hangi tarafın öleceğini varsaymak

**Kanıt:** Örnek 7 — 3 koşumda kurban **B, A, A**. Kural yok.
**Doğrusu:** Her iki taraf da `40P01` yakalamalı ve **tüm işlemi** yeniden çalıştırmalı ([M13a](M13a_transaction_acid_izolasyon.md) §7 T2: retry aynı kör mantığı tekrar etmek değildir).

#### T4 — Deadlock'u `deadlock_timeout` düşürerek "çözmek"

**Kanıt:** Örnek 9 — sabit ~1.03 s bileşen tespit gecikmesidir. Düşürmek deadlock'u önlemez, yalnız **her normal beklemede** graf taraması tetikler.
**Doğrusu:** Kilit sırasını düzelt (Örnek 8). Deadlock **kaynağında** çözülür.

#### T5 — Çok satır kilitlerken `ORDER BY` yazmamak

**Kanıt:** Örnek 7 vs 8 — tek fark sıraydı: 3/3 deadlock → 0/3 deadlock.
**Kural:** `... ORDER BY id FOR UPDATE`. [M13a](M13a_transaction_acid_izolasyon.md) §7 T8'de kural olarak konmuştu, burada kanıtlandı.

#### T6 — ★ `max_locks_per_transaction`'ı işlem başına tavan sanmak

**Kanıt:** Örnek 11 — 64 ayarıyla tek işlemde **303**, eşzamanlı **18.062** kilit, sıfır hata.
**Doğrusu:** Paylaşılan bir havuzun **boyutlandırma çarpanıdır**. Ve hata tükendiğinde **son isteyene** gelir — suçluya değil; teşhiste kilit sayısına bakılır, hatayı alana değil.

#### T7 — `pg_locks` boş diye "kilit yok" demek

**Kanıt:** Örnek 4 — bir satır `FOR UPDATE` ile kilitliyken `pg_locks`'ta o satır için **hiçbir kayıt yok**; kilit `xmax`'ta.
**Doğrusu:** Satır kilidi beklemesini `wait_event='transactionid'` ile teşhis et (Örnek 10), `pg_locks`'ta satır arayarak değil.

#### T8 — `pg_advisory_lock`'u bağlantı havuzunda kullanmak

**Kanıt:** Örnek 13 — oturum ömürlüdür; `COMMIT` bırakmaz.
**Doğrusu:** Havuz varsa `pg_advisory_xact_lock` (işlem sonunda otomatik bırakılır) veya açık `pg_advisory_unlock`. Aksi hâlde kilit bir sonraki isteğe sızar ve **teşhisi neredeyse imkânsız** bir tıkanma üretir.

#### T9 — Kuyruk desenini `SKIP LOCKED`'sız yazmak

**Kanıt:** Örnek 14 — 5 işçi, `SKIP LOCKED`'sız süre tek işçininkinin **tam 5 katı**; paralellik tamamen çökmüş (0.46 s → 2.19 s).
**Doğrusu:** `FOR UPDATE SKIP LOCKED`. `ORDER BY ... LIMIT 1` ile birlikte tüm işçilerin **aynı** satırı istemesi tasarımın doğasıdır; `SKIP LOCKED` bunu ücretsiz çözer.

#### T10 — ★ PG'de yazılmış aralık kilidini MySQL'e taşımak [MySQL]

**Kanıt:** Örnek 15 — aynı SQL, aynı izolasyon seviyesi: PG'de `INSERT 0 1`, MySQL'de `ERROR 1205`. Son durum 1,5,**6**,10 vs 1,5,10.
**Kural:** InnoDB `REPEATABLE READ`'de **gap lock** alır. MySQL'de aralık `FOR UPDATE`'lerini dar tut; geniş aralık kilitlemek deadlock üretir.

#### T11 — ★ Eşzamanlı deneyde karşı tarafı doğrulamadan ölçmek

**Bu modülde iki kez yaşandı.** (1) `SKIP LOCKED` ölçümü: her iş için ayrı `psql` çağrısı = ayrı bağlantı + ayrı işlem → hiç çekişme yok, fark 0 çıktı. (2) SQLite ölçümünde `PRAGMA` çıktısı ve wrapper'ın `-cmd` davranışı gerçek hatayı iki kez maskeledi.
**Kural ([M13a](M13a_transaction_acid_izolasyon.md) T10 + [M13b](M13b_mvcc_icten_disa.md)'den):** Her eşzamanlı ölçümden önce karşı tarafın **o durumda olduğunu ayrı bir sorguyla doğrula**; çıktıyı **filtreleme**. Bu modülün 64 hücrelik matrisinin her turunda tutucunun kilidi `pg_locks`'tan teyit edildi.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 Kilit bir DoS vektörüdür — ve yetki gerektirmez

Örnek 3'ün mekanizması saldırgan gözüyle: `ALTER TABLE` yetkisi olan **tek** bir hesap, uzun bir `SELECT` varken DDL göndererek **tüm okuma trafiğini** durdurur. Yetki "tablo sahibi" olmak; egzotik bir şey değil, sıradan bir deploy hesabı.

Daha da ucuzu, hiçbir DDL yetkisi gerektirmeyen hâli:
```sql
BEGIN; SELECT * FROM kritik_tablo WHERE id = 1 FOR UPDATE;  -- ve bekle
```
Bu satırı **kilitlemeye veya değiştirmeye** çalışan her işlem (`UPDATE`, `DELETE`, `SELECT ... FOR UPDATE/SHARE`, satıra FK ile bağlanan `INSERT`) donar. Düz `SELECT` **donmaz** — MVCC sayesinde satırın son commit'li sürümünü kilitsiz okur ([M13b](M13b_mvcc_icten_disa.md)). [M13b](M13b_mvcc_icten_disa.md) §8.3'ün şişme DoS'unun kilit kardeşi — ve **aynı savunma** işe yarar:

```sql
ALTER SYSTEM SET idle_in_transaction_session_timeout = '5min';
ALTER SYSTEM SET transaction_timeout = '30min';   -- PG 17+
ALTER SYSTEM SET log_lock_waits = on;             -- deadlock_timeout'u asan beklemeleri logla
```

#### 8.2 Kilit bir yan kanaldır

`pg_locks` **herkese okunabilir**. Yetkisiz bir kullanıcı kendi göremediği tablolardaki kilit trafiğini gözleyerek çıkarım yapabilir: hangi tablo ne sıklıkla yazılıyor, ne zaman toplu iş koşuyor, hangi satır (`tuple` kilidi) sıcak. [M05](M05_aggregate_group_by.md) §8'in "agrega çıkarım sızıntısı" dersinin eşzamanlılık karşılığıdır.

Hassas ortamda `pg_stat_activity`'nin `query` sütunu zaten kısıtlıdır (`pg_read_all_stats` gerekir); **`pg_locks` için böyle bir kısıt yoktur** — tehdit modelinde bunu varsay.

#### 8.3 Deadlock retry'ı bir yeniden yürütme (replay) riskidir

`40P01` sonrası işlemi tekrar çalıştırıyorsun. İşlem **yan etkili** bir şey yaptıysa (ödeme çağrısı, e-posta, mesaj kuyruğuna yazma) retry onu **tekrarlar**.

**Doğru desen ([M13a](M13a_transaction_acid_izolasyon.md) §7 T7'nin devamı):** yan etkiyi transaction dışına al veya **outbox** kullan — yan etkiyi aynı transaction'da bir tabloya yaz, ayrı bir işçi onu commit'ten *sonra* gerçekleştirsin. Böylece retry outbox satırını da geri alır ve çift gönderim olmaz.

---

### 9. PERFORMANS BOYUTU

#### 9.1 Ölçüm disiplini notu

**Bu modül [M13b](M13b_mvcc_icten_disa.md)'nin devrettiği süre boyutunu ölçer.** Üç süre iddiasının hepsi **3 koşumluk ve örtüşmeyen bant**tır ([M12](M12_window_functions.md) kuralı):

| İddia | Bant | Örnek |
|---|---|---|
| Deadlock tespiti sabit maliyet | uyku 1.0s → 2.027-2.029 s · uyku 0.3s → 1.324-1.330 s ⇒ **~1.03 s sabit** | Ör. 9 |
| `SKIP LOCKED` kazancı | 0.46-0.47 s vs 2.18-2.20 s ⇒ **~4.7×** | Ör. 14 |
| SQLite `busy_timeout` beklemesi | **3.07 s** (tek ölçüm — yapısal: bekledi ve başardı) | Ör. 16 |

Diğer tüm iddialar yapısaldır (hangi mod, bloke oldu mu, hangi bit, kaç kilit).

#### 9.2 Kilidin gerçek maliyeti bekleme değil, **yayılmadır**

Tek bir bekleyen işlem ucuzdur. Pahalı olan, o beklemenin **arkasında biriken kuyruktur** (Örnek 3). Üretimde gözlenen tipik eğri:

```
t=0    A uzun sorgu basladi              → etki: yok
t=40   B ALTER TABLE geldi, sıraya girdi → etki: yok (henuz)
t=40.1 C,D,E... SELECT'ler B'nin arkasinda birikiyor
t=41   baglanti havuzu doldu             → ETKI: TUM UYGULAMA
```

**Uygulamanın çökmesi kilit yüzünden değil, bağlantı havuzunun tükenmesi yüzündendir.** Bu yüzden kilit izlemesi bağlantı izlemesiyle birlikte okunur.

#### 9.3 `SKIP LOCKED`'ın verim etkisi — ölçülmüş

Örnek 14: 5 işçi, 100 iş, iş süresi 20 ms.

| | süre | paralellik |
|---|---|---|
| `SKIP LOCKED` | 0.46-0.47 s | **tam** (5 işçi eş zamanlı) |
| yok | 2.18-2.20 s | **yok** (tek işçininkinin 5 katı = seri) |

Kuyruk sistemlerinde bu fark işçi sayısıyla **doğrusal büyür**: 20 işçi olsaydı `SKIP LOCKED`'sız süre ~20× olurdu. Kuyruk deseni yazıyorsan `SKIP LOCKED` opsiyonel değildir.

#### 9.4 Deadlock'un bedeli gecikmeden ibaret değil

Her deadlock: **~1 s tespit gecikmesi** (Ör. 9) + iptal edilen işlemin o ana kadarki **tüm işi çöpe** + retry'ın **tam maliyeti**. Günde 200 deadlock alan bir sistem (SV4'ün senaryosu) yalnız gecikmede ~200 saniye kaybeder; asıl kayıp tekrarlanan iştir.

Ve retry'lar **aynı anda** tetiklenirse yeniden çarpışırlar — bu yüzden [M13a](M13a_transaction_acid_izolasyon.md)'nın **jitter**'lı üstel geri çekilmesi zorunludur.

#### 9.5 Kilit izleme sorgusu — üretimde alarm

```sql
-- ALARM: 30 sn'den uzun bekleyen var mi?
SELECT count(*) FROM pg_stat_activity
WHERE cardinality(pg_blocking_pids(pid)) > 0
  AND now() - state_change > interval '30 seconds';

-- ALARM: ACCESS EXCLUSIVE bekleyen var mi? (Ornek 3'un erken uyarisi)
SELECT count(*) FROM pg_locks
WHERE mode = 'AccessExclusiveLock' AND NOT granted;
```

**İkincisi kritiktir:** bekleyen bir `AccessExclusiveLock` gördüğün an, arkasında kuyruk **birikmeye başlamıştır**. Bu metrik tıkanmayı yayılmadan **önce** yakalar.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Güvenli üretim DDL'i — dört kural

```sql
-- 1) HER ZAMAN lock_timeout
SET lock_timeout = '2s';

-- 2) DDL'i KISA tut; tarama gerektiren isi ayir (M09)
ALTER TABLE siparis ADD CONSTRAINT ck_tutar CHECK (tutar >= 0) NOT VALID;  -- ~ms, AE
-- ... ayri bir islemde:
SET lock_timeout = 0;                          -- bu adim kuyruk yaratmaz
ALTER TABLE siparis VALIDATE CONSTRAINT ck_tutar;   -- SHARE UPDATE EXCLUSIVE

-- 3) Index'i DAIMA CONCURRENTLY (Ornek 2: SUE, yazmayi engellemez)
CREATE INDEX CONCURRENTLY ix_siparis_kampanya ON siparis(kampanya_kodu);

-- 4) Basarisizsa RETRY — jitter ile
```

**Neden `VALIDATE` adımında `lock_timeout` kaldırılıyor?** Çünkü aldığı `SHARE UPDATE EXCLUSIVE`, `ACCESS SHARE` ve `ROW EXCLUSIVE` ile **çakışmaz** (Örnek 1'in matrisi) — yani okuma ve yazmayı engellemez, kuyruk yaratmaz. Uzun sürmesi sorun değildir.

**Deploy betiği iskeleti:**
```bash
for deneme in 1 2 3 4 5; do
  psql -v ON_ERROR_STOP=1 -c "SET lock_timeout='2s'; ALTER TABLE ..." && break
  sleep $(( (RANDOM % 5) + deneme * 2 ))    # ustel + jitter
done
```

#### 10.2 Deadlock'suz toplu güncelleme

```sql
-- YANLIS: sira uygulamadan geliyor, her istek farkli
UPDATE hesap SET bakiye = bakiye + v FROM unnest($1::int[], $2::numeric[]) AS t(id,v)
WHERE hesap.id = t.id;

-- DOGRU: kilitleri once ve DETERMINISTIK sirayla al
WITH kilitli AS (
  SELECT id FROM hesap WHERE id = ANY($1) ORDER BY id FOR UPDATE
)
UPDATE hesap h SET bakiye = h.bakiye + t.v
FROM unnest($1::int[], $2::numeric[]) AS t(id,v)
WHERE h.id = t.id AND h.id IN (SELECT id FROM kilitli);
```

`ORDER BY id FOR UPDATE` tüm kilitleri **artan sırada** alır. İki istek hangi sırayla gelirse gelsin, kilit sırası aynıdır → **döngü oluşamaz** (Örnek 8).

#### 10.3 Kuyruk deseni — üretim iskeleti

```sql
BEGIN;
WITH is_al AS (
  SELECT id FROM is_kuyrugu
  WHERE durum = 'bekliyor' AND calisma_zamani <= now()
  ORDER BY oncelik DESC, id
  LIMIT 1
  FOR UPDATE SKIP LOCKED          -- ← Ornek 14: 4.7x
)
UPDATE is_kuyrugu k
SET durum = 'isleniyor', alan_pid = pg_backend_pid(), baslangic = now()
FROM is_al WHERE k.id = is_al.id
RETURNING k.*;
-- ... isi yap (KISA tut; harici cagriyi ISLEM DISINA al — §8.3) ...
COMMIT;
```

**Üç kural:** (1) `SKIP LOCKED` zorunlu, (2) iş kısa olmalı — uzun işte transaction'ı açık tutma, satırı `isleniyor` işaretleyip **commit et**, (3) çöken işçiler için `baslangic` üzerinden zaman aşımı toparlaması yaz.

#### 10.4 Tıkanma teşhis koşusu — 60 saniyelik protokol

```sql
-- 1) Kim bekliyor, kim bekletiyor?
SELECT a.pid, pg_blocking_pids(a.pid), a.wait_event_type, a.wait_event,
       now()-a.state_change AS suredir, left(a.query,80)
FROM pg_stat_activity a WHERE cardinality(pg_blocking_pids(a.pid)) > 0
ORDER BY a.state_change;

-- 2) wait_event'e gore dallan:
--    'relation'      -> TABLO kilidi -> DDL/VACUUM FULL ariyorsun (Ornek 3)
--    'transactionid' -> SATIR kilidi -> uzun islem ariyorsun (Ornek 4)
--    'tuple'         -> ayni satirda kuyruk

-- 3) Kok sebep: en eski islem
SELECT pid, state, now()-xact_start AS islem_suresi, left(query,80)
FROM pg_stat_activity WHERE xact_start IS NOT NULL ORDER BY xact_start LIMIT 5;

-- 4) 'idle in transaction' ise -> M13b §8.3, sorun kilit degil DISIPLIN
```

**Müdahale sırası:** önce kök işlemi bul, `idle in transaction` ise **kapat**; değilse iptal etmeden önce ne yaptığını anla. `pg_cancel_backend` (nazik) → `pg_terminate_backend` (sert).

---

### 11. MİNİ PROJE — "Deadlock Fabrikası ve Kapatılması"

**Görev:** Deadlock üreten gerçekçi bir iş akışı kur, oranını **ölç**, düzelt, ve düzeldiğini **kanıtla**.

**Kurulum:**
```sql
CREATE SCHEMA test_mini;
CREATE TABLE test_mini.hesap (id int PRIMARY KEY, bakiye numeric(12,2) NOT NULL);
INSERT INTO test_mini.hesap SELECT g, 1000 FROM generate_series(1,20) g;
CREATE TABLE test_mini.log (id serial PRIMARY KEY, olay text, an timestamptz DEFAULT now());
```

**Adımlar:**

1. **Transfer fonksiyonu yaz** — `transfer(kaynak, hedef, tutar)`: kaynaktan düş, hedefe ekle, `log`'a yaz. Kilit sırasını **parametre sırasına** bırak (kasıtlı hata).
2. **Fabrika kur** — 8 paralel işçi, her biri 50 rastgele transfer (`kaynak`/`hedef` rastgele 1-20). Koştur.
3. **Ölç:** kaç `40P01` alındı? Toplam süre? Deadlock **oranı** (deadlock / toplam işlem)?
4. **İnvaryant kontrolü:** toplam bakiye **20.000** kalmış mı? ([M13a](M13a_transaction_acid_izolasyon.md)'nın mini projesindeki "yoktan para yaratma" dersi — deadlock'ta ölen işlemin **kısmen** yazmadığını doğrula.)
5. **Düzelt:** kilitleri `ORDER BY id` ile önceden al (§10.2'nin deseni). Fonksiyonun geri kalanına **dokunma**.
6. **Tekrar ölç** — aynı 8 işçi, aynı 50 transfer. Deadlock oranı ne oldu?
7. **Retry ekle** — `40P01` yakalayan, üstel geri çekilmeli + **jitter**'lı sarmalayıcı ([M13a](M13a_transaction_acid_izolasyon.md) §10.1). Sabit gecikmeyle de ölç ve farkı göster.

**Teslim ölçütleri — hepsi zorunlu:**

- [ ] Adım 3 ve 6'da deadlock sayısı **gerçek çıktıyla** raporlanmış
- [ ] Süre iddiası varsa **≥3 koşumluk bant** ([M12](M12_window_functions.md) kuralı)
- [ ] Adım 4'ün invaryantı **her iki sürümde de** kontrol edilmiş
- [ ] Adım 7'de jitter'lı ve jitter'sız retry **ayrı ayrı** ölçülmüş
- [ ] Deadlock kurbanının **değiştiği** gösterilmiş (Örnek 7 — tek koşumla "A ölüyor" deme)
- [ ] `DROP SCHEMA test_mini CASCADE;` ile temizlenmiş

**Tuzak uyarısı:** Adım 5'te `ORDER BY id FOR UPDATE`'i **transferin başına** koymalısın. Fonksiyonun içinde önce `UPDATE kaynak`, sonra kilit almaya çalışırsan sıra yine parametrelerden gelir ve deadlock **devam eder**. Kilit sırası, ilk kilidi aldığın anda belirlenir — **bunu fark etmek görevin bir parçasıdır.**

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M14](../cevaplar/M14_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Bir `SELECT` 10 dakikadır bekliyor. `wait_event_type='Lock'`, `wait_event='relation'`. **Karşıda ne var, nasıl bulursun, ne yaparsın?** (Örnek 1'in matrisinden hangi modlar mümkün?)

**S2.** İki geliştirici tartışıyor. A: *"`CREATE INDEX` üretimde güvenli, sadece okuma yapıyor."* B: *"Hayır, tabloyu tamamen kilitliyor."* **İkisi de yanlış. Doğrusunu matristen okuyup yaz** ve doğru komutu ver.

**S3.** Bir kuyruk işçisi şu sorguyu kullanıyor ve 10 işçiye çıkarınca **hiç hızlanmıyor**:
```sql
SELECT id FROM isler WHERE durum='bekliyor' ORDER BY id LIMIT 1 FOR UPDATE;
```
**Sebebi nedir, tek kelimelik düzeltme nedir, beklenen kazanç ne kadardır?**

**S4.** `pg_locks`'ta bir tablo için hiçbir satır yok ama iki oturum birbirini bekliyor. **Nasıl olur? Hangi sorguyla teşhis edersin?**

**S5.** Bir ekip `deadlock_timeout`'u 1s'den 100ms'ye düşürdü. Deadlock sayısı **değişmedi**, ama sistem genel olarak **yavaşladı**. **Açıkla.**

**S6.** [Motor farkı] PostgreSQL'de sorunsuz çalışan şu kod MySQL'e taşınınca deadlock üretmeye başladı:
```sql
BEGIN; SELECT * FROM rezervasyon WHERE oda_id=5 AND tarih BETWEEN '2026-08-01' AND '2026-08-07' FOR UPDATE;
```
**Sebebini söyle ve MySQL için düzelt.**

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| 8 kilit modunun çatışma matrisini okuyabiliyorum | ☐ Evet ☐ Hayır | Ör. 1 · S1, S2 |
| Bir komutun hangi kilidi aldığını ölçebiliyorum | ☐ Evet ☐ Hayır | Ör. 2'yi kendi tablomda tekrarladım |
| Kuyruk tuzağını açıklayıp üretebiliyorum | ☐ Evet ☐ Hayır | Ör. 3'ün üç oturumu |
| Satır kilidinin `xmax`'ta olduğunu gösterebiliyorum | ☐ Evet ☐ Hayır | Ör. 4, `LOCK_ONLY` biti |
| Dört satır kilidi modunu ayırt edebiliyorum | ☐ Evet ☐ Hayır | Ör. 5-6 |
| Deadlock üretip `DETAIL`'ini okuyabiliyorum | ☐ Evet ☐ Hayır | Ör. 7 |
| Deadlock'u kilit sırasıyla kapatabiliyorum | ☐ Evet ☐ Hayır | Ör. 8 + §11 |
| `deadlock_timeout`'un ne olduğunu ölçtüm | ☐ Evet ☐ Hayır | Ör. 9 · S5 |
| Bir tıkanmayı 60 saniyede teşhis edebiliyorum | ☐ Evet ☐ Hayır | Ör. 10 + §10.4 |
| Güvenli üretim DDL'i yazabiliyorum | ☐ Evet ☐ Hayır | §10.1 + SV4 |
| Kuyruk desenini doğru yazabiliyorum | ☐ Evet ☐ Hayır | Ör. 14 + §10.3 |
| PG/MySQL kilit farkını biliyorum | ☐ Evet ☐ Hayır | Ör. 15 · S6 |
| **SV4'ü tamamladım ve her kararı bir ölçümle savundum** | ☐ Evet ☐ Hayır | **ZORUNLU** |

---

### 14. ÖZET KART

```
M14 — CONCURRENCY + KİLİTLER + DEADLOCK
──────────────────────────────────────────────────────────────
Temel Kavram     : Kilit bir yavaşlatıcı değil bir UYUMLULUK
                   SÖZLEŞMESİDİR. Ve uyumluluk İKİLİ DEĞİL,
                   SIRALIDIR — kuyruk vardır.

Anahtar Sözdizimi:
  SET lock_timeout = '2s';                    -- ★ uretim DDL'inde ZORUNLU
  SELECT ... ORDER BY id FOR UPDATE;          -- ★ deadlock onlemenin 1. kurali
  SELECT ... FOR UPDATE SKIP LOCKED;          -- kuyruk deseni (4.7x)
  CREATE INDEX CONCURRENTLY ...;              -- SUE: yazma surer
  ALTER TABLE ... ADD CONSTRAINT ... NOT VALID; -- sonra VALIDATE
  SELECT pid, pg_blocking_pids(pid), wait_event FROM pg_stat_activity
    WHERE cardinality(pg_blocking_pids(pid)) > 0;   -- ★ TESHIS

İki dünya        : TABLO kilidi -> pg_locks'ta GORUNUR, 8 mod, sinirli
                   SATIR kilidi -> xmax'ta SAKLI, 4 mod, SINIRSIZ
                                   (pg_locks'ta satir girdisi YOK)

Altın Kural      : Uretim DDL'i lock_timeout OLMADAN calistirilmaz.
                   Cok satir kilitlerken DAIMA ORDER BY.

Tuzak            : "Benim sorgum sadece okuyor, engellenemez" — YANLIS.
                   Bekleyen bir ACCESS EXCLUSIVE arkasindaki masum
                   SELECT'i de bloke eder (olculdu: lock timeout).

Ölçülen          : 64 hucrelik matris TURETILDI (belgeyle birebir, simetrik)
                   AS satirinda tek X: ACCESS EXCLUSIVE
                   SUE/RE hucresi '.' -> CONCURRENTLY'nin CALISMA SEBEBI
                   Kuyruk: A(AS)+B(AE bekliyor) -> C(AS) LOCK TIMEOUT
                   FOR UPDATE: xmax 0->21036, infomask 2050->450,
                     LOCK_ONLY=true; pg_locks'ta SATIR GIRDISI YOK
                   FOR UPDATE vs NO KEY UPDATE: infomask2 8194 vs 2
                   Deadlock 3/3 uretildi, KURBAN DEGISKEN (B,A,A)
                   ORDER BY ile 0/3 deadlock + kayip YOK (1000->1002)
                   deadlock_timeout = SABIT ~1.03 s TESPIT GECIKMESI
                   max_locks=64 iken tek islemde 303, eszamanli 18.062
                     kilit, SIFIR HATA -> folklor kirildi
                   SKIP LOCKED 0.46-0.47 s vs 2.18-2.20 s (~4.7x)

Motor Farkı      : ★ MySQL RR'de GAP LOCK alir, PG ALMAZ.
                   Ayni SQL: PG "INSERT 0 1" / MySQL "ERROR 1205"
                   Son durum: 1,5,6,10  vs  1,5,10
                   PG phantom'i SNAPSHOT ile, MySQL KILITLE onler.
                   SQLite: FOR UPDATE -> Parse error; tek yazici,
                   deadlock OLUSAMAZ; busy_timeout + SQLITE_BUSY retry.
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL — Explicit Locking:** https://www.postgresql.org/docs/17/explicit-locking.html *(§13.3; sekiz mod, çatışma matrisi, satır kilitleri, deadlock — bu modülün birincil kaynağı ve Örnek 1'in karşılaştırma tabanı)*
- **PostgreSQL — `pg_locks`:** https://www.postgresql.org/docs/17/view-pg-locks.html *(sütunların anlamı; `locktype` değerleri)*
- **PostgreSQL — `pg_stat_activity` ve Wait Events:** https://www.postgresql.org/docs/17/monitoring-stats.html#WAIT-EVENT-TABLE *(`wait_event_type='Lock'` altındaki tüm değerler — Örnek 10'un dallanma tablosu)*
- **PostgreSQL — Lock Management ayarları:** https://www.postgresql.org/docs/17/runtime-config-locks.html *(`deadlock_timeout`, `max_locks_per_transaction`, `max_pred_locks_per_transaction` — Örnek 11'de üretemediğim `out of shared memory` hatasının belgelendiği yer)*
- **PostgreSQL — `LOCK`:** https://www.postgresql.org/docs/17/sql-lock.html · **`SELECT ... FOR UPDATE`:** https://www.postgresql.org/docs/17/sql-select.html#SQL-FOR-UPDATE-SHARE
- **PostgreSQL — Advisory Locks:** https://www.postgresql.org/docs/17/explicit-locking.html#ADVISORY-LOCKS *(oturum vs işlem ömürlü ayrımı — §7 T8)*
- **PostgreSQL — `heap_page_items` / tuple header:** https://www.postgresql.org/docs/17/storage-page-layout.html *(`HEAP_XMAX_LOCK_ONLY`, `HEAP_KEYS_UPDATED` bitleri; `htup_details.h` ile birlikte okunmalı — Örnek 4-5)*
- **PostgreSQL Wiki — Lock Monitoring:** https://wiki.postgresql.org/wiki/Lock_Monitoring *(özyinelemeli bekleme zinciri sorgusu — SV3'ün referansı)*
- **MySQL — InnoDB Locking:** https://dev.mysql.com/doc/refman/8.4/en/innodb-locking.html *(record/gap/next-key lock tanımları — Örnek 15'in temeli)*
- **MySQL — Deadlocks in InnoDB:** https://dev.mysql.com/doc/refman/8.4/en/innodb-deadlocks.html · **`performance_schema.data_locks`:** https://dev.mysql.com/doc/mysql-perfschema-excerpt/8.4/en/performance-schema-data-locks-table.html
- **SQLite — File Locking And Concurrency:** https://www.sqlite.org/lockingv3.html · **`busy_timeout`:** https://www.sqlite.org/pragma.html#pragma_busy_timeout

---

### 16. SONRAKİ MODÜLE KÖPRÜ

M13 üçlüsü burada tamamlandı:

| Modül | Sorusu | Cevabı |
|---|---|---|
| **[M13a](M13a_transaction_acid_izolasyon.md)** | Hangi seviye hangi anomaliye izin verir? | 4 seviye, 4 anomali, iki-oturumlu kanıt |
| **[M13b](M13b_mvcc_icten_disa.md)** | Satır versiyonları nasıl yaşar ve ölür? | `xmin`/`xmax`, snapshot, `VACUUM` |
| **[M14](M14_kilitler_deadlock.md)** | İki işlem aynı kaynağı isterse ne olur? | Çatışma matrisi, kuyruk, deadlock |

Ve dört modülün dağınık kilit gözlemleri tek matriste birleşti: [M09](M09_veri_butunlugu.md)'un `ADD CONSTRAINT`'i, [M10a](M10a_btree_secim_stratejisi.md)'nın `CREATE INDEX`'i, [M13b](M13b_mvcc_icten_disa.md)'nin `VACUUM FULL`'ü ve [M13a](M13a_transaction_acid_izolasyon.md)'nın `FOR UPDATE`'i — hepsi Örnek 1'in hücreleri.

**Şimdiye kadar hep SQL yazdın: sorgu, şema, kısıt, index, transaction.** Ama bu modülde bir şey dikkatini çekmiş olmalı — §10.1'in deploy betiği, §10.3'ün kuyruk işçisi, §11'in retry sarmalayıcısı **bash ve sözde kodla** yazıldı. Mantık veritabanının **dışındaydı**.

Bunun bir bedeli var. §8.3'te gördük: retry, veritabanı dışındaki yan etkiyi tekrarlar. [M13a](M13a_transaction_acid_izolasyon.md) §11'de gördük: okuma veritabanı dışına çıkınca lost update doğar. [M06a](M06a_subquery_exists.md)'da gördük: N+1 döngüsü uygulama katmanında kurulur.

**[M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md) — Prosedürel SQL** mantığı veritabanının **içine** taşımanın araçlarını verir:

- **`VIEW`** — sorguyu isimlendir; §10.4'ün teşhis sorgusu bir view olmalıydı (SV3 zaten onu istedi)
- **`MATERIALIZED VIEW`** — sonucu sakla; ve tazelerken hangi kilidi aldığını artık **matristen okuyabilirsin** (`REFRESH ... CONCURRENTLY` → `EXCLUSIVE`; bu modülde belgeden alındı, ölçümü [M15a](M15a_view_materialized_view.md) Örnek 13'te)
- **`TRIGGER`** — olaya bağlı mantık; ve `CREATE TRIGGER`'ın `SHARE ROW EXCLUSIVE` aldığını, yani üretimde **yazmayı durdurduğunu** biliyorsun
- **`PL/pgSQL`** — döngü, koşul, istisna yakalama; **`EXCEPTION WHEN serialization_failure`** ile [M13a](M13a_transaction_acid_izolasyon.md)'nın retry'ını ve `deadlock_detected` ile bu modülün retry'ını **veritabanının içinde** yazabileceksin

Yani [M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md) bu üç modülün elle yazdığın sarmalayıcılarını dile ait yapılara çevirir. Ve yeni bir tehlike getirir: trigger içindeki mantık **görünmezdir** — yazdığın `INSERT`'in arkasında ne çalıştığını ve **hangi kilitleri aldığını** bilmezsen, bu modülün tüm derslerini yeniden öğrenmen gerekir.

Sıradaki: **[M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md) — Prosedürel SQL (View, Materialized View, Trigger, PL/pgSQL)**. Ön koşulu [M12](M12_window_functions.md)'dir; ama bu modülün kilit bilgisi orada sürekli iş görecek.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)

### ➡️ Sıradaki Modüller
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](CMP02_izolasyon_mvcc_farklari.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- `tablo-kilitleri`
- `satır-kilitleri`
- `pg_locks`
- [deadlock](../kavramlar/Deadlock.md)
- `deadlock_timeout`
- `lock_timeout`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
