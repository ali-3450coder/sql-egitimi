---
id: M13a
title: "Transaction + ACID + İzolasyon Seviyeleri"
subtitle: "Dirty read, Non-repeatable, Phantom, Write Skew, SSI"
phase: "Faz-3 Uzmanlık"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - transaction
  - acid
  - izolasyon
  - read-committed
  - repeatable-read
  - serializable
  - write-skew
  - ssi
prereqs: ["[[M09_veri_butunlugu|M09]]"]
next: ["[[M13b_mvcc_icten_disa|M13b]]", "[[M14_kilitler_deadlock|M14]]"]
kavramlar: ["BEGIN", "COMMIT", "ROLLBACK", "SAVEPOINT", "ACID", "READ COMMITTED", "REPEATABLE READ", "SERIALIZABLE"]
ozet: "SERIALIZABLE iş kuralını garanti etmez: retry + doğru mantık BİRLİKTE gerekli. Write skew RR'nin tek boşluğu."
type: modül
---

# MODÜL [M13a](M13a_transaction_acid_izolasyon.md): TRANSACTION + ACID + İZOLASYON SEVİYELERİ
## Faz: Uzmanlık | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~6 saat

---

### META
- **Bağımlılık:** [M09](M09_veri_butunlugu.md) (Veri Bütünlüğü)
- **Sonraki:** [M13b](M13b_mvcc_icten_disa.md) (MVCC İçten Dışa) → [M14](M14_kilitler_deadlock.md) (Concurrency + Kilitler + Deadlock)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m13a.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). İki oturumlu deneyler: `seed/oturum/`.
- **Anahtar kavramlar:** `BEGIN`/`COMMIT`/`ROLLBACK`, abort durumu, `SAVEPOINT`, ACID (atomiklik/tutarlılık/izolasyon/dayanıklılık), dört izolasyon seviyesi, dirty read, non-repeatable read, phantom read, lost update, write skew (serialization anomaly), snapshot isolation, SSI, `serialization_failure` ve retry deseni, `SELECT ... FOR UPDATE`/`FOR SHARE`, `NOWAIT`, `SKIP LOCKED`, writable CTE ile koşullu yazma

> **Bu modül M13'ün ilk yarısıdır.** Burada eşzamanlılığın **gözlemlenebilir davranışını** kuruyoruz: hangi seviye hangi anomaliye izin verir. **[M13b](M13b_mvcc_icten_disa.md)** aynı olguların **mekanizmasını** açar (`xmin`/`xmax`, snapshot, `VACUUM`). Kilit modları ve deadlock **[M14](M14_kilitler_deadlock.md)**'e, derin PG↔MySQL karşılaştırması **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)**'ye aittir.

> **⚠️ Bu modül eş zamanlı iki oturum gerektirir.** Ölçümlerin tamamı iki paralel `psql`/`mysql` süreciyle yapıldı. [M09](M09_veri_butunlugu.md) §5 Örnek 7'nin tekniği burada ana yöntemdir.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** Dört izolasyon seviyesini ve dört anomaliyi; PG ile MySQL'in varsayılan seviyelerini; `SAVEPOINT` sözdizimini.
- **Anlar:** Bir hatanın neden **tüm** transaction'ı çöpe attığını; snapshot isolation'ın phantom'ı önlerken write skew'i neden önlemediğini; `SERIALIZABLE`'ın ne garanti ettiğini — ve **ne garanti etmediğini**.
- **Uygular:** İki oturumla anomali üretir ve seviyeyi yükseltip önler; `FOR UPDATE` ile lost update'i kapatır; `serialization_failure` için retry döngüsü yazar.
- **Analiz eder:** Bir eşzamanlılık hatasının kaynağını üçe ayırır — (a) yetersiz izolasyon, (b) eksik kilit, (c) **yanlış uygulama mantığı** — ve her birine farklı müdahale uygular.
- **Değerlendirir:** `READ COMMITTED` + doğru kilit mi, `SERIALIZABLE` + retry mi — iş yüküne göre karar verir ve bedelini söyler.
- **Yeni durumda üretir:** Eş zamanlı yükte para yaratmayan/kaybetmeyen bir transfer akışı kurar ve toplamın korunduğunu ölçümle kanıtlar.

---

### 2. NEDEN BU MODÜL VAR?

[M09](M09_veri_butunlugu.md) §5 Örnek 7'de iki oturum aynı e-postayı yazmaya çalıştı; ikisi de "yok" gördü, ikisi de yazdı, `UNIQUE` olmadan **mükerrer kayıt** oluştu. Orada çözüm bir constraint'ti — ama *neden* iki oturumun birbirini görmediği açıklanmadı. Bu modül o boşluğu dolduruyor.

Ve daha sinsi bir vaka var. Bir nöbet sisteminde kural şu: **"her an en az bir doktor nöbette olmalı."** İki doktor aynı anda "nöbetten çık" düğmesine basıyor. İkisinin de uygulaması aynı doğru mantığı çalıştırıyor: *"kaç nöbetçi var? İki. O hâlde ben çıkabilirim."* Sonuç: **sıfır nöbetçi**. Hiçbir constraint bunu yakalamıyor, hiçbir kod satırı hatalı değil, hiçbir hata mesajı yok. §5 Örnek 6'da bu olayı üretiyoruz — ve `SERIALIZABLE`'ın onu yakaladığını ölçüyoruz.

Sonra §5 Örnek 7'de daha rahatsız edici bir şey buluyoruz: `SERIALIZABLE` + retry, **yanlış yazılmış** bir transaction'da kuralı yine çiğniyor. İzolasyon seviyesi bir sihir değil; ne garanti ettiğini bilmek zorundasın.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Transaction bir kapsam değil, bir **sözleşmedir**

`BEGIN` ile `COMMIT` arasına kod koymak "bunlar birlikte çalışsın" demek değildir. Veritabanına verilen taahhüt şudur: *"bu ifadeler dışarıya **tek bir olay** olarak görünecek."* Dört harf bu taahhüdün dört yüzüdür:

```
A — Atomicity    : hepsi ya da hiçbiri              (§5 Örnek 1)
C — Consistency  : constraint'ler işlem SONUNDA sağlanır  (M09'un sahası)
I — Isolation    : eşzamanlı işlemler birbirini bozmaz    (bu modülün özü)
D — Durability   : COMMIT dönerse veri kalıcıdır         (WAL — M13b)
```

**Kritik ayrım:** `C` ile `I` sık karıştırılır. `C` **tek** bir işlemin veriyi geçerli durumdan geçerli duruma taşımasıdır — constraint'ler bunu sağlar ([M09](M09_veri_butunlugu.md)). `I` ise **birden çok** işlemin birbirine göre davranışıdır. §5 Örnek 6'nın nöbet vakası `C`'yi hiç ihlal etmez (her satır tek tek geçerlidir) ama `I` eksikliğinden iş kuralı çöker.

#### 3.2 İzolasyon bir kayan ölçek, kapalı/açık anahtarı değil

Standart dört seviye tanımlar ve her birini **hangi anomalilere izin verdiğiyle** tanımlar — nasıl uygulandığıyla değil:

```
                        dirty  non-repeat  phantom  serialization
                        read   read        read     anomaly (write skew)
READ UNCOMMITTED    :   izin   izin        izin     izin
READ COMMITTED      :    —     izin        izin     izin
REPEATABLE READ     :    —      —          izin*    izin
SERIALIZABLE        :    —      —           —        —
```

