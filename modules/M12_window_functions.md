---
id: M12
title: "Window Functions"
subtitle: "OVER, PARTITION BY, Frame Specs, 11 Fonksiyon"
phase: "Faz-2 Çekirdek"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - window-functions
  - over
  - partition-by
  - frame
  - rank
  - row_number
  - analitik
  - run-condition
prereqs: ["[[M07_cte|M07]]", "[[M11_query_planner_explain|M11]]"]
next: ["[[M13a_transaction_acid_izolasyon|M13a]]", "[[M13b_mvcc_icten_disa|M13b]]", "[[CMP01_window_functions_farklari|CMP-01]]"]
kavramlar: ["OVER", "PARTITION BY", "WINDOW", "ROW_NUMBER", "RANK", "DENSE_RANK", "NTILE", "LAG"]
ozet: "Tez: window bir AGREGA DEĞİL SÜTUN ÜRETİCİSİ. Varsayılan frame tuzağı, pencere paylaşımı bir performans aracı."
type: modül
---

# MODÜL [M12](M12_window_functions.md): WINDOW FUNCTIONS — OVER, PARTITION BY, FRAME SPECS
## Faz: Çekirdek (SON MODÜL) | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~5 saat

---

### META
- **Bağımlılık:** [M07](M07_cte.md) (CTE) · [M11](M11_query_planner_explain.md) (plan okuma — `WindowAgg` için)
- **Sonraki:** [M13a](M13a_transaction_acid_izolasyon.md) (Transaction + ACID + İzolasyon Seviyeleri) → [M13b](M13b_mvcc_icten_disa.md) (MVCC İçten Dışa) · [CMP-01](CMP01_window_functions_farklari.md) (window farkları, PG vs MySQL)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m12.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** `OVER`, `PARTITION BY`, pencere içi `ORDER BY`, `WINDOW` cümlesi, mantıksal işlem sırası, sıralama fonksiyonları (`row_number`/`rank`/`dense_rank`), dağılım (`percent_rank`/`cume_dist`/`ntile`), konum (`lag`/`lead`/`first_value`/`last_value`/`nth_value`), frame belirtimi, `ROWS` vs `RANGE` vs `GROUPS`, varsayılan frame tuzağı, `EXCLUDE` (4 çeşit), kayan pencere, kümülatif toplam, `WindowAgg`, `Run Condition`, pencere-sıralama uyumu

> **Sınır notu.** [M06b](M06b_set_lateral.md) `ROW_NUMBER()`'ı **kullandı** ama öğretmedi: `LATERAL` ile karşılaştırma tabanı olarak (§9.2, o verideki ~2500× ölçümü). Bu modül window fonksiyonlarının kendisini öğretir. Derin PG↔MySQL karşılaştırması **[CMP-01](CMP01_window_functions_farklari.md)**'e aittir.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** 11 window fonksiyonunu ve üç frame kipini; varsayılan frame'in ne olduğunu.
- **Anlar:** `GROUP BY`'ın satırı neden kaybettiğini, window'un neden kaybetmediğini; window fonksiyonlarının `WHERE`'den **sonra** çalıştığını ve bunun iki sonucunu.
- **Uygular:** Sıra, pay, kümülatif toplam, aya göre fark ve kayan ortalama hesaplayan analitik sorgular yazar; frame'i açıkça belirtir.
- **Analiz eder:** `last_value()`'un "yanlış" sonucunu varsayılan frame ile açıklar; `ROWS`/`RANGE`/`GROUPS` farkını eşitlikli veride gösterir; `WindowAgg` + `Sort` düğümlerini [M11](M11_query_planner_explain.md)'in araçlarıyla okur.
- **Değerlendirir:** Aynı raporda kaç ayrı pencere tanımı olması gerektiğine karar verir; pencere sıralamalarını uyumlu tasarlamanın maliyetini ölçer.
- **Yeni durumda üretir:** Altı metrikli bir satıcı performans raporunu tek sorguda kurar, plan düğüm sayısını gerekçelendirir ve motorlar arası taşınabilirliğini değerlendirir.

---

### 2. NEDEN BU MODÜL VAR?

Satış müdürü şunu istiyor: *"Her satıcının aylık cirosunu listele; yanında bölgesindeki sırasını, bölge cirosundan aldığı payı, yılbaşından beri kümülatif toplamını ve geçen aya göre değişimini de göster."*

[M05](M05_aggregate_group_by.md)'i bilen biri `GROUP BY bolge, satici, ay` yazar ve ciroları alır. Ama "bölgedeki sıra" için bölge toplamına, "pay" için de aynı toplama ihtiyacı var — oysa gruplayınca **satır kayboldu**. Klasik çözüm: aynı tabloyu bir daha tarayıp `GROUP BY bolge` ile toplamı çıkarmak ve geri `JOIN`'lemek. Sonra kümülatif için üçüncü tarama, geçen ay için `LAG` yerine kendine `LEFT JOIN`… Beş taramalı, okunması imkânsız bir sorgu.

Window fonksiyonları bu problemi ortadan kaldırır: **satırı koruyarak** grup hesabı yapar. §11'de aynı rapor **tek sorguda, üç `WindowAgg` düğümüyle** kuruluyor.

Ve bir de şu var: [M06b](M06b_set_lateral.md)'de `LATERAL`'ın `ROW_NUMBER()`'ı o veri dağılımında ~2500 kat yendiğini ölçmüştük. O ölçüm window fonksiyonlarının *kötü* olduğunu göstermiyordu — yanlış kullanıldığında pahalı olduğunu gösteriyordu. Bu modül doğru kullanımı ve `Run Condition` optimizasyonunu (§5 Örnek 11) kuruyor.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 `GROUP BY` satırı yok eder, window fonksiyonu etmez

Aynı hesap, iki farklı sonuç kümesi şekli:

```
GROUP BY bolge                          OVER (PARTITION BY bolge)
┌───────┬─────────┐                     ┌────┬───────┬────────┬──────────────┐
│ bolge │ ciro    │                     │ id │ bolge │ tutar  │ bolge_cirosu │
├───────┼─────────┤                     ├────┼───────┼────────┼──────────────┤
│ Guney │ 1700.00 │   10 satır → 2      │  1 │ Kuzey │ 100.00 │       850.00 │
│ Kuzey │  850.00 │                     │  2 │ Kuzey │ 150.00 │       850.00 │
└───────┴─────────┘                     │ ...│  ...  │  ...   │      ...     │
                                         └────┴───────┴────────┴──────────────┘
                                         10 satır → 10 satır
```

**Anahtar sezgi:** Window fonksiyonu bir **agrega değil, bir sütun üreticisidir**. Satırları birleştirmez; her satırın yanına, o satırın *ait olduğu pencereye* bakarak hesaplanmış bir değer koyar. Bu yüzden `GROUP BY` ile birlikte de kullanılabilir (§11) — pencere, gruplamadan **sonraki** satırlar üzerinde çalışır.

#### 3.2 Mantıksal işlem sırası: window `WHERE`'den sonra, `ORDER BY`'dan önce

[M02](M02_select_temelleri.md)'de kurduğumuz sıra genişliyor:

```
FROM → WHERE → GROUP BY → HAVING → *** WINDOW *** → SELECT → DISTINCT → ORDER BY → LIMIT
```

Bunun **iki** somut sonucu var ve ikisi de sınavdan çıkar:

1. **`WHERE` içinde window fonksiyonu kullanılamaz** — henüz hesaplanmamıştır. `WHERE row_number() OVER (...) <= 3` sözdizimi hatası verir (§5 Örnek 2). Çözüm alt sorgu/CTE ile sarmalamak.
2. **`WHERE` pencereyi daraltır** — filtre window'dan önce çalıştığı için pencere, filtreden **geçen** satırlardan oluşur. `WHERE ay=1` eklemek bölge toplamını 850'den 400'e düşürür (§5 Örnek 2-E). Bu bir hata değil, tanımın sonucudur; ama rapor yazarken bilinmezse yanlış sayı üretir.

#### 3.3 Pencere üç parçadan oluşur

```sql
fonksiyon() OVER ( PARTITION BY ...   ORDER BY ...        frame_belirtimi )
                   └─ hangi gruplar ┘ └─ grup içi sıra ┘ └─ hangi satırlar ┘
```

- **`PARTITION BY`** — pencereyi bölümler; her bölümde hesap sıfırdan başlar. Yazılmazsa tüm sonuç kümesi tek bölümdür.
- **`ORDER BY`** — bölüm içi sırayı belirler. Sıralama fonksiyonları (`row_number` vb.) için zorunludur; ama **ikinci, sinsi bir işi daha vardır**: varsayılan frame'i değiştirir.
- **frame** — o satır için hesaba **hangi satırların** girdiği. Yazılmazsa varsayılan devreye girer.

#### 3.4 Varsayılan frame — modülün en pahalı tuzağı

Frame yazmazsan iki farklı varsayılan geçerlidir ve hangisi olduğu `ORDER BY`'a bağlıdır:

```
ORDER BY YOK  →  frame = TÜM BÖLÜM
ORDER BY VAR  →  frame = RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
                         (yani "bölümün başından şu ana kadar")
```

İkinci satır `sum()` için tam istediğin şeydir — kümülatif toplam bedava gelir. Ama `last_value()` için **felaket**tir: `RANGE` frame'i mevcut satırın **son eşdeğerinde** (peer: `ORDER BY` değeri aynı olan son satır) biter. Bu yüzden `last_value(x) OVER (ORDER BY x)` her satırda o satırın kendi `x` değerini döndürür; eşitlik varsa **başka sütunlarda** ise son eşdeğerin değeri gelir (Ali'nin satırında Ayşe). İnsanlar insanlar "PostgreSQL bozuk" diye şikâyet eder. §5 Örnek 6'da hem hatalı hem doğru hâli ölçülüyor.

**Kural:** `first_value` varsayılan frame'le doğru çalışır (bölümün başı frame'in içindedir), `last_value` ve `nth_value` **çalışmaz** — onlarda frame'i açıkça `ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING` yaz.

#### 3.5 Üç frame kipi: neyi sayıyorsun?

```
ROWS   → FİZİKSEL satır sayar        : "önceki 1 satır"
RANGE  → DEĞER uzaklığı sayar        : "değeri v-1 ile v arasında olanlar"
GROUPS → EŞİT DEĞER GRUBU sayar      : "önceki 1 eşitlik grubu"
```

Üçü, veride **eşitlik (peer) yoksa** aynı sonucu verir. Eşitlik varsa ayrışırlar — ve `RANGE` ile `GROUPS` da yalnız **sayısal offset** kullanıldığında birbirinden ayrışır. §5 Örnek 7 bu ayrımı 1,1,2,5 değerleriyle tek tabloda gösteriyor.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Window fonksiyonları SQL:2003'te standarda girdi; `GROUPS` kipi ve `EXCLUDE` cümlesi SQL:2011'de eklendi. Standart sözdizimi:

```sql
fonksiyon() OVER (
  [PARTITION BY ifade, ...]
  [ORDER BY ifade [ASC|DESC] [NULLS {FIRST|LAST}], ...]
  [{ROWS|RANGE|GROUPS} frame_baslangic |
   {ROWS|RANGE|GROUPS} BETWEEN frame_baslangic AND frame_bitis]
  [EXCLUDE {CURRENT ROW|GROUP|TIES|NO OTHERS}]
)
-- yeniden kullanım:
... WINDOW w AS (PARTITION BY ... ORDER BY ...) ... OVER w ...
```

Frame sınırları: `UNBOUNDED PRECEDING`, `n PRECEDING`, `CURRENT ROW`, `n FOLLOWING`, `UNBOUNDED FOLLOWING`.

