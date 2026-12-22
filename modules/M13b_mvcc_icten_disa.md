---
id: M13b
title: "MVCC İçten Dışa"
subtitle: "xmin/xmax, Snapshot, VACUUM, Şişme, Wraparound"
phase: "Faz-3 Uzmanlık"
difficulty: uzman
motors: [postgresql, sqlite, mysql]
tags:
  - mvcc
  - vacuum
  - xmin
  - xmax
  - snapshot
  - şişme
  - wal
  - freeze
  - wraparound
  - hint-bit
prereqs: ["[[M13a_transaction_acid_izolasyon|M13a]]"]
next: ["[[M14_kilitler_deadlock|M14]]"]
kavramlar: ["MVCC", "xmin", "xmax", "ctid", "snapshot", "hint-bit", "opportunistic-pruning", "HOT update"]
ozet: "Tez: PG bir satırı hiç yerinde güncellemez. Tek açık transaction tabloyu 19→116 MB şişirdi (6.1×). SELECT sayfayı İKİ kez yazar."
type: modül
---

# MODÜL [M13b](M13b_mvcc_icten_disa.md): MVCC İÇTEN DIŞA — xmin/xmax, SNAPSHOT, VACUUM
## Faz: Uzmanlık | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~6 saat

---

### META
- **Bağımlılık:** [M13a](M13a_transaction_acid_izolasyon.md) (Transaction + ACID + İzolasyon Seviyeleri)
- **Sonraki:** [M14](M14_kilitler_deadlock.md) (Concurrency + Kilitler + Deadlock)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m13b.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: superuser, postgresql-contrib eklentileri.
- **Anahtar kavramlar:** `xmin`/`xmax`/`ctid`, tuple header, `t_infomask`, versiyon zinciri, snapshot (`xmin:xmax:xip`), görünürlük kuralı, hint bit, opportunistic pruning, HOT update, ölü satır, şişme (bloat), `VACUUM` vs `VACUUM FULL`, visibility map, `all_visible`/`all_frozen`, dead item identifier, `FREEZE`, `relfrozenxid`, transaction ID wraparound, WAL, `synchronous_commit`, InnoDB undo log, purge, history list

> **Bu modül M13'ün ikinci yarısıdır.** [M13a](M13a_transaction_acid_izolasyon.md) eşzamanlılığın **gözlemlenebilir davranışını** kurdu (hangi seviye hangi anomaliye izin verir). Burada aynı olguların **mekanizmasını** açıyoruz. Kilit modları ve deadlock **[M14](M14_kilitler_deadlock.md)**'e, derin PG↔MySQL karşılaştırması **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)**'ye aittir.

> **⚠️ Bu modül `pageinspect` ve superuser yetkisi gerektirir.** Tüm uzantılar izole `test_m13b` şemasına kuruldu — `public`'e **değil**. Eş zamanlı senaryolar [M13a](M13a_transaction_acid_izolasyon.md)'nın iki-paralel-süreç tezgahıyla koşturuldu.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** `xmin`/`xmax`/`ctid`'in ne olduğunu; görünürlük kuralının üç şartını; `VACUUM` ile `VACUUM FULL` arasındaki kilit farkını; `relfrozenxid`'in anlamını.
- **Anlar:** Neden `UPDATE`'in yerinde güncelleme **olmadığını**; bir `SELECT`'in sayfayı neden **yazdığını**; uzun açık bir transaction'ın temizliği neden durdurduğunu; `VACUUM`'un neden diski **boşaltmadığını**.
- **Uygular:** `pageinspect` ile bir satırın iki versiyonunu sayfada gösterir; `pg_visibility` ile Index Only Scan'in `Heap Fetches`ini açıklar; `pgstattuple` ile şişmeyi ölçer.
- **Analiz eder:** Bir şişme vakasında sebebi üçe ayırır — (a) engelleyen açık snapshot, (b) autovacuum yetişemiyor, (c) iş yükü HOT'a uygun değil — ve her birine farklı müdahale uygular.
- **Değerlendirir:** `VACUUM` mi `VACUUM FULL` mü, `fillfactor` düşürmeli mi, `synchronous_commit` kapatılmalı mı — bedelini ölçümle savunur.
- **Yeni durumda üretir:** Şişmiş bir tabloyu teşhis eden, kök sebebi bulan ve kesintisiz iyileştiren bir bakım prosedürü kurar.

---

### 2. NEDEN BU MODÜL VAR?

Bir gece veritabanı yavaşladı. Hiçbir sorgu değişmedi, hiçbir index düşmedi, veri hacmi aynı kaldı. Sabah bakıldığında `siparis` tablosu 19 MB'tan 116 MB'a çıkmıştı — **içindeki satır sayısı hiç artmadan.** `VACUUM` her gece koşuyordu ve her gece hiçbir şey temizlemiyordu.

Sebep, raporlama ekranında açık unutulmuş **tek bir transaction**'dı.

§5 Örnek 10'da bu olayı birebir üretiyoruz: 5 turda tablo **19 MB → 116 MB** (6.1×) şişiyor, her turdan sonra `VACUUM` koşuyor ve her turda **0 satır** temizliyor. Sonra Örnek 11'de engelleyen oturumu kapatıp **aynı** `VACUUM` komutunu tekrar çalıştırıyoruz — bu kez 1.000.000 satır temizleniyor. Komut aynı, tablo aynı, tek fark açık bir oturum.

Ama daha önce cevaplanması gereken bir soru var: **eski satırlar neden hâlâ oradaydı?** [M13a](M13a_transaction_acid_izolasyon.md) bunu dört kez gösterdi ve dört kez açıklamadan geçti. Bu modül o mekanizmayı açıyor — ve mekanizmayı anlayınca yukarıdaki vaka bir sürpriz olmaktan çıkıyor.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Tek cümlelik tez

> **PostgreSQL bir satırı hiç yerinde güncellemez.**

Her `UPDATE` = eski versiyonu "şu işlemden sonra geçersiz" diye işaretle **+** yeni bir versiyon yaz. Her `DELETE` = yalnızca işaretle. Bu modülün geri kalanı bu tek cümlenin sonuçlarıdır:

```
"yerinde güncelleme yok"
        │
        ├─► eski versiyon SAYFADA KALIR        → ROLLBACK bedava (M13a Ör.1)
        │                                       → eski snapshot okuyabilir (M13a Ör.4-5)
        │                                       → iki versiyon bir arada (M13a Ör.8)
        │
        ├─► kimsenin görmediği versiyon = ÇÖP  → ölü satır birikir
        │                                       → tablo ŞİŞER
        │
        ├─► çöpü toplayan biri lazım           → VACUUM VAR OLMAK ZORUNDA
        │                                       → autovacuum yetişemezse şişme
        │
        └─► görünürlük 32-bit xid'e bağlı      → xid uzayı tükenir
                                                → FREEZE ve wraparound
```

**Okuma tersine çevrilmiş bir soru:** "Bu satır ne?" değil, "**bu satırın hangi versiyonu bana görünür?**"

#### 3.2 Görünürlük kuralı — üç şart

Her tuple'ın başlığında iki xid vardır:

```
xmin = bu versiyonu YAZAN transaction
xmax = bu versiyonu GEÇERSİZLEŞTİREN transaction (0 = hâlâ geçerli)
```

Bir tuple sana görünür **ancak ve ancak**:

```
① xmin commit edilmiş                        VE
② xmin senin snapshot'ında görünür (snapshot alındığında bitmiş)  VE
③ xmax yok  VEYA  xmax abort olmuş  VEYA  xmax senin snapshot'ında henüz görünmüyor
   VEYA  xmax yalnız bir satır KİLİDİ (FOR UPDATE/FOR SHARE: HEAP_XMAX_LOCK_ONLY)
```

**Kendi işlemin için istisna:** `xmin` senin işleminse ①-② aranmaz; satır, onu ekleyen komuttan **sonraki** komutlarda görünür (komut sayacı `cmin`). `xmax` senin işleminse satırı sen silmiş/güncellemişsindir; sonraki komutlarda **görünmez**. Bu özet ders düzeyindedir; tam kural `heapam_visibility.c`'deki `HeapTupleSatisfiesMVCC`'dedir (alt işlemler, `MultiXact` gibi ayrıntılar dahil).

[M13a](M13a_transaction_acid_izolasyon.md)'nın tüm izolasyon davranışı bu üç satırdan çıkar. `READ COMMITTED` her ifadede yeni snapshot alır → ② her ifadede yeniden değerlendirilir → aynı işlemde iki farklı sonuç. `REPEATABLE READ` snapshot'ı dondurur → ② sabit kalır → eski dünya.

**Anahtar sezgi:** İzolasyon seviyesi bir kilit stratejisi değil, **hangi snapshot'ı ne zaman aldığındır.**

#### 3.3 Snapshot bir zaman damgası değil, üç parçalı bir yapıdır

```
xmin : bundan KÜÇÜK her xid bitmiş        → görünür (commit'liyse)
xmax : en son TAMAMLANAN xid + 1. Bundan BÜYÜK/EŞİT her xid snapshot anında henüz
       tamamlanmamıştı (başlamış ama bitmemiş olabilir) → görünmez
xip  : arada olup HÂLÂ DEVAM EDEN xid listesi     → görünmez
```

§5 Örnek 4'te bunu canlı ölçüyoruz: `1934:1936:1934`.

#### 3.4 Okumak masum değildir

Programcı sezgisi der ki: `SELECT` okur, `UPDATE` yazar. **Yanlış.** PostgreSQL'de düz bir `SELECT` veri sayfasını **iki farklı şekilde değiştirir**:

1. **Hint bit** — okuyucu `xmin`'in commit edilip edilmediğini `pg_xact`'ten öğrenir; bir daha sormamak için cevabı tuple'a yazar. (§5 Örnek 3)
2. **Opportunistic pruning** — okuduğu sayfada kimsenin göremediği tuple varsa yerini boşaltır. (§5 Örnek 7)

İkisi de sayfayı kirletir; kirli sayfa diske yazılır. **Salt-okunur iş yükü diye bir şey yoktur.**

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Standart bu alanda **hiçbir şey söylemez.** MVCC bir uygulama tercihidir; standart yalnızca izolasyon seviyelerinin *gözlemlenebilir* davranışını tanımlar ([M13a](M13a_transaction_acid_izolasyon.md) §4.1). Bu yüzden bu bölümün tamamı motor-spesifiktir ve taşınabilir değildir.

Doğal sonuç: `xmin`/`xmax` sorgulayan kod **PostgreSQL'e kilitlenir.** Teşhis için kullan, uygulama mantığına sokma.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**Sistem sütunları** — her tabloda gizli olarak var:

| Sütun | Tip | Anlamı |
|---|---|---|
| `xmin` | `xid` | versiyonu yazan transaction |
| `xmax` | `xid` | versiyonu geçersizleştiren transaction (0 = geçerli) |
| `ctid` | `tid` | `(sayfa, slot)` — **fiziksel** adres, kalıcı değil |
| `cmin`/`cmax` | `cid` | aynı transaction içindeki komut sırası |
| `tableoid` | `oid` | hangi tablodan geldiği (partition/kalıtım) |

> **`ctid`'i asla kalıcı anahtar sanma.** `UPDATE` onu değiştirir, `VACUUM FULL` tüm tabloyunkini değiştirir. Yalnız aynı transaction içinde ve teşhis amaçlı güvenilir.

**Tuple header bitleri** (`t_infomask`) — bu modülde okuyacağımız değerler:

| Bit | Değer | Anlamı |
|---|---|---|
| `HEAP_HASVARWIDTH` | 2 | değişken uzunlukta sütun var |
| `HEAP_XMIN_COMMITTED` | 256 | xmin commit edildi (**hint bit**) |
| `HEAP_XMIN_INVALID` | 512 | xmin geçersiz |
| `HEAP_XMAX_COMMITTED` | 1024 | xmax commit edildi (**hint bit**) |
| `HEAP_XMAX_INVALID` | 2048 | xmax yok/geçersiz |
| `HEAP_UPDATED` | 8192 | bu tuple bir güncellemenin ürünü |
| **`HEAP_XMIN_FROZEN`** | **768** | `256 \| 512` — **donduruldu, herkese görünür** |

`t_infomask2`: düşük 11 bit sütun sayısı; `16384` = `HEAP_HOT_UPDATED`, `32768` = `HEAP_ONLY_TUPLE`.

**Teşhis araçları** (hepsi uzantı, superuser ister):

```sql
CREATE EXTENSION pageinspect;      -- heap_page_items, get_raw_page
CREATE EXTENSION pg_visibility;    -- pg_visibility_map_summary
CREATE EXTENSION pgstattuple;      -- gerçek ölü satır / boş alan oranı
CREATE EXTENSION pg_buffercache;   -- buffer isdirty
```

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18 asenkron I/O altyapısını getirdi (`io_method`). Sıralı taramalar, bitmap heap taramaları ve `VACUUM` okumaları önceden istenebilir. MVCC mekanizması ve şişme davranışı değişmez; `VACUUM` süreleri ve `read` sayılarının zamanlaması PG 17'den farklı olabilir.

