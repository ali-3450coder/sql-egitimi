---
id: M04a
title: "JOIN Mekaniği — Üç Algoritma İçten Dışa"
subtitle: "Hash Join, Nested Loop, Merge Join"
phase: "Faz-2 Çekirdek"
difficulty: ileri
motors: [postgresql, sqlite]
tags:
  - join-algoritmaları
  - hash-join
  - nested-loop
  - merge-join
  - work_mem
  - paralel-plan
  - jit
prereqs: ["[[M03_join_turleri|M03]]", "[[M05_aggregate_group_by|M05]]"]
next: ["[[M04b_planner_secimi|M04b]]"]
kavramlar: ["Hash Join", "Nested Loop", "Merge Join", "work_mem", "Batches", "JIT", "Materialize", "loops"]
ozet: "Merge 39ms / Hash 52ms / NL 66ms ölçümlü karşılaştırma. work_mem merdiveni, diske taşma cezası ~1.7×."
type: modül
---

# MODÜL [M04a](M04a_join_mekanigi.md): JOIN MEKANİĞİ — ÜÇ ALGORİTMA İÇTEN DIŞA
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M03](M03_join_turleri.md) (JOIN Türleri ve Sözdizimi) + [M05](M05_aggregate_group_by.md) (`GROUP BY`/`count` — planlar agrega içerir)
- **Sonraki:** [M04b](M04b_planner_secimi.md) (Planner'ın Seçimi — Cost Model ve Hangisi Ne Zaman Kazanır)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` (`test_perf`, 1M sipariş / 200K müşteri). Ek tezgâh yok; join örnekleri `test_perf` ve `egitim` üzerinde çalışır.
- **Anahtar kavramlar:** Nested Loop, Hash Join (build/probe), Merge Join, `loops` sayacı, `Buckets`/`Batches`/`Memory Usage`, `work_mem` ve diske taşma, `Materialize`, `Rows Removed by Join Filter`, JIT derlemesinin `Execution Time`'a etkisi

> **Bu modül M04'ün birinci yarısıdır.** Burada üç algoritmanın **nasıl çalıştığını** kuruyoruz. *Planner hangisini neden seçiyor* sorusu [M04b](M04b_planner_secimi.md)'nin konusudur; burada algoritmaları elle zorlayarak inceleyeceğiz.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** Üç join algoritmasının adını ve her birinin plan çıktısındaki imzasını.
- **Anlar:** Hash Join'in build/probe fazlarını, Nested Loop'un `loops` sayacını ve Merge Join'in sıralılık zorunluluğunu.
- **Uygular:** `enable_*` bayraklarıyla bir sorguyu üç algoritmaya da zorlar ve planlarını karşılaştırır.
- **Analiz eder:** `Batches: 128` gördüğünde hash tablosunun diske taştığını teşhis eder ve `work_mem` ile ilişkilendirir.
- **Değerlendirir:** `Execution Time`'ın plan düğümlerinin toplamıyla uyuşmadığı bir çıktıyı yorumlar; farkın JIT derlemesinden geldiğini kanıtlar.
- **Yeni durumda üretir:** Verilen bir plan çıktısından algoritmanın hangi fazda ne kadar bellek kullandığını okur.

---

### 2. NEDEN BU MODÜL VAR?

Bir ekip, gece çalışan raporlama sorgusunun bazen 40 saniye bazen 6 dakika sürdüğünü fark etti. Sorgu değişmemişti, veri de kabaca aynıydı. `EXPLAIN ANALYZE` çıktısında tek fark şuydu: iyi günlerde `Batches: 1`, kötü günlerde `Batches: 256`.

Kimse bu satırın ne anlama geldiğini bilmiyordu. Aslında şunu söylüyordu: hash tablosu belleğe sığmadı, diske taştı ve veri 256 parçada işlendi. Çözüm sorguyu yeniden yazmak değil, `work_mem`'i artırmaktı — ama bunu görebilmek için plan çıktısındaki o tek kelimeyi okuyabilmek gerekiyordu.

[M03](M03_join_turleri.md)'te planlarda `Hash Join`, `Nested Loop`, `Materialize` düğümlerini gördük ama içlerine bakmadık. Bu modül o kutuları açar. Plan okumak, satır satır ne olduğunu **mekanik olarak** bilmeden ezber kalır.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

İki tabloyu birleştirmenin üç yolu vardır. Hepsi aynı sonucu üretir; farkları **nasıl** ürettikleridir.

#### 3.1 Nested Loop — iç içe döngü

En basit yöntem, imperatif bir programcının yazacağı şey:

```
dış tablodaki her satır için:
    iç tablodaki her satır için:
        koşul tutuyorsa → çıktıya ekle
```

Maliyeti `|R| × |S|`'dir — eğer iç tarafta **index yoksa**. Index varsa iç tarama `O(log n)`'e düşer ve formül `|R| × log|S|` olur. **Nested Loop'un kaderi bu index'e bağlıdır.**

Plan imzası: iç düğümde `loops=N` — iç taraf **N kez** yeniden tarandı demektir.

#### 3.2 Hash Join — iki faz

```
FAZ 1 (build):  küçük tabloyu tara, birleşme anahtarını hash'leyip
                bellekte bir hash tablosu kur
FAZ 2 (probe):  büyük tabloyu tara, her satırın anahtarını hash'le,
                hash tablosunda karşılığını ara
```

Maliyeti `|R| + |S|` — her tablo **bir kez** okunur. Bu, Nested Loop'un çarpımına karşı doğrusal bir kazançtır.

Şartı vardır: hash tablosu **belleğe sığmalıdır**. Sığmazsa PostgreSQL veriyi *batch*'lere böler, bir kısmını diske yazar ve birden fazla geçiş yapar. Plan bunu `Batches: N` olarak gösterir (§5 Örnek 5).

İkinci şartı: yalnızca **eşitlik** koşullarında çalışır. `a.id > b.id` hash'lenemez.

#### 3.3 Merge Join — iki sıralı liste

İki tarafı da sıralı hale getirip, iki işaretçiyle tek geçişte yürümek:

```
i, j = 0, 0
i ve j sınırda değilken:
    R[i].k < S[j].k → i++
    R[i].k > S[j].k → j++
    eşit → eşleşmeleri üret, ilerle
```

Maliyeti `|R| + |S|` — ama **sıralama maliyeti hariç.** Eğer taraflar zaten sıralıysa (index sırası sayesinde) bu bedava gelir ve Merge Join çok güçlüdür. Değilse plana iki `Sort` düğümü eklenir ve `n log n` maliyeti doğar.

Hash Join gibi Merge Join de PostgreSQL'de **yalnız eşitlik** (`=`, "mergejoinable" operatör) ile çalışır. Aralık koşulu (`<`, `>`, `BETWEEN`) `Merge Cond` olamaz; en fazla bir eşitliğin yanında `Join Filter` olarak taşınır. Hash'ten farkı koşul tipinde değil, **çıktının sıralı gelmesinde**dir (üstteki `ORDER BY`/`GROUP BY` bunu bedava kullanabilir). PG 17.5'te ölçüldü — Hash ve Nested Loop kapatılsa bile:
```
SET enable_hashjoin = off; SET enable_nestloop = off;
EXPLAIN SELECT * FROM a JOIN b ON a.x < b.y;               -- yine Nested Loop (Join Filter)
EXPLAIN SELECT * FROM a JOIN b ON a.x = b.y AND a.x < b.y + 5;
  Merge Join
    Merge Cond: (a.x = b.y)                                 -- esitlik
    Join Filter: (a.x < (b.y + 5))                          -- aralik yalniz filtre
```
(`enable_*=off` bir yasak değil, ağır bir maliyet cezasıdır: tek uygulanabilir yöntem Nested Loop ise planner yine onu seçer.)

#### 3.4 Karşılaştırma

| | Nested Loop | Hash Join | Merge Join |
|---|---|---|---|
| Maliyet | `\|R\| × \|S\|` (index'siz) | `\|R\| + \|S\|` | `\|R\| + \|S\|` + sıralama |
| Bellek | ~yok | hash tablosu | sıralama tamponu |
| Koşul tipi | her türlü | **yalnızca `=`** | **yalnızca `=`** (aralık ancak ek filtre) |
| İlk satır | **hemen** | build bitince | sıralama bitince |
| Güçlü olduğu yer | dar sonuç + index | geniş sonuç | taraflar zaten sıralı |

> **Anahtar sezgi:** Üç algoritma da aynı cevabı verir. Fark, belleği mi yoksa tekrar taramayı mı harcadıklarındadır. Plan okumak, bu takasın hangi yönde yapıldığını görmektir.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Standart, join'in **sonucunu** tanımlar; algoritmayı değil. Üç algoritma da bir implementasyon tercihidir ve SQL'in deklaratif doğasının doğrudan sonucudur ([M01](M01_iliskisel_model.md) §3.5): sen *ne* istediğini söylersin, motor *nasıl*'ı seçer.

#### 4.2 PostgreSQL Davranışı `[PostgreSQL]`

- Üç algoritmayı da uygular; `enable_nestloop`, `enable_hashjoin`, `enable_mergejoin` ile **öğretim amaçlı** devre dışı bırakılabilir.
- Hash Join `work_mem` sınırını aşarsa batch'lere böler (§5 Örnek 5). `work_mem` **bağlantı ve düğüm başına**dır — genel bir havuz değildir (§8).
- Paralel sorgu desteği vardır: `Parallel Hash Join`, `Gather`, `Workers Launched` (§5 Örnek 4).
- `Materialize` düğümü, iç tarafı bir kez okuyup belleğe alarak tekrar taramayı ucuzlatır (§5 Örnek 7).
- **JIT derlemesi** tahmini maliyet `jit_above_cost`'u (varsayılan 100000) aşınca devreye girer ve `Execution Time`'a dahil edilir (§7 Tuzak 1 — bu modülün en sinsi tuzağı).

#### 4.3 SQLite Davranışı `[SQLite]`

SQLite'ta **yalnızca Nested Loop vardır.** Hash Join ve Merge Join implementasyonu yoktur (§5 Örnek 8).

Plan notasyonu bunu doğrudan yansıtır:
- `SCAN t` → dış tablo, bir kez taranıyor
- `SEARCH t USING ...` → iç tablo, index ile aranıyor (yani her dış satır için)

SQLite'ın optimizasyonu **algoritma seçmek** değil, *join sırasını* seçmek ve iç tarafa index bulmaktır. Index yoksa geçici bir tane kurabilir (`AUTOMATIC COVERING INDEX` — [M03](M03_join_turleri.md) Örnek 14'te görmüştük) veya `BLOOM FILTER` ekleyebilir.

Bu bir eksiklik değil, tasarım tercihidir: SQLite gömülü ve tek dosyalıdır; büyük hash tabloları için bellek varsayımı yapmaz.

#### 4.4 MySQL Davranışı `[MySQL]`

✅ **DOĞRULANDI** — MySQL 8.4.10 LTS üzerinde gerçek motorda çalıştırıldı.

MySQL'de **iki** algoritma vardır: Nested Loop ve Hash Join (8.0.18'de eklendi). **Merge Join yoktur.**

