---
id: M10a
title: "İndeksleme — B-tree ve Seçim Stratejisi"
subtitle: "Seq/Bitmap/Index/Index Only Scan, HOT update, Bloat"
phase: "Faz-2 Çekirdek"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - index
  - b-tree
  - bitmap-scan
  - index-only-scan
  - covering-index
  - fillfactor
  - hot-update
  - bloat
prereqs: ["[[M09_veri_butunlugu|M09]]", "[[M09b_upsert_merge_json|M09b]]"]
next: ["[[M10b_ozel_index_tipleri|M10b]]"]
kavramlar: ["B-tree", "Seq Scan", "Bitmap Index Scan", "Index Scan", "Index Only Scan", "visibility map", "INCLUDE", "kısmi-index"]
ozet: "Tez: satır%≠sayfa%. %10 satır → %99.5 sayfa dokunuldu. Seçicilik eşiği %38-40 (folklorun %5-10'unun çok üstünde)."
type: modül
---

# MODÜL [M10a](M10a_btree_secim_stratejisi.md): İNDEKSLEME — B-TREE VE SEÇİM STRATEJİSİ
## Faz: Çekirdek | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~5 saat

---

### META
- **Bağımlılık:** [M09](M09_veri_butunlugu.md) (Veri Bütünlüğü); [M09b](M09b_upsert_merge_json.md) önerilir (jsonb, GIN örneklerine zemin)
- **Sonraki:** [M10b](M10b_ozel_index_tipleri.md) (Özel Index Tipleri — Hash/GIN/GiST/BRIN/pg_trgm)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m10a.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: superuser, postgresql-contrib eklentileri.
- **Anahtar kavramlar:** B-tree yapısı (root/internal/leaf, fanout, yükseklik), seçicilik (selectivity), kardinalite, `Seq Scan` / `Bitmap Index Scan` / `Index Scan` üçlemesi, satır yüzdesi ≠ sayfa yüzdesi, `Index Only Scan`, visibility map, `INCLUDE` (covering index), çok sütunlu index'te sütun sırası (leftmost prefix), kısmi (partial) index, ifade (expression) index, sıralama kaçınma (`ORDER BY ... LIMIT`), yazma maliyeti, index şişmesi (bloat), `fillfactor` ve HOT update, `REINDEX`, kullanılmayan/yinelenen index avı, `CREATE INDEX CONCURRENTLY`, `random_page_cost` ve maliyet modeli, clustered vs heap depolama

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** B-tree'nin üç düğüm tipini; `Index Only Scan`'in koşulunu; leftmost prefix kuralını; `CONCURRENTLY`'nin ne için var olduğunu.
- **Anlar:** Neden %10 satır getiren bir sorgunun tablonun %99'unu okuduğunu; `Bitmap Index Scan`'in `Index Scan` ile `Seq Scan` arasında neden bir *köprü* olduğunu; index'in kullanılmamasının çoğu zaman doğru karar olduğunu.
- **Uygular:** Bir iş yükü için minimal index seti tasarlar; çok sütunlu index'te sütun sırasını gerekçelendirir; kısmi ve ifade index'i kurar.
- **Analiz eder:** `EXPLAIN (ANALYZE, BUFFERS)` çıktısında `Heap Blocks`, `Heap Fetches` ve `Buffers` satırlarını okuyup bir index'in gerçekten işe yarayıp yaramadığını söyler; şişmiş index'i teşhis eder.
- **Değerlendirir:** Bir index'in okuma kazancının yazma maliyetini aşıp aşmadığına karar verir; "her sütuna index" refleksini ölçümle çürütür.
- **Yeni durumda üretir:** Dört sorgudan oluşan bir üretim iş yükünü, disk maliyetini gerekçelendirerek indeksler ve öncesi/sonrası ölçümle savunur.

---

### 2. NEDEN BU MODÜL VAR?