#### 4.3 SQLite Davranışı [SQLite]

**SQLite'ta MVCC yoktur.** Sistem sütunları da yoktur:

```sql
SELECT xmin FROM sisme LIMIT 1;
```
```
Parse error near line 1: no such column: xmin
```

Eşzamanlılık **tek yazıcı** ile sağlanır ([M13a](M13a_transaction_acid_izolasyon.md) §4.3). Eski veri satır versiyonu olarak değil, **rollback journal / WAL'da sayfa imajı** olarak tutulur ve işlem bitince atılır. Sonuç: `UPDATE` gerçekten **yerinde** yapılır.

Ölçülen sonuç (§5 Örnek 17): 200.000 satırlı tabloda **5 kez tam güncelleme** → `page_count` **hiç değişmedi**.

SQLite'ta şişme **satır değil sayfa** düzeyindedir ve yalnız `DELETE`/`DROP` ile oluşur. `VACUUM` veritabanını baştan yazar ve **dosyayı gerçekten küçültür** — yani PostgreSQL'in `VACUUM`'una değil, **`VACUUM FULL`'üne** karşılık gelir. Bu, isim benzerliğinin yarattığı en pahalı yanılgıdır.

#### 4.4 MySQL Davranışı [MySQL]

InnoDB de MVCC kullanır ama **eski versiyonları tabloda tutmaz** — **undo log**'da tutar. Her satırın iki gizli sütunu vardır: `DB_TRX_ID` (son yazan işlem) ve `DB_ROLL_PTR` (undo kaydına işaretçi). Eski bir versiyon istendiğinde InnoDB satırı **geriye doğru yeniden kurar**.

> **Ölçüm sınırı:** `DB_TRX_ID` / `DB_ROLL_PTR` SQL'den okunamaz (PG'nin `xmin`'i gibi sorgulanabilir değildir). Bu yüzden MySQL tarafında **satır düzeyi** değil, **sistem düzeyi** göstergeler ölçüldü.

| Gösterge | Nerede | PG karşılığı |
|---|---|---|
| `trx_rseg_history_len` | `INNODB_METRICS` | `n_dead_tup` |
| undo tablespace boyutu | `INNODB_TABLESPACES` | tablo dosyası şişmesi |
| purge thread | arka plan | `VACUUM` / autovacuum |
| `INNODB_TRX` | `information_schema` | `pg_stat_activity.backend_xmin` |