`EXPLAIN FORMAT=TREE` PostgreSQL'in plan ağacına en yakın çıktıyı verir:

```sql
EXPLAIN FORMAT=TREE
SELECT count(*) FROM siparisler s JOIN kullanicilar k ON k.id=s.kullanici_id\G
```

```
-> Aggregate: count(0)  (cost=5.75 rows=1)
    -> Nested loop inner join  (cost=4.75 rows=10)
        -> Index scan on s using kullanici_id  (cost=1.25 rows=10)
        -> Single-row covering index lookup on k using PRIMARY (id=s.kullanici_id)  (cost=0.26 rows=1)
```

Birleşme sütununda index olmayınca hash join'e geçer:

```sql
EXPLAIN FORMAT=TREE
SELECT count(*) FROM siparisler s JOIN adresler a ON s.durum=a.baslik\G
```

```
-> Aggregate: count(0)  (cost=5.57 rows=1)
    -> Inner hash join (s.durum = a.baslik)  (cost=4.9 rows=6.67)
        -> Table scan on s  (cost=0.104 rows=10)
        -> Hash
            -> Table scan on a  (cost=0.65 rows=4)
```

**Plan notasyonu karşılaştırması:**

| Kavram | PostgreSQL | MySQL `FORMAT=TREE` | SQLite |
|---|---|---|---|
| Nested Loop | `Nested Loop` | `Nested loop inner join` | `SCAN` + `SEARCH` |
| Hash Join | `Hash Join` | `Inner hash join` | **yok** |
| Merge Join | `Merge Join` | **yok** | **yok** |
| Build tarafı | `Hash` düğümü | `-> Hash` | — |
| Tahmini maliyet | `cost=0.84..32.46` | `cost=4.9` (tek sayı) | gösterilmez |
| Gerçek ölçüm | `EXPLAIN ANALYZE` | `EXPLAIN ANALYZE` (8.0.18+) | `EXPLAIN QUERY PLAN` yalnızca şekil |

**Üç motorun algoritma repertuarı:**

| Motor | Nested Loop | Hash Join | Merge Join |
|---|---|---|---|
| PostgreSQL 17 | ✅ | ✅ (+paralel) | ✅ |
| MySQL 8.4 | ✅ | ✅ | ❌ |
| SQLite 3.52 | ✅ | ❌ | ❌ |

**Pratik sonuç:** §5 Örnek 6'da **Merge Join kazanmıştı** (index sırası sayesinde `Sort` ödemeden). MySQL'de o seçenek yoktur; aynı sorgu Nested Loop veya Hash Join'e düşer. PostgreSQL'de "index sırasını Merge Join'e yedirme" stratejisiyle optimize edilmiş bir sorgu, MySQL'e taşındığında bu kazancı kaybeder.

`work_mem` karşılığı MySQL'de `join_buffer_size`'dır ve hash join bunu aşınca yine diske taşar — mekanizma benzer, ayar adı ve birimi farklıdır.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK PLANLAR

> **Plan okuma 101 — bu modülün ön bilgisi.** M04a/M04b, plan okumayı derinlemesine öğreten [M11](M11_query_planner_explain.md)'den önce gelir. Bu kutu, buradaki planları okumana yetecek kadarını verir:
> - `EXPLAIN sorgu` planı **tahminle** gösterir, sorguyu çalıştırmaz. `EXPLAIN ANALYZE sorgu` sorguyu **gerçekten çalıştırır** ve tahminin yanına gerçek değerleri yazar (bu yüzden `INSERT/UPDATE/DELETE` ile kullanırken `BEGIN; ... ROLLBACK;` içine al).
> - Plan bir **ağaçtır**, içeriden dışarıya (en çok girintili satırdan yukarıya) okunur; her `->` bir düğümdür.
> - `cost=başlangıç..toplam` planner'ın birimsiz maliyet tahmini; `rows=` tahmini satır. `actual time=ilk..son` milisaniye, `rows=` gerçek satır, `loops=` düğümün kaç kez çalıştığı (gerçek toplam ≈ `rows × loops`).
> - `Buffers: shared hit=` önbellekten, `read=` diskten okunan 8 kB'lık sayfa sayısı (`EXPLAIN (ANALYZE, BUFFERS)`).
> - **Index** — bir sütunun sıralı kopyası; `Index Scan` onu kullanır, `Seq Scan` tabloyu baştan sona okur. Ayrıntı: [M10a](M10a_btree_secim_stratejisi.md).
> - **`GROUP BY` / `count`** bazı ölçüm sorgularında geçer: satırları gruplayıp sayar → [M05](M05_aggregate_group_by.md). **`ANALYZE tablo`** planner'ın istatistiğini tazeler ([M04b](M04b_planner_secimi.md)); **`VACUUM`** ölü satırları temizler ([M13b](M13b_mvcc_icten_disa.md)).
> Bu modülde senden beklenen: düğüm adını, `rows`/`loops`'u ve `Buckets/Batches/Memory`'yi okumak. Geri kalanı M11'in işidir.