`*` Standart RR'de phantom'a izin verir. **PostgreSQL vermez** — çünkü RR'yi *snapshot isolation* olarak uygular ve snapshot phantom'ı da dondurur (§5 Örnek 5'te ölçüldü). Yani PG'nin RR'si standarttan **katıdır** ama `SERIALIZABLE` kadar değil: aradaki tek boşluk write skew'dir (§5 Örnek 6).

**Anahtar sezgi:** Seviye yükseltmek anomaliyi **imkânsız** kılar, ama bedeli vardır: RR'de snapshot bellekte tutulur, `SERIALIZABLE`'da işlemler **iptal edilebilir** ve uygulamanın retry yapması **zorunlu** hâle gelir. Doğru seviye "en yüksek" değil, **iş kuralının gerektirdiği en düşük** seviyedir.

#### 3.3 Snapshot: "ne zamanın verisi?"

PG'de bir işlem veriyi **bir zaman kesitinden** okur:

- `READ COMMITTED`: **her ifade** kendi taze kesitini alır. Bu yüzden aynı işlem içinde iki `SELECT` farklı sonuç verebilir (§5 Örnek 4).
- `REPEATABLE READ` / `SERIALIZABLE`: **ilk ifadede** bir kesit alınır ve işlem boyunca sabit kalır. Bu yüzden dünyada ne değişirse değişsin işlem eski dünyayı görür (§5 Örnek 4-5).

Bunun doğal sonucu: RR'de bir işlem, kendi başladığından **sonra** commit edilmiş bir satırı `UPDATE` etmeye çalışırsa PG onu **iptal eder** (`could not serialize access due to concurrent update`) — çünkü gördüğü dünya artık geçerli değil. Mekanizması [M13b](M13b_mvcc_icten_disa.md)'nin konusudur; burada davranışını kullanıyoruz.

#### 3.4 Kötü eşzamanlılık davranışının üç sebebi

[M11](M11_query_planner_explain.md)'in üç kategorili teşhis ağacının eşzamanlılık karşılığı:

```
(a) YETERSİZ İZOLASYON  → anomali seviyenin izin verdiği türden
                          müdahale: seviyeyi yükselt (+ retry)

(b) EKSİK KİLİT         → "oku-hesapla-yaz" deseninde iki yazıcı çakışıyor
                          müdahale: SELECT ... FOR UPDATE

(c) YANLIŞ MANTIK       → izolasyon doğru, kilit doğru, ama transaction'ın
                          KENDİSİ yanlış iş yapıyor
                          müdahale: sorguyu düzelt — izolasyon KURTARMAZ
```

(c) en tehlikelisidir çünkü hata mesajı vermez ve seviyeyi yükseltmek onu düzeltmez. §11'de kendi transfer kodumda tam bu hatayı üretip yakalıyoruz: **yoktan 9999 lira yaratıldı** ve hiçbir constraint, hiçbir izolasyon seviyesi engellemedi.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Standardın işlem başlatıcısı `START TRANSACTION`'dır; `BEGIN` PostgreSQL/MySQL/SQLite'ın ortak kısaltmasıdır. `FOR UPDATE` standartta yalnız imleçler (cursor) için tanımlıdır; `SELECT ... FOR UPDATE/FOR SHARE` biçimi motor eklentisidir. Aşağıdaki özet PostgreSQL yazımıyla verilmiştir:

Aşağıdaki özet **PostgreSQL sözdizimidir** (standart `START TRANSACTION` biçimini de kabul eder):

```sql
BEGIN [ TRANSACTION | WORK ] [ ISOLATION LEVEL { READ UNCOMMITTED | READ COMMITTED
                                               | REPEATABLE READ | SERIALIZABLE } ]
                             [ READ WRITE | READ ONLY ]
COMMIT;   ROLLBACK;
SAVEPOINT ad;   ROLLBACK TO SAVEPOINT ad;   RELEASE SAVEPOINT ad;
SET TRANSACTION ISOLATION LEVEL ...;              -- mevcut işlem için
SET SESSION CHARACTERISTICS AS TRANSACTION ...;   -- oturum varsayılanı
SELECT ... FOR UPDATE | FOR SHARE;                -- satır kilitleme
```

Standart **anomalilerle** tanımlar, mekanizma dayatmaz. Bu yüzden aynı seviye adı motorlar arasında farklı davranır — §4.5'in tablosu bunun kanıtı.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**Varsayılan seviye `read committed`:**
```sql
SHOW default_transaction_isolation;   -- read committed
```

**Dört seviyeyi kabul eder ve raporlar — ama üçü uygular.** `READ UNCOMMITTED` içeride `READ COMMITTED`'e eşlenir; buna karşın `current_setting` istediğin adı döndürür:
```
  READ UNCOMMITTED   -> read uncommitted     ← ayar böyle RAPORLAR
  READ COMMITTED     -> read committed
  REPEATABLE READ    -> repeatable read
  SERIALIZABLE       -> serializable
```
Bu bir tuzaktır: ayarın raporu ile davranışı ayrışır. PG isteği **reddetmez**, kabul eder ve `READ COMMITTED` uygular; dirty read'in PG'de imkânsız olduğu §5 Örnek 3b'de iki oturumla gösteriliyor.

**PG'ye özgü dört yetenek:**

| Yetenek | Not |
|---|---|
| RR = snapshot isolation | phantom'ı da önler (standarttan katı) — §5 Ör. 5 |
| `SERIALIZABLE` = **SSI** | gerçek serileştirilebilirlik; çakışmayı `COMMIT` anında yakalar — §5 Ör. 6 |
| `SKIP LOCKED` / `NOWAIT` | kuyruk deseni ve hızlı başarısızlık — §5 Ör. 9 |
| Writable CTE | koşullu iki-adımlı yazmayı **tek ifadeye** indirir ([M07](M07_cte.md)) — §11'in düzeltmesi |

**Hata kodları** (uygulama tarafında ayırt etmek zorunludur):

| SQLSTATE | Ad | Ne zaman | Ne yapılır |
|---|---|---|---|
| `40001` | `serialization_failure` | SSI çakışması, RR'de eşzamanlı update | **retry** |
| `40P01` | `deadlock_detected` | kilit döngüsü ([M14](M14_kilitler_deadlock.md)) | retry |
| `55P03` | `lock_not_available` | `NOWAIT` kilidi alamadı | kullanıcıya bildir |

#### 4.3 SQLite Davranışı [SQLite]

**SQLite'ta izolasyon seviyesi sözdizimi YOKTUR:**
```sql
BEGIN ISOLATION LEVEL SERIALIZABLE;
```
```
Parse error near line 1: near "ISOLATION": syntax error
```

Çünkü SQLite'ın eşzamanlılık modeli tamamen farklıdır: **tek yazıcı**. İzolasyon seviyesi yerine **kilit alma zamanını** seçersin:

```sql
BEGIN DEFERRED;    -- kilidi ilk gerçek erişimde al (varsayılan)
BEGIN IMMEDIATE;   -- yazma kilidini HEMEN al
BEGIN EXCLUSIVE;   -- en güçlü; diğer okuyucuları da engeller
```
Üçü de kabul edilir (ölçüldü). Fark, kilidin **ne zaman** alındığıdır — dolayısıyla `SQLITE_BUSY` riskini **ne zaman** öğrendiğin.

**İki yazıcı denendiğinde** (A yazma kilidini tutuyor, B yazmaya çalışıyor):
```
Error near line 1: database is locked
Error near line 2: database is locked
Error near line 3: cannot commit - no transaction is active
```
B'nin **okuması** ise çalışır ve **eski değeri** görür:
```
B okudu: 1000.0        ← A'nın commit etmemiş 2000'i görünmez
```
A commit ettikten sonra değer `2000.0` olur.

**`journal_mode=WAL` de tek yazıcıyı değiştirmez** — aynı test WAL modunda da `database is locked` verdi. WAL'ın asıl kazancı okuyucu/yazıcı çakışmasını azaltmasıdır; **ama bu modülün testi o farkı izole etmedi** (her iki modda da okuma çalıştı), dolayısıyla WAL'ın okuma avantajı burada **ölçülmemiş** bir iddia olarak bırakılıyor.

**Pratik sonuç:** SQLite'ta anomali kataloğu tartışmak anlamsızdır — yazıcılar seri çalışır. Uygulama tarafında yapılacak şey `PRAGMA busy_timeout` ayarlamak ve `SQLITE_BUSY`'yi retry etmektir.

#### 4.4 MySQL Davranışı [MySQL]

**Varsayılan seviye PG'den FARKLI:**
```sql
SELECT @@transaction_isolation;   -- REPEATABLE-READ
```
PG `READ COMMITTED`, MySQL `REPEATABLE READ`. Aynı uygulama kodu iki motorda **farklı anomali kümesine** maruz kalır.

**Dördünü de kabul eder** ve dördünü de **uygular** — `READ UNCOMMITTED` dahil:
```
  READ UNCOMMITTED   -> READ-UNCOMMITTED
  READ COMMITTED     -> READ-COMMITTED
  REPEATABLE READ    -> REPEATABLE-READ
  SERIALIZABLE       -> SERIALIZABLE
```

**Ve gerçekten dirty read yapar** — bu, PG'den en keskin davranış farkıdır:
```
A: SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; START TRANSACTION; ... SELECT
B: START TRANSACTION; UPDATE hesap SET bakiye=55555; (COMMIT ETMEDİ) ... ROLLBACK
```
```
--- A:  A okudu: 55555.00      ← HİÇ COMMIT EDİLMEMİŞ değer
--- B:  B yazdi (COMMIT ETMEDI) / B geri aldi
--- son deger: 1000.00         ← 55555 hiçbir zaman kalıcı olmadı
```

A, **var olmamış** bir veriyi okudu ve ona göre karar verebilirdi. PostgreSQL aynı isteği kabul eder ama `READ COMMITTED` gibi davranır; commit edilmemiş değeri asla göstermez (§5 Örnek 3b).

**Varsayılan RR'de non-repeatable read olmaz** (ölçüldü):
```
A 1. okuma: 1000.00
A 2. okuma: 1000.00      ← B araya 7777 yazıp COMMIT etti
```

**Mimari fark:** MySQL'in `SERIALIZABLE`'ı SSI değildir — her `SELECT`'e örtük `LOCK IN SHARE MODE` ekler, yani **kilit tabanlıdır**. PG'nin SSI'sı iyimserdir (çakışmayı sonda yakalar), MySQL'inki kötümserdir (baştan kilitler). Sonuç: MySQL'de `SERIALIZABLE` daha çok bekleme/deadlock, PG'de daha çok `40001` + retry üretir. Derin karşılaştırma **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)**'ye aittir.

#### 4.5 Motor karşılaştırma tablosu

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| Varsayılan seviye | **read committed** | — (tek yazıcı) | **REPEATABLE-READ** |
| İzolasyon seviyesi sözdizimi | ✅ dördü | ❌ `Parse error` | ✅ dördü |
| `READ UNCOMMITTED` gerçek mi | ❌ RC'ye eşlenir | — | ✅ **dirty read yapar** |
| RR phantom'ı önler mi | ✅ (standarttan katı) | — | ✅ |
| RR write skew'i önler mi | ❌ | — | ❌ |
| `SERIALIZABLE` uygulaması | **SSI** (iyimser) | — | kilit tabanlı (kötümser) |
| Eşzamanlı yazıcı | çok | **tek** (`database is locked`) | çok |
| `SAVEPOINT` | ✅ | ✅ | ✅ |
| `FOR UPDATE` / `FOR SHARE` | ✅ | ❌ | ✅ (`FOR SHARE` = `LOCK IN SHARE MODE`) |
| `SKIP LOCKED` / `NOWAIT` | ✅ | ❌ | ✅ (8.0+) |
| Eşzamanlılık ayarı | izolasyon seviyesi | `BEGIN DEFERRED/IMMEDIATE/EXCLUSIVE` + `busy_timeout` | izolasyon seviyesi |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Tezgah: izole `test_m13a` şeması. Kurulum: `psql -d sql_egitim -f seed/tezgah/m13a.sql`, sonra oturumda `SET search_path = test_m13a, egitim, public;`. Örnekler birbirinin üzerine yazar (Örnek 5'teki 8352 toplamı Örnek 3 ve 4'ün sonucudur); bir örneği baştan almak için tezgâhı yeniden çalıştır.
```
 id | sahip  | bakiye
----+--------+---------
  1 | Ali    | 1000.00
  2 | Ayse   |  500.00
  3 | Mehmet |    0.00
```
`hesap.bakiye` üzerinde `CHECK (bakiye >= 0)` var ([M09](M09_veri_butunlugu.md)). Ayrıca `nobet` tablosu: `Ali`/`Ayse`, ikisi de `nobette=true`.

**İki-oturum yöntemi:** her deneyde iki `psql` süreci paralel başlatılır, zamanlama `pg_sleep` ile kurulur, **her iki oturumun çıktısı** ayrı gösterilir. Hazır betikler `seed/oturum/` altındadır (`m13a_okuma.sql` + `m13a_yazici.sql`, `m13a_nobet.sql`, `m13a_lost_update.sql`, `m13a_transfer.sql`); her dosyanın başında iki terminalde çalıştırılacak komutlar yazılıdır. Aşağıdaki kod bloklarında `:seviye`, `:doktor` gibi adlar psql değişkenidir (`-v seviye='REPEATABLE READ'`).

#### Örnek 1: Atomiklik — yarım kalan iş geri alınır

