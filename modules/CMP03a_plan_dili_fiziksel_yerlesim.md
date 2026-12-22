---
id: CMP-03a
title: "CMP-03a: Planın Dili ve Fiziksel Yerleşim"
subtitle: "EXPLAIN Biçimleri, Clustered vs Heap, FK Otomatik Index"
phase: "CMP Karşılaştırma"
difficulty: uzman
motors: [postgresql, mysql, sqlite]
tags:
  - karşılaştırma
  - postgresql
  - mysql
  - explain
  - clustered-index
  - fk-index
prereqs: ["[[M11_query_planner_explain|M11]]", "[[M10a_btree_secim_stratejisi|M10a]]", "[[M09_veri_butunlugu|M09]]", "[[M18b_capstone_analitik_tuning|M18b]]"]
next: ["[[CMP03b_indexin_ikinci_yuzu|CMP-03b]]"]
kavramlar: ["EXPLAIN üç-dil", "clustered-index", "heap+ctid", "FK-otomatik-index", "Trigger-for-constraint", "possible_keys", "key=NULL"]
ozet: "Aynı sorgu, aynı veri, aynı sonuç → PG 14ms, MySQL 990ms (~69×). Fark EXPLAIN ANALYZE'da değil, düz EXPLAIN'de gizli."
type: modül
---

# MODÜL [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md): PLANIN DİLİ VE FİZİKSEL YERLEŞİM — PostgreSQL vs MySQL
## Faz: Uzmanlık (Karşılaştırma) | Motor: PostgreSQL 17 · MySQL 8.4 · SQLite 3.52 (kontrast) | Süre: ~3 saat

---