> Bu modülden itibaren ölçümler **`test_perf` tezgâhında** yapılır: 200.000 müşteri, 1.000.000 sipariş, ~77 MB.
> Kurulum: `psql -d sql_egitim -f seed/perf_harness.sql` (~1.2 saniye)
>
> **Neden:** `egitim` şeması 10 satırlıktır; o ölçekte tüm süreler ~0.07 ms gürültüsünde kalır ve algoritmalar karşılaştırılamaz. Küçük veri *şekilleri* göstermek için, büyük veri *maliyetleri* ölçmek için kullanılır.

#### Örnek 1 — Nested Loop'un anatomisi (küçük veri)

Algoritmayı zorlayarak izole edelim:

```sql
SET enable_hashjoin=off; SET enable_mergejoin=off;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT * FROM adresler a JOIN siparisler s ON s.adres_id=a.id;
```

```
 Nested Loop (actual rows=7 loops=1)
   Join Filter: (a.id = s.adres_id)
   Rows Removed by Join Filter: 18
   ->  Seq Scan on siparisler s (actual rows=10 loops=1)
   ->  Materialize (actual rows=2 loops=10)
         ->  Seq Scan on adresler a (actual rows=4 loops=1)
 Execution Time: 0.043 ms
```

**Plan yorumu — satır satır:**