```sql
BEGIN;
  UPDATE hesap SET bakiye = bakiye - 300 WHERE id = 1;
  SELECT 'islem ICINDE: ' || id || '=' || bakiye FROM hesap ORDER BY id;
ROLLBACK;
SELECT 'ROLLBACK sonrasi: ' || id || '=' || bakiye FROM hesap ORDER BY id;
```
```
 islem ICINDE: 1=700.00
 islem ICINDE: 2=500.00
 islem ICINDE: 3=0.00

 ROLLBACK sonrasi: 1=1000.00
 ROLLBACK sonrasi: 2=500.00
 ROLLBACK sonrasi: 3=0.00
```

**Yorum:** İşlem içinde 700 görünüyor — kendi değişikliğini görür. `ROLLBACK` sonrası 1000. Bu "geri alma" değil, **hiç olmamış sayma**dır: [M13b](M13b_mvcc_icten_disa.md)'de göreceğin gibi eski satır versiyonu hiç silinmedi, yeni versiyon geçersiz işaretlendi.

#### Örnek 2: Bir hata TÜM transaction'ı çöpe atar

```sql
BEGIN;
  UPDATE hesap SET bakiye = bakiye - 100 WHERE id = 2;    -- geçerli
  UPDATE hesap SET bakiye = bakiye - 9999 WHERE id = 2;   -- CHECK ihlali
  SELECT 'bu satir CALISMAZ' AS x;
COMMIT;
SELECT 'COMMIT yazdi mi? ' || bakiye AS sonuc FROM hesap WHERE id = 2;
```
```
BEGIN
UPDATE 1
ERROR:  new row for relation "hesap" violates check constraint "hesap_bakiye_check"
DETAIL:  Failing row contains (2, Ayse, -9599.00).
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
 COMMIT yazdi mi? 500.00
```

**Plan Yorumu — üç ayrı ders:**
1. İkinci `UPDATE` patlayınca işlem **abort durumuna** girdi: sonraki her komut `current transaction is aborted` ile reddedildi.
2. **`COMMIT` yazdım ama psql `ROLLBACK` bastı** — PostgreSQL abort durumundaki bir `COMMIT`'i sessizce `ROLLBACK`'e çevirir. Uygulaman `COMMIT` gönderip başarı sandıysa **veri yok**.
3. **Birinci, geçerli `UPDATE` de gitti** — Ayşe 500'de kaldı, 400 olmadı. Atomiklik budur: kısmi başarı yok.

**Üretim sonucu:** Uygulama kodunda her ifadenin ve `COMMIT`'in hata durumunu kontrol etmek gerekir: abort olmuş bir işlemde `COMMIT` hata değil `ROLLBACK` döndürür. `40001` gibi hata kodlarını yakalayıp **retry** etmek de bu disiplinin parçasıdır (§5 Örnek 6-7, §10.1).

#### Örnek 3: `SAVEPOINT` — kısmi geri alma

```sql
BEGIN;
  UPDATE hesap SET bakiye = bakiye + 50 WHERE id = 3;
  SAVEPOINT sp1;
  UPDATE hesap SET bakiye = bakiye - 9999 WHERE id = 3;   -- patlar
  ROLLBACK TO SAVEPOINT sp1;
  SELECT 'savepoint sonrasi islem YASIYOR: ' || bakiye AS x FROM hesap WHERE id = 3;
  UPDATE hesap SET bakiye = bakiye + 25 WHERE id = 3;
COMMIT;
```
```
ERROR:  new row for relation "hesap" violates check constraint "hesap_bakiye_check"
DETAIL:  Failing row contains (3, Mehmet, -9949.00).
ROLLBACK
 savepoint sonrasi islem YASIYOR: 50.00
UPDATE 1
COMMIT
 nihai Mehmet bakiyesi: 75.00
```

**Yorum:** `SAVEPOINT` abort durumundan **kurtulmanın** tek yoludur. `ROLLBACK TO SAVEPOINT sp1` işlemi canlandırdı; ilk `UPDATE`'in 50'si yaşadı, sonra 25 eklendi → 75. Örnek 2'de bu olmadığı için her şey gitmişti.

**Bedeli:** her `SAVEPOINT` bir alt-işlem (subtransaction) yaratır; döngü içinde binlerce savepoint açmak performans sorunudur. ORM'lerin "nested transaction" özelliği bunu kullanır — farkında olmadan.

#### Örnek 3b: Dirty read — PostgreSQL'de hiçbir seviyede olmaz

Oturum B `id=1`'i 55555 yapar, **commit etmeden** bekler, sonra geri alır. Oturum A en düşük seviyeyi ister:
```bash
# Terminal A
psql -d sql_egitim -v seviye='READ UNCOMMITTED' -f seed/oturum/m13a_okuma.sql
# Terminal B (A başladıktan hemen sonra)
psql -d sql_egitim -v kip=kirli -f seed/oturum/m13a_yazici.sql
```
Beklenen (PostgreSQL belgesi: *"READ UNCOMMITTED, READ COMMITTED gibi davranır"*):
```
 A 1. okuma: 1000.00
 A 2. okuma: 1000.00        ← B'nin commit etmediği 55555 GÖRÜNMEZ
```
Aynı deney MySQL'de 55555 okur (§4.4). Bu çıktı bu denetimde gerçek sunucuda **koşturulmadı** (tek oturumlu PGlite ile çalışıldı); kendi kurulumunda doğrula.

#### Örnek 4: Non-repeatable read — `READ COMMITTED` izin verir, `REPEATABLE READ` vermez

Aynı B oturumu, iki farklı A seviyesi:
```sql
-- Oturum B (her iki denemede aynı):
SELECT pg_sleep(0.5);
UPDATE hesap SET bakiye = 7777 WHERE id=1;   -- ve COMMIT
```
```sql
-- Oturum A  (betik: seed/oturum/m13a_okuma.sql; B: m13a_yazici.sql -v kip=guncelle)
BEGIN ISOLATION LEVEL :seviye;
SELECT 'A 1. okuma: '||bakiye FROM hesap WHERE id=1;
SELECT pg_sleep(1.2);
SELECT 'A 2. okuma: '||bakiye FROM hesap WHERE id=1;
COMMIT;
```

**`READ COMMITTED`:**
```
----- OTURUM A -----
 A 1. okuma: 1000.00
 A 2. okuma: 7777.00        ← DEĞİŞTİ
----- OTURUM B -----
 B: 7777 yazdi ve COMMIT etti
```

**`REPEATABLE READ`:**
```
----- OTURUM A -----
 A 1. okuma: 1000.00
 A 2. okuma: 1000.00        ← SABİT
----- OTURUM B -----
 B: 7777 yazdi ve COMMIT etti
```

**Yorum:** Aynı işlem içinde aynı satırı iki kez okumak `READ COMMITTED`'de **farklı** sonuç verdi. Sebep §3.3: RC'de **her ifade** yeni snapshot alır. RR'de ilk ifadenin snapshot'ı sabit kaldı.

**Üretim sonucu:** Bir rapor iki kez aynı tabloyu okuyup karşılaştırma yapıyorsa (ör. "önce toplamı al, sonra detayı listele") `READ COMMITTED`'de bu ikisi **tutarsız** olabilir. Rapor işlemlerinde `REPEATABLE READ` (veya `READ ONLY` işlem) doğru seçimdir.

#### Örnek 5: Phantom read — ve PG'nin standarttan katı olması

Aynı yapı, ama B yeni **satır** ekliyor:
```sql
-- Oturum B: INSERT INTO hesap VALUES (99,'Hayalet',5000);  ve COMMIT
-- Oturum A: iki kez  SELECT count(*), sum(bakiye) FROM hesap;
```

**`READ COMMITTED`:**
```
 A 1. sayim: 3 satir, toplam 8352.00
 A 2. sayim: 4 satir, toplam 13352.00      ← HAYALET satır belirdi
```

**`REPEATABLE READ`:**
```
 A 1. sayim: 3 satir, toplam 8352.00
 A 2. sayim: 3 satir, toplam 8352.00      ← hayalet YOK
```

**Yorum:** SQL standardı `REPEATABLE READ`'de phantom'a **izin verir**; PostgreSQL vermez. Çünkü PG'nin RR'si satır kilidi tabanlı değil **snapshot** tabanlıdır ve snapshot yeni satırları da dışarıda bırakır.

Bu iyi haber gibi görünür ve büyük ölçüde öyledir. Ama şu soruyu doğurur: **PG'nin RR'si dirty read, non-repeatable read ve phantom'ı önlüyorsa, `SERIALIZABLE`'a ne gerek var?** Cevap bir sonraki örnekte.

#### Örnek 6: ★★ Write skew — RR'nin önlemediği tek anomali

Kural: **"her an en az bir doktor nöbette olmalı."** İki doktor aynı anda çıkmak istiyor. Her ikisinin mantığı **doğru**: "iki nöbetçi var, ben çıkabilirim."

```sql
-- betik: seed/oturum/m13a_nobet.sql  (iki terminal: -v doktor=Ali / -v doktor=Ayse)
BEGIN ISOLATION LEVEL :seviye;
SELECT count(*) FROM nobet WHERE nobette;      -- ikisi de 2 görür
SELECT pg_sleep(1);
UPDATE nobet SET nobette=false WHERE doktor=:'doktor';
COMMIT;
```

**`REPEATABLE READ`:**
```
  --- Oturum 1:  nobetci sayisi = 2 / nobetten cikti
  --- Oturum 2:  nobetci sayisi = 2 / nobetten cikti
  ==> SONUC: 0 doktor nobette kaldi        ← KURAL ÇİĞNENDİ
```

**`SERIALIZABLE`:**
```
  --- Oturum Ali:   Ali okudu: nobetci sayisi = 2 / Ali ... COMMIT ediyor
  --- Oturum Ayse:  Ayse okudu: nobetci sayisi = 2 / Ayse ... COMMIT ediyor
  ERROR:  could not serialize access due to read/write dependencies among transactions
  DETAIL:  Reason code: Canceled on identification as a pivot, during commit attempt.
  HINT:  The transaction might succeed if retried.
  ==> SONUC: 1 doktor nobette             ← KURAL KORUNDU
```

**Plan Yorumu — anomali kataloğu tamamlandı:**

| Anomali | RC | RR (PG) | SERIALIZABLE |
|---|---|---|---|
| dirty read | önlenir | önlenir | önlenir |
| non-repeatable read | **izin** (Ör. 4) | önlenir | önlenir |
| phantom read | **izin** (Ör. 5) | önlenir* | önlenir |
| **write skew** | **izin** | **izin** | **önlenir** |