**En keskin fark** (§5 Örnek 16'da ölçüldü): aynı deneyde PostgreSQL tablosu **19 → 116 MB** şişerken, MySQL tablosu **18.5 MB'ta sabit kaldı** — şişen yer **undo tablespace** oldu (32 → 64 MB).

Bu, "InnoDB şişmez" demek **değildir**. Aynı hastalık, farklı organ: PG'de tabloyu, MySQL'de undo'yu izlersin. İkisinde de sebep aynıdır — **uzun açık transaction**.

#### 4.5 Motor karşılaştırma tablosu

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 (InnoDB) |
|---|---|---|---|
| MVCC | ✅ | ❌ tek yazıcı | ✅ |
| Eski versiyon nerede | **tabloda** | journal/WAL sayfa imajı | **undo log** |
| Satır versiyonu sorgulanabilir mi | ✅ `xmin`/`xmax`/`ctid` | ❌ sütun yok | ❌ gizli sütun |
| `UPDATE` yerinde mi | ❌ yeni versiyon | ✅ yerinde | ❌ undo'ya kopya |
| Tablo şişer mi | ✅ **evet** | ❌ (yalnız DELETE) | ❌ undo şişer |
| Çöp toplayıcı | `VACUUM` / autovacuum | — | purge thread |
| Şişme göstergesi | `n_dead_tup`, `pgstattuple` | `freelist_count` | `trx_rseg_history_len` |
| `VACUUM` dosyayı küçültür mü | ❌ (`FULL` gerekir) | ✅ **evet** | — |
| Engelleyen oturum göstergesi | `backend_xmin` | — | `INNODB_TRX` |
| Wraparound riski | ✅ 32-bit xid | — | ❌ 48-bit trx id |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

**Tezgahlar** (hepsi izole `test_m13b`, `autovacuum_enabled=false` — ölçüm hijyeni, bkz. §7 T1):

| Tezgah | Boyut | Amaç |
|---|---|---|
| `satir` | 3 satır | `pageinspect` — her byte elle takip edilebilir |
| `buyuk` | 1.000.000 satır / 81 MB | visibility map, Index Only Scan |
| `sisme` | 200.000 satır / 19 MB | şişme ve `VACUUM` |
| `a100`/`b70`/`c70idx` | 200.000 satır ×3 | HOT update'in iki koşulu |

Hepsini kuran betik: `psql -d sql_egitim -f seed/tezgah/m13b.sql` (superuser + `postgresql-contrib`), sonra oturumda `SET search_path = test_m13b, egitim, public;`. Betiğin `satir` kısmı:

```sql
CREATE SCHEMA test_m13b;
CREATE EXTENSION pageinspect     SCHEMA test_m13b;
CREATE EXTENSION pg_visibility   SCHEMA test_m13b;
CREATE EXTENSION pgstattuple     SCHEMA test_m13b;
CREATE EXTENSION pg_freespacemap SCHEMA test_m13b;
CREATE EXTENSION pg_buffercache  SCHEMA test_m13b;

CREATE TABLE satir (
    id int PRIMARY KEY, sahip text NOT NULL, bakiye numeric(12,2) NOT NULL
) WITH (autovacuum_enabled = false, fillfactor = 100);
INSERT INTO satir VALUES (1,'Ali',1000.00),(2,'Ayse',500.00),(3,'Mehmet',0.00);
```

---

#### Örnek 1 — Gizli sütunlar: her satırın bir doğum kaydı var

```sql
SELECT ctid, xmin, xmax, id, sahip, bakiye FROM satir ORDER BY id;
```

**Çıktı:**
```
 ctid  | xmin | xmax | id | sahip  | bakiye  
-------+------+------+----+--------+---------
 (0,1) | 1919 |    0 |  1 | Ali    | 1000.00
 (0,2) | 1919 |    0 |  2 | Ayse   |  500.00
 (0,3) | 1919 |    0 |  3 | Mehmet |    0.00
(3 rows)
```

Üçü de `xmin=1919` — aynı `INSERT` işlemi yazdı. `xmax=0` — hiçbiri geçersizleştirilmemiş. `ctid` = `(sayfa 0, slot 1..3)`.

**Yorum:** `SELECT *` bu sütunları getirmez ama oradadırlar. Her satır, kendisini kimin yazdığını taşır — görünürlük kararının tüm girdisi satırın kendi içindedir.

---

#### Örnek 2 — `UPDATE` yerinde güncellemez: eski versiyon sayfada kalır

```sql
UPDATE satir SET bakiye = 900.00 WHERE id = 1;
SELECT ctid, xmin, xmax, id, sahip, bakiye FROM satir ORDER BY id;
```

**Çıktı:**
```
UPDATE 1
 ctid  | xmin | xmax | id | sahip  | bakiye 
-------+------+------+----+--------+--------
 (0,4) | 1921 |    0 |  1 | Ali    | 900.00
 (0,2) | 1919 |    0 |  2 | Ayse   | 500.00
 (0,3) | 1919 |    0 |  3 | Mehmet |   0.00
```

Ali'nin `ctid`'i `(0,1)` → **`(0,4)`** oldu, `xmin` 1919 → 1921. **Satır taşındı.** Peki eski `(0,1)` ne oldu? Normal `SELECT` onu göstermez — çünkü artık kimseye görünmüyor. Sayfayı doğrudan okuyalım:

```sql
SELECT lp, lp_off, lp_flags, t_xmin, t_xmax, t_ctid, t_infomask, t_infomask2
FROM heap_page_items(get_raw_page('test_m13b.satir', 0));
```

**Çıktı:**
```
 lp | lp_off | lp_flags | t_xmin | t_xmax | t_ctid | t_infomask | t_infomask2 
----+--------+----------+--------+--------+--------+------------+-------------
  1 |   8152 |        1 |   1919 |   1921 | (0,4)  |        258 |       16387
  2 |   8112 |        1 |   1919 |      0 | (0,2)  |       2306 |           3
  3 |   8072 |        1 |   1919 |      0 | (0,3)  |       2306 |           3
  4 |   8032 |        1 |   1921 |      0 | (0,4)  |      10242 |       32771
(4 rows)
```

**İşte [M13a](M13a_transaction_acid_izolasyon.md) §16'da söz verilen tablo — gerçek koşumdan:**

| slot | xmin | xmax | t_ctid | okunuşu |
|---|---|---|---|---|
| **1** | 1919 | **1921** | **(0,4)** | ESKİ — 1921 tarafından geçersizleştirildi, **ileriye zincirli** |
| **4** | **1921** | 0 | (0,4) | YENİ — kendini gösterir (zincir sonu) |

`t_infomask2` de konuşuyor: slot 1'de **16387** = `16384` (`HEAP_HOT_UPDATED`) + `3` (sütun sayısı); slot 4'te **32771** = `32768` (`HEAP_ONLY_TUPLE`) + `3`. Yani bu bir **HOT update**'ti (Örnek 6).

**Plan Yorumu:** Satır silinmedi, üzerine yazılmadı, taşınmadı — **kopyalandı ve eskisi işaretlendi.** [M13a](M13a_transaction_acid_izolasyon.md)'nın dört gözlemi (ROLLBACK'in bedava olması, RR'nin eski dünyayı görmesi, iki versiyonun bir arada olması) bu tek tablodan çıkar.

---

#### Örnek 3 — ★ Düz bir `SELECT` sayfayı YAZAR (hint bit)

Bu, modülün en sezgiye aykırı ölçümü. Temiz bir başlangıç kuralım: yeni satır ekle, `CHECKPOINT` ile sayfayı diske yaz (buffer temizlensin), ve **hiç okumadan** duruma bak.

```sql
INSERT INTO satir VALUES (4,'Zeynep',250.00);
CHECKPOINT;
-- buffer kirli mi?
SELECT b.relblocknumber, b.isdirty FROM pg_buffercache b
  JOIN pg_class c ON b.relfilenode = pg_relation_filenode(c.oid) WHERE c.relname='satir';
-- yeni tuple'in bitleri?
SELECT lp, t_xmin, t_infomask FROM heap_page_items(get_raw_page('test_m13b.satir',0)) WHERE lp=5;
```

**Çıktı — CHECKPOINT sonrası, henüz okunmadı:**
```
 relblocknumber | isdirty 
----------------+---------
              0 | f
 lp | t_xmin | t_infomask 
----+--------+------------
  5 |   1923 |       2050
```

`isdirty = f` (temiz), `t_infomask = 2050` = `2048` + `2` — **`HEAP_XMIN_COMMITTED` (256) biti YOK.**

Şimdi **yalnızca bir `SELECT`** çalıştıralım. Hiçbir yazma komutu yok:

```sql
SELECT count(*) FROM satir;
```

**Aynı iki sorgu tekrar:**
```
 relblocknumber | isdirty 
----------------+---------
              0 | t
 lp | t_xmin | t_infomask 
----+--------+------------
  5 |   1923 |       2306
```

**`isdirty` `f` → `t`. `t_infomask` `2050` → `2306` (fark tam `256` = `HEAP_XMIN_COMMITTED`).**

**Tekrarlanabilirlik — 3 bağımsız koşum** (her koşumda yeni satır + `CHECKPOINT`):
```
kosum id=8 : isdirty f / infomask 2050  --SELECT-->  isdirty t / infomask 2306
kosum id=9 : isdirty f / infomask 2050  --SELECT-->  isdirty t / infomask 2306
```

**Mekanizma:** Okuyucu, `xmin=1923`'ün commit edilip edilmediğini bilmiyordu; commit log'a (`pg_xact`) gitti, "commit" cevabını aldı ve bir daha o pahalı yolculuğu yapmamak için cevabı tuple'a **yazdı**. Bu bir önbellekleme yazımıdır — ilk okuyucu bedelini öder, sonrakiler bedava içer.

> **★ ÖLÇÜM TUZAĞI — zamanlama:** Hint bit yazımı `EXPLAIN (ANALYZE, BUFFERS)`'ın `dirtied=` sayacında **görünür**, ama yalnız **ilk** okumada. Commit'ten sonraki ilk okuma ile ikinci okuma:
> ```
> -- 1. okuma (CHECKPOINT sonrası, bitler henüz yazılmamış)
>  Seq Scan on satir (actual rows=4 loops=1)
>    Buffers: shared hit=1 dirtied=1
> -- 2. okuma (bitler artık tuple'da)
>  Seq Scan on satir (actual rows=4 loops=1)
>    Buffers: shared hit=1
> ```
> Bu modülün ilk taslağı `dirtied`'i ikinci okumada aradı, bulamadı ve "EXPLAIN göstermiyor" sonucuna vardı; yanlıştı (ölçüm PG 17.5 ile tekrarlandı: 5000 satırlık tabloda ilk okuma `shared hit=23 dirtied=23`, ikinci okuma `hit=23`). Ders: **salt-okunur bir sorguda `dirtied>0` görmek normaldir** (hint bit); **tekrar koşumda `dirtied=0` görmek ise "hiç yazmıyor" demek değildir** — iş ilk okuyucuya düştü.

---

#### Örnek 4 — Snapshot'ın gerçek yapısı

Boş bir sistemde:

```sql
SELECT pg_current_snapshot();
```
```
 pg_current_snapshot 
---------------------
 1928:1928:
```

`xmin=xmax=1928`, liste boş: devam eden hiçbir işlem yok.

**İlk denemem yanlıştı.** İki paralel oturum açıp anında ölçtüm, liste yine boş çıktı — çünkü ölçüm oturumu, arka plandaki `psql`'ler xid **almadan önce** koştu. `pg_stat_activity`'den doğrulayarak tekrarladım ([M13a](M13a_transaction_acid_izolasyon.md) T10: *önce deneyin kendisini sorgula*):

```
 pid  | backend_xid | backend_xmin | state  
------+-------------+--------------+--------
 3512 | 1932        | 1932         | active
 3514 | 1933        | 1932         | active
```
```
    snap    | xmin | xmax          devam_eden_xid 
------------+------+------         ----------------
 1932:1932: | 1932 | 1932          (0 rows)
```

İki açık işlem **doğrulandı** ama `xip` listesi hâlâ boş. **Bu bir hata değil, semantiğin kendisi:** 1932 ve 1933 **başlamış** ama `xmax`'a (1932) eşit/üstünde oldukları için **sınır tarafından** dışlanıyorlar (`xmax` "başlamamış" değil "tamamlanmamış" sınırıdır); listeye yazmaya gerek yok. `xip` yalnızca **`xmax`'tan küçük ama hâlâ devam eden** xid'leri taşır.

Listeyi doldurmak için araya **commit eden** bir işlem sokmak gerekir:

```
A: BEGIN; xid=1934 al; AÇIK KAL
C: BEGIN; xid=1935 al; COMMIT        ← xmax'i ileri iter
D: SELECT pg_current_snapshot();
```
```
    snapshot    | xmin | xmax        devam_eden 
----------------+------+------       ------------
 1934:1936:1934 | 1934 | 1936               1934
```

**`1934:1936:1934`** — üç parça da dolu: 1934'ten küçük her şey bitmiş; 1936 ve üstü başlamamış; **1934 arada ve devam ediyor** → D, A'nın yazdığı hiçbir şeyi göremez. 1935 (C) listede yok → **görünür**.

**Plan Yorumu:** [M13a](M13a_transaction_acid_izolasyon.md) §3.3'ün "kesit" metaforunun tam karşılığı budur. RR'de bu üçlü işlem boyunca **dondurulur**; RC'de her ifadede yeniden alınır.

---

#### Örnek 5 — Görünürlük kuralı iş başında

Örnek 2'nin sayfasında slot 1 (eski Ali) fiziksel olarak duruyor ama `SELECT` onu getirmiyor. Kural üzerinden:

```
slot 1: xmin=1919 (commit ✓), xmax=1921 (commit ✓, snapshot'ta görünür)
        → şart ③ ihlal  → GÖRÜNMEZ
slot 4: xmin=1921 (commit ✓, snapshot'ta görünür), xmax=0
        → üç şart da sağlanıyor → GÖRÜNÜR
```

Aynı sayfa, aynı anda, **iki farklı okuyucuya iki farklı cevap** verebilir: 1921'den önce başlamış bir RR oturumu için slot 4'ün `xmin`'i "henüz görünmez", slot 1'in `xmax`'ı "henüz görünmez" → o oturum **slot 1'i, yani 1000.00'ı** okur.

**Bu, [M13a](M13a_transaction_acid_izolasyon.md) §5 Örnek 4-5'in mekanizmasıdır.** Veri iki kez saklanmıyor; **tek sayfa, okuyucuya göre farklı yorumlanıyor.**

---

#### Örnek 6 — HOT update: iki koşul, iki kontrollü karşılaştırma

`UPDATE` her zaman index'e dokunmak zorunda mı? Hayır — yeni versiyon **aynı sayfaya** sığarsa ve **index'li hiçbir sütun değişmediyse** PostgreSQL index girdisi yazmaz (**H**eap **O**nly **T**uple). [M10a](M10a_btree_secim_stratejisi.md) §7 bunu ölçmüştü; sebebi burada.

İki değişkeni izole etmek için üç özdeş tablo (200.000 satır, `indexli` sütununda index):

| tablo | `fillfactor` | güncellenen sütun |
|---|---|---|
| `a100` | 100 | `indexsiz` |
| `b70` | 70 | `indexsiz` |
| `c70idx` | 70 | **`indexli`** |

```sql
SELECT relname, n_tup_upd, n_tup_hot_upd,
       round(100.0*n_tup_hot_upd/NULLIF(n_tup_upd,0),1) AS hot_yuzde,
       pg_size_pretty(pg_relation_size(relid)) AS tablo
FROM pg_stat_user_tables WHERE relname IN ('a100','b70','c70idx') ORDER BY relname;
```

**Çıktı:**
```
 relname | n_tup_upd | n_tup_hot_upd | hot_yuzde | tablo |  idx  
---------+-----------+---------------+-----------+-------+-------
 a100    |    200000 |             0 |       0.0 | 36 MB | 17 MB
 b70     |    200000 |         83876 |      41.9 | 40 MB | 17 MB
 c70idx  |    200000 |             0 |       0.0 | 40 MB | 17 MB
```

| karşılaştırma | değişen | sonuç |
|---|---|---|
| `a100` vs `b70` | yalnız `fillfactor` | 0% → **41.9%** — **sayfada boş yer şart** |
| `b70` vs `c70idx` | yalnız güncellenen sütun | 41.9% → **0%** — **index'li sütuna dokunmamak şart** |

**İki koşul da gerekli, hiçbiri tek başına yeterli değil.**

> **İnce nokta:** Koşul `fillfactor` **değil**, *sayfadaki boş yer*. Örnek 2'nin 3 satırlık tablosu da `fillfactor=100` ile kurulmuştu ve **yine de HOT** yaptı (`t_infomask2=16387`) — çünkü 3 küçük satır 8 kB sayfayı doldurmaz. `fillfactor` o boşluğu **garanti eden** ayardır, mekanizmanın kendisi değil. [M10a](M10a_btree_secim_stratejisi.md)'nın "`fillfactor=100` → 0 HOT" ölçümü **dolu sayfalarda** geçerlidir.

---

#### Örnek 7 — ★ Ölü satırlar ve `SELECT`'in ikinci gizli yazması

1.000.000 satırlık `buyuk` tablosunda satırların **%1'ini** güncelleyelim (`id % 100 = 0` → tabana eşit dağılmış 10.000 satır):

```sql
UPDATE buyuk SET tutar = tutar + 1 WHERE id % 100 = 0;   -- UPDATE 10000
SELECT n_live_tup, n_dead_tup FROM pg_stat_user_tables WHERE relname='buyuk';
SELECT dead_tuple_count, dead_tuple_percent, free_percent FROM pgstattuple('test_m13b.buyuk');
```

**Çıktı:**
```
 n_live_tup | n_dead_tup 
------------+------------
    1000000 |      10000

 table_len | tuple_count | tuple_percent | dead_tuple_count | dead_tuple_percent | free_percent 
-----------+-------------+---------------+------------------+--------------------+--------------
  85303296 |     1000000 |         93.74 |             4999 |               0.46 |         0.67
```

**İki sayı çelişiyor: sayaç 10.000 diyor, fiziksel gerçeklik 4.999.** Aradaki fark neredeyse tam yarısı — ve ben bu ölçümden önce tablonun **tam yarısını** (`id BETWEEN 1 AND 500000`) taramıştım.

**Hipotez:** taranan sayfalardaki ölü satırlar budandı. **Kesin test** — diğer yarıyı da tara ve tekrar ölç:

```sql
SELECT count(*) FROM buyuk WHERE id BETWEEN 500001 AND 1000000;   -- sadece OKUMA
SELECT dead_tuple_count, free_percent FROM pgstattuple('test_m13b.buyuk');
SELECT n_dead_tup FROM pg_stat_user_tables WHERE relname='buyuk';
```

**Çıktı:**
```
 dead_tuple_count | dead_tuple_percent | free_percent 
------------------+--------------------+--------------
                0 |                  0 |         1.14

 n_dead_tup 
------------
      10000
```

**Hipotez doğrulandı.** Düz bir `SELECT`, ölü tuple sayısını **4.999 → 0** indirdi ve boş alanı %0.67 → %1.14'e çıkardı. Buna **opportunistic pruning** denir: okunan sayfada kimsenin göremediği tuple varsa, o sayfa zaten elimizdeyken yeri boşaltılır. Ucuzdur çünkü **tek sayfayla sınırlıdır ve index'e dokunmaz.**

**Ve sayaç hâlâ 10.000 diyor.** İki dersi birden verir:

1. **Bir `SELECT`, `VACUUM`'un işinin bir kısmını yapar** (Örnek 3'ün hint bit'inden sonra okumanın ikinci yazma yolu).
2. **`n_dead_tup` fiziksel gerçeklik değil, bir sayaçtır** — ve **autovacuum kararını bu sayaçtan verir.** Yani autovacuum, fiziksel olarak temiz bir tabloyu "10.000 ölü satır var" diye vakumlayabilir. ([M10a](M10a_btree_secim_stratejisi.md) §5'in `pg_stat_user_indexes` asenkronluğu dersinin kardeşi.)

---

#### Örnek 8 — `VACUUM` gerçekte ne temizliyor?

Pruning ölü tuple'ları sıfırladıysa `VACUUM`'a iş kaldı mı? Koşturalım:

```sql
VACUUM (VERBOSE) test_m13b.buyuk;
```

**Çıktı (ilgili satırlar):**
```
INFO:  finished vacuuming "sql_egitim.test_m13b.buyuk": index scans: 1
pages: 0 removed, 10413 remain, 10413 scanned (100.00% of total)
tuples: 0 removed, 1000000 remain, 0 are dead but not yet removable
removable cutoff: 1939, which was 0 XIDs old when operation ended
index scan needed: 10000 pages from table (96.03% of total) had 10000 dead item identifiers removed
index "buyuk_pkey": pages: 2745 in total, 0 newly deleted, 0 currently deleted, 0 reusable
buffer usage: 33625 hits, 0 misses, 2 dirtied
WAL usage: 22837 records, 0 full page images, 1272964 bytes
```

Üç satır her şeyi anlatıyor:

- **`tuples: 0 removed`** — pruning haklıymış, kaldıracak tuple kalmamış.
- **`10000 dead item identifiers removed`** — ama **satır işaretçileri** (line pointer) duruyordu. Pruning tuple'ın *gövdesini* boşaltır, *işaretçisini* silemez — çünkü o işaretçiye **index'ten gelen girdiler** vardır.
- **`index scan needed`** — işaretçiyi silmek için önce **index'i taramak** zorunda kaldı (2745 sayfa).

**İş bölümü:**

| | pruning | `VACUUM` |
|---|---|---|
| kapsam | **tek sayfa** | **tüm tablo + tüm index'ler** |
| tetikleyici | sayfa okunduğunda | zamanlanmış / autovacuum |
| index'e dokunur mu | **hayır** | **evet** (pahalı kısım) |
| işaretçi siler mi | hayır | **evet** |

**Line pointer (satır işaretçisi) dört durumda olabilir** — `heap_page_items()`'taki `lp_flags` sütunu: `0` = `LP_UNUSED` (boş, yeniden kullanılabilir), `1` = `LP_NORMAL` (bir tuple'ı gösterir), `2` = `LP_REDIRECT` (tuple yok; aynı sayfadaki **başka bir işaretçiye** yönlendirir), `3` = `LP_DEAD` (tuple silindi, işaretçi index'ler temizlenene kadar tutuluyor).

Pruning'in işaretçi silemeyişi tam olarak buradan gelir: index'ler satırı `(sayfa, lp)` adresiyle gösterir. Pruning index'e dokunmadığı için o adresi boşaltamaz:
- **HOT olmayan** ölü tuple'ın verisi atılır, işaretçisi `LP_DEAD` olarak kalır; index girdisini `VACUUM` temizledikten sonra `LP_UNUSED` olur.
- **HOT zincirinin başı** (index'in gösterdiği slot) ölünce, işaretçi `LP_REDIRECT`'e çevrilir ve zincirin hâlâ canlı olan üyesini gösterir. Böylece index hiç güncellenmeden doğru sürüme ulaşır; zincirin aradaki ölü üyeleri (index'te girdisi olmayan heap-only tuple'lar) ise doğrudan `LP_UNUSED` yapılabilir.

Örnek 2'deki HOT güncellemeden sonra sayfa pruning görürse slot 1'in `lp_flags = 2`, `lp_off` değerinin ise yönlendirilen slot numarası (`4`) olduğunu görürsün.

**Ve en önemli satır:** `pages: 0 removed, 10413 remain`. **`VACUUM` dosyayı küçültmedi.** Örnek 12'de bunun sonuçlarını göreceğiz.

---

#### Örnek 9 — ★ Visibility map: [M10a](M10a_btree_secim_stratejisi.md) ve [M12](M12_window_functions.md)'nin ödenmemiş borcu

[M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5 ve [M12](M12_window_functions.md) §5 Örnek 10, `Heap Fetches`in `1000000` → `0` düşmesini **ölçtü** ama mekanizmasını açıklamadı. Mekanizma **visibility map**'tir: her tablo sayfası için 2 bit — `all_visible` (bu sayfadaki her satır herkese görünür) ve `all_frozen`.

Index Only Scan, index'te bulduğu her satır için **normalde heap'e gitmek zorundadır** (görünürlük bilgisi index'te yoktur). Tek kaçış yolu: sayfanın `all_visible` biti yanıyorsa heap'e hiç gitmez.

**Temiz durum** (`VACUUM` sonrası):

```sql
SELECT * FROM pg_visibility_map_summary('test_m13b.buyuk');
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT count(*) FROM buyuk WHERE id BETWEEN 1 AND 500000;
```
```
 all_visible | all_frozen 
-------------+------------
       10310 |          0

   ->  Index Only Scan using buyuk_pkey on buyuk (actual rows=500000 loops=1)
         Heap Fetches: 0
         Buffers: shared hit=1370
```

**Şimdi satırların yalnızca %1'ini güncelleyelim** ve aynı sorguyu tekrar koşalım:

```sql
UPDATE buyuk SET tutar = tutar + 1 WHERE id % 100 = 0;   -- UPDATE 10000
```
```
 all_visible | all_frozen 
-------------+------------
         310 |          0

   ->  Index Only Scan using buyuk_pkey on buyuk (actual rows=500000 loops=1)
         Heap Fetches: 489965
         Buffers: shared hit=16318
```

| | temiz | %1 `UPDATE` sonrası | oran |
|---|---|---|---|
| `all_visible` sayfa | 10310 | **310** | %97'si düştü |
| `Heap Fetches` | 0 | **489.965** | — |
| `Buffers` | 1370 | **16318** | **11.9×** |

**★ %1 satır güncellemek, Index Only Scan'in %98'ini yok etti.**

**Sebep — bu, [M10a](M10a_btree_secim_stratejisi.md)'nın altın kuralının MVCC'deki karşılığıdır:** VM biti **satır başına değil, SAYFA başına**dır. Tabana eşit dağılmış 10.000 satır, 10.310 sayfanın neredeyse hepsine dokunur. [M10a](M10a_btree_secim_stratejisi.md) §5 şöyle demişti: *"satır yüzdesi ≠ sayfa yüzdesi."* Burada aynı kural, aynı sertlikte, farklı bir mekanizmada tekrar ediyor.

`VACUUM` sonrası her şey geri geliyor:
```
 all_visible | all_frozen        Heap Fetches: 0
-------------+------------        Buffers: shared hit=1370
       10413 |          0
```

**Süre boyutu — 3 koşum** ([M12](M12_window_functions.md) kuralı: yapısal iddia tek koşumla yazılır, **süre asla**):

```
R1 KIRLI: Heap Fetches: 489964  Execution Time: 72.683 ms
R1 TEMIZ: Heap Fetches: 1       Execution Time: 43.355 ms
R2 KIRLI: Heap Fetches: 489965  Execution Time: 78.424 ms
R2 TEMIZ: Heap Fetches: 0       Execution Time: 43.655 ms
R3 KIRLI: Heap Fetches: 489927  Execution Time: 72.822 ms
R3 TEMIZ: Heap Fetches: 37      Execution Time: 42.980 ms
```

| durum | `Heap Fetches` bandı | süre bandı |
|---|---|---|
| kirli VM | 489.927 – 489.965 | **72.7 – 78.4 ms** |
| temiz VM | 0 – 37 | **43.0 – 43.7 ms** |

Bantlar **örtüşmüyor** → süre iddiası meşru: ~**1.7×**. (Temiz durumda `Heap Fetches` her zaman tam 0 değil — `VACUUM`'un bitiminden sonra dokunulan birkaç sayfa kalabiliyor; dürüst aralık **0–37**.)

---

#### Örnek 10 — ★★ Tek bir açık transaction tabloyu 6 kat şişirdi

[M13a](M13a_transaction_acid_izolasyon.md) §7 T6 ve §9.4'ün borcu. Tezgah: `sisme`, 200.000 satır, **19 MB**.

Bir oturum `REPEATABLE READ` ile snapshot alıp **açık kalıyor** (klasik "raporlama ekranı açık unutuldu"). Gerçekten snapshot tuttuğu doğrulandı:

```sql
SELECT pid, state, backend_xmin, now()-xact_start AS acik_suredir
FROM pg_stat_activity WHERE backend_xmin IS NOT NULL AND pid <> pg_backend_pid();
```
```
 pid  | state  | backend_xmin |  acik_suredir   
------+--------+--------------+-----------------
 3967 | active | 1944         | 00:00:00.024943
```

Şimdi 5 tur: her turda **tüm tabloyu güncelle**, sonra **`VACUUM` koştur**.

```
tur | sayfa | boyut  | VACUUM raporu
 0  |  2470 |  19 MB | (başlangıç)
 1  |  4939 |  39 MB | tuples: 0 removed, 400000 remain, 200000 are dead but not yet removable
 2  |  7408 |  58 MB | tuples: 0 removed, 600000 remain, 400000 are dead but not yet removable
 3  |  9877 |  77 MB | tuples: 0 removed, 800000 remain, 600000 are dead but not yet removable
 4  | 12346 |  96 MB | tuples: 0 removed, 1000000 remain, 800000 are dead but not yet removable
 5  | 14815 | 116 MB | tuples: 0 removed, 1200000 remain, 1000000 are dead but not yet removable
```

**19 MB → 116 MB (6.1×). Satır sayısı hiç artmadı. `VACUUM` beş kez koştu ve beş kez `0 removed` dedi.**

Büyüme **birebir doğrusal**: her tur tam +2469 sayfa, yani tablonun orijinal boyutu kadar. Mantıklı — her tur 200.000 yeni versiyon yazıyor ve **hiçbiri silinemiyor**.

**Neden silinemiyor?** `VACUUM` bir tuple'ı ancak **hiçbir canlı snapshot onu göremiyorken** kaldırabilir. `backend_xmin = 1944` olan oturum, 1944'ten sonraki her `xmax`'ı "henüz görünmüyor" sayar — yani o eski versiyonlar **hâlâ birilerine lazım olabilir.** `VACUUM` bunu bilir ve dokunmaz. Rapordaki `not yet removable` ifadesi tam olarak bunu söyler.

---

#### Örnek 11 — Aynı `VACUUM`, tek fark engelleyen oturumun kapanması

Üretimdeki müdahale:

```sql
SELECT pg_terminate_backend(pid) FROM pg_stat_activity
WHERE backend_xmin IS NOT NULL AND pid <> pg_backend_pid();
```

Sonra **kelimesi kelimesine aynı** `VACUUM`:

```
tuples: 1000000 removed, 200000 remain, 0 are dead but not yet removable
index scan needed: 12346 pages from table (83.33% of total) had 1000000 dead item identifiers removed
pages: 0 removed, 14815 remain
```

**`0 removed` → `1000000 removed`.** Komut aynı, tablo aynı, veri aynı. Değişen tek şey: **açık bir oturum yok.**

```sql
SELECT pg_size_pretty(pg_relation_size('test_m13b.sisme')) AS boyut,
       free_percent, dead_tuple_count FROM pgstattuple('test_m13b.sisme');
```
```
 sayfa | boyut  | free_percent | dead_tuple_count 
-------+--------+--------------+------------------
 14815 | 116 MB |        83.14 |                0
```

**Ölü satır 0, ama dosya hâlâ 116 MB ve %83'ü boş.** `VACUUM` alanı **PostgreSQL'in yeniden kullanımına** açtı; işletim sistemine **iade etmedi.**

**Bu iyi bir haber sayılır:** tablo aynı iş yükünü artık büyümeden karşılar. Kötü haber: yedekler, `pg_dump` süresi, sıralı taramalar ve buffer pool hâlâ 116 MB'ı taşır.

---

#### Örnek 12 — `VACUUM FULL` ve gerçek bedeli

```sql
VACUUM FULL test_m13b.sisme;
```
```
 sayfa | boyut | free_percent 
-------+-------+--------------
  2470 | 19 MB |         0.82
```

**116 MB → 19 MB**, tam olarak başlangıçtaki 2470 sayfa. Çünkü `VACUUM FULL` temizlemez — **tabloyu sıfırdan yeni bir dosyaya yazar.**

**Bedeli ölçüldü.** 242 MB'a şişirilmiş `buyuk` üzerinde `VACUUM FULL` koşarken kilit tablosuna bakıldı:

```sql
SELECT mode, granted FROM pg_locks l JOIN pg_class c ON l.relation=c.oid WHERE c.relname='buyuk';
```
```
VACUUM FULL'un aldigi kilit: AccessExclusiveLock|true
```

O kilidin ne anlama geldiği ayrıca, **deterministik** olarak kanıtlandı (yarış koşulu ölçümü güvenilmez olduğu için kilit elle alındı):

```
A: BEGIN; LOCK TABLE test_m13b.buyuk IN ACCESS EXCLUSIVE MODE; ...   (granted doğrulandı)
B: SET lock_timeout='3s'; SELECT count(*) FROM test_m13b.buyuk;
```
```
ERROR:  canceling statement due to lock timeout
```

**`ACCESS EXCLUSIVE` altında düz bir `SELECT` bile geçemez.** İki ölçülmüş olgu birleşince sonuç kesindir: **`VACUUM FULL` süresince tablo tamamen erişilemezdir.** [M09](M09_veri_butunlugu.md) §9.3'te `ALTER TABLE ... ADD CONSTRAINT` için öğrendiğimiz kilit, aynı kilit.

> [!info]- Deney günlüğü (açmak için tıkla)
> **İlk denemem başarısız oldu ve bunu kayda geçiyorum:** 81 MB'lık tabloda `VACUUM FULL` 1 saniyeden kısa sürdü, `SELECT` engellenmeden geçti ve ölçüm "engelleme yok" gibi göründü. Tablo 242 MB'a şişirilip tekrarlandı. **[M13a](M13a_transaction_acid_izolasyon.md) T10'un aynısı: deney mekanizmayı sınamıyordu.**

**Karar tablosu:**

| | `VACUUM` | `VACUUM FULL` |
|---|---|---|
| kilit | `SHARE UPDATE EXCLUSIVE` | **`ACCESS EXCLUSIVE`** |
| okuma/yazma engellenir mi | **hayır** | **evet, ikisi de** |
| dosya küçülür mü | ❌ | ✅ |
| ek disk ister mi | hayır | **evet, tablo kadar** |
| index'leri yeniden kurar mı | hayır | evet |
| üretimde | **rutin** | **bakım penceresi** |

Üretimde `VACUUM FULL` yerine `pg_repack` (kilit almadan yeniden yazar) tercih edilir — §10.3.

---

#### Örnek 13 — `FREEZE`: `xmin` silinmez, bit yakılır

```sql
SELECT relname, relfrozenxid, age(relfrozenxid) FROM pg_class WHERE relname='satir';
```
```
 relname | relfrozenxid | yas 
---------+--------------+-----
 satir   | 1919         |  37
```

`VACUUM FREEZE` öncesi/sonrası sayfa:

**Önce:**
```
 lp | t_xmin | t_xmax | t_infomask 
----+--------+--------+------------
  1 |   1919 |   1921 |       1282
  2 |   1919 |      0 |       2306
  3 |   1919 |      0 |       2306
  4 |   1921 |      0 |      10498
```

```sql
VACUUM FREEZE test_m13b.satir;
SELECT lp, t_xmin, t_xmax, t_infomask, (t_infomask & 768) = 768 AS xmin_frozen_biti
FROM heap_page_items(get_raw_page('test_m13b.satir',0));
```

**Sonra:**
```
 lp | t_xmin | t_xmax | t_infomask | xmin_frozen_biti 
----+--------+--------+------------+------------------
  1 |        |        |            | 
  2 |   1919 |      0 |       2818 | t
  3 |   1919 |      0 |       2818 | t
  4 |   1921 |      0 |      11010 | t
  5 |   1923 |      0 |       2818 | t
  6 |   1924 |      0 |       2818 | t
```

Üç gözlem:

1. **Slot 1 boşaldı** — Örnek 2'nin ölü eski versiyonu nihayet kaldırıldı.
2. **`t_infomask` `2306` → `2818`** (fark tam `512` = `HEAP_XMIN_INVALID`). `256` zaten yanıyordu; ikisi birlikte `768` = **`HEAP_XMIN_FROZEN`**.
3. **★ `t_xmin` DEĞİŞMEDİ** — hâlâ 1919, 1921, 1923. Dondurma xid'i silmez; "**bu xid'e bakma, bu satır herkese görünür**" diyen bir bit yakar.

```sql
SELECT relname, relfrozenxid, age(relfrozenxid) FROM pg_class WHERE relname='satir';
```
```
 relname | relfrozenxid | yas 
---------+--------------+-----
 satir   | 1956         |   0
```

Yaş **37 → 0**. Ve visibility map'in ikinci biti nihayet doldu:
```
 all_visible | all_frozen 
-------------+------------
           1 |          1
```

---

#### Örnek 14 — Wraparound: sayaç gerçekten ilerliyor mu?

xid 32 bittir → **~4.2 milyar** değer, ama görünürlük "yarısı geçmiş / yarısı gelecek" olarak yorumlandığı için kullanılabilir mesafe **~2.1 milyar**dır. Bu sayaç dolarsa geçmiş gelecek gibi görünür ve veritabanı veri kaybetmemek için **yazmayı reddeder**.

Sayacın gerçekten işlem başına ilerlediğini ölçelim — tam 1000 xid tüket:

```sql
SELECT age(relfrozenxid) FROM pg_class WHERE relname='satir';   -- 0
DO $$ BEGIN FOR i IN 1..1000 LOOP PERFORM pg_current_xact_id(); COMMIT; END LOOP; END $$;
SELECT age(relfrozenxid) FROM pg_class WHERE relname='satir';   -- 1000
```
```
0
1000
```

**Tam 1000.** Doğrusal, deterministik, kaçış yok.

**Bu ortamdaki eşikler:**
```sql
SELECT name, setting FROM pg_settings WHERE name LIKE '%freeze%' OR name='vacuum_failsafe_age';
```
```
 autovacuum_freeze_max_age | 200000000
 vacuum_failsafe_age       | 1600000000
 vacuum_freeze_min_age     |  50000000
 vacuum_freeze_table_age   | 150000000
```

| yaş | ne olur |
|---|---|
| 50.000.000 | `VACUUM` bu yaştan büyük tuple'ları dondurmaya başlar |
| 150.000.000 | `VACUUM` sayfaları atlamayı bırakır, **tam tarama** yapar |
| **200.000.000** | **autovacuum zorla devreye girer** — `autovacuum_enabled=false` olsa bile |
| 1.600.000.000 | **failsafe:** `VACUUM` maliyet gecikmesini kapatır, index temizliği gibi zorunlu olmayan adımları atlar ve yalnız dondurmaya odaklanır — durmaz, **hızlanır** |
| ~2.100.000.000 | **veritabanı yazmayı reddeder** |

Veritabanının şu anki durumu:
```
  datname   | datfrozenxid | yas  
------------+--------------+------
 sql_egitim | 730          | 1226
```

**⚠️ ÖLÇÜLMEDİ VE İDDİA EDİLMİYOR:** Bir ders ortamında 200 milyon xid tüketmek pratik değildir; **wraparound'un kendisi gözlemlenmedi.** Ölçülen: sayacın işlem başına birebir arttığı (0→1000), `FREEZE`'in yaşı sıfırladığı (37→0) ve eşiklerin gerçek değerleri. Tablodaki "ne olur" sütunu PostgreSQL belgelerinden alınmıştır (§15), ölçümden değil.

**Pratik teşhis** — üretimde haftalık koşturulacak sorgu:
```sql
SELECT datname, age(datfrozenxid) AS yas,
       round(100.0*age(datfrozenxid)/2100000000, 2) AS tuketilen_yuzde
FROM pg_database ORDER BY 2 DESC;
```

---

#### Örnek 15 — ACID'in `D`'si: WAL ([M13a](M13a_transaction_acid_izolasyon.md)'nın devrettiği borç)

[M13a](M13a_transaction_acid_izolasyon.md) §3.1 dayanıklılığı "WAL — [M13b](M13b_mvcc_icten_disa.md)" diyerek devretti. Kural basit: **değişiklik önce log'a yazılır, sonra veri sayfasına.** `COMMIT` dönmesi = WAL kaydının diske **fsync** edilmesi. Çökme sonrası PG WAL'ı tekrar oynatır.

**Yazma büyütmesi ölçüldü** — 19 MB'lık `sisme` tablosunun tamamı bir kez güncellendi (güncelleme sonrası tablo, eski ve yeni sürümlerle **39 MB**):

```sql
SELECT pg_current_wal_lsn();     -- önce
UPDATE sisme SET deger = deger + 1;
SELECT pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), '<önceki lsn>'));
```
```
 uretilen_wal | tablo_boyutu 
--------------+--------------
 76 MB        | 39 MB
```

**Üretilen WAL (76 MB), tablonun kendisinden (39 MB) büyük.** Sebep: yeni satır versiyonları **artı** checkpoint sonrası ilk dokunuşta yazılan tam sayfa imajları (`full_page_writes`). Disk planlaması yaparken tablo boyutuna bakmak yetmez.

İfade başına WAL `EXPLAIN` ile de ölçülebilir (`WAL` seçeneği **[M11](M11_query_planner_explain.md)'in** konusudur, burada yalnız kullanılıyor). Aşağıdaki çıktı tüm tablo için değildir: 3013 kayıt, yaklaşık 3000 satırı güncelleyen küçük bir `UPDATE`e işaret eder (çıkarım; sorgu metni kayıtlı değil), kayıt başına ~89 bayt:
```
 Update on sisme (actual rows=0 loops=1)
   WAL: records=3013 bytes=268734
```

**`synchronous_commit` — dayanıklılığı gecikmeyle takas eden ayar.** 3000 ayrı `COMMIT`, 3 koşum:

```
R1  3000 commit —  on: 1.12s   off: 0.03s
R2  3000 commit —  on: 1.15s   off: 0.03s
R3  3000 commit —  on: 1.09s   off: 0.03s
```

| ayar | süre bandı | bedeli |
|---|---|---|
| `on` (varsayılan) | **1.09 – 1.15 s** | commit başına fsync |
| `off` | **0.03 s** | çökmede **son ~3×`wal_writer_delay`** commit kaybedilebilir |

Bantlar örtüşmüyor; fark ~**36×**. **Ama `off` veri bozulmasına yol açmaz** — atomiklik ve tutarlılık korunur, yalnız *en son* commit'ler kaybolabilir. Bu yüzden telemetri/log tablolarında meşru bir tercihtir; ödeme kaydında değildir. Ayar **oturum düzeyinde** değiştirilebilir: kritik yazmalarda `on`, toplu yüklemede `off`.

---

#### Örnek 16 — [MySQL] Aynı deney, şişen yer farklı

Örnek 10'un **birebir eşi** MySQL'de: 200.000 satır (18.5 MB), uzun açık `START TRANSACTION WITH CONSISTENT SNAPSHOT`, 5 tur tam güncelleme.

```sql
SELECT trx_id, trx_state FROM information_schema.INNODB_TRX;   -- açık işlem doğrulandı
```

```
tur | tablo_mb | history_list | undo_mb
 0  |   18.5   |       2      |  32.0
 1  |   18.5   |       8      |  48.0
 2  |   18.5   |      11      |  48.0
 3  |   18.5   |      14      |  64.0
 4  |   18.5   |      17      |  64.0
 5  |   18.5   |      20      |  64.0
```

**Tablo 18.5 MB'ta çakılı kaldı.** PostgreSQL aynı deneyde 19 → 116 MB gitmişti.

| | PostgreSQL | MySQL/InnoDB |
|---|---|---|
| tablo | 19 → **116 MB** (6.1×) | 18.5 → **18.5 MB** (sabit) |
| şişen yer | **tablo dosyası** | **undo tablespace** 32 → 64 MB |
| gösterge | `not yet removable: 1000000` | `history_list: 2 → 20` |

**Açık işlem öldürülünce** purge devreye girdi:
```
kontrol  1: acik_trx=0 history_list=22
...
kontrol 14: acik_trx=0 history_list=0
```

**history list 23 → 0**, ama **~26 saniye sonra**. Purge bir arka plan işidir; PG'nin `VACUUM`'u gibi anında değildir. Undo tablespace dosyası ise **64 MB'ta kaldı** — tıpkı PG'nin `VACUUM` sonrası dosyayı küçültmemesi gibi.

**Sonuç:** "InnoDB şişmez" **yanlış bir rahatlama**. Aynı hata (uzun açık transaction), aynı sonuç (disk büyür, temizlik durur), farklı yer. Yanlış yere bakan bir DBA sorunu hiç bulamaz. Derin karşılaştırma **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)**'ye aittir.

---

#### Örnek 17 — [SQLite] MVCC yoksa şişme de yok

```sql
SELECT xmin FROM sisme LIMIT 1;
```
```
Parse error near line 1: no such column: xmin
```

200.000 satır, **5 kez tam güncelleme**:

```
tur | page_count | freelist | dosya_MB
 0  |    2102    |    0     |    9
 1  |    2102    |    0     |    9
 ...
 5  |    2102    |    0     |    9
```

**Sayfa sayısı hiç değişmedi.** Tek yazıcı modelinde eski versiyon tutmaya gerek yok → `UPDATE` gerçekten yerinde.

Peki `DELETE`? Satırların yarısı silindi:
```
page_count=2102 freelist=0 dosya=9MB
```

**Dosya yine küçülmedi ve `freelist` bile 0.** Sebep ince: `id % 2 = 0` silindiği için **her sayfada satır kaldı** — hiçbir sayfa tamamen boşalmadı, dolayısıyla hiçbir sayfa serbest listeye düşmedi. Boşluk **sayfa içi parçalanma** olarak duruyor. (PG'nin `free_percent`'inin SQLite'taki karşılığı.)

```sql
VACUUM;
```
```
page_count=1053 freelist=0 dosya=5MB
```

**2102 → 1053 sayfa, 9 → 5 MB.**

> **★ İSİM TUZAĞI:** SQLite'ın `VACUUM`'u veritabanını baştan yazar ve **dosyayı küçültür** — yani PostgreSQL'in `VACUUM`'una değil, **`VACUUM FULL`'üne** karşılık gelir. PG'de gecelik rutin olan komut, SQLite'ta tüm veritabanını yeniden yazan bir bakım işlemidir. Aynı kelime, iki motorda iki farklı ağırlık.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

Kendi ortamında şunu koştur ve çıktıyı yorumla:

```sql
SELECT datname, age(datfrozenxid) AS yas,
       round(100.0*age(datfrozenxid)/2100000000, 4) AS tuketilen_yuzde
FROM pg_database ORDER BY 2 DESC;

SELECT relname, n_live_tup, n_dead_tup,
       round(100.0*n_dead_tup/NULLIF(n_live_tup+n_dead_tup,0),1) AS olu_yuzde,
       last_vacuum, last_autovacuum
FROM pg_stat_user_tables WHERE n_dead_tup > 0 ORDER BY n_dead_tup DESC LIMIT 10;

SELECT pid, state, backend_xmin, now()-xact_start AS acik_suredir, left(query,60)
FROM pg_stat_activity WHERE backend_xmin IS NOT NULL AND pid <> pg_backend_pid()
ORDER BY xact_start;
```

**Gerçek çıktı (bu ortam, modül sonu):**
```
  datname   |  yas  | tuketilen_yuzde 
------------+-------+-----------------
 sql_egitim | 20252 |          0.0010

 relname | n_live_tup | n_dead_tup | olu_yuzde |          last_vacuum          | last_autovacuum 
---------+------------+------------+-----------+-------------------------------+-----------------
 buyuk   |    1009659 |    2000000 |      66.5 | 2026-07-27 22:52:57.218351+03 | 
 sisme   |     200000 |     201000 |      50.1 | 2026-07-27 22:54:11.859957+03 | 
 c70idx  |     200000 |     200000 |      50.0 | 2026-07-27 22:59:14.654518+03 | 
 b70     |     200000 |     200000 |      50.0 | 2026-07-27 22:59:14.317992+03 | 
 a100    |     200000 |     200000 |      50.0 | 2026-07-27 22:59:14.004564+03 | 

 pid | state | backend_xmin | acik_suredir | left 
-----+-------+--------------+--------------+------
(0 rows)
```

**Üç gözlem:**

1. **Yaş 20252** — 2.1 milyarın %0.001'i. Wraparound bu ortamda uzak bir tehdit. (Örnek 14'te aynı sorgu **1226** dönmüştü; aradaki fark bu modülde tükettiğim xid'lerdir — sayaç gerçekten ilerliyor.)
2. **`last_autovacuum` sütunu tamamen boş** — çünkü bu modülün tüm tezgahları `autovacuum_enabled=false` ile kuruldu (§7 T1). Kendi ortamında bu sütun dolu olmalı; **boşsa** ya tablo yeni ya da autovacuum yetişemiyor.
3. **Üçüncü sorgu boş** — engelleyen açık snapshot yok. **Boş dönmüyorsa** ve `acik_suredir` dakikalar mertebesindeyse Örnek 10'un vakasını yaşıyorsun demektir; §10.1'in birinci dalına gir.

#### SV2 — Modifiye Et & Hipotez Kur

Örnek 9'u tekrarla, **ama önce tahmin yaz.** `id % 100 = 0` yerine `id <= 10000` kullan (yine 10.000 satır ama **bitişik**).

**Tahmin et:** `all_visible` sayfa sayısı kaça düşer? `Heap Fetches` ne olur?

Sonra koştur ve karşılaştır. İki ölçüm arasındaki farkı **[M10a](M10a_btree_secim_stratejisi.md) §5'in "satır yüzdesi ≠ sayfa yüzdesi"** kuralıyla açıkla. Aynı satır sayısı neden çok farklı sonuç veriyor?

#### SV3 — Sıfırdan Yaz

Aşağıdakileri **tek sorguda** üreten bir teşhis view'ı yaz:

- şişme oranı en yüksek 10 tablo (`pgstattuple` **kullanmadan** — o tam tarama yapar, üretimde pahalıdır; `pg_stat_user_tables` tahminiyle yetin)
- her biri için son `VACUUM`/autovacuum zamanı
- `age(relfrozenxid)` ve `autovacuum_freeze_max_age`'e kalan mesafe
- tabloya özel `autovacuum_enabled` ayarı (`reloptions`)

**Doğrulama ölçütü:** view'ı `test_m13b.sisme` şişikken koştur; tablo ilk sırada çıkmalı. Sonra `VACUUM FULL` sonrası tekrar koştur; listeden düşmeli.

**İpucu:** `pg_class.reloptions`, `pg_stat_user_tables`, `pg_settings`.

#### SV4 — Üretim Senaryosu **(ZORUNLU)**

> **Bu bölüm tamamlanmadan modül bitmiş sayılmaz.**

Elinde şu belirtiler var:

```
- siparis tablosu 3 haftada 40 GB'tan 190 GB'a çıktı
- satır sayısı aynı dönemde %4 arttı
- gecelik VACUUM her gece koşuyor, hata vermiyor
- Index Only Scan kullanan rapor sorguları 8 kat yavaşladı
- disk %91 dolu; bakım penceresi ayda bir, 2 saat
```

Şunları üret:

1. **Teşhis sırası** — hangi sorguyu hangi sırayla koşturursun? Her adımda hangi cevap seni hangi dala götürür? (§3.1'in üç sebebi: engelleyen snapshot / autovacuum yetişemiyor / iş yükü HOT'a uygun değil)
2. **Kök sebep hipotezin** ve onu **çürütecek** ölçüm — hipotezi doğrulayan değil, yanlışlayabilecek olanı yaz.
3. **Müdahale planı** — kesintiye izin var mı? `VACUUM FULL` mü `pg_repack` mi? Ek disk yeter mi? (Örnek 12: `VACUUM FULL` tablo kadar **ek** disk ister — %91 dolu diskte 190 GB'lık tablo için bu **imkânsız**. Bunu planında göster.)
4. **Tekrarı önleme** — `idle_in_transaction_session_timeout`, tabloya özel autovacuum ayarları, `fillfactor`, izleme alarmı. Her birine **sayı** ver ve gerekçelendir.

**Savunma ölçütü:** Her kararın yanında onu doğrulayan bir sorgu veya ölçüm olmalı. "`VACUUM FULL` yaparım" yetersiz; "disk müsait değil, bu yüzden `pg_repack`" gerekli.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — ★ Şişme deneyini autovacuum açıkken yapmak

Autovacuum varsayılan `naptime=60` ile arka planda dolaşır. Ölçümünün ortasında devreye girip ölü satırları temizler ve **"şişme oluşmadı"** sonucuna varırsın.
**Doğrusu:** tezgah tablosunu `WITH (autovacuum_enabled = false)` ile kur, her adımda `n_dead_tup`'ı ayrıca doğrula. Bu modülün tüm tezgahları böyle kuruldu.
**Not:** `autovacuum_enabled=false` **wraparound'u durdurmaz** — yaş `autovacuum_freeze_max_age`'i geçince autovacuum yine gelir (Örnek 14). Bu bir güvenlik ağıdır, bug değil.

#### T2 — ★ `SELECT`'in `dirtied` sayacını yanlış yorumlamak

**Kanıt:** Örnek 3 — commit'ten sonraki **ilk** okuma `dirtied=1` gösterdi ve `pg_buffercache.isdirty` `f` → `t` oldu; **ikinci** okuma `dirtied` göstermedi.
**İki yönlü tuzak:** (a) salt-okunur sorguda `dirtied>0` görüp "bu SELECT neden yazıyor, bug var" sanmak — hint bit yazımıdır, normaldir; (b) aynı sorguyu tekrar koşup `dirtied=0` görünce "bu iş yükü hiç yazmıyor" sanmak — yazma ilk okuyucuya düşmüştür.
**Doğrusu:** toplu yüklemeden sonraki ilk okumaların yazma I/O'su ürettiğini bil; ölçerken soğuk/sıcak koşumu ayır, toplam yazmayı `pg_stat_io` (PG 16+) / `pg_stat_bgwriter` ile doğrula.

#### T3 — ★ `n_dead_tup`'ı fiziksel gerçeklik sanmak

**Kanıt:** Örnek 7 — `n_dead_tup = 10000` iken `pgstattuple` **0** ölü tuple gördü; aradaki farkı düz bir `SELECT`'in pruning'i kapatmıştı.
**Sonuç:** `n_dead_tup` bir **sayaçtır** ve autovacuum kararını **bu sayaçtan** verir. Fiziksel gerçeklik için `pgstattuple` gerekir — ama o **tam tarama** yapar, üretimde büyük tabloda dikkatli kullan (`pgstattuple_approx` daha ucuzdur).

#### T4 — `ctid`'i kalıcı satır kimliği sanmak

`ctid` fiziksel adrestir. `UPDATE` değiştirir (Örnek 2: `(0,1)`→`(0,4)`), `VACUUM FULL` **tüm tablonunkini** değiştirir (Örnek 12). Uygulama kodunda satır kimliği olarak kullanmak, ilk bakımda sessizce yanlış satırı günceller.
**Doğrusu:** kalıcı kimlik için primary key. `ctid` yalnız teşhiste ve aynı transaction içinde.

#### T5 — `VACUUM`'un diski boşaltmasını beklemek

**Kanıt:** Örnek 11 — 1.000.000 ölü satır temizlendi, `free_percent` %83'e çıktı, dosya **116 MB'ta kaldı**.
**Doğrusu:** `VACUUM` alanı *PostgreSQL'in* yeniden kullanımına açar. Diski geri almak `VACUUM FULL` (kilit! Örnek 12) veya `pg_repack` ister. Disk alarmı için `pg_relation_size`, temizlik sağlığı için `n_dead_tup` — **ikisi farklı metrik**.

#### T6 — SQLite'ın `VACUUM`'unu PG'nin `VACUUM`'u sanmak

**Kanıt:** Örnek 17 — SQLite `VACUUM` dosyayı 9 → 5 MB küçülttü; PG `VACUUM` hiç küçültmedi.
**Kural:** SQLite `VACUUM` ≈ PostgreSQL `VACUUM FULL`. Aynı ismi taşıyan iki komut, iki farklı ağırlık sınıfı.

#### T7 — "InnoDB şişmez" diye rahatlamak [MySQL]

**Kanıt:** Örnek 16 — tablo 18.5 MB'ta sabit kaldı ama undo tablespace 32 → 64 MB, history list 2 → 20.
**Kural:** Aynı hata, farklı organ. MySQL'de `trx_rseg_history_len` ve `INNODB_TRX`'i izle; PG'de `n_dead_tup` ve `backend_xmin`'i.

#### T8 — Uzun açık transaction'ı yalnız kilit sorunu sanmak

[M13a](M13a_transaction_acid_izolasyon.md) §7 T6 kilit tarafını verdi. **Asıl pahalı taraf budur:** Örnek 10'da tek bir açık oturum tabloyu **6.1×** şişirdi ve 5 `VACUUM` koşumunu tamamen etkisiz kıldı — hiç kilit çakışması olmadan.
**Savunma:** `idle_in_transaction_session_timeout` (varsayılan **`0` = sınırsız**), ve `backend_xmin` üzerinde alarm.

#### T9 — Sayfa okumadan HOT beklemek

**Kanıt:** Örnek 6 — `fillfactor=100` → **0 HOT**; `fillfactor=70` → %41.9; ama index'li sütun güncellenirse `fillfactor=70` bile **0 HOT**.
**Kural:** İki koşul birden gerekir. Sık güncellenen sütunu index'lemeden önce HOT kaybını hesapla; `fillfactor` düşürmek tabloyu büyütür (36 → 40 MB) ama şişmeyi yavaşlatır — **ölçülmüş bir takas**.

#### T10 — `pageinspect`'i üretim veritabanına `public` şemasına kurmak

`pageinspect` ham sayfa okur ve **superuser** ister; yanlış elde bilgi sızıntısı aracıdır (§8).
**Doğrusu:** ayrı şemaya kur, `search_path`'e koyma, gerektiğinde kur–kullan–kaldır. Bu modülde beş uzantının hepsi `test_m13b` şemasına kuruldu.

#### T11 — Eşzamanlı deneyde zamanlama penceresini doğrulamamak

**Bu modülde iki kez yaşandı.** (1) Örnek 4'te snapshot ölçümü arka plan oturumları xid almadan önce koştu; `pg_stat_activity`'den doğrulanarak tekrarlandı. (2) Örnek 12'de `VACUUM FULL` 1 sn'den kısa sürdüğü için engelleme hiç gözlenmedi; tablo 242 MB'a şişirilip tekrarlandı.
**Kural ([M13a](M13a_transaction_acid_izolasyon.md) T10'un tekrarı):** deney beklenen olguyu göstermiyorsa **önce deneyi sorgula.** Her eşzamanlı ölçümden önce karşı tarafın gerçekten o durumda olduğunu **ayrı bir sorguyla doğrula**.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 Silinen veri silinmez — `DELETE` bir imhâ değil, bir işaretlemedir

`DELETE FROM kullanicilar WHERE id = 42;` çalıştıktan sonra o satırın tüm sütunları — e-posta, şifre hash'i, adres — **sayfada olduğu gibi durur**. Yalnız `xmax` yazılmıştır. `VACUUM` gelene kadar `pageinspect` ile okunabilir; `VACUUM`'dan sonra bile alan yeniden kullanılana dek disk imajında kalabilir.

**Sonuç — KVKK/GDPR "silme hakkı" için `DELETE` tek başına yetmez:**

| İhtiyaç | Yeterli mi | Gereken |
|---|---|---|
| mantıksal silme | `DELETE` | — |
| ölü satırın temizlenmesi | ❌ | `VACUUM` (veya autovacuum) |
| diskten gerçekten gitmesi | ❌ | `VACUUM FULL` / `pg_repack` |
| yedeklerden gitmesi | ❌ | yedek rotasyon politikası |
| WAL'dan gitmesi | ❌ | WAL saklama süresi (Örnek 15) |

Hassas veride doğru desen: **silmeden önce üzerine yaz** (`UPDATE ... SET eposta = NULL, ad = 'silinmis'`), *sonra* `DELETE`. Bu bile eski versiyonu bırakır ama en azından tek bir `VACUUM` tüm izleri temizler.

#### 8.2 `pageinspect` bir okuma yetkisi atlatma aracıdır

`heap_page_items()` **satır düzeyi güvenlik (RLS), sütun izinleri ve görünürlük kurallarının hepsini atlar** — sayfayı ham okur. RLS ile korunan bir tabloda `SELECT` yetkisi olmayan satırlar bile ham sayfada görünür.

Bu yüzden `pageinspect` superuser ister ve **üretimde kalıcı kurulmamalıdır**. `GRANT EXECUTE` ile normal kullanıcıya açmak, RLS politikanı tek hamlede geçersiz kılar. (RLS **[M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)**'nın konusu; buradaki uyarı o modülün ön şartıdır.)

#### 8.3 Şişme bir DoS vektörüdür

Örnek 10 saldırgan gözüyle şöyle okunur: **tek bir açık transaction**, hiçbir kilit almadan, hiçbir yetki gerektirmeden, sıradan bir `BEGIN ISOLATION LEVEL REPEATABLE READ; SELECT 1;` ile veritabanının **tüm** temizliğini durdurur. (Varsayılan `READ COMMITTED`'de `BEGIN; SELECT 1;` yetmez: ifade bitince snapshot bırakılır, `backend_xmin` boşalır. Ama işlem bir kez **yazarsa** xid alır ve o xid de temizliği tutar; açık kalan bir imleç de snapshot tutar.) Yazma trafiği devam ettiği sürece disk dolar.

Maliyeti saldırgan için sıfır, savunması ucuz:
```sql
ALTER SYSTEM SET idle_in_transaction_session_timeout = '5min';
ALTER SYSTEM SET transaction_timeout = '30min';   -- PG 17+
```
Ve izleme:
```sql
SELECT max(extract(epoch from now()-xact_start)) AS en_uzun_islem_sn
FROM pg_stat_activity WHERE backend_xmin IS NOT NULL;
```
**Bu metriğe alarm koymamak, disk dolduğunda öğrenmek demektir.**

---

### 9. PERFORMANS BOYUTU

#### 9.1 Ölçüm disiplini notu

Bu modülün **süre** iddiaları yalnız iki yerde var (Örnek 9 ve 15) ve her ikisi de **3 koşumluk, örtüşmeyen bant** olarak verildi. Diğer tüm iddialar **yapısaldır** (sayfa sayısı, `Heap Fetches`, `all_visible`, infomask biti, `removed` sayısı) — [M12](M12_window_functions.md) denetiminden gelen kural gereği.

#### 9.2 MVCC'nin okuma tarafındaki bedeli

| Kaynak | Ölçülen etki | Örnek |
|---|---|---|
| Ölü satırlar taranır | tablo 6.1× → tarama 6.1× veri okur | Ör. 10 |
| VM biti düşünce IOS çöker | buffer **1370 → 16318** (11.9×), süre 43 → 73-78 ms | Ör. 9 |
| Hint bit'siz ilk okuma | commit log erişimi + sayfa kirlenmesi | Ör. 3 |
| `ctid` zinciri takibi | HOT zincirinde ek slot okuma | Ör. 2 |

**En pahalısı ikincisi ve en sinsi olanı da o:** sorgu değişmedi, index değişmedi, veri değişmedi — yalnız `VACUUM` gecikti.

#### 9.3 Yazma tarafındaki bedel

| Kaynak | Ölçülen | Örnek |
|---|---|---|
| Her `UPDATE` yeni versiyon yazar | 19 MB tablo → +19 MB/tur | Ör. 10 |
| Index'li sütun güncellemesi | HOT %41.9 → **%0** | Ör. 6 |
| WAL yazma büyütmesi | 39 MB tablo → **76 MB WAL** | Ör. 15 |
| `COMMIT` başına fsync | 3000 commit: 0.03 s → **1.09-1.15 s** | Ör. 15 |

#### 9.4 Autovacuum ayarı — varsayılan neden yetmez

Autovacuum bir tabloyu şu formülle seçer:

```
esik = autovacuum_vacuum_threshold + autovacuum_vacuum_scale_factor × satir_sayisi
     = 50                          + 0.2                            × satir_sayisi
```

**%20 varsayılanı büyük tablolarda felakettir:**

| satır | eşik (%20) | pratik anlamı |
|---|---|---|
| 10.000 | 2.050 | makul |
| 1.000.000 | 200.050 | 200 bin ölü satır birikmeden temizlik yok |
| 100.000.000 | 20.000.050 | **20 milyon ölü satır** — tablo çoktan şişmiş |

**Doğru yaklaşım — tabloya özel ayar:**
```sql
ALTER TABLE siparis SET (
    autovacuum_vacuum_scale_factor = 0.02,   -- %20 yerine %2
    autovacuum_vacuum_threshold    = 1000,
    autovacuum_vacuum_cost_delay   = 0       -- gecikmesiz (PG 12+ varsayılanı zaten 2 ms)
);
```

Sık güncellenen büyük tablolarda `scale_factor`'ı **0.01–0.05** bandına çekmek standart üretim pratiğidir. Küçük tablolarda varsayılan zaten yeterlidir.

**Ama önce Örnek 10'u hatırla:** engelleyen bir snapshot varsa **hiçbir autovacuum ayarı işe yaramaz.** Ayar yapmadan önce `backend_xmin`'e bak.

#### 9.5 `fillfactor` takası — ölçülmüş

| tablo | `fillfactor` | boyut | HOT oranı |
|---|---|---|---|
| `a100` | 100 | **36 MB** | **%0** |
| `b70` | 70 | **40 MB** | **%41.9** |

**%11 daha büyük tablo karşılığında %41.9 HOT.** HOT update index'e dokunmadığı için hem yazmayı hem index şişmesini azaltır. Sık güncellenen tablolarda kârlı; salt-okunur veya append-only tabloda **saf kayıp** ([M10a](M10a_btree_secim_stratejisi.md)'nın ölçtüğü durum).

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Şişme teşhis sırası — üç dallı karar ağacı

```
1) ENGELLEYEN SNAPSHOT VAR MI?          ← ÖNCE BUNA BAK
   SELECT pid, state, backend_xmin, now()-xact_start
   FROM pg_stat_activity WHERE backend_xmin IS NOT NULL ORDER BY xact_start;
   ├─ VAR  → müdahale: oturumu kapat + idle_in_transaction_session_timeout
   │         (Örnek 10-11: ayar değişikliği BOŞUNA, önce bunu çöz)
   └─ YOK  → 2'ye git

2) AUTOVACUUM YETİŞEMİYOR MU?
   SELECT relname, n_dead_tup, last_autovacuum FROM pg_stat_user_tables ...
   ├─ last_autovacuum eski / n_dead_tup büyük
   │   → müdahale: tabloya özel scale_factor (§9.4)
   └─ autovacuum düzenli koşuyor → 3'e git

3) İŞ YÜKÜ HOT'A UYGUN DEĞİL Mİ?
   SELECT relname, n_tup_upd, n_tup_hot_upd FROM pg_stat_user_tables ...
   ├─ hot_upd ≈ 0 → sık güncellenen sütun index'li mi? fillfactor 100 mü?
   │   → müdahale: gereksiz index'i kaldır VEYA fillfactor düşür (§9.5)
   └─ hepsi normal → şişme değil, gerçek veri büyümesi
```

**Sıra önemlidir.** [M13a](M13a_transaction_acid_izolasyon.md)'nın "kötü eşzamanlılık davranışının üç sebebi" kalıbının bakım karşılığı: üç sebebin **müdahalesi farklıdır** ve yanlış dala girmek zaman kaybettirir.

#### 10.2 Kesintisiz index bakımı

Şişme yalnız tabloda değil index'te de olur. Index'i yeniden kurmanın kesintisiz yolu:

```sql
REINDEX INDEX CONCURRENTLY siparis_musteri_idx;   -- PG 12+
```
`CONCURRENTLY` `SHARE UPDATE EXCLUSIVE` alır — okuma **ve** yazma devam eder. Bedeli: iki kat süre, geçici çift disk, ve başarısız olursa `INVALID` index bırakır ([M10a](M10a_btree_secim_stratejisi.md) §5'te aynı desen `CREATE INDEX CONCURRENTLY` için ölçülmüştü):

```sql
SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid;   -- temizlenecekler
```

#### 10.3 Tablo şişmesini kesintisiz gidermek — `pg_repack`

Örnek 12 `VACUUM FULL`'ün tabloyu tamamen kilitlediğini gösterdi. Üretimde kabul edilebilir olmadığı durumlarda `pg_repack` uzantısı tabloyu **trigger + geçici kopya** ile yeniden yazar; yalnız başlangıç ve bitişte kısa kilit alır.

**⚠️ Bu ortamda `pg_repack` kurulu değildir ve ölçülmemiştir** — belgelenen davranış üstündür (§15), ölçüm değil. `VACUUM FULL`'ün kilidi ve boyut etkisi ise **ölçüldü** (Örnek 12).

| yöntem | kilit | ek disk | ölçüldü mü |
|---|---|---|---|
| `VACUUM` | `SHARE UPDATE EXCLUSIVE` | yok | ✅ Ör. 8, 11 |
| `VACUUM FULL` | **`ACCESS EXCLUSIVE`** | tablo kadar | ✅ Ör. 12 |
| `pg_repack` | kısa, başta/sonda | tablo kadar | ❌ kurulu değil |

#### 10.4 İzleme paneli — dört metrik

Üretimde MVCC sağlığı için alarm konulacak minimum küme:

```sql
-- 1) en uzun açık transaction (saniye) — ALARM: > 300
SELECT coalesce(max(extract(epoch from now()-xact_start)),0)
FROM pg_stat_activity WHERE backend_xmin IS NOT NULL;

-- 2) en yüksek ölü satır oranı — ALARM: > 0.20
SELECT coalesce(max(n_dead_tup::float/NULLIF(n_live_tup+n_dead_tup,0)),0)
FROM pg_stat_user_tables;

-- 3) wraparound mesafesi — ALARM: > 0.50
SELECT max(age(datfrozenxid))::float/2100000000 FROM pg_database;

-- 4) autovacuum'suz geçen en uzun süre (saat) — ALARM: > 24
SELECT max(extract(epoch from now()-coalesce(last_autovacuum,last_vacuum)))/3600
FROM pg_stat_user_tables WHERE n_live_tup > 100000;
```

Dördü de bu modülde ölçülen olguların doğrudan göstergesidir: (1) Örnek 10, (2) Örnek 7, (3) Örnek 14, (4) §9.4.

---

### 11. MİNİ PROJE — "Şişme Adli Tıbbı"

**Görev:** Bir tabloyu bilerek şişir, kök sebebi **ölçümle** tespit et, gider, ve giderdiğini kanıtla.

**Kurulum** (izole şema — `egitim`'e dokunma):
```sql
CREATE SCHEMA test_mini;
CREATE TABLE test_mini.olay (
    id serial PRIMARY KEY, kullanici_id int NOT NULL,
    durum text NOT NULL, guncelleme timestamptz DEFAULT now()
) WITH (autovacuum_enabled = false);
CREATE INDEX ON test_mini.olay(durum);
INSERT INTO test_mini.olay(kullanici_id, durum)
SELECT g % 5000, 'beklemede' FROM generate_series(1,300000) g;
VACUUM ANALYZE test_mini.olay;      -- AYRI çağrıda! (§7)
```

**Adımlar:**

1. **Taban çizgisi al** — boyut, `n_dead_tup`, `all_visible`, `n_tup_hot_upd`, bir Index Only Scan'in `Heap Fetches`i.
2. **Şişir** — `durum` sütununu 5 tur güncelle (index'li sütun! Örnek 6'yı hatırla). Her turdan sonra boyutu kaydet.
3. **Teşhis et** — §10.1'in üç dalını sırayla koştur. Hangi dal tetikleniyor? **Cevabını ölçümle destekle.**
4. **İkinci sebebi ekle** — ayrı bir oturumda uzun bir transaction aç, 5 tur daha güncelle + her turda `VACUUM`. Şimdi hangi dal tetikleniyor? Birinci teşhisin değişti mi?
5. **Gider** — engelleyen oturumu kapat, `VACUUM`, sonuçları ölç. Dosya küçüldü mü? (Beklenen: **hayır** — Örnek 11.)
6. **Diski geri al** — `VACUUM FULL`, öncesi/sonrası boyut.
7. **Tekrarı önle** — `fillfactor` ve autovacuum ayarlarını değiştirip 2. adımı **tekrarla**, ve şişme hızının düştüğünü **ölç**.

**Teslim ölçütleri — hepsi zorunlu:**

- [ ] Her adımda **gerçek çıktı** var (uydurma sayı yok)
- [ ] Adım 3 ve 4'te teşhis **farklı** çıkıyor ve fark açıklanmış
- [ ] Adım 5'te dosyanın küçülmediği gösterilmiş ve **neden** açıklanmış
- [ ] Adım 7'de şişme hızı **öncesi/sonrası sayıyla** karşılaştırılmış
- [ ] Süre iddiası varsa **≥3 koşumluk bant** olarak verilmiş
- [ ] `DROP SCHEMA test_mini CASCADE;` ile temizlenmiş

**Tuzak uyarısı:** Adım 2'de `durum` **index'li** bir sütundur → HOT olmaz → şişme hızlı olur. Adım 7'de yalnız `fillfactor` düşürmek yetmez; index'li sütunu güncellediğin sürece HOT çalışmaz (Örnek 6, `c70idx`). Gerçek çözüm iş yükünü veya index'i sorgulamaktır. **Bunu fark etmek görevin bir parçasıdır.**

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M13b](../cevaplar/M13b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Bir tablonun `pg_relation_size`'ı 50 GB. `pgstattuple` `dead_tuple_percent = 0.1` diyor, `free_percent = 78`. Tabloda 1 milyar satır var ve `n_dead_tup = 0`. **Ne oldu, ne yapmalısın?**
*(İpucu: ölü satır yok ama alan boş. Örnek 11'i hatırla.)*

**S2.** Aşağıdaki iki sorgudan hangisi diske daha çok yazar? Gerekçelendir, sonra `pg_buffercache` ile **ölç**.
```sql
-- A
SELECT count(*) FROM buyuk;                          -- ilk kez, VACUUM'dan hemen sonra
-- B
SELECT count(*) FROM buyuk;                          -- hemen ardından ikinci kez
```

**S3.** Bir geliştirici diyor ki: *"Index Only Scan kullanıyoruz ama `Heap Fetches` 2 milyon. Index bozuk olmalı, `REINDEX` atalım."* **Hatasını bul, doğru teşhisi ve doğru komutu yaz.**

**S4.** `VACUUM (VERBOSE)` çıktısında şu satır var:
```
tuples: 0 removed, 8000000 remain, 3500000 are dead but not yet removable
removable cutoff: 91827364, which was 45231 XIDs old when operation ended
```
**Üç şey söyle:** (a) sorun ne, (b) hangi sorguyla doğrularsın, (c) müdahalen ne.

**S5.** `fillfactor = 70` yaptın ama `n_tup_hot_upd` hâlâ 0. Tablo yeterince boş, sayfada yer var. **Sebebi nedir ve nasıl doğrularsın?**

**S6.** [Motor farkı] MySQL'de aynı iş yükü altında tablo boyutu hiç artmıyor. Bir DBA *"InnoDB daha iyi tasarlanmış, şişme yok"* diyor. **Ölçümle çürüt** — hangi metriğe bakmalı?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| `xmin`/`xmax`/`ctid`'i okuyup bir satırın iki versiyonunu sayfada gösterebilirim | ☐ Evet ☐ Hayır | Ör. 2'yi kendi tablomda tekrarladım |
| Görünürlük kuralının üç şartını bir tuple üzerinde uygulayabilirim | ☐ Evet ☐ Hayır | Ör. 5 |
| Bir `SELECT`'in sayfayı neden ve nasıl kirlettiğini açıklayıp ölçebilirim | ☐ Evet ☐ Hayır | Ör. 3, `isdirty` f→t |
| `pg_current_snapshot()` çıktısının üç parçasını yorumlayabilirim | ☐ Evet ☐ Hayır | Ör. 4 |
| HOT update'in iki koşulunu ayrı ayrı kanıtlayabilirim | ☐ Evet ☐ Hayır | Ör. 6, üç tablo |
| `n_dead_tup` ile `pgstattuple` farkını açıklayabilirim | ☐ Evet ☐ Hayır | Ör. 7 |
| `Heap Fetches` yükselmesini visibility map ile açıklayabilirim | ☐ Evet ☐ Hayır | Ör. 9 |
| Şişmenin kök sebebini üç daldan doğru olanına yönlendirebilirim | ☐ Evet ☐ Hayır | §10.1 + SV4 |
| `VACUUM` ile `VACUUM FULL` arasında gerekçeli seçim yapabilirim | ☐ Evet ☐ Hayır | Ör. 12 kilit kanıtı |
| Wraparound mesafesini ölçüp alarm eşiği koyabilirim | ☐ Evet ☐ Hayır | Ör. 14, §10.4 |
| WAL yazma büyütmesini ölçüp disk planlayabilirim | ☐ Evet ☐ Hayır | Ör. 15 |
| PG/MySQL/SQLite'ta şişmenin nerede oluştuğunu ayırt edebilirim | ☐ Evet ☐ Hayır | Ör. 16, 17 |
| **SV4'ü tamamladım ve her kararı bir ölçümle savundum** | ☐ Evet ☐ Hayır | **ZORUNLU** |

---

### 14. ÖZET KART

```
M13b — MVCC İÇTEN DIŞA
──────────────────────────────────────────────────────────────
Temel Kavram     : PostgreSQL bir satırı HİÇ YERİNDE GÜNCELLEMEZ.
                   Diğer her şey bunun sonucudur.

Anahtar Sözdizimi:
  SELECT ctid, xmin, xmax, * FROM t;              -- gizli sütunlar
  SELECT * FROM heap_page_items(get_raw_page('t',0));
  SELECT * FROM pg_visibility_map_summary('t');   -- all_visible/all_frozen
  SELECT * FROM pgstattuple('t');                 -- GERÇEK ölü satır
  SELECT pid, backend_xmin, now()-xact_start FROM pg_stat_activity
    WHERE backend_xmin IS NOT NULL;               -- ★ ÖNCE BUNA BAK
  VACUUM (VERBOSE) t;   VACUUM FULL t;   VACUUM FREEZE t;

Görünürlük       : xmin commit ✓ VE snapshot'ta görünür ✓
                   VE (xmax yok VEYA görünmez)
Snapshot         : xmin:xmax:xip  →  1934:1936:1934

Altın Kural      : Şişme teşhisinde ÖNCE backend_xmin'e bak.
                   Engelleyen açık snapshot varsa hiçbir
                   autovacuum ayarı işe yaramaz.

Tuzak            : VACUUM diski BOŞALTMAZ (116 MB → 116 MB, %83 boş).
                   Diski geri almak VACUUM FULL ister — ve o
                   ACCESS EXCLUSIVE alır (düz SELECT bile geçemez).

Ölçülen          : 1 açık transaction → tablo 19 → 116 MB (6.1×),
                     5 VACUUM koşumu, 5 kez "0 removed"
                   Aynı VACUUM, oturum kapanınca → 1.000.000 removed
                   %1 satır UPDATE → all_visible %97 düştü,
                     Heap Fetches 0 → 489.965, buffer 11.9×
                   Düz SELECT → isdirty f→t, infomask 2050→2306
                   Düz SELECT → ölü tuple 4999 → 0 (pruning)
                   fillfactor 100/70 → HOT %0 / %41.9
                   index'li sütun güncellemesi → HOT %0 (ff=70 olsa bile)
                   FREEZE → infomask 2306→2818, t_xmin KORUNUR, yaş 37→0
                   WAL: 39 MB tablo → 76 MB WAL
                   synchronous_commit on/off → 1.09-1.15 s / 0.03 s

Motor Farkı      : PG   → eski versiyon TABLODA, tablo şişer
                   MySQL→ eski versiyon UNDO'da, tablo SABİT (18.5 MB),
                          undo şişer (32→64 MB), history_list 2→20
                   SQLite→ MVCC YOK (xmin sütunu yok), 5 tam UPDATE
                          sonrası page_count DEĞİŞMEDİ;
                          VACUUM dosyayı KÜÇÜLTÜR (≈ PG'nin VACUUM FULL'ü)
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL — Concurrency Control / MVCC:** https://www.postgresql.org/docs/17/mvcc-intro.html *(bu modülün birincil kaynağı)*
- **PostgreSQL — System Columns:** https://www.postgresql.org/docs/17/ddl-system-columns.html *(`xmin`/`xmax`/`ctid`/`cmin`/`cmax`)*
- **PostgreSQL — Routine Vacuuming:** https://www.postgresql.org/docs/17/routine-vacuuming.html *(§25.1; ölü satır, autovacuum formülü, **wraparound ve eşikler** — Örnek 14'ün tablosunun kaynağı)*
- **PostgreSQL — `VACUUM`:** https://www.postgresql.org/docs/17/sql-vacuum.html · **`pg_repack`:** https://reorg.github.io/pg_repack/ *(§10.3 — bu ortamda kurulu değil)*
- **PostgreSQL — `pageinspect`:** https://www.postgresql.org/docs/17/pageinspect.html · **`pg_visibility`:** https://www.postgresql.org/docs/17/pgvisibility.html · **`pgstattuple`:** https://www.postgresql.org/docs/17/pgstattuple.html
- **PostgreSQL — Heap-Only Tuples (kaynak ağacı):** https://git.postgresql.org/gitweb/?p=postgresql.git;a=blob;f=src/backend/access/heap/README.HOT *(HOT'un iki koşulunun otoritatif tanımı — Örnek 6)*
- **PostgreSQL — WAL / Reliability:** https://www.postgresql.org/docs/17/wal-intro.html · https://www.postgresql.org/docs/17/runtime-config-wal.html *(`synchronous_commit`, `full_page_writes` — Örnek 15)*
- **PostgreSQL — Storage Page Layout:** https://www.postgresql.org/docs/17/storage-page-layout.html *(`t_infomask` bit tanımları; `htup_details.h` ile birlikte okunmalı)*
- **MySQL — InnoDB Multi-Versioning:** https://dev.mysql.com/doc/refman/8.4/en/innodb-multi-versioning.html *(`DB_TRX_ID`/`DB_ROLL_PTR`, undo log)*
- **MySQL — InnoDB Purge Configuration:** https://dev.mysql.com/doc/refman/8.4/en/innodb-purge-configuration.html *(history list, purge thread — Örnek 16)*
- **SQLite — How SQLite Implements Atomic Commit:** https://www.sqlite.org/atomiccommit.html · **`VACUUM`:** https://www.sqlite.org/lang_vacuum.html
- **Hironobu Suzuki, "The Internals of PostgreSQL" — Bölüm 5 (Concurrency Control) ve 6 (VACUUM):** https://www.interdb.jp/pg/ *(diyagramlı; bu modüldeki sayfa yapısı görsellerinin karşılığı)*

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde eşzamanlılığın **mekanizmasını** açtın. [M13a](M13a_transaction_acid_izolasyon.md)'nın altı borcu kapandı:

| [M13a](M13a_transaction_acid_izolasyon.md)'nın sorusu | Bu modüldeki cevabı |
|---|---|
| `ROLLBACK` sonrası eski değer nereden geldi? | Ör. 2 — hiç gitmemişti, slot 1'de duruyordu |
| Eski satırları kim tutuyor, ne zaman siliniyor? | Ör. 5, 8, 10 — snapshot tutuyor, `VACUUM` siliyor |
| İki versiyon nasıl bir arada var oldu? | Ör. 2 — `ctid` zinciri, `(0,1)` → `(0,4)` |
| Uzun transaction *nasıl* şişiriyor? | Ör. 10 — 19 → 116 MB, `not yet removable` |
| `Heap Fetches: 1000000 → 0` neden? | Ör. 9 — visibility map `all_visible` biti |
| ACID'in `D`'si nerede? | Ör. 15 — WAL, `synchronous_commit` |

Ama bu modül boyunca bir konu bilerek kenarda tutuldu. Örnek 12'de `VACUUM FULL`'ün `ACCESS EXCLUSIVE` aldığını ölçtük ve düz bir `SELECT`'in bile `lock timeout` yediğini gördük. Örnek 11'de bir oturumu `pg_terminate_backend` ile öldürdük. [M13a](M13a_transaction_acid_izolasyon.md) §5 Örnek 8'de `FOR UPDATE` bekleyen bir oturum vardı, §7 T8'de "çok satır kilitlerken `ORDER BY id` dayat" dedik ve sebebini [M14](M14_kilitler_deadlock.md)'e bıraktık.

**Bunların hepsi tek bir soruya bakıyor: iki işlem aynı kaynağı istediğinde tam olarak ne oluyor?**

**[M14](M14_kilitler_deadlock.md) — Concurrency + Kilitler + Deadlock** şunları birleştirir:
- **Kilit modları ve çatışma matrisi** — `ACCESS SHARE`'den `ACCESS EXCLUSIVE`'e sekiz mod; hangisi hangisiyle çakışır. [M09](M09_veri_butunlugu.md) §9.3'ün `ADD CONSTRAINT` kilidi, [M10a](M10a_btree_secim_stratejisi.md) §5'in `CREATE INDEX` `ShareLock`'u ve bu modülün `VACUUM FULL`'ü **aynı matriste** buluşur.
- **Satır kilitleri** — [M13a](M13a_transaction_acid_izolasyon.md)'nın `FOR UPDATE`/`FOR SHARE`/`SKIP LOCKED`'ı mekanizmasıyla: kilit bilgisi aslında `xmax` alanında ve `t_infomask`'ın `HEAP_XMAX_LOCK_ONLY` bitinde taşınır. Yani **bu modülün tuple header'ı [M14](M14_kilitler_deadlock.md)'ün de zeminidir**.
- **Deadlock** — iki işlem, iki kaynak, ters sıra; `40P01`, `deadlock_timeout`, ve [M13a](M13a_transaction_acid_izolasyon.md) §7 T8'in `ORDER BY id` kuralının kanıtı.
- **Kilit bekleme teşhisi** — `pg_locks`, `pg_blocking_pids()`, `wait_event_type` — Örnek 12'de yalnız bir ucunu kullandığımız araçlar.

Ve bu modülün **süre** boyutunu bilerek [M14](M14_kilitler_deadlock.md)'e bıraktığı bir alan var: kilit **bekleme** süreleri. Burada her şey yapısaldı (kaç sayfa, kaç fetch, hangi bit); orada zaman ölçeceğiz.

Sıradaki: **[M14](M14_kilitler_deadlock.md) — Concurrency + Kilitler + Deadlock**. Ön koşulu [M13a](M13a_transaction_acid_izolasyon.md) ve bu modüldür.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)

### ➡️ Sıradaki Modüller
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](CMP02_izolasyon_mvcc_farklari.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- [MVCC](../kavramlar/MVCC.md)
- [xmin](../kavramlar/xmin_xmax.md)
- [xmax](../kavramlar/xmin_xmax.md)
- `ctid`
- [snapshot](../kavramlar/Snapshot.md)
- `hint-bit`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