- **`loops=10`** — iç taraf (adresler) **10 kez** işlendi, dış tablodaki her satır için bir kez. Nested Loop'un imzası budur.
- **`Rows Removed by Join Filter: 18`** — algoritmanın gerçek maliyeti burada görünür. 10 dış satır × 4 iç satır = 40 karşılaştırma yapıldı; 7'si eşleşti, 18'i elendi (kalan 15'i erken çıkışlarla hiç değerlendirilmedi). **Bu sayı büyükse Nested Loop yanlış seçimdir.**
- **`Materialize (actual rows=2 loops=10)`** — `actual rows=2` bir *ortalamadır*: 10 geçişte toplam ~20 satır üretildi. İç taraf her seferinde baştan taranmadı, bir kez okunup belleğe alındı (Örnek 7).

#### Örnek 2 — Hash Join'in anatomisi

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT * FROM adresler a JOIN siparisler s ON s.adres_id=a.id;
```

```
 Hash Join (actual rows=7 loops=1)
   Hash Cond: (s.adres_id = a.id)
   ->  Seq Scan on siparisler s (actual rows=10 loops=1)      ← PROBE tarafı
   ->  Hash (actual rows=4 loops=1)                           ← BUILD tarafı
         Buckets: 1024  Batches: 1  Memory Usage: 9kB
         ->  Seq Scan on adresler a (actual rows=4 loops=1)
 Execution Time: 0.020 ms
```

**Plan yorumu:**

- **`Hash` düğümünün altındaki taraf = build tarafı.** Planner **küçük** tabloyu (adresler, 4 satır) seçti — hash tablosu ne kadar küçükse o kadar iyi.
- **Her iki tarafta da `loops=1`.** Nested Loop'un aksine hiçbir tablo tekrar taranmadı. Hash Join'in temel kazancı budur.
- **`Buckets: 1024`** — hash tablosundaki kova sayısı (2'nin kuvveti olarak yuvarlanır).
- **`Batches: 1`** — ✅ her şey belleğe sığdı, disk kullanılmadı. **Bu satır bu modülün en önemli teşhis aracıdır.**
- **`Memory Usage: 9kB`** — hash tablosunun gerçek boyutu.

#### Örnek 3 — Merge Join'in anatomisi

```sql
SET enable_hashjoin=off;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT * FROM adresler a JOIN siparisler s ON s.adres_id=a.id;
```

```
 Merge Join (actual rows=7 loops=1)
   Merge Cond: (a.id = s.adres_id)
   ->  Sort (actual rows=4 loops=1)
         Sort Key: a.id
         Sort Method: quicksort  Memory: 25kB
         ->  Seq Scan on adresler a (actual rows=4 loops=1)
   ->  Sort (actual rows=8 loops=1)
         Sort Key: s.adres_id
         Sort Method: quicksort  Memory: 25kB
         ->  Seq Scan on siparisler s (actual rows=10 loops=1)
 Execution Time: 0.059 ms
```

**Plan yorumu:**

- **İki `Sort` düğümü** eklendi — Merge Join'in bedeli. Taraflar sıralı gelmediği için önce sıralanmaları gerekti.
- `Sort Method: quicksort` ve `Memory: 25kB` — [M02](M02_select_temelleri.md) Örnek 13'te `LIMIT` ile `top-N heapsort`'a geçişini görmüştük; aynı mekanizma.
- Sağdaki `Sort` **8 satır** üretti, altındaki `Seq Scan` 10 satır okudu: NULL `adres_id`'li 2 satır sıralama öncesi elendi.
- Üç algoritma üç farklı süre verdi (0.043 / 0.020 / 0.059 ms) — **ama bu ölçekte bu sayılar gürültüdür**, karşılaştırma için kullanılamaz. Gerçek ölçüm Örnek 4'te.

#### Örnek 4 — Büyük veride Hash Join (ve paralellik)

```sql
SET jit=off;   -- ölçüm hijyeni, gerekçesi §7 Tuzak 1
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id=s.musteri_id;
```

```
 Finalize Aggregate (actual rows=1 loops=1)
   ->  Gather (actual rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1 loops=3)
               ->  Parallel Hash Join (actual rows=333333 loops=3)
                     Hash Cond: (s.musteri_id = m.id)
                     ->  Parallel Seq Scan on siparis s (actual rows=333333 loops=3)
                     ->  Parallel Hash (actual rows=66667 loops=3)
                           Buckets: 262144  Batches: 1  Memory Usage: 9920kB
                           ->  Parallel Seq Scan on musteri m (actual rows=66667 loops=3)
 Execution Time: 51.715 ms
```

**Plan yorumu — `loops` burada farklı anlama geliyor:**

- **`Workers Launched: 2`** + ana süreç = **3 işçi.** `loops=3` bu sefer "iç taraf 3 kez tarandı" demek **değil**; "bu düğüm 3 paralel işçide çalıştı" demek.
- **`actual rows=333333 loops=3`** → toplam 333.333 × 3 ≈ 1.000.000. **Paralel planlarda `rows` işçi başına ortalamadır; toplamı bulmak için `loops` ile çarpılır.** Bu, plan okumanın en sık yapılan hatasıdır.
- `Buckets: 262144` (küçük veride 1024'tü), `Memory Usage: 9920kB` (9 kB'dı) — hash tablosu veriyle birlikte büyüdü.
- **`Batches: 1`** — 200.000 satırlık build tarafı hâlâ belleğe sığdı.

#### Örnek 5 — `work_mem` ve diske taşma ★★

Aynı sorgu, tek fark `work_mem`:

```sql
SET work_mem = '64kB';
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id=s.musteri_id;
```

```
                     ->  Parallel Hash (actual rows=66667 loops=3)
                           Buckets: 4096  Batches: 128  Memory Usage: 128kB
 Execution Time: 90.416 ms
```

```sql
SET work_mem = '256MB';
-- aynı sorgu
```

```
                     ->  Parallel Hash (actual rows=66667 loops=3)
                           Buckets: 262144  Batches: 1  Memory Usage: 9920kB
 Execution Time: 53.334 ms
```

**Ölçüm** (her değer `SET jit=off` ile, 3 çalıştırmanın medyanı — gerekçesi §7 Tuzak 1):

| `work_mem` | Buckets | **Batches** | Memory | Süre |
|---|---|---|---|---|
| 64 kB | 4.096 | **128** | 128 kB | **90.4 ms** |
| 256 MB | 262.144 | **1** | 9.920 kB | **53.3 ms** |

Ara değerler de ölçüldü — bölünme kademeli:

| `work_mem` | Batches | Süre |
|---|---|---|
| 4 MB | 1 | 60.4 ms |
| 1 MB | 8 | 68.9 ms |
| 256 kB | 32 | 70.6 ms |
| 64 kB | 128 | 94.1 ms |

**Plan yorumu — §2'deki gece raporu hatası tam olarak buydu:**

`work_mem` 64 kB'ye düşürüldüğünde hash tablosu belleğe sığmadı. PostgreSQL veriyi **128 batch'e** böldü: build tarafının çoğunu geçici dosyalara yazdı, sonra probe tarafını 128 kez dolaştı. Sonuç **~1.7 kat yavaşlama.**

Ara ölçümler bölünmenin kademeli olduğunu gösteriyor: `work_mem` yarıya inince batch sayısı kabaca ikiye katlanıyor. Ama **süre doğrusal artmıyor** — 1 MB (8 batch) ile 256 kB (32 batch) arasında fark küçük, asıl sıçrama 64 kB'de geliyor. Batch sayısı bir *maliyet göstergesi*dir, maliyetin kendisi değil.

Dikkat: `Memory Usage: 128kB` **64 kB'den büyük.** Bu bir çelişki değil — `work_mem` her batch için geçerlidir ve hash tablosunun meta yapıları ayrıca yer kaplar. `work_mem`'i aşılmaz bir tavan değil, bir *hedef* olarak oku.

**Teşhis kuralı:** Plan çıktısında **`Batches: 1`'den büyük** bir sayı görürsen, o sorgu diske taşıyor demektir. Çözüm genelde sorguyu yeniden yazmak değil, `work_mem`'i o oturum için yükseltmektir — ama önce §8'i oku, bu ayarın çarpan etkisi vardır.

#### Örnek 6 — Büyük veride Merge Join ve Nested Loop

```sql
SET enable_hashjoin=off;   -- Merge Join'e zorla
```

```
               ->  Merge Join (actual rows=333333 loops=3)
                     Merge Cond: (s.musteri_id = m.id)
                     ->  Parallel Index Only Scan using siparis_musteri_id_idx on siparis s (actual rows=333333 loops=3)
                           Heap Fetches: 0
                     ->  Index Only Scan using musteri_pkey on musteri m (actual rows=199912 loops=3)
                           Heap Fetches: 0
 Execution Time: 37.204 ms
```

**Plan yorumu — `Sort` düğümü YOK:** Örnek 3'te iki `Sort` vardı, burada hiç yok. Çünkü planner her iki tarafı da **index sırasında** okudu; index zaten sıralıdır. Merge Join'in en güçlü olduğu senaryo budur — sıralama bedavaya gelir ve bu sorguda **kazanmasının sebebi** tam olarak budur.

`Heap Fetches: 0` — `Index Only Scan` gerçekten yalnızca index'ten okudu, tablo sayfalarına hiç gitmedi. ⚠️ Bu değer ortama bağlıdır: tablo yeni yazılmışsa görünürlük haritası (visibility map) henüz güncel olmaz ve `Heap Fetches` milyonlarca çıkabilir. Nitekim bu modülü hazırlarken ilk ölçümde `1000000` ve `599735` görülmüş, `VACUUM` sonrası sıfıra inmiştir. Kendi ortamında farklı görürsen bu bir hata değildir — mekanizması [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)/[M11](M11_query_planner_explain.md)'in konusu.

```sql
SET enable_hashjoin=off; SET enable_mergejoin=off; SET enable_material=off;   -- Nested Loop'a zorla
```

```
               ->  Nested Loop (actual rows=333333 loops=3)
                     ->  Parallel Index Only Scan using musteri_pkey on musteri m (actual rows=66667 loops=3)
                     ->  Index Only Scan using siparis_musteri_id_idx on siparis s (actual rows=5 loops=200000)
                           Index Cond: (musteri_id = m.id)
 Execution Time: 65.294 ms
```

**Plan yorumu:** **`loops=200000`** — iç taraf iki yüz bin kez tarandı! Her taramada `actual rows=5` (her müşterinin 5 siparişi). Index olmasaydı bu sorgu dakikalar sürerdi; index sayesinde 65 ms'de bitti.

**Üç algoritmanın ölçülmüş yarışı** (aynı sorgu, 1M ⋈ 200K, **hepsi `SET jit=off` ile**, 3 çalıştırmanın medyanı):

| Algoritma | Süre | Oran |
|---|---|---|
| **Merge Join** (index sırası) | **37.2 ms** | **1×** |
| Parallel Hash Join | 51.7 ms | 1.4× |
| Nested Loop (index'li) | 65.3 ms | 1.8× |

**Bu tablo ilk yazdığımdan farklı — ve fark öğreticidir.** İlk ölçümümde Hash Join'i 55 ms, Merge'i 91 ms, Nested Loop'u 106 ms bulmuştum ve "Hash kazandı" diye yazmıştım. **Yanlıştı.** Merge ve Nested Loop ölçümlerini `enable_*` bayraklarıyla almıştım; o bayraklar maliyeti şişirip JIT derlemesini tetikliyor ve süreye ~30-40 ms ekliyor (§7 Tuzak 1). `SET jit=off` ile temiz ölçünce **sıralama tersine döndü.**

Yani bu modülün kendi tuzağı, modülün yazarını yakaladı. Ders şudur: **`enable_*` ile alınan her süre ölçümü `jit=off` gerektirir**, yoksa karşılaştırdığın şey algoritmalar değil derleyicidir.

Gerçek sonuç: bu sorguda **Merge Join kazandı**, çünkü her iki taraf da index sırasında okunabildi ve sıralama bedavaya geldi (`Sort` düğümü yok). **Ama bu da evrensel bir kural değildir** — Örnek 9'da tablo tamamen tersine dönüyor. Hangisinin ne zaman kazandığı [M04b](M04b_planner_secimi.md)'nin tamamıdır.

#### Örnek 7 — `Materialize` ne işe yarar?

[M01](M01_iliskisel_model.md) ve [M03](M03_join_turleri.md)'te bu düğümü gördük, hiç açıklamadık:

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF) SELECT count(*) FROM adresler CROSS JOIN siparisler;
```

```
   ->  Nested Loop (actual rows=40 loops=1)
         ->  Seq Scan on siparisler (actual rows=10 loops=1)
         ->  Materialize (actual rows=4 loops=10)
               ->  Seq Scan on adresler (actual rows=4 loops=1)
```

```sql
SET enable_material=off;   -- aynı sorgu
```

```
   ->  Nested Loop (actual rows=40 loops=1)
         ->  Seq Scan on adresler (actual rows=4 loops=1)
         ->  Seq Scan on siparisler (actual rows=10 loops=4)
```

**Plan yorumu — farkı `loops` satırında ara:**

- **`Materialize` ile:** altındaki `Seq Scan` **`loops=1`** — tablo **bir kez** okundu, sonucu belleğe alındı. `Materialize` düğümü o belleği 10 kez sundu.
- **`Materialize` olmadan:** `Seq Scan on siparisler` **`loops=4`** — tablo **dört kez** baştan tarandı.

`Materialize`, Nested Loop'un iç tarafını tekrar tekrar okumak yerine bir kez okuyup önbelleğe alan bir tampondur. Bellek karşılığında I/O tasarrufu — klasik bir takas. Planner iç taraf küçükse ve çok kez taranacaksa ekler.

#### Örnek 8 — SQLite: tek algoritma `[SQLite]`

```sql
EXPLAIN QUERY PLAN SELECT * FROM adresler a JOIN siparisler s ON s.adres_id=a.id;
```

```
|--SCAN s
`--SEARCH a USING INTEGER PRIMARY KEY (rowid=?)
```

```sql
EXPLAIN QUERY PLAN SELECT * FROM adresler CROSS JOIN siparisler;
```

```
|--SCAN adresler
`--SCAN siparisler
```

```sql
EXPLAIN QUERY PLAN
SELECT * FROM kullanicilar k JOIN siparisler s ON s.kullanici_id=k.id
                             JOIN siparis_kalemleri sk ON sk.siparis_id=s.id;
```

```
|--SCAN sk
|--SEARCH s USING INTEGER PRIMARY KEY (rowid=?)
`--SEARCH k USING INTEGER PRIMARY KEY (rowid=?)
```

**Yorum — üç plan, tek algoritma:**

Hiçbirinde `HASH` veya `MERGE` yok. SQLite'ta **yalnızca Nested Loop vardır.** Notasyonu okumak kolaydır:

- **`SCAN t`** = dış tablo, bir kez taranıyor
- **`SEARCH t USING ...`** = iç tablo, her dış satır için index'le aranıyor
- **`SCAN` + `SCAN`** = iki taraf da taranıyor → index yok → kartezyen (üçüncü plandaki `CROSS JOIN`)

SQLite'ın optimizasyonu algoritma seçmek değil, **join sırasını** seçmek ve iç tarafa index bulmaktır. Üçüncü planda `sk`'yi dış tablo seçmesi bunun örneğidir.

**Pratik sonuç:** PostgreSQL'de Hash Join'e güvenerek yazdığın büyük bir analitik sorgu, SQLite'ta Nested Loop'a düşer ve tamamen farklı ölçeklenir. Motor değiştirirken plan varsayımlarını da taşımak zorundasın.

#### Örnek 9 — Nested Loop'un kazandığı senaryo

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT * FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id=s.musteri_id
WHERE s.musteri_id = 42;
```

```
 Nested Loop (actual rows=5 loops=1)
   ->  Index Scan using musteri_pkey on musteri m (actual rows=1 loops=1)
         Index Cond: (id = 42)
   ->  Index Scan using siparis_musteri_id_idx on siparis s (actual rows=5 loops=1)
         Index Cond: (musteri_id = 42)
 Execution Time: 0.017 ms
```

**Plan yorumu:** Örnek 6'da aynı tablolarda Nested Loop 105 ms sürmüştü; burada **0.017 ms**. Fark sonuç kümesinin genişliğinde: orada 1 milyon satır, burada 5.

`loops=1` — iç taraf yalnızca bir kez, o da index'le tarandı. Hash Join burada 200.000 satırlık bir hash tablosu kurup 5 satır için kullanacaktı; saçma olurdu.

**Ders:** "Hash Join daha hızlıdır" gibi bir kural yoktur. Doğru soru *"sonuç kümesi ne kadar geniş?"*tir. [M04b](M04b_planner_secimi.md) bunu cost model üzerinden sistemleştirir.

---

### 6. LABORATUVAR — SV1 → SV4

*(Faz profili: Çekirdek → Laboratuvar ★★★★☆)*

**Ön koşul:** `psql -d sql_egitim -f seed/perf_harness.sql`

#### SV1 — Çalıştır & Gözlemle

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id=s.musteri_id;
```

**Gözlem soruları:** `Batches` kaç? `Memory Usage` ne? `Workers Launched` kaç ve `actual rows=333333 loops=3` toplamda kaç satır eder?

#### SV2 — Modifiye Et & Hipotez Kur

`work_mem`'i kademeli düşür ve her adımda `Batches`/`Memory Usage`/süreyi kaydet:

```sql
SET work_mem='4MB';   -- sonra 1MB, 256kB, 64kB
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id=s.musteri_id;
```

**Hipotez kontrolü:** `Batches` hangi eşikte 1'den büyük oldu? Batch sayısı ile süre arasındaki ilişki doğrusal mı? `Memory Usage`'ın `work_mem`'i aşabildiğini gördün mü — neden?

#### SV3 — Sıfırdan Yaz

1. Aynı sorguyu üç algoritmaya da zorla, üç planı yan yana koy. Her birinde `loops` değerlerini karşılaştır.
2. Merge Join'i **`Sort` düğümü olacak** şekilde çalıştır. (İpucu: index'in işe yaramayacağı bir sütundan join'le veya `enable_indexscan=off` ekle.) Örnek 6'da neden `Sort` yoktu?
3. `Materialize`'i olan ve olmayan bir Nested Loop üret; iç taraftaki `loops` farkını göster.
4. `Rows Removed by Join Filter` değerini **büyük** çıkaran bir sorgu yaz. Bu sayı neyi ölçüyor?
5. Bir sorgu bul ki Nested Loop, Hash Join'i **yensin.** (İpucu: Örnek 9.) Ölçümle kanıtla.

#### SV4 — Üretim Senaryosu `[ZORUNLU]`

**Senaryo:** §2'deki gece raporu sana devredildi. Sorgu bazen 2 kat yavaşlıyor.

```sql
SELECT m.sehir_id, count(*), sum(s.tutar)
FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id = s.musteri_id
GROUP BY m.sehir_id;
```

**Görevler:**
1. Sorguyu `work_mem='64kB'` ve `work_mem='256MB'` ile çalıştır. `Batches`, `Memory Usage` ve süreyi tablola.
2. Yavaşlamanın **kök nedenini** plan çıktısından tek bir satırla göster.
3. `work_mem`'i artırmak çözüm mü? **Riskini §8'e dayanarak savun** — 200 eşzamanlı bağlantıda ne olur?
4. `GROUP BY` de bellek kullanır (`HashAggregate`). Planda onun da batch'e bölündüğünü görebiliyor musun? Aynı `work_mem` ikisi arasında nasıl paylaşılıyor?
5. **Tuzak avı:** Sorguyu `SET enable_hashjoin=off` ile çalıştır ve `Execution Time`'ı not et. Sonra `SET jit=off` ekleyip tekrarla. Aradaki farkı §7 Tuzak 1'e dayanarak açıkla.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — `enable_*` bayrakları `Execution Time`'ı zehirler ★★

Bu modülü hazırlarken **kendi ölçümümde** yakalandığım tuzak. Örnek 9'daki sorguyu Hash Join'e zorlamaya çalıştım:

```sql
SET enable_nestloop=off; SET enable_indexscan=off; SET enable_indexonlyscan=off;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT * FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id=s.musteri_id WHERE s.musteri_id=42;
```

```
 Nested Loop (actual time=67.924..67.950 rows=5 loops=1)
   Buffers: shared hit=12
   ->  Bitmap Heap Scan on siparis s (actual time=0.046..0.063 rows=5 loops=1)
   ->  Materialize (actual time=0.006..0.007 rows=1 loops=5)
 Execution Time: 77.491 ms
```

**Çelişki:** Plan yalnızca **12 buffer** okuyor, çocuk düğümler **0.06 ms**'de bitiyor, ama `Execution Time: 77.5 ms`. Zaman plan düğümlerinde değil. Nerede?

Teşhis:

```sql
-- Bayraksız tahmini maliyet
Nested Loop  (cost=0.84..32.46 rows=5 width=41)
-- Bayraklarla
Nested Loop  (cost=10000000008.89..10000000032.61 rows=5 width=41)

SHOW jit_above_cost;  →  100000
```

**Mekanizma:** `enable_*=off` bir yasak değildir; ilgili düğüme **10 milyar** maliyet cezası ekler. Bu şişmiş tahmin `jit_above_cost` eşiğini (100.000) aşar ve PostgreSQL sorguyu **JIT ile derler.** LLVM derlemesi ~77 ms sürer ve `Execution Time`'a dahil edilir — 0.09 ms'lik gerçek iş için.

**Kanıt:**

| Ayar | Execution Time |
|---|---|
| `enable_*=off` (JIT açık) | **85.1 ms** |
| `enable_*=off` + `SET jit=off` | **0.092 ms** |

**925 kat fark**, ve tamamı derleme. Ayrıca bayraklar planı bile değiştirmedi — PostgreSQL yine Nested Loop seçti, çünkü ceza yasak değildir; alternatif yoksa cezalı düğüm yine kullanılır.

**Kural:** `enable_*` bayraklarıyla ölçüm yaparken **her zaman `SET jit=off` ekle.** Bu bayraklar öğrenme aracıdır; ürettikleri *plan şekli* güvenilir, ürettikleri *süre* değildir.

**Genel ders:** `Execution Time`, düğüm sürelerinin toplamından belirgin şekilde büyükse, zaman plan dışındadır — JIT, trigger veya planlama. Önce `BUFFERS` ile gerçek I/O'ya bak; küçükse zaman hesaplamada değildir.

#### Tuzak 2 — Paralel planlarda `rows`'u toplam sanmak

```
Parallel Hash Join (actual rows=333333 loops=3)
```

**Yanlış okuma:** "333.333 satır döndü." **Doğrusu:** işçi başına ortalama 333.333 × 3 işçi ≈ 1.000.000.

**Kural:** Paralel planda gerçek satır sayısı `rows × loops`'tur.

#### Tuzak 3 — `Batches: N` satırını atlamak

**Neden yanlış:** Sorgu "çalışıyor" ama diske taşıyor; yavaşlama sessizdir (Örnek 5: 2 kat).

**Doğrusu:** Yavaş bir join gördüğünde ilk bakılacak yer `Batches`'tir.

#### Tuzak 4 — `work_mem`'i global olarak yükseltmek

```sql
ALTER SYSTEM SET work_mem = '256MB';   -- ❌ tehlikeli
```

**Neden yanlış:** `work_mem` **bağlantı ve düğüm başınadır**; 200 bağlantı × birkaç düğüm = onlarca GB (§8).

**Doğrusu:** Yalnızca ihtiyacı olan oturumda `SET LOCAL work_mem`.

#### Tuzak 5 — Küçük veride algoritma karşılaştırmak

Örnek 1-3'te üç algoritma 0.043 / 0.020 / 0.059 ms verdi. **Bu sayılardan sonuç çıkarılamaz** — hepsi ölçüm gürültüsü.

**Doğrusu:** Şekil için küçük veri, süre için `test_perf` tezgâhı.

#### Tuzak 6 — `loops=1` görüp "tek geçiş" sanmak (paralel planda)

Paralel planda `loops=3` işçi sayısıdır, tekrar tarama değil. İki anlamı ayırt etmek için `Workers Launched` satırına bak.

---

### 8. GÜVENLİK GÖZÜYLE

*(Faz profili: Çekirdek → ★★★☆☆)*

Bu modülün güvenlik boyutu **kaynak tükenmesidir** — gizlilik değil, erişilebilirlik.

#### 8.1 `work_mem` çarpan etkisi

`work_mem` sunucu geneli bir havuz **değildir**. Sınır şudur:

```
en kötü durum bellek ≈ work_mem × eşzamanlı_bağlantı × sorgu_başına_bellek_düğümü
```

Örnek 5'te `work_mem='256MB'` sorguyu 2 kat hızlandırdı. Cazip görünür. Ama:

- 200 eşzamanlı bağlantı × 256 MB = **51 GB** — ve bu, sorgu başına *tek* düğüm varsayımıyla.
- Gerçek sorgularda birden fazla bellek düğümü olur. **Ölçüldü** — tek bir raporlama sorgusunun planı:

```sql
SET work_mem='4MB';
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT m.sehir_id, count(*), sum(s.tutar)
FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id=s.musteri_id
GROUP BY m.sehir_id ORDER BY sum(s.tutar) DESC;
```

```
Sort  ...  Sort Method: quicksort  Memory: 64kB              ← 1. bellek düğümü
  -> Finalize GroupAggregate
       -> Sort  ...  Memory: 126kB                            ← 2. (her işçide ayrı)
            Worker 0: Memory: 126kB
            Worker 1: Memory: 126kB
            -> Partial HashAggregate
                 Batches: 1  Memory Usage: 577kB              ← 3. (her işçide ayrı)
                 Worker 0: Memory Usage: 577kB
                 Worker 1: Memory Usage: 577kB
                 -> Parallel Hash Join
                      -> Parallel Hash
                           Buckets: 262144  Batches: 1  Memory Usage: 9920kB   ← 4.
```

**Tek sorgu, dört ayrı bellek düğümü** (2 × `Sort`, `HashAggregate`, `Hash`) ve üçü **her işçide ayrı ayrı**. Toplam ~10.7 MB — `work_mem` 4 MB olarak ayarlanmışken. Yani gerçek tüketim `work_mem`'in katlarıdır, kendisi değil.

- Paralel sorguda **her işçi kendi payını** alır (yukarıda `Worker 0`/`Worker 1` satırları).

Sonuç: `ALTER SYSTEM SET work_mem` ile yapılan iyi niyetli bir "optimizasyon", yoğun saatte OOM-killer'ın PostgreSQL'i sonlandırmasıyla biter. **Saldırgana gerek yok; bunu ekibin kendisi yapar.**

**Savunma:** `work_mem`'i global değil oturum bazında (`SET LOCAL`) yükselt; kritik raporlar için ayrı bir rol/bağlantı havuzu tanımla ve `ALTER ROLE rapor SET work_mem` ile sınırla.

#### 8.2 Pahalı sorgu = hizmet kesintisi

Nested Loop'un index'siz maliyeti `|R| × |S|`'dir. Kullanıcı girdisiyle şekillenen bir arama endpoint'i, filtreyi index'siz bir sütuna kaydırabilirse (`WHERE lower(ad) LIKE ...` — [M02](M02_select_temelleri.md) §10 Desen 3'teki *sargability* sorunu), saldırgan tek istekle CPU'yu dakikalarca meşgul edebilir. Bu, klasik bir **algoritmik karmaşıklık saldırısıdır** ve kimlik doğrulama gerektirmeyen arama uçlarında en yaygın halidir.

Tuzak 1'de gördüğümüz JIT etkisi bunu büyütür: pahalı *tahmin edilen* sorgular derleme maliyeti de öder.

**Ölçüldü** — `test_perf.musteri` (200.000 satır) üzerinde aynı mantıksal filtre, iki yazımla:

```sql
SELECT count(*) FROM test_perf.musteri WHERE id = 12345;          -- sargable
--  Index Only Scan using musteri_pkey ... Execution Time: 0.063 ms

SELECT count(*) FROM test_perf.musteri WHERE id::text = '12345';  -- ifadeye sarılmış
--  Parallel Seq Scan on musteri ...     Execution Time: 8.665 ms
```

**137 kat fark**, ve tek sebep sütunun bir ifadeye sarılmış olması: `id::text` index'i kullanılamaz hale getirir. 200.000 satırda 8 ms; 20 milyon satırda saniyeler. Saldırganın yapması gereken tek şey, filtreyi bu yola sokan bir girdi göndermektir.

**Savunma 1 — `statement_timeout`** sert bir tavan koyar. Doğrulandı:

```sql
SET statement_timeout='50ms';
SELECT count(*) FROM test_perf.siparis a JOIN test_perf.siparis b ON a.tutar=b.tutar;
-- ERROR:  canceling statement due to statement timeout
```

Bu self-join tutar üzerinden milyonlarca eşleşme üretirdi; 50 ms'de kesildi. Üretimde rol bazında ayarlanır: `ALTER ROLE web_uygulama SET statement_timeout = '5s'`.

**Savunma 2 —** kullanıcı girdisinin hangi sütunlara filtre uygulayabileceğini beyaz listeye al; serbest metin filtresini index'li ifadelere sınırla ([M02](M02_select_temelleri.md) §10 Desen 3'teki ifade index'i).

#### 8.3 Ölçüm ortamı

Bu modülün tüm ölçümleri `test_perf` izole şemasında yapılmıştır; `egitim` seed şemasına dokunulmamıştır ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)). Şema adındaki `test_` öneki bilinçlidir: deney şemalarını tek bakışta ayırt ettirir ve yıkıcı komutların (`DROP`, `TRUNCATE`) yalnız bu önekli şemalarda çalıştırılması kuralını kolay denetlenir kılar.

---

### 9. PERFORMANS BOYUTU

*(Faz profili: Çekirdek → ★★★☆☆)*

Bu modülde performans zaten §5'in konusuydu. Burada ölçümleri tek yerde toplayıp okuma kuralına çeviriyoruz.

**Ölçülmüş sonuçlar** (1M sipariş ⋈ 200K müşteri, `test_perf`, **tümü `jit=off`**, 3 çalıştırma medyanı):

| Senaryo | Algoritma | Süre |
|---|---|---|
| Geniş sonuç (1M satır) | **Merge Join** (index sırası) | **37.2 ms** |
| Geniş sonuç | Parallel Hash Join | 51.7 ms |
| Geniş sonuç | Nested Loop (index'li) | 65.3 ms |
| Geniş sonuç, `work_mem=64kB` | Parallel Hash Join, **128 batch** | 90.4 ms |
| **Dar sonuç (5 satır)** | **Nested Loop + index** | **0.017 ms** |

**Okunacak dersler:**

1. **Geniş sonuçta Merge Join kazandı** — çünkü her iki taraf da index sırasında okunabildi, `Sort` ödemedi. Bu, "Hash Join en hızlısıdır" ezberinin neden yanlış olduğunun ölçülmüş kanıtı.
2. **Hash Join yakın ikinci** (1.3×) — her tabloyu bir kez okuyor ama hash tablosu kurma maliyeti var.
3. **Nested Loop 1.7× geride** ama index olmasaydı ölçülemeyecek kadar yavaş olurdu (`loops=200000`).
4. **Dar sonuçta tablo tamamen tersine döner:** Nested Loop 0.017 ms — Merge Join'den ~2000 kat hızlı. Hash Join burada 200.000 satırlık bir tablo kurup 5 satır için kullanırdı.
5. **Diske taşma cezası ~1.7×** ve tamamen `work_mem` ayarına bağlı — sorguyla ilgisi yok.
6. **Bu tablodaki her sayı `jit=off` ile alındı.** İlk ölçümümde bunu atlamıştım ve sıralamayı yanlış raporlamıştım (Örnek 6). Ölçüm disiplini, ölçümün kendisi kadar önemlidir.

**Tek cümlelik teşhis rehberi:**

```
Yavaş join gördün mü?
  → Batches > 1        ise work_mem yetersiz
  → loops çok büyük    ise Nested Loop yanlış seçim (veya index eksik)
  → Sort düğümü var    ise Merge Join sıralama ödüyor
  → Execution Time ≫ düğüm süreleri  ise JIT (Tuzak 1)
```

**Bu modülde ölçmediğimiz:** Planner bu algoritmalardan birini **neden** seçiyor? Cost model, seçicilik tahmini, istatistiklerin rolü — hepsi **[M04b](M04b_planner_secimi.md)**'nin konusudur. Burada algoritmaları elle zorladık; orada planner'ın kendi kararını inceleyeceğiz.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — Rapor oturumu için yerel `work_mem`

Ağır analitik sorgu, üretim belleğini riske atmadan:

```sql
BEGIN;
SET LOCAL work_mem = '256MB';       -- yalnızca bu transaction
SELECT m.sehir_id, count(*), sum(s.tutar)
FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id = s.musteri_id
GROUP BY m.sehir_id;
COMMIT;
```

`SET LOCAL` transaction bitince otomatik geri alınır — `RESET` yazmayı unutma riski yoktur. Örnek 5'te bunun 2 kat kazandırdığını ölçtük; §8.1'de global yapmanın neden tehlikeli olduğunu gördük. Bu desen ikisinin ortasıdır.

#### Desen 2 — Plan regresyonunu yakalama

Bir sorgunun planı zamanla değişebilir (veri büyür, istatistik kayar). Kritik sorgular için plan imzasını izlemek standart pratiktir:

```sql
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) SELECT ...;
```

JSON çıktısı programatik olarak taranabilir. Doğrulandı — `test_perf` sorgusunun plan ağacı:

```
Node Type                            ms  Batches  PeakMem
Aggregate                        82.144        -        -
Gather                           82.132        -        -
Aggregate                        78.327        -        -
Hash Join                        67.955        -        -
Seq Scan                         13.685        -        -
Hash                             12.583        1     9920
Seq Scan                          3.701        -        -
```

`Hash Batches` ve `Peak Memory Usage` alanları JSON'da düğüm bazında mevcut. Bunları periyodik kaydet: **`Batches` 1'den büyüğe geçtiği gün**, veri hacmi `work_mem` sınırını aşmış demektir — §2'deki ekip bunu izleseydi sorunu ilk gecede görürdü.

#### Desen 3 — Algoritmayı zorlamak değil, index'i düzeltmek

Yeni başlayanların refleksi `enable_nestloop=off` ile "kötü" planı yasaklamaktır. Bu üretimde **yanlıştır**: Tuzak 1'de gördüğümüz gibi bayraklar maliyeti bozar, JIT'i tetikler ve planner'ın gelecekteki doğru kararlarını da engeller.

Doğru refleks, planner'a **neden** yanlış seçtiğini sormaktır:

```sql
-- Tahmin ile gerçek arasındaki fark nerede?
EXPLAIN (ANALYZE) SELECT ...;   -- "rows=X" (tahmin) vs "actual rows=Y" karşılaştır
ANALYZE test_perf.siparis;      -- istatistikler bayatsa düzelt
```

Tahmin ile gerçek arasında büyük fark varsa sorun algoritmada değil, **kardinalite tahminindedir**. [M04b](M04b_planner_secimi.md) ve [M11](M11_query_planner_explain.md) bunu derinleştirir.

---

### 11. MİNİ PROJE

**Görev:** `test_perf` tezgâhı üzerinde bir **join algoritması karşılaştırma raporu** üret.

Aşağıdaki sorguyu üç algoritmaya da zorla ve tablola:

```sql
SELECT m.sehir_id, count(*) AS siparis_adedi
FROM test_perf.siparis s JOIN test_perf.musteri m ON m.id = s.musteri_id
WHERE m.aktif
GROUP BY m.sehir_id;
```

| Algoritma | Plan düğümü | `loops` | Bellek/`Batches` | Süre |
|---|---|---|---|---|
| Hash Join | | | | |
| Merge Join | | | | |
| Nested Loop | | | | |

**Kurallar:**
- **Her ölçümde `SET jit=off`** — Tuzak 1'in gereği. JIT açıkken de bir ölçüm al ve farkı raporla.
- Her algoritma için `work_mem`'i 64 kB ve 64 MB ile ayrı ayrı çalıştır; hangisinin bu ayardan **etkilenmediğini** açıkla.
- Sonuç setinin üç algoritmada da **aynı** olduğunu doğrula (satır sayısı ve toplam).
- Her ölçümü 3 kez çalıştır, medyanı al — ilk çalıştırma cache nedeniyle aykırıdır (ölçümlerde ilk koşum 200 ms, sonrakiler 77 ms çıktı).

**Doğrulanmış referanslar:** Sonuç seti üç algoritmada da **1000 grup, toplam 142.855 satır** olmalı — eşit değilse ölçümün bozuk. Süre sıralamasında bir sürpriz var: bu sorguda `WHERE m.aktif` müşterilerin ~1/7'sini seçtiği için sonuç kümesi Örnek 6'dakinden **çok daha dar**, ve sıralama ona göre değişiyor. Ölçmeden tahmin et, sonra doğrula.

**Teslim:** Doldurulmuş tablo + üç plan çıktısı + "bu sorguda hangisi kazandı ve **neden Örnek 6'dakinden farklı**?" paragrafı.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M04a](../cevaplar/M04a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. Bir planda `Batches: 64` görüyorsun. Ne oldu, neden yavaş, nasıl düzeltirsin? Düzeltmenin riski nedir?

2. Şu iki satırın anlamı aynı mı?
   ```
   ->  Seq Scan on t (actual rows=100 loops=5)          [Nested Loop içinde]
   ->  Parallel Seq Scan on t (actual rows=100 loops=5) [Gather altında]
   ```
   Her birinde toplam kaç satır işlendi?

3. Bir sorguda `Execution Time: 80 ms` yazıyor ama plandaki tüm düğümlerin süreleri toplamı 0.1 ms. `Buffers: shared hit=12`. Teşhisin ne? Kanıtlamak için hangi tek komutu çalıştırırsın?

4. `Materialize` düğümünü plandan kaldırırsan (`enable_material=off`) iç taraftaki `loops` değeri nasıl değişir ve neden? Örnek 7'yi kendi verinde tekrarla.

5. Aynı iki tabloyu join'leyen iki sorgudan biri Hash Join, diğeri Nested Loop seçiyor. Sorgular neredeyse aynı. Hangi tek fark bunu açıklar? (İpucu: Örnek 6 ile Örnek 9'u karşılaştır.)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Üç algoritmanın mekaniğini şema çizerek anlatırım | ☐ Evet ☐ Hayır | |
| Plan çıktısından algoritmayı imzasıyla tanırım | ☐ Evet ☐ Hayır | |
| `loops` sayacını doğru yorumlarım (tekrar mı, işçi mi?) | ☐ Evet ☐ Hayır | |
| `Buckets`/`Batches`/`Memory Usage` satırını okurum | ☐ Evet ☐ Hayır | |
| `Batches > 1` gördüğümde diske taşmayı teşhis ederim | ☐ Evet ☐ Hayır | |
| `work_mem` değişiminin planı nasıl değiştirdiğini ölçerim | ☐ Evet ☐ Hayır | |
| `Materialize`'in ne işe yaradığını `loops` farkıyla gösteririm | ☐ Evet ☐ Hayır | |
| `Execution Time ≫ düğüm süreleri` durumunu JIT'e bağlarım | ☐ Evet ☐ Hayır | |
| `enable_*` ölçümlerinde `jit=off` gerektiğini bilirim | ☐ Evet ☐ Hayır | |
| SQLite'ın tek algoritmasını ve plan notasyonunu okurum | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım; `work_mem` riskini savundum | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M04a — JOIN MEKANİĞİ: ÜÇ ALGORİTMA İÇTEN DIŞA
──────────────────────────────────────────────────────────
Temel Kavram     : Üç algoritma aynı cevabı verir. Fark,
                   belleği mi tekrar taramayı mı harcadıkları.
Algoritmalar:
  Nested Loop : dış×iç döngü · imza: loops=N · index şart
  Hash Join   : build(küçük)+probe(büyük) · imza: Buckets/
                Batches/Memory · yalnızca eşitlik
  Merge Join  : iki sıralı liste · imza: Merge Cond
                (+Sort düğümleri, sıralı gelmiyorsa) · yalnızca eşitlik
Plan okuma:
  Batches: 1        → ✅ belleğe sığdı
  Batches: 128      → ⚠️ diske taştı, work_mem yetersiz
  loops=200000      → iç taraf 200K kez tarandı
  loops=3 + Workers → paralel işçi sayısı (tekrar DEĞİL)
  rows × loops      → paralel planda gerçek satır sayısı
  Materialize       → iç taraf bir kez okundu, cache'lendi
Ölçülmüş (1M ⋈ 200K, jit=off, medyan):
  Merge 37.2ms · Hash 51.7ms · NestLoop 65.3ms
  work_mem=64kB → 128 batch → 90.4ms (1.7× ceza)
  DAR sonuç (5 satır) → NestLoop+index 0.017ms (~2000× fark!)
  → "Hash en hızlıdır" diye bir kural YOK
Altın Kural      : enable_* ile ölçüm yaparken HER ZAMAN
                   SET jit=off — bayraklar maliyeti 10 milyar
                   şişirip JIT'i tetikler (925× sahte fark).
Tuzak            : paralel rows'u toplam sanmak · Batches'ı
                   atlamak · work_mem'i global yükseltmek ·
                   küçük veride süre karşılaştırmak
Motor Farkı      : SQLite'ta YALNIZCA Nested Loop var.
                   SCAN=dış · SEARCH=iç(index'li) · SCAN+SCAN=kartezyen
──────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL 17 — Using EXPLAIN:** https://www.postgresql.org/docs/17/using-explain.html
- **PostgreSQL 17 — Planner Method Configuration (`enable_*`):** https://www.postgresql.org/docs/17/runtime-config-query.html#RUNTIME-CONFIG-QUERY-ENABLE
- **PostgreSQL 17 — Resource Consumption (`work_mem`):** https://www.postgresql.org/docs/17/runtime-config-resource.html#GUC-WORK-MEM
- **PostgreSQL 17 — Just-in-Time Compilation (`jit_above_cost`):** https://www.postgresql.org/docs/17/jit-decision.html
- **PostgreSQL 17 — Parallel Query:** https://www.postgresql.org/docs/17/parallel-query.html
- **SQLite — The Query Optimizer Overview:** https://www.sqlite.org/optoverview.html
- **SQLite — `EXPLAIN QUERY PLAN` notasyonu:** https://www.sqlite.org/eqp.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde üç algoritmanın **nasıl çalıştığını** kurduk ve planlarını okumayı öğrendik. Ölçtük de: geniş sonuçta Hash Join (55 ms), dar sonuçta Nested Loop (0.017 ms) kazandı.

Ama bir soruyu bilerek yarım bıraktık: **planner bunu nereden biliyor?** Örnek 9'da `WHERE s.musteri_id = 42` yazdığımız anda Nested Loop'a geçti — sorguyu çalıştırmadan, yalnızca 5 satır döneceğini *tahmin ederek*. Bu tahmini nasıl yapıyor? Yanılırsa ne olur?

**[M04b](M04b_planner_secimi.md) — Planner'ın Seçimi: Cost Model ve Hangisi Ne Zaman Kazanır** bu boşluğu doldurur: `seq_page_cost`/`random_page_cost` ile maliyetin paraya çevrilmesi, seçicilik tahmini, `ANALYZE` istatistiklerinin rolü, tahmin ile gerçeğin ayrıştığı (`rows=1` ama `actual rows=500000`) senaryolar ve planner'ı yanıltmanın klasik yolları.

Tuzak 1'de `enable_*` bayraklarının maliyete 10 milyar eklediğini gördük — [M04b](M04b_planner_secimi.md)'de o maliyet sayısının **normalde** nasıl hesaplandığını öğreneceğiz.

Devam etmeden SV4'ü tamamla; özellikle 3. ve 5. maddeyi (`work_mem` riski ve JIT tuzağı), çünkü ikisi de üretimde doğrudan karşına çıkacak.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M05 — Aggregate + GROUP BY](M05_aggregate_group_by.md) (ölçüm sorguları `GROUP BY`/`count` kullanır)

### ➡️ Sıradaki Modüller
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- `Hash Join`
- `Nested Loop`
- `Merge Join`
- `work_mem`
- `Batches`
- `JIT`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