`*` standarttan katı (§4.2)

**Write skew neden kaçıyor?** Çünkü iki işlem **farklı satırları** yazıyor (Ali kendi satırını, Ayşe kendininkini). Satır çakışması yok, snapshot ihlali yok — ihlal edilen şey **okudukları küme ile yazdıkları arasındaki ilişki**. PG'nin SSI'sı tam bunu izler: okuma-yazma bağımlılık grafiğinde bir döngü ("pivot") görünce işlemi iptal eder. `DETAIL` satırı bunu açıkça söylüyor: *"Canceled on identification as a pivot."*

**Bedeli:** `SERIALIZABLE` kullanan uygulama **retry yapmak zorundadır**. `40001` bir arıza değil, protokolün parçasıdır.

#### Örnek 7: ★★ `SERIALIZABLE` neyi garanti ETMEZ

Şimdi rahatsız edici kısım. Örnek 6'nın `SERIALIZABLE` senaryosuna **retry** ekleyelim — kitaplardaki "doğru" çözüm:

```bash
for deneme in 1 2 3; do
  psql ... -f ws.sql
  if <serialization failure>; then echo "tekrar deneniyor"; sleep 0.3; else break; fi
done
```
```
  [Ali] deneme 1: SERIALIZATION FAILURE -> tekrar deneniyor
  [Ali] deneme 2: BASARILI
  [Ayse] deneme 1: BASARILI
==> retry sonrasi: 0 doktor nobette
```

**Kural yine çiğnendi.** Neden? Ayşe 1. denemede geçip nöbetten çıktı (1 nöbetçi kaldı). Ali 2. denemede yeniden çalıştı — ve sorgusu **koşulu yeniden kontrol etmiyor**, körlemesine `UPDATE nobet SET nobette=false` diyor. Serileştirilebilirlik sağlandı (Ayşe→Ali sırası geçerli bir seri sıra), ama **iş kuralı serileştirilebilirliğin garantisi değil.**

**Düzeltme — koşul sorgunun içine:**
```sql
UPDATE nobet SET nobette=false
 WHERE doktor=:'doktor' AND (SELECT count(*) FROM nobet WHERE nobette) > 1;   -- betikte -v kosullu=1
```

**Dört yaklaşım, 3 koşum (1 = kural korundu, 0 = çiğnendi):**

| Yaklaşım | 3 koşum | Sonuç |
|---|---|---|
| `SERIALIZABLE` + kör `UPDATE` + retry | 0, 0, 0 | **ÇİĞNENDİ** |
| `SERIALIZABLE` + koşullu `UPDATE` + retry | **1, 1, 1** | **KORUNDU** |
| `READ COMMITTED` + koşullu `UPDATE` | 0, 0, 0 | ÇİĞNENDİ |
| `READ COMMITTED` + kör `UPDATE` | 0, 0, 0 | ÇİĞNENDİ |

**Yorum — modülün en önemli sonucu:** Üç koşumda da belirlenimci. **İkisi birlikte gerekiyor:** koşul sorgunun içinde **ve** `SERIALIZABLE` + retry. Hiçbiri tek başına yetmiyor.

- Koşul olmadan `SERIALIZABLE`: retry aynı yanlış işi tekrar yapıyor.
- `SERIALIZABLE` olmadan koşul: iki işlem koşulu aynı anda doğru görüyor (RC'de her ifade taze snapshot alır, ve sayılan satırlar kilitlenmez).

Bu, [M09](M09_veri_butunlugu.md)'un tezinin eşzamanlılık karşılığıdır: *kuralı veriye yaz.* Buradaki fark, "en az bir satır" gibi **küme düzeyi** bir kuralın `CHECK` ile ifade edilememesi — bu yüzden sorguya gömülüyor ve izolasyonla korunuyor.

#### Örnek 8: Lost update — ve `FOR UPDATE`

Klasik "oku-hesapla-yaz" deseni. **Okuma uygulamada** yapılır, yazılan değer literaldir:
```sql
BEGIN;
  SELECT bakiye AS okunan FROM hesap WHERE id=1 \gset   -- uygulama okur
  SELECT pg_sleep(0.8);
  UPDATE hesap SET bakiye = :okunan + 100 WHERE id=1;   -- LİTERAL değer yazar
COMMIT;
```
`\gset` bir psql meta-komutudur: sorgunun tek satırlık sonucunu, sütun adıyla aynı adlı psql değişkenine koyar (burada `:okunan`). Böylece değer veritabanının **dışına** çıkar, tıpkı uygulama kodunda bir değişkene okunması gibi. Betik: `seed/oturum/m13a_lost_update.sql`.
İki oturum: biri `+100`, biri `-100`. Doğru sonuç **1000** (net sıfır).

**Kilitsiz:**
```
 A okudu: 1000.00
 A yazdi: 1100.00
 B okudu: 1000.00
 B yazdi: 900.00
  ==> KILIT YOK  -> bakiye: 1100.00
```
**3 koşum: `1100.00  900.00  1100.00`** — her koşumda yanlış, ve **hangi güncellemenin kaybolacağı belirsiz**.

**`SELECT ... FOR UPDATE` ile:**
```
 A okudu: 1000.00
 A yazdi: 1100.00
 B okudu: 1100.00        ← kilidi bekledi, TAZE değeri gördü
 B yazdi: 1000.00
  ==> FOR UPDATE -> bakiye: 1000.00
```
**3 koşum: `1000.00  1000.00  1000.00`** — her koşumda doğru.

**Yorum:** Mekanizma B'nin ikinci satırında görünüyor: `FOR UPDATE` B'yi bekletti, A commit edince B **yeniden okudu** ve 1100 gördü. Kilit olmadan B eski 1000'i kullanıp A'nın işini ezdi.

**İzolasyon seviyesi ne yapar, ne yapmaz?** `READ COMMITTED`'de anomali **sessizce** oluşur (yukarıdaki 1100/900). `REPEATABLE READ` ve `SERIALIZABLE` anomaliyi **önler**: B'nin `UPDATE`'i `could not serialize access due to concurrent update` (`40001`) ile iptal edilir; doğru sonuç ancak B işlemi **baştan** (okuma dahil) yeniden çalıştırırsa çıkar. Yani yüksek seviye "yanlış sonucu" engeller ama "doğru sonucu" retry'a bırakır. Beklemeyle ve retry'sız doğru sonuç veren araç **kilit**tir (`FOR UPDATE`) — §3.4'ün (b) kategorisi. Hangisini seçeceğin, çakışmanın sıklığına ve retry altyapına bağlıdır (§9.2).

**Not:** Aritmetiği SQL içinde bırakırsan (`SET bakiye = bakiye + 100`) bu anomali **oluşmaz** — PG ifadeyi kilit sonrası yeniden değerlendirir. Lost update'in koşulu okumanın **veritabanı dışına** çıkmasıdır. (Anomaliyi ilk denemede göremiyorsan en yaygın sebep budur: aritmetik SQL içinde kalmıştır.)

#### Örnek 9: `NOWAIT` ve `SKIP LOCKED`

A oturumu `id=1`'i `FOR UPDATE` ile kilitliyken:

```sql
SELECT id FROM hesap WHERE id=1 FOR UPDATE NOWAIT;
```
```
ERROR:  could not obtain lock on row in relation "hesap"
```
Beklemez, hemen hata verir (`SQLSTATE 55P03`). Kullanıcı arayüzünde "bu kayıt başkası tarafından düzenleniyor" mesajı için doğru araç.

```sql
SELECT count(*)||' satir alindi (id=1 atlandi)'
FROM (SELECT id FROM hesap ORDER BY id FOR UPDATE SKIP LOCKED) x;
```
```
 2 satir alindi (id=1 atlandi)
```
Kilitli satırı **atlar**, kalanları kilitler. Bu, **iş kuyruğu** deseninin temelidir:

```sql
-- N işçi paralel çalışır, hiçbiri diğerini beklemez, hiçbir iş iki kez alınmaz
WITH is_al AS (
  SELECT id FROM kuyruk WHERE durum='beklemede'
  ORDER BY id FOR UPDATE SKIP LOCKED LIMIT 1
)
UPDATE kuyruk SET durum='isleniyor' WHERE id IN (SELECT id FROM is_al) RETURNING *;
```

**Yorum:** `SKIP LOCKED` olmadan kuyruk deseni ya seri çalışır (herkes ilk satırı bekler) ya da çakışır. Bu tek anahtar kelime, harici bir kuyruk sistemine (Redis, RabbitMQ) olan ihtiyacı çoğu orta ölçekli iş için ortadan kaldırır.

---

### 6. LABORATUVAR — SV1 → SV4

> Tüm SV'ler **iki terminal** gerektirir. Bir terminalde `psql -d sql_egitim`, diğerinde aynısı; `BEGIN` açıp elle adım adım ilerle. Zamanlamayı `pg_sleep` yerine **kendi elinle** kontrol etmek öğreticidir.

#### SV1 — Çalıştır & Gözlemle

Kendi oturumunun ayarlarını ve aktif işlemleri gör:

```bash
psql -d sql_egitim -c "
SELECT name, setting FROM pg_settings
WHERE name IN ('default_transaction_isolation','deadlock_timeout','lock_timeout',
               'statement_timeout','idle_in_transaction_session_timeout','max_connections')
ORDER BY name;"
```

Sonra bir terminalde `BEGIN; SELECT 1;` yazıp **açık bırak**, diğerinde:
```bash
psql -d sql_egitim -c "
SELECT pid, state, xact_start, now()-xact_start AS suredir_acik, query
FROM pg_stat_activity WHERE state <> 'idle' OR xact_start IS NOT NULL;"
```

**Gözlemle ve yaz:**
1. Varsayılan izolasyon seviyen ne? Bu, kodunun hangi anomalilere maruz olduğunu belirler (§4.5 tablosu).
2. `idle_in_transaction_session_timeout = 0` ne anlama geliyor? Açık bırakılan bir işlem ne kadar açık kalabilir?
3. `pg_stat_activity`'de `state='idle in transaction'` gördüğün satır neden tehlikeli? (İpucu: [M13b](M13b_mvcc_icten_disa.md)'de `VACUUM` ile ilişkisini göreceksin.)

#### SV2 — Modifiye Et & Hipotez Kur

**Hipotez kur, sonra iki terminalde koştur.** §5 Örnek 4'ün senaryosunu `SERIALIZABLE` ile tekrarla:

```sql
-- Terminal 1
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT bakiye FROM test_m13a.hesap WHERE id=1;
-- (bekle)
UPDATE test_m13a.hesap SET bakiye = 5000 WHERE id=1;
COMMIT;

-- Terminal 2 (Terminal 1 beklerken)
UPDATE test_m13a.hesap SET bakiye = 7777 WHERE id=1;   -- otomatik commit
```

**Önceden tahmin et:** Terminal 1'in `UPDATE`'i ne olur — bekler mi, hata verir mi, geçer mi? Hata verirse **hangi** hata?

Sonra aynısını `REPEATABLE READ` ve `READ COMMITTED` ile dene. Tablo hâlinde yaz: seviye → Terminal 1'in `UPDATE` sonucu → nihai değer. **Kaç farklı davranış çıktı?** (İpucu: tek satırlık bu senaryoda `REPEATABLE READ` ile `SERIALIZABLE` aynı hatayı verir; ikisini ayıran senaryo §5 Örnek 6'dır.)

#### SV3 — Sıfırdan Yaz

**Gereksinim:** `SKIP LOCKED` ile bir **iş kuyruğu** kur ve **hiçbir işin iki kez alınmadığını** kanıtla.

```sql
CREATE SCHEMA sv3; 
CREATE TABLE sv3.kuyruk (id serial PRIMARY KEY, yuk text, durum text NOT NULL DEFAULT 'beklemede',
                         alan_pid int, alinma timestamptz);
INSERT INTO sv3.kuyruk (yuk) SELECT 'is_'||g FROM generate_series(1,100) g;
```

**Kısıtlar:**
1. **Beş** paralel işçi süreci çalıştır (`for i in 1..5; do ... & done`).
2. Her işçi döngü içinde bir iş alıp `alan_pid = pg_backend_pid()` yazsın.
3. `SKIP LOCKED` **kullan**; sonra `SKIP LOCKED`'ı **kaldırıp** aynı testi tekrarla.

**Doğrulama ölçütü:**
- Hiçbir iş iki kez alınmamış olmalı: `SELECT count(*) FROM kuyruk WHERE durum='isleniyor'` = alınan iş sayısı, ve `alan_pid` başına dağılım.
- `SKIP LOCKED`'sız sürümde ne oldu — süre nasıl değişti, işçiler paralel mi çalıştı? **Ölç ve karşılaştır.**
- Beş işçinin `alan_pid` dağılımını göster. Tek bir pid her şeyi aldıysa paralellik yok demektir.

Temizlik: `DROP SCHEMA sv3 CASCADE;`

#### SV4 — Üretim Senaryosu (ZORUNLU)

Bu modülün geçme koşulu. §11'deki mini projeyi **kendin yaz** (§11'i okumadan başla), sonra karşılaştır.

**Senaryo:** Para transferi. `test_m13a.hesap` üzerinde şu **dört** invaryantı eş zamanlı yük altında koru:

| # | İnvaryant |
|---|---|
| 1 | Toplam para **asla** değişmez (yoktan para yaratılmaz/yok edilmez) |
| 2 | Hiçbir bakiye negatife düşmez |
| 3 | Yetersiz bakiyede transfer **hiç** olmaz (kısmi olmaz) |
| 4 | Eş zamanlı ters yönlü transferler doğru net sonuç verir |