**Standartlaşma durumu üç motorda** (§4.5'te ölçüldü): temel sözdizimi ve `ROWS`/`RANGE` üçünde de var; `GROUPS` ve `EXCLUDE` yalnız PostgreSQL ve **SQLite**'ta.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**11 window fonksiyonu** (katalogdan doğrulandı — `pg_proc` içinde `prokind='w'`):

```
cume_dist  dense_rank  first_value  lag  last_value  lead
nth_value  ntile  percent_rank  rank  row_number
```

Bunlara ek olarak **her agrega fonksiyonu** window olarak kullanılabilir: `sum() OVER`, `avg() OVER`, `count() OVER`, `array_agg() OVER`, hatta `string_agg() OVER`.

**[M12](M12_window_functions.md)'ye özgü PG yetenekleri:**

| Yetenek | Not |
|---|---|
| `GROUPS` frame kipi | PG 11+ |
| `EXCLUDE` (4 çeşit) | PG 11+ |
| `WINDOW` cümlesi | pencere tanımını yeniden kullan; plan tarafında **sort paylaşımı** sağlar (§5 Örnek 12) |
| `Run Condition` | PG 15+; `row_number() <= N` filtresini `WindowAgg`'in içine iter (§5 Örnek 11) |
| `Incremental Sort` | PG 13+; index kısmi sıra sağlıyorsa tam sort yerine artımlı sort (§5 Örnek 12) |

**Tip tuzağı:** `percent_rank()` ve `cume_dist()` `double precision` döndürür. PG'nin iki argümanlı `round()`'u yalnız `numeric` kabul eder:

```sql
round(percent_rank() OVER w, 3)              -- ✗ ERROR: function round(double precision, integer) does not exist
round(percent_rank() OVER w :: numeric, 3)   -- ✓
```

> [!NOTE]
> **Sürüm notu:** `lag/lead/first_value/last_value/nth_value` için standarttaki `IGNORE NULLS` PostgreSQL 17 ve 18'de **yoktur**. Gelecek bir sürüm için önerilmiştir; PG'de "son NULL olmayan değer" deseni hâlâ gruplama hilesiyle (`count(x) OVER (...)` ile grup numarası) yapılır. Motor karşılaştırması: [CMP-01](CMP01_window_functions_farklari.md).

#### 4.3 SQLite Davranışı [SQLite]

> **Bu alt bölümün ve §4.4'ün tablosu:** 5 satırlık `satis` = §5 semantik tezgâhının Kuzey satırları (id 1–5). PostgreSQL tezgâhında `test_m12.satis5` olarak hazırdır. SQLite ve MySQL'de elle kur (iki motorda da çalışır):
> ```sql
> CREATE TABLE satis (id INT PRIMARY KEY, bolge VARCHAR(10), satici VARCHAR(20), ay INT, tutar NUMERIC(10,2));
> INSERT INTO satis VALUES (1,'Kuzey','Ali',1,100),(2,'Kuzey','Ali',2,150),(3,'Kuzey','Ayse',1,100),
>                          (4,'Kuzey','Ayse',2,300),(5,'Kuzey','Mehmet',1,200);
> ```

SQLite 3.25+ window fonksiyonlarını destekler ve **şaşırtıcı derecede tam**: `GROUPS` ve dört `EXCLUDE` çeşidi çalışır — yani bu konuda **MySQL 8.4'ten daha standart-uyumlu**.

```sql
SELECT tutar,
  SUM(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) hepsi,
  SUM(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE CURRENT ROW) ex_cur,
  SUM(tutar) OVER (ORDER BY tutar RANGE BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE GROUP) ex_grp,
  SUM(tutar) OVER (ORDER BY tutar RANGE BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE TIES) ex_ties
FROM satis ORDER BY tutar;
```
```
100.0|850.0|750.0|650.0|750.0
100.0|850.0|750.0|650.0|750.0
150.0|850.0|700.0|700.0|850.0
200.0|850.0|650.0|650.0|850.0
300.0|850.0|550.0|550.0|850.0
```

Bu değerler PostgreSQL'in aynı sorgudaki çıktısıyla **birebir aynıdır** (§5 Örnek 9 ile karşılaştır).

`GROUPS` de çalışıyor:
```
SELECT id, tutar, SUM(tutar) OVER (ORDER BY tutar GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW) g FROM satis ORDER BY tutar;
1|100.0|200.0
3|100.0|200.0
2|150.0|350.0
5|200.0|350.0
4|300.0|500.0
```

**Plan tarafı** — SQLite window'u bir **co-routine** olarak uygular:
```
EXPLAIN QUERY PLAN SELECT tutar, ROW_NUMBER() OVER (PARTITION BY bolge ORDER BY tutar DESC) FROM satis;
QUERY PLAN
|--CO-ROUTINE (subquery-2)
|  |--SCAN satis
|  `--USE TEMP B-TREE FOR ORDER BY
`--SCAN (subquery-2)
```
`USE TEMP B-TREE FOR ORDER BY` = PostgreSQL'in `Sort` düğümünün karşılığı ([M11](M11_query_planner_explain.md) §4.3). `CO-ROUTINE` ise pencere hesabının ayrı bir üretici olarak çalıştığını gösterir.

#### 4.4 MySQL Davranışı [MySQL]

MySQL 8.0+ window fonksiyonlarını destekler (5.7'de **yoktu** — eski sürümlerden gelen kod bunu bilmez). Temel işlevler ve `WINDOW` cümlesi çalışır:

```sql
SELECT tutar, ROW_NUMBER() OVER w rn, RANK() OVER w rnk, DENSE_RANK() OVER w dr
FROM satis WINDOW w AS (ORDER BY tutar DESC) ORDER BY tutar DESC;
```
```
tutar	rn	rnk	dr
300.00	1	1	1
200.00	2	2	2
150.00	3	3	3
100.00	4	4	4
100.00	5	4	4
```

`ROWS` ve `RANGE` frame'leri çalışıyor:
```
-- ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING
1	100.00	250.00
2	150.00	350.00
3	100.00	550.00
4	300.00	600.00
5	200.00	500.00

-- RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW (eşitlikli veride)
1	100.00	200.00
3	100.00	200.00
2	150.00	350.00
```

**Ama `GROUPS` ve `EXCLUDE` YOKTUR** — ve hata mesajı bunu açıkça söylüyor:
```
SELECT SUM(tutar) OVER (ORDER BY tutar GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW) FROM satis;
ERROR 1235 (42000): This version of MySQL doesn't yet support 'GROUPS'

SELECT SUM(tutar) OVER (ORDER BY tutar ROWS UNBOUNDED PRECEDING EXCLUDE CURRENT ROW) FROM satis;
ERROR 1235 (42000): This version of MySQL doesn't yet support 'EXCLUDE'
```

`ERROR 1235` "henüz desteklemiyor" der — yani sözdizimi tanınıyor ama uygulanmıyor. [M09](M09_veri_butunlugu.md)/[M10b](M10b_ozel_index_tipleri.md)'deki **sessiz kabul** tuzaklarının aksine bu **dürüst bir red**; sessizce yanlış sonuç vermiyor.

**Plan tarafı** — `EXPLAIN ANALYZE` window'u açıkça gösteriyor:
```
-> Window aggregate: row_number() OVER (PARTITION BY satis.bolge ORDER BY satis.tutar desc )  (cost=0 rows=5) (actual time=0.726..0.752 rows=5 loops=1)
    -> Sort: satis.bolge, satis.tutar DESC  (cost=0.75 rows=5) (actual time=0.524..0.525 rows=5 loops=1)
        -> Table scan on satis  (cost=0.75 rows=5) (actual time=0.0276..0.0304 rows=5 loops=1)
```
`Window aggregate` = PG'nin `WindowAgg`'i; altındaki `Sort` da aynı role sahip. [M11](M11_query_planner_explain.md)'in `loops` semantiği burada da geçerli.

#### 4.5 Motor karşılaştırma tablosu

| Yetenek | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| Temel `OVER` / `PARTITION BY` | ✅ | ✅ | ✅ (8.0+) |
| 11 sıralama/dağılım/konum fonksiyonu | ✅ | ✅ | ✅ |
| Agrega fonksiyonları window olarak | ✅ | ✅ | ✅ |
| `WINDOW` cümlesi | ✅ | ✅ | ✅ |
| `ROWS` frame | ✅ | ✅ | ✅ |
| `RANGE` frame | ✅ | ✅ | ✅ |
| **`GROUPS` frame** | ✅ | ✅ | ❌ `ERROR 1235` |
| **`EXCLUDE` (4 çeşit)** | ✅ | ✅ **PG ile birebir** | ❌ `ERROR 1235` |
| Plan düğüm adı | `WindowAgg` | `CO-ROUTINE` | `Window aggregate` |
| Sort düğümü | `Sort` / `Incremental Sort` | `USE TEMP B-TREE` | `Sort` |
| `Run Condition` optimizasyonu | ✅ (15+) | ❌ | ❌ |

**Okunması gereken satır:** `GROUPS`/`EXCLUDE` satırlarında **SQLite, MySQL'i geçiyor.** "Küçük motor daha az yetenekli" varsayımı burada yanlış. Taşınabilirlik hedefliyorsan bu iki özelliği kullanma; MySQL'de karşılığını elle yazmak gerekir. Daha derin karşılaştırma **[CMP-01](CMP01_window_functions_farklari.md)**'e aittir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

**Semantik tezgahı** — 10 satır, elle doğrulanabilir (izole `test_m12.satis`). Kurulum: `psql -d sql_egitim -f seed/tezgah/m12.sql`, sonra oturumda `SET search_path = test_m12, egitim, public;` — örneklerdeki öneksiz tablolar (`satis`, `olay`, `f`…) `test_m12`'den okunur:
```
 id | bolge | satici | ay | tutar
----+-------+--------+----+--------
  1 | Kuzey | Ali    |  1 | 100.00
  2 | Kuzey | Ali    |  2 | 150.00
  3 | Kuzey | Ayse   |  1 | 100.00
  4 | Kuzey | Ayse   |  2 | 300.00
  5 | Kuzey | Mehmet |  1 | 200.00
  6 | Guney | Fatma  |  1 | 400.00
  7 | Guney | Fatma  |  2 | 250.00
  8 | Guney | Zeynep |  1 | 400.00
  9 | Guney | Emre   |  1 |  50.00
 10 | Guney | Emre   |  2 | 600.00
```
Kuzey toplamı 850, Guney 1700, genel 2550. **Ölçek tezgahı** (§5 Örnek 10-12): `test_m12.olay`, 1 000 000 satır / 200 000 grup. Tüm ölçümler `SET jit = off`.

#### Örnek 1: Aynı hesap, iki sonuç şekli

```sql
SELECT bolge, sum(tutar) AS ciro FROM satis GROUP BY bolge ORDER BY bolge;
```
```
 bolge |  ciro
-------+---------
 Guney | 1700.00
 Kuzey |  850.00
(2 rows)
```
```sql
SELECT id, bolge, satici, tutar, sum(tutar) OVER (PARTITION BY bolge) AS bolge_cirosu
FROM satis ORDER BY bolge DESC, id;
```
```
 id | bolge | satici | tutar  | bolge_cirosu
----+-------+--------+--------+--------------
  1 | Kuzey | Ali    | 100.00 |       850.00
  2 | Kuzey | Ali    | 150.00 |       850.00
  3 | Kuzey | Ayse   | 100.00 |       850.00
  4 | Kuzey | Ayse   | 300.00 |       850.00
  5 | Kuzey | Mehmet | 200.00 |       850.00
  6 | Guney | Fatma  | 400.00 |      1700.00
  7 | Guney | Fatma  | 250.00 |      1700.00
  8 | Guney | Zeynep | 400.00 |      1700.00
  9 | Guney | Emre   |  50.00 |      1700.00
 10 | Guney | Emre   | 600.00 |      1700.00
(10 rows)
```

**`OVER ()` — boş pencere, tüm sonuç kümesi tek bölüm.** "Payını hesapla" deseni:
```sql
SELECT id, tutar, sum(tutar) OVER () AS genel_toplam,
       round(100.0*tutar/sum(tutar) OVER (),2) AS yuzde
FROM satis ORDER BY id LIMIT 4;
```
```
 id | tutar  | genel_toplam | yuzde
----+--------+--------------+-------
  1 | 100.00 |      2550.00 |  3.92
  2 | 150.00 |      2550.00 |  5.88
  3 | 100.00 |      2550.00 |  3.92
  4 | 300.00 |      2550.00 | 11.76
```

**Yorum:** İkinci sorgu, `GROUP BY`'ın verdiği toplamı **satır başına** taşıyor. Aynı işi `GROUP BY` + `JOIN` ile yapmak tabloyu iki kez okumak demektir; window tek geçişte yapar. Yüzde hesabı bunun en yaygın kullanımıdır — payda her satırda hazırdır.

#### Örnek 2: Mantıksal sıra — iki sonuç

**(a) `WHERE` içinde window kullanılamaz:**
```sql
SELECT id, tutar FROM satis WHERE row_number() OVER (ORDER BY tutar DESC) <= 3;
```
```
ERROR:  window functions are not allowed in WHERE
LINE 1: SELECT id, tutar FROM satis WHERE row_number() OVER (ORDER B...
                                          ^
```
Doğrusu — alt sorgu ile sarmala ([M07](M07_cte.md)'nin CTE'si de olur):
```sql
SELECT id, tutar, rn FROM (
  SELECT id, tutar, row_number() OVER (ORDER BY tutar DESC) AS rn FROM satis
) x WHERE rn <= 3 ORDER BY rn;
```
```
 id | tutar  | rn
----+--------+----
 10 | 600.00 |  1
  6 | 400.00 |  2
  8 | 400.00 |  3
```

**(b) `WHERE` pencereyi DARALTIR** — çünkü filtre window'dan önce çalışır:
```sql
SELECT id, bolge, tutar, sum(tutar) OVER (PARTITION BY bolge) AS bolge_cirosu
FROM satis WHERE ay = 1 ORDER BY bolge DESC, id;
```
```
 id | bolge | tutar  | bolge_cirosu
----+-------+--------+--------------
  1 | Kuzey | 100.00 |       400.00
  3 | Kuzey | 100.00 |       400.00
  5 | Kuzey | 200.00 |       400.00
  6 | Guney | 400.00 |       850.00
  8 | Guney | 400.00 |       850.00
  9 | Guney |  50.00 |       850.00
```

**Yorum:** Kuzey cirosu Örnek 1'de **850**, burada **400**. Sebep `WHERE ay = 1`: pencere yalnız filtreden geçen satırlardan oluşuyor. Bu bir arıza değil, §3.2'nin tanımı. Ama rapor "bölge cirosunun tamamına göre pay" istiyorsa bu **yanlış sayıdır** — o durumda filtreyi window'dan sonraya taşımak (alt sorgu) veya `FILTER`/koşullu agrega kullanmak gerekir.

#### Örnek 3: Sıralama fonksiyonları — eşitlikte ayrışırlar

```sql
SELECT tutar,
       row_number() OVER w AS row_number,
       rank()       OVER w AS rank,
       dense_rank() OVER w AS dense_rank
FROM satis WINDOW w AS (ORDER BY tutar DESC) ORDER BY tutar DESC;
```
```
 tutar  | row_number | rank | dense_rank
--------+------------+------+------------
 600.00 |          1 |    1 |          1
 400.00 |          2 |    2 |          2
 400.00 |          3 |    2 |          2
 300.00 |          4 |    4 |          3
 250.00 |          5 |    5 |          4
 200.00 |          6 |    6 |          5
 150.00 |          7 |    7 |          6
 100.00 |          8 |    8 |          7
 100.00 |          9 |    8 |          7
  50.00 |         10 |   10 |          8
```

**Yorum — üç fonksiyon, üç farklı soru:**

| Fonksiyon | Eşitlikte | Sonrasında | Ne zaman kullanılır |
|---|---|---|---|
| `row_number()` | **ayırır** (2, 3) | devam eder | "her satıra tekil numara" — sayfalama, tekilleştirme |
| `rank()` | **eşitler** (2, 2) | **atlar** (4'e) | "olimpiyat sıralaması" — iki ikinci varsa üçüncü yok |
| `dense_rank()` | **eşitler** (2, 2) | **atlamaz** (3'e) | "kaçıncı farklı değer" — kademe sayısı |

Kritik nokta: `row_number()` eşitlikte hangi satıra 2, hangisine 3 verdiği **belirsizdir** — `ORDER BY` tie-break içermiyorsa sonuç koşumdan koşuma değişebilir. Belirlenimci sonuç istiyorsan `ORDER BY tutar DESC, id` gibi tekil bir sütun ekle (§7 T3).

#### Örnek 4: Dağılım fonksiyonları

```sql
SELECT tutar,
       round(percent_rank() OVER w :: numeric, 3) AS percent_rank,
       round(cume_dist()    OVER w :: numeric, 3) AS cume_dist,
       ntile(4)             OVER w AS ceyrek
FROM satis WINDOW w AS (ORDER BY tutar) ORDER BY tutar;
```
```
 tutar  | percent_rank | cume_dist | ceyrek
--------+--------------+-----------+--------
  50.00 |        0.000 |     0.100 |      1
 100.00 |        0.111 |     0.300 |      1
 100.00 |        0.111 |     0.300 |      1
 150.00 |        0.333 |     0.400 |      2
 200.00 |        0.444 |     0.500 |      2
 250.00 |        0.556 |     0.600 |      2
 300.00 |        0.667 |     0.700 |      3
 400.00 |        0.778 |     0.900 |      3
 400.00 |        0.778 |     0.900 |      4
 600.00 |        1.000 |     1.000 |      4
```

**Yorum:**
- `percent_rank() = (rank-1)/(n-1)` → ilk satır her zaman **0**, son satır **1**.
- `cume_dist() = (o değere kadarki satır sayısı)/n` → ilk satır **asla 0 değil** (0.100 = 1/10), son satır 1.
- **`ntile(4)` eşitliği bölüyor:** iki 400.00 değeri ayrı çeyreklere (3 ve 4) düştü. `ntile` bölümleri **eşit satır sayısına** göre yapar, değere göre değil. Eşitlikleri bir arada tutmak istiyorsan `ntile` yanlış araçtır — `rank()` veya `dense_rank()` üzerinden kendi kademelerini kur.

**`::numeric` cast'i zorunlu** (§4.2): `percent_rank()` `double precision` döndürür, PG'nin iki argümanlı `round()`'u yalnız `numeric` kabul eder.

#### Örnek 5: Konum fonksiyonları — `lag` / `lead`

```sql
SELECT ay, satici, tutar,
       lag(tutar)  OVER w AS onceki,
       lead(tutar) OVER w AS sonraki,
       tutar - lag(tutar) OVER w AS fark
FROM satis WHERE satici IN ('Ali','Ayse') WINDOW w AS (PARTITION BY satici ORDER BY ay)
ORDER BY satici, ay;
```
```
 ay | satici | tutar  | onceki | sonraki |  fark
----+--------+--------+--------+---------+--------
  1 | Ali    | 100.00 |        |  150.00 |
  2 | Ali    | 150.00 | 100.00 |         |  50.00
  1 | Ayse   | 100.00 |        |  300.00 |
  2 | Ayse   | 300.00 | 100.00 |         | 200.00
```

Bölüm sınırında `lag`/`lead` **NULL** döner — ve `NULL` ile aritmetik `NULL` verir ([M02](M02_select_temelleri.md)). Üçüncü argüman bu boşluğu doldurur:

```sql
SELECT ay, tutar, lag(tutar, 1, 0) OVER (ORDER BY ay) AS onceki_yoksa_sifir
FROM satis WHERE satici='Emre' ORDER BY ay;
```
```
 ay | tutar  | onceki_yoksa_sifir
----+--------+--------------------
  1 |  50.00 |                  0
  2 | 600.00 |              50.00
```

**Yorum:** `lag(sutun, offset, varsayilan)`. "Geçen aya göre değişim" raporlarında ilk ayın `NULL` gelmesi genellikle istenir (değişim tanımsız); ama kümülatif hesaplarda `0` daha kullanışlıdır. Karar iş anlamına aittir — sessizce `NULL` bırakmak rapor toplamlarını bozar.

#### Örnek 6: ★ Varsayılan frame tuzağı — `last_value()`

```sql
SELECT ay, satici, tutar,
       first_value(tutar) OVER (PARTITION BY bolge ORDER BY tutar) AS ilk,
       last_value(tutar)  OVER (PARTITION BY bolge ORDER BY tutar) AS son_YANLIS
FROM satis WHERE bolge='Kuzey' ORDER BY tutar;
```
```
 ay | satici | tutar  |  ilk   | son_yanlis
----+--------+--------+--------+------------
  1 | Ali    | 100.00 | 100.00 |     100.00
  1 | Ayse   | 100.00 | 100.00 |     100.00
  2 | Ali    | 150.00 | 100.00 |     150.00
  1 | Mehmet | 200.00 | 100.00 |     200.00
  2 | Ayse   | 300.00 | 100.00 |     300.00
```

`son_yanlis` her satırda o satırın **kendi** `tutar` değeri. Sebep §3.4: `ORDER BY` var, dolayısıyla varsayılan frame `RANGE UNBOUNDED PRECEDING AND CURRENT ROW` — frame mevcut satırın **son eşdeğerinde** biter. `tutar` sıralama anahtarı olduğu için son eşdeğerin `tutar`'ı mevcut satırınkiyle aynıdır. Başka bir sütunda fark görünür:
```sql
SELECT id, satici, tutar, last_value(satici) OVER (ORDER BY tutar) AS lv_satici
FROM satis WHERE bolge='Kuzey' ORDER BY tutar, id;
```
```
 id | satici | tutar  | lv_satici
----+--------+--------+-----------
  1 | Ali    | 100.00 | Ayse        ← kendi değeri DEĞİL: eşdeğer grubun son satırı
  3 | Ayse   | 100.00 | Ayse
  2 | Ali    | 150.00 | Ali
  5 | Mehmet | 200.00 | Mehmet
  4 | Ayse   | 300.00 | Ayse
```
Eşdeğerler arasındaki sıra da belirsizdir; `Ali`/`Ayse` sırası plana göre değişebilir. `first_value` doğru çalışıyor çünkü bölümün başı frame'in içinde.

**Doğrusu — frame'i açıkça genişlet:**
```sql
SELECT ay, satici, tutar,
       last_value(tutar) OVER (PARTITION BY bolge ORDER BY tutar
                               ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS son_DOGRU
FROM satis WHERE bolge='Kuzey' ORDER BY tutar;
```
```
 ay | satici | tutar  | son_dogru
----+--------+--------+-----------
  1 | Ali    | 100.00 |    300.00
  1 | Ayse   | 100.00 |    300.00
  2 | Ali    | 150.00 |    300.00
  1 | Mehmet | 200.00 |    300.00
  2 | Ayse   | 300.00 |    300.00
```

**Ve `ORDER BY` olmayan hâl — farklı varsayılan, ama tehlikeli:**
```sql
SELECT satici, tutar, last_value(tutar) OVER (PARTITION BY bolge) AS order_by_YOK
FROM satis WHERE bolge='Kuzey' ORDER BY id;
```
```
 satici | tutar  | order_by_yok
--------+--------+--------------
 Ali    | 100.00 |       200.00
 Ali    | 150.00 |       200.00
 Ayse   | 100.00 |       200.00
 Ayse   | 300.00 |       200.00
 Mehmet | 200.00 |       200.00
```

Frame tüm bölüm (§3.4) ama sonuç **200.00** — Mehmet'in değeri. Neden Mehmet? Çünkü `ORDER BY` yok, bölüm **sırasız**, "son satır" motorun onu hangi sırayla işlediğine bağlı. **Bu sonuç belirlenimci değildir**; başka bir koşumda, başka bir plan seçildiğinde değişebilir. `ORDER BY`'sız `last_value` kullanmak bir hatadır.

**Varsayılan frame'in DOĞRU olduğu yer — kümülatif toplam:**
```sql
SELECT ay, satici, tutar, sum(tutar) OVER (PARTITION BY bolge ORDER BY tutar, id) AS kumulatif
FROM satis WHERE bolge='Kuzey' ORDER BY tutar, id;
```
```
 ay | satici | tutar  | kumulatif
----+--------+--------+-----------
  1 | Ali    | 100.00 |    100.00
  1 | Ayse   | 100.00 |    200.00
  2 | Ali    | 150.00 |    350.00
  1 | Mehmet | 200.00 |    550.00
  2 | Ayse   | 300.00 |    850.00
```

Burada frame yazmadım ve **tam istediğim şey** oldu. Dikkat: `ORDER BY tutar, id` — `id` tie-break olarak eklendi. Eklemesem varsayılan `RANGE` kipi iki 100.00'ü **aynı frame'e** koyar ve ilk satır 200.00 gösterir (bir sonraki örnek bunu ölçüyor).

#### Örnek 7: `ROWS` vs `RANGE` vs `GROUPS`

**Eşitlik varken ayrışırlar** — Kuzey'de iki adet 100.00:
```sql
SELECT id, tutar,
       sum(tutar) OVER (ORDER BY tutar ROWS   BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS rows_f,
       sum(tutar) OVER (ORDER BY tutar RANGE  BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS range_f,
       sum(tutar) OVER (ORDER BY tutar GROUPS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS groups_f
FROM satis WHERE bolge='Kuzey' ORDER BY tutar, id;
```
```
 id | tutar  | rows_f | range_f | groups_f
----+--------+--------+---------+----------
  1 | 100.00 | 100.00 |  200.00 |   200.00
  3 | 100.00 | 200.00 |  200.00 |   200.00
  2 | 150.00 | 350.00 |  350.00 |   350.00
  5 | 200.00 | 550.00 |  550.00 |   550.00
  4 | 300.00 | 850.00 |  850.00 |   850.00
```

İlk satırda `ROWS`=100 (yalnız kendisi), `RANGE`=`GROUPS`=200 (iki 100.00 birlikte). Eşitlik bittikten sonra üçü de aynı.

**`RANGE` ile `GROUPS` ise SAYISAL OFFSET ile ayrışır.** Tezgah: 1, 1, 2, 5 (hem eşitlik hem boşluk var):
```sql
SELECT v,
       count(*) OVER (ORDER BY v ROWS   BETWEEN 1 PRECEDING AND CURRENT ROW) AS rows_1p,
       count(*) OVER (ORDER BY v RANGE  BETWEEN 1 PRECEDING AND CURRENT ROW) AS range_1p,
       count(*) OVER (ORDER BY v GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW) AS groups_1p
FROM f ORDER BY v;
```
```
 v | rows_1p | range_1p | groups_1p
---+---------+----------+-----------
 1 |       1 |        2 |         2
 1 |       2 |        2 |         2
 2 |       2 |        3 |         3
 5 |       2 |        1 |         2
```

**Plan Yorumu — son satır (v=5) ayrımı gösteriyor:**

| Kip | v=5 için frame | Sonuç | Mantık |
|---|---|---|---|
| `ROWS 1 PRECEDING` | önceki **satır** + kendisi | 2 | fiziksel komşuluk |
| `RANGE 1 PRECEDING` | değeri **4..5** arasında olanlar | **1** | 4 diye bir değer yok → yalnız kendisi |
| `GROUPS 1 PRECEDING` | önceki **eşitlik grubu** + kendisi | **2** | önceki grup {2}, kendi grubu {5} |

**Karar kuralı:**
- `ROWS` → "son N kayıt" (kayan ortalama, hareketli toplam). **Belirlenimci ve hızlı.**
- `RANGE` → "son N gün/lira" gibi **değer** aralığı. Zaman serilerinde `RANGE '7 days' PRECEDING` çok güçlüdür.
- `GROUPS` → "son N farklı değer/kademe". Nadir ama boşluklu verilerde `RANGE`'in atladığını yakalar.

#### Örnek 8: Kayan pencere (moving window)

```sql
SELECT id, tutar,
       sum(tutar)   OVER w AS kayan_toplam,
       round(avg(tutar) OVER w, 2) AS kayan_ortalama,
       count(*)     OVER w AS pencere_satiri
FROM satis WHERE bolge='Kuzey'
WINDOW w AS (ORDER BY id ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING) ORDER BY id;
```
```
 id | tutar  | kayan_toplam | kayan_ortalama | pencere_satiri
----+--------+--------------+----------------+----------------
  1 | 100.00 |       250.00 |         125.00 |              2
  2 | 150.00 |       350.00 |         116.67 |              3
  3 | 100.00 |       550.00 |         183.33 |              3
  4 | 300.00 |       600.00 |         200.00 |              3
  5 | 200.00 |       500.00 |         250.00 |              2
```

**Yorum:** `count(*) OVER w` sütunu pencere boyutunu görünür kılar — kenarlarda **2**, ortada **3**. Bu, kayan ortalama raporlarındaki en sık hatanın teşhis aracıdır: ilk ve son satırların ortalaması daha az veriyle hesaplanır ve grafikte "uç bozulması" yaratır. İstemiyorsan kenarları `NULL`'lamak gerekir (`CASE WHEN count(*) OVER w = 3 THEN avg(...) END`).

#### Örnek 9: `EXCLUDE` — dört çeşit

```sql
SELECT id, tutar,
       sum(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS hepsi,
       sum(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE CURRENT ROW) AS ex_current,
       sum(tutar) OVER (ORDER BY tutar RANGE BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE GROUP) AS ex_group,
       sum(tutar) OVER (ORDER BY tutar RANGE BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE TIES) AS ex_ties
FROM satis WHERE bolge='Kuzey' ORDER BY tutar, id;
```
```
 id | tutar  | hepsi  | ex_current | ex_group | ex_ties
----+--------+--------+------------+----------+---------
  1 | 100.00 | 850.00 |     750.00 |   650.00 |  750.00
  3 | 100.00 | 850.00 |     750.00 |   650.00 |  750.00
  2 | 150.00 | 850.00 |     700.00 |   700.00 |  850.00
  5 | 200.00 | 850.00 |     650.00 |   650.00 |  850.00
  4 | 300.00 | 850.00 |     550.00 |   550.00 |  850.00
```

**Yorum — dördünü eşitlikli satırda (100.00) oku:**

| `EXCLUDE` | Ne çıkarır | 100.00 satırında | Kullanımı |
|---|---|---|---|
| `NO OTHERS` (varsayılan) | hiçbir şey | 850 | — |
| `CURRENT ROW` | yalnız o satır | 850−100 = **750** | "benim dışındaki toplam" |
| `GROUP` | tüm eşitlik grubu (kendisi dahil) | 850−200 = **650** | "benimle aynı değerdekiler hariç" |
| `TIES` | eşitlerim ama **ben hariç** | 850−100 = **750** | "eşitlerimi çıkar, beni say" |

Eşitliği olmayan satırlarda (150, 200, 300) `EXCLUDE TIES` hiçbir şey çıkarmıyor (850) çünkü eşiti yok; `EXCLUDE GROUP` ve `CURRENT ROW` ise aynı sonucu veriyor (grup = tek satır).

**Pratik kullanım:** "Bu satıcının, kendisi hariç bölge ortalamasına göre performansı" → `avg(ciro) OVER (PARTITION BY bolge ... EXCLUDE CURRENT ROW)`. `EXCLUDE` olmadan bu hesap kendini de içerir ve karşılaştırma yanıltıcı olur.

#### Örnek 10: `WindowAgg` + `Sort` — ve `VACUUM`'un kararı belirlemesi

Ölçek tezgahı: 1M satır, 200K grup, `row_number() OVER (PARTITION BY grup_id ORDER BY skor DESC)`.

**(a) Index yok — `Sort` diske döküyor:**
```
 WindowAgg (actual time=126.237..359.354 rows=1000000 loops=1)
   Buffers: shared hit=2336 read=4064, temp read=2576 written=2590
   ->  Sort (actual time=126.230..222.519 rows=1000000 loops=1)
         Sort Key: grup_id, skor DESC
         Sort Method: external merge  Disk: 20608kB
         Buffers: shared hit=2336 read=4064, temp read=2576 written=2590
         ->  Seq Scan on olay (actual time=0.033..50.787 rows=1000000 loops=1)
 Execution Time: 384.056 ms
```
`Sort Method: external merge  Disk: 20608kB` — `work_mem` (4 MB) yetmedi, 20 MB'lık geçici dosya. `temp written=2590` bunun buffer karşılığı.

**(b) `(grup_id, skor DESC)` index'i kuruldu — `Sort` kalktı, ama sorgu YAVAŞLADI:**
```
 WindowAgg (actual time=0.104..511.767 rows=1000000 loops=1)
   Buffers: shared hit=996288 read=7546
   ->  Index Only Scan using ix_olay on olay (actual time=0.097..331.059 rows=1000000 loops=1)
         Heap Fetches: 1000000
 Execution Time: 536.020 ms
```
`Sort` gitti ama `Heap Fetches: 1000000` ve **996 288 buffer** geldi. Sebep [M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5: tablo `CREATE TABLE AS` ile kurulmuş, hiç `VACUUM` görmemiş → visibility map boş → her satır için heap'e gidiliyor. Yani index **buffer tasarrufu sağlamıyor**: `Sort` yolu 6 400 buffer okurken index yolu 996 288 okuyor (156×).

> **Süre yönü hakkında dürüst ölçüm.** Bu tek koşum `536.020 ms` gösterdi ve ilk bakışta "index sorguyu **yavaşlattı**" diye yorumlanabilir. Bunu sınamak için `VACUUM`'suz durum **üç kez sıfırdan kurulup** ölçüldü:
> ```
> index'li (VACUUM'suz) : 359.714  318.363  319.364   → 318–360 ms
> Sort yolu             : 367.946  346.257  347.975   → 346–368 ms
> Heap Fetches: 1000000  (üç turda da)
> ```
> **Bantlar örtüşüyor** — güvenilir bir süre farkı yok; 536 ms tek koşumluk bir aykırı değerdi. Doğru ifade şudur: **`VACUUM`'suz index kazancı ortadan kaldırır (ölçülemez hâle getirir), tersine çevirmez.** Yapısal iddia (`Heap Fetches: 1000000`, 996 288 buffer) üç turda da birebir tekrarlandı — asıl kanıt orada.

**(c) `VACUUM ANALYZE` sonrası aynı index, aynı sorgu:**
```
relallvisible=6370 / relpages=6400
```
```
 WindowAgg (actual time=0.028..211.102 rows=1000000 loops=1)
   Buffers: shared hit=3835
   ->  Index Only Scan using ix_olay on olay (actual time=0.021..62.051 rows=1000000 loops=1)
         Heap Fetches: 0
 Execution Time: 233.502 ms
```
`Heap Fetches: 0`, buffer **996 288 → 3 835** (260× az).

**3 koşumluk karşılaştırma:**
```
index VAR (Sort yok)  : 218.168  220.997  224.583    → 218–225 ms
index BASTIRILMIS     : 377.579  367.088  364.129    → 364–378 ms
```

**Plan Yorumu — ~1.65×, bantlar kesişmiyor.** Ama asıl ders şudur: **aynı index, `VACUUM`'dan önce hiçbir kazanç vermedi (318–360 vs Sort'un 346–368 ms'si — bantlar örtüşüyor), sonra 1.65× kazandırdı (218–225 ms).** [M10a](M10a_btree_secim_stratejisi.md)'nın sıralama-kaçınma dersi (§5 Örnek 4, ~500×) window tarafında da geçerli — ama visibility map koşulu sağlanmadan kazanç **sıfırlanıyor**. Yeni bir tabloya index kurup ölçüm yapan biri, `VACUUM` çalıştırmazsa "bu index işe yaramıyor" sonucuna varır ve index'i düşürür.

#### Örnek 11: `Run Condition` — top-N'i window'un içine itmek

[M06b](M06b_set_lateral.md) §9.2'de `ROW_NUMBER` ile top-3 almanın `LATERAL`'a (o veride ~2500×) kaybettiğini ölçmüştük. PG 15+ bu deseni kısmen kurtarır:

```sql
EXPLAIN (ANALYZE, COSTS OFF)
SELECT * FROM (SELECT grup_id, skor, row_number() OVER (PARTITION BY grup_id ORDER BY skor DESC) rn FROM olay) x
WHERE rn <= 3;
```
```
 WindowAgg (actual time=0.031..193.560 rows=600000 loops=1)
   Run Condition: (row_number() OVER (?) <= 3)
   ->  Index Only Scan using ix_olay on olay (actual time=0.018..59.836 rows=1000000 loops=1)
         Heap Fetches: 0
```

**3 koşum:**
```
Run Condition VAR (index'li)   : 200.741  202.109  199.694    → 199.7–202.1 ms
tam materyalizasyon (index yok): 357.051  348.708  342.242    → 342.2–357.1 ms
```

**Plan Yorumu — ~1.7×, ve iki incelik:**

1. `WindowAgg rows=600000` — 1M değil. 200 000 grup × 3 = 600 000; window her bölümde 3. satırdan sonra **numaralamayı bırakıyor**. `Run Condition` bu erken çıkışı sağlıyor.
2. **Ama `Index Only Scan` yine `rows=1000000`.** `Run Condition` **çıktıyı** buduyor, **girdiyi** budamıyor — tüm satırlar hâlâ index'ten okunuyor. [M06b](M06b_set_lateral.md)'nin `LATERAL`'ı ise index'ten grup başına yalnız 3 satır çekip duruyordu; 2500× farkın kökü budur ve `Run Condition` onu kapatmaz, yalnız azaltır.

**Karar:** Az grup + dev bölüm → `LATERAL` ([M06b](M06b_set_lateral.md) §9.2). Çok grup + küçük bölüm → window + `Run Condition`. İkisini de ölç.

#### Örnek 12: Kaç pencere tanımı? — plan düğümü ve maliyet

Aynı sorguda birden çok window fonksiyonu varsa, PG **uyumlu pencereleri birleştirir**. Üç varyant, 3 koşum:

| Sorgu | Pencere tanımı | Süreler (ms) | Bant | `WindowAgg` + `Sort` düğümü |
|---|---|---|---|---|
| tek fonksiyon | 1 | 223.784 / 221.229 / 221.202 | **221.2–223.8** | 1 + 1 = 2 |
| iki fonksiyon, **aynı** pencere (`WINDOW w`) | 1 | 427.769 / 427.926 / 426.778 | **426.8–427.9** | 1 + 1 = **2** |
| iki fonksiyon, **farklı** sıralama | 2 | 733.943 / 733.929 / 742.355 | **733.9–742.4** | 2 + 2 = **4** |

Düğüm sayıları `EXPLAIN (COSTS OFF)` ile doğrulanabilir (tezgâh: `seed/tezgah/m12.sql`):
```sql
EXPLAIN (COSTS OFF)
SELECT grup_id, row_number() OVER (PARTITION BY grup_id ORDER BY skor DESC),
       sum(skor) OVER (PARTITION BY grup_id ORDER BY tarih)
FROM olay;
```

Farklı sıralamalı planın iskeleti:
```
 WindowAgg
   ->  Incremental Sort
         Sort Key: grup_id, skor DESC
         Full-sort Groups: 28572  Sort Method: quicksort  Average Memory: 26kB
         ->  WindowAgg
               ->  Incremental Sort
                     Sort Key: grup_id, tarih
                     Full-sort Groups: 28572
 Execution Time: 743.820 ms
```

**Ölçekte doğrulama** (1M satır, üç fonksiyon):
```
uyumlu pencereler (hepsi grup_id + skor DESC) : 854.709  866.863  858.108   → 854.7–866.9 ms · 2 düğüm
uyumsuz (biri skor DESC, biri tarih)          : 1145.182 1140.125 1113.225  → 1113.2–1145.2 ms · 4 düğüm
```

**Plan Yorumu — tasarım kuralı:**

1. **Aynı pencere tanımını paylaşan fonksiyonlar tek `WindowAgg`'de hesaplanır.** İkinci fonksiyon sortu tekrar etmiyor; maliyet 221 → 427 ms (~1.9×), yani hesap maliyeti eklendi, sıralama maliyeti eklenmedi.
2. **Farklı sıralama = ayrı `Sort` + ayrı `WindowAgg`.** 4 düğüm (2 + 2), 734 ms (~3.3×). Ölçekte de aynı yön: 4 düğüm, ~1.32× ceza.
3. **Bu yüzden `WINDOW` cümlesi yalnız okunabilirlik değil, performans aracıdır.** Rapor tasarlarken pencereleri **aynı `PARTITION BY` + `ORDER BY`** etrafında toplamaya çalış.
4. `Incremental Sort` (PG 13+): index `grup_id` sırasını sağladığı için tam sort yerine grup başına küçük sortlar yapılıyor (`Full-sort Groups: 28572`, `Peak Memory: 26kB`) — diske dökülme yok.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

`egitim` şemasında (salt okuma) ürün fiyatlarının dağılımını çıkar:

```bash
psql -d sql_egitim -c "
SELECT ad, fiyat,
       row_number() OVER w  AS sira,
       rank()       OVER w  AS rank,
       dense_rank() OVER w  AS dense_rank,
       round(percent_rank() OVER w :: numeric, 3) AS yuzdelik,
       ntile(3)     OVER w  AS ucte_bir,
       sum(fiyat)   OVER () AS toplam,
       round(100.0*fiyat/sum(fiyat) OVER (), 1) AS pay_pct
FROM egitim.urunler WINDOW w AS (ORDER BY fiyat DESC) ORDER BY fiyat DESC;"
```

**Gözlemle ve yaz:**
1. `row_number` ile `rank` hangi satırda ayrışıyor? Eşit fiyat var mı?
2. `ntile(3)` 10 ürünü nasıl bölüştürdü — 4/3/3 mü, 3/3/4 mü? Kenar hangi tarafa gitti?
3. `sum(fiyat) OVER ()` neden her satırda aynı?
4. `percent_rank` ilk satırda kaç? Son satırda? `cume_dist` eklersen fark ne olur?

#### SV2 — Modifiye Et & Hipotez Kur

**Hipotez kur, sonra koştur.** `test_m12.satis` tezgahında (§5'in kurulumu) şu dört sorgunun sonucunu **yazmadan** tahmin et:

```sql
-- (1) frame yazılmamış last_value
SELECT satici, tutar, last_value(tutar) OVER (PARTITION BY bolge ORDER BY tutar) FROM satis WHERE bolge='Guney';
-- (2) frame açıkça genişletilmiş
SELECT satici, tutar, last_value(tutar) OVER (PARTITION BY bolge ORDER BY tutar
       ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) FROM satis WHERE bolge='Guney';
-- (3) ORDER BY yok
SELECT satici, tutar, last_value(tutar) OVER (PARTITION BY bolge) FROM satis WHERE bolge='Guney';
-- (4) max() ile aynı iş
SELECT satici, tutar, max(tutar) OVER (PARTITION BY bolge) FROM satis WHERE bolge='Guney';
```

Koştur ve karşılaştır. **Asıl soru:** (2) ile (4) aynı sonucu veriyor mu? Veriyorsa hangisini yazmalısın ve neden? (3) neden **güvenilmez**?

**İkinci deney:** (1)'i `RANGE` yerine `ROWS` varsayılanıyla çalıştırabilir misin? (İpucu: varsayılan kip değiştirilemez, açıkça yazmak gerekir. `ROWS UNBOUNDED PRECEDING` yazıp iki 400.00 değerinde ne değiştiğini gör.)

#### SV3 — Sıfırdan Yaz

**Gereksinim:** `test_m12.olay` (1M satır, 200K grup) üzerinde "her grubun en yüksek skorlu 3 kaydı" sorgusunu **üç farklı yolla** yaz ve ölç:

1. `row_number()` + alt sorgu filtresi (bu modül)
2. `LATERAL` + `LIMIT 3` ([M06b](M06b_set_lateral.md) §9.2)
3. `rank()` ile — `row_number()`'dan farkı sonuç kümesine nasıl yansıyor?

**Kısıtlar:**
- Her yol için `EXPLAIN (ANALYZE, BUFFERS)` al; `Run Condition` satırının olup olmadığını not et.
- Her ölçümü **en az 3 kez** tekrarla, bant ver. Bantlar kesişiyorsa kazanç iddia etme.
- `(grup_id, skor DESC)` index'i mevcut. `VACUUM` durumunu kontrol et (§5 Örnek 10'un dersi).

**Doğrulama ölçütü:** Üç yolun **satır sayıları** aynı mı? Değilse hangisi ve neden? (3)'ün eşitlik davranışı sonuç kümesini nasıl değiştiriyor? Tablo hâlinde sun.

#### SV4 — Üretim Senaryosu (ZORUNLU)

Bu modülün geçme koşulu. §11'deki mini projeyi **kendin tasarla** (§11'i okumadan başla), sonra karşılaştır.

**Senaryo:** Satış müdürünün §2'deki isteği. `test_m12.satis` üzerinde, **tek sorguda**, şu altı metriği üret:

| # | Metrik | İpucu |
|---|---|---|
| 1 | Satıcının aylık cirosu | `GROUP BY` + window birlikte |
| 2 | Bölgesindeki sırası | eşitlik davranışına karar ver |
| 3 | Bölge cirosundan aldığı pay (%) | payda pencereden gelir |
| 4 | Yılbaşından beri kümülatif toplamı | varsayılan frame işine yarar |
| 5 | Geçen aya göre değişim | bölüm sınırında ne olsun? |
| 6 | Bölgesinin lideri kim | `first_value` — frame'i düşün |

**Teslim:**
1. **Sorgu** — tek `SELECT` (CTE kullanabilirsin).
2. **Çıktı** — 10 satır, elle doğrula: Kuzey toplamı 850, Guney 1700. En az üç hücreyi kâğıt üzerinde kontrol et.
3. **Plan analizi:** Kaç ayrı **pencere tanımı** yazdın? Plan kaç `WindowAgg` üretti? Sayılar eşit mi — değilse PG hangilerini birleştirdi ve neden?
4. **Optimizasyon:** Pencere tanımlarını §5 Örnek 12'nin kuralına göre azaltabilir misin? Azaltırsan sonuç değişir mi?
5. **Taşınabilirlik:** Bu sorgu MySQL 8.4'te çalışır mı? SQLite'ta? Hangi özelliği kullanırsan çalışmaz (§4.5)?
6. **Frame savunması:** 6. metrik (`first_value`) için frame yazdın mı? Yazmadıysan sonuç doğru mu — `last_value` olsaydı doğru olur muydu?

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — ★ `last_value()`'u frame yazmadan kullanmak

```sql
last_value(x) OVER (ORDER BY x)                                          -- ✗ son eşdeğerde biter, bölüm sonunu görmez
last_value(x) OVER (ORDER BY x ROWS BETWEEN UNBOUNDED PRECEDING
                                    AND UNBOUNDED FOLLOWING)             -- ✓
max(x) OVER (PARTITION BY g)                                             -- ✓ daha basit alternatif
```
**Kanıt:** §5 Örnek 6 — `son_yanlis` sütunu 100/100/150/200/300 (her satırın kendi sıralama değeri), doğru hâli 300/300/300/300/300; `last_value(satici)` ise eşitlikte Ali'nin satırına Ayse döndürdü.
**Sebep:** `ORDER BY` varsa varsayılan frame `RANGE UNBOUNDED PRECEDING AND CURRENT ROW`.

#### T2 — `ORDER BY`'sız `last_value`/`nth_value` kullanmak

**Kanıt:** §5 Örnek 6 — sonuç **200.00** çıktı (Mehmet'in satırı), ama bölüm sırasız olduğu için bu **belirlenimci değil**. Plan değişirse sonuç değişebilir.

#### T3 — `row_number()`'ı tie-break olmadan kullanmak

```sql
row_number() OVER (ORDER BY tutar DESC)          -- ✗ eşitlerde sıra belirsiz
row_number() OVER (ORDER BY tutar DESC, id)      -- ✓ belirlenimci
```
**Kanıt:** §5 Örnek 3 — iki 400.00 değeri 2 ve 3 numarasını aldı; hangisinin 2 olduğu `ORDER BY`'da tanımlı değil. Sayfalamada bu, satırların sayfalar arasında kayması/tekrarlanması demektir ([M10a](M10a_btree_secim_stratejisi.md) §10.3'ün keyset pagination dersiyle aynı problem).

#### T4 — `WHERE` içinde window fonksiyonu kullanmaya çalışmak

**Kanıt:** §5 Örnek 2 — `ERROR: window functions are not allowed in WHERE`.
**Doğrusu:** alt sorgu/CTE ile sarmala. Ve PG 15+ `Run Condition` ile bunu zaten optimize eder (§5 Örnek 11) — sarmalamak performans kaybı değildir.

#### T5 — `WHERE`'in pencereyi daralttığını fark etmemek

**Kanıt:** §5 Örnek 2-E — `WHERE ay=1` Kuzey cirosunu 850'den **400**'e düşürdü. Rapor "toplam bölge cirosuna göre pay" istiyorsa bu yanlış sayıdır.
**Doğrusu:** filtreyi window'dan sonraya taşı (alt sorgu) ya da koşullu agrega kullan (`sum(tutar) FILTER (WHERE ay=1) OVER ...`).

#### T6 — `ntile()`'ın eşitlikleri koruduğunu sanmak

**Kanıt:** §5 Örnek 4 — iki 400.00 değeri **ayrı çeyreklere** (3 ve 4) düştü. `ntile` eşit **satır sayısı** hedefler, değer sınırı gözetmez.
**Doğrusu:** kademeleri değere göre istiyorsan `dense_rank()` veya `width_bucket()` kullan.

#### T7 — Yeni tabloya index kurup `VACUUM` etmeden ölçmek

**Kanıt:** §5 Örnek 10 — `(grup_id, skor DESC)` index'i `Sort` düğümünü kaldırdı ama `VACUUM`'suz durumda **hiçbir kazanç vermedi** (index'li 318–360 ms vs `Sort` yolu 346–368 ms, bantlar örtüşüyor; `Heap Fetches: 1000000`, buffer 996 288 vs 6 400). `VACUUM ANALYZE` sonrası aynı index **218–225 ms** verdi (1.65×).
**Doğrusu:** `CREATE TABLE AS` / toplu yükleme sonrası `VACUUM ANALYZE`; sonra ölç. ([M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5'in visibility map dersi.)

#### T8 — Aynı raporda gereksiz çok pencere tanımı kullanmak

**Kanıt:** §5 Örnek 12 — aynı sıralamalı iki fonksiyon **2 düğüm / 427 ms**; farklı sıralamalı **4 düğüm / 734 ms**. Ölçekte 2 düğüm/855 ms vs 4 düğüm/1113 ms.
**Doğrusu:** `WINDOW w AS (...)` ile paylaş; pencereleri aynı `PARTITION BY`+`ORDER BY` etrafında topla.

#### T9 — `Run Condition`'ın girdiyi budadığını sanmak

**Kanıt:** §5 Örnek 11 — `WindowAgg rows=600000` ama altındaki `Index Only Scan rows=1000000`. Çıktı budanıyor, girdi okunmaya devam ediyor.
**Sonuç:** Az grup + dev bölüm senaryosunda `LATERAL` hâlâ üstün ([M06b](M06b_set_lateral.md) §9.2; o veride ~2500×).

#### T10 — `GROUPS`/`EXCLUDE` kullanıp MySQL'e taşımak [MySQL] / [SQLite]

**Kanıt:** §4.4 — `ERROR 1235 (42000): This version of MySQL doesn't yet support 'GROUPS'` / `'EXCLUDE'`.
**Not:** Bu **dürüst bir red** ([M09](M09_veri_butunlugu.md)'un `SET DEFAULT` sessiz kabulünün aksine). Ama taşınabilirlik hedefliyorsan bu iki özelliği kullanma. SQLite'ta çalışır — motor beklentini tersine çeviren durum.

#### T11 — `percent_rank()`'i `round()` ile doğrudan sarmalamak [PostgreSQL]

```sql
round(percent_rank() OVER w, 3)              -- ✗ ERROR: function round(double precision, integer) does not exist
round(percent_rank() OVER w :: numeric, 3)   -- ✓
```
**Kanıt:** §4.2 — `percent_rank`/`cume_dist` `double precision` döndürür.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 `row_number()` ile sayfalama, tie-break yoksa veri sızdırır/atlar

[M10a](M10a_btree_secim_stratejisi.md) §10.3'te keyset pagination'ı öğrendik. Window ile sayfalama yaygın bir alternatiftir:

```sql
SELECT * FROM (SELECT *, row_number() OVER (ORDER BY olusturma DESC) rn FROM kayit) x
WHERE rn BETWEEN 21 AND 40;
```

`olusturma` tekil değilse (aynı saniyede iki kayıt) sayfa sınırındaki satırlar **sayfalar arasında kayar**: kullanıcı 2. sayfada 1. sayfada gördüğü kaydı tekrar görür ya da bir kaydı **hiç görmez**. Denetim/log listelerinde "hiç görmez" bir güvenlik sorunudur — atlanan kayıt gözden kaçan bir olaydır. **Savunma:** `ORDER BY olusturma DESC, id` (§7 T3).

#### 8.2 Window fonksiyonları satır düzeyi yetkilendirmeyi (RLS) **aşmaz** ama toplamları sızdırabilir [PostgreSQL]

[M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da RLS'i göreceksin. Buradaki bağlantı şudur: RLS satırları filtreler ve window **filtreden sonra** çalışır (§3.2). Dolayısıyla `sum(tutar) OVER ()` kullanıcının **görebildiği** satırların toplamıdır — RLS aşılmaz.

**Ama tersi bir risk var:** rapor "genel toplamdan aldığın pay" göstermek istiyorsa ve bunu RLS'siz bir görünümden alıyorsa, kullanıcı kendi satırından **tüm şirketin cirosunu** geri hesaplayabilir:
```
kendi_ciro = 5000,  pay = %0.5   →  toplam ciro = 1 000 000
```
Tek bir yüzde sütunu, gizli bir toplamı ifşa eder. **Savunma:** payı ya kullanıcının kendi kapsamına göre hesapla, ya da yuvarlama/bantlama uygula (`CASE WHEN pay < 1 THEN '<%1' ...`).

#### 8.3 `ntile()` ve `percent_rank()` küçük kümelerde bireyi tanımlanabilir kılar

"Maaşınız şirket içinde %95'lik dilimde" cümlesi, 20 kişilik bir şirkette **kimin en yüksek maaşlı olduğunu** söyler. Dağılım fonksiyonları anonim görünür ama küçük bölümlerde **yeniden kimliklendirme (re-identification)** aracıdır. `PARTITION BY departman` gibi daraltmalar bölüm boyutunu düşürdüğü için riski **artırır**.

**Savunma:** minimum bölüm boyutu kontrolü — `count(*) OVER (PARTITION BY departman) >= 5` değilse dilim gösterme. Bu, istatistik kurumlarının k-anonimlik eşiğiyle aynı mantıktır.

#### 8.4 Frame belirtimi bir DoS yüzeyi olabilir

`RANGE BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING` her satır için tüm bölümü tarar. Bölüm 1M satırsa ve fonksiyon kümülatif olarak optimize edilemiyorsa (örneğin `EXCLUDE` ile), maliyet bölüm başına **O(n²)** olabilir. Kullanıcının frame veya `PARTITION BY` sütununu seçebildiği bir "özelleştirilebilir rapor" arayüzü, farkında olmadan bir kaynak tüketim vektörü sunar.

**Savunma:** `statement_timeout` ([M09](M09_veri_butunlugu.md) §8.3'ün `lock_timeout` kardeşi), frame seçeneklerini beyaz listeyle sınırla, `PARTITION BY`'ı kullanıcı girdisinden **doğrudan** alma.

---

### 9. PERFORMANS BOYUTU

**Tezgah uyarısı:** `SET jit = off`; ölçek tezgahı 1M satır / 200K grup, shared buffer'a sığıyor → kazançlar alt sınır. Yapısal göstergeler (`Sort Method`, `Heap Fetches`, düğüm sayısı, `rows=`) süreden güvenilirdir.

#### 9.1 Ölçüm özeti

| Ölçüm | Öncesi | Sonrası | Kazanç | Kaynak |
|---|---|---|---|---|
| `Sort` yerine index (VACUUM'lu) | 364–378 ms | **218–225 ms** | ~1.65× | §5 Ör. 10 |
| `Sort` yerine index (**VACUUM'suz**) | 346–368 ms | 318–360 ms | **kazanç ÖLÇÜLEMEZ** (bantlar örtüşüyor) | §5 Ör. 10 |
| `Run Condition` (top-3) | 342–357 ms | **199.7–202.1 ms** | ~1.7× | §5 Ör. 11 |
| Pencere paylaşımı (aynı sıralama) | 734 ms (4 düğüm) | **427 ms (2 düğüm)** | ~1.7× | §5 Ör. 12 |
| Ölçekte pencere uyumu | 1113–1145 ms (4 düğüm) | **855–867 ms (2 düğüm)** | ~1.32× | §5 Ör. 12 |

**Okunması gereken satır ikincisi:** doğru index, yanlış koşulda (visibility map hazır değil) **hiçbir kazanç vermedi** — 1.65×'lik kazanç tamamen `VACUUM`'a bağlı. [M10a](M10a_btree_secim_stratejisi.md)'nın "doğru tip kazancı garantilemez" dersinin window tarafındaki karşılığı.

#### 9.2 `WindowAgg`'in maliyeti nereden gelir?

`WindowAgg` düğümünün kendisi genellikle **ucuzdur**; pahalı olan onu besleyen `Sort`'tur. §5 Örnek 10'un exclusive süre okuması ([M11](M11_query_planner_explain.md) §3.3'ün yöntemiyle):

| Düğüm | Son satır | Çocuk | **Kendi payı** |
|---|---|---|---|
| `Sort` (index yok) | 222.519 | 50.787 | **171.732** ← baskın |
| `WindowAgg` (index yok) | 359.354 | 222.519 | 136.835 |
| `Seq Scan` | 50.787 | — | 50.787 |
| `Index Only Scan` (VACUUM'lu) | 62.051 | — | 62.051 |
| `WindowAgg` (VACUUM'lu) | 211.102 | 62.051 | **149.051** ← baskın |

**Yorum:** Index kurulduğunda `Sort`'un 171 ms'si tamamen kalkıyor ve `WindowAgg` baskın düğüm hâline geliyor. `WindowAgg`'in kendi payı iki durumda benzer (137 / 149 ms) — çünkü aynı işi yapıyor: 1M satırı bölüm bölüm dolaşıp numaralamak. Yani **window hesabının kendisi optimize edilemez**; optimize edilecek olan girdinin nasıl sıralandığıdır.

#### 9.3 `work_mem` ve diske dökülme

`Sort Method: external merge  Disk: 20608kB` (§5 Örnek 10a) — 1M satırı sıralamak 20 MB istedi, `work_mem` 4 MB. [M05](M05_aggregate_group_by.md) §9.3'te kurulan kural burada da geçerli: **`Batches`/`Disk` satırı YAPISAL bir teşhistir**, doğrudan süre teşhisi değil (tezgah shared buffer'da olduğu için "disk" gerçek diske dokunmuyor).

`work_mem`'i yükseltmek dökülmeyi engeller ama index kurmak **sorunu ortadan kaldırır** — sıralama hiç yapılmaz. Sıra: (1) index düşün, (2) olmuyorsa `work_mem`, (3) ikisi de olmuyorsa sorguyu böl.

#### 9.4 `Incremental Sort` — kısmi index sırasının değeri [PostgreSQL]

§5 Örnek 12'nin uyumsuz pencere planında:
```
Incremental Sort
  Sort Key: grup_id, skor DESC
  Full-sort Groups: 28572  Sort Method: quicksort  Average Memory: 26kB  Peak Memory: 26kB
```

Index `grup_id` sırasını sağlıyor, `skor DESC` sağlamıyor. PG 13+ bu durumda **tam sort yapmıyor**: grup başına küçük sortlar yapıyor (`Peak Memory: 26kB` — diske dökülme yok, oysa tam sort 20 MB istiyordu). `Full-sort Groups: 28572` kaç küçük sort yapıldığını söyler.

**Pratik sonuç:** Pencere sıralamanız index'in **önek**iyle uyuşuyorsa, tam uyuşma olmasa bile ciddi kazanç var. `(grup_id, skor DESC)` index'i `PARTITION BY grup_id ORDER BY tarih` penceresine de kısmen hizmet eder.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Grup başına top-N — üç yol ve karar matrisi [PostgreSQL]

Bu, window fonksiyonlarının en yaygın kullanımı ve [M06b](M06b_set_lateral.md) ile [M12](M12_window_functions.md)'nin kesiştiği yer:

```sql
-- (1) window + filtre  (PG 15+ Run Condition ile optimize)
SELECT * FROM (SELECT *, row_number() OVER (PARTITION BY g ORDER BY skor DESC) rn FROM t) x WHERE rn <= 3;

-- (2) LATERAL  (M06b §9.2)
SELECT g.*, t.* FROM gruplar g
CROSS JOIN LATERAL (SELECT * FROM t WHERE t.g = g.id ORDER BY skor DESC LIMIT 3) t;

-- (3) DISTINCT ON  (PG'ye özgü, yalnız top-1)
SELECT DISTINCT ON (g) * FROM t ORDER BY g, skor DESC;
```

| Dağılım | Kazanan | Gerekçe |
|---|---|---|
| **Az grup, dev bölüm** (5 grup × 200K) | **`LATERAL`** | index'ten grup başına 3 satır çekip durur — [M06b](M06b_set_lateral.md) verisinde ~2500× |
| **Çok grup, küçük bölüm** (200K grup × 5) | **window** | tek geçiş; `LATERAL`'ın 200K döngüsü pahalı |
| **Top-1** | **`DISTINCT ON`** | en kısa ve genellikle en hızlı (PG'ye özgü) |
| Taşınabilirlik gerekli | window | `LATERAL` SQLite'ta yok ([M06b](M06b_set_lateral.md)), `DISTINCT ON` yalnız PG |

**Kural:** İki dağılımı da ölç. §5 Örnek 11'in `Run Condition`'ı window'u iyileştirir ama `LATERAL`'ın index-erken-çıkış avantajını kapatmaz.

#### 10.2 Zaman serisi desenleri

Window fonksiyonlarının en güçlü olduğu alan. Dört kalıp:

```sql
-- (a) Aya göre değişim ve büyüme oranı
SELECT ay, ciro,
       ciro - lag(ciro) OVER w AS degisim,
       round(100.0*(ciro - lag(ciro) OVER w) / lag(ciro) OVER w, 1) AS buyume_pct
FROM aylik WINDOW w AS (ORDER BY ay);

-- (b) 7 günlük kayan ortalama — RANGE ile TARİH aralığı (satır sayısı değil!)
SELECT gun, deger,
       round(avg(deger) OVER (ORDER BY gun RANGE BETWEEN INTERVAL '6 days' PRECEDING AND CURRENT ROW), 2) AS ma7
FROM gunluk;

-- (c) Kümülatif (yılbaşından beri) — varsayılan frame
-- Not: date_trunc('year', <date>) timestamptz döndürür (saat dilimine bağlı); yıl bölmek için extract daha güvenlidir
SELECT gun, ciro, sum(ciro) OVER (PARTITION BY extract(year FROM gun) ORDER BY gun) AS ytd
FROM gunluk;

-- (d) İlk/son değere göre normalize etme
SELECT gun, fiyat,
       round(100.0*fiyat / first_value(fiyat) OVER (ORDER BY gun), 1) AS baz_100
FROM fiyat_serisi;
```

**(b) neden `RANGE`, `ROWS` değil:** Veride **eksik gün** varsa (hafta sonu kapalı, veri kaybı) `ROWS 6 PRECEDING` "son 6 kayıt" der ve 6 günden fazlasını kapsar. `RANGE INTERVAL '6 days' PRECEDING` gerçekten **takvim** aralığıdır. §5 Örnek 7'nin `RANGE` vs `ROWS` ayrımının en pratik sonucu budur.

#### 10.3 `GROUP BY` + window birlikte — iki katmanlı rapor

Sık karıştırılan nokta: window fonksiyonu `GROUP BY`'ın **çıktısı** üzerinde çalışır, ham satırlar üzerinde değil.

```sql
SELECT bolge, satici, sum(tutar) AS ciro,
       rank() OVER (PARTITION BY bolge ORDER BY sum(tutar) DESC) AS bolge_sirasi,
       round(100.0*sum(tutar) / sum(sum(tutar)) OVER (PARTITION BY bolge), 1) AS pay
FROM satis GROUP BY bolge, satici;
```

Dikkat: `sum(sum(tutar)) OVER (...)` — **iç `sum`** gruplama agregası, **dış `sum`** window agregası. İlk görüşte tuhaf görünür ama mantıklıdır: gruplama satıcı başına ciroyu üretir, window onları bölge içinde toplar. §11 bu deseni CTE ile daha okunur hâle getiriyor — üretimde CTE tercih edilir.

#### 10.4 Boşluk doldurma ve ada tespiti (gaps and islands)

Ardışık kayıtları gruplamak — nöbet çizelgeleri, oturum tespiti, kesinti aralıkları:

```sql
-- Ardışık günleri "ada" olarak grupla
WITH numaralı AS (
  SELECT gun, row_number() OVER (ORDER BY gun) AS rn FROM aktif_gunler
)
SELECT min(gun) AS baslangic, max(gun) AS bitis, count(*) AS gun_sayisi
FROM (SELECT gun, gun - rn::int AS ada_anahtari FROM numaralı) x   -- date - int = date
GROUP BY ada_anahtari ORDER BY baslangic;
```

**Fikir:** Ardışık günlerde `gun - rn` **sabit** kalır; boşlukta değişir. Bu, window fonksiyonlarının klasik "aritmetik hile"lerinden biridir ve `GROUP BY` ile çözülemez — sıra numarasına ihtiyaç var.

---

### 11. MİNİ PROJE

**Görev:** SV4'ün altı metrikli satıcı performans raporu. Aşağıdaki çözüm gerçek koşumla doğrulanmıştır.

```sql
WITH aylik AS (
  SELECT bolge, satici, ay, sum(tutar) AS ciro
  FROM satis GROUP BY bolge, satici, ay
)
SELECT bolge, satici, ay, ciro,
       rank()       OVER (PARTITION BY bolge ORDER BY ciro DESC)        AS bolge_sirasi,
       round(100.0*ciro / sum(ciro) OVER (PARTITION BY bolge), 1)       AS bolge_payi_pct,
       sum(ciro)    OVER (PARTITION BY satici ORDER BY ay)              AS satici_kumulatif,
       lag(ciro)    OVER (PARTITION BY satici ORDER BY ay)              AS onceki_ay,
       ciro - lag(ciro) OVER (PARTITION BY satici ORDER BY ay)          AS ay_farki,
       first_value(satici) OVER (PARTITION BY bolge ORDER BY ciro DESC) AS bolge_lideri
FROM aylik
ORDER BY bolge DESC, ciro DESC;
```

**Gerçek çıktı:**
```
 bolge | satici | ay |  ciro  | bolge_sirasi | bolge_payi_pct | satici_kumulatif | onceki_ay | ay_farki | bolge_lideri
-------+--------+----+--------+--------------+----------------+------------------+-----------+----------+--------------
 Kuzey | Ayse   |  2 | 300.00 |            1 |           35.3 |           400.00 |    100.00 |   200.00 | Ayse
 Kuzey | Mehmet |  1 | 200.00 |            2 |           23.5 |           200.00 |           |          | Ayse
 Kuzey | Ali    |  2 | 150.00 |            3 |           17.6 |           250.00 |    100.00 |    50.00 | Ayse
 Kuzey | Ayse   |  1 | 100.00 |            4 |           11.8 |           100.00 |           |          | Ayse
 Kuzey | Ali    |  1 | 100.00 |            4 |           11.8 |           100.00 |           |          | Ayse
 Guney | Emre   |  2 | 600.00 |            1 |           35.3 |           650.00 |     50.00 |   550.00 | Emre
 Guney | Fatma  |  1 | 400.00 |            2 |           23.5 |           400.00 |           |          | Emre
 Guney | Zeynep |  1 | 400.00 |            2 |           23.5 |           400.00 |           |          | Emre
 Guney | Fatma  |  2 | 250.00 |            4 |           14.7 |           650.00 |    400.00 |  -150.00 | Emre
 Guney | Emre   |  1 |  50.00 |            5 |            2.9 |            50.00 |           |          | Emre
(10 rows)
```

#### Elle doğrulama (bu adım atlanamaz)

| Kontrol | Beklenen | Çıktıda | ✓ |
|---|---|---|---|
| Kuzey toplamı | 850 | 300/0.353 = 850 | ✓ |
| Ayşe payı | 300/850 = %35.3 | 35.3 | ✓ |
| Ayşe kümülatif ay 2 | 100+300 = 400 | 400.00 | ✓ |
| Emre ay farkı | 600−50 = 550 | 550.00 | ✓ |
| Fatma ay farkı | 250−400 = −150 | −150.00 | ✓ |
| Fatma/Zeynep eşitliği | ikisi de 400 → rank 2,2 sonra **4** | 2, 2, 4 | ✓ |
| Bölge lideri | Kuzey→Ayşe, Guney→Emre | doğru | ✓ |

#### Plan analizi — 5 fonksiyon, 3 pencere, kaç düğüm?

Yazdığım **beş** window fonksiyonu çağrısı, **üç** ayrı pencere tanımı kullanıyor:
1. `(PARTITION BY bolge ORDER BY ciro DESC)` — `rank()` ve `first_value()`
2. `(PARTITION BY bolge)` — `sum(ciro)`
3. `(PARTITION BY satici ORDER BY ay)` — `sum(ciro)` ve `lag(ciro)`

Plan:
```
 Sort
   Sort Key: satis.bolge DESC, (sum(satis.tutar)) DESC
   ->  WindowAgg
         ->  WindowAgg
               ->  Sort
                     Sort Key: satis.bolge, (sum(satis.tutar)) DESC
                     ->  WindowAgg
                           ->  Sort
                                 Sort Key: satis.satici, satis.ay
                                 ->  HashAggregate
                                       Group Key: satis.bolge, satis.satici, satis.ay
                                       ->  Seq Scan on satis
```

**3 `WindowAgg` + 2 iç `Sort` + 1 final `Sort`.**

**Kritik gözlem:** İki `WindowAgg` **üst üste**, aralarında `Sort` **yok**. PG, `(PARTITION BY bolge ORDER BY ciro DESC)` ile `(PARTITION BY bolge)` pencerelerini **aynı sıralamayı paylaştırarak** birleştirdi — ikinci pencere, birincinin sıralamasının bir **öneki** olduğu için ek sort gerekmedi. §5 Örnek 12'nin kuralı burada kendiliğinden çalıştı.

**Optimizasyon denemesi:** 3. pencere (`PARTITION BY satici`) farklı bir sıralama gerektiriyor ve ondan kaçınılamaz — `satici_kumulatif` ile `onceki_ay` mantıksal olarak satıcı-zaman ekseninde. Yani **3 pencere tanımı bu raporun alt sınırıdır**; azaltmak metriklerden vazgeçmek olur.

#### Taşınabilirlik

| Motor | Çalışır mı | Not |
|---|---|---|
| PostgreSQL 17 | ✅ | referans |
| SQLite 3.52 | ✅ | tüm kullanılan özellikler destekli |
| MySQL 8.4 | ✅ | `GROUPS`/`EXCLUDE` kullanmadım (§4.5) |

Rapor bilinçli olarak **taşınabilir** yazıldı: `GROUPS`, `EXCLUDE` ve `DISTINCT ON` yok. `round(... :: numeric, 1)` cast'i PG'ye özgü bir gereklilik (§4.2) — MySQL/SQLite'ta `round(x, 1)` yeterlidir, yani cast taşınırken sadeleştirilebilir.

#### Frame savunması

`first_value(satici) OVER (PARTITION BY bolge ORDER BY ciro DESC)` için frame **yazmadım** ve sonuç **doğru** — çünkü `first_value` varsayılan frame'le çalışır (§3.4: bölümün başı frame'in içindedir).

Aynı metriği `last_value` ile yazmak isterdim ("bölgenin en düşük cirolu satıcısı") **frame yazmak zorunda kalırdım**:
```sql
last_value(satici) OVER (PARTITION BY bolge ORDER BY ciro DESC
                         ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
```
Frame'siz hâli her satırda o satırın **son eşdeğerinin** saticisini döndürürdü: eşitlik yoksa kendi saticisi, eşit cirolu satıcılarda belirsiz biri (§5 Örnek 6, §7 T1).

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M12](../cevaplar/M12_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1 — Frame teşhisi.** Bir rapor "her bölgenin en yüksek cirosu" sütununda her satıra farklı değer yazıyor. Sorgu şu:
```sql
last_value(ciro) OVER (PARTITION BY bolge ORDER BY ciro)
```
Ne oluyor, neden, ve **iki** farklı düzeltme yaz. Hangisini tercih edersin?

**S2 — `WHERE` mi window mı?** Şu iki sorgu farklı sonuç veriyor:
```sql
-- (A)
SELECT bolge, sum(tutar) OVER (PARTITION BY bolge) FROM satis WHERE ay = 1;
-- (B)
SELECT bolge, toplam FROM (SELECT bolge, ay, sum(tutar) OVER (PARTITION BY bolge) AS toplam FROM satis) x WHERE ay = 1;
```
Hangisi hangi soruyu cevaplıyor? Hangi durumda hangisini yazmalısın?

**S3 — Eşitlik kararı.** "İlk 10 ürünü göster" isteniyor ve iki ürünün fiyatı 10. sırada eşit. `row_number`, `rank`, `dense_rank` ile üç ayrı sonuç çıkar. Her birinde kaç satır döner? Hangisi iş kuralına uygun ve neden?

**S4 — Bu sorgu neden yavaş?** 1M satırlık tabloda üç farklı sıralamalı window fonksiyonu var, plan 6 düğüm (3 `WindowAgg` + 3 `Sort`) gösteriyor ve `Sort Method: external merge  Disk: 41MB` yazıyor. İki farklı optimizasyon yolu öner ve her birinin bedelini söyle.

**S5 — Index kurdum, yavaşladı.** `(grup_id, skor DESC)` index'i kurdun, `Sort` düğümü plandan kalktı ama sorgu **daha yavaş**. Plan `Heap Fetches: 1000000` gösteriyor. Ne oldu, ne yapmalısın?

**S6 — Taşıma [PostgreSQL] → [MySQL] / [SQLite].** Şu sorgu PG'de çalışıyor; MySQL 8.4 ve SQLite'ta ne olur?
```sql
SELECT v, sum(v) OVER (ORDER BY v GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW EXCLUDE TIES) FROM t;
```
Her motor için ne yaparsın? Hangi motor beklentinin **tersine** davranır?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| `GROUP BY` ile window arasındaki şekil farkını anlatıyorum | ☐ Evet ☐ Hayır | |
| Window'un `WHERE`'den sonra çalıştığının **iki** sonucunu biliyorum | ☐ Evet ☐ Hayır | |
| `row_number`/`rank`/`dense_rank`'i eşitlik davranışıyla seçiyorum | ☐ Evet ☐ Hayır | |
| `ntile`'ın eşitlikleri bölmesini biliyorum ve alternatifini yazıyorum | ☐ Evet ☐ Hayır | |
| `lag`/`lead`'in bölüm sınırı davranışını ve 3. argümanını kullanıyorum | ☐ Evet ☐ Hayır | |
| Varsayılan frame'in ne olduğunu ve `last_value`'u neden bozduğunu açıklıyorum | ☐ Evet ☐ Hayır | |
| `ROWS`/`RANGE`/`GROUPS` farkını eşitlikli veride gösteriyorum | ☐ Evet ☐ Hayır | |
| `EXCLUDE`'un dört çeşidini ayırt ediyorum | ☐ Evet ☐ Hayır | |
| Kayan pencere yazıyorum ve kenar bozulmasını fark ediyorum | ☐ Evet ☐ Hayır | |
| `WindowAgg` + `Sort` düğümlerini okuyup darboğazı buluyorum | ☐ Evet ☐ Hayır | |
| Pencere tanımlarını sort paylaşımı için tasarlıyorum | ☐ Evet ☐ Hayır | |
| `Run Condition`'ın ne budadığını (ve budamadığını) biliyorum | ☐ Evet ☐ Hayır | |
| Top-N için window/`LATERAL`/`DISTINCT ON` arasında seçim yapıyorum | ☐ Evet ☐ Hayır | |
| Üç motorun `GROUPS`/`EXCLUDE` durumunu biliyorum | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım: 6 metrik, elle doğrulama, plan analizi, taşınabilirlik | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M12 — WINDOW FUNCTIONS: OVER, PARTITION BY, FRAME SPECS
──────────────────────────────────────────────────────────────
Temel Kavram     : Window fonksiyonu bir AGREGA DEĞİL, SÜTUN ÜRETİCİSİDİR.
                   GROUP BY satırı yok eder; window satırı KORUR.

Anahtar Sözdizimi:
  fonksiyon() OVER (PARTITION BY ... ORDER BY ... frame)
  WINDOW w AS (...)  ... OVER w        -- paylaşım = SORT PAYLAŞIMI
  ROWS   BETWEEN 1 PRECEDING AND 1 FOLLOWING     -- fiziksel satır
  RANGE  BETWEEN INTERVAL '6 days' PRECEDING ... -- DEĞER aralığı
  GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW     -- eşitlik grubu
  EXCLUDE {CURRENT ROW | GROUP | TIES | NO OTHERS}

VARSAYILAN FRAME (en pahalı tuzak):
  ORDER BY YOK -> tüm bölüm
  ORDER BY VAR -> RANGE UNBOUNDED PRECEDING AND CURRENT ROW
  => sum() için DOĞRU (kümülatif bedava)
  => last_value() için YANLIŞ (son EŞDEĞERDE durur; bölüm sonunu görmez)

Mantıksal sıra   : WHERE -> GROUP BY -> HAVING -> WINDOW -> SELECT -> ORDER BY
  (1) WHERE'de window YAZILAMAZ  (2) WHERE pencereyi DARALTIR

Altın Kural      : Frame'i düşünmediysen yazmadın sayılır. last_value/nth_value
                   için DAİMA açık frame.

Tuzak            : ntile eşitliği BÖLER · row_number tie-break'siz BELİRSİZ ·
                   yeni tabloda VACUUM'suz index ölçümü YANILTIR ·
                   percent_rank round() için ::numeric ister

Ölçüm            : index ile Sort kalkar 364-378 -> 218-225 ms (1.65×)
                   AMA VACUUM'suz kazanc SIFIR (bantlar ortusuyor)
                   Run Condition 342-357 -> 199.7-202.1 ms (1.7×)
                   pencere paylaşımı 734 (4 düğüm) -> 427 ms (2 düğüm)
                   Run Condition ÇIKTIYI budar, GİRDİYİ budamaz (1M okunur)

Motor            : PG: hepsi + Run Condition + Incremental Sort
                   SQLite: hepsi (GROUPS + EXCLUDE PG ile BİREBİR!)
                   MySQL 8.0+: temel var; GROUPS ve EXCLUDE YOK (ERROR 1235)
                   => SQLite bu konuda MySQL'i GEÇİYOR
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL — Window Functions (tutorial):** https://www.postgresql.org/docs/17/tutorial-window.html
- **PostgreSQL — Window Function Calls:** https://www.postgresql.org/docs/17/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS *(frame belirtimi tam sözdizimi, `EXCLUDE`)*
- **PostgreSQL — Window Functions (fonksiyon listesi):** https://www.postgresql.org/docs/17/functions-window.html *(11 fonksiyonun tanımı; `percent_rank`/`cume_dist` dönüş tipleri)*
- **PostgreSQL — `SELECT` / `WINDOW` cümlesi:** https://www.postgresql.org/docs/17/sql-select.html#SQL-WINDOW
- **PostgreSQL — Incremental Sort:** https://www.postgresql.org/docs/17/using-explain.html *(§9.4'ün plan düğümü)*
- **PostgreSQL 15 Release Notes — window function `Run Condition`:** https://www.postgresql.org/docs/release/15.0/ *(§5 Örnek 11'in kaynağı)*
- **SQLite — Window Functions:** https://www.sqlite.org/windowfunctions.html *(`GROUPS` ve `EXCLUDE` desteği — §4.3)*
- **MySQL — Window Function Concepts and Syntax:** https://dev.mysql.com/doc/refman/8.4/en/window-functions-usage.html
- **MySQL — Window Function Frame Specification:** https://dev.mysql.com/doc/refman/8.4/en/window-functions-frames.html *(`GROUPS`/`EXCLUDE` yokluğu burada belgelenmiştir)*
- **SQL:2011 standardı — window frame genişletmeleri:** ISO/IEC 9075-2:2011 §7.11 *(erişimi ücretlidir; PG belgeleri farkları özetler)*

---

### 16. SONRAKİ MODÜLE KÖPRÜ

**Faz 2 (Çekirdek) tamamlandı.** [M03](M03_join_turleri.md)'te tabloları birleştirmeyi, [M05](M05_aggregate_group_by.md)'te özetlemeyi, M06-[M07](M07_cte.md)'de alt sorgu ve CTE ile katmanlamayı, [M08](M08_normalizasyon.md)-[M09](M09_veri_butunlugu.md)'da şemayı doğru kurup korumayı, M10-[M11](M11_query_planner_explain.md)'de erişimi hızlandırıp planı okumayı, ve burada satırı koruyarak analiz etmeyi öğrendin. Artık bir analitik raporu sıfırdan yazıp planını savunabiliyorsun.

Ama bu modüllerin tamamı bir **tek kullanıcı** varsayımıyla çalıştı. Sorgular tek başına koştu, kimse aynı satırı aynı anda değiştirmedi.

İki yerde bu varsayımın çatladığını gördün ve ikisini de not düşüp geçtik:

**Birincisi [M09](M09_veri_butunlugu.md) §5 Örnek 7.** İki eşzamanlı oturum aynı e-postayı yazmaya çalıştı; ikisi de "yok" gördü, ikisi de yazdı ve `UNIQUE` olmadan **mükerrer kayıt** oluştu. Orada çözüm bir constraint'ti — ama *neden* iki oturumun birbirini görmediği açıklanmadı.

**İkincisi [M09](M09_veri_butunlugu.md) §5 Örnek 6.** `DEFERRABLE` bir constraint'in `COMMIT` anında kontrol edildiğini ölçtük. "İşlem içinde geçici olarak ihlal edilebilir, ama işlem sınırında asla" demiştik. O **sınır** neydi, ve bir işlemin içindekini dışarıdan kim görebilir?

**M13 — Transaction + ACID + İzolasyon + MVCC** (iki modüle bölündü: **[M13a](M13a_transaction_acid_izolasyon.md)** izolasyon davranışı, **[M13b](M13b_mvcc_icten_disa.md)** MVCC mekanizması) bu soruları cevaplar: `BEGIN`/`COMMIT`/`ROLLBACK` mekaniği, ACID'in dört harfinin her birinin ne satın aldığı, dört izolasyon seviyesi ve her birinin izin verdiği anomaliler (dirty read, non-repeatable read, phantom read, serialization anomaly), ve PostgreSQL'in bunları **MVCC** ile nasıl uyguladığı — her satırın `xmin`/`xmax` görünürlük etiketleri, snapshot'lar, ve `VACUUM`'un neden var olduğu. [M10a](M10a_btree_secim_stratejisi.md)'da `VACUUM`'un visibility map'i doldurduğunu, bu modülde (§5 Örnek 10) `VACUUM`'suz bir index'in kazancını tamamen kaybettiğini ölçtün; M13 o mekanizmanın **altını** açar.

Sonra **[M14](M14_kilitler_deadlock.md) (Concurrency + Kilitler + Deadlock)** gelir ve [M09](M09_veri_butunlugu.md)'un `ShareLock`/`ACCESS EXCLUSIVE` gözlemleriyle [M10a](M10a_btree_secim_stratejisi.md)'nın `CREATE INDEX` kilit testini bir kilit çatışma matrisinde birleştirir.

Ve **[CMP-01](CMP01_window_functions_farklari.md) (Window Functions Farkları — PG vs MySQL)** bu modülün doğal devamıdır: §4.5'in karşılaştırma tablosu o modülün iskeletidir; `GROUPS`/`EXCLUDE` yokluğunun MySQL'de nasıl telafi edildiği orada işlenecek.

Sıradaki: **[M13a](M13a_transaction_acid_izolasyon.md) — Transaction + ACID + İzolasyon Seviyeleri**. Ön koşulu [M09](M09_veri_butunlugu.md)'dur. (MVCC mekanizması ardından gelen **[M13b](M13b_mvcc_icten_disa.md)**'de.)

> **Not — [M13a](M13a_transaction_acid_izolasyon.md)/[M13b](M13b_mvcc_icten_disa.md)/[M14](M14_kilitler_deadlock.md) için hazırlık:** Bu iki modül **eş zamanlı iki oturum** gerektirir ([M09](M09_veri_butunlugu.md) §5 Örnek 7'nin ve [M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 10'un tekniği). Ölçümler tek psql çağrısıyla yapılamaz; iki terminal ya da paralel süreç gerekir.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M07 — CTE — Common Table Expressions](M07_cte.md)

### ➡️ Sıradaki Modüller
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [CMP-01 — CMP-01: Window Functions Farkları](CMP01_window_functions_farklari.md)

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
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)

### 💡 Temel Kavramlar
- `OVER`
- `PARTITION BY`
- [WINDOW](../kavramlar/Window_Functions.md)
- `ROW_NUMBER`
- `RANK`
- `DENSE_RANK`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