Sipariş geçmişi sayfası 15 saniyede açılıyor. Ekip "veritabanı yavaş" diyor, daha büyük makine istiyor. Makine iki katına çıkarılıyor; sayfa 12 saniyede açılıyor. Sonra biri `EXPLAIN` çalıştırıyor: `Parallel Seq Scan on siparis ... Rows Removed by Filter: 333332`. Sorgu, bir müşterinin 5 siparişini bulmak için 1 milyon satırı okuyor. Tek satırlık bir `CREATE INDEX` sorunu 143 kat hızlandırıyor (§11'de ölçüldü: 15.4 ms → 0.108 ms).

Ters yönde de aynı hikâye var. Başka bir ekip "index her şeyi hızlandırır" diyerek her sütuna index atmış. Tabloda 6 index var; `INSERT` performansı 15 kat düşmüş (§9.4), disk kullanımı tablonun 2 katı, ve `pg_stat_user_indexes` bakıldığında **hiç kullanılmayan** iki index çıkıyor. Yazma yavaşlığının bedelini o iki index'i hiç kimse okumadan ödüyorlar.

[M09](M09_veri_butunlugu.md) verinin **doğruluğunu** garantiye aldı. M10 verinin **erişilebilirliğini** ele alıyor. İkisi arasında doğrudan bir bağ var: [M09](M09_veri_butunlugu.md) §10.1'de `egitim` şemasında **9 index'siz FK** bulmuştuk ve "hangisi gerçekten index istiyor?" sorusunu bu modüle bırakmıştık. §5 Örnek 9'da cevaplıyoruz.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Index bir kısayol değil, sıralı bir kopyadır

İmperatif programcının modeli: "index bir hash map'tir, anahtarı verirsin satırı alırsın." Bu model B-tree'yi anlamak için yanlış ve pratikte pahalıya patlar.

Bir B-tree index, **indekslenen sütunun sıralı bir kopyası** artı her değerin yanında satırın fiziksel adresidir (PostgreSQL'de `ctid`). Yani:

```
TABLO (heap — sırasız yığın)          INDEX (sıralı kopya)
┌────────────────────────────┐        ┌──────────────────────┐
│ sayfa 0: (id=7,  tutar=88) │        │ tutar=12 → (sayfa 3) │
│ sayfa 1: (id=42, tutar=12) │        │ tutar=41 → (sayfa 9) │
│ sayfa 2: (id=13, tutar=99) │        │ tutar=88 → (sayfa 0) │
│ ...                        │        │ tutar=99 → (sayfa 2) │
└────────────────────────────┘        └──────────────────────┘
```

Bundan üç sonuç doğrudan çıkar ve modülün tamamı bu üç sonucun işlenmesidir:

1. **Index yer kaplar ve yazma maliyeti getirir.** Sıralı kopya, her `INSERT`/`UPDATE`/`DELETE`'te güncellenmek zorundadır. §9.4'te 6 index'in `INSERT`'i 15 kat yavaşlattığını ölçüyoruz.
2. **Index okuması iki adımlıdır:** önce index'te değeri bul (sıralı → hızlı), sonra `ctid`'nin gösterdiği tablo sayfasına git (rastgele → pahalı). İkinci adım, index'in ne zaman işe yaramadığını belirler.
3. **Sorgu yalnızca index'teki sütunları istiyorsa ikinci adım gereksizdir.** Buna `Index Only Scan` denir ve index'in en güçlü hâlidir.

#### 3.2 Modülün en önemli tek fikri: satır yüzdesi ≠ sayfa yüzdesi

Yeni başlayanın sezgisi şudur: "sorgu satırların %10'unu getiriyorsa, işin %10'unu yapar." Bu **yanlıştır** ve indekslemedeki hataların çoğu buradan gelir.

Bir tablo sayfası (PostgreSQL'de 8 kB) onlarca satır barındırır. Aradığın satırlar tabloya **rastgele dağılmışsa**, %10 satır neredeyse **tüm sayfalara** dokunur:

```
1 000 000 satır, 6400 sayfa → sayfa başına ~156 satır

%10 satır (100 000) rastgele dağılmış ise:
  bir sayfanın HİÇ eşleşme içermeme olasılığı = 0.9^156 ≈ 0.0000001
  → pratikte HER sayfa en az bir eşleşme içerir
  → index'le okusan da tüm tabloyu okumuş olursun, ÜSTELİK index'i de okuyarak
```

§5 Örnek 3'te bu tam olarak ölçüldü: %10 satır getiren sorgu `Heap Blocks: exact=6370` — tablonun 6400 sayfasından **6370'i**, yani %99.5'i.

**Anahtar sezgi:** Index, satırları *azaltmakla* değil, **dokunulan sayfaları** azaltmakla kazanır. Sayfa sayısını azaltamıyorsa, index'i okumak saf zarardır — ve planner bunu bildiği için index'i kullanmaz. Index'in kullanılmaması genellikle bir arıza değil, doğru karardır.

#### 3.3 Üçleme: neden üç farklı tarama tipi var?

```
                 Seq Scan          Bitmap Index Scan        Index Scan
                 ────────          ─────────────────        ──────────
okuma deseni   : sıralı            index → sırala → sıralı  index → rastgele
index okur mu  : hayır             evet                     evet
sayfa sırası   : fiziksel          fiziksel (TID sıralı)    index sırası
satır sırası   : sırasız           SIRASIZ                  SIRALI
iyi olduğu yer : düşük seçicilik   orta seçicilik            yüksek seçicilik
                 (>%40)            (%1–%40)                  (<%1) veya ORDER BY
```

`Bitmap Index Scan` bir köprüdür: index'ten bulduğu tüm `ctid`'leri toplar, **fiziksel sıraya dizer**, sonra tabloyu sıralı okur. Böylece rastgele I/O'yu sıralı I/O'ya çevirir. Bedeli: satır sırası kaybolur (bu yüzden `ORDER BY` için kullanılamaz) ve bir bitmap için bellek gerekir. §5 Örnek 2'de bu köprünün %38'e kadar dayandığını ölçüyoruz — folklorun söylediği "%5-10" değerinden çok yüksek.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Index, SQL standardının **parçası değildir** — standart mantıksal veri modelini tanımlar, fiziksel erişim yollarını motora bırakır. Bu yüzden `CREATE INDEX` sözdizimi motorlar arasında en çok ayrışan alandır. Ortak çekirdek:

```sql
CREATE [UNIQUE] INDEX ad ON tablo (sutun [ASC|DESC] [, ...]);
DROP INDEX ad;
```

Bunun dışındaki her şey (kısmi, ifade, `INCLUDE`, `CONCURRENTLY`, index tipi) motora özgüdür.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**Depolama modeli: heap + `ctid`.** Tablo sırasız bir yığındır; her index girdisi `(anahtar, ctid)` çiftidir. `ctid` = (sayfa numarası, sayfa içi slot). Bunun iki büyük sonucu var:

- **PK ayrıcalıklı değildir.** `siparis_pkey` de sadece bir index'tir; tablo ona göre sıralı **değildir**. MySQL'in aksine (§4.4), bir secondary index'ten PK sütununu istemek **bedava değildir** — §5 Örnek 11'de bu fark ölçüldü.
- **`UPDATE` yeni satır versiyonu yazar** (MVCC, M13 konusu). Yeni versiyon farklı bir `ctid` alırsa **tüm** index'ler güncellenir. `fillfactor` ile aynı sayfada yer bırakılırsa HOT update devreye girer ve index'e dokunulmaz (§5 Örnek 8).

**[M10a](M10a_btree_secim_stratejisi.md)'ya özgü PG yetenekleri:**

| Yetenek | Sözdizimi | Ne için |
|---|---|---|
| Covering index | `... (a) INCLUDE (b)` | `b`'yi index'e taşı, `Index Only Scan`'i mümkün kıl; `b` filtrelenemez |
| Kısmi index | `... (a) WHERE kosul` | Sadece ilgili satırları indeksle — küçük index, hedefli |
| İfade index | `... (lower(ad))` | Fonksiyon sarılmış sütunla arama |
| Kilitsiz kurulum | `CREATE INDEX CONCURRENTLY` | Yazmayı bloke etmeden index kur |
| Sıra kontrolü | `(a DESC, b ASC NULLS LAST)` | `ORDER BY`'ı sıralamasız karşıla |
| Doluluk oranı | `WITH (fillfactor = 70)` | HOT update için sayfada yer bırak |

**`Index Only Scan` visibility map'e bağlıdır.** Index, bir satırın *görünür* olup olmadığını bilmez (MVCC bilgisi heap'te). PostgreSQL bu yüzden visibility map'e bakar: sayfa "tümüyle görünür" işaretliyse heap'e gitmez. Bu yüzden `VACUUM` çalışmamış bir tabloda `Index Only Scan` çalışsa bile `Heap Fetches` yüksek olur. §5 Örnek 5'te `relallvisible` ile `Heap Blocks` sayısının birebir örtüştüğünü göreceksin.

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18 B-tree için **skip scan** ekledi. Çok sütunlu bir index'in baştaki sütununda eşitlik koşulu yoksa bile, o sütunun farklı değer sayısı azsa index kullanılabilir (her farklı değer için ayrı arama). PG 17'de "leftmost prefix" kuralı kesindir; PG 18'de bir maliyet tercihine dönüşür. MySQL 8.0.13+ (*Skip Scan Range*) ve SQLite (`ANALYZE` istatistikleri varken) benzer bir skip scan'e zaten sahiptir. Sütun sırası kararı yine önemlidir: skip scan, doğru sıralanmış bir index'ten yavaştır.

#### 4.3 SQLite Davranışı [SQLite]

**`INTEGER PRIMARY KEY` bir index değildir — `rowid`'nin takma adıdır.** Tablo o sütuna göre fiziksel olarak sıralıdır; ayrı bir index yapısı **yaratılmaz**. Doğrulandı:

```sql
CREATE TABLE siparis (id INTEGER PRIMARY KEY, musteri_id INT, tutar REAL);
-- 200 000 satır yüklendi
CREATE INDEX idx_tutar ON siparis (tutar);
SELECT name, tbl_name FROM sqlite_master WHERE type='index';
```
```
idx_tutar|siparis          ← YALNIZCA bu. id icin index YOK.
```

Ama `INTEGER` olmayan bir `PRIMARY KEY` için SQLite **otomatik ayrı index** yaratır — ve `WITHOUT ROWID` ile bunu clustered hâle getirebilirsin:

```sql
CREATE TABLE k (kod TEXT PRIMARY KEY, deger INT) WITHOUT ROWID;   -- clustered
CREATE TABLE r (kod TEXT PRIMARY KEY, deger INT);                 -- rowid tablosu
EXPLAIN QUERY PLAN SELECT deger FROM k WHERE kod='k4242';
EXPLAIN QUERY PLAN SELECT deger FROM r WHERE kod='k4242';
SELECT name, tbl_name FROM sqlite_master WHERE type='index' AND tbl_name IN ('k','r');
```
```
`--SEARCH k USING PRIMARY KEY (kod=?)                    ← satır PK'nın İÇİNDE
`--SEARCH r USING INDEX sqlite_autoindex_r_1 (kod=?)     ← ayrı index + rowid sıçraması
sqlite_autoindex_r_1|r                                    ← yalnız r'nin ayrı index'i var
```

**Plan sözlüğü** (`EXPLAIN QUERY PLAN`, maliyet/süre vermez — yalnız erişim yolu):

| Çıktı | Anlamı |
|---|---|
| `SCAN t` | tam tablo taraması |
| `SEARCH t USING INDEX ix (a=?)` | index kullanıldı, tabloya sıçrama var |
| `SEARCH t USING COVERING INDEX ix` | index yeterli, tabloya **gitmedi** |
| `SEARCH t USING PRIMARY KEY` | `WITHOUT ROWID` clustered erişim |

Kısmi ve ifade index'i **destekleniyor**, `INCLUDE` **yok**:

```
CREATE INDEX idx_kismi ON siparis (musteri_id) WHERE tutar < 5;
`--SEARCH siparis USING INDEX idx_kismi (musteri_id=?)              ← kısmi çalıştı

CREATE INDEX idx_ifade ON siparis (tutar * 2);
`--SEARCH siparis USING COVERING INDEX idx_ifade (<expr>=?)         ← ifade çalıştı

CREATE INDEX idx_inc ON siparis (tutar) INCLUDE (musteri_id);
Parse error near line 24: near "INCLUDE": syntax error                ← INCLUDE YOK
```

Ölçüm (200 000 satır, `tutar < 5` → 1000 satır). Index'i devre dışı bırakmak için `tutar + 0` hilesi kullanıldı:

```
--- index ile:              Run Time: real 0.000166 s
--- index bastırılarak:     Run Time: real 0.007769 s      → ~47×
```

#### 4.4 MySQL Davranışı [MySQL]

**InnoDB'de tablo = PK'nın kendisidir (clustered / index-organized).** Satır verisi PK B-tree'sinin yapraklarında **fiziksel olarak** durur. Secondary index'ler `ctid` değil **PK değerini** taşır. Bu, PostgreSQL'den *mimari* bir farktır ve iki gözlemlenebilir sonucu var.

**Sonuç 1: secondary index'ten PK istemek bedavadır.** 100 000 satır, `idx_tutar (tutar)`:

```sql
EXPLAIN ANALYZE SELECT * FROM siparis WHERE tutar BETWEEN 100 AND 120;        -- B
EXPLAIN ANALYZE SELECT tutar FROM siparis WHERE tutar BETWEEN 100 AND 120;    -- C
EXPLAIN ANALYZE SELECT tutar, id FROM siparis WHERE tutar BETWEEN 100 AND 120;-- D
```
```
B) -> Index range scan on siparis using idx_tutar over (100.00 <= tutar <= 120.00),
      with index condition: ...  (cost=1800 rows=4000) (actual time=0.399..3.91 rows=4000 loops=1)

C) -> Covering index range scan on siparis using idx_tutar over (...)
      (cost=806 rows=4000) (actual time=0.0282..0.436 rows=4000 loops=1)

D) -> Covering index range scan on siparis using idx_tutar over (...)
      (cost=806 rows=4000) (actual time=0.037..0.525 rows=4000 loops=1)
```

**D satırı kanıttır:** `id` (PK) istendiği hâlde plan **hâlâ `Covering`** — çünkü `id` her secondary index girdisinde zaten var. `musteri_id` istemek ise (B) maliyeti 806 → 1800'e (2.2×), süreyi 0.44 → 3.91 ms'ye (~9×) çıkarıyor. PostgreSQL'de aynı sorgu §5 Örnek 11'de **6427 buffer** okuyor.

**Sonuç 2: PK boyutu her index'e yansır.** Uzun bir PK (örneğin `UUID` veya çok sütunlu doğal anahtar) seçersen, o boyut **her secondary index'te tekrarlanır**:

```
index_name  sayfa  mb
PRIMARY     417    6.52       ← satır verisinin TAMAMI burada
idx_tutar   161    2.52       ← tutar + PK(id)
```

**MySQL'de olmayanlar** (gerçek hata mesajıyla doğrulandı):

```
CREATE INDEX idx_inc ON siparis (tutar) INCLUDE (musteri_id);
ERROR 1064 (42000): ... syntax error ... near 'INCLUDE (musteri_id)'
```

`INCLUDE` yoktur — çok sütunlu index kullanılır (fark: `INCLUDE` sütunları filtrelenemez, çok sütunlu index'in her sütunu filtrelenebilir ama sıra kuralına tabidir). Kısmi index de yoktur (`WHERE` cümleli `CREATE INDEX` desteklenmez); işlevsel index MySQL 8.0.13+ ile vardır.

#### 4.5 Motor karşılaştırma tablosu

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 (InnoDB) |
|---|---|---|---|
| Depolama | heap + `ctid` | rowid tablosu / `WITHOUT ROWID` | **clustered (PK = tablo)** |
| PK ayrı yapı mı | evet (bir index) | `INTEGER PK` → hayır; diğer → evet | hayır (tablonun kendisi) |
| Secondary index neyi taşır | `ctid` | rowid | **PK değeri** |
| Secondary'den PK bedava mı | **hayır** | hayır (rowid gizli) | **evet** |
| Covering index | `Index Only Scan` + `INCLUDE` | `COVERING INDEX` (INCLUDE yok) | `Covering index` (INCLUDE yok) |
| Kısmi index | ✅ | ✅ | ❌ |
| İfade index | ✅ | ✅ | ✅ (8.0.13+) |
| `DESC` index | ✅ | ✅ | ✅ (8.0+, öncesi yoksayardı) |
| Kilitsiz kurulum | `CONCURRENTLY` | ❌ | online DDL (`ALGORITHM=INPLACE`) |
| Plan çıktısı | `EXPLAIN (ANALYZE, BUFFERS)` | `EXPLAIN QUERY PLAN` (süresiz) | `EXPLAIN ANALYZE` |
| Şişme aracı | `pgstatindex`, `REINDEX` | `VACUUM` | `OPTIMIZE TABLE` |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

Tezgah: izole `test_m10` şeması, `test_perf`'ten türetilmiş **1 000 000** satır `siparis` + **200 000** satır `musteri`. Tüm ölçümler `SET jit = off` ile ([M04a](M04a_join_mekanigi.md) §7 kuralı). **Kurulum:** `psql -d sql_egitim -f seed/tezgah/m10a.sql`, sonra oturumda `SET search_path = test_m10, egitim, public;` (öneksiz tablolar oradan okunur). §11'in `test_m10_proje` şeması da aynı betikle kurulur.

#### Örnek 1: B-tree'nin gerçek yapısı — 1 milyon satır kaç seviye?

Teori yerine ölçüm. `pageinspect` extension'ı index'in içini gösterir:

```sql
CREATE INDEX idx_tutar ON siparis (tutar);
SELECT * FROM bt_metap('idx_tutar');
SELECT type, live_items, avg_item_size, free_size
  FROM bt_page_stats('idx_tutar', (SELECT root FROM bt_metap('idx_tutar')));
SELECT type, live_items, avg_item_size, free_size FROM bt_page_stats('idx_tutar', 1);
```

**Çıktı:**
```
 magic  | version | root | level | fastroot | fastlevel | ...
--------+---------+------+-------+----------+-----------+----
 340322 |       4 |  221 |     2 |      221 |         2 | ...

--- kök sayfa (root):
 type | live_items | dead_items | avg_item_size | page_size | free_size
------+------------+------------+---------------+-----------+-----------
 r    |         13 |          0 |            15 |      8192 |      7896

--- bir yaprak (leaf) sayfa:
 type | live_items | avg_item_size | free_size
------+------------+---------------+-----------
 l    |        367 |            16 |       800
```

```sql
SELECT pg_size_pretty(pg_relation_size('siparis'))   AS tablo,
       pg_size_pretty(pg_relation_size('idx_tutar')) AS index_boyut,
       round(100.0*pg_relation_size('idx_tutar')/pg_relation_size('siparis'),1) AS "index_%";
SELECT pg_relation_size('idx_tutar')/8192 AS index_sayfa, pg_relation_size('siparis')/8192 AS tablo_sayfa;
```
```
 tablo | index_boyut | index_%
-------+-------------+---------
 50 MB | 21 MB       |    42.9

 index_sayfa | tablo_sayfa
-------------+-------------
        2748 |        6400
```

**Yorum — sayılar birbirini tutuyor:**

```
level = 2  →  ÜÇ seviye: root (L2) → internal (L1) → leaf (L0)

root 13 girdi          →  13 adet L1 sayfası
2748 toplam sayfa      →  ~2734 yaprak
2734 yaprak / 13       →  L1 sayfası başına ~210 yaprak
2734 yaprak × 367      ≈  1 003 000 girdi ✓ (1M satır)
```

**Pratik sonuç:** Tek satır aramak = **3 index sayfası + 1 tablo sayfası = 4 okuma**. 1 milyon satır için. Ölçülen dallanmayla (yaprak başına ~367 girdi, iç sayfa başına ~210 çocuk) 3 seviye yaklaşık 367 × 210 × 210 ≈ **16 milyon** girdiye yeter: tablo 10 milyona çıksa yükseklik **hâlâ 3** olur. 4 seviye ~3,4 milyara, 5 seviye ~700 milyara kadar yeter (§9.3 tablosu). B-tree'nin gücü budur: **veri katlanarak büyürken maliyet logaritmik artar.** Ayrıca index tablonun %43'ü kadar yer kaplıyor — bedava değil (§9.4).

#### Örnek 2: Seçicilik eşiği — index ne zaman terk edilir?

Modülün karar tablosu. Aynı sorgu, yalnız filtre genişliği değişiyor:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM siparis WHERE tutar < <N>;
```

**Çıktı (tarama):**
```
filtre         |    satir |       % | plan dugumu              | sure
tutar<0.5      |      500 |   0.05% | Bitmap Heap Scan         | 1.039 ms
tutar<1        |     1000 |   0.10% | Bitmap Heap Scan         | 1.719 ms
tutar<5        |     5000 |   0.50% | Bitmap Heap Scan         | 7.029 ms
tutar<20       |    20000 |   2.00% | Bitmap Heap Scan         | 14.140 ms
tutar<50       |    50000 |   5.00% | Bitmap Heap Scan         | 19.341 ms
tutar<100      |   100000 |  10.00% | Bitmap Heap Scan         | 29.079 ms
tutar<200      |   200000 |  20.00% | Bitmap Heap Scan         | 42.296 ms
tutar<300      |   300000 |  30.00% | Bitmap Heap Scan         | 64.696 ms
tutar<400      |   400000 |  40.00% | Seq Scan                 | 103.311 ms
tutar<500      |   500000 |  50.00% | Seq Scan                 | 112.204 ms
tutar<700      |   700000 |  70.00% | Seq Scan                 | 123.469 ms
tutar<900      |   900000 |  90.00% | Seq Scan                 | 134.139 ms
```

Eşiği daralttım:
```
tutar<320 (320000 satir, 32.0%) -> Bitmap Heap Scan
tutar<340 (340000 satir, 34.0%) -> Bitmap Heap Scan
tutar<360 (360000 satir, 36.0%) -> Bitmap Heap Scan
tutar<380 (380000 satir, 38.0%) -> Bitmap Heap Scan
```

**Yorum:** Devrilme noktası **%38 ile %40 arasında**. Bu, yaygın folklorun ("index %5-10'un üstünde işe yaramaz") çok üstünde. Sebebi `Bitmap Index Scan`: `ctid`'leri fiziksel sıraya dizerek rastgele okumayı sıralı okumaya çeviriyor, böylece yüksek satır oranlarında da hayatta kalıyor. **Ama eşik evrensel bir sayı değil** — §9.2'de aynı eşiği `random_page_cost` ile %30'dan %70'e kaydırıyoruz. Ezberlenecek bir yüzde yok; okunacak bir `EXPLAIN` var.

#### Örnek 3: %10 satır neden tablonun %99'unu okuyor?

§3.2'nin kanıtı. İki uçtaki tam planlar:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM siparis WHERE tutar < 1;     -- %0.1
```
```
 Bitmap Heap Scan on siparis  (cost=19.86..2603.13 rows=959 width=18) (actual time=0.292..1.920 rows=1000 loops=1)
   Recheck Cond: (tutar < '1'::numeric)
   Heap Blocks: exact=1000
   Buffers: shared hit=1005
   ->  Bitmap Index Scan on idx_tutar  (cost=0.00..19.62 rows=959 width=0) (actual time=0.161..0.162 rows=1000 loops=1)
         Index Cond: (tutar < '1'::numeric)
         Buffers: shared hit=5
 Execution Time: 1.993 ms
```

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM siparis WHERE tutar < 100;   -- %10
```
```
 Bitmap Heap Scan on siparis  (cost=1834.17..9456.35 rows=97774 width=18) (actual time=6.818..26.872 rows=100000 loops=1)
   Recheck Cond: (tutar < '100'::numeric)
   Heap Blocks: exact=6370
   Buffers: shared hit=6646
   ->  Bitmap Index Scan on idx_tutar  (cost=0.00..1809.73 rows=97774 width=0) (actual time=5.905..5.905 rows=100000 loops=1)
         Index Cond: (tutar < '100'::numeric)
         Buffers: shared hit=276
 Execution Time: 30.611 ms
```

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM siparis WHERE tutar < 500;   -- %50
```
```
 Seq Scan on siparis  (cost=0.00..18900.00 rows=500694 width=18) (actual time=0.016..103.494 rows=500000 loops=1)
   Filter: (tutar < '500'::numeric)
   Rows Removed by Filter: 500000
   Buffers: shared hit=6400
 Execution Time: 123.148 ms
```

**Plan Yorumu — tablo toplam 6400 sayfa:**

| Sorgu | Satır | Satır % | `Heap Blocks` | **Sayfa %** |
|---|---|---|---|---|
| `tutar < 1` | 1 000 | %0.1 | 1 000 | **%15.6** |
| `tutar < 100` | 100 000 | %10 | 6 370 | **%99.5** |
| `tutar < 500` | 500 000 | %50 | 6 400 (Seq) | %100 |

Bu tablo modülün özüdür. **%0.1 satır bile sayfaların %15.6'sına dokunuyor** (1000 satır, 1000 ayrı sayfada — hepsi farklı sayfaya düşmüş). **%10 satır sayfaların %99.5'ine dokunuyor** — index'le okumak, tüm tabloyu okumak *artı* 276 sayfa index okumak demek. Planner'ın %38'de vazgeçmesi bu yüzden doğru: o noktadan sonra index saf ek yüktür.

Buradan çıkan mühendislik kuralı: **index'in kazancı seçicilikle değil, veriyle index'in fiziksel hizasıyla ilgilidir.** Aynı sorgu, satırlar fiziksel olarak kümelenmiş olsaydı (`CLUSTER`) çok daha az sayfaya dokunurdu. Bu fikir [M10b](M10b_ozel_index_tipleri.md)'de BRIN'in temeli olacak.

#### Örnek 4: Index'in en güçlü hâli — sıralamayı ortadan kaldırmak

Filtreleme index'in *tek* işi değil. Sıralı bir yapı olduğu için `ORDER BY`'ı bedavaya getirir:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM siparis ORDER BY tutar LIMIT 10;
```
```
 Limit  (cost=0.42..0.94 rows=10 width=18) (actual time=0.015..0.065 rows=10 loops=1)
   Buffers: shared hit=13
   ->  Index Scan using idx_tutar on siparis  (cost=0.42..51590.61 rows=1000000 width=18) (actual time=0.014..0.062 rows=10 loops=1)
         Buffers: shared hit=13
 Execution Time: 0.105 ms
```

Aynı sorgu, index yolları kapatılarak (`enable_indexscan/bitmapscan/indexonlyscan = off`):
```
 Limit  (cost=20570.71..20571.88 rows=10 width=18) (actual time=61.658..65.427 rows=10 loops=1)
   Buffers: shared hit=6512
   ->  Gather Merge  (cost=20570.71..117799.80 rows=833334 width=18) (actual time=61.656..65.416 rows=10 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Sort  (cost=19570.69..20612.36 rows=416667 width=18) (actual time=58.643..58.646 rows=9 loops=3)
               Sort Key: tutar
               Sort Method: top-N heapsort  Memory: 26kB
               ->  Parallel Seq Scan on siparis  (cost=0.00..10566.67 rows=416667 width=18) (actual time=0.011..24.312 rows=333333 loops=3)
                     Buffers: shared hit=6400
 Execution Time: 65.485 ms
```

**Plan Yorumu:** 13 buffer / 0.105 ms vs 6512 buffer / 65.485 ms → **~500× buffer, ~620× süre.** Bu, §5 Örnek 3'teki filtre kazancından **çok daha büyük** bir kazanç. Sebebi: `LIMIT 10` ile index'ten yalnızca ilk 10 girdi okunup durulur (`Index Scan`'in `cost=0.42..51590.61` aralığına dikkat — başlangıç maliyeti neredeyse sıfır). Index'siz yol ise "en küçük 10"u bulmak için **tüm** tabloyu okumak ve sıralamak zorundadır.

**Üretim dersi:** Sayfalanmış listeler (`ORDER BY tarih DESC LIMIT 20`) index'ten en çok kazanan sorgu sınıfıdır. `ORDER BY` sütununu index'e koymayı unutmak, en sık görülen yavaş-sayfa nedenidir.

#### Örnek 5: `Index Only Scan` — heap'e hiç gitmemek

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT tutar FROM siparis WHERE tutar BETWEEN 10 AND 20;
```
```
 Index Only Scan using idx_tutar on siparis  (cost=0.42..437.89 rows=10474 width=6) (actual time=0.031..0.970 rows=10010 loops=1)
   Index Cond: ((tutar >= '10'::numeric) AND (tutar <= '20'::numeric))
   Heap Fetches: 0
   Buffers: shared hit=31
 Execution Time: 1.350 ms
```

Şimdi sorguya **tek bir sütun** ekliyorum — başka hiçbir şey değişmiyor:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT tutar, musteri_id FROM siparis WHERE tutar BETWEEN 10 AND 20;
```
```
 Bitmap Heap Scan on siparis  (cost=223.78..7027.38 rows=10474 width=10) (actual time=2.029..12.267 rows=10010 loops=1)
   Recheck Cond: ((tutar >= '10'::numeric) AND (tutar <= '20'::numeric))
   Heap Blocks: exact=6370
   Buffers: shared hit=6400
   ->  Bitmap Index Scan on idx_tutar  (cost=0.00..221.17 rows=10474 width=0) (actual time=1.203..1.204 rows=10010 loops=1)
 Execution Time: 12.843 ms
```

**31 buffer → 6400 buffer. Tek sütun yüzünden 206 kat.** Çözüm `INCLUDE`:

```sql
CREATE INDEX idx_tutar_inc ON siparis (tutar) INCLUDE (musteri_id);
EXPLAIN (ANALYZE, BUFFERS) SELECT tutar, musteri_id FROM siparis WHERE tutar BETWEEN 10 AND 20;
```
```
 Index Only Scan using idx_tutar_inc on siparis  (cost=0.42..440.92 rows=9425 width=10) (actual time=0.060..1.816 rows=10010 loops=1)
   Heap Fetches: 0
   Buffers: shared hit=3 read=39
 Execution Time: 2.224 ms
```

**Visibility map bağlantısı** — `Heap Blocks: exact=6370` sayısı tesadüf değil:

```sql
SELECT relname, relallvisible, relpages, round(100.0*relallvisible/relpages,1) AS gorunur_pct
  FROM pg_class WHERE relname='siparis' AND relnamespace='test_m10'::regnamespace;
```
```
 relname | relallvisible | relpages | gorunur_pct
---------+---------------+----------+-------------
 siparis |          6370 |     6400 |        99.5
```

Buradaki eşitlik (`relallvisible = 6370` ve `Heap Blocks: exact=6370`) **tesadüftür**, nedensel değil. `Heap Blocks` Bitmap Heap Scan'in **ziyaret ettiği** sayfa sayısıdır: 10.010 satır tabloya dağınık olduğu için 6400 sayfanın 6370'ine (%99.5) dokunuldu. Bitmap Heap Scan sonuç satırlarını almak için heap'e **her durumda** gider; visibility map onu kısaltmaz. VM'nin rolü `Index Only Scan`'dedir: sayfa VM'de "tümüyle görünür" işaretliyse o sayfa için heap'e hiç gidilmez (`Heap Fetches: 0`); `VACUUM` çalışmamışsa `Heap Fetches` sıfırdan büyük olur ve kazanç erir. `relallvisible`'ı bu yüzden `Index Only Scan` planlarını yorumlarken oku.

**`INCLUDE` mi çok sütunlu index mi?** Boyut bu ölçümde aynı çıktı:
```
 indexrelname  | boyut
---------------+-------
 idx_tutar     | 21 MB
 idx_tutar_inc | 30 MB     ← INCLUDE (musteri_id)
 idx_tutar_mid | 30 MB     ← (tutar, musteri_id)
```
Fark boyutta değil **yetenekte**: `(tutar, musteri_id)` ile `musteri_id` üzerinde de filtre/sıralama yapılabilir (sıra kuralına tabi); `INCLUDE (musteri_id)` ile **yapılamaz** — o sütun yalnızca yaprakta taşınır. Filtrelemeyecekseniz `INCLUDE` daha dürüst bir niyet beyanıdır; `UNIQUE` index'lerde ise tek seçenektir (tekillik yalnız anahtar sütunlarına uygulanır).

#### Örnek 6: Çok sütunlu index'te sütun sırası

Modülün en pratik dersi. `(sehir_id, aktif)` sıralı bir index kuruyorum (`sehir_id`: 1000 farklı değer, `aktif`: 2 değer):

```sql
CREATE INDEX idx_ab ON musteri (sehir_id, aktif);
```

**Durum 1 — iki sütun da `WHERE`'de:** index tam kullanılır.
```
 Index Only Scan using idx_ab on musteri  (cost=0.29..8.87 rows=29 width=0) (actual time=0.017..0.019 rows=29 loops=1)
   Index Cond: ((sehir_id = 42) AND (aktif = true))
   Buffers: shared hit=1 read=2
 Execution Time: 0.063 ms
```

**Durum 2 — yalnız ÖNDEKİ sütun:** yine tam kullanılır.
```
 Index Only Scan using idx_ab on musteri  (cost=0.29..11.78 rows=199 width=0) (actual time=0.013..0.024 rows=200 loops=1)
   Index Cond: (sehir_id = 42)
   Buffers: shared hit=3
 Execution Time: 0.057 ms
```

**Durum 3 — yalnız ARKADAKİ sütun (`aktif`):** burada folklor "index kullanılamaz" der. Gerçek daha nüanslı:
```
 Index Only Scan using idx_ab on musteri  (cost=0.29..2475.09 rows=28680 width=0) (actual time=0.033..3.234 rows=28571 loops=1)
   Index Cond: (aktif = true)
   Buffers: shared hit=3 read=166
 Execution Time: 4.816 ms
```

Index **kullanıldı** — ama `Buffers: 169` ve `cost=2475`. Doğru sıralı index ile aynı sorgu:
```sql
CREATE INDEX idx_ba ON musteri (aktif, sehir_id);
```
```
 Index Only Scan using idx_ba on musteri  (cost=0.29..612.48 rows=28727 width=0) (actual time=0.020..2.055 rows=28571 loops=1)
   Index Cond: (aktif = true)
   Buffers: shared hit=1 read=28
 Execution Time: 3.590 ms
```

**29 buffer vs 169 buffer (5.8×), cost 612 vs 2475 (4×).** Yanlış sırada index "kullanılabilir" ama tamamını taramak zorunda kalır.

**Durum 4 — heap sütunu da isteniyorsa folklor haklı çıkar.** Yalnız yanlış sıralı index varken:
```sql
DROP INDEX idx_ba;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, ad FROM musteri WHERE aktif = true;
```
```
 Seq Scan on musteri  (cost=0.00..3472.00 rows=28460 width=18) (actual time=0.011..8.748 rows=28571 loops=1)
   Filter: aktif
   Rows Removed by Filter: 171429
   Buffers: shared hit=1472
 Execution Time: 9.802 ms
```
Index **tamamen terk edildi.** Doğru sıralı index'le:
```
 Bitmap Heap Scan on musteri  (cost=331.22..2096.01 rows=29280 width=18) (actual time=1.247..4.881 rows=28571 loops=1)
   Heap Blocks: exact=1470
   Buffers: shared hit=1470 read=28
 Execution Time: 5.889 ms
```

**Plan Yorumu — iki ders bir arada:**
1. **Sıra kuralı:** Index yalnızca **soldan başlayan bir önek** için verimli arama yapar. `(a, b)` index'i `a`, `a AND b` için iyidir; `b` tek başına için kötüdür (PG tarayabilir ama tamamını okur, heap gerekirse hiç kullanmaz).
2. **Ama 4. durumdaki kazanç zayıf:** 9.8 ms → 5.9 ms, yalnız 1.7×. Çünkü `aktif=true` satırların %14.29'u ve bunlar dağınık → 1470/1472 sayfa. Yine §3.2: **satır yüzdesi ≠ sayfa yüzdesi.** Düşük kardinaliteli sütun için doğru araç çok sütunlu index değil, bir sonraki örnektir.

```
 aktif | count  |  pct
-------+--------+-------
 f     | 171429 | 85.71
 t     |  28571 | 14.29
```

**Sıra seçme kuralı:** Eşitlik (`=`) ile filtrelenen sütunlar önce, aralık (`<`, `BETWEEN`) ile filtrelenenler sonra. Eşitlikler arasında belirleyici olan seçicilik **değil**, **iş yükü**dür: hangi sütun **tek başına** sorgulanıyorsa o önde olmalıdır — Örnek 6'nın kendisi bunu gösterdi: `aktif` (yalnız 2 değer!) tek başına sorgulandığında `(aktif, sehir_id)` 29 buffer, "seçici olan önce" kuralına uyan `(sehir_id, aktif)` 169 buffer harcadı. İki sütun da **her sorguda** eşitlikle geliyorsa sıra okuma maliyetini pek değiştirmez (ikisi de tek bir dar aralığa iner); o zaman başka sorgulara önek olarak hizmet edecek sütunu öne al. `pg_stats.n_distinct` seçiciliği gösterir ama tek başına sırayı belirlemez:
```
 attname  | n_distinct
----------+------------
 sehir_id |       1000
 aktif    |          2
```

#### Örnek 7: Kısmi index — küçük index, büyük iş

`aktif = true` satırların %14'ü. Tüm tabloyu indekslemek yerine yalnız o %14'ü indeksle:

```sql
CREATE INDEX idx_aktif_kismi ON musteri (sehir_id) WHERE aktif = true;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, ad FROM musteri WHERE aktif = true AND sehir_id = 42;
```
```
 Bitmap Heap Scan on musteri  (cost=4.51..108.66 rows=29 width=18) (actual time=0.176..0.220 rows=29 loops=1)
   Recheck Cond: ((sehir_id = 42) AND aktif)
   Heap Blocks: exact=29
   Buffers: shared hit=29 read=2
   ->  Bitmap Index Scan on idx_aktif_kismi  (cost=0.00..4.50 rows=29 width=0) (actual time=0.163..0.163 rows=29 loops=1)
         Index Cond: (sehir_id = 42)
         Buffers: shared read=2
 Execution Time: 0.239 ms
```

**Boyut karşılaştırması:**
```
  indexrelname   |  boyut  | sayfa
-----------------+---------+-------
 idx_ba          | 1368 kB |   171
 idx_ab          | 1352 kB |   169
 idx_aktif_kismi | 232 kB  |    29     ← %17 boyut
```

**Kısmi index'in bedeli:** kapsamı dışındaki sorgular için **kullanılamaz**.
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT id, ad FROM musteri WHERE aktif = false AND sehir_id = 42;
```
```
 Seq Scan on musteri  (cost=0.00..3972.00 rows=171 width=18) (actual time=0.054..10.204 rows=171 loops=1)
   Filter: ((NOT aktif) AND (sehir_id = 42))
   Rows Removed by Filter: 199829
   Buffers: shared hit=1472
 Execution Time: 10.239 ms
```

**Yorum:** Kısmi index bir *takas*tır: 6× küçük (ölçüldü) ve yalnız koşulu sağlayan satırlar index'e yazıldığı için daha az yazma maliyeti (yazma kazancı burada ölçülmedi; kabaca kapsanan satır oranına bağlıdır), karşılığında yalnız bir sorgu sınıfına hizmet. Doğru kullanım yerleri: soft delete (`WHERE silinmedi`), durum makineleri (`WHERE durum='beklemede'` — §11'de kullanıldı), seyrek bayraklar. [M09](M09_veri_butunlugu.md) §5 Örnek 9'daki kısmi **unique** index'in performans kardeşidir.

#### Örnek 8: İfade index — fonksiyon sarılmış sütun

```sql
CREATE INDEX idx_ad ON musteri (ad);       -- düz index
EXPLAIN (ANALYZE, BUFFERS) SELECT id FROM musteri WHERE lower(ad) = 'musteri_4242';
```
```
 Gather  (cost=1000.00..4336.71 rows=1000 width=4) (actual time=1.262..37.525 rows=1 loops=1)
   Workers Planned: 1
   Buffers: shared hit=1472
   ->  Parallel Seq Scan on musteri  (cost=0.00..3236.71 rows=588 width=4) (actual time=16.039..32.695 rows=0 loops=2)
         Filter: (lower(ad) = 'musteri_4242'::text)
         Rows Removed by Filter: 100000
 Execution Time: 37.548 ms
```

Düz index **işe yaramadı** — index `ad`'ı saklıyor, sorgu `lower(ad)` arıyor; bunlar farklı değerler. Çözüm:

```sql
CREATE INDEX idx_ad_lower ON musteri (lower(ad));
EXPLAIN (ANALYZE, BUFFERS) SELECT id FROM musteri WHERE lower(ad) = 'musteri_4242';
```
```
 Index Scan using idx_ad_lower on musteri  (cost=0.42..8.44 rows=1 width=4) (actual time=0.034..0.035 rows=1 loops=1)
   Index Cond: (lower(ad) = 'musteri_4242'::text)
   Buffers: shared hit=1 read=3
 Execution Time: 0.050 ms
```

**1472 buffer → 4 buffer, 37.5 ms → 0.050 ms (~368× buffer, ~750× süre).** Sorgunun gerçekten satır bulduğu doğrulandı (`rows=1`, `id=4242 | musteri_4242`) — 0 satır dönen bir karşılaştırma geçersiz olurdu.

**Üretim deseni:** Büyük/küçük harf duyarsız e-posta veya kullanıcı adı araması. Ya `CREATE INDEX ON t (lower(email))` + sorguda `lower(email) = lower($1)`, ya da `citext` tipi. Sütuna dokunan her fonksiyon (`date_trunc`, `cast`, `||`) düz index'i devre dışı bırakır — bu tuzağın adı **SARGable olmayan predicate**.

#### Örnek 9: [M09](M09_veri_butunlugu.md)'un açık halkası — index'siz FK'lar

[M09](M09_veri_butunlugu.md) §10.1'de `egitim` şemasında 9 index'siz FK bulmuştuk. [M09](M09_veri_butunlugu.md) §9.1 bunların **parent silme** maliyetini ölçtü. Ama FK sütununun index'i asıl işini başka yerde yapar — **child tarafından sorgu**:

```sql
-- index YOK:
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM siparis WHERE musteri_id = 12345;
```
```
 Finalize Aggregate  (cost=12608.55..12608.56 rows=1 width=8) (actual time=20.404..23.302 rows=1 loops=1)
   Buffers: shared hit=5572 read=828
   ->  Gather  ...
         ->  Parallel Seq Scan on siparis  (cost=0.00..11608.33 rows=2 width=0) (actual time=7.588..16.730 rows=2 loops=3)
               Filter: (musteri_id = 12345)
               Rows Removed by Filter: 333332
 Execution Time: 23.434 ms
```
```sql
CREATE INDEX idx_mid ON siparis (musteri_id);
-- aynı sorgu:
```
```
 Aggregate  (cost=8.53..8.54 rows=1 width=8) (actual time=0.098..0.099 rows=1 loops=1)
   Buffers: shared hit=1 read=3
   ->  Index Only Scan using idx_mid on siparis  (cost=0.42..8.51 rows=5 width=0) (actual time=0.089..0.091 rows=5 loops=1)
         Index Cond: (musteri_id = 12345)
         Heap Fetches: 0
 Execution Time: 0.131 ms
```

**6400 buffer → 4 buffer, 23.4 ms → 0.131 ms (~180×).**

**Halkanın kapanışı — karar kuralı:** FK sütununa index kurma kararını **FK'nın varlığı değil, sorgu deseni** verir. Üç soruyu sor:

| Soru | Cevap "evet" ise |
|---|---|
| "Bu müşterinin siparişleri" tarzı sorgu var mı? | **Index gerekli** — bu örnek, ~180× |
| Parent satırlar siliniyor/güncelleniyor mu? | **Index gerekli** — [M09](M09_veri_butunlugu.md) §9.1, iki büyüklük mertebesi |
| İkisi de yok mu (FK sadece bütünlük için)? | Index **gereksiz** — yazma maliyeti öde, karşılığı yok |

`egitim` şemasındaki 9 FK'nın 10 satırlık veride hiçbiri index istemiyor (tam tarama 1 sayfa). Üretim ölçeğinde `siparisler.kullanici_id` ve `siparis_kalemleri.urun_id` birinci soruya kesin "evet" der; `kategoriler.ust_id` (10 kategori, hiyerarşi) hiçbirine demez.

#### Örnek 10: `CREATE INDEX` yazmayı bloke eder — `CONCURRENTLY` etmez

[M09](M09_veri_butunlugu.md) §9.3'ün (kilit seviyeleri) index tarafındaki devamı. Düz `CREATE INDEX` `ShareLock` alır:

```
BEGIN;
  CREATE INDEX idx_kilit ON test_m10.siparis (tarih);
  SELECT 'CREATE INDEX' AS islem, mode FROM pg_locks WHERE ...;
    islem     |   mode
--------------+-----------
 CREATE INDEX | ShareLock
```

`ShareLock` okumaya izin verir, **yazmayı bloke eder.** Kesin kanıt — oturum A index'i işlem içinde 3 saniye tutarken oturum B `INSERT` deniyor (`lock_timeout='2s'`):

```
ERROR:  canceling statement due to lock timeout
LINE 2:   INSERT INTO test_m10.siparis VALUES (99999992, 5, 10, '202...
```

Aynı senaryo `CONCURRENTLY` ile — build sürerken başka oturumdan kilit gözlemi + `INSERT`:

```
           mode           | granted
--------------------------+---------
 ShareUpdateExclusiveLock | t

INSERT 0 1                            ← index kurulurken YAZMA GEÇTİ
```

**Yorum:** `ShareUpdateExclusiveLock` yazmayı engellemez ([M09](M09_veri_butunlugu.md) §9.3'teki `VALIDATE CONSTRAINT` ile aynı mod). Bedeli: `CONCURRENTLY` tabloyu **iki kez** tarar, daha yavaştır, işlem bloğu içinde çalışmaz, ve başarısız olursa **geçersiz (`indisvalid=false`) bir index bırakır** — temizlemek gerekir. Üretimde canlı tabloya index eklemenin tek kabul edilebilir yolu budur.

```sql
-- başarısız CONCURRENTLY sonrası kontrol:
SELECT indexrelid::regclass, indisvalid FROM pg_index WHERE NOT indisvalid;
```

#### Örnek 11: Motor farkı — secondary index'ten PK istemek [PostgreSQL] [MySQL]

MySQL'de bedavaydı (§4.4, `SELECT tutar, id` hâlâ `Covering`). PostgreSQL'de:

```sql
-- A) yalnız indexli sütun
EXPLAIN (ANALYZE, BUFFERS) SELECT tutar FROM siparis WHERE tutar BETWEEN 100 AND 120;
```
```
 Index Only Scan using idx_tutar on siparis  (cost=0.42..741.92 rows=19675 width=6) (actual time=0.027..1.586 rows=20010 loops=1)
   Heap Fetches: 1
   Buffers: shared hit=2 read=57
 Execution Time: 2.190 ms
```
```sql
-- B) indexli sütun + PK
EXPLAIN (ANALYZE, BUFFERS) SELECT tutar, id FROM siparis WHERE tutar BETWEEN 100 AND 120;
```
```
 Bitmap Heap Scan on siparis  (cost=422.09..7117.22 rows=19675 width=10) (actual time=1.548..24.610 rows=20010 loops=1)
   Heap Blocks: exact=6370
   Buffers: shared hit=250 read=6177 written=15
 Execution Time: 25.220 ms
```
```sql
-- C) PG'de bedava yapmanın yolu: id'yi index'e koy
CREATE INDEX idx_tutar_id ON siparis (tutar, id);
```
```
 Index Only Scan using idx_tutar_id on siparis  (cost=0.42..804.02 rows=18980 width=10) (actual time=0.035..1.447 rows=20010 loops=1)
   Heap Fetches: 1
   Buffers: shared hit=2 read=79 written=19
 Execution Time: 1.933 ms
```

**Karşılaştırma tablosu — aynı üç sorgu, iki motor:**

| Sorgu | MySQL 8.4 (clustered) | PostgreSQL 17 (heap) |
|---|---|---|
| `SELECT tutar` | `Covering`, cost 806, 0.44 ms | `Index Only Scan`, 59 buffer, 2.19 ms |
| `SELECT tutar, id` | **`Covering`**, cost 806, 0.53 ms | **`Bitmap Heap Scan`, 6427 buffer, 25.2 ms** |
| `SELECT tutar, musteri_id` | `Index lookup`, cost 1800, 3.91 ms | `Bitmap Heap Scan` (§5 Örnek 5: 6400 buffer) |
| Düzeltme | gerekmez | index'e sütun ekle → 81 buffer, 1.93 ms |

**Yorum:** PG'de PK sütununu select listesine eklemek **59 → 6427 buffer (109×)** yaptı. MySQL'de aynı ekleme bedava. Bu bir "PostgreSQL eksiği" değil, farklı bir takas: MySQL'in clustered modeli PK erişimini ve PK-taşıyan aramaları hızlandırır, karşılığında **her secondary index PK boyutunu tekrarlar** ve PK'ya göre olmayan aralık taramaları daha pahalıya gelir. PG'nin heap modeli tüm index'leri eşit uzaklıkta tutar.

**Taşıma notu [MySQL] → [PostgreSQL]:** MySQL'den PG'ye geçen bir ekip, `SELECT id, ...` içeren sorgularının neden yavaşladığını burada bulur. Çözüm: PG tarafında `id`'yi ilgili index'e eklemek (`(tutar, id)` veya `(tutar) INCLUDE (id)`).

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

`egitim` şemasının mevcut index envanterini ve kullanım istatistiğini oku:

```bash
psql -d sql_egitim -c "
SELECT i.indexrelname AS index_adi, i.relname AS tablo, i.idx_scan AS kullanim,
       pg_size_pretty(pg_relation_size(i.indexrelid)) AS boyut,
       ix.indisunique AS tekil, ix.indisprimary AS pk
FROM pg_stat_user_indexes i JOIN pg_index ix ON ix.indexrelid = i.indexrelid
WHERE i.schemaname='egitim' ORDER BY i.relname, i.indexrelname;"
```

**Gözlemle:** 11 index'in tamamı `PRIMARY KEY` veya `UNIQUE` constraint'ten geliyor — yani **hiçbiri performans için kurulmamış**, hepsi [M09](M09_veri_butunlugu.md)'un bütünlük kurallarının yan ürünü. `idx_scan` değerlerine bak: hangi index'ler hiç kullanılmamış? Bu, "index'ler kendiliğinden oluşmaz" gerçeğinin canlı kanıtı.

#### SV2 — Modifiye Et & Hipotez Kur

**Hipotez kur, sonra ölç.** Aşağıdaki üç sorgu için `test_m10` tezgahında (1M satır) hangi plan düğümünün çıkacağını **yazmadan** tahmin et:

```sql
CREATE SCHEMA sv2; SET search_path = sv2;
CREATE TABLE t AS SELECT id, musteri_id, tutar FROM test_m10.siparis;
CREATE INDEX ON t (musteri_id);
ANALYZE t;

EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM t WHERE musteri_id = 500;              -- (1)
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM t WHERE musteri_id < 100;              -- (2)
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM t WHERE musteri_id < 150000;           -- (3)
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM t WHERE musteri_id < 150000;    -- (4)
```

Sonra koştur. **Asıl soru (4):** neden aynı filtre, `SELECT *` yerine `count(*)` olunca farklı bir düğüm seçiyor? Cevabını `Heap Blocks` ve `Heap Fetches` satırlarına bakarak yaz.

**İkinci deney:** `(2)` sorgusunun `Heap Blocks` değerini tablonun toplam sayfa sayısıyla karşılaştır (`SELECT pg_relation_size('t')/8192`). Satır yüzdesi ile sayfa yüzdesi arasındaki farkı kendi verinle hesapla.

Temizlik: `DROP SCHEMA sv2 CASCADE;`

#### SV3 — Sıfırdan Yaz

**Gereksinim:** `test_m10.musteri` (200 000 satır) üzerinde şu sorgu 10 ms'nin altına inmeli ve **`Index Only Scan`** kullanmalı:

```sql
SELECT sehir_id, count(*) FROM musteri WHERE aktif = true GROUP BY sehir_id;
```

**Kısıtlar:**
1. Tabloyu değiştirme, sorguyu değiştirme — yalnız index ekle.
2. En az **üç farklı** index tasarımı dene: (a) çok sütunlu, (b) kısmi, (c) kısmi + covering.
3. Her tasarım için: plan düğümü, `Buffers`, `Execution Time`, index boyutu kaydet.
4. Kazananı **boyut/kazanç oranıyla** gerekçelendir — en hızlı olan her zaman en iyi seçim değildir.

**Doğrulama ölçütü:** Üç ölçümü tablo hâlinde sun. `Heap Fetches: 0` göremiyorsan `Index Only Scan` gerçekleşmemiştir — nedenini `relallvisible` ile açıkla (`VACUUM` gerekebilir).

#### SV4 — Üretim Senaryosu (ZORUNLU)

Bu modülün geçme koşulu. §11'deki mini projeyi **kendin tasarla** (§11'i okumadan başla), sonra karşılaştır.

**Senaryo:** E-ticaret `siparis` tablosu (1M satır), dört sorgudan oluşan bir üretim iş yükü:

```sql
-- S1: Müşteri sipariş geçmişi sayfası (en yeni 20)
SELECT id, tarih, durum, tutar FROM siparis WHERE musteri_id = ? ORDER BY tarih DESC LIMIT 20;

-- S2: Operasyon panosu — bekleyen siparişler, en eski önce
SELECT id, musteri_id, tutar FROM siparis WHERE durum = 'beklemede' ORDER BY tarih LIMIT 50;

-- S3: Günlük ciro raporu
SELECT tarih, sum(tutar) FROM siparis WHERE tarih BETWEEN ? AND ? GROUP BY tarih ORDER BY tarih;

-- S4: Tek sipariş detayı
SELECT * FROM siparis WHERE id = ?;
```

**Teslim:**
1. **Öncesi ölçüm:** dört sorgunun index'siz (yalnız PK) planı, `Buffers` + `Execution Time`.
2. **Tasarım:** minimal index seti + her index için bir cümlelik gerekçe (hangi sorguya, hangi rolde: filtre/sıralama/covering).
3. **Sonrası ölçüm:** aynı dört sorgu, aynı metrikler.
4. **Disk maliyeti:** `pg_indexes_size` / `pg_relation_size` oranı.
5. **Savunma:** Kurmadığın bir index'i **neden kurmadığını** yaz. En az bir sorgu için "yeni index gerekmez" demen bekleniyor — hangisi ve neden?
6. **Yazma maliyeti:** Tasarladığın index sayısı için §9.4'teki ölçüme dayanarak `INSERT` maliyetinin ne kadar artacağını tahmin et.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — "Index kullanılmıyor, planner bozuk" sanmak

**Kanıt:** §5 Örnek 2 — %40 seçicilikte `Seq Scan` seçildi ve **doğru** karardı; Örnek 3'te %10 satırın tablonun %99.5'ine dokunduğu ölçüldü. Index'i zorlamak (`enable_seqscan=off`) sorguyu yavaşlatır.
**Doğru refleks:** `EXPLAIN`'de `Heap Blocks` / `Buffers` oku, tablonun toplam sayfasıyla karşılaştır.

#### T2 — Sütuna fonksiyon uygulayıp index bekliyor olmak (SARGable olmayan predicate)

```sql
WHERE lower(ad) = 'x'              -- ✗ (ad) index'i işe yaramaz
WHERE tarih::date = '2026-01-01'   -- ✗ (tarih) index'i işe yaramaz
WHERE tutar + 0 < 5                -- ✗ [SQLite] index'i devre dışı bırakır (§4.3'te bu hile kasten kullanıldı)
```
**Kanıt:** §5 Örnek 8 — 1472 buffer / 37.5 ms vs ifade index'iyle 4 buffer / 0.050 ms.
**Doğrusu:** ifade index'i kur, ya da predicate'i sütuna dokunmayacak şekilde yaz (`tarih >= '2026-01-01' AND tarih < '2026-01-02'`).

#### T3 — Çok sütunlu index'te sütun sırasını rastgele seçmek

**Kanıt:** §5 Örnek 6 — `aktif` tek başına sorgulanırken `(sehir_id, aktif)` vs `(aktif, sehir_id)`: 169 vs 29 buffer; heap sütunu istendiğinde yanlış sıralı index **tamamen terk edildi** (`Seq Scan`).
**Kural:** eşitlik sütunları önce, aralık sütunları sonra; eşitlikler arasında **tek başına sorgulanan** (önek olarak en çok sorguya hizmet eden) sütun en önde. Seçicilik (`n_distinct`) tek başına sırayı belirlemez — sorgu listesine bak.

#### T4 — `SELECT *` yazıp `Index Only Scan` beklemek

**Kanıt:** §5 Örnek 5 — tek sütun eklemek 31 → 6400 buffer (206×). `SELECT *` `Index Only Scan`'i neredeyse her zaman imkânsız kılar.
**Doğrusu:** sadece gereken sütunları seç; gerekiyorsa `INCLUDE` ile index'e taşı.

#### T5 — Her sütuna index atmak

**Kanıt:** §9.4 — 6 index `INSERT`'i 15-20× yavaşlattı, disk tablonun 2 katı oldu. §11'de 4 index tablonun 1.44 katı yer kapladı.
**Doğrusu:** iş yükünden başla, sorgu sorgu tasarla; `pg_stat_user_indexes` ile kullanılmayanı avla (§10.1).

#### T6 — Yinelenen index kurmak

`(a)` ve `(a, b)` birlikte varsa `(a)` **gereksizdir** — geniş index önek aramalarını da karşılar.
**Kanıt:** §10.1'deki tespit sorgusu `idx_dup1 (musteri_id, tarih)` varken `idx_mid (musteri_id)`'yi gereksiz olarak işaretledi.

#### T7 — `pg_stat_user_indexes`'e anlık bakıp "kullanılmıyor" demek

**Kanıt:** `idx_mid`'i bir `Index Only Scan`'de kullandıktan **hemen sonra** `idx_scan = 0` görünüyordu; sonraki kontrolde `1` oldu. İstatistikler asenkron toplanır.
```
--- kullanimdan hemen sonra:   idx_mid | idx_scan=0
--- bir sorgu sonra:           idx_mid idx_scan=1
```
**Doğrusu:** haftalar boyunca gözlem yap, `stats_reset` tarihini kontrol et, ve **tüm replikalarda** bak (read replica'da kullanılan bir index primary'de sıfır görünür).

#### T8 — Canlı tabloya düz `CREATE INDEX` atmak

**Kanıt:** §5 Örnek 10 — `ShareLock` yüzünden başka oturumun `INSERT`'i `lock timeout` ile öldü.
**Doğrusu:** `CREATE INDEX CONCURRENTLY`. Ardından `indisvalid` kontrolü.

#### T9 — Index'in şişmediğini varsaymak

**Kanıt:** §9.5 — tek bir tam `UPDATE` turu index'i 6168 kB → 12 MB yaptı (2×), yaprak yoğunluğu %90 → %73.4'e düştü, parçalanma %50'ye çıktı.
**Doğrusu:** `pgstatindex` ile izle, gerekirse `REINDEX (CONCURRENTLY)`.

#### T10 — `fillfactor` varsayılanıyla ağır `UPDATE` yükü koşmak

**Kanıt:** §9.6 — `fillfactor=100` (varsayılan) ile 300 000 `UPDATE`'in **0**'ı HOT oldu; `fillfactor=70` ile **130 256**'sı HOT oldu.
**Uyarı (dürüst sonuç):** Aynı testte index boyutu iki durumda da 12 MB'a çıktı — HOT mekanizması ölçülebilir şekilde devreye girdi ama bu iş yükünde index büyümesini **engellemedi**.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 Index bir bilgi sızdırma kanalıdır

Index, verinin **sıralı bir kopyasıdır**. Bu, güvenlik açısından iki somut sonuç doğurur:

**(a) Silinen veri index'te kalabilir.** `DELETE` sonrası index girdisi hemen fiziksel olarak yok olmaz (`VACUUM`'a kadar ölü girdi olarak durur). Hassas veriyi (TC kimlik, kart numarası) indekslediysen, o veri silindikten sonra da index sayfalarında ve WAL'da bir süre yaşar. Yedeklerde daha uzun.

**(b) Şifrelenmiş sütunu indekslemek şifrelemeyi anlamsızlaştırabilir.** [PostgreSQL] Deterministik şifrelemeyle şifrelenmiş bir sütuna index koyarsan, index sıralaması ve eşitlik dağılımı **düz metin hakkında bilgi verir** (frekans analizi). Yaygın karşı-desen: hassas sütun için ifade index'i (`CREATE INDEX ON t (hmac(tc_no, key))`) — eşitlik aramasına izin verir, sıralama sızdırmaz.

**(c) Kısmi index bir metadata sızıntısıdır.** `CREATE INDEX ... WHERE durum = 'sorusturma_altinda'` gibi bir tanım, şemayı okuyabilen herkese iş mantığını anlatır. `pg_indexes` çoğu kurulumda `PUBLIC`'e okunabilirdir:

```sql
SELECT indexdef FROM pg_indexes WHERE schemaname='egitim';
```

#### 8.2 Zamanlama kanalı: index varlığı yanıt süresini değiştirir

§5'teki ölçümler bir güvenlik gerçeğini de gösteriyor: index'li arama 0.05 ms, index'siz 37 ms. Bu fark **gözlemlenebilir**. Kimlik doğrulama akışında:

```sql
SELECT id FROM kullanicilar WHERE email = $1;   -- email UNIQUE → index var
```

Var olan e-posta ile var olmayan e-posta arasındaki yanıt süresi farkı, saldırgana **hesap keşfi (account enumeration)** imkânı verir. Index'in kendisi suçlu değil — ama "kullanıcı var mı yok mu" bilgisini süreden okuyabilmek bir tasarım hatasıdır. Savunma uygulama katmanındadır: her iki dalda da sabit iş yap (bulunamayan kullanıcı için de sahte bir parola doğrulaması koştur).

#### 8.3 `CREATE INDEX` bir kullanılabilirlik (availability) riskidir

§5 Örnek 10'daki `ShareLock`, güvenliğin üçüncü ayağı olan **erişilebilirliği** doğrudan tehdit eder. Yetkili ama dikkatsiz bir operatörün canlı tabloya attığı tek bir `CREATE INDEX`, index kurulumu boyunca **tüm yazmaları durdurur** — bu, dışarıdan bir DoS'tan ayırt edilemez. [M09](M09_veri_butunlugu.md) §8.2'deki "yetkili ama dikkatsiz operatör" tehdit modelinin index tarafındaki karşılığı.

**Operasyonel kontrol [PostgreSQL]:** üretimde `lock_timeout` ve `statement_timeout` **oturum varsayılanı** olarak ayarlanmalı, böylece kilit bekleyen bir DDL sonsuza kadar kuyruk büyütmez:

```sql
SET lock_timeout = '3s';        -- kilidi alamazsan vazgeç, kuyruğu bloke etme
CREATE INDEX CONCURRENTLY ...;
```

#### 8.4 Index kaldırmak da bir saldırı yüzeyidir

Bir index'i düşürmek `ALTER`/sahip yetkisi ister ama **geri alınması pahalıdır**: 1M satırlık tabloda index'i düşürmek milisaniyeler sürer, yeniden kurmak saniyeler-dakikalar. Kritik index'i düşüren bir aktör, veritabanını anında kullanılamaz hâle getirebilir (§5 Örnek 9: 0.131 ms → 23.4 ms; üretim ölçeğinde bu, sayfanın açılmaması demek). [M09](M09_veri_butunlugu.md) §8.3'teki en az yetki ilkesi burada da geçerli: uygulama kullanıcısı `INSERT`/`UPDATE` yapabilmeli, şema değiştirememeli.

---

### 9. PERFORMANS BOYUTU

Tüm ölçümler `SET jit = off` ile. **Tezgah uyarısı (proje kuralı):** `test_perf` ve türevleri tamamen shared buffer'da (`shared_buffers = 128 MB`, tezgah 77 MB). Bu, index'in seq scan'e üstünlüğünü **olduğundan az** gösterir — gerçek diskte rastgele okuma cezası çok daha büyüktür, dolayısıyla buradaki kazançlar **alt sınırdır**. İddiaların yapısal ayağı (`Buffers`, `Heap Blocks`, plan düğümü) süreden daha güvenilirdir.

#### 9.1 Kazanç özeti — hangi index deseni ne kadar getirdi

| Desen | Öncesi | Sonrası | Buffer kazancı | Kaynak |
|---|---|---|---|---|
| Sıralama kaçınma (`ORDER BY`+`LIMIT`) | 6512 buf / 65.5 ms | 13 buf / 0.105 ms | **~500×** | §5 Ör. 4 |
| İfade index | 1472 buf / 37.5 ms | 4 buf / 0.050 ms | **~368×** | §5 Ör. 8 |
| FK sütunu (child sorgusu) | 6400 buf / 23.4 ms | 4 buf / 0.131 ms | **~1600×** | §5 Ör. 9 |
| Covering (`INCLUDE`) | 6400 buf / 12.8 ms | 42 buf / 2.2 ms | **~152×** | §5 Ör. 5 |
| Kısmi index (boyut) | 171 sayfa | 29 sayfa | %17 boyut | §5 Ör. 7 |
| Yüksek seçicilikli filtre (%0.1) | 6400 buf (Seq) | 1005 buf | ~6× | §5 Ör. 2-3 |
| Düşük seçicilikli filtre (%50) | — | index kullanılmadı | **kazanç yok** | §5 Ör. 2 |

**Okunması gereken satır son ikisidir.** En büyük kazançlar filtreden değil **sıralama kaçınma, covering ve nokta aramalardan** geliyor. "Index = WHERE'i hızlandırır" indirgemesi, index'in en zayıf kullanımını en tipik sanmak demektir.

#### 9.2 Eşik bir sabit değil — maliyet modelinin çıktısı

§5 Örnek 2'de Bitmap→Seq devrilmesi %38-40'ta oldu. Bu sayı `random_page_cost`'un fonksiyonudur:

```
random_page_cost       | Bitmap->Seq esigi (yaklasik)
1.0                    | %70 civari
1.1                    | %60 civari
2.0                    | %50 civari
4.0                    | %40 civari      ← varsayilan
8.0                    | %30 civari
```

**Yorum:** Monotonik ve keskin. `random_page_cost`, "rastgele bir sayfa okumak sıralı bir sayfa okumaya göre kaç kat pahalı" varsayımıdır. Varsayılan `4`, dönen disk (HDD) çağından kalmıştır. SSD'de gerçekçi değer `1.1`–`2.0`'dır; verinin tamamı RAM'de ise `1.0`'a yaklaşır.

Bu tezgahta veri **zaten RAM'de** ama `random_page_cost = 4` — yani planner index'i olduğundan pahalı sanıyor ve eşiği %40'ta tutuyor. Doğru ayarla (`1.1`) index %60'a kadar kullanılırdı. **Üretim dersi:** SSD üzerinde `random_page_cost = 4` bırakmak, planner'ı sistematik olarak index'ten kaçmaya iter — "index kurdum ama kullanılmıyor" şikâyetlerinin sık ve sessiz nedenidir.

#### 9.3 Ölçek: B-tree logaritmik büyür

§5 Örnek 1'in ölçümünden (1M satır → 3 seviye, yaprak başına 367 girdi, dallanma ~210):

| Satır sayısı | Beklenen seviye | Nokta arama okuması |
|---|---|---|
| 10 000 | 2 | 3 sayfa |
| **1 000 000** (ölçüldü) | **3** | **4 sayfa** |
| 200 000 000 | 4 | 5 sayfa |
| 40 000 000 000 | 5 | 6 sayfa |

Veri 40 000 katına çıkarken maliyet 4'ten 6'ya. Bir index'in "büyük tabloda yavaşlayacağı" endişesi B-tree için temelsizdir; yavaşlayan şey **index'i takip eden heap erişimidir** (§3.2).

#### 9.4 Yazma maliyeti — index sayısının bedeli

200 000 satır `INSERT`, aynı veri, farklı index sayıları, **üç koşum**:

| Tablo | Index | Koşum 1 | Koşum 2 | Koşum 3 | Bant | Oran (bant) |
|---|---|---|---|---|---|---|
| `w0` | yok | 133.9 | 121.6 | 132.2 | 122–134 ms | 1× |
| `w1` | 1 | 410.1 | 315.6 | 594.4 | 316–594 ms | 2.6–4.5× |
| `w3` | 3 | 1320.6 | 1110.2 | 1509.2 | 1110–1509 ms | 9.1–11.4× |
| `w6` | 6 | 2048.2 | 2379.2 | 2052.5 | 2048–2379 ms | 15.3–19.6× |

**Disk maliyeti (aynı tablolar):**
```
 relname |  tablo   | indexler |  toplam
---------+----------+----------+----------
 w0      | 10192 kB | 0 bytes  | 10224 kB
 w1      | 10192 kB | 4408 kB  | 14 MB
 w3      | 10192 kB | 14 MB    | 24 MB
 w6      | 10192 kB | 21 MB    | 31 MB      ← index'ler tablonun 2 KATI
```

**Yorum — [M09](M09_veri_butunlugu.md) denetiminden çıkan metodolojiyi uyguluyorum:**

1. **Payda dar, etki gürültünün çok üstünde.** `w0` bandı 122–134 ms (±%5); `w6` bandı 2048–2379 ms. Etki paydanın saçılmasından **15 kat** büyük. Bu, [M09](M09_veri_butunlugu.md) §9.4'teki `CHECK` ölçümünün **tersi** durumdur: orada etki gürültünün altındaydı ve "ölçülemiyor" demek zorundaydım; burada etki tartışmasız.
2. **Sıralama üç koşumda da kesin monotonik:** `w0 < w1 < w3 < w6`. Yapısal sonuç sağlam.
3. **Çarpanlar bantlı, tek sayı vermiyorum:** 1 index 2.6–4.5×, 3 index 9–11×, 6 index 15–20×.
4. **Karar:** İlk index en pahalı sıçramayı yapar (1× → ~3×), sonrakiler doğrusal ekler. "Bir index daha ekleyelim" kararı bedelsiz değildir; ama okuma tarafındaki kazançlar (§9.1: 150–1600×) genellikle 3-4 index'e kadar bu bedeli fazlasıyla karşılar. Karşılamadığı yer, **hiç okunmayan** index'tir (§10.1).

#### 9.5 Index şişmesi (bloat) ve `REINDEX`

300 000 satır, `idx_bloat (musteri_id)`. Her `UPDATE` indexli sütunu değiştiriyor:

```sql
-- Kurulum (pgstattuple eklentisi gerekir: CREATE EXTENSION pgstattuple;)
CREATE TABLE bloat_t AS SELECT id, musteri_id, tutar FROM siparis WHERE id <= 300000;
CREATE INDEX idx_bloat ON bloat_t (musteri_id);
VACUUM ANALYZE bloat_t;
-- Bir "tam UPDATE turu": indexli sütun her satırda değişir
UPDATE bloat_t SET musteri_id = musteri_id + 1;
-- Ölçüm (her aşamadan sonra tekrarla; en sonda: REINDEX INDEX idx_bloat;)
SELECT pg_size_pretty(pg_relation_size('idx_bloat')) AS index_boyut,
       round((SELECT avg_leaf_density FROM pgstatindex('idx_bloat'))::numeric,1) AS yaprak_yogunlugu,
       round((SELECT leaf_fragmentation FROM pgstatindex('idx_bloat'))::numeric,1) AS parcalanma;
```

| Aşama | Boyut | Yaprak yoğunluğu | Parçalanma |
|---|---|---|---|
| Başlangıç | 6168 kB | %90.0 | %0.0 |
| 1 tam `UPDATE` sonrası | **12 MB** | %73.4 | %50.0 |
| 3 tam `UPDATE` sonrası | **14 MB** | %81.2 | — |
| `REINDEX` sonrası | **6168 kB** | %90.0 | — |

**Yorum:** Tek bir tam `UPDATE` turu index'i **iki katına** çıkardı. Sebep MVCC: `UPDATE` yeni satır versiyonu yazar, yeni `ctid` yeni index girdisi demektir, eski girdi `VACUUM`'a kadar ölü durur. `REINDEX` boyutu ve yoğunluğu **birebir başlangıç değerine** döndürdü — şişme geri kazanılabilir bir kayıptır, kalıcı değil.

Üretimde `REINDEX INDEX CONCURRENTLY` kullanılır (düz `REINDEX` §5 Örnek 10'daki gibi kilitler).

#### 9.6 `fillfactor` ve HOT update — hipotez, test, dürüst sonuç

§9.5'teki şişmenin bir kısmı önlenebilir mi? PostgreSQL'in HOT (Heap-Only Tuple) mekanizması, **indekslenmiş hiçbir sütun değişmemişse ve sayfada yer varsa** yeni versiyonu aynı sayfaya yazar ve index'e **hiç dokunmaz**.

İlk ölçüm şaşırttı: indekslenmemiş sütun (`tutar`) 3 kez güncellendi, 900 000 `UPDATE`'in yalnız **216**'sı HOT oldu. Hipotez: *HOT sayfada boş yer ister; `CREATE TABLE AS` ile dolu paketlenmiş sayfalarda yer yok.* Test:

```sql
CREATE TABLE hot_ff  (id int, musteri_id int, tutar numeric) WITH (fillfactor = 70);
CREATE TABLE hot_100 (id int, musteri_id int, tutar numeric);   -- varsayılan = 100
-- her ikisine 300 000 satır + (musteri_id) index'i, sonra: UPDATE ... SET tutar = tutar + 1
```

| Tablo | `fillfactor` | HOT update | Toplam update | HOT oranı | Index (önce→sonra) |
|---|---|---|---|---|---|
| `hot_ff` | 70 | **130 256** | 300 000 | **%43.4** | 6168 kB → 12 MB |
| `hot_100` | 100 (varsayılan) | **0** | 300 000 | **%0** | 6168 kB → 12 MB |

**Yorum — hipotez doğrulandı, ama sonuç yarım:**

- `fillfactor` HOT'un **anahtarı**: 0 vs 130 256. Mekanizma tartışmasız devreye girdi.
- **Ancak index boyutu iki durumda da 12 MB'a çıktı.** %43 HOT oranı, bu iş yükünde index büyümesini engellemeye yetmedi — kalan %57 non-HOT `UPDATE` index girdisi üretti.
- Dolayısıyla dürüst ifade şudur: *`fillfactor` düşürmek HOT'u mümkün kılar (ölçüldü), ama tek başına şişmeyi çözmez.* Tablo %43 daha az index bakımı yaptı; buna karşılık tablo dosyası daha büyük (18 MB, çünkü sayfalar %70 dolu). Gerçek çözüm HOT + düzenli `autovacuum` birlikte çalışmasıdır.
- **Ne iddia etmiyorum:** "`fillfactor=70` index şişmesini önler." Ölçüm bunu desteklemiyor.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Index sağlık denetimi — devraldığın veritabanına ilk bakış

[M09](M09_veri_butunlugu.md) §10.1'in (constraint denetimi) index karşılığı. Dört sorgu:

**Denetim 1 — hiç kullanılmayan index'ler (yazma maliyeti öde, karşılığı yok):**
```sql
SELECT indexrelname, idx_scan, pg_size_pretty(pg_relation_size(indexrelid)) AS boyut
  FROM pg_stat_user_indexes
 WHERE schemaname = 'test_m10' ORDER BY idx_scan, indexrelname;
```
```
 indexrelname | idx_scan | idx_tup_read |  boyut
--------------+----------+--------------+---------
 idx_mid      |        0 |            0 | 11 MB
 idx_ad       |        1 |            1 | 6184 kB
 idx_ad_lower |        1 |            1 | 6184 kB
```
**T7 uyarısı geçerli:** bu tablodaki `idx_mid | 0`, index'i az önce kullandığımız hâlde göründü — istatistikler asenkron. `idx_scan = 0` bir *aday listesi*dir, karar değil. `PRIMARY KEY`/`UNIQUE` index'leri de bu listede çıkar ama **düşürülemez** (bütünlük kuralı, [M09](M09_veri_butunlugu.md)).

**Denetim 2 — yinelenen (önek ilişkili) index'ler:**
```sql
SELECT a.indexrelid::regclass AS genis, b.indexrelid::regclass AS gereksiz_onek
FROM pg_index a JOIN pg_index b
  ON a.indrelid = b.indrelid AND a.indexrelid <> b.indexrelid
WHERE a.indrelid = 'test_m10.siparis'::regclass
  -- b'nin sutun listesi a'nin BASI mi? Sondaki virgul "1" ile "12"yi ayirir
  AND array_to_string(a.indkey::int2[], ',') || ',' LIKE array_to_string(b.indkey::int2[], ',') || ',%'
  AND NOT b.indisunique                                   -- UNIQUE/PK butunluk kuralidir, dusurulmez
  AND b.indpred IS NULL AND b.indexprs IS NULL            -- kismi / ifade index'leri ayri degerlendirilir
  AND a.indpred IS NULL AND a.indexprs IS NULL
  AND (cardinality(b.indkey::int2[]) < cardinality(a.indkey::int2[])   -- gercek onek
       OR a.indisunique OR b.indexrelid > a.indexrelid);                 -- birebir kopyayi tek kez raporla
```
> **Neden bu kadar koşul?** Önceki sürüm sütun numaralarını virgülsüz metin öneki olarak karşılaştırıyordu: `(c12)` index'i `(c1)`'in "genişi" sayılıyordu (`"11"` metni `"1"` ile başlar) ve `UNIQUE` index'leri de "gereksiz" diye listeliyordu. Düzeltilmiş sorgu PG 17.5'te bu iki yanlış pozitifi üretmiyor. Denetim sorgusunu da bilinen-pozitif **ve bilinen-negatifle** sına ([M09](M09_veri_butunlugu.md)).
```
  genis   | gereksiz_onek
----------+---------------
 idx_dup1 | idx_mid
```
`idx_dup1 (musteri_id, tarih)` varken `idx_mid (musteri_id)` gereksizdir. Doğrulandı: ikinci sorguda planner `idx_dup1`'i seçti (`idx_dup1 idx_scan=1`).

**Denetim 3 — şişmiş index'ler:**
```sql
SELECT indexrelname,
       pg_size_pretty(pg_relation_size(indexrelid)) AS boyut,
       round((pgstatindex(indexrelid::regclass)).avg_leaf_density::numeric,1) AS yaprak_yogunlugu
  FROM pg_stat_user_indexes WHERE schemaname = 'test_m10';
```
Yaprak yoğunluğu %60'ın altındaysa `REINDEX CONCURRENTLY` adayıdır (§9.5'te %90 normal, %73.4 şişmiş).

**Denetim 4 — index'i olmayan FK'lar ([M09](M09_veri_butunlugu.md)'dan devralınan) [PostgreSQL]:**
[M09](M09_veri_butunlugu.md) §10.1'deki sorgu. Çıkan listeyi §5 Örnek 9'un üç sorulu karar kuralıyla filtrele — liste bir hata listesi değil, **ölçekle önem kazanan risk listesi**.

#### 10.2 İş yükünden index'e — tasarım yordamı

Index tasarımı sütundan değil **sorgudan** başlar. §11'de uygulanan beş adım:

```
1. SORGULARI TOPLA        pg_stat_statements ile en pahalı 20 sorgu
                          (çağrı sayısı × ortalama süre — ikisi birlikte)
2. HER SORGUYU AYRIŞTIR   WHERE sütunları (eşitlik / aralık)
                          ORDER BY sütunları (+ yön)
                          SELECT sütunları (covering fırsatı)
3. INDEX ADAYI TÜRET      eşitlikler önce (tek başına sorgulanan en önde)
                          → aralık sütunu
                          → ORDER BY sütunu (yön uyumlu)
                          → gerekiyorsa INCLUDE
4. BİRLEŞTİR              bir index birden çok sorguya hizmet edebilir mi?
                          önek ilişkisi varsa geniş olanı tut (T6)
5. ÖLÇ VE BUDA            öncesi/sonrası EXPLAIN; kazanç yoksa index'i SİL
```

Adım 5 en çok atlanan adımdır. Ölçülmemiş bir index, kanıtlanmamış bir kazanç ve **kanıtlanmış** bir yazma maliyetidir (§9.4).

#### 10.3 Sayfalama (pagination) — index'ten en çok kazanan desen

§5 Örnek 4'te sıralama kaçınmanın ~500× kazandığını ölçtük. Bunun üretimdeki hâli sayfalamadır ve iki yazımı vardır:

```sql
-- ✗ OFFSET: sayfa numarası büyüdükçe lineer yavaşlar (atlanan satırlar da okunur)
SELECT * FROM siparis WHERE musteri_id = $1 ORDER BY tarih DESC LIMIT 20 OFFSET 10000;

-- ✓ Keyset (seek) pagination: son görülen anahtardan devam et — sabit maliyet
SELECT * FROM siparis
 WHERE musteri_id = $1 AND (tarih, id) < ($2, $3)
 ORDER BY tarih DESC, id DESC LIMIT 20;
```

İkincisi `(musteri_id, tarih DESC, id DESC)` index'iyle her sayfa için **aynı** maliyeti öder. `ORDER BY`'a `id` eklenmesi zorunludur: `tarih` tekil değilse sıralama belirsiz kalır ve sayfalar arasında satır kayar/tekrarlar.

**Index yönü uyumu [PostgreSQL]:** `(tarih DESC, id DESC)` index'i `ORDER BY tarih DESC, id DESC` için de, `ORDER BY tarih ASC, id ASC` için de (geriye okuyarak) kullanılabilir. Ama `ORDER BY tarih DESC, id ASC` **karışık yön** ister — bunun için ayrı bir index gerekir. Bu, çok sütunlu index'te yön seçiminin sorgu tarafından belirlendiği anlamına gelir.

---

### 11. MİNİ PROJE

**Görev:** SV4'ün dört sorgulu iş yükünü indeksle. Aşağıdaki çözüm gerçek koşumla doğrulanmıştır.

**Tezgah:** `test_m10_proje.siparis` — 1 000 002 satır, 200 000 farklı müşteri, 5 farklı durum:
```
  satir  | musteri | durum
---------+---------+-------
 1000002 |  200000 |     5

     durum     | count
---------------+--------
 beklemede     | 200000
 iptal         | 200000
 kargolandi    | 200000
 odendi        | 200001
 teslim_edildi | 200001
```

#### Adım 1 — Öncesi ölçüm (yalnız `PRIMARY KEY`)

| Sorgu | Plan düğümü | `Buffers` | Süre |
|---|---|---|---|
| S1 müşteri geçmişi | `Parallel Seq Scan` + `Sort` | 7690 | **15.434 ms** |
| S2 bekleyen panosu | `Parallel Seq Scan` + `top-N heapsort` | 7690 | **28.869 ms** |
| S3 ciro raporu | `Parallel Seq Scan` + `Sort` | 7592 | **23.591 ms** |
| S4 tek sipariş | `Index Scan using siparis_pkey` | 4 | **0.015 ms** |

S1'in planından (dikkat çekici satır):
```
 ->  Parallel Seq Scan on siparis  (cost=0.00..12784.34 rows=2 width=23) (actual time=5.247..11.665 rows=2 loops=3)
       Rows Removed by Filter: 333332
```
**2 satır bulmak için 1 milyon satır okunuyor.** §2'deki hikâyenin ta kendisi.

#### Adım 2 — Tasarım

```sql
-- S1: filtre + sıralamayı TEK index karşılar (tarih DESC, sorgu yönüne uyumlu)
CREATE INDEX idx_musteri_tarih ON siparis (musteri_id, tarih DESC);

-- S2: durum düşük kardinaliteli (5 değer) -> KISMI index; sıralama sütunu içinde
CREATE INDEX idx_bekleyen ON siparis (tarih) WHERE durum = 'beklemede';

-- S3: rapor yalnız (tarih, tutar) istiyor -> covering, Index Only Scan hedefi
CREATE INDEX idx_tarih_tutar ON siparis (tarih) INCLUDE (tutar);

-- S4: yeni index YOK — PK zaten optimal (§ savunma)
```

**Gerekçeler:**

| Index | Hangi sorgu | Rol | Neden bu tasarım |
|---|---|---|---|
| `(musteri_id, tarih DESC)` | S1 | filtre + sıralama | `musteri_id` eşitlik (200 000 farklı değer → çok seçici) önde; `tarih DESC` sorgunun `ORDER BY` yönüne uyumlu, sıralama adımını ortadan kaldırır |
| `(tarih) WHERE durum='beklemede'` | S2 | filtre + sıralama | `durum` 5 değerli — tam index'e koymak yerine kısmi index tablonun %20'sini kapsar; `tarih` içinde olduğu için `ORDER BY` de karşılanır |
| `(tarih) INCLUDE (tutar)` | S3 | covering | Rapor `tarih` ile filtreler, `tutar`'ı toplar. `tutar` filtrelenmiyor → `INCLUDE` doğru araç (T4/§5 Ör. 5) |
| — | S4 | — | PK aramasında 4 buffer / 0.015 ms. Yeni index **saf zarar** olurdu (§9.4 yazma maliyeti, karşılığı sıfır) |

#### Adım 3 — Sonrası ölçüm

| Sorgu | Plan düğümü | `Buffers` | Süre | Kazanç (süre) |
|---|---|---|---|---|
| S1 | `Bitmap Index Scan on idx_musteri_tarih` + `Sort` | **11** | **0.108 ms** | **143×** |
| S2 | `Index Scan using idx_bekleyen` | **52** | **0.149 ms** | **194×** |
| S3 | `Index Only Scan using idx_tarih_tutar`, `Heap Fetches: 0` | **162** | **5.589 ms** | **4.2×** |
| S4 | `Index Scan using siparis_pkey` | 4 | 0.020 ms | değişmedi |

Gerçek plan satırları:
```
### S2
   ->  Index Scan using idx_bekleyen on siparis  (cost=0.29..34001.29 rows=198200 width=18) (actual time=0.020..0.139 rows=50 loops=1)
         Buffers: shared hit=50 read=2
 Execution Time: 0.149 ms

### S3
   ->  Index Only Scan using idx_tarih_tutar on siparis  (cost=0.42..1405.20 rows=39639 width=10) (actual time=0.026..3.080 rows=41100 loops=1)
         Heap Fetches: 0
         Buffers: shared hit=1 read=161
 Execution Time: 5.589 ms
```

#### Adım 4 — Disk maliyeti

```
   indexrelname    |  boyut
-------------------+---------
 siparis_pkey      | 32 MB
 idx_tarih_tutar   | 30 MB
 idx_musteri_tarih | 21 MB
 idx_bekleyen      | 1448 kB      ← en küçük index, en büyük kazanç
```
```
 tablo | indexler
-------+----------
 59 MB | 85 MB          ← index'ler tablonun 1.44 KATI
```

#### Adım 5 — Savunma ve dürüst notlar

**En iyi bayt/kazanç oranı kısmi index'te:** `idx_bekleyen` 1448 kB ile 194× kazandırdı; `idx_tarih_tutar` 30 MB ile 4.2×. Kısmi index, kapsamını daralttığı için hem küçük hem hedefli — düşük kardinaliteli filtre sütunları için doğru araç (§5 Ör. 7).

**S3'ün kazancı neden yalnız 4.2×?** Çünkü rapor 41 100 satırı **toplamak** zorunda; iş miktarı gerçekten büyük. Kazanç `Buffers` tarafında daha net görünüyor: 7592 → 162 (**47×**). Süre kazancının buffer kazancından küçük olması, işin CPU tarafına (toplama, gruplama) kaymasıdır. **Süre tek metrik değildir.**

**S1'de tasarım niyetim tam gerçekleşmedi.** `(musteri_id, tarih DESC)` index'ini sıralamayı ortadan kaldırmak için tasarladım; plan `Bitmap Index Scan` + `Sort` seçti, yani **sıralama yine yapıldı**:
```
Sort Method: quicksort  Memory: 25kB
->  Bitmap Heap Scan on siparis (actual time=0.027..0.068 rows=5 loops=1)
```
Sebebi: bu müşterinin yalnız **5** siparişi var; 5 satırı sıralamak bedava, planner bitmap'i tercih etti ve haklı. Sıralama kaçınma, çok siparişli müşterilerde devreye girer. **Tasarım yanlış değil, ama iddia edilen mekanizma bu satır sayısında çalışmıyor** — planı okumadan "sıralamayı kaldırdım" demek hata olurdu.

**Yazma maliyeti tahmini:** 4 index (PK + 3) → §9.4'ün `w3` satırı (3 index) ile `w6` (6 index) arasında, yani `INSERT` maliyeti index'siz hâlin ~9–15 katı. Bu iş yükünde kabul edilebilir: okuma/yazma oranı yüksek (sipariş bir kez yazılır, geçmiş sayfası defalarca okunur). Yazma-ağır bir tabloda (log, telemetri) aynı karar yanlış olurdu.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M10a](../cevaplar/M10a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1 — Bu sorgu neden yavaş, planı okuyup söyle.** 1M satırlık tabloda şu sorgu 25 ms sürüyor ve planı `Bitmap Heap Scan` gösteriyor, `Heap Blocks: exact=6370`. Tablo 6400 sayfa. Index var ve kullanılıyor. Neden hâlâ yavaş, ne yaparsın?

**S2 — Hatayı bul.** Bir geliştirici şu index'i kurdu ve "kullanılmıyor" diye şikâyet ediyor:
```sql
CREATE INDEX ON siparis (durum, musteri_id, tarih);
-- Şikayet edilen sorgu:
SELECT * FROM siparis WHERE musteri_id = 500 ORDER BY tarih DESC LIMIT 20;
```
İki ayrı sorun var. İkisini de bul, düzeltilmiş index'i yaz, gerekçelendir.

**S3 — İki index, tek karar.** Elinde `(a)` ve `(a, b)` index'leri var. Hangisi silinebilir? Silmeden önce hangi sorguyu koşturarak emin olursun? `pg_stat_user_indexes`'e bakmanın yetmediği durumu açıkla.

**S4 — Motor farkı.** Bu sorgu MySQL'de 0.53 ms, PostgreSQL'de 25.2 ms sürüyor; iki tarafta da aynı index (`tutar`) var ve iki taraf da index'i kullanıyor:
```sql
SELECT tutar, id FROM siparis WHERE tutar BETWEEN 100 AND 120;
```
Farkın mimari nedenini açıkla ve PG tarafında nasıl kapatacağını yaz.

**S5 — Eşik tasarımı.** Ekip "index %10'un üstünde işe yaramaz, o yüzden bu index'i silelim" diyor. Bu cümlenin neden yanlış kurulmuş olduğunu iki farklı ölçümle göster: (a) eşiğin gerçek yerini bul, (b) eşiği kaydıran ayarı bul ve değiştirerek kanıtla.

**S6 — Üretim kararı.** Canlı bir tabloya (50M satır, saniyede 500 `INSERT`) yeni bir index eklemen gerekiyor. Adım adım plan yaz: hangi komut, hangi kilit, ne kadar sürer, başarısız olursa ne temizlemen gerekir, hangi oturum ayarlarını önceden koyarsın?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| B-tree'nin yükseklik/fanout ilişkisini açıklayıp ölçüm yapabiliyorum | ☐ Evet ☐ Hayır | |
| "Satır yüzdesi ≠ sayfa yüzdesi"ni `Heap Blocks` ile kanıtlayabiliyorum | ☐ Evet ☐ Hayır | |
| Üç tarama tipini (Seq/Bitmap/Index) ve seçim nedenlerini ayırt edebiliyorum | ☐ Evet ☐ Hayır | |
| Index'in kullanılmamasının doğru karar olduğu durumu gösterebiliyorum | ☐ Evet ☐ Hayır | |
| `Index Only Scan`'in koşullarını (`Heap Fetches`, visibility map) biliyorum | ☐ Evet ☐ Hayır | |
| `INCLUDE` ile çok sütunlu index arasında seçim yapabiliyorum | ☐ Evet ☐ Hayır | |
| Çok sütunlu index'te sütun sırasını `n_distinct` ile gerekçelendirebiliyorum | ☐ Evet ☐ Hayır | |
| Kısmi ve ifade index'inin ne zaman doğru araç olduğunu biliyorum | ☐ Evet ☐ Hayır | |
| Bir index'in yazma maliyetini ölçüp okuma kazancıyla karşılaştırabiliyorum | ☐ Evet ☐ Hayır | |
| Şişmiş index'i `pgstatindex` ile teşhis edip düzeltebiliyorum | ☐ Evet ☐ Hayır | |
| Canlı tabloya kilitsiz index ekleyebiliyorum ve risklerini biliyorum | ☐ Evet ☐ Hayır | |
| PG/MySQL/SQLite depolama modeli farkının sorgu sonucunu nasıl değiştirdiğini anlatabiliyorum | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım: 4 sorgu, öncesi/sonrası ölçüm, disk maliyeti, savunma | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M10a — İNDEKSLEME: B-TREE VE SEÇİM STRATEJİSİ
──────────────────────────────────────────────────────────────
Temel Kavram     : Index bir kısayol değil, SIRALI BİR KOPYADIR.
                   Kazancı satırları azaltmakla değil, dokunulan
                   SAYFALARI azaltmakla olur.

Anahtar Sözdizimi:
  CREATE INDEX ON t (a, b DESC);          -- sıra: eşitlik önce, aralık sonra
  CREATE INDEX ON t (a) INCLUDE (b);      -- covering; b filtrelenemez
  CREATE INDEX ON t (a) WHERE durum='x';  -- kısmi: küçük + hedefli
  CREATE INDEX ON t (lower(ad));          -- ifade: fonksiyonlu arama
  CREATE INDEX CONCURRENTLY ...;          -- canlı tabloda TEK doğru yol
  ALTER TABLE t SET (fillfactor = 70);    -- HOT update için yer bırak
  REINDEX INDEX CONCURRENTLY ix;          -- şişmeyi geri al

Üçleme          : Seq Scan (>%40) | Bitmap (%1-40) | Index Scan (<%1, ORDER BY)
                  Eşik SABİT DEĞİL: random_page_cost 1.0→%70, 8.0→%30

Altın Kural      : Index'i sütundan değil SORGUDAN tasarla; kurduktan
                   sonra ÖLÇ, kazanç yoksa SİL.

Tuzak            : SELECT * → Index Only Scan'i öldürür (31→6400 buffer).
                   Sütuna fonksiyon → düz index devre dışı (368× buffer).

Ölçüm            : En büyük kazançlar filtreden DEĞİL:
                   ORDER BY+LIMIT ~500× · FK child sorgusu ~1600×
                   covering ~152× · ifade ~368× · %50 filtre: kazanç YOK
                   Bedel: 1 index 2.6-4.5×, 6 index 15-20× yazma (3 koşum)

Motor            : PG heap+ctid (PK bedava DEĞİL) | MySQL clustered
                   (secondary index PK taşır → PK bedava, INCLUDE yok)
                   SQLite INTEGER PK = rowid (ayrı index YOK), WITHOUT ROWID
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL — Indexes (bölümün tamamı):** https://www.postgresql.org/docs/17/indexes.html
  *(§11.3 Multicolumn, §11.5 Combining, §11.8 Partial, §11.9 Index-Only Scans, §11.11 Examining Index Usage)*
- **PostgreSQL — `CREATE INDEX`:** https://www.postgresql.org/docs/17/sql-createindex.html
  *(`CONCURRENTLY` uyarıları, `INCLUDE`, `fillfactor` — "Notes" bölümü)*
- **PostgreSQL — Index Cost Estimation / Planner Cost Constants:** https://www.postgresql.org/docs/17/runtime-config-query.html
  *(`random_page_cost`, `effective_cache_size` — §9.2'deki eşik kaymasının kaynağı)*
- **PostgreSQL — Heap-Only Tuples (HOT):** https://www.postgresql.org/docs/17/storage-hot.html
  *(§9.6'daki `fillfactor` sonucunun mekanizması)*
- **PostgreSQL — `pageinspect`:** https://www.postgresql.org/docs/17/pageinspect.html *(§5 Örnek 1'in aracı)*
- **PostgreSQL — `pgstattuple` / `pgstatindex`:** https://www.postgresql.org/docs/17/pgstattuple.html *(§9.5'in aracı)*
- **PostgreSQL — Visibility Map:** https://www.postgresql.org/docs/17/storage-vm.html
- **MySQL — Clustered and Secondary Indexes:** https://dev.mysql.com/doc/refman/8.4/en/innodb-index-types.html
  *(§4.4'teki "secondary index PK taşır" davranışının resmi açıklaması)*
- **MySQL — `CREATE INDEX` / Functional Key Parts:** https://dev.mysql.com/doc/refman/8.4/en/create-index.html
- **SQLite — Query Planner:** https://www.sqlite.org/optoverview.html
- **SQLite — `WITHOUT ROWID` Tables:** https://www.sqlite.org/withoutrowid.html *(§4.3'ün kaynağı)*
- **SQLite — Partial Indexes:** https://www.sqlite.org/partialindex.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modül boyunca **tek bir index tipi** kullandın: B-tree. Ve B-tree ezici çoğunlukta doğru cevaptır — sıralı, dengeli, hem eşitliğe hem aralığa hem sıralamaya hizmet eder. Ama üç yerde duvara çarptın:

**Birincisi §3.2/§5 Örnek 3.** "%10 satır tablonun %99.5'ine dokunuyor" sonucunun altında bir varsayım vardı: satırlar tabloya **rastgele** dağılmış. Dağılım rastgele olmasaydı — veri fiziksel olarak sıralı olsaydı — aynı sorgu çok az sayfaya dokunurdu. Bu fikri sömüren bir index tipi var: **BRIN**, tablonun blok aralıklarının min/max özetini tutar ve B-tree'nin binde biri boyutta olur. Ama tamamen fiziksel sıralamaya (`correlation`) bağlıdır. Tezgahımızda `musteri.id` için `correlation = 1.0`, `siparis.tarih` için `0.0086` — [M10b](M10b_ozel_index_tipleri.md)'de bu iki sütuna aynı BRIN'i kurup birinin işe yaradığını, diğerinin yaramadığını ölçeceğiz.

**İkincisi §5 Örnek 8.** `lower(ad) = 'x'` için ifade index'i kurdun. Ama `ad LIKE '%4242%'` için ne yapardın? İfade index'i çözmez, B-tree bir öneki olmayan aramayı karşılayamaz. "LIKE '%...%' index kullanamaz" cümlesi bir folklordur ve **pg_trgm** ile çürütülür — [M05](M05_aggregate_group_by.md)'in "HAVING yavaştır", [M07](M07_cte.md)'nin "CTE optimizer fence'tir", [M09](M09_veri_butunlugu.md)'un "CHECK yavaşlatır" serisinin dördüncü halkası.

**Üçüncüsü [M09](M09_veri_butunlugu.md) §5 Örnek 8.** Orada `EXCLUDE USING gist (oda_id WITH =, aralik WITH &&)` yazmıştın ve "GiST" kelimesini açıklamadan geçmiştik. O bir index tipiydi ve çakışma tespitini mümkün kılan şeydi. Aynı şekilde dizi (`array`), `jsonb` ve tam metin araması B-tree'nin tanımı gereği yapamayacağı işlerdir — çünkü B-tree tek bir sıralanabilir değer ister, bu tipler ise **bir satırda birden çok aranabilir öğe** taşır. **GIN** tam bunun için vardır.

**[M10b](M10b_ozel_index_tipleri.md) — Özel Index Tipleri** bu üç duvarı yıkar: Hash, GIN (dizi/`jsonb`/tam metin), GiST (aralık/geometri), BRIN (correlation bağımlılığıyla), SP-GiST, ve `pg_trgm` ile `LIKE '%...%'`. Sonunda bir karar matrisi: veri tipi × sorgu deseni → index tipi. Motor farkı da keskinleşiyor — [MySQL]'de GIN/GiST/BRIN **yoktur** (`FULLTEXT` ve `SPATIAL` ile kısmen karşılanır), [SQLite]'ta FTS5 sanal tablosu vardır.

Sonrasında **[M11](M11_query_planner_explain.md) — Query Planner + EXPLAIN ANALYZE** geliyor ve bu modülde araç olarak kullandığın `EXPLAIN`'i asıl konu hâline getiriyor: maliyet modeli nasıl hesaplar, istatistikler nereden gelir, tahmin (`rows=`) ile gerçek (`actual rows=`) neden ayrışır ve ayrıştığında ne yapılır. §9.2'de `random_page_cost`'u değiştirip eşiği kaydırdığın deney, o modülün ön tadımıydı.

Sıradaki: **[M10b](M10b_ozel_index_tipleri.md) — Özel Index Tipleri (Hash / GIN / GiST / BRIN / pg_trgm)**. Ön koşulu bu modüldür.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)

### ➡️ Sıradaki Modüller
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- [B-tree](../kavramlar/B_tree_Index.md)
- `Seq Scan`
- `Bitmap Index Scan`
- `Index Scan`
- [Index Only Scan](../kavramlar/Index_Only_Scan.md)
- `visibility map`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