**Teslim:**
1. **Transfer sorgusu** — tek transaction.
2. **Tek transfer testi:** 1→2, 300. Bakiyeler doğru mu?
3. **Yetersiz bakiye testi:** 3→1, 9999 (Mehmet'in bakiyesi 0). **Toplamı ölç** — değişti mi?
4. **Eş zamanlı ters yön:** 1→2 (200) ve 2→1 (300) paralel, **3 koşum**. Her koşumda toplam korunuyor mu?
5. **Aşırı harcama testi:** Ali'nin bakiyesini 250 yap, **altı** paralel 100'lük transfer başlat. Kaç tanesi geçmeli? Geçen sayı doğru mu, Ali negatife düştü mü?
6. **Savunma:** Kilit sırasını nasıl belirledin ve neden? (İpucu: [M14](M14_kilitler_deadlock.md)'ün deadlock konusunun ön tadımı.)

> [!WARNING]
> **Uyarı:** 3. adımda "toplamı ölç" maddesi tesadüf değil. Bu testte **yoktan 9999 lira yaratan** bir bug bulundu (§11 Adım 3). Kendi çözümünde de bu testi atlamamalısın.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — ★ `SERIALIZABLE`'ın iş kuralını garanti ettiğini sanmak

**Kanıt:** §5 Örnek 7 — `SERIALIZABLE` + retry, kör `UPDATE` ile 3 koşumda da kuralı **çiğnedi** (0,0,0). Koşul sorguya konunca 3 koşumda da korundu (1,1,1).
**Kural:** `SERIALIZABLE` sonucun **bir seri sıraya eşit** olmasını garanti eder; *senin* iş kuralını garanti etmez. Kural sorguda veya constraint'te olmalı.

#### T2 — Retry'ı aynı kör mantıkla yapmak

Retry, transaction'ı **yeniden değerlendirmek** demektir; aynı hesaplanmış değerleri tekrar yazmak değil. §5 Örnek 7'nin ilk hâli tam bu hatadır.
**Doğrusu:** retry döngüsü işlemin **tamamını** (okuma dahil) tekrar çalıştırmalı, ve koşullar yeniden sınanmalı.

#### T3 — Lost update'e karşı yalnız izolasyon seviyesine güvenmek

**Kanıt:** §5 Örnek 8 — `READ COMMITTED`'de 3 koşumda da yanlış (1100/900/1100). `FOR UPDATE` ile 3 koşumda da doğru (1000).
**Not:** `REPEATABLE READ`/`SERIALIZABLE` anomaliyi **önler**, ama işlemi `40001` ile iptal ederek — doğru sonuç için retry altyapısı şarttır. Retry yoksa kullanıcı hata görür. Retry'sız, beklemeyle doğru sonuç veren araç kilittir; retry altyapın varsa yüksek seviye de geçerli bir çözümdür.

#### T4 — `READ UNCOMMITTED`'ı "hızlı okuma" diye kullanmak [MySQL]

**Kanıt:** §4.4 — MySQL'de A **55555.00** okudu; o değer hiç commit edilmedi, sonra geri alındı. PG'de aynı istek kabul edilir ama RC uygulanır ve zararsızdır (§5 Ör. 3b).
**Sonuç:** PG'de yazılmış "performans için READ UNCOMMITTED" kodu MySQL'e taşındığında **var olmayan veri** okur. Motor farkı sessiz bir doğruluk hatasına dönüşür.

#### T5 — Bir hatadan sonra `COMMIT` göndermenin işe yaradığını sanmak

**Kanıt:** §5 Örnek 2 — `COMMIT` yazıldı, psql `ROLLBACK` bastı, geçerli olan ilk `UPDATE` bile kayboldu.
**Doğrusu:** `SAVEPOINT` (§5 Ör. 3) veya hatayı yakalayıp işlemi yeniden başlatmak.

#### T6 — Uzun süre açık transaction bırakmak

`BEGIN` açıp kullanıcı girdisi beklemek (`idle in transaction`) iki zarar verir: (a) tuttuğu kilitler başkalarını bloke eder, (b) işlem `REPEATABLE READ`/`SERIALIZABLE` ise ya da bir kez yazıp xid aldıysa, snapshot'ı/xid'i canlı kalır ve **`VACUUM`'un ölü satırları temizlemesini engeller** ([M13b](M13b_mvcc_icten_disa.md)'nin konusu — şişmenin bir numaralı sebebi).
**Savunma:** `idle_in_transaction_session_timeout` ayarla (varsayılan `0` = sınırsız — SV1'de kendi ortamında gör).

#### T7 — Transaction içinde harici çağrı yapmak

`BEGIN; UPDATE ...; <HTTP isteği>; COMMIT;` — harici servis yavaşsa kilitler o süre boyunca tutulur. Servis hiç dönmezse transaction sonsuza kadar açık kalır (T6).
**Doğrusu:** harici çağrıyı transaction dışına çıkar; gerekiyorsa "outbox" deseni kullan.

#### T8 — `FOR UPDATE`'i `ORDER BY` olmadan çoklu satırda kullanmak

İki işlem aynı satır kümesini farklı sırayla kilitlerse **deadlock** olur ([M14](M14_kilitler_deadlock.md)). §11'de kilitler `ORDER BY id` ile deterministik sıraya konuyor.
**Kural:** çok satır kilitlerken **daima** deterministik bir sıra dayat.

#### T9 — SQLite'ta izolasyon seviyesi ayarlamaya çalışmak [SQLite]

**Kanıt:** §4.3 — `BEGIN ISOLATION LEVEL SERIALIZABLE` → `Parse error`.
**Doğrusu:** `BEGIN IMMEDIATE` + `PRAGMA busy_timeout` + `SQLITE_BUSY` retry.

#### T10 — Anomali görülmedi diye "yok" demek

**Bu modülde iki kez yaşandı.** Lost update ilk denemede oluşmadı (aritmetik SQL içindeydi); SQLite'ın WAL avantajı izole edilemedi. İkisi de "mekanizma yok" değil, "test mekanizmayı sınamıyor"du.
**Kural ([M10b](M10b_ozel_index_tipleri.md)'den):** bir eşzamanlılık deneyi beklenen anomaliyi göstermiyorsa, önce **deneyin kendisini** sorgula. Zamanlama penceresi doğru mu, okuma gerçekten dışarıda mı, ikinci oturum gerçekten yazmayı deniyor mu?

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 TOCTOU bir güvenlik açığıdır, sadece bir veri hatası değil

[M09](M09_veri_butunlugu.md) §5 Örnek 7'de mükerrer kayıt oluşmuştu. Aynı desen yetkilendirmede çalışırsa açık olur:

```sql
BEGIN;
  SELECT count(*) FROM oturum WHERE kullanici_id = $1;   -- "en fazla 3 oturum" kontrolü
  -- ... pencere ...
  INSERT INTO oturum ...;                                 -- kör ekleme
COMMIT;
```
Beş paralel istek, hepsi `count = 2` görür, hepsi ekler → **5 oturum**. Aynı mantık "en fazla N kupon", "tek kullanımlık davet kodu", "kalan stok" için de geçerlidir. §5 Örnek 7'nin dersi doğrudan uygulanır: koşul sorguya + `SERIALIZABLE`/kilit.

**Tek kullanımlık kod için en sağlam desen** — koşulu `UPDATE`'in kendisine gömmek:
```sql
UPDATE davet SET kullanildi = true, kullanan = $2
 WHERE kod = $1 AND NOT kullanildi
 RETURNING id;     -- 0 satır dönerse kod zaten kullanılmış
```
Bu tek ifade atomiktir; `SELECT` sonra `UPDATE` yapmaya göre yarış penceresi **yoktur**.

#### 8.2 `SERIALIZABLE` + retry bir DoS yüzeyi olabilir [PostgreSQL]

`40001` alan bir işlem retry eder. Saldırgan kasıtlı çakışma üreterek (aynı satırları sürekli okuyup yazarak) meşru işlemleri **sürekli retry** döngüsüne sokabilir. Her retry tam bir transaction maliyetidir.

**Savunma:** retry sayısını sınırla (3-5), **üstel geri çekilme** (exponential backoff) uygula, ve retry tükendiğinde kullanıcıya hata dön — sonsuz döngü kurma. Ayrıca `statement_timeout` ile tek işlemin süresini sınırla.

#### 8.3 Açık transaction bir kaynak tükenme vektörüdür [PostgreSQL]

`max_connections = 100` (SV1'de kendi değerini gör). Saldırgan 100 bağlantı açıp her birinde `BEGIN; SELECT 1;` bırakırsa veritabanı **yeni bağlantı kabul edemez** — ve hiçbir sorgu çalıştırmadığı için "yavaş sorgu" alarmlarına takılmaz. T6'nın güvenlik okuması budur.

**Savunma:** `idle_in_transaction_session_timeout` (ör. `60s`), bağlantı havuzu (pgBouncer), ve `pg_stat_activity`'de `state='idle in transaction'` sayısını izleme.

#### 8.4 Dirty read yetkilendirme kararını bozar [MySQL]

§4.4'te MySQL'in `READ UNCOMMITTED`'de commit edilmemiş `55555`'i okuduğunu ölçtük. Bu bir yetki kontrolünde olursa:

```sql
-- Saldırgan: BEGIN; UPDATE kullanici SET rol='admin' WHERE id=me; (COMMIT ETMEDİ)
-- Kurban akış: READ UNCOMMITTED ile rol okur → 'admin' görür → yetki verir
-- Saldırgan: ROLLBACK;   (izde kayıt yok)
```
Yetki, **hiç var olmamış** bir satıra dayanarak verildi ve geriye kanıt kalmadı. Yetkilendirme sorgularının izolasyon seviyesi asla `READ UNCOMMITTED` olmamalı — ve [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da göreceğin gibi yetki kararı tercihen veritabanı rolleri/RLS ile verilmeli, uygulama sorgusuyla değil.

---

### 9. PERFORMANS BOYUTU

**Ölçüm notu:** Bu modülün ölçümleri **yapısaldır** (hangi değer okundu, hangi hata geldi, kural korundu mu) — süre iddiası içermez. Sebebi [M12](M12_window_functions.md) denetiminden gelen kural: eşzamanlı deneylerde süre zamanlama penceresine bağlıdır ve tek koşumla raporlanamaz. Süre boyutu [M14](M14_kilitler_deadlock.md) (kilit bekleme) ve [M13b](M13b_mvcc_icten_disa.md) (şişme) modüllerinde ele alınır.

#### 9.1 İzolasyon seviyesinin bedeli — nitel karar tablosu

| Seviye | Kazandığın | Bedeli | Ne zaman |
|---|---|---|---|
| `READ COMMITTED` | en az bekleme, retry gerekmez | 3 anomaliye açık | Çoğu OLTP yazma yolu; kilitle tamamlanır |
| `REPEATABLE READ` | tutarlı okuma kesiti | eşzamanlı update'te `40001` riski; snapshot ömrü | **Raporlar** — çok tabloyu tutarlı okumak (§5 Ör. 4-5) |
| `SERIALIZABLE` | tüm anomaliler kapalı | retry **zorunlu**; çakışma altında verim düşer | Küme-düzeyi invaryant (§5 Ör. 6-7): nöbet, kontenjan, çift rezervasyon |

**Karar kuralı:** En yüksek seviyeyi değil, **iş kuralının gerektirdiği en düşük** seviyeyi seç. İnvaryantın *tek satır* üzerinde ise `READ COMMITTED` + `FOR UPDATE` yeterlidir ve daha hızlıdır. İnvaryantın *satır kümesi* üzerinde ise (§5 Örnek 6) `SERIALIZABLE` gerekir.

#### 9.2 `FOR UPDATE` vs `SERIALIZABLE` — iki farklı strateji [PostgreSQL]

```
FOR UPDATE (kötümser)          SERIALIZABLE (iyimser)
──────────────────────         ──────────────────────
baştan kilitler                 sonda kontrol eder
çakışma = BEKLEME               çakışma = İPTAL (40001)
retry gerekmez                  retry ZORUNLU
kilit sırası önemli (deadlock)  deadlock riski daha az
tek satır invaryantı için ideal  küme invaryantı için ideal
```

§5 Örnek 8'de `FOR UPDATE` lost update'i **bekletme** ile çözdü (B, A'yı bekledi ve taze değeri okudu). §5 Örnek 6'da `SERIALIZABLE` write skew'i **iptal** ile çözdü. Aynı problem sınıfı değil; araçları karıştırmak yaygın hatadır.

#### 9.3 `SKIP LOCKED`'ın verim etkisi

§5 Örnek 9'un kuyruk deseni olmadan N işçi ya seri çalışır (herkes aynı satırı bekler) ya da aynı işi tekrar alır. `SKIP LOCKED` ile her işçi **beklemeden** kendine iş bulur.

SV3 bunu kendi ortamında ölçtürüyor: 5 işçi, 100 iş, `SKIP LOCKED` ile ve olmadan. Beklenen yapısal fark, `alan_pid` dağılımıdır — `SKIP LOCKED`'sız sürümde işlerin tek pid'de toplanması paralelliğin çöktüğünün kanıtıdır.

#### 9.4 Uzun transaction'ın gizli maliyeti

§7 T6'nın performans yüzü: açık bir transaction — RR/SERIALIZABLE snapshot'ı ya da yazma yapıp aldığı xid ile — temizlik ufkunu geride tutar (`READ COMMITTED`'de yalnız okuyan, boşta bekleyen işlem snapshot tutmaz; [M13b](M13b_mvcc_icten_disa.md) §8.3). PG ölü satırları **hiçbir açık snapshot onları görmüyorken** temizleyebilir. Tek bir `idle in transaction` oturumu, saatler boyunca **tüm veritabanında** temizliği durdurabilir — tablolar şişer, index'ler şişer ([M10a](M10a_btree_secim_stratejisi.md) §9.5'te ölçtüğümüz şişme), sorgular yavaşlar.

Bu, "veritabanı bir gecede yavaşladı ve hiçbir sorgu değişmedi" vakalarının en sık sebebidir. Teşhis:
```sql
SELECT pid, state, now()-xact_start AS acik_suredir, query
FROM pg_stat_activity WHERE xact_start IS NOT NULL ORDER BY xact_start;
```
Mekanizması **[M13b](M13b_mvcc_icten_disa.md)**'nin konusudur.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Retry sarmalayıcı — üretimde zorunlu iskelet

`SERIALIZABLE` kullanıyorsan bu kod uygulamanda **olmak zorundadır**:

```python
# sözde kod — dil bağımsız iskelet
def transactional(fn, max_deneme=4):
    for deneme in range(1, max_deneme+1):
        try:
            with db.begin(isolation="SERIALIZABLE"):
                return fn()                      # TÜM iş burada, okuma dahil
        except SerializationFailure:             # SQLSTATE 40001
            if deneme == max_deneme: raise
            sleep(0.05 * 2**deneme + random())   # üstel geri çekilme + jitter
```

**Üç kritik ayrıntı:**
1. `fn()` **tamamen** içeride — okumalar dahil. §5 Örnek 7'nin dersi: dışarıda okunan değerle retry yapmak anomaliyi geri getirir.
2. `40001` **ve** `40P01` (deadlock) yakalanmalı; ikisi de retry edilebilir.
3. **Jitter** şart — sabit gecikme iki işlemi aynı ritimde çarpıştırmaya devam eder.

#### 10.2 İş kuyruğu — `SKIP LOCKED` deseni [PostgreSQL]

```sql
-- tezgâhta bu tablo hazır (seed/tezgah/m13a.sql); IF NOT EXISTS yeniden kurmayı önler
CREATE TABLE IF NOT EXISTS kuyruk (
  id bigserial PRIMARY KEY,
  yuk jsonb NOT NULL,
  durum text NOT NULL DEFAULT 'beklemede' CHECK (durum IN ('beklemede','isleniyor','bitti','hata')),
  deneme int NOT NULL DEFAULT 0,
  alinma timestamptz
);
CREATE INDEX IF NOT EXISTS kuyruk_beklemede_idx ON kuyruk (id) WHERE durum = 'beklemede';   -- kısmi index (M10a)

-- İşçi: tek ifadede al ve işaretle
WITH is_al AS (
  SELECT id FROM kuyruk WHERE durum='beklemede'
  ORDER BY id FOR UPDATE SKIP LOCKED LIMIT 1
)
UPDATE kuyruk SET durum='isleniyor', alinma=now(), deneme=deneme+1
 WHERE id IN (SELECT id FROM is_al)
 RETURNING id, yuk;
```

**Neden bu şekilde:** `SELECT` + ayrı `UPDATE` yerine **writable CTE** ([M07](M07_cte.md)) kullanıldı — arada yarış penceresi yok. Kısmi index ([M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 7) kuyruk büyüdükçe `beklemede` satırları bulmayı sabit maliyette tutar. `deneme` sayacı sonsuz döngüyü (zehirli mesaj) yakalar.

**Ölü işçi problemi:** işçi çökerse satır `isleniyor` durumunda kalır. Çözüm bir "reaper": `UPDATE kuyruk SET durum='beklemede' WHERE durum='isleniyor' AND alinma < now() - interval '5 minutes'`.

#### 10.3 İyimser kilitleme — sürüm sütunu

Web uygulamalarında kullanıcı formu doldururken bağlantı tutulamaz (T6/T7). Çözüm, kilidi **veriye** taşımak:

```sql
ALTER TABLE urun ADD COLUMN surum int NOT NULL DEFAULT 1;

-- Okuma: sürümü de al
SELECT id, ad, fiyat, surum FROM urun WHERE id = $1;

-- Yazma: sürüm hâlâ aynıysa yaz
UPDATE urun SET fiyat = $2, surum = surum + 1
 WHERE id = $1 AND surum = $3
 RETURNING surum;
-- 0 satır dönerse: başkası araya girdi → kullanıcıya "kayıt değişti, yenile" göster
```

**Yorum:** Bu, §5 Örnek 8'in lost update'ini **kilit tutmadan** çözer. `FOR UPDATE` bağlantı boyunca kilit ister; sürüm sütunu yalnız `UPDATE` anında çakışmayı fark eder. Bedeli: kullanıcı işini kaybeder (yeniden girmesi gerekir) — ama kilit tutmanın bedeli tüm sistemi bloke etmektir.

#### 10.4 Rapor işlemleri — `READ ONLY` + `REPEATABLE READ`

Çok sorgulu bir rapor, sorgular arası veri değişirse **kendi içinde tutarsız** çıkar (§5 Örnek 4-5'in doğrudan sonucu):

```sql
BEGIN TRANSACTION READ ONLY ISOLATION LEVEL REPEATABLE READ;
  SELECT sum(tutar) FROM siparis WHERE tarih >= '2026-01-01';   -- özet
  SELECT * FROM siparis WHERE tarih >= '2026-01-01' ORDER BY id;-- detay
COMMIT;
```
Özet ile detay **aynı kesitten** gelir; toplamları tutar. `READ ONLY` ayrıca niyeti belgeler ve PG'nin bazı optimizasyonlarını açar.

**Dikkat:** Bu, T6'nın tam tersi bir tavsiye gibi görünür — ve gerginlik gerçektir. Uzun raporlar snapshot'ı canlı tutar ve `VACUUM`'u engeller (§9.4). Doğru denge: raporu **hızlı** tut, ya da replikada çalıştır ([M13b](M13b_mvcc_icten_disa.md)'de `hot_standby_feedback` bağlamında tekrar karşına gelecek).

---

### 11. MİNİ PROJE

**Görev:** SV4'ün dört invaryantını koruyan transfer akışı. Aşağıdaki çözüm gerçek koşumla doğrulanmıştır — **ve ilk hâli bir bug içeriyordu; o da burada.**

#### Adım 1 — İlk deneme (kilit sırası + koşullu düşme)

```sql
BEGIN;
  -- Kilit sırasını DETERMİNİSTİK yap (deadlock önleme, M14'ün ön tadımı)
  SELECT id, bakiye FROM hesap WHERE id IN (:kaynak, :hedef) ORDER BY id FOR UPDATE;
  -- Koşul sorgunun içinde: yetersiz bakiyede 0 satır etkilenir
  UPDATE hesap SET bakiye = bakiye - :tutar WHERE id = :kaynak AND bakiye >= :tutar;
  UPDATE hesap SET bakiye = bakiye + :tutar
   WHERE id = :hedef
     AND EXISTS (SELECT 1 FROM hesap WHERE id = :kaynak AND bakiye >= 0);
COMMIT;
```

**Tek transfer (1→2, 300) — çalışıyor:**
```
UPDATE 1
UPDATE 1
 id | sahip  | bakiye
----+--------+--------
  1 | Ali    | 700.00
  2 | Ayse   | 800.00
  3 | Mehmet |   0.00
```

**Eş zamanlı ters yön (1→2 200, 2→1 300) — çalışıyor:**
```
  baslangic toplam: 1500.00
 id | sahip  | bakiye
----+--------+---------
  1 | Ali    | 1100.00
  2 | Ayse   |  400.00
  ==> TOPLAM KORUNDU MU? 1500.00 (1500 olmali)
```

#### Adım 2 — ★ Yetersiz bakiye testi bugu ortaya çıkardı

```sql
-- 3→1, 9999 (Mehmet'in bakiyesi 0)
```
```
UPDATE 0        ← borç düşmedi (doğru)
UPDATE 1        ← ALACAK YİNE EKLENDİ (!)
 transfer denendi: 9999 (3->1)
  Mehmet bakiyesi (0 kalmali): 0.00
```

Mehmet'in bakiyesi 0 kaldı, "çalışıyor" gibi göründü. Ama toplama bakınca:
```
 id | sahip  |  bakiye
----+--------+----------
  1 | Ali    | 11099.00
  2 | Ayse   |   400.00
  3 | Mehmet |     0.00
TOPLAM: 11499.00 (1500 olmaliydi)
```

**Yoktan 9999 lira yaratıldı.** İnvaryant 1 çöktü.

**Kök neden:** İkinci `UPDATE`'in koruma koşulu `EXISTS (... bakiye >= 0)` idi — bu **her zaman doğru** (Mehmet'in 0'ı `>= 0`). Koşul, borcun *gerçekten oluştuğunu* değil, alakasız bir şeyi kontrol ediyordu.

**Bu §3.4'ün (c) kategorisidir:** izolasyon doğru (`FOR UPDATE` var, kilit sırası deterministik), ama transaction'ın **kendi mantığı** yanlış. Hiçbir izolasyon seviyesi, hiçbir constraint bunu yakalamadı — `CHECK (bakiye >= 0)` bile, çünkü bakiyeler geçerli kaldı.

#### Adım 3 — Düzeltme: writable CTE ile borcu alacağa bağla

```sql
BEGIN;
  SELECT id FROM hesap WHERE id IN (:kaynak, :hedef) ORDER BY id FOR UPDATE;
  -- Alacak, borcun GERÇEKTEN oluştuğu koşuluna bağlanır (writable CTE — M07)
  WITH borc AS (
    UPDATE hesap SET bakiye = bakiye - :tutar
     WHERE id = :kaynak AND bakiye >= :tutar
     RETURNING id
  )
  UPDATE hesap SET bakiye = bakiye + :tutar
   WHERE id = :hedef AND EXISTS (SELECT 1 FROM borc);
COMMIT;
```

Betik: `seed/oturum/m13a_transfer.sql` (`-v kaynak=… -v hedef=… -v tutar=…`). `borc` CTE'si **satır döndürdüyse** borç oluşmuştur; alacak ancak o zaman eklenir. İkisi **tek ifade** olduğu için aralarında pencere yok.

#### Adım 4 — Dört invaryantın doğrulanması

**(1) Yeterli bakiye (1→2, 300):**
```
UPDATE 1
Ali=700.00
Ayse=800.00
```

**(2) Yetersiz bakiye (3→1, 9999) — para yaratılmıyor:**
```
UPDATE 0
TOPLAM: 1500.00 (1500 olmali)
```

**(3) Eş zamanlı ters yön, 3 koşum:**
```
  tur 1: toplam=1500.00  Ali=1100.00
  tur 2: toplam=1500.00  Ali=1100.00
  tur 3: toplam=1500.00  Ali=1100.00
```
Toplam korundu **ve** sonuç belirlenimci (Ali −200+300 = +100).

**(4) Aşırı harcama: Ali'de 250, altı paralel 100'lük transfer:**
```
 id | sahip | bakiye
----+-------+--------
  1 | Ali   |  50.00
  2 | Ayse  | 200.00
toplam=250.00 (250 olmali), Ali negatif mi: false
```

**Yorum:** Altı transfer denendi, **ikisi geçti** (200 taşındı), dördü sessizce reddedildi (`UPDATE 0`). Ali 50'de kaldı, negatife düşmedi, toplam korundu. `FOR UPDATE` + koşullu CTE birlikte dört invaryantı da tuttu.

#### Adım 5 — Savunma

**Kilit sırası neden `ORDER BY id`?** Eş zamanlı 1→2 ve 2→1 transferleri, kilitleri kendi yönlerinde alsalardı A `1`'i tutup `2`'yi bekler, B `2`'yi tutup `1`'i beklerdi → **deadlock**. `ORDER BY id` ikisini de "küçük id önce" kuralına zorlar; biri diğerini bekler ama döngü oluşmaz. [M14](M14_kilitler_deadlock.md)'te bu, deadlock önlemenin birinci kuralı olarak işlenecek.

**Neden `SERIALIZABLE` kullanmadım?** İnvaryantlar **tek satır** düzeyinde (bakiye ≥ 0, tek hesabın toplamı). §9.1'in karar kuralı: küme düzeyi invaryant yoksa `READ COMMITTED` + `FOR UPDATE` yeterlidir ve retry gerektirmez. §5 Örnek 6'nın nöbet kuralı ("en az bir satır") küme düzeyiydi, orada `SERIALIZABLE` şarttı.

**Eksik kalan ne?** Bu çözüm **tek veritabanı** içindir. Hesaplar farklı veritabanlarında olsaydı iki-fazlı commit (`PREPARE TRANSACTION`) veya saga deseni gerekirdi — ikisi de bu modülün kapsamı dışında.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M13a](../cevaplar/M13a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1 — Anomali teşhisi.** Bir rapor "toplam 1000 TL" diyor ama detay satırları toplandığında 1150 çıkıyor. Rapor tek transaction içinde iki sorgu koşturuyor, izolasyon `READ COMMITTED`. Hangi anomali, nasıl düzeltirsin, ve düzeltmenin bedeli ne?

**S2 — `SERIALIZABLE` yetmedi.** Bir ekip write skew yaşadı, izolasyonu `SERIALIZABLE`'a çıkardı, retry ekledi — anomali **devam ediyor**. En olası sebep ne? (§5 Örnek 7) Nasıl kanıtlarsın?

**S3 — Doğru araç seçimi.** Üç senaryo: (a) "stok 0'ın altına düşmesin", (b) "aynı e-posta iki kez kaydedilmesin", (c) "her vardiyada en az iki personel olsun". Her biri için: izolasyon seviyesi mi, kilit mi, constraint mi? Neden?

**S4 — Motor taşıma [PostgreSQL] → [MySQL].** PG'de yazılmış şu kod MySQL'e taşınıyor:
```sql
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;  -- "raporlar için hızlı"
SELECT sum(bakiye) FROM hesap;
```
Ne değişir? Hangi yeni risk doğar? (§4.4)

**S5 — Veritabanı bir gecede yavaşladı.** Hiçbir sorgu ve hiçbir index değişmedi, veri hacmi de aynı. `pg_stat_activity`'de bir satır dikkatini çekiyor: `state = 'idle in transaction'`, `xact_start` 9 saat önce. Bağlantıyı kapatmak sorunu çözer mi? Kök neden ne?

**S6 — Kuyruk tasarımı.** `SKIP LOCKED` kullanan bir kuyrukta işçiler çöküyor ve işler `isleniyor` durumunda takılı kalıyor. İki farklı çözüm öner ve her birinin riskini söyle.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| ACID'in dört harfini ayırt ediyorum; `C` ile `I` farkını açıklıyorum | ☐ Evet ☐ Hayır | |
| Bir hatanın tüm transaction'ı çöpe attığını ve `COMMIT`'in `ROLLBACK`'e döndüğünü biliyorum | ☐ Evet ☐ Hayır | |
| `SAVEPOINT` ile abort durumundan kurtarabiliyorum | ☐ Evet ☐ Hayır | |
| İki oturumla non-repeatable read üretip seviyeyle önleyebiliyorum | ☐ Evet ☐ Hayır | |
| PG'nin RR'sinin phantom'ı da önlediğini biliyorum (standarttan katı) | ☐ Evet ☐ Hayır | |
| Write skew'i üretip `SERIALIZABLE` ile yakalatabiliyorum | ☐ Evet ☐ Hayır | |
| **`SERIALIZABLE`'ın iş kuralını garanti ETMEDİĞİNİ** ölçümle gösterebiliyorum | ☐ Evet ☐ Hayır | |
| Lost update'i üretip `FOR UPDATE` ile kapatabiliyorum | ☐ Evet ☐ Hayır | |
| `NOWAIT` ve `SKIP LOCKED` arasında seçim yapabiliyorum | ☐ Evet ☐ Hayır | |
| Retry sarmalayıcısını üç kritik ayrıntısıyla yazabiliyorum | ☐ Evet ☐ Hayır | |
| Eşzamanlılık hatasını üç kategoriye ayırıyorum (izolasyon/kilit/mantık) | ☐ Evet ☐ Hayır | |
| Üç motorun izolasyon modelini ve MySQL'in dirty read'ini biliyorum | ☐ Evet ☐ Hayır | |
| Uzun açık transaction'ın iki zararını (kilit + şişme) açıklıyorum | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım: 4 invaryant, eş zamanlı testler, toplam korundu | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M13a — TRANSACTION + ACID + İZOLASYON SEVİYELERİ
──────────────────────────────────────────────────────────────
Temel Kavram     : Transaction bir kapsam DEĞİL, bir SÖZLEŞMEDİR:
                   "bu ifadeler dışarıya TEK OLAY olarak görünecek".

Anahtar Sözdizimi:
  BEGIN ISOLATION LEVEL {RC | RR | SERIALIZABLE} [READ ONLY];
  SAVEPOINT sp;  ROLLBACK TO SAVEPOINT sp;      -- abort'tan KURTULMA
  SELECT ... FOR UPDATE          -- kötümser, BEKLETİR
  SELECT ... FOR UPDATE NOWAIT   -- hemen hata (55P03)
  SELECT ... FOR UPDATE SKIP LOCKED  -- kuyruk deseni
  WITH borc AS (UPDATE ... RETURNING id) UPDATE ... WHERE EXISTS(...)

ANOMALİ TABLOSU (PG):
                        RC    RR    SER
  dirty read           —     —     —      (PG hiç izin vermez)
  non-repeatable read  İZİN  —     —
  phantom read         İZİN  —     —      (PG standarttan KATI)
  write skew           İZİN  İZİN  —      ← RR'nin TEK boşluğu

Üç sebep, üç müdahale:
  (a) YETERSİZ İZOLASYON → seviyeyi yükselt + retry
  (b) EKSİK KİLİT        → SELECT ... FOR UPDATE
  (c) YANLIŞ MANTIK      → sorguyu düzelt; İZOLASYON KURTARMAZ

Altın Kural      : SERIALIZABLE sonucun bir SERİ SIRAYA eşit olmasını
                   garanti eder; SENİN İŞ KURALINI garanti ETMEZ.
                   Koşul sorguda OLMALI + SERIALIZABLE + retry.

Tuzak            : retry'ı kör mantıkla yapmak · lost update'i seviyeyle
                   çözmeye çalışmak · READ UNCOMMITTED'ı "hızlı" sanmak
                   (MySQL'de GERÇEK dirty read) · uzun açık transaction

Ölçüm (yapısal)  : write skew RR'de 0/0/0 nöbetçi, SER'de 1 nöbetçi
                   SER + kör UPDATE + retry: 0,0,0 (KURAL ÇİĞNENDİ!)
                   SER + koşullu UPDATE    : 1,1,1 (KORUNDU)
                   lost update kilitsiz 1100/900/1100, FOR UPDATE 1000×3
                   mini proje: 250 bakiyeden 6 transfer → 2'si geçti, toplam korundu

Motor            : PG varsayılan RC · MySQL varsayılan RR (!)
                   MySQL READ UNCOMMITTED GERÇEK dirty read yapar (55555)
                   PG'de READ UNCOMMITTED → RC'ye eşlenir (ama ayar öyle RAPORLAR)
                   PG SER = SSI (iyimser) · MySQL SER = kilit (kötümser)
                   SQLite: izolasyon seviyesi YOK; tek yazıcı,
                   BEGIN DEFERRED/IMMEDIATE/EXCLUSIVE + busy_timeout
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL — Transaction Isolation:** https://www.postgresql.org/docs/17/transaction-iso.html *(§13.2; dört seviye, SSI, `40001` ve retry zorunluluğu — bu modülün birincil kaynağı)*
- **PostgreSQL — Explicit Locking / Row-Level Locks:** https://www.postgresql.org/docs/17/explicit-locking.html#LOCKING-ROWS *(`FOR UPDATE`/`FOR SHARE`, `NOWAIT`, `SKIP LOCKED`)*
- **PostgreSQL — `BEGIN` / `SET TRANSACTION` / `SAVEPOINT`:** https://www.postgresql.org/docs/17/sql-begin.html · https://www.postgresql.org/docs/17/sql-savepoint.html
- **PostgreSQL — Error Codes:** https://www.postgresql.org/docs/17/errcodes-appendix.html *(`40001`, `40P01`, `55P03` — retry mantığının temeli)*
- **PostgreSQL Wiki — SSI (Serializable Snapshot Isolation):** https://wiki.postgresql.org/wiki/SSI *(pivot tespiti; §5 Örnek 6'daki `DETAIL` satırının açıklaması)*
- **MySQL — Transaction Isolation Levels:** https://dev.mysql.com/doc/refman/8.4/en/innodb-transaction-isolation-levels.html *(varsayılan RR, `READ UNCOMMITTED`'ın gerçekten dirty read yapması)*
- **MySQL — Locking Reads:** https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html
- **SQLite — Transaction / `BEGIN`:** https://www.sqlite.org/lang_transaction.html *(`DEFERRED`/`IMMEDIATE`/`EXCLUSIVE`)*
- **SQLite — WAL Mode:** https://www.sqlite.org/wal.html · **File Locking:** https://www.sqlite.org/lockingv3.html
- **Berenson et al., "A Critique of ANSI SQL Isolation Levels" (1995):** https://arxiv.org/abs/cs/0701157 *(anomali tanımlarının kaynağı; standardın neden yetersiz olduğunu tartışır)*
- **Fekete et al., "Making Snapshot Isolation Serializable" (2005)** *(PG'nin SSI uygulamasının teorik temeli; write skew'in neden snapshot isolation'dan kaçtığını formalize eder)*

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde eşzamanlılığın **gözlemlenebilir yüzünü** kurdun: hangi seviye hangi anomaliye izin verir, hangi araç hangi problemi çözer. Ama her ölçümde açıklanmadan geçilen bir mekanizma vardı.

**§5 Örnek 1'de** `ROLLBACK` sonrası eski değerin geri geldiğini gördün. Nereden geldi — eski değer nerede duruyordu?

**§5 Örnek 4-5'te** `REPEATABLE READ` oturumu, dünya değişmişken eski dünyayı okudu. Eski satırlar hâlâ oradaydı demek ki. Kim onları tutuyor, ne zaman siliniyor?

**§5 Örnek 8'de** `FOR UPDATE` bekleyen oturum, kilit açılınca **taze değeri** gördü. Aynı satırın iki versiyonu bir an için birlikte vardı.

**§7 T6 ve §9.4'te** uzun açık bir transaction'ın tabloları şişirdiğini söyledim — ama *nasıl* şişirdiğini göstermedim.

**[M13b](M13b_mvcc_icten_disa.md) — MVCC İçten Dışa** bunların hepsini tek mekanizmaya indirir: PostgreSQL bir satırı **hiç yerinde güncellemez**; her `UPDATE` yeni bir versiyon yazar ve eskisini "şu işlemden sonra geçersiz" diye etiketler. `pageinspect` ile bunu doğrudan göreceksin:

```
 slot | xmin | xmax | ctid  |  ← aynı satırın iki versiyonu
    1 | 1764 | 1765 | (0,2) |  ← ESKİ: 1765 tarafından geçersizleştirildi, ileriye zincirli
    2 | 1765 |    0 | (0,2) |  ← YENİ
```

Orada şunlar açılacak: `xmin`/`xmax` görünürlük kuralı, snapshot'ın tam olarak ne olduğu, hint bit'lerin ilk okumayı neden yavaşlattığı, ölü satırların nasıl biriktiği, `VACUUM`'un neden **var olmak zorunda** olduğu, ve transaction ID wraparound'un neden veritabanını durdurabildiği.

Ayrıca [M13b](M13b_mvcc_icten_disa.md) iki eski borcu kapatıyor: **[M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5** ve **[M12](M12_window_functions.md) §5 Örnek 10**'da `VACUUM`'un visibility map'i doldurmasının sonuçlarını ölçtük (`Heap Fetches: 1000000` → `0`) ama mekanizmasını açıklamadık. O açıklama MVCC'ye ait.

Sonra **[M14](M14_kilitler_deadlock.md) — Concurrency + Kilitler + Deadlock** gelir ve bu modülün `FOR UPDATE`'iyle [M09](M09_veri_butunlugu.md) §9.3'ün `ACCESS EXCLUSIVE`'ini tek bir kilit çatışma matrisinde birleştirir; §11'de "kilit sırasını `ORDER BY id` ile deterministik yap" dediğim kural orada deadlock önlemenin birinci kuralı olarak kanıtlanacak.

Sıradaki: **[M13b](M13b_mvcc_icten_disa.md) — MVCC İçten Dışa**. Ön koşulu bu modüldür.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)

### ➡️ Sıradaki Modüller
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- `BEGIN`
- `COMMIT`
- `ROLLBACK`
- `SAVEPOINT`
- [ACID](../kavramlar/ACID.md)
- `READ COMMITTED`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