### META
- **Bağımlılık:** [M11](M11_query_planner_explain.md) (plan okuma), [M10a](M10a_btree_secim_stratejisi.md) (index seçimi), [M09](M09_veri_butunlugu.md) (FK ve bütünlük), [M18b](M18b_capstone_analitik_tuning.md) (ölçekte index'siz FK)
- **Sonraki:** [CMP-03b](CMP03b_indexin_ikinci_yuzu.md) (Index'in İkinci Yüzü — kilit hacmi, `Materialize`, `tmp_table_size`, `LATERAL`, `Sort`)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/cmp03a.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** `EXPLAIN` biçimleri, `possible_keys` vs `key`, clustered index, heap + `ctid`, covering index, `INCLUDE`, FK otomatik index, `Trigger for constraint`

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Üç motorun `EXPLAIN` çıktısının hangi alanları içerdiğini ve hangilerini **içermediğini**; InnoDB'nin clustered, PG'nin heap tabanlı olduğunu.
- **Anlar:** Neden aynı sorguya bir sütun eklemenin PG'de planı değiştirip MySQL'de hiç değiştirmediğini — ikincil index'in ne tuttuğu sorusundan türeyen bir sonuç olduğunu.
- **Uygular:** MySQL'in düz `EXPLAIN`'inde `possible_keys` dolu ama `key` boşken ne olduğunu teşhis eder; PG'de `INCLUDE` ile covering index kurar.
- **Analiz eder:** Bir cascade `DELETE`'in yavaşlığının plan **ağacında görünmediğini** fark eder ve maliyeti `Trigger for constraint` satırında bulur.
- **Değerlendirir:** MySQL'den PG'ye taşınan bir şemada hangi index'lerin **sessizce kaybolduğuna** karar verir.
- **Yeni durumda üretir:** İki motorda da eşdeğer performans veren bir index kümesi tasarlar ve farkı gerekçelendirir.

---

### 2. NEDEN BU MODÜL VAR?

[M11](M11_query_planner_explain.md) `EXPLAIN` okumayı öğretti — **PostgreSQL'in** `EXPLAIN`'ini. [M10a](M10a_btree_secim_stratejisi.md) index seçimini öğretti ve bir dipnot bıraktı: *"secondary index'ten PK istemek MySQL'de bedava, PG'de 109×."* [M09](M09_veri_butunlugu.md) index'siz FK'nın maliyetinin plan ağacında görünmediğini gösterdi; [M18b](M18b_capstone_analitik_tuning.md) bunu 933 000 satırda ~150× ve ~29× olarak ölçtü ve şunu not düştü: *"MySQL FK child sütununa index otomatik yaratır, PG yaratmaz — bu bulgular MySQL'de hiç oluşmaz."*

Üçü de tek motorda ölçüldü ve karşı motora dair iddialar **not düşülüp bırakıldı**. Bu modül o defterin ilk yarısını kapatıyor.

Somut acı: bir ekip MySQL'de yıllardır sorunsuz çalışan bir şemayı PostgreSQL'e taşıyor. DDL satır satır çevriliyor, testler geçiyor, veri aynı. Üretimde iki şey oluyor — müşteri detay sayfası 15 ms yerine 900 ms sürüyor ve gece çalışan temizlik işi bitmiyor. Hiçbir index "silinmedi": MySQL'de o index'ler **hiç yazılmamıştı**, motor kendisi yaratmıştı. DDL'de olmayan bir şey taşınamaz.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

Bir plan, motorun **satıra nasıl ulaştığını** anlatır. "Nasıl ulaşılır" sorusunun cevabı ise satırların **fiziksel olarak nerede durduğuna** bağlıdır. İki motor bu noktada kökten ayrışır:

**PostgreSQL — heap + işaretçi.** Satırlar sırasız bir yığında (heap) durur. Her index girdisi `(anahtar, ctid)` çiftidir; `ctid` "şu dosyanın şu sayfasının şu numaralı satırı" demektir. Birincil anahtar da **sıradan bir index**'tir; ayrıcalığı yoktur. Index'te olmayan bir sütun istersen `ctid`'yi izleyip heap'e gitmek **zorunludur**.

**MySQL/InnoDB — clustered.** Tablo diye ayrı bir yığın **yoktur**; tablo *birincil anahtara göre sıralanmış bir B-tree'nin kendisidir*. `PRIMARY` index'i tablonun ta kendisidir. Bunun kaçınılmaz sonucu: ikincil bir index satır işaretçisi tutamaz (satırlar bölünme sırasında yer değiştirir), **birincil anahtar değerini** tutmak zorundadır. Yani her ikincil index girdisi `(anahtar, PK)` çiftidir — PK orada **zaten vardır**.

Bu tek mimari fark bir dizi gözlemi tek nedenle açıklar:
- İkincil index'ten PK istemek MySQL'de **bedava**, PG'de **heap erişimi**.
- PG'de aynı etkiyi almak için PK'yı index'e **açıkça** koymak gerekir (`INCLUDE`).
- MySQL'de PK araması tek B-tree inişidir; PG'de index + heap iki adımdır.

**Üçüncü motor — SQLite** aslında InnoDB'ye yakındır: `INTEGER PRIMARY KEY` doğrudan `rowid`'dir ve **ayrı index yaratılmaz** ([M10a](M10a_btree_secim_stratejisi.md)). Ama planı okumak için verdiği bilgi çok daha azdır.

**Anahtar sezgi:** Plan bir *strateji* anlatır; stratejiyi mümkün kılan şey **fiziksel yerleşimdir**. Motorun planını okumayı öğrenmek, o motorun satırları nereye koyduğunu öğrenmekle aynı şeydir.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
`EXPLAIN` **standartta yoktur.** Ne sözdizimi, ne çıktı biçimi, ne de alan adları standarttır. Bu, SQL'in en az taşınabilir alanıdır: sorgun taşınır, ama sorgunu *anlama aracın* taşınmaz. Bu modülün varlık sebebi budur.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- `EXPLAIN (ANALYZE, BUFFERS, SETTINGS, WAL, MEMORY, SERIALIZE, VERBOSE, GENERIC_PLAN)` — seçenek kümesi üç motor içinde **en zengini** ([M11](M11_query_planner_explain.md) bu kümenin sahibi).
- Plan bir **ağaçtır**; her düğümde `cost=başlangıç..toplam`, `rows`, `width`, `actual time=ilk..son`, `rows`, `loops`.
- **`Buffers`** ile mantıksal/fiziksel I/O görünür (`shared hit/read/dirtied`, `temp read/written`) — diğer iki motorda **karşılığı yok**.
- Kısıt ve trigger maliyeti ağacın **dışında**, `Trigger for constraint …` satırında raporlanır.
- FK, child sütuna index **yaratmaz**.

#### 4.3 MySQL Davranışı [MySQL]
- İki ayrı araç: **düz `EXPLAIN`** (tablo biçimi, `FORMAT=TREE|JSON` ile ağaç/JSON) ve **`EXPLAIN ANALYZE`** (yalnız `TREE`, gerçek koşum; `SELECT`, `TABLE` ve **çok tablolu** `UPDATE`/`DELETE` için — **tek tablolu** `UPDATE`/`DELETE` desteklenmez; MySQL 8.4 Reference Manual, *EXPLAIN ANALYZE*).
- Düz `EXPLAIN`'in en öğretici iki sütunu **`possible_keys`** (optimizer'ın gördüğü index'ler) ve **`key`** (seçtiği). İkisinin ayrışması "index var ama kullanılmadı" teşhisinin doğrudan kanıtıdır.
- `rows` **tahmin**, `filtered` predicate'ten sonra kalacağı tahmin edilen **yüzde**.
- **Buffer/I/O sayacı yok.** Bir düğümün kaç sayfa okuduğunu `EXPLAIN` söylemez.
- FK, child sütuna index **otomatik yaratır** (§5 Bölüm C).

#### 4.4 SQLite Davranışı [SQLite] — kontrast
`EXPLAIN QUERY PLAN` yalnız **erişim yolunu** verir: `SCAN` (tam tarama) / `SEARCH … USING …` (index/rowid araması). **Maliyet yok, satır tahmini yok, süre yok.** `EXPLAIN ANALYZE` diye bir komut **yoktur** (`Parse error`). Düz `EXPLAIN` ise sanal makine bytecode'u döker — sorgu ayarlama için değil, motor hata ayıklama için.

#### 4.5 Karşılaştırma tablosu

| Plan bilgisi | PostgreSQL 17 | MySQL 8.4 | SQLite 3.52 |
|---|---|---|---|
| Erişim yolu (scan/index) | ✅ | ✅ | ✅ |
| Tahmini maliyet | ✅ `cost=a..b` | ✅ `cost=N` | ❌ |
| Tahmini satır | ✅ `rows=` | ✅ `rows=` + `filtered` | ❌ |
| **Gerçek** süre | ✅ `actual time=` | ✅ `actual time=` | ❌ |
| **Gerçek** satır + `loops` | ✅ | ✅ | ❌ |
| **Buffer / I/O sayacı** | ✅ `Buffers:` | ❌ | ❌ |
| Kullanılabilir ama seçilmeyen index | ⚠️ dolaylı | ✅ `possible_keys` vs `key` | ❌ |
| Kısıt/trigger maliyeti | ✅ ayrı satır | ❌ | ❌ |
| Planlama süresi / bellek | ✅ | ❌ | ❌ |
| `EXPLAIN ANALYZE` `DELETE`/`UPDATE`'te | ✅ | ⚠️ yalnız çok tablolu biçim | ❌ |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

**Tezgah — iki motorda simetrik** (`test_cmp03`, PG'de şema / MySQL'de veritabanı):

```sql
musteri (id PK, ad, sehir_id, aktif)        -- 200 000 satır
siparis (id PK, musteri_id, tutar, tarih)   -- 1 000 000 satır
CREATE INDEX ix_siparis_tutar ON siparis (tutar);
```

**PostgreSQL kurulumu:** `psql -d sql_egitim -f seed/tezgah/cmp03a.sql`, sonra `SET search_path = test_cmp03, egitim, public;`.

Veri **üretim formülüyle** aynıdır, rastgele değil — bu yüzden iki motorda **birebir** eşleşir:

```
PG    : 1000000 satir | toplam 574435000.00 | min 10.00 | max 1138.87 | 2024-01-01 .. 2025-12-30
MySQL : 1000000 satir | toplam 574435000.00 | min 10.00 | max 1138.87 | 2024-01-01 .. 2025-12-30
```

**Yapılandırma** (çapraz-motor sayılar bu bağlamda okunmalı — [CMP-01](CMP01_window_functions_farklari.md)'in kuralı):
```
PG    : shared_buffers 128MB · work_mem 4MB · max_parallel_workers_per_gather 2 · jit=off
MySQL : innodb_buffer_pool_size 128MB
```

---

#### BÖLÜM A — EXPLAIN'İN ÜÇ DİLİ

```sql
-- [Örnek 1]: Aynı sorgu, aynı veri, üç motor
SELECT count(*) FROM siparis s JOIN musteri m ON m.id = s.musteri_id
WHERE m.sehir_id = 5 AND s.tutar > 1000;
```

Önce **sonucun aynı olduğunu** doğrula — yoksa karşılaştırma anlamsızdır:
```
PG    : 1520
MySQL : 1520
```

**EXPLAIN (ANALYZE, BUFFERS) — PostgreSQL 17.10:**
```
 Finalize Aggregate  (cost=13405.26..13405.27 rows=1 width=8) (actual time=14.157..16.000 rows=1 loops=1)
   Buffers: shared hit=3316 read=339
   ->  Gather  (cost=13405.04..13405.25 rows=2 width=8) (actual time=14.078..15.996 rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         Buffers: shared hit=3316 read=339
         ->  Partial Aggregate  (cost=12405.04..12405.05 rows=1 width=8) (actual time=12.394..12.396 rows=1 loops=3)
               Buffers: shared hit=3316 read=339
               ->  Parallel Hash Join  (cost=5260.56..12403.58 rows=584 width=0) (actual time=6.980..12.366 rows=507 loops=3)
                     Hash Cond: (s.musteri_id = m.id)
                     Buffers: shared hit=3316 read=339
                     ->  Parallel Bitmap Heap Scan on siparis s  (cost=2303.06..9311.92 rows=51109 width=4) (actual time=4.474..7.747 rows=41000 loops=3)
                           Recheck Cond: (tutar > '1000'::numeric)
                           Heap Blocks: exact=628
                           Buffers: shared hit=1778 read=339
                           ->  Bitmap Index Scan on ix_siparis_tutar  (cost=0.00..2272.39 rows=122662 width=0) (actual time=4.279..4.279 rows=123000 loops=1)
                                 Index Cond: (tutar > '1000'::numeric)
                                 Buffers: shared read=339
                     ->  Parallel Hash  (cost=2940.59..2940.59 rows=1353 width=4) (actual time=2.360..2.361 rows=823 loops=3)
                           Buckets: 4096  Batches: 1  Memory Usage: 160kB
                           Buffers: shared hit=1470
                           ->  Parallel Seq Scan on musteri m  (cost=0.00..2940.59 rows=1353 width=4) (actual time=0.007..2.259 rows=823 loops=3)
                                 Filter: (sehir_id = 5)
                                 Rows Removed by Filter: 65843
                                 Buffers: shared hit=1470
 Planning:
   Buffers: shared hit=224 dirtied=1
 Planning Time: 0.428 ms
 Execution Time: 16.050 ms
(29 rows)
```

**EXPLAIN ANALYZE — MySQL 8.4.10:**
```
-> Aggregate: count(0)  (cost=179191 rows=1) (actual time=1040..1040 rows=1 loops=1)
    -> Nested loop inner join  (cost=176894 rows=22967) (actual time=11.1..1040 rows=1520 loops=1)
        -> Filter: ((s.tutar > 1000.00) and (s.musteri_id is not null))  (cost=96510 rows=229670) (actual time=11..931 rows=123000 loops=1)
            -> Table scan on s  (cost=96510 rows=898742) (actual time=10.9..885 rows=1e+6 loops=1)
        -> Filter: (m.sehir_id = 5)  (cost=0.25 rows=0.1) (actual time=835e-6..836e-6 rows=0.0124 loops=123000)
            -> Single-row index lookup on m using PRIMARY (id=s.musteri_id)  (cost=0.25 rows=1) (actual time=733e-6..748e-6 rows=1 loops=123000)
```

**EXPLAIN QUERY PLAN — SQLite 3.52.0** (`egitim` şeması üzerinde; SQLite bu modülde **kontrast**tır, ölçek tezgahı kurulmadı — çıktının *biçimi* gösteriliyor, magnitüdü değil):
```
QUERY PLAN
|--SCAN s
`--SEARCH k USING INTEGER PRIMARY KEY (rowid=?)
```
```
sqlite> EXPLAIN ANALYZE SELECT count(*) FROM siparisler;
Parse error near line 1: near "SELECT": syntax error
```

**Plan Yorumu — üç dil, üç bilgi düzeyi:**

**PG** üç şeyi birden söylüyor: *ne yaptığını* (`Parallel Hash Join`, `Bitmap Index Scan`), *ne kadar işe yaradığını* (`Rows Removed by Filter: 65843`, `Heap Blocks: exact=628`) ve *ne kadar I/O yaptığını* (`Buffers: shared hit=3316 read=339`). Tahmin/gerçek sapması her düğümde okunabiliyor (`rows=51109` tahmin vs `rows=41000` gerçek).

**MySQL** ilk ikisini veriyor, **üçüncüsünü vermiyor** — bir düğümün kaç sayfa okuduğunu öğrenemezsin. Buna karşılık `loops=123000` gibi tekrar sayılarını çok net gösteriyor.

**SQLite** yalnız birinciyi veriyor: `SCAN` mı `SEARCH` mü. Bu, "index kullanılıyor mu" sorusunu cevaplar — ama "değer mi" sorusunu **asla**.

**★ Ve asıl bulgu planların içinde:** aynı veri, aynı sorgu, aynı sonuç (1520) — ama PG `ix_siparis_tutar`'ı **kullandı**, MySQL **kullanmadı** (`Table scan on s`, 1 000 000 satır okundu ve 123 000'i 200 000 satırlık `musteri`'ye tek tek gitti: `loops=123000`).

**Süre bantları (üçer koşum):**

| | PostgreSQL | MySQL |
|---|---|---|
| Örnek 1 | **13.831 – 14.709 ms** | 985 – 999 ms |

**İki büyüklük mertebesi** (~69× — ama iki taraf farklı istemcilerle zamanlandığı için oran kaba bir göstergedir, hassas bir ölçü değil). "PG hızlıdır" sonucu çıkarmak yanlış olurdu — sebep düz `EXPLAIN`'de yazıyor.

##### A.1 MySQL'in ikinci aracı: düz `EXPLAIN` ve `possible_keys`

```sql
-- [Örnek 2]: Aynı sorgu, EXPLAIN ANALYZE değil düz EXPLAIN
EXPLAIN SELECT count(*) FROM siparis s JOIN musteri m ON m.id = s.musteri_id
WHERE m.sehir_id = 5 AND s.tutar > 1000;
```
```
+----+-------------+-------+------------+--------+------------------+---------+---------+-------------------------+--------+----------+-------------+
| id | select_type | table | partitions | type   | possible_keys    | key     | key_len | ref                     | rows   | filtered | Extra       |
+----+-------------+-------+------------+--------+------------------+---------+---------+-------------------------+--------+----------+-------------+
|  1 | SIMPLE      | s     | NULL       | ALL    | ix_siparis_tutar | NULL    | NULL    | NULL                    | 898742 |    25.55 | Using where |
|  1 | SIMPLE      | m     | NULL       | eq_ref | PRIMARY          | PRIMARY | 4       | test_cmp03.s.musteri_id |      1 |    10.00 | Using where |
+----+-------------+-------+------------+--------+------------------+---------+---------+-------------------------+--------+----------+-------------+
```

**Plan Yorumu:** İlk satırın iki hücresi teşhisi tek başına veriyor — **`possible_keys = ix_siparis_tutar`** ama **`key = NULL`**. Optimizer index'i **gördü ve reddetti**. `type = ALL` tam tarama demek; `filtered = 25.55` predicate'ten sonra satırların ~%25'inin kalacağını tahmin ettiği anlamına geliyor. PG'nin bu tablodaki devrilme eşiği %38–40 ölçülmüştü ([M10a](M10a_btree_secim_stratejisi.md)); o kurala göre %25'te index **kullanılmalıydı** — nitekim PG kullandı. MySQL'in tam taramayı seçmesi bu kuralla açıklanamaz; sebep **maliyet modelinin kendisi**: InnoDB'de ikincil index girdisi satırın yerini değil **PK değerini** taşır, her eşleşme için clustered index'te ikinci bir B-tree araması gerekir. Bu ek maliyet devrilme eşiğini PG'ninkinden çok daha aşağı çeker. Yani iki motorun eşiği farklıdır ve bir motorda ölçülen eşik ötekine taşınamaz — sonuç (Bölüm A'nın 69×'i) MySQL'in bu sorgu için **kötü** bir seçim yaptığını gösteriyor; `filtered` tahmini ile gerçek seçicilik arasındaki farkı `ANALYZE TABLE` ile kontrol etmek ilk adımdır (T3).

> **PG'de bu bilgi yok.** PG'nin `EXPLAIN`'i seçilmeyen index'leri **listelemez**. Aynı teşhisi PG'de yapmak için `SET enable_seqscan=off` ile planı zorlayıp maliyetleri karşılaştırman gerekir ([M04a](M04a_join_mekanigi.md); ve `SET jit=off` unutulmamalı). MySQL bunu bedava veriyor — **MySQL'in `EXPLAIN`'inin PG'ye üstün olduğu tek yer bu sütun çifti.**

---

#### BÖLÜM B — CLUSTERED vs HEAP: TEK MİMARİ FARK, BİR DİZİ SONUÇ

Şimdi §3'ün tezini ölçelim. İki sorgu; aralarındaki **tek fark** çıktıya `id` eklemek:

```sql
-- (A)
SELECT sum(tutar)           FROM siparis WHERE tutar BETWEEN 1000 AND 1010;
-- (B)
SELECT sum(tutar), max(id)  FROM siparis WHERE tutar BETWEEN 1000 AND 1010;
```
`id` birincil anahtar, `ix_siparis_tutar` ise yalnız `tutar` üzerinde.

**PostgreSQL 17.10 — (A):**
```
 Aggregate  (cost=351.40..351.41 rows=1 width=32) (actual time=0.763..0.763 rows=1 loops=1)
   Buffers: shared hit=26
   ->  Index Only Scan using ix_siparis_tutar on siparis  (cost=0.42..325.29 rows=10443 width=6) (actual time=0.021..0.414 rows=8000 loops=1)
         Index Cond: ((tutar >= '1000'::numeric) AND (tutar <= '1010'::numeric))
         Heap Fetches: 0
         Buffers: shared hit=26
 Execution Time: 0.787 ms
```

**PostgreSQL 17.10 — (B):**
```
 Aggregate  (cost=7046.30..7046.31 rows=1 width=36) (actual time=3.469..3.470 rows=1 loops=1)
   Buffers: shared hit=1069
   ->  Bitmap Heap Scan on siparis  (cost=223.47..6994.09 rows=10443 width=10) (actual time=0.317..2.922 rows=8000 loops=1)
         Recheck Cond: ((tutar >= '1000'::numeric) AND (tutar <= '1010'::numeric))
         Heap Blocks: exact=1044
         Buffers: shared hit=1069
         ->  Bitmap Index Scan on ix_siparis_tutar  (cost=0.00..220.86 rows=10443 width=0) (actual time=0.242..0.242 rows=8000 loops=1)
               Index Cond: ((tutar >= '1000'::numeric) AND (tutar <= '1010'::numeric))
               Buffers: shared hit=25
 Execution Time: 3.518 ms
```

**Erişim yöntemi tamamen değişti:** `Index Only Scan` → `Bitmap Heap Scan`. `Heap Fetches: 0` satırı kayboldu, yerine `Heap Blocks: exact=1044` geldi. **Buffer 26 → 1069 (≈41×).**

**MySQL 8.4.10 — (A):**
```
-> Aggregate: sum(siparis.tutar)  (cost=2411 rows=1) (actual time=1.53..1.53 rows=1 loops=1)
    -> Filter: (siparis.tutar between 1000 and 1010)  (cost=1611 rows=8000) (actual time=0.0504..1.17 rows=8000 loops=1)
        -> Covering index range scan on siparis using ix_siparis_tutar over (1000.00 <= tutar <= 1010.00)  (cost=1611 rows=8000) (actual time=0.0491..0.692 rows=8000 loops=1)
```

**MySQL 8.4.10 — (B):**
```
-> Aggregate: sum(siparis.tutar), max(siparis.id)  (cost=2411 rows=1) (actual time=1.61..1.61 rows=1 loops=1)
    -> Filter: (siparis.tutar between 1000 and 1010)  (cost=1611 rows=8000) (actual time=0.0503..1.2 rows=8000 loops=1)
        -> Covering index range scan on siparis using ix_siparis_tutar over (1000.00 <= tutar <= 1010.00)  (cost=1611 rows=8000) (actual time=0.0496..0.733 rows=8000 loops=1)
```

**Plan Yorumu — hiçbir şey değişmedi.** Aynı düğüm (`Covering index range scan`), **aynı maliyet (`cost=1611`)**, aynı satır sayısı. Düz `EXPLAIN` de her ikisinde `Extra: Using where; Using index` diyor — `Using index` MySQL'in "covering" demesidir.

`id` MySQL'de **bedava**, çünkü `ix_siparis_tutar`'ın her girdisi zaten `(tutar, id)` çiftidir. İstemek diye bir şey yok; orada.

**Süre bantları (üçer koşum):**

| | (A) yalnız `tutar` | (B) `tutar` + `id` | Fark |
|---|---|---|---|
| **PostgreSQL** | **0.768 – 0.891 ms** · 26 buffer | 3.218 – 4.804 ms · **1069 buffer** | bantlar **ayrık**, ~4× süre / **~41× buffer** |
| **MySQL** | 1.45 – 1.61 ms | 1.69 – 1.74 ms | bantlar neredeyse bitişik → **fark yok** |

Bu, [M10a](M10a_btree_secim_stratejisi.md)'nın "MySQL'de bedava, PG'de 109×" dipnotunun **iki motorda birden** ölçülmüş hâlidir. Çarpan bu tezgahta 41× ([M10a](M10a_btree_secim_stratejisi.md)'nınki farklı seçicilikte 109×'tü) — **olgu aynı, magnitüd tezgaha bağlı.**

##### B.1 PG'nin çözümü: `INCLUDE`

```sql
CREATE INDEX ix_siparis_tutar_inc ON siparis (tutar) INCLUDE (id);
```
```
 Aggregate  (cost=395.10..395.11 rows=1 width=36) (actual time=0.963..0.964 rows=1 loops=1)
   Buffers: shared hit=1 read=33
   ->  Index Only Scan using ix_siparis_tutar_inc on siparis  (cost=0.42..346.56 rows=9707 width=10) (actual time=0.037..0.572 rows=8000 loops=1)
         Index Cond: ((tutar >= '1000'::numeric) AND (tutar <= '1010'::numeric))
         Heap Fetches: 0
         Buffers: shared hit=1 read=33
 Execution Time: 0.991 ms
```

`Index Only Scan` geri geldi, `Heap Fetches: 0`, **buffer 1069 → 34.** Bedeli index boyutu:
```
 ix_siparis_tutar     | 21 MB     <- yalniz tutar
 ix_siparis_tutar_inc | 30 MB     <- tutar + id   (+%43)
```

**Okunması gereken:** PG'de bu bir **tercih**tir — istediğin index'e istediğin sütunu koyarsın, ödediğin yer bellidir. MySQL'de bir tercih **değildir**: PK her ikincil index'te **her zaman** vardır, istesen de istemesen de. MySQL'in avantajı bedava değil, **peşin ödenmiş** ve **kapatılamaz**.

##### B.2 Yerleşimin tabloya yansıması

```
PostgreSQL                              MySQL / InnoDB
─────────────────────────               ─────────────────────────
heap (siparis)      : 50 MB             PRIMARY (= TABLONUN KENDISI) : 164.8 MB
siparis_pkey        : 21 MB             ikincil (ix_siparis_tutar)   :  17.5 MB
ix_siparis_tutar    : 21 MB             ─────────────────────────
ix_siparis_tutar_inc: 30 MB             toplam                       : 182.3 MB
─────────────────────────
toplam (index'ler dahil): 123 MB
```

PG'de `siparis_pkey` **tabloya ek bir 21 MB**'tır; InnoDB'de `PRIMARY` diye ayrı bir maliyet yoktur çünkü o **tablonun kendisidir**.

> **⚠️ Dürüstlük notu:** Bu rakamlardan "MySQL'in ikincil index'i PK'yı taşıdığı için daha büyüktür" sonucu **çıkarılamaz** — MySQL'in ikincil index'i 17.5 MB ile PG'nin PK'sız 21 MB'lık index'inden **küçük**. Satır başına ek yük (PG'de `ctid` + öğe işaretçisi + tuple başlığı) motorlar arasında farklı olduğu için boyut, PK'nın maliyetini **izole edemez**. Tezin kanıtı boyut değil, §5 B'deki **davranıştır**: aynı düğüm, aynı `cost=1611`, `Using index`. Bu ölçüm yerleşimi *resmediyor*, PK maliyetini *ispatlamıyor*.

---

#### BÖLÜM C — FK VE INDEX: SESSİZ OTOMATİK

##### C.1 Aynı DDL, farklı sonuç

Boş tablolarda minimal kanıt:

```sql
CREATE TABLE ebeveyn (id int PRIMARY KEY);
CREATE TABLE cocuk (
  id int PRIMARY KEY,
  ebeveyn_id int,
  FOREIGN KEY (ebeveyn_id) REFERENCES ebeveyn(id)    -- tablo düzeyi FK (bkz. aşağıdaki tuzak)
);
```

> **⚠️ MySQL tuzağı — satır içi `REFERENCES`:** `ebeveyn_id int REFERENCES ebeveyn(id)` biçimini (sütun tanımının içinde) PostgreSQL ve SQLite gerçek bir FK olarak kabul eder. MySQL 8.4 ise bu sözdizimini **ayrıştırır ama yok sayar**: ne FK kısıtı ne de index oluşur, hata da vermez (MySQL 8.4 Reference Manual, "FOREIGN KEY Constraint Differences"). Bu davranış MySQL 9.0'da değişti; 8.4 LTS'de FK'yı **her zaman tablo düzeyinde** `FOREIGN KEY (...) REFERENCES ...` ile yaz. Taşınabilir DDL için de bu biçim güvenlidir.

**PostgreSQL 17.10:**
```
 indexname  |                               indexdef                               
------------+----------------------------------------------------------------------
 cocuk_pkey | CREATE UNIQUE INDEX cocuk_pkey ON probe.cocuk USING btree (id)
(1 row)
```

**MySQL 8.4.10 (`SHOW INDEX FROM cocuk`):**
```
| Table | Non_unique | Key_name   | Seq_in_index | Column_name | ... | Index_type |
| cocuk |          0 | PRIMARY    |            1 | id          | ... | BTREE      |
| cocuk |          1 | ebeveyn_id |            1 | ebeveyn_id  | ... | BTREE      |
```

**Aynı DDL. PG bir index yarattı, MySQL iki.** İkincisi istenmedi. (MySQL, FK sütununda kullanılabilir bir index yoksa onu kendisi oluşturur; isimsiz kısıtta index sütunun adını alır.)

##### C.2 Ölçekte: 1 000 000 satırlık tezgaha FK ekleyelim

```sql
-- [Örnek 3]: Aynı ALTER TABLE, iki motor
ALTER TABLE siparis ADD CONSTRAINT fk_siparis_musteri
  FOREIGN KEY (musteri_id) REFERENCES musteri(id) ON DELETE CASCADE;
```

**Öncesi:**
```
PG    : siparis_pkey, ix_siparis_tutar, ix_siparis_tutar_inc
MySQL : ix_siparis_tutar, PRIMARY
```
**Sonrası:**
```
PG    : siparis_pkey, ix_siparis_tutar, ix_siparis_tutar_inc          <- DEGISMEDI
MySQL : fk_siparis_musteri, ix_siparis_tutar, PRIMARY                 <- YENI INDEX
```

##### C.3 Sonuç 1 — çocuk arama

```sql
SELECT count(*) FROM siparis WHERE musteri_id = 12345;   -- iki motorda da 5 satir
```

**PostgreSQL 17.10:**
```
 Finalize Aggregate  (cost=12578.55..12578.56 rows=1 width=8) (actual time=13.606..15.643 rows=1 loops=1)
   Buffers: shared hit=6370
   ->  Gather  (cost=12578.34..12578.55 rows=2 width=8) (actual time=13.491..15.639 rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         Buffers: shared hit=6370
         ->  Partial Aggregate  (cost=11578.34..11578.35 rows=1 width=8) (actual time=11.149..11.149 rows=1 loops=3)
               Buffers: shared hit=6370
               ->  Parallel Seq Scan on siparis  (cost=0.00..11578.33 rows=2 width=0) (actual time=3.226..11.146 rows=2 loops=3)
                     Filter: (musteri_id = 12345)
                     Rows Removed by Filter: 333332
                     Buffers: shared hit=6370
 Execution Time: 15.696 ms
```

**MySQL 8.4.10:**
```
-> Aggregate: count(0)  (cost=1.25 rows=1) (actual time=0.0169..0.0169 rows=1 loops=1)
    -> Covering index lookup on siparis using fk_siparis_musteri (musteri_id=12345)  (cost=0.751 rows=5) (actual time=0.0118..0.0149 rows=5 loops=1)
```

| | PostgreSQL | MySQL |
|---|---|---|
| Erişim | `Parallel Seq Scan`, 6370 buffer | `Covering index lookup` |
| Süre (3× koşum) | **14.299 – 14.729 ms** | **0.0132 – 0.0192 ms** |

**~750–1100×.** İkisi de doğru cevabı (5) verdi; fark yalnız kimsenin yazmadığı bir index.

##### C.4 Sonuç 2 — cascade `DELETE` ve **plan ağacında görünmeyen maliyet**

```sql
BEGIN; EXPLAIN (ANALYZE, BUFFERS) DELETE FROM musteri WHERE id = 54321; ROLLBACK;
```

**PostgreSQL 17.10:**
```
 Delete on musteri  (cost=0.42..8.44 rows=0 width=0) (actual time=0.382..0.382 rows=0 loops=1)
   Buffers: shared hit=10
   ->  Index Scan using musteri_pkey on musteri  (cost=0.42..8.44 rows=1 width=6) (actual time=0.034..0.035 rows=1 loops=1)
         Index Cond: (id = 54321)
         Buffers: shared hit=4
 Planning:
   Buffers: shared hit=68
 Planning Time: 1.596 ms
 Trigger for constraint fk_siparis_musteri: time=31.373 calls=1
 Execution Time: 32.330 ms
```

**★ Plan ağacının tamamı 0.382 ms diyor. Gerçek süre 32.330 ms.** Aradaki 31.373 ms tek bir satırda: **`Trigger for constraint fk_siparis_musteri`**. Ağaçtaki hiçbir düğüm bunu göstermiyor — [M09](M09_veri_butunlugu.md)'un öğrettiği ve [M18b](M18b_capstone_analitik_tuning.md)'nin 933 000 satırda tekrarladığı imza.

MySQL'de `EXPLAIN ANALYZE` `DELETE`'i **desteklemez**, bu yüzden ölçüm sunucu tarafı zaman damgasıyla yapıldı (`NOW(6)` farkı):

| | PostgreSQL (`\timing`) | MySQL (`NOW(6)` farkı) |
|---|---|---|
| Cascade `DELETE`, index yok/var | **22.340 – 32.913 ms** (index YOK) | **0.651 – 0.978 ms** (otomatik index VAR) |

##### C.5 PG'nin çözümü — ve asıl ders

```sql
CREATE INDEX ix_siparis_musteri_id ON siparis (musteri_id);
```

| Ölçüm | Index ÖNCESİ | Index SONRASI |
|---|---|---|
| Çocuk arama | 14.299 – 14.729 ms · 6370 buffer | **0.047 – 0.050 ms · 4 buffer** |
| Cascade `DELETE` | 22.340 – 32.913 ms | **0.106 – 0.798 ms** |

Index sonrası plan:
```
 Aggregate  (cost=4.52..4.53 rows=1 width=8) (actual time=0.071..0.071 rows=1 loops=1)
   Buffers: shared hit=2 read=2
   ->  Index Only Scan using ix_siparis_musteri_id on siparis  (cost=0.42..4.51 rows=5 width=0) (actual time=0.045..0.046 rows=5 loops=1)
         Index Cond: (musteri_id = 12345)
         Heap Fetches: 0
         Buffers: shared hit=2 read=2
 Execution Time: 0.106 ms
```

PG index'le MySQL'in mertebesine çıkıyor (0.047–0.050 vs 0.0132–0.0192 ms). **Yani PG "yavaş" değil — yalnız senden bir şey istiyor ve istediğini söylemiyor.**

##### C.6 Madalyonun öteki yüzü: MySQL'in index'i **düşürülemez**

```
mysql> DROP INDEX fk_siparis_musteri ON siparis;
ERROR 1553 (HY000): Cannot drop index 'fk_siparis_musteri': needed in a foreign key constraint
```

MySQL'in otomatik index'i üç şey demektir:
1. **Elle yazılmış DDL'de yoktur.** Göç betiğindeki `CREATE TABLE` metninde o index'i kimse yazmamıştır; MySQL onu `FOREIGN KEY` tanımından **kendisi** yaratır. Yaratıldıktan sonra `SHOW CREATE TABLE` ve `mysqldump` çıktısında `KEY fk_...` olarak **görünür** — ama ekip şemayı kendi elle yazdığı betiklerden taşıyorsa index kaybolur.
2. **Tek başına düşürülemez.** FK'nın sütunlarıyla başlayan başka bir index yoksa `DROP INDEX` `ERROR 1553` ile reddedilir (aşağıdaki çıktı). FK'yı kapsayan başka bir index (ör. `(musteri_id, tarih)`) yaratılırsa MySQL o index'i kullanabilir ve otomatik index düşürülebilir hâle gelir; ayrıca otomatik index, sonradan uygun bir index yaratıldığında **sessizce** düşürülebilir (MySQL 8.4 Reference Manual, *FOREIGN KEY Constraints*). Her FK yine bir yazma vergisi getirir ([M17](M17_performans_tuning.md)) — ama bu vergi "pazarlıksız" değil, index tasarımına bağlıdır.
3. **Denetim aracın katalog olmalı**, DDL değil — `information_schema.statistics` / `pg_indexes`.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle.**
§5 Örnek 1'i iki motorda koştur. Sonra MySQL'de düz `EXPLAIN`'i (Örnek 2) çalıştır ve şu iki hücreyi göster: `possible_keys` ve `key`. Bir cümleyle yaz: MySQL neden `ix_siparis_tutar`'ı kullanmadı, ve bu kararın **savunulabilir** olduğunu hangi sütun destekliyor?

**SV2 — Modifiye Et & Hipotez Kur.**
§5 B'nin (A)/(B) çiftinde `BETWEEN 1000 AND 1010` aralığını `BETWEEN 10 AND 1140` yap (yani tablonun tamamı).
(a) PG'de (A) ile (B) arasındaki buffer farkının **büyüyeceğini mi küçüleceğini mi** bekliyorsun? Önce yaz, sonra ölç.
(b) MySQL'de plan değişecek mi? Tahmin et, sonra `EXPLAIN` ile bak.
(c) Sonuç beklentinle uyuşmadıysa hangi kural devrede? (İpucu: [M10a](M10a_btree_secim_stratejisi.md) — satır yüzdesi ≠ sayfa yüzdesi ve devrilme eşiği.)

**SV3 — Sıfırdan Yaz.**
`musteri` tablosuna `sehir_id` üzerinde bir index kur ve `SELECT id, ad FROM musteri WHERE sehir_id = 5` sorgusunu **her iki motorda da `Index Only Scan` / `Using index`** yapacak biçimde tasarla.
*Gereksinim:* Her motor için **ayrı** index tanımı yazacaksın — ve neden farklı olmak zorunda olduğunu §3'ün tezine dayanarak açıkla.
*Doğrulama ölçütü:* PG'de plan `Index Only Scan` + `Heap Fetches: 0` göstermeli; MySQL'de düz `EXPLAIN`'in `Extra` sütunu `Using index` içermeli.
*Tuzak:* PG'de `VACUUM ANALYZE` yapmadan `Heap Fetches: 0` göremeyebilirsin ([M10a](M10a_btree_secim_stratejisi.md)/[M12](M12_window_functions.md)).

**SV4 — Üretim Senaryosu (ZORUNLU — bu tamamlanmadan modül bitmiş sayılmaz).**
Elinde MySQL'de çalışan, 6 tablo ve 5 foreign key içeren bir şema var. PostgreSQL'e taşınacak.

Görevin:
1. **Kaybolacak index'leri katalogdan çıkar.** `information_schema.statistics` üzerinden FK'ların otomatik index'lerini listele; hangileri PG'de **yaratılmayacak** olanlar?
2. Her biri için karar ver: PG'de **açıkça yaratılmalı mı, yoksa gereksiz mi?** Gerekçeni iki soruya dayandır — (a) o child sütununda arama yapılıyor mu, (b) parent'ta `DELETE`/`UPDATE` oluyor mu (cascade var mı)?
3. Kararını **ölç**: en az bir FK için index'siz ve index'li cascade `DELETE` sürelerini PG'de karşılaştır (üçer koşum).
4. Ters yönü de yaz: PG'den MySQL'e giderken hangi `CREATE INDEX` satırların **gereksizleşir** ve neden onları silmenin bir bedeli var (`ERROR 1553`)?

Çıktı: göç kontrol listesi + ölçüm tablosu + gerekçe metni.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**T1 — Bir motorun `EXPLAIN` sezgisini diğerine taşımak.**
`EXPLAIN` standartta **yoktur**. "Planda buffer'a bakarım" refleksi MySQL'de karşılıksızdır; "hangi index'ler değerlendirildi" refleksi PG'de karşılıksızdır.
*Doğrusu:* Her motorda önce `EXPLAIN`'in **ne söylemediğini** öğren (§4.5 tablosu).

**T2 — SQLite'ın `EXPLAIN QUERY PLAN`'ıyla performans ayarlamaya çalışmak.**
`SCAN`/`SEARCH` "index kullanıldı mı" der; **değdi mi** demez. Maliyet, satır ve süre yoktur; `EXPLAIN ANALYZE` diye bir komut da yoktur (`Parse error`).
*Doğrusu:* SQLite'ta süreyi dışarıdan ölç, planı yalnız erişim yolu doğrulaması için kullan.

**T3 — MySQL'de `key = NULL` görünce "index bozuk" sanmak.**
`possible_keys` dolu + `key` boş = optimizer index'i **gördü ve reddetti**. Genellikle doğru karardır (§5 A.1: `filtered = 25.55`).
*Doğrusu:* Önce `filtered`/`rows`'a bak. Reddin yanlış olduğunu düşünüyorsan istatistikleri tazele (`ANALYZE TABLE`), sonra gerekiyorsa `FORCE INDEX` ile **ölçerek** karşılaştır.

**T4 — PG'de `SELECT *` yazıp `Index Only Scan` beklemek.**
Tek sütun eklemek erişimi tamamen değiştirir: 26 → 1069 buffer.
*Doğrusu:* Sıcak sorgularda çıktı sütunlarını daralt; gerekiyorsa `INCLUDE` ile index'e koy (bedeli: index 21 → 30 MB).
*MySQL'den gelenlere:* Bu sürprizin kaynağı sizin alışkanlığınız değil, **PG'nin heap yerleşimidir** — MySQL'de PK bedava geldiği için bu refleksi hiç geliştirmediniz.

**T5 — ★ Şemayı `CREATE TABLE` metinlerinden taşımak.**
MySQL'in FK otomatik index'i **DDL'de yoktur**. Metni çevirirsen index'i taşımazsın; hiçbir hata almazsın; üretimde çocuk aramaları ~750–1100× yavaşlar ve cascade `DELETE` ~35× yavaşlar.
*Doğrusu:* Göçte kaynak **katalog**tur, DDL değil: `information_schema.statistics` (MySQL) / `pg_indexes` (PG).

**T6 — Cascade `DELETE` yavaşlığını plan ağacında aramak.**
Ağaç `0.382 ms` derken gerçek süre `32.330 ms` olabilir.
*Doğrusu:* `Trigger for constraint …` satırını oku. Bu satır ağacın **altında**, `Execution Time`'ın **üstündedir** ve gözden kaçmaya çok müsaittir.

**T7 — MySQL'in otomatik index'ini "bedava" sanmak.**
Düşürülemez (`ERROR 1553`) ve her `INSERT`'i vergilendirir ([M17](M17_performans_tuning.md): 4 index ~11× yazma cezası). Child tarafında hiç arama yapmıyor olsan bile onu taşırsın.
*Doğrusu:* MySQL'de FK sayısı bir **yazma maliyeti** kararıdır; PG'de FK ile index kararı **ayrıdır** ve bu bir esneklik avantajıdır.

**T8 — İki motoru karşılaştırırken sonuçların eşit olduğunu doğrulamamak.**
Bu modülde her karşılaştırmadan önce sonuç eşitliği kontrol edildi (`1520` = `1520`, `5` = `5`). Farklı sonuç üreten iki sorgunun süresini karşılaştırmak anlamsızdır.
*Doğrusu:* Önce çıktı eşitliği, sonra süre.

---

### 8. GÜVENLİK GÖZÜYLE

**8.1 `EXPLAIN` bir bilgi sızıntısı kanalıdır — ve kanal genişliği motora göre değişir.**
[M11](M11_query_planner_explain.md) ve [M16a](M16a_sql_injection.md) bu tohumu atmıştı: plan, veriye erişmeden **veri hakkında** bilgi verir. Bu modül farkı ölçülebilir kıldı:

- **PG** `Rows Removed by Filter: 65843`, `Heap Blocks: exact=628`, `Buffers: shared hit=3316` gibi alanlarla tablonun **büyüklüğünü ve dağılımını** açık eder.
- **MySQL** `rows=898742` ve **`filtered=25.55`** ile predicate'in seçiciliğini doğrudan söyler — bir saldırgan için `filtered` neredeyse hazır bir histogram okumasıdır.
- **SQLite** en az sızdırandır (sayı yok), çünkü en az bilgi verir.

**Savunma:** Uygulama rolüne `EXPLAIN` çalıştırma yeteneği bir "salt-okuma kolaylığı" gibi görünür ama seçicilik sızdırır. Çok kiracılı sistemlerde plan çıktısını **kullanıcıya asla yansıtma** (hata ayıklama uçlarında bile); geliştirici araçlarını ayrı ve yetkilendirilmiş bir role bağla.

**8.2 RLS'li tabloda plan, politikanın maliyetini ve varlığını gösterir.**
[M16b](M16b_yetkilendirme_rls.md)/[M18b](M18b_capstone_analitik_tuning.md) RLS predicate'inin plana `Index Cond`/`Filter` olarak düştüğünü ölçmüştü. Bunun güvenlik sonucu: `EXPLAIN` yetkisi olan bir kiracı, **politikanın kendisini** plan metninden okuyabilir (hangi sütuna göre filtrelendiğini). Bu bir veri sızıntısı değil ama bir **mekanizma sızıntısıdır** ve saldırı yüzeyini daraltmaya yardım eder.

**8.3 Otomatik FK index'i bir zamanlama yan kanalını ucuzlatır.**
[M16a](M16a_sql_injection.md) zaman-tabanlı blind injection'ı ölçmüştü (1.02 s vs 0.01 s bantları). MySQL'de FK child sütunu **daima indexli** olduğundan "bu parent'ın çocuğu var mı" sorusu sabit ve çok küçük sürede cevaplanır; PG'de index yoksa aynı soru tam tarama gerektirir. Yani aynı uygulama, MySQL'de daha **tekdüze** (dolayısıyla yan kanal olarak daha az gürültülü) zamanlama üretir. Bu bir "MySQL güvensiz" iddiası **değildir** — yalnız zamanlama temelli savunma varsayımlarının motor değişince **yeniden ölçülmesi** gerektiğinin hatırlatmasıdır.

> **⚠️ Bu bölümdeki üç madde de mekanizma düzeyinde açıklanmıştır; hiçbiri bu modülde saldırı olarak kurulup ölçülmemiştir.** Ölçülen tek şey planların içerdiği alanlardır (§5). Zamanlama yan kanalı ölçümü [M16a](M16a_sql_injection.md)'dadır.

---

### 9. PERFORMANS BOYUTU

Bu modülün tüm ölçümlerinin karar tablosu (1M sipariş / 200K müşteri, üçer koşum, `SET jit=off`):

| Ölçüm | PostgreSQL | MySQL | Fark nereden geliyor? |
|---|---|---|---|
| Join + aralık filtresi (Örnek 1) | **13.831 – 14.709 ms** | 985 – 999 ms | MySQL index'i **reddetti** (`key=NULL`), tam tarama + 123 000 loop |
| Aralık, yalnız index sütunu | 0.768 – 0.891 ms · 26 buf | 1.45 – 1.61 ms | ikisi de covering |
| Aralık + PK sütunu | 3.218 – 4.804 ms · **1069 buf** | 1.69 – 1.74 ms | **PG heap'e gitti, MySQL gitmedi** |
| Aynı sorgu + `INCLUDE(id)` | **0.991 ms · 34 buf** | — | PG paritesi geri geldi (index +%43 boyut) |
| FK child arama | 14.299 – 14.729 ms · 6370 buf | **0.0132 – 0.0192 ms** | MySQL'de **otomatik index** |
| FK child arama, PG'ye index eklendi | **0.047 – 0.050 ms · 4 buf** | 0.0132 – 0.0192 ms | parite (~3× fark, aynı mertebe) |
| Cascade `DELETE` | 22.340 – 32.913 ms | **0.651 – 0.978 ms** | aynı sebep |
| Cascade `DELETE`, PG'ye index eklendi | **0.106 – 0.798 ms** | 0.651 – 0.978 ms | parite |

**Üç eyleme dönüşen sonuç:**

1. **PG'de sıcak sorguların çıktı sütunlarını denetle.** `Index Only Scan`'i bozan şey `WHERE` değil `SELECT`'tir. `INCLUDE` bunu düzeltir; bedeli ölçülebilir (+%43 index).
2. **PG'de her FK için index kararını ayrıca ver.** Otomatik değil. Denetim sorgusu (`pg_constraint` × `pg_index`, [M18b](M18b_capstone_analitik_tuning.md)) yeni devralınan her veritabanında ilk işlerdendir — ve **bilinen-pozitifle** doğrulanmalıdır ([M09](M09_veri_butunlugu.md)).
3. **MySQL'de index reddini `possible_keys`/`key` ile teşhis et.** PG'de aynı teşhis `enable_*` bayrakları + `SET jit=off` gerektirir ([M04a](M04a_join_mekanigi.md)).

> **Ölçüm çerçevesi ([CMP-01](CMP01_window_functions_farklari.md)'in kuralı):** Çapraz-motor **mutlak** oranlar yapılandırmaya duyarlıdır. Taşınabilir olan **yapısal** bulgulardır: `Index Only Scan` → `Bitmap Heap Scan` dönüşümü, `cost=1611`'in değişmemesi, `Trigger for constraint` satırının varlığı, `fk_siparis_musteri` index'inin kendiliğinden doğması. Bunlar planlarda görünür ve ayardan bağımsızdır.

---

### 10. GERÇEK DÜNYA DESENLERİ

**10.1 Desen — "Göçte katalog diff'i"**
Şema göçünde DDL metnini değil **katalogları** karşılaştır. MySQL tarafında:
```sql
SELECT table_name, index_name, group_concat(column_name ORDER BY seq_in_index) AS sutunlar
FROM information_schema.statistics WHERE table_schema = 'uygulama'
GROUP BY table_name, index_name;
```
PG tarafında `pg_indexes`. İki listeyi karşılaştır; MySQL'de olup PG'de olmayan her satır bir **karar noktasıdır** — otomatik FK index'leri tam olarak burada görünür. Bu desen T5'in doğrudan panzehiridir.

**10.2 Desen — "Sıcak sorgu için covering index"**
Bir sorgu profilinde en çok çağrılan 5 sorguyu al; her biri için `SELECT` listesindeki sütunların index'e sığıp sığmadığına bak. PG'de `INCLUDE` ile filtrelenmeyen sütunları taşı ([M10a](M10a_btree_secim_stratejisi.md): `INCLUDE` sütunları **filtrelenemez**). MySQL'de PK zaten oradadır; sen yalnız kalan sütunları düşünürsün. **Aynı hedefe iki motorda farklı index tanımıyla gidilir** — ve SV3'ün konusu budur.

**10.3 Desen — "Cascade'i ölçmeden üretime alma"**
`ON DELETE CASCADE` yazmak kolaydır; maliyeti plan ağacında görünmez. Üretime almadan önce PG'de `EXPLAIN (ANALYZE)` ile `Trigger for constraint` satırını **oku**; MySQL'de `EXPLAIN ANALYZE` tek tablolu `DELETE`'i desteklemediği için sunucu tarafı zaman damgasıyla (veya `performance_schema` ile) ölç. Silme kaskadı derinleştikçe (torun tablolar) bu satırların sayısı artar.

---

### 11. MİNİ PROJE

**Görev:** Bir "göç denetim raporu" üret. Bu modülün tezgahını (`musteri` + `siparis` + 1 FK) MySQL'den PG'ye taşıyor gibi davran ve şu üç soruyu **ölçerek** cevapla:

1. **Hangi index MySQL'de var, PG'de yok?** Katalog sorgularıyla listele (10.1 deseni).
2. **O index olmadan hangi işlemler ne kadar yavaşlar?** En az iki işlem ölç: child arama ve cascade `DELETE` (üçer koşum, bant olarak).
3. **PG'de index'i eklemenin bedeli nedir?** Index boyutunu ve — [M17](M17_performans_tuning.md)'nin kuralı gereği — bir `INSERT` yükü üzerindeki etkisini tartış (ölçebiliyorsan ölç, ölçemiyorsan **ölçmediğini yaz**).

Rapor şu tabloyla bitmeli:

| İşlem | PG index'siz | PG index'li | MySQL (otomatik) | Karar |
|---|---|---|---|---|
| Çocuk arama | 14.299 – 14.729 ms | 0.047 – 0.050 ms | 0.0132 – 0.0192 ms | index **gerekli** |
| Cascade `DELETE` | 22.340 – 32.913 ms | 0.106 – 0.798 ms | 0.651 – 0.978 ms | index **gerekli** |

*(Yukarıdaki satırlar bu modülde ölçülmüş referans değerlerdir; kendi koşumunda bantlar kayabilir — kaymanın **oranı** korunmalı.)*

**Savunman gereken karar:** Bu tezgahta index açıkça gerekli çıktı. Hangi durumda **gerekmezdi**? (Cevap: child sütununda hiç arama yapılmıyorsa **ve** parent'tan `DELETE`/`UPDATE` hiç gelmiyorsa. O zaman index yalnız yazma vergisi olur — ve MySQL'de bu vergiden **kaçamazsın**.)

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/CMP03a](../cevaplar/CMP03a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Aynı sorgu PG'de 14 ms, MySQL'de 990 ms sürdü ve ikisi de 1520 döndürdü.** MySQL'in yavaşlığının sebebini `EXPLAIN ANALYZE` ağacından **bulamazsın**; hangi araç ve hangi iki sütun cevabı veriyor?

2. **Bir sorguya `id` sütunu eklendi ve PG'de buffer 26'dan 1069'a çıktı, MySQL'de hiçbir şey değişmedi.** Bu farkı, iki motorun ikincil index girdilerinde **ne sakladığı** üzerinden açıkla. MySQL'in avantajı gerçekten bedava mı?

3. **Bu `DELETE` planının toplamı 0.382 ms diyor ama `Execution Time` 32.330 ms.** Fark nerede raporlanıyor, ve bu satırı görmezden gelen bir geliştirici hangi yanlış sonuca varır?

4. **Bir ekip MySQL şemasını `CREATE TABLE` metinlerini çevirerek PG'ye taşıdı. Hiç hata almadılar.** Üretimde hangi iki işlem yavaşladı ve **neden hiç hata alınmadı**? Göçü doğru yapmak için hangi kaynağı kullanmaları gerekirdi?

5. **`DROP INDEX fk_siparis_musteri ON siparis;` → `ERROR 1553`.** Bu hata bir kısıtlama mı yoksa bir koruma mı? Child sütununda hiç arama yapmayan bir tablo için MySQL'de bu index'ten kurtulmanın **tek yolu** nedir ve bedeli nedir?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Üç motorun `EXPLAIN`'inin hangi alanı **içermediğini** söyleyebiliyorum | ☐ Evet ☐ Hayır | |
| MySQL'de `possible_keys` dolu / `key` boş durumunu teşhis ediyorum | ☐ Evet ☐ Hayır | |
| `filtered` sütununu okuyup index reddinin savunulabilirliğini tartıyorum | ☐ Evet ☐ Hayır | |
| Clustered ile heap yerleşimi arasındaki farkı **plan üzerinden** açıklıyorum | ☐ Evet ☐ Hayır | |
| PG'de `Index Only Scan`'i bozan şeyin `SELECT` listesi olduğunu biliyorum | ☐ Evet ☐ Hayır | |
| `INCLUDE` ile covering index kurup bedelini ölçüyorum | ☐ Evet ☐ Hayır | |
| MySQL'in FK otomatik index'ini katalogdan tespit ediyorum | ☐ Evet ☐ Hayır | |
| `Trigger for constraint` satırını okuyup cascade maliyetini buluyorum | ☐ Evet ☐ Hayır | |
| Göçte DDL yerine katalog kullanmam gerektiğini biliyorum | ☐ Evet ☐ Hayır | |
| Karşılaştırma öncesi sonuç eşitliğini doğruluyorum | ☐ Evet ☐ Hayır | |
| Göç denetim raporu yazıp kararı ölçümle savunuyorum (SV4) | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
CMP-03a — PLANIN DILI VE FIZIKSEL YERLESIM (PG vs MySQL)
────────────────────────────────────────────────────────
Temel Kavram : Plan bir STRATEJI anlatir; stratejiyi mumkun kilan
               sey FIZIKSEL YERLESIMDIR.

EXPLAIN NE SOYLEMEZ:
  PG     : hangi index'ler degerlendirilip REDDEDILDI
  MySQL  : BUFFER / I/O · kisit-trigger maliyeti · DELETE/UPDATE'te ANALYZE
  SQLite : maliyet · satir · SURE  (EXPLAIN ANALYZE komutu YOK)

YERLESIM:
  PG     : heap + (anahtar, ctid).  PK SIRADAN bir index.
           index'te olmayan sutun -> HEAP ERISIMI zorunlu.
  InnoDB : tablo = PK'ya gore sirali B-tree.  PRIMARY = TABLONUN KENDISI.
           her ikincil index girdisi (anahtar, PK) -> PK ORADA ZATEN VAR.

OLCULEN SONUCLAR:
  +id  -> PG  Index Only Scan -> Bitmap Heap Scan, 26 -> 1069 buffer (~41x)
          MySQL  ayni dugum, AYNI cost=1611, Using index  (fark YOK)
  PG cozumu: INCLUDE (id) -> 34 buffer, index 21 -> 30 MB (+%43)
  FK   -> MySQL child sutununa index OTOMATIK yaratir, PG YARATMAZ
          cocuk arama : 14.3-14.7 ms  vs  0.013-0.019 ms  (~750-1100x)
          cascade DEL : 22.3-32.9 ms  vs  0.651-0.978 ms
          PG'ye index eklenince PARITE (0.047-0.050 / 0.106-0.798)
  MySQL otomatik index tek basina DUSURULEMEZ -> ERROR 1553
          (FK'yi kapsayan baska bir index varsa dusurulebilir)

Altin Kural  : Semayi DDL metninden degil KATALOGDAN tasi.
Tuzak        : Cascade maliyeti plan AGACINDA yok —
               "Trigger for constraint" satirinda (0.382 vs 32.330 ms).
────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

**PostgreSQL 17 (birincil kaynak):**
- `EXPLAIN` — tüm seçenekler: https://www.postgresql.org/docs/17/sql-explain.html
- Using EXPLAIN (plan okuma rehberi): https://www.postgresql.org/docs/17/using-explain.html
- Index-Only Scans and Covering Indexes (`INCLUDE`): https://www.postgresql.org/docs/17/indexes-index-only-scans.html
- Database Physical Storage (heap, `ctid`, sayfa yapısı): https://www.postgresql.org/docs/17/storage.html
- `CREATE TABLE` — `REFERENCES` ve FK davranışı: https://www.postgresql.org/docs/17/sql-createtable.html

**MySQL 8.4 (birincil kaynak):**
- `EXPLAIN` çıktı biçimi (`possible_keys`, `key`, `filtered`): https://dev.mysql.com/doc/refman/8.4/en/explain-output.html
- `EXPLAIN ANALYZE`: https://dev.mysql.com/doc/refman/8.4/en/explain.html
- Clustered and Secondary Indexes (**bu modülün çekirdeği**): https://dev.mysql.com/doc/refman/8.4/en/innodb-index-types.html
- `FOREIGN KEY` Constraints — otomatik index kuralı: https://dev.mysql.com/doc/refman/8.4/en/create-table-foreign-keys.html

**SQLite 3.52 (birincil kaynak):**
- `EXPLAIN QUERY PLAN`: https://www.sqlite.org/eqp.html
- The `ROWID` and `INTEGER PRIMARY KEY` / `WITHOUT ROWID`: https://www.sqlite.org/withoutrowid.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modül CMP-03'ün devraldığı **sekiz borcun üçünü** kapattı:

- [x] **EXPLAIN biçimleri** ([M11](M11_query_planner_explain.md), [M17](M17_performans_tuning.md)) — üç dil, §4.5 tablosu, her birinin **söylemediği**.
- [x] **Clustered vs heap** ([M10a](M10a_btree_secim_stratejisi.md)) — "MySQL'de bedava, PG'de 109×" iki motorda ölçüldü (bu tezgahta 41× buffer) ve `INCLUDE` ile çözümü gösterildi.
- [x] **FK otomatik index** ([M09](M09_veri_butunlugu.md), [M18b](M18b_capstone_analitik_tuning.md)) — iki yaka ölçüldü; [M18b](M18b_capstone_analitik_tuning.md)'nin ~150× ve ~29× bulgularının MySQL'de **neden oluşamayacağı** kanıtlandı.

**[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'ye devredilen beş borç:**

- **Index'in kilit hacmine etkisi** ([CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin **tek açık borcu**): InnoDB'de gap lock taranan satır sayısına bağlıdır; index taranan satırı azaltır, dolayısıyla **kilit hacmini** de azaltır. [CMP-02](CMP02_izolasyon_mvcc_farklari.md) bunu Bölüm F'de öneri olarak yazdı, **ölçmedi**.
- **`Materialize` window'a mı özgü?** ([CMP-01](CMP01_window_functions_farklari.md)) — [CMP-01](CMP01_window_functions_farklari.md) MySQL'in türetilmiş tabloyu maddeleştirdiğini window bağlamında ölçtü; bunun genel bir davranış olup olmadığı sınanmadı.
- **`tmp_table_size`** ([CMP-01](CMP01_window_functions_farklari.md)) — ara tablonun 16 MB sınırını aşıp diske taştığı bir **çıkarımdı**; ayar değiştirilip ölçülmedi.
- **MySQL'de index `ORDER BY`'da `Sort`'u kaldırır mı?** ([CMP-01](CMP01_window_functions_farklari.md)) — window'da kaldırmadığı ölçüldü; bunun window'a özgü mü yoksa genel mi olduğu açık.
- **MySQL'de `LATERAL` ile grup-başına top-N** ([CMP-01](CMP01_window_functions_farklari.md)) — önerildi, koşturulmadı.

**Sıradaki: [CMP-03b](CMP03b_indexin_ikinci_yuzu.md) — Index'in İkinci Yüzü.** Tezi: bu modül index'in **plana** ne yaptığını gösterdi; [CMP-03b](CMP03b_indexin_ikinci_yuzu.md) index'in **kilide** ve **yürütme yapısına** ne yaptığını gösterecek. Ön koşulu bu modüldür.

**[CMP-03b](CMP03b_indexin_ikinci_yuzu.md) müfredatın son modülüdür** ve [başarı ölçütleriyle](../CALISMA_KURALLARI.md#başarı-ölçütleri) kapanışı da o yapacaktır.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)

### ➡️ Sıradaki Modüller
- [CMP-03b — CMP-03b: Index'in İkinci Yüzü ⭐ MÜFREDAT SONU](CMP03b_indexin_ikinci_yuzu.md)

### 🗂️ Aynı Faz: CMP Karşılaştırma
- [CMP-01 — CMP-01: Window Functions Farkları](CMP01_window_functions_farklari.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](CMP02_izolasyon_mvcc_farklari.md)
- [CMP-03b — CMP-03b: Index'in İkinci Yüzü ⭐ MÜFREDAT SONU](CMP03b_indexin_ikinci_yuzu.md)

### 💡 Temel Kavramlar
- `EXPLAIN üç-dil`
- `clustered-index`
- `heap+ctid`
- `FK-otomatik-index`
- `Trigger-for-constraint`
- `possible_keys`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
