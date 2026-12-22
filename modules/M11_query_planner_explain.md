---
id: M11
title: "Query Planner + EXPLAIN ANALYZE"
subtitle: "Gerçek Plan Okuma, Darboğaz, loops, InitPlan, Memoize"
phase: "Faz-2 Çekirdek"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - explain
  - query-planner
  - plan-okuma
  - darboğaz
  - auto_explain
  - pg_stat_statements
  - geqo
prereqs: ["[[M10b_ozel_index_tipleri|M10b]]", "[[M04b_planner_secimi|M04b]]"]
next: ["[[M12_window_functions|M12]]"]
kavramlar: ["EXPLAIN ANALYZE", "EXPLAIN BUFFERS", "loops", "exclusive-süre", "inclusive-süre", "InitPlan", "SubPlan", "Memoize"]
ozet: "Kötü planın ÜÇ sebebi: (a) tahmin hatası → ANALYZE, (b) maliyet hatası → cost param, (c) yeniden yaz → insan. geqo BELİRLENİMCİ kanıtlandı."
type: modül
---

# MODÜL [M11](M11_query_planner_explain.md): QUERY PLANNER + EXPLAIN ANALYZE — GERÇEK PLAN OKUMA
## Faz: Çekirdek | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~5 saat

---

### META
- **Bağımlılık:** [M10b](M10b_ozel_index_tipleri.md) (Özel Index Tipleri) + [M04b](M04b_planner_secimi.md) (maliyet modeli)
- **Sonraki:** [M12](M12_window_functions.md) (Window Functions)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m11.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** plan ağacı okuma, `loops=`, `actual time=ilk..son`, exclusive/inclusive süre, `Rows Removed by Filter`, tahmin hatasının ağaçta katlanması, çapraz-tablo grup kardinalitesi, `EXPLAIN` seçenekleri (`BUFFERS`/`SETTINGS`/`WAL`/`VERBOSE`/`MEMORY`/`SERIALIZE`/`GENERIC_PLAN`/`FORMAT`), `InitPlan`, `SubPlan`, `Memoize`, join sırası arama uzayı, `join_collapse_limit`, `geqo_threshold`, `geqo_seed`, maliyet modeli vs gerçeklik, `auto_explain`, `pg_stat_statements`, `optimizer_trace`, bytecode `EXPLAIN`

> **Bu modül [M04b](M04b_planner_secimi.md)'nin üzerine kurulur.** [M04b](M04b_planner_secimi.md) planner'ın **kararını** öğretti: maliyet nasıl hesaplanır (`seq_page_cost` ve dört kardeşi), tahmin nereden gelir (`pg_stats`), tahmin bozulunca ne yapılır (`CREATE STATISTICS`). Burada `EXPLAIN` çıktısının kendisini bir **belge olarak okumayı** öğreniyoruz — ve [M04b](M04b_planner_secimi.md)'nin tezinin istisnasını buluyoruz.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** `loops=`'un `actual time` ve `rows` üzerindeki çarpan etkisini; sekiz `EXPLAIN` seçeneğini; `InitPlan`/`SubPlan`/`Memoize` düğümlerinin ne zaman çıktığını.
- **Anlar:** Bir düğümün `actual time`'ının **çocuklarını içerdiğini** (inclusive) ve kendi payının nasıl çıkarıldığını; tahmin hatasının ağaçta yukarı doğru neden büyüdüğünü; `geqo`'nun neden var olduğunu.
- **Uygular:** 50+ satırlık bir planı düğüm düğüm okuyup darboğazı işaretler; `auto_explain` ile yavaş sorguyu üretimde yakalar.
- **Analiz eder:** Kötü planın kaynağını **üç kategoriye** ayırır — (a) tahmin hatası, (b) maliyet modeli hatası, (c) planner'ın erişemediği bir yeniden yazım — ve her birine farklı müdahale uygular.
- **Değerlendirir:** "Tahmini düzelt" refleksinin yetmediği durumu tanır; `enable_*` zorlamasının neden hâlâ yanlış cevap olduğunu ölçümle savunur.
- **Yeni durumda üretir:** Yavaş bir sorguyu sıfırdan teşhis eder, üç kategoriden hangisi olduğunu kanıtlar, düzeltir ve düzelmeyi ölçer.

---

### 2. NEDEN BU MODÜL VAR?

[M04b](M04b_planner_secimi.md)'nin tezi şuydu: *"Kötü plan neredeyse hiçbir zaman 'planner aptal' değildir; planner'a yanlış bilgi verilmiştir. Plan kötüyse `rows=` ile `actual rows=`'u karşılaştır."* Bu tez doğrudur ve vakaların çoğunu açıklar.

Ama [M10b](M10b_ozel_index_tipleri.md)'de iki kez şu oldu: planner GIN index'ini seçti, satır tahmini **neredeyse kusursuzdu** (`rows=86313` vs `actual 85715`; `rows=49627` vs `actual 50000`) ve seçtiği plan `Seq Scan`'den **yavaş** çıktı. [M04b](M04b_planner_secimi.md)'nin teşhis ağacı burada çıkmaz sokağa giriyor: sapma yok, düzeltilecek istatistik yok, ama plan yanlış.

Bu modül o çıkmaz sokağı açar. §5 Örnek 6'da tahmini %0.7 hatalı bir sorguda planner'ın **1.4 kat yavaş** planı seçtiğini ölçüyoruz — ve yaygın "SSD için `random_page_cost` düşür" tavsiyesini uyguladığımızda durumun **3.3 kat daha kötüye** gittiğini görüyoruz. Teşhis, tahminden maliyet modeline; müdahale, istatistikten sorgu yeniden yazımına kayıyor.

Bir de şu var: bu müfredat boyunca `EXPLAIN`'i hep kullandık ama hiç **öğretmedik**. `BUFFERS`'ı [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md) boyunca okudun, `loops=` [M04a](M04a_join_mekanigi.md)'dan beri çıktılarda duruyor, ama ikisinin de ne anlama geldiği hiç açıklanmadı. Bu modül o borcu ödüyor.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Plan bir ağaçtır ve veri yapraklardan köke akar

`EXPLAIN` çıktısı yukarıdan aşağı okunur ama **veri aşağıdan yukarı akar**. Girintileme ebeveyn-çocuk ilişkisidir:

```
Limit                        ← 5. son 10 satırı kes
  └─ Sort                    ← 4. sırala
       └─ HashAggregate      ← 3. grupla
            └─ Hash Join     ← 2. birleştir
                 ├─ Seq Scan (siparis)   ← 1a. oku
                 └─ Hash
                      └─ Seq Scan (musteri) ← 1b. oku + hash tablosu kur
```

Bundan iki okuma disiplini doğar:
- **Darboğaz aramak için aşağıdan yukarı** oku: en alttaki pahalı düğüm sorunun kaynağıdır.
- **Sorgunun ne yaptığını anlamak için yukarıdan aşağı** oku: kök düğüm sorgunun nihai amacıdır.

#### 3.2 `loops=` her sayıyı çarpar — modülün en sık kaçırılan detayı

Bir düğüm birden çok kez çalışabilir: nested loop'un iç tarafı her dış satır için, paralel plan her worker için. `EXPLAIN` bu durumda **loop başına ortalama** bildirir:

```
->  Index Scan using musteri_pkey on musteri m (actual time=0.001..0.001 rows=1 loops=20000)
                                                                          ↑          ↑
                                                        loop BAŞINA 1 satır    20000 kez
```

Yani bu düğüm toplam **20 000 satır** üretti ve toplam süresi `0.001 × 20000 = 20 ms` mertebesindedir — çıktıdaki `0.001` değil.

**Kural:** `actual time` ve `rows`, `loops > 1` ise **loop başınadır**. Toplam iş = değer × `loops`. Bu çarpanı atlamak, planın en pahalı düğümünü en ucuz sanmaya yol açar.

Ve bir incelik: bildirilen `rows` **yuvarlanmış ortalamadır**. §5 Örnek 2'de `166194 × 3 = 498582` hesaplıyoruz ama gerçek toplam **498581** — bir satırlık fark yuvarlamadandır. `rows × loops` toplamı *yaklaşık* verir, tam değil.

#### 3.3 Süre inclusive'dir — bir düğümün kendi payı çıkarılır

`actual time=6.377..41.311` bir düğüm için iki şey söyler: **ilk** satır 6.377 ms'de, **son** satır 41.311 ms'de geldi. Ve bu süre **çocuklarının süresini içerir**.

Bir düğümün *kendi* harcadığı süre (exclusive):

```
kendi süresi ≈ (kendi son satır süresi) − (en yavaş çocuğun son satır süresi)
```

Bu ayrım kritiktir: kök düğümün `Execution Time`'a yakın bir süre göstermesi onu suçlu yapmaz — çocuklarını taşıyordur. §5 Örnek 1'de bunu 13 düğümlü bir planda uyguluyoruz.

`ilk..son` çiftinin ikinci kullanımı: **ikisi arasındaki fark büyükse** düğüm satırları akış hâlinde üretiyor (`Seq Scan`); **ilk ≈ son** ise düğüm bloke edici (`Sort`, `Hash`) — tüm girdiyi tüketmeden hiçbir satır vermiyor. [M04b](M04b_planner_secimi.md) §3.3'ün `cost=başlangıç..toplam` çiftinin ölçülmüş karşılığıdır bu.

#### 3.4 Tahmin hatası ağaçta yukarı doğru büyür

[M04b](M04b_planner_secimi.md) tek tablodaki tek predicate'in sapmasını gösterdi (522 tahmin / 5000 gerçek). Çok düğümlü planda hatalar **birleşir**: her join, çocuklarının tahminlerini çarpar; her hata bir üst düğümün girdisidir.

Ama daha sinsi bir kaynak var: **çapraz-tablo grup kardinalitesi.** `GROUP BY a.x, b.y` için planner `n_distinct(a.x) × n_distinct(b.y)` çarpar. Tek tabloda bu çarpımı tablonun satır sayısıyla **sınırlayabilir**; join'in ardından o sınır kaybolur. §5 Örnek 3'te tam bu yüzden 7 kat şişmiş bir grup tahmini ölçüyoruz — ve `CREATE STATISTICS`'in bunu **düzeltemediğini** (tablolar arası tanımlanamıyor) gerçek hata mesajıyla gösteriyoruz.

**Anahtar sezgi:** Kötü planın üç ayrı sebebi var ve üçünün müdahalesi farklıdır:

```
(a) TAHMİN hatası          → rows= ile actual rows= ayrışıyor
                             müdahale: ANALYZE, CREATE STATISTICS  (M04b'nin sahası)
(b) MALİYET MODELİ hatası  → tahmin doğru, plan yine yavaş
                             müdahale: cost parametreleri, ama DİKKATLİ (§5 Örnek 6)
(c) PLANNER'IN ERİŞEMEDİĞİ → hiçbir plan iyi değil; sorgunun kendisi yeniden
    yeniden yazım            yazılmalı (§5 Örnek 4)
```

[M04b](M04b_planner_secimi.md) (a)'yı öğretti. Bu modül (b) ve (c)'yi ekler — ve teşhisin **hangisi olduğunu** ayırt etmeyi.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

`EXPLAIN` standartta **yoktur**. Ne sözdizimi, ne çıktı formatı, ne düğüm isimleri standartlaşmıştır. Bu, [M04b](M04b_planner_secimi.md) §4.1'deki gözlemin devamıdır: standart "ne" istendiğini tanımlar, "nasıl"ı ve dolayısıyla "nasıl yapıldığının raporunu" motora bırakır. Pratik sonuç: plan okuma becerisi **motora özgüdür** ve taşınmaz.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**Sekiz `EXPLAIN` seçeneği** (hepsi bu modülde koşturuldu):

| Seçenek | Ne verir | `ANALYZE` gerekir mi |
|---|---|---|
| `ANALYZE` | sorguyu **çalıştırır**, gerçek süre/satır ekler | — |
| `BUFFERS` | sayfa erişim sayaçları (`shared hit/read/dirtied/written`) | evet |
| `TIMING OFF` | düğüm başına zaman ölçümünü kapatır (ölçüm yükünü azaltır) | evet |
| `SETTINGS` | varsayılandan **sapmış** planner ayarlarını listeler | hayır |
| `WAL` | yazma sorgusunun ürettiği WAL (`records`, `fpi`, `bytes`) | evet |
| `VERBOSE` | sütun listeleri (`Output:`), şema nitelemesi | hayır |
| `MEMORY` (PG17) | **planner'ın kendi** bellek tüketimi | hayır |
| `SERIALIZE` (PG17) | sonucu istemciye yazma (serialization) maliyeti | evet |
| `GENERIC_PLAN` (PG16) | parametreli sorgunun planı, **çalıştırmadan** | hayır |
| `FORMAT {TEXT\|JSON\|XML\|YAML}` | makine-okunur çıktı | hayır |

**Kritik `ANALYZE` uyarısı:** `EXPLAIN ANALYZE` sorguyu **gerçekten çalıştırır**. `INSERT`/`UPDATE`/`DELETE` üzerinde kullanırsan veri değişir. Güvenli kalıp:

```sql
BEGIN;
EXPLAIN (ANALYZE, WAL) DELETE FROM t WHERE ...;
ROLLBACK;
```

**Ek modüller:**
- `auto_explain` — eşiği aşan sorguların planını **log'a** yazar. `LOAD 'auto_explain'` ile **oturum içinde** yüklenebilir (restart gerekmez); üretimde `shared_preload_libraries`'a eklenir.
- `pg_stat_statements` — sorgu bazlı toplam çağrı/süre profili. `shared_preload_libraries` **zorunludur** (§10.2).

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18'de `EXPLAIN ANALYZE` buffer sayılarını varsayılan olarak gösterir (`BUFFERS` yazmak yine de taşınabilirdir). `enable_*` ile devre dışı bırakılan düğümler maliyete 1e10 eklemek yerine `Disabled: true` olarak işaretlenir. Bu modüldeki çıktılar PG 17'dendir.

#### 4.3 SQLite Davranışı [SQLite]

SQLite iki farklı `EXPLAIN` sunar ve **ikisi de PostgreSQL'dekinden farklı bir şey yapar**.

**(a) `EXPLAIN QUERY PLAN` — erişim yolu, maliyet YOK, süre YOK:**

```sql
EXPLAIN QUERY PLAN SELECT k.isim, count(*) FROM siparisler s
 JOIN kullanicilar k ON k.id=s.kullanici_id GROUP BY k.isim ORDER BY 2 DESC LIMIT 3;
```
```
QUERY PLAN
|--SCAN s
|--SEARCH k USING INTEGER PRIMARY KEY (rowid=?)
|--USE TEMP B-TREE FOR GROUP BY
`--USE TEMP B-TREE FOR ORDER BY
```

Okunacak iki satır: `USE TEMP B-TREE FOR GROUP BY` ve `... ORDER BY` — bunlar PostgreSQL'deki `HashAggregate`/`Sort` düğümlerinin karşılığıdır ve **geçici yapı kurulduğunu** söyler. SQLite'ta plan iyileştirmenin en tipik hedefi bu iki satırı index'le ortadan kaldırmaktır.

**(b) `EXPLAIN` (ANALYZE'sız) — sanal makine bytecode'u. PostgreSQL'de karşılığı YOKTUR:**

```sql
EXPLAIN SELECT count(*) FROM siparisler WHERE toplam_tutar > 1000;
```
```
addr  opcode         p1    p2    p3    p4             p5  comment
----  -------------  ----  ----  ----  -------------  --  -------------
0     Init           0     13    0                    0   Start at 13
1     Null           0     1     1                    0   r[1..1]=NULL
2     OpenRead       0     8     0     5              0   root=8 iDb=0; siparisler
3     Rewind         0     9     0                    0
4       Column         0     4     2                    0   r[2]= cursor 0 column 4
5       RealAffinity   2     0     0                    0
```

SQLite sorguyu bir **bytecode programına** derler ve bunu gösterir. PostgreSQL plan ağacını gösterir, opcode'ları göstermez. `RealAffinity` opcode'u [M08](M08_normalizasyon.md)'in tip afinitesi dersinin çalışma-anı izidir — SQLite'ta tip dönüşümü bir **VM komutu**dur.

**İstatistik:** `ANALYZE` sonrası `sqlite_stat1`, tüm istatistiğin tamamıdır:
```
adresler|(tablo)|4
kullanicilar|sqlite_autoindex_kullanicilar_1|10 1
siparis_kalemleri|sqlite_autoindex_siparis_kalemleri_1|12 2 1
siparisler|(tablo)|10
```
[M04b](M04b_planner_secimi.md) §4.3'te bu format açıklandı. PostgreSQL'in histogram + MCV yapısına kıyasla bu, **bir satırlık** bir istatistiktir.

#### 4.4 MySQL Davranışı [MySQL]

**(a) `EXPLAIN ANALYZE` — PostgreSQL'e şaşırtıcı derecede benzer**, `loops` semantiği dahil:

```sql
EXPLAIN ANALYZE SELECT k.isim, count(*) c FROM siparisler s
 JOIN kullanicilar k ON k.id=s.kullanici_id GROUP BY k.isim ORDER BY c DESC LIMIT 3;
```
```
-> Limit: 3 row(s)  (actual time=5.19..5.19 rows=3 loops=1)
    -> Sort: c DESC, limit input to 3 row(s) per chunk  (actual time=5.19..5.19 rows=3 loops=1)
        -> Table scan on <temporary>  (actual time=4.91..4.91 rows=6 loops=1)
            -> Aggregate using temporary table  (actual time=4.91..4.91 rows=6 loops=1)
                -> Nested loop inner join  (cost=13 rows=10) (actual time=3.51..3.52 rows=10 loops=1)
                    -> Covering index scan on s using kullanici_id  (cost=2 rows=10) (actual time=2.87..2.88 rows=10 loops=1)
                    -> Single-row index lookup on k using PRIMARY (id=s.kullanici_id)  (cost=1.01 rows=1) (actual time=0.0635..0.0635 rows=1 loops=10)
```

`loops=10` — son satırda iç lookup 10 kez çalışmış; §3.2'nin çarpanı MySQL'de de aynen geçerli. `Aggregate using temporary table` MySQL'in `HashAggregate` karşılığıdır ve **geçici tablo** kurduğunu açıkça söyler.

**(b) `FORMAT=JSON` maliyeti PostgreSQL'in metin formatının göstermediği ayrıntıda verir:**

```sql
EXPLAIN FORMAT=JSON SELECT count(*) FROM siparisler WHERE toplam_tutar > 1000;
```
```
      "query_cost": "2.00"
      "table_name": "siparisler",
      "access_type": "ALL",
      "rows_examined_per_scan": 10,
      "rows_produced_per_join": 3,
        "read_cost": "1.67",
        "eval_cost": "0.33",
        "prefix_cost": "2.00",
```

`read_cost` + `eval_cost` ayrıştırması PostgreSQL'in metin çıktısında **yoktur** (PG'de `cost=x..y` tek çift olarak gelir). MySQL burada daha şeffaftır.

**(c) `optimizer_trace` — MySQL'in tek başına ayırt edici aracı. PostgreSQL'de karşılığı YOKTUR:**

```sql
SET optimizer_trace='enabled=on';
SELECT count(*) FROM siparisler WHERE toplam_tutar > 1000;
SELECT JSON_KEYS(JSON_EXTRACT(trace,'$.steps[1]')) AS ikinci_adim,
       CHAR_LENGTH(trace) AS trace_boyutu FROM information_schema.optimizer_trace;
SET optimizer_trace='enabled=off';
```
```
ikinci_adim: ["join_optimization"]
trace_boyutu: 3772
```

Bu, planner'ın **değerlendirip reddettiği** alternatifleri de içeren bir karar günlüğüdür. PostgreSQL yalnızca **kazanan** planı gösterir; neden diğerlerini elediğini göstermez. Reddedilen alternatifleri görmek istediğinde PG'de tek yol `enable_*` bayraklarıyla alternatifi zorlayıp maliyetini okumaktır (§5 Örnek 5) — dolaylı ve zahmetli.

#### 4.5 Motor karşılaştırma tablosu

| Yetenek | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| Tahmini plan | `EXPLAIN` | `EXPLAIN QUERY PLAN` | `EXPLAIN` |
| Gerçek çalıştırma + süre | `EXPLAIN (ANALYZE)` | ❌ | `EXPLAIN ANALYZE` |
| `loops` semantiği | ✅ | ❌ | ✅ |
| Maliyet gösterimi | `başlangıç..toplam` | **yok** | tek sayı; `FORMAT=JSON` ile `read_cost`/`eval_cost` |
| Sayfa/buffer sayacı | `BUFFERS` | ❌ | ❌ (`performance_schema` dolaylı) |
| WAL/redo ölçümü | `WAL` | ❌ | ❌ |
| Planner bellek ölçümü | `MEMORY` (17) | ❌ | ❌ |
| Serialization maliyeti | `SERIALIZE` (17) | ❌ | ❌ |
| Parametreli plan | `GENERIC_PLAN` (16) | ❌ | ❌ |
| Sapmış ayarları listele | `SETTINGS` | ❌ | ❌ |
| **Reddedilen alternatifler** | ❌ (dolaylı: `enable_*`) | ❌ | ✅ **`optimizer_trace`** |
| **VM bytecode** | ❌ | ✅ **`EXPLAIN`** | ❌ |
| Yavaş sorgu planını log'a yaz | `auto_explain` | ❌ | slow query log (plan yok) |
| Sorgu bazlı profil | `pg_stat_statements` | ❌ | `performance_schema.events_statements_summary_by_digest` |

Daha derin PG↔MySQL karşılaştırması **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)**'e aittir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

Tezgah: izole `test_m11` şeması — `siparis` (1M), `musteri` (200K), `sehir` (1000), `bolge` (7). Tüm ölçümler `SET jit = off`. **Kurulum:** `psql -d sql_egitim -f seed/tezgah/m11.sql`, sonra oturumda `SET search_path = test_m11, egitim, public;` (öneksiz tablolar oradan okunur).

#### Örnek 1: 13 düğümlü bir planı okumak

Modülün referans planı. Dört tablo, filtre, agrega, sıralama, `LIMIT`:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.ad AS bolge, s.ad AS sehir, count(*) AS siparis_sayisi, sum(sp.tutar) AS ciro
FROM siparis sp
JOIN musteri m ON m.id = sp.musteri_id
JOIN sehir   s ON s.id = m.sehir_id
JOIN bolge   b ON b.id = s.bolge_id
WHERE sp.tarih >= '2025-01-01' AND m.aktif
GROUP BY b.ad, s.ad
ORDER BY ciro DESC
LIMIT 10;
```

**Çıktı (54 satır, tamamı):**
```
 Limit  (cost=18441.43..18441.45 rows=10 width=57) (actual time=55.837..56.632 rows=10 loops=1)
   Buffers: shared hit=3995 read=3935
   ->  Sort  (cost=18441.43..18458.93 rows=7000 width=57) (actual time=55.835..56.629 rows=10 loops=1)
         Sort Key: (sum(sp.tutar)) DESC
         Sort Method: top-N heapsort  Memory: 26kB
         Buffers: shared hit=3995 read=3935
         ->  Finalize HashAggregate  (cost=18202.66..18290.16 rows=7000 width=57) (actual time=55.404..56.369 rows=999 loops=1)
               Group Key: b.ad, s.ad
               Batches: 1  Memory Usage: 977kB
               Buffers: shared hit=3992 read=3935
               ->  Gather  (cost=16540.16..18027.66 rows=14000 width=57) (actual time=53.588..54.816 rows=2997 loops=1)
                     Workers Planned: 2
                     Workers Launched: 2
                     Buffers: shared hit=3992 read=3935
                     ->  Partial HashAggregate  (cost=15540.16..15627.66 rows=7000 width=57) (actual time=51.173..51.405 rows=999 loops=3)
                           Group Key: b.ad, s.ad
                           Batches: 1  Memory Usage: 721kB
                           Buffers: shared hit=3992 read=3935
                           Worker 0:  Batches: 1  Memory Usage: 721kB
                           Worker 1:  Batches: 1  Memory Usage: 721kB
                           ->  Hash Join  (cost=2888.75..15246.61 rows=29355 width=23) (actual time=6.718..46.596 rows=23718 loops=3)
                                 Hash Cond: (s.bolge_id = b.id)
                                 Buffers: shared hit=3992 read=3935
                                 ->  Hash Join  (cost=2887.60..15121.74 rows=29355 width=19) (actual time=6.568..44.202 rows=23718 loops=3)
                                       Hash Cond: (m.sehir_id = s.id)
                                       Buffers: shared hit=3961 read=3935
                                       ->  Parallel Hash Join  (cost=2857.10..15013.86 rows=29355 width=10) (actual time=6.377..41.311 rows=23741 loops=3)
                                             Hash Cond: (sp.musteri_id = m.id)
                                             Buffers: shared hit=3937 read=3935
                                             ->  Parallel Seq Scan on siparis sp  (cost=0.00..11608.33 rows=208922 width=10) (actual time=0.123..21.132 rows=166194 loops=3)
                                                   Filter: (tarih >= '2025-01-01'::date)
                                                   Rows Removed by Filter: 167140
                                                   Buffers: shared hit=2465 read=3935
                                             ->  Parallel Hash  (cost=2648.47..2648.47 rows=16690 width=8) (actual time=6.004..6.004 rows=9524 loops=3)
                                                   Buckets: 32768  Batches: 1  Memory Usage: 1408kB
                                                   Buffers: shared hit=1472
                                                   ->  Parallel Seq Scan on musteri m  (cost=0.00..2648.47 rows=16690 width=8) (actual time=0.007..4.056 rows=9524 loops=3)
                                                         Filter: aktif
                                                         Rows Removed by Filter: 57143
                                                         Buffers: shared hit=1472
                                       ->  Hash  (cost=18.00..18.00 rows=1000 width=17) (actual time=0.182..0.182 rows=1000 loops=3)
                                             Buckets: 1024  Batches: 1  Memory Usage: 59kB
                                             Buffers: shared hit=24
                                             ->  Seq Scan on sehir s  (cost=0.00..18.00 rows=1000 width=17) (actual time=0.007..0.067 rows=1000 loops=3)
                                                   Buffers: shared hit=24
                                 ->  Hash  (cost=1.07..1.07 rows=7 width=12) (actual time=0.119..0.119 rows=7 loops=3)
                                       Buckets: 1024  Batches: 1  Memory Usage: 9kB
                                       Buffers: shared hit=3
                                       ->  Seq Scan on bolge b  (cost=0.00..1.07 rows=7 width=12) (actual time=0.010..0.011 rows=7 loops=3)
                                             Buffers: shared hit=3
 Planning:
   Buffers: shared hit=307 read=18
 Planning Time: 2.279 ms
 Execution Time: 56.951 ms
```

**Plan Yorumu — altı adımda okuma:**

**1) Kökten amacı oku:** `Limit 10` ← `Sort` (ciro DESC) ← `HashAggregate` (grupla). Sorgunun ne yaptığı budır.

**2) Yapraklardan işi oku.** İki tam tarama var:
- `Parallel Seq Scan on siparis`: `rows=166194 loops=3`, `Rows Removed by Filter: 167140` → her worker 333 334 satır okuyup yarısını atmış.
- `Parallel Seq Scan on musteri`: `rows=9524 loops=3`, `Rows Removed by Filter: 57143` → %14'ü geçmiş ([M10a](M10a_btree_secim_stratejisi.md)'daki `aktif` dağılımı).

**3) `loops` çarpanını uygula** (§3.2):
```
siparis  : 166194 × 3 = 498 582 satır      (gerçek: 498 581 — yuvarlama)
musteri  :   9524 × 3 =  28 572 satır      (gerçek:  28 571 — yuvarlama)
```

**4) Exclusive süreyi çıkar** (§3.3) — en pahalı düğümü bul:
```
düğüm                        son satır   en yavaş çocuk   KENDİ payı
Parallel Seq Scan (siparis)     21.132         —            21.132  ← en pahalı yaprak
Parallel Hash Join              41.311      21.132          20.179  ← ikinci
Hash Join (sehir)               44.202      41.311           2.891
Hash Join (bolge)               46.596      44.202           2.394
Partial HashAggregate           51.405      46.596           4.809
Gather                          54.816      51.405           3.411
Finalize HashAggregate          56.369      54.816           1.553
Sort                            56.629      56.369           0.260
Limit                           56.632      56.629           0.003
```
Toplam 56.951 ms'nin **41 ms'si** ilk iki düğümde: tabloyu okumak ve hash join. Optimizasyon oraya bakmalı — `Sort` ve `Limit`'e bakmak zaman kaybı.

**5) `Buffers` yukarı doğru birikir:** yaprakta `hit=2465 read=3935`, kökte `hit=3995 read=3935`. `read=3935` hiç artmıyor → tüm fiziksel okuma en alttaki taramada olmuş, üst düğümler yalnız bellekte çalışmış.

**6) Bloke edici düğümleri işaretle** (§3.3'ün `ilk ≈ son` testi):
- `Parallel Hash`: `6.004..6.004` → **bloke edici**; hash tablosu tamamlanmadan tek satır vermiyor.
- `Parallel Seq Scan (siparis)`: `0.123..21.132` → akış hâlinde üretiyor.
- `Sort`: `55.835..56.629` → `top-N heapsort` olduğu için neredeyse bloke edici.

**Ve `Planning Time: 2.279 ms`** — planlama bedava değil. Bu sorgu için yürütmenin %4'ü. §5 Örnek 7'de bu oranın 14 tabloda nasıl tersine döndüğünü göreceksin.

#### Örnek 2: `loops` aritmetiği ve yuvarlama

Örnek 1'deki iki yaprağın toplam satırını bağımsız sorguyla doğruladım:

```sql
SELECT count(*) FROM siparis WHERE tarih >= '2025-01-01';   -- planın iddiası: 166194 × 3
SELECT count(*) FROM musteri WHERE aktif;                    -- planın iddiası: 9524 × 3
```
```
 498581        ← plan aritmetiği 498582 dedi
  28571        ← plan aritmetiği 28572 dedi
```

**Yorum:** İkisinde de **bir satır** fark var. `EXPLAIN` `rows`'u loop başına **ortalama ve tam sayıya yuvarlanmış** verir: `498581 / 3 = 166193.67 → 166194`. Dolayısıyla `rows × loops` **yaklaşık** bir yeniden kurulumdur.

Bu, pratikte önemsiz ama teşhis açısından öğreticidir: plan çıktısındaki sayılar **rapor**tur, muhasebe değil. Bir satırlık farkı kovalamak yerine mertebeyi oku.

Ve `Partial HashAggregate rows=999 loops=3` → `Gather rows=2997` (999 × 3) tam tutuyor; beklenen şehir sayısı ise **1000**. Üç worker'ın her biri kendi kısmi gruplarını üretti, `Finalize HashAggregate` bunları birleştirdi. (Neden 1000 değil 999? `LIMIT` değil — `HashAggregate` tüm grupları üretmeden tek satır veremez. Sebep **veride**: `perf_harness` müşterilere `sehir_id = g % 1000` verir, yani değerler **0–999**; `sehir` tablosunda ise id **1–1000** var. `sehir_id = 0` olan 200 müşteri join'de eşleşmez ve o grup hiç oluşmaz. Bir sayı beklentinden saparsa önce veriyi sorgula: `SELECT min(sehir_id), max(sehir_id) FROM musteri;`)

#### Örnek 3: Tahmin hatası nerede doğuyor — ve `CREATE STATISTICS` neden çözemiyor

Örnek 1'in planındaki tahmin/gerçek çiftlerini çıkardım:

| Düğüm | Tahmin | Gerçek | Sapma |
|---|---|---|---|
| `Parallel Seq Scan (siparis)` | 208 922 | 166 194 | 1.26× fazla |
| `Parallel Seq Scan (musteri)` | 16 690 | 9 524 | 1.75× fazla |
| `Parallel Hash Join` | 29 355 | 23 741 | 1.24× fazla |
| `Hash Join (sehir)` | 29 355 | 23 718 | 1.24× fazla |
| **`Finalize HashAggregate`** | **7 000** | **999** | **7.0× fazla** |

Yapraklarda sapma 1.2–1.75× (kabul edilebilir); tepede **7×**. Neden?

**Kök neden — çapraz-tablo grup kardinalitesi:**
```sql
SELECT tablename, attname, n_distinct FROM pg_stats
WHERE schemaname='test_m11' AND (tablename,attname) IN (('bolge','ad'),('sehir','ad'),('sehir','bolge_id'));
```
```
 tablename | attname  | n_distinct
-----------+----------+------------
 sehir     | ad       |         -1      ← 1000 farklı (her satır tekil)
 sehir     | bolge_id |          7
 bolge     | ad       |         -1      ← 7 farklı
```

Planner `GROUP BY b.ad, s.ad` için `7 × 1000 = 7000` grup tahmin etti. Gerçek **1000** — çünkü her şehir **tek** bölgeye ait:
```sql
SELECT max(c) AS bir_sehir_kac_bolgede FROM (SELECT s.id, count(DISTINCT s.bolge_id) c FROM sehir s GROUP BY s.id) x;
```
```
 1
```

**Ve kritik nokta: tek tabloda planner bu hatayı YAPMIYOR.**
```sql
EXPLAIN SELECT s.ad, s.bolge_id, count(*) FROM sehir s GROUP BY s.ad, s.bolge_id;
```
```
 HashAggregate  (cost=25.50..35.50 rows=1000 width=21)
   Group Key: ad, bolge_id
```
Tahmin **1000** — doğru. Çünkü tek tabloda planner grup sayısını tablonun satır sayısıyla **sınırlayabiliyor**. Join'in ardından o sınır kayboluyor.

**`CREATE STATISTICS` bunu düzeltebilir mi? HAYIR — tanımlanamıyor bile:**
```sql
CREATE STATISTICS st_capraz (ndistinct) ON s.ad, b.ad FROM test_m11.sehir s, test_m11.bolge b;
```
```
ERROR:  syntax error at or near ","
LINE 1: CREATE STATISTICS st_capraz (ndistinct) ON s.ad, b.ad FROM t...
                                                       ^
```

Bu hata yazımdan (`s.ad` biçimi sütun listesinde kabul edilmez); niteliksiz yazınca asıl sınır görünür:
```sql
CREATE STATISTICS st_capraz (ndistinct) ON ad, id FROM test_m11.sehir, test_m11.bolge;
```
```
ERROR:  only a single relation is allowed in CREATE STATISTICS
```
Genişletilmiş istatistikler **tek ilişki** üzerinde tanımlıdır (PG 17.5'te iki hata da doğrulandı). [M04b](M04b_planner_secimi.md) Örnek 8'de bu aracın *ifadelerde* çalışmadığını görmüştük; burada *tablolar arasında* çalışmadığını görüyoruz. **Aracın ikinci sınırı.**

**Yorum:** Bu, §3.4'ün (b)/(c) kategorilerine geçiş noktasıdır. Tahmin yanlış ama düzeltilebilir bir istatistik eksiği değil — planner'ın modelinde yapısal bir boşluk. Müdahale istatistik değil, **sorgu yeniden yazımı** olmalı. Sırada o var.

#### Örnek 4: Planner'ın erişemediği düzeltme — sorguyu yeniden yaz

Örnek 3'ün 7× hatası, gruplamayı join'in **altına** indirerek düzeltilebilir mi? Üç yazım denedim.

**Yazım A (özgün):** `GROUP BY b.ad, s.ad` → agrega tahmini **7000**, gerçek 999.

**Yazım B:** gruplamayı `m.sehir_id, s.ad, s.bolge_id` üzerinden yap, `bolge`'yi sonra bağla:
```
Finalize GroupAggregate (cost=18370.69..27956.21 rows=72265 width=57) (actual rows=999 loops=1)
  Group Key: m.sehir_id, s.ad, s.bolge_id
```
Agrega tahmini **72 265** — **daha kötü** (3 sütunlu çarpım). Ama üst düğümün tahmini 7000'den 2529'a düzeldi.

**Yazım C:** yalnız FK'ya göre grupla, etiketleri en sonda bağla:
```sql
SELECT b.ad AS bolge, s.ad AS sehir, x.n, x.ciro FROM (
  SELECT m.sehir_id, count(*) AS n, sum(sp.tutar) AS ciro
  FROM siparis sp JOIN musteri m ON m.id = sp.musteri_id
  WHERE sp.tarih >= '2025-01-01' AND m.aktif
  GROUP BY m.sehir_id) x
JOIN sehir s ON s.id = x.sehir_id
JOIN bolge b ON b.id = s.bolge_id
ORDER BY x.ciro DESC LIMIT 10;
```
```
->  Finalize GroupAggregate (cost=16309.09..16574.94 rows=1000 width=44) (actual rows=1000 loops=1)
      Group Key: m.sehir_id
```
Agrega tahmini **1000**, gerçek **1000** — **kusursuz.**

**Ve şimdi ölçüm (4 koşum, çünkü tek koşum beni yanılttı — aşağıya bakınız):**

| Yazım | Agrega tahmini | Gerçek | 4 koşum (ms) | Bant |
|---|---|---|---|---|
| **A** özgün | 7 000 (7× yanlış) | 999 | 45.3 / 45.5 / 45.2 / 47.1 | **45.2–47.1** |
| **C** FK'ya göre grupla | **1 000 (kusursuz)** | 1000 | 39.7 / 38.7 / 38.0 / 39.5 | **38.0–39.7** |

**Yorum:** Yazım C hem tahmini düzeltti hem **~1.16× hızlandı**; bantlar kesişmiyor. Kazanç mütevazı ama yön nettir.

Asıl ders şudur: **bu düzeltmeyi planner kendi yapamazdı.** A'yı C'ye çevirmek gruplamanın anlamsal olarak yeniden konumlandırılmasıdır — planner `GROUP BY b.ad, s.ad`'ı `GROUP BY m.sehir_id` + sonradan join'e dönüştürmeye yetkili değildir (fonksiyonel bağımlılığı bilse bile çıktı sütunları değişir). §3.4'ün (c) kategorisi tam budur: **hiçbir cost parametresi, hiçbir istatistik bunu vermez; sorguyu insan yeniden yazar.**

> **⚠️ Ölçüm tuzağı — bu tablo neden 4 kez ölçüldü.**
> İlk (tek) koşumda A = 56.951 ms, C = 64.013 ms çıktı ve **"kusursuz tahmin en yavaş planı üretti"** diye yazmak üzereydim — çarpıcı ama **yanlış** bir sonuç. 4 koşumda sıralama tersine döndü ve bantlar hiç kesişmedi (45.2–47.1 vs 38.0–39.7). Tek koşum ısınmamış önbellekle ölçüyordu. [M09](M09_veri_butunlugu.md) §9.4'te konan kural — *çarpan raporlamadan önce payın ve paydanın saçılmasını ölç; iki koşum kararlılığı kanıtlamaz* — burada bir **iddiayı tersine çevirdi**.

#### Örnek 5: Planner'ın seçimi gerçekten en iyisi mi? (Yazım C üzerinde)

`enable_*` bayraklarıyla alternatifleri zorlayıp planner'ın kararını sınadım — 3 koşum:

| Zorlama | Süreler (ms) | Bant | Sonuç |
|---|---|---|---|
| **yok (planner serbest)** | 39.955 / 39.406 / 41.371 | **39.4–41.4** | — |
| `enable_hashagg=off` | 50.424 / 42.042 / 42.021 | 42.0–50.4 | **kötü** |
| `enable_mergejoin=off` | 40.018 / 39.884 / 41.192 | 39.9–41.2 | eşit (gürültü içinde) |
| `enable_nestloop=off` | 40.799 / 41.895 / 39.442 | 39.4–41.9 | eşit (gürültü içinde) |
| `max_parallel_workers_per_gather=0` | 89.325 / 90.728 / 91.303 | **89.3–91.3** | **2.2× kötü** |

**Yorum:** Hiçbir zorlama planner'ı yenemedi. İkisi eşitti, ikisi kötüleştirdi. Bu, [M04b](M04b_planner_secimi.md) Tuzak 1'in ("kötü planı `enable_*` ile düzeltme") bağımsız bir doğrulamasıdır: **planner genellikle haklıdır** ve bayrak çevirmek kumar oynamaktır.

Ayrıca `max_parallel_workers_per_gather=0` satırı bir üretim uyarısıdır: paralelliği kapatmak bu sorguyu 2.2 kat yavaşlatıyor. Paralellik ayarları "güvenli" görünen ama pahalıya patlayan müdahalelerdir.

**Ama** bir sonraki örnekte planner'ın **yenildiği** durumu göreceksin — ve tahmini kusursuz olduğu hâlde.

#### Örnek 6: ★★ Tahmin doğru, plan yanlış — [M10b](M10b_ozel_index_tipleri.md)'nin açık halkası

Modülün tezi. `tutar` üzerinde B-tree kurup seçicilik ekseninde tarama yaptım; her noktada planner'ın seçimini **zorlanmış alternatifle** karşılaştırdım.

```sql
CREATE INDEX ix_tutar ON siparis (tutar);
ANALYZE siparis;
```

| Filtre | Tahmin / Gerçek | Planner seçimi | Planner (ms) | Alternatif (ms) |
|---|---|---|---|---|
| `tutar<100` | 100500 / 100000 | `Bitmap Heap Scan` | 58.9 / 18.0 | 52.3 / 49.4 |
| `tutar<250` | 251253 / 250000 | `Bitmap Heap Scan` | 32.1 / 33.0 | 55.6 / 56.3 |
| `tutar<300` | 300728 / 300000 | `Bitmap Heap Scan` | 34.8 / 35.0 | 57.8 / 58.6 |
| `tutar<350` | 352117 / 350000 | `Bitmap Heap Scan` | 40.7 / 38.9 | 60.0 / 59.9 |
| **`tutar<400`** | **402623 / 400000** | **`Seq Scan`** | **61.4 / 63.7** | **45.5 / 43.9** |

Son satır kritik. Üç koşumla doğruladım:

```
planner (rpc=4, Seq Scan)      : 66.205  63.875  62.815     → 62.8–66.2 ms
zorlanmış Bitmap (rpc=4)       : 47.108  46.278  43.629     → 43.6–47.1 ms
```

**Tahmin hatası %0.7** (402 623 vs 400 000) — pratikte kusursuz. Ve planner **1.4 kat yavaş** planı seçti. [M04b](M04b_planner_secimi.md)'nin teşhis ağacı burada cevap vermiyor: düzeltilecek istatistik yok.

**Kök neden maliyet modelinde.** Devrilme [M10a](M10a_btree_secim_stratejisi.md) §9.2'de ölçülen %38–40 eşiğinde oldu; `random_page_cost=4` rastgele erişimi, veri shared buffer'da olduğu hâlde 4 kat pahalı sayıyor. O hâlde "SSD ayarı" yapalım:

```sql
SET random_page_cost = 1.1;
EXPLAIN SELECT * FROM siparis WHERE tutar < 400;
```
```
 Index Scan using ix_tutar on siparis  (cost=0.42..15303.57 rows=402623 width=18)
```
```
rpc=1.1 planner süresi         : 150.078  146.457  145.985   → 146.0–150.1 ms
```

**Düzeltme durumu 3.3 kat KÖTÜLEŞTİRDİ.** Özet:

| Yapılandırma | Planner seçimi | Bant | Karşılaştırma |
|---|---|---|---|
| `rpc=4` (varsayılan) | `Seq Scan` | 62.8–66.2 ms | başlangıç |
| `rpc=4` + `enable_seqscan=off` | `Bitmap Heap Scan` | **43.6–47.1 ms** | **en iyi** |
| `rpc=1.1` ("SSD ayarı") | `Index Scan` | 146.0–150.1 ms | **3.3× kötü** |

**Plan Yorumu — üç katmanlı ders:**

1. **Tahmin doğruluğu plan kalitesini garanti etmez.** [M04b](M04b_planner_secimi.md)'nin tezi gerekli ama yeterli değil. `rows=` ile `actual rows=` uyuşuyorsa sorun (b) kategorisindedir.
2. **Maliyet modelinde bu sorguda üç yollu bir karar var** (`Seq` / `Bitmap` / `Index`) ve tek parametreyi çevirmek kararı **iki adım** kaydırdı: optimal olan `Bitmap`'i atlayıp `Index Scan`'e geçti. Çünkü %40 seçicilikte `Index Scan` 400 000 rastgele heap erişimi yapıyor; `Bitmap` ise TID'leri önce sıralıyor ([M10a](M10a_btree_secim_stratejisi.md) §3.3).
3. **Dolayısıyla "SSD'de `random_page_cost`'u düşür" tavsiyesi tek başına tehlikelidir.** [M04b](M04b_planner_secimi.md) Örnek 10 bu parametrenin planı değiştirdiğini gösterdi; [M10a](M10a_btree_secim_stratejisi.md) §9.2 eşiği kaydırdığını ölçtü; burada eksik parça tamamlanıyor: **kaymanın yönü daha iyi plana doğru olmak zorunda değil.**

**Peki doğru müdahale ne?** Bu sorgu için: hiçbiri. %40 satır getiren bir sorgu zaten pahalıdır; doğru hamle sorguyu değiştirmek (daha seçici filtre, sayfalama) ya da bu erişim desenini kabul etmektir. `enable_seqscan=off`'u üretime koymak [M04b](M04b_planner_secimi.md) Tuzak 1'e düşmektir — Örnek 5'te aynı bayrağın başka bir sorguda 2.2× zarar verdiğini ölçtük. Planner parametreleri yalnız sunucu geneli değildir — `SET` (oturum), `SET LOCAL` (tek işlem), `ALTER ROLE/DATABASE ... SET`, `CREATE FUNCTION ... SET` (yalnız o fonksiyon) ve `random_page_cost`/`seq_page_cost` için `ALTER TABLESPACE ... SET` ile **daraltılabilir**. Ama dar kapsam sorunu çözmez: bayrakla plan zorlamak, veri değiştiğinde yanlış kalacak bir kararı koda gömmektir.

#### Örnek 7: `EXPLAIN`'in en çok kullanılan sekiz seçeneği

**`SETTINGS` — hangi ayarlar varsayılandan sapmış:**
```sql
SET random_page_cost = 1.1;
EXPLAIN (SETTINGS) SELECT count(*) FROM siparis WHERE tutar < 100;
```
```
 Aggregate  (cost=2348.12..2348.13 rows=1 width=8)
   ->  Index Only Scan using ix_tutar on siparis  (cost=0.42..2096.87 rows=100500 width=0)
         Index Cond: (tutar < '100'::numeric)
 Settings: search_path = 'test_m11', jit = 'off', random_page_cost = '1.1'
```
Bir başkasının gönderdiği planı yorumlarken **ilk bakılacak satır budır**: ayarları senin ortamınla aynı mı?

> **Ortam notu:** Bu projede `search_path` veritabanı düzeyinde ayarlı olduğu için `Settings:` satırı **her zaman** çıkar — tamamen temiz bir oturumda bile `Settings: search_path = 'egitim, public'` görürsün. Yani "Settings satırı yok = hiçbir sapma yok" çıkarımı bu ortamda geçersizdir.

**`WAL` — yazma sorgusunun ürettiği kayıt hacmi:**
```sql
EXPLAIN (ANALYZE, WAL, TIMING OFF, SUMMARY OFF)
INSERT INTO bolge SELECT 100+g, 'x'||g FROM generate_series(1,1000) g;
```
```
 Insert on bolge  (cost=0.00..20.00 rows=0 width=0) (actual rows=0 loops=1)
   WAL: records=2002 fpi=2 bytes=130012
   ->  Function Scan on generate_series g  (cost=0.00..20.00 rows=1000 width=36) (actual rows=1000 loops=1)
```
1000 satır → **2002 WAL kaydı** (satır başına ~2: heap + index) ve 130 KB. `fpi=2` iki tam sayfa imajı (full page image) yazıldığını söyler — checkpoint sonrası ilk dokunuşta olur ve WAL hacmini şişirir. Replikasyon gecikmesi veya disk doluluğu teşhisinde tek doğrudan araç budur.

**`MEMORY` (PG17) — planner'ın kendi bellek tüketimi:**
```sql
EXPLAIN (MEMORY, COSTS OFF) SELECT * FROM siparis sp
 JOIN musteri m ON m.id=sp.musteri_id JOIN sehir s ON s.id=m.sehir_id JOIN bolge b ON b.id=s.bolge_id;
```
```
 ...
 Planning:
   Memory: used=113kB  allocated=128kB
```
Dört tablo için 113 kB. Bu sayı tablo sayısıyla hızla büyür (§Örnek 8'in arama uzayı) ve binlerce eşzamanlı bağlantıda planlama belleği gerçek bir kaynak olur.

**`SERIALIZE` (PG17) — sonucu istemciye yazma maliyeti:**
```sql
EXPLAIN (ANALYZE, SERIALIZE, TIMING OFF, COSTS OFF) SELECT * FROM sehir;
```
```
 Seq Scan on sehir (actual rows=1000 loops=1)
 Planning Time: 0.012 ms
 Serialization: output=27kB  format=text
 Execution Time: 0.136 ms
```
`EXPLAIN ANALYZE` normalde satırları istemciye **göndermez** — bu yüzden gerçek sorgudan hızlı görünebilir. `SERIALIZE` o eksik adımı ölçer. Geniş sonuç kümelerinde "EXPLAIN hızlı ama uygulama yavaş" şikâyetinin cevabı burada olur.

**`GENERIC_PLAN` (PG16) — parametreli sorgunun planı, çalıştırmadan:**
```sql
EXPLAIN (GENERIC_PLAN, COSTS OFF) SELECT * FROM siparis WHERE tutar < $1;
```
```
 Bitmap Heap Scan on siparis
   Recheck Cond: (tutar < $1)
   ->  Bitmap Index Scan on ix_tutar
         Index Cond: (tutar < $1)
```
Prepared statement / ORM sorgularını teşhis etmenin tek temiz yolu. Parametre değeri bilinmediği için planner ortalama seçicilik varsayar — bu yüzden generic plan, özel (custom) plandan farklı olabilir.

**`VERBOSE` — sütun listesi ve şema nitelemesi:**
```sql
EXPLAIN (VERBOSE, COSTS OFF) SELECT b.ad FROM bolge b WHERE b.id = 3;
```
```
 Seq Scan on test_m11.bolge b
   Output: ad
   Filter: (b.id = 3)
```
`Output:` satırı hangi sütunların taşındığını gösterir — `Index Only Scan` mümkün mü sorusunun ([M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5) doğrudan cevabı.

#### Örnek 8: `InitPlan` / `SubPlan` / `Memoize` — üç düğüm, üç `loops` deseni

**`InitPlan` — sorgudan bağımsız alt sorgu, BİR KEZ çalışır:**
```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM siparis WHERE tutar > (SELECT avg(tutar) FROM siparis);
```
```
 Finalize Aggregate (actual rows=1 loops=1)
   InitPlan 1
     ->  Finalize Aggregate (actual rows=1 loops=1)
           ->  Gather (actual rows=3 loops=1)
                 ->  Partial Aggregate (actual rows=1 loops=3)
                       ->  Parallel Seq Scan on siparis siparis_1 (actual rows=333333 loops=3)
   ->  Gather (actual rows=3 loops=1)
         ->  Partial Aggregate (actual rows=1 loops=3)
               ->  Parallel Index Only Scan using ix_tutar on siparis (actual rows=166667 loops=3)
                     Index Cond: (tutar > (InitPlan 1).col1)
                     Heap Fetches: 0
 Execution Time: 113.556 ms
```
`InitPlan 1` **`loops=1`** — bir kez hesaplanıp sonucu `(InitPlan 1).col1` olarak dış sorguda kullanılıyor. Korelasyon olmadığı için tekrar çalışmasına gerek yok. Dikkat: bu sorgu tabloyu **iki kez** okuyor (biri ortalama için, biri filtre için) — 113 ms'nin sebebi bu.

**`SubPlan` — korelasyonlu alt sorgu, SATIR BAŞINA çalışır:**
```sql
EXPLAIN (ANALYZE, COSTS OFF)
SELECT s.ad, (SELECT count(*) FROM musteri m WHERE m.sehir_id = s.id) AS musteri_sayisi
FROM sehir s WHERE s.id <= 20;
```
```
 Index Scan using sehir_pkey on sehir s (actual time=0.052..0.798 rows=20 loops=1)
   Index Cond: (id <= 20)
   SubPlan 1
     ->  Aggregate (actual time=0.039..0.039 rows=1 loops=20)
           ->  Index Only Scan using musteri_sehir_id_idx on musteri m (actual time=0.002..0.033 rows=200 loops=20)
                 Index Cond: (sehir_id = s.id)
 Execution Time: 1.408 ms
```
`loops=20` — dış sorgudaki 20 satırın her biri için bir kez. Toplam iş = `0.039 × 20`. Dış sorgu 20 yerine 200 000 satır döndürseydi bu düğüm 200 000 kez çalışırdı; korelasyonlu alt sorguların tehlikesi budur ([M06a](M06a_subquery_exists.md)'nın konusu, buradaki plan imzası `SubPlan` + yüksek `loops`).

> **Not:** `EXISTS` ile yazılmış korelasyonlu alt sorgular genellikle `SubPlan` **üretmez** — planner onları `Semi Join`'e düzleştirir. Bunu doğrulamak için `EXISTS` versiyonunu koşturdum ve `Nested Loop Semi Join` çıktı. `SubPlan` görmek için alt sorgunun düzleştirilemez olması gerekir; yukarıdaki gibi `SELECT` listesindeki skaler alt sorgu tipik örnektir.

**`Memoize` — aynı parametre tekrar gelirse önbellekten:**

Bu düğümü üretmek **iki denemede** başarısız oldum; üçü birlikte gerekiyor: (1) parametreli nested loop, (2) tekrarlayan parametre değerleri, (3) **iç tarafın yeterince pahalı** olması. İlk denemelerimde iç taraf 3 sayfalık `sehir` tablosuydu ve planner Memoize'i (haklı olarak) reddetti.

```sql
SET enable_hashjoin = off; SET enable_mergejoin = off; SET max_parallel_workers_per_gather = 0;
EXPLAIN (ANALYZE, COSTS OFF)
SELECT count(m.ad) FROM siparis sp JOIN musteri m ON m.id = (sp.musteri_id % 50) + 1 WHERE sp.tutar < 20;
```
```
 Aggregate (actual time=13.496..13.497 rows=1 loops=1)
   ->  Nested Loop (actual time=2.276..12.899 rows=20000 loops=1)
         ->  Bitmap Heap Scan on siparis sp (actual time=1.634..8.456 rows=20000 loops=1)
               ->  Bitmap Index Scan on ix_tutar (actual time=0.986..0.987 rows=20000 loops=1)
         ->  Memoize (actual time=0.000..0.000 rows=1 loops=20000)
               Hits: 19950  Misses: 50  Evictions: 0  Overflows: 0  Memory Usage: 6kB
               ->  Index Scan using musteri_pkey on musteri m (actual time=0.001..0.001 rows=1 loops=50)
 Execution Time: 13.588 ms
```
Memoize kapalı, aynı sorgu:
```
         ->  Index Scan using musteri_pkey on musteri m (actual time=0.001..0.001 rows=1 loops=20000)
 Execution Time: 20.885 ms
```

**Plan Yorumu — `loops` farkı kanıtın kendisi:** Memoize düğümü **20 000** kez çağrıldı ama altındaki `Index Scan` yalnız **50** kez çalıştı. `Hits: 19950  Misses: 50` → %99.75 önbellek isabeti; 50 farklı parametre değeri var (`% 50`), her biri bir kez aranıp sonrası önbellekten geldi.

Süre (3 koşum):
```
Memoize AÇIK  : 16.353  13.155  13.552    → 13.2–16.4 ms
Memoize KAPALI: 23.970  22.898  23.351    → 22.9–24.0 ms
```
**~1.6×**, bantlar kesişmiyor. `Evictions: 0  Overflows: 0` da önemlidir: önbellek `work_mem`'e sığmış. Sığmazsa `Evictions` artar ve kazanç erir.

#### Örnek 9: Join sırası arama uzayı — kombinatoryal patlama ve `geqo`

[M04b](M04b_planner_secimi.md) planner'ın hangi **algoritmayı** seçtiğini işledi. Hangi **sırayla** birleştirdiği ayrı bir problemdir ve arama uzayı tablo sayısıyla faktöriyel büyür.

**`join_collapse_limit` yazım sırasını serbest bırakır ya da zorlar:**
```sql
-- limit=8 (varsayılan): planner sırayı SEÇER
->  Hash Join
      Hash Cond: (s.bolge_id = b.id)      ← en üstte bolge join'i

-- limit=1: YAZIM sırası zorlanır
->  Parallel Hash Join
      Hash Cond: (m.id = sp.musteri_id)   ← en üstte siparis join'i
```
Aynı sorgu, farklı plan. `join_collapse_limit=1` bir teşhis aracıdır: "planner sırayı mı yanlış seçiyor?" sorusunu yazım sırasını zorlayıp cevaplarsın.

**Planlama süresinin patlaması** — `bolge` tablosunun *n* kopyasını join'leyen sorgu:

| Tablo | Planlama (`geqo` açık) | `geqo=off` (tüketici arama) |
|---|---|---|
| 2 | 0.350 ms | 0.390 ms |
| 4 | 0.545 ms | 0.547 ms |
| 6 | 1.865 ms | 2.030 ms |
| 8 | 12.173 ms | 11.739 ms |
| 10 | 122.586 ms | 92.379 ms |
| **12** | **38.827 ms** | **1064.945 ms** |
| **14** | **51.787 ms** | **13388.327 ms** |

**Plan Yorumu:**
- 10 tabloya kadar iki sütun benzer: `geqo_threshold=12` olduğu için `geqo` devrede değil, ikisi de tüketici arama yapıyor. Ve maliyet patlıyor: 2→10 tablo, 0.35→122.6 ms (**350×**).
- **12'de `geqo` devreye giriyor** ve planlama süresi 1065 ms yerine **38.8 ms**'ye düşüyor.
- 14'te fark **258×** (51.8 vs 13 388 ms). Tüketici arama 13 saniye planlama demek — sorgu 10 ms sürse bile.

**`geqo` belirlenimsiz mi? FOLKLOR: evet. ÖLÇÜM: hayır.**
```
14 tablolu sorgunun planı 5 kez, geqo AÇIK:
  koşum 1: plan_hash=4387dd173b8b  cost=16.52..16.53
  koşum 2: plan_hash=4387dd173b8b  cost=16.52..16.53
  koşum 3: plan_hash=4387dd173b8b  cost=16.52..16.53
  koşum 4: plan_hash=4387dd173b8b  cost=16.52..16.53
  koşum 5: plan_hash=4387dd173b8b  cost=16.52..16.53
```
Beş koşum, **aynı plan**. Sebep `geqo_seed`:
```sql
SHOW geqo_seed;   -- 0
```
```
 seed=0    -> plan_hash=4387dd173b8b  cost=16.52..16.53
 seed=0.3  -> plan_hash=c92643197f56  cost=16.52..16.53
 seed=0.7  -> plan_hash=abf684448839  cost=16.52..16.53
 seed=0.95 -> plan_hash=5d2909493cc7  cost=16.52..16.53
```

**Yorum:** `geqo` gerçekten rastgele arama yapar — seed değişince plan **şekli** değişiyor (4 farklı hash). Ama seed varsayılan olarak **sabit (0)** olduğu için aynı sorgu aynı planı verir. "Genetik optimizer planları öngörülemez yapar" ifadesi bu yapılandırmada **yanlıştır**.

> **Ölçümün sınırı — dürüst not:** Dört planın da maliyeti aynı (`16.52..16.53`), `geqo=off` dahil. Yani bu sorguda `geqo` tüketici aramayla **eşit kalitede** plan buldu. Ama tezgahım 14 kopya × 7 satırlık bir tablo — **dejenere** bir örnek (tüm join'ler simetrik, tüm maliyetler eşit). Buradan "`geqo` eşit kalitede plan bulur" **genellenemez**; gerçek bir kalite karşılaştırması asimetrik boyutlarda tablolar gerektirir. Ölçtüğüm ve iddia ettiğim şey yalnızca **planlama süresi** kazancıdır.

#### Örnek 10: `auto_explain` — üretimde planı yakalamak

`EXPLAIN`'i elle çalıştırmak için sorguyu **biliyor** olman gerekir. Üretimde sorun genellikle bilmediğin bir sorgudur. `auto_explain` eşiği aşan her sorgunun planını log'a yazar ve **oturum içinde yüklenebilir** (restart gerekmez):

```sql
LOAD 'auto_explain';
SET auto_explain.log_min_duration = 20;   -- ms
SET auto_explain.log_analyze = on;
SET auto_explain.log_buffers = on;
SET client_min_messages = log;            -- log'u istemciye de göster
```

**Çıktı (Örnek 1'in sorgusu koşturulunca):**
```
LOG:  duration: 45.301 ms  plan:
Query Text: SELECT b.ad, s.ad, count(*), sum(sp.tutar) FROM siparis sp
JOIN musteri m ON m.id=sp.musteri_id JOIN sehir s ON s.id=m.sehir_id JOIN bolge b ON b.id=s.bolge_id
WHERE sp.tarih >= '2025-01-01' AND m.aktif GROUP BY b.ad, s.ad ORDER BY 4 DESC LIMIT 5;
Limit  (cost=18411.84..18411.85 rows=5 width=57) (actual time=44.500..45.287 rows=5 loops=1)
  Buffers: shared hit=7930
  ->  Sort  (cost=18411.84..18429.34 rows=7000 width=57) (actual time=44.499..45.284 rows=5 loops=1)
        Sort Key: (sum(sp.tutar)) DESC
        Sort Method: top-N heapsort  Memory: 25kB
        ->  Finalize HashAggregate  (cost=18208.07..18295.57 rows=7000 width=57) (actual time=44.127..45.080 rows=999 loops=1)
              Group Key: b.ad, s.ad
              Batches: 1  Memory Usage: 977kB
```

`Query Text` + tam plan + `Buffers` — teşhis için gereken her şey.

> [!info]- Deney günlüğü (açmak için tıkla)
> **Eşik ayarının canlı dersi.** İlk denememde `log_min_duration = 50` koydum ve sorgu **loglanmadı**. Panik yapmadan süreyi ölçtüm: `Execution Time: 10.706 ms`. Aynı sorgu bir önceki (soğuk önbellekli) koşumda 81.7 ms sürmüştü. Yani `auto_explain` **doğru** davranmış; eşik yüksekti. Üretimde bu, ısınmış sistemde sorunun görünmez olması demektir — eşiği belirlerken **soğuk ve sıcak** süreleri ayrı düşün.

**Üretim kalıbı** (`postgresql.conf`):
```
shared_preload_libraries = 'auto_explain'
auto_explain.log_min_duration = '250ms'
auto_explain.log_analyze = on
auto_explain.log_buffers = on
auto_explain.log_nested_statements = on   # fonksiyon içindeki sorgular da
auto_explain.log_format = json            # log toplama araçları için
```
`log_analyze = on` **her** sorguya ölçüm yükü bindirir (`TIMING` maliyeti). Yüksek trafikte `auto_explain.log_timing = off` ile yükü azaltıp yalnız satır sayılarını almak tercih edilir.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

Örnek 1'in planını kendi ortamında üret ve **exclusive süre tablosunu kendin çıkar**:

```bash
psql -d sql_egitim -c "SET jit=off; EXPLAIN (ANALYZE, BUFFERS)
SELECT b.ad, s.ad, count(*), sum(sp.tutar) FROM test_m11.siparis sp
JOIN test_m11.musteri m ON m.id=sp.musteri_id
JOIN test_m11.sehir s ON s.id=m.sehir_id
JOIN test_m11.bolge b ON b.id=s.bolge_id
WHERE sp.tarih >= '2025-01-01' AND m.aktif
GROUP BY b.ad, s.ad ORDER BY 4 DESC LIMIT 10;"
```

**Gözlemle ve yaz:**
1. Her düğüm için `son satır süresi − en yavaş çocuğun son satır süresi` hesapla. En pahalı **üç** düğüm hangileri?
2. `Buffers: read=` değeri hangi düğümde artmayı bırakıyor? Bu ne anlama geliyor?
3. `ilk ≈ son` olan düğümleri işaretle — kaç tane bloke edici düğüm var?
4. `Planning Time` / `Execution Time` oranı kaç? (Örnek 9'daki 14 tablolu sorguda bu oran ne olurdu?)

#### SV2 — Modifiye Et & Hipotez Kur

**Hipotez kur, sonra koştur.** `Memoize` düğümünü kendin üretmeye çalış. §5 Örnek 8'de bunun **üç koşul** gerektirdiğini gördün. Şu üç varyantı yaz ve hangisinde Memoize çıkacağını **önceden** tahmin et:

```sql
SET enable_hashjoin=off; SET enable_mergejoin=off; SET max_parallel_workers_per_gather=0;
-- (1) iç taraf küçük tablo, 50 tekrarlayan parametre
SELECT count(*) FROM test_m11.siparis sp JOIN test_m11.sehir s ON s.id=(sp.musteri_id % 50)+1 WHERE sp.tutar<20;
-- (2) iç taraf büyük tablo, 50 tekrarlayan parametre
SELECT count(m.ad) FROM test_m11.siparis sp JOIN test_m11.musteri m ON m.id=(sp.musteri_id % 50)+1 WHERE sp.tutar<20;
-- (3) iç taraf büyük tablo, TEKRARSIZ parametre
SELECT count(m.ad) FROM test_m11.siparis sp JOIN test_m11.musteri m ON m.id=sp.musteri_id WHERE sp.tutar<20;
```

Koştur ve `Hits`/`Misses` satırlarını karşılaştır. **(3)'te Memoize çıktıysa** `Hits` değeri ne olur ve bu bir kazanç mıdır?

#### SV3 — Sıfırdan Yaz

**Gereksinim:** §5 Örnek 3'teki 7× grup tahmini hatasını **başka bir yolla** düzelt. Örnek 4'te sorguyu yeniden yazdım; sen farklı bir yol dene.

**Kısıtlar:**
1. `GROUP BY b.ad, s.ad` ifadesini **koru** (çıktı sütunları aynı kalsın).
2. `enable_*` bayrağı kullanmak yasak.
3. En az **üç** farklı yaklaşım dene. Fikir: `sehir` ve `bolge`'yi birleştiren bir görünüm/materialized view; `bolge_id`'yi `sehir`'e denormalize etmek ([M08](M08_normalizasyon.md)'in trade-off'u); `CREATE STATISTICS` — hangi tabloda, hangi sütunlarda?

**Doğrulama ölçütü:** Her yaklaşım için `Finalize HashAggregate` düğümünün `rows=` tahminini ve gerçek satırını tablo hâlinde ver. Tahmini 1000'e yaklaştıran yaklaşım hangisi? **Hiçbiri yaklaştırmıyorsa** bunu bir sonuç olarak yaz ve nedenini §3.4'e dayandır — negatif sonuç da sonuçtur.

#### SV4 — Üretim Senaryosu (ZORUNLU)

Bu modülün geçme koşulu. §11'deki mini projeyi **kendin yap** (§11'i okumadan başla), sonra karşılaştır.

**Senaryo:** Sana yalnız şu bilgi veriliyor: *"Şu sorgu üretimde yavaş."*

```sql
SELECT s.ad AS sehir, count(*) AS siparis, sum(sp.tutar) AS ciro
FROM test_m11.siparis sp
JOIN test_m11.musteri m ON m.id = sp.musteri_id
JOIN test_m11.sehir   s ON s.id = m.sehir_id
WHERE sp.tutar > 900
GROUP BY s.ad
ORDER BY ciro DESC;
```

**Teslim:**
1. **Ölç:** `EXPLAIN (ANALYZE, BUFFERS)` al. En pahalı üç düğümü exclusive süreyle belirle.
2. **Sınıflandır:** Sorun §3.4'ün hangi kategorisinde — (a) tahmin, (b) maliyet modeli, (c) yeniden yazım? **Kararını kanıtla:** her düğümün `rows=` / `actual rows=` oranını tablo hâlinde ver.
3. **Müdahale et:** Kategoriye uygun düzeltmeyi uygula. (a) ise `ANALYZE`/`CREATE STATISTICS`; (b) ise alternatifi `enable_*` ile **ölçüp** (üretime koymadan) maliyet modelinin yanıldığını kanıtla; (c) ise sorguyu yeniden yaz.
4. **Doğrula:** Öncesi/sonrası, **en az 3 koşum** ve bant. Bantlar kesişiyorsa kazanç **iddia etme**.
5. **Savun:** Index eklemeyi düşündün mü? Eklediysen [M10a](M10a_btree_secim_stratejisi.md)'nın hangi kuralına dayanarak? Eklemediysen neden?
6. **Covering index dene:** `musteri` yalnız `id` ve `sehir_id` için okunuyor. [M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5'in kalıbını uygula. Planner index'i **kullanıyor mu?** Kullanmıyorsa `enable_seqscan=off` ile zorlayıp ölç — cost model ile gerçek uyuşuyor mu?
7. **`auto_explain` eşiği seç:** Ölçtüğün banda göre bir eşik belirle ve seçimini gerekçelendir. Soğuk koşum süresini de hesaba kat.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — `loops` çarpanını atlamak

```
->  Index Scan on musteri (actual time=0.001..0.001 rows=1 loops=20000)
```
"0.001 ms, ihmal edilebilir" ❌ — toplam **20 ms**. `loops>1` olan her düğümde değerler **loop başınadır** (§3.2).
**Kanıt:** §5 Örnek 8 — Memoize'siz bu düğüm sorgunun süresini 13.6→20.9 ms'ye çıkardı.

#### T2 — Kök düğümün süresini onun *kendi* maliyeti sanmak

`Limit (actual time=55.837..56.632)` → "Limit 56 ms sürüyor" ❌. Süre **inclusive**'dir; `Limit`'in kendi payı **0.003 ms**'dir (§5 Örnek 1'in exclusive tablosu).
**Doğrusu:** çocuğun süresini çıkar.

#### T3 — Tahmin doğruysa planın da doğru olduğunu varsaymak

**Kanıt:** §5 Örnek 6 — tahmin %0.7 hatalı, plan **1.4× yavaş**. [M04b](M04b_planner_secimi.md)'nin teşhis ağacı gerekli ama yeterli değil.
**Doğrusu:** sapma yoksa (b) veya (c) kategorisine geç (§3.4).

#### T4 — `random_page_cost`'u ölçmeden "SSD ayarı" diye düşürmek [PostgreSQL]

**Kanıt:** §5 Örnek 6 — `4 → 1.1` planı `Seq Scan`'den optimal `Bitmap`'i **atlayıp** `Index Scan`'e taşıdı: 62.8–66.2 ms → **146–150 ms (3.3× kötü)**.
**Doğrusu:** parametreyi en dar kapsamda değiştir (`SET LOCAL`, fonksiyon/rol düzeyi, tablespace) ve değiştirmeden önce o kapsamdaki temsili sorgu kümesiyle ölç. [M04b](M04b_planner_secimi.md) Tuzak 5'in ölçülmüş devamı.

#### T5 — `EXPLAIN ANALYZE`'ı yazma sorgusunda çıplak çalıştırmak

`EXPLAIN ANALYZE DELETE ...` **gerçekten siler**.
**Doğrusu:** `BEGIN; EXPLAIN (ANALYZE) ...; ROLLBACK;`
**Bu modülde yaşandı:** `WAL` seçeneğini göstermek için koşturduğum `INSERT` tezgaha 1000 satır ekledi; sonraki ölçümleri kirletmemesi için silindi ve `ANALYZE` tekrar çalıştırıldı.

#### T6 — `EXPLAIN ANALYZE` süresini uygulamanın gördüğü süre sanmak

`EXPLAIN ANALYZE` satırları istemciye **göndermez**.
**Kanıt:** §5 Örnek 7 — `SERIALIZE` 1000 satır için `output=27kB` ek iş gösterdi. Geniş sonuç kümelerinde fark büyür.

#### T7 — `Settings:` satırı yok diye "hiçbir ayar sapmamış" demek

**Kanıt:** §5 Örnek 7 ortam notu — bu projede `search_path` veritabanı düzeyinde ayarlı olduğu için `Settings:` **her zaman** çıkar. Tersi de mümkündür: `SETTINGS` yalnız **planner'a ilgili** GUC'ları listeler, hepsini değil.

#### T8 — `geqo`'nun planları öngörülemez yaptığını sanmak [PostgreSQL]

**Kanıt:** §5 Örnek 9 — 14 tablolu sorgu, 5 koşum, **aynı plan**. `geqo_seed=0` sabittir. Seed değişirse plan değişir; ama seed'i kimse değiştirmiyorsa `geqo` belirlenimcidir.

#### T9 — Çok tablolu sorguda planlama maliyetini yok saymak

**Kanıt:** §5 Örnek 9 — 10 tabloda planlama **122.6 ms**; `geqo=off` ile 14 tabloda **13.4 saniye**. Sorgu 10 ms sürse bile.
**Doğrusu:** çok tablolu raporlarda `Planning Time`'ı da oku; gerekiyorsa sorguyu böl veya `join_collapse_limit` ile arama uzayını daralt.

#### T10 — Tek koşumla çarpan iddia etmek

**Bu modülde bir iddiayı tersine çevirdi.** §5 Örnek 4: tek koşum "kusursuz tahmin en yavaş planı üretti" diyordu; 4 koşum tam tersini gösterdi (38.0–39.7 vs 45.2–47.1 ms).
**Kural ([M09](M09_veri_butunlugu.md) §9.4):** payın **ve** paydanın saçılmasını ölç; iki koşum kararlılığı kanıtlamaz.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 `EXPLAIN` yetki kontrolünü aşarak veri sızdırır [PostgreSQL]

`EXPLAIN` (ANALYZE'sız) sorguyu çalıştırmaz — ama planı üretmek için **istatistiklere** bakar ve onları çıktıya yansıtır. `SELECT` yetkisi olmayan bir tabloda `EXPLAIN` çalıştırmak reddedilir, ama yetkisi **olan** bir tablo üzerinden dolaylı bilgi akar:

```
Index Cond: (tc_no = '12345678901'::text)
Rows Removed by Filter: 167140
```

`Rows Removed by Filter` ve `rows=` değerleri, satırları görmesen bile **kaç satırın koşulu sağladığını** söyler. Bir satır bile döndürmeyen bir sorgu, `EXPLAIN ANALYZE` çıktısındaki `actual rows` ile "böyle bir kayıt var mı" sorusunu cevaplar. [M04b](M04b_planner_secimi.md) §8.1-8.2 bunu istatistik ve kardinalite ekseninde işledi; buradaki ek, `EXPLAIN`'in **kendi çıktısının** bir kanal olduğudur.

**Savunma:** Uygulama hata mesajlarında veya debug uçlarında `EXPLAIN` çıktısını **asla** son kullanıcıya göstermeyme. "Sorgu planını göster" özelliği yalnız yönetici rolüne verilmeli ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)).

#### 8.2 `VERBOSE` ve `GENERIC_PLAN` şema keşfi sağlar [PostgreSQL]

`EXPLAIN (VERBOSE)` şema-nitelenmiş tablo adlarını ve `Output:` sütun listelerini yazar. `GENERIC_PLAN` ise **parametre değeri olmadan** plan üretir — yani saldırgan geçerli bir parametre bilmeden sorgunun hangi index'leri kullandığını, hangi tabloları dolaştığını öğrenebilir. Injection keşif aşamasında ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)) bu bilgi hedef seçimini kolaylaştırır.

#### 8.3 `auto_explain` log'ları hassas veri içerir [PostgreSQL]

`auto_explain` `Query Text`'i **parametre değerleriyle birlikte** log'a yazar:
```
Query Text: SELECT ... WHERE tc_no = '12345678901' AND dogum_tarihi = '1985-03-12'
```
Ayrıca `Index Cond` satırları filtre değerlerini taşır. Sonuç: uygulama log'ları, veritabanı erişim denetiminden **muaf** bir kopya oluşturur. Log toplama sistemine erişen herkes bu veriyi görür.

**Savunma:** `auto_explain.log_parameter_max_length = 0` yalnız **bağlı parametre** (`$1` değerleri) loglamasını keser — sorgu metnine gömülü **literal**'ler (`WHERE tc_no = '123...'`) ve plandaki `Index Cond`/`Filter` değerleri yine loglanır. Bu yüzden uygulamada parametreli sorgu kullan ([M16a](M16a_sql_injection.md)) ve hassas tablolarda `auto_explain`'i oturum/rol düzeyinde kapat; log dosyalarını veritabanı verisiyle **aynı** gizlilik sınıfında sakla; log tutma süresini KVKK/GDPR saklama politikasına bağla. Bu, [M10b](M10b_ozel_index_tipleri.md) §8.1'deki "index metnin kopyasını tutar" gözleminin log tarafındaki karşılığıdır.

#### 8.4 `EXPLAIN ANALYZE` bir yazma primitifidir

§7 T5'in güvenlik okuması: `EXPLAIN ANALYZE` **çalıştırır**. Salt-okuma sandığı bir yetkiyle (`EXPLAIN` çalıştırma izni) bir kullanıcıya `EXPLAIN ANALYZE DELETE FROM ...` yazma imkânı vermek, yazma yetkisi vermekle **eşdeğerdir**. "Sadece plan görsün" diye tasarlanan bir yönetim arayüzü, `ANALYZE` seçeneğini filtrelemiyorsa yazma yetkisi dağıtıyor demektir.

---

### 9. PERFORMANS BOYUTU

**Tezgah uyarısı (proje kuralı):** Tüm ölçümler `SET jit = off` ile; tezgah shared buffer'a sığıyor (`shared_buffers=128 MB`). Süreler alt sınırdır; yapısal göstergeler (`loops`, `Buffers`, `Rows Removed by Filter`, `Hits/Misses`) süreden güvenilirdir.

#### 9.1 Planlama süresi her zaman ihmal edilebilir değildir

| Sorgu | `Planning Time` | `Execution Time` | Oran |
|---|---|---|---|
| 4 tablo (Örnek 1) | 2.279 ms | 56.951 ms | %4 |
| 10 tablo | 122.586 ms | <1 ms | **%12 000** |
| 14 tablo, `geqo=off` | 13 388 ms | <1 ms | **%1 300 000** |

**Yorum:** Küçük sorgularda planlama gürültüdür; çok tablolu sorgularda **baskın maliyet** olabilir. Prepared statement kullanmanın (planı bir kez üretip tekrar kullanmanın) asıl gerekçesi budur — ve `GENERIC_PLAN` (§5 Örnek 7) o planı incelemenin aracıdır.

#### 9.2 Üç kategorinin ölçülmüş özeti

§3.4'ün üç kategorisi, bu modülde ölçülen kazanç/kayıplarla:

| Kategori | Teşhis imzası | Bu modüldeki ölçüm | Müdahale |
|---|---|---|---|
| **(a) Tahmin** | `rows=` ≠ `actual rows=` | Örnek 3: tepede 7× (7000/999) | `ANALYZE`, `CREATE STATISTICS` — **ama tablolar arası çalışmaz** |
| **(b) Maliyet modeli** | tahmin doğru, plan yavaş | Örnek 6: %0.7 tahmin hatası, **1.4× yavaş** plan · §11: cost 1.53× ucuz dediği plan **1.25× yavaş** | cost parametreleri — **dikkatli**: "düzeltme" 3.3× kötüleştirdi |
| **(c) Yeniden yazım** | hiçbir plan iyi değil | Örnek 4: tahmin 7000→1000, süre **1.16× iyi** | sorguyu insan yeniden yazar |

#### 9.3 `Memoize` ve `geqo`: iki farklı "önbellek" kazancı

| Mekanizma | Ne önbelleğe alır | Ölçülen kazanç | Koşulu |
|---|---|---|---|
| `Memoize` | parametreli iç taramanın **sonucunu** | 22.9–24.0 → **13.2–16.4 ms** (~1.6×) | tekrarlayan parametre + pahalı iç taraf |
| `geqo` | — (arama uzayını **budar**) | 13 388 → **51.8 ms** planlama (258×) | ≥12 tablo |

İkisi de "aynı işi iki kez yapmama" fikrinin farklı katmanlarda uygulanmasıdır: `Memoize` yürütmede, `geqo` planlamada.

#### 9.4 Ölçüm yükünün kendisi

`EXPLAIN ANALYZE` düğüm başına zaman ölçer ve bu **ücretsiz değildir**. Yüksek `loops` değerli planlarda ölçüm yükü sonucu bozabilir:

- `TIMING OFF` — süre ölçümünü kapatır, satır sayıları kalır. `loops=20000` gibi planlarda tercih edilir.
- `auto_explain.log_timing = off` — üretimde aynı amaç.

Bu modülde `TIMING OFF` üç örnekte kullanıldı (Örnek 7'nin `WAL`/`SERIALIZE` ölçümleri, Örnek 8'in `InitPlan`'ı) — çünkü oralarda ilgilenilen şey süre değil, yapıydı.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Teşhis karar ağacı

Yavaş bir sorgu geldiğinde izlenecek sıra. Her adım bu modülde ölçülmüş bir dayanağa oturuyor:

```
1. EXPLAIN (ANALYZE, BUFFERS) al
   └─ loops çarpanını uygula, exclusive süreyi çıkar (§3.2, §3.3)
      → en pahalı 3 düğümü belirle

2. O düğümlerde rows= ile actual rows= karşılaştır
   ├─ SAPMA VAR  → (a) TAHMİN
   │              ANALYZE çalıştır; hâlâ sapıyorsa CREATE STATISTICS (M04b Örnek 7)
   │              tablolar arası mı? → CREATE STATISTICS ÇALIŞMAZ (§5 Örnek 3) → 4. adıma
   └─ SAPMA YOK  → 3. adıma

3. Alternatif planı enable_* ile ZORLA ve ÖLÇ (üretime koymadan)
   ├─ Alternatif daha hızlı → (b) MALİYET MODELİ
   │   cost parametrelerini gözden geçir — AMA en dar kapsamda (SET LOCAL / rol / tablespace), temsili
   │   sorgu kümesiyle ölç (§5 Örnek 6: "düzeltme" 3.3× kötüleştirdi)
   └─ Alternatif daha yavaş/eşit → planner haklı (§5 Örnek 5) → 4. adıma

4. (c) YENİDEN YAZIM
   Gruplamayı join'in altına indir, alt sorguyu düzleştir, seçici filtre ekle,
   sayfalamayı keyset'e çevir (M10a §10.3). Öncesi/sonrası 3+ koşum ölç.

5. Index düşün — ama SON adımda (M10a/M10b)
   Yeni index yazma maliyeti getirir; kazancı ölçülmeden eklenmez.
```

**Adım 3'ün üretim kuralı:** `enable_*` bir **ölçüm aleti**dir, bir çözüm değil. Zorlamayı üretim koduna koymak [M04b](M04b_planner_secimi.md) Tuzak 1'dir; §5 Örnek 5'te aynı bayrağın başka bir sorguyu 2.2× yavaşlattığını ölçtük.

#### 10.2 `pg_stat_statements` — hangi sorguyu inceleyeceğini bulmak [PostgreSQL]

`auto_explain` **yavaş** sorguları yakalar. Ama üretimdeki en büyük yük genellikle yavaş bir sorgu değil, **hızlı ama çok çağrılan** bir sorgudur: 2 ms × 500 000 çağrı = 1000 saniye. `auto_explain` bunu hiç görmez.

`pg_stat_statements` bu boşluğu doldurur:

```sql
SELECT queryid, calls, round(total_exec_time) AS toplam_ms,
       round(mean_exec_time, 2) AS ortalama_ms, rows,
       round(100.0 * total_exec_time / sum(total_exec_time) OVER (), 1) AS yuk_pct
FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 10;
```

**⚠️ Bu ortamda ölçülemedi ve iddia edilmiyor.** Extension kurulabiliyor ama görünüm çalışmıyor:

```sql
CREATE EXTENSION pg_stat_statements;   -- başarılı
SELECT count(*) FROM pg_stat_statements;
```
```
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

```sql
SHOW shared_preload_libraries;   -- (boş)
```

**Kurulum (sunucu yeniden başlatma gerektirir):**
```
# postgresql.conf
shared_preload_libraries = 'pg_stat_statements,auto_explain'
pg_stat_statements.max = 10000
pg_stat_statements.track = top
```
```bash
sudo systemctl restart postgresql   # Linux; Windows'ta: Hizmetler → postgresql-x64-17 → Yeniden başlat
psql -d sql_egitim -c "CREATE EXTENSION pg_stat_statements;"
```

Bu modül restart gerektirmeyen yolu (`auto_explain` + `LOAD`) ölçtü; `pg_stat_statements` bölümü **kurulum reçetesi** olarak verildi, ölçüm olarak değil. [M17](M17_performans_tuning.md) (Performans Tuning) bu aracı gerektirecek — o modülden önce kurulması önerilir.

**İki aracın iş bölümü:**

| Araç | Ne yakalar | Görmediği |
|---|---|---|
| `auto_explain` | eşiği aşan **tek** sorgunun **planı** | çok çağrılan hızlı sorgular |
| `pg_stat_statements` | **toplam** yük, çağrı sayısı, ortalama | plan (yalnız metin ve süre) |

Sıra: `pg_stat_statements` ile **hangi** sorgu olduğunu bul → `EXPLAIN`/`auto_explain` ile **neden** olduğunu bul.

#### 10.3 Plan regresyonu izleme [PostgreSQL]

Aynı sorgunun planı zamanla değişir: veri büyür, istatistikler yenilenir, sürüm yükseltilir. Sessizce kötüleşen bir plan en zor teşhis edilen üretim sorunudur.

**Kalıp — planı bir imza olarak sakla:**
```sql
-- CI/CD veya periyodik iş içinde
EXPLAIN (FORMAT JSON, COSTS OFF) <kritik sorgu>;
```
`COSTS OFF` ile maliyet sayıları çıkarılır (onlar istatistikle dalgalanır — [M04b](M04b_planner_secimi.md) Örnek 10'un ~%3 kayması), geriye **plan şekli** kalır. Bu JSON'un hash'i değiştiğinde plan değişmiş demektir → incele.

Bu modülde aynı teknik `geqo` belirlenimciliğini test etmek için kullanıldı (§5 Örnek 9: `plan_hash=4387dd173b8b` beş koşumda sabit).

**Sürüm yükseltmesi öncesi:** kritik sorguların plan imzalarını eski sürümde topla, yeni sürümde karşılaştır. `pg_upgrade` sonrası **`ANALYZE` çalıştırmak zorunludur** (istatistikler taşınmaz) — yoksa ilk sorgular [M04b](M04b_planner_secimi.md) Örnek 11'in bayat istatistik durumuna düşer.

---

### 11. MİNİ PROJE

**Görev:** SV4'ün sorgusunu sıfırdan teşhis et. Aşağıdaki çözüm gerçek koşumla doğrulanmıştır.

```sql
SELECT s.ad AS sehir, count(*) AS siparis, sum(sp.tutar) AS ciro
FROM siparis sp JOIN musteri m ON m.id = sp.musteri_id JOIN sehir s ON s.id = m.sehir_id
WHERE sp.tutar > 900 GROUP BY s.ad ORDER BY ciro DESC;
```

#### Adım 1 — Ölç

```
 Sort  (cost=14623.79..14626.29 rows=1000 width=49) (actual time=89.784..92.083 rows=999 loops=1)
   Sort Key: (sum(sp.tutar)) DESC
   Sort Method: quicksort  Memory: 71kB
   Buffers: shared hit=8158 read=1
   ->  Finalize GroupAggregate  (cost=14436.46..14573.96 rows=1000 width=49) (actual time=88.585..91.785 rows=999 loops=1)
         Group Key: s.ad
         ->  Gather Merge  (cost=14436.46..14551.46 rows=1000 width=49) (actual time=88.575..91.121 rows=1998 loops=1)
               Workers Planned: 1
               Workers Launched: 1
               ->  Sort  (cost=13436.45..13438.95 rows=1000 width=49) (actual time=85.266..85.306 rows=999 loops=2)
                     Sort Key: s.ad
                     Sort Method: quicksort  Memory: 134kB
                     ->  Partial HashAggregate  (cost=13374.12..13386.62 rows=1000 width=49) (actual time=84.603..84.775 rows=999 loops=2)
                           Group Key: s.ad
                           Batches: 1  Memory Usage: 577kB
                           ->  Hash Join  (cost=9312.92..12941.78 rows=57645 width=15) (actual time=48.950..77.756 rows=49945 loops=2)
                                 Hash Cond: (m.sehir_id = s.id)
                                 ->  Parallel Hash Join  (cost=9282.42..12759.32 rows=57645 width=10) (actual time=48.569..72.525 rows=49995 loops=2)
                                       Hash Cond: (m.id = sp.musteri_id)
                                       ->  Parallel Seq Scan on musteri m  (cost=0.00..2648.47 rows=117647 width=8) (actual time=0.011..7.518 rows=100000 loops=2)
                                             Buffers: shared hit=1472
                                       ->  Parallel Hash  (cost=8768.09..8768.09 rows=41147 width=10) (actual time=47.913..47.914 rows=49995 loops=2)
                                             Buckets: 131072  Batches: 1  Memory Usage: 5760kB
                                             ->  Parallel Bitmap Heap Scan on siparis sp  (cost=1853.75..8768.09 rows=41147 width=10) (actual time=9.488..40.109 rows=49995 loops=2)
                                                   Recheck Cond: (tutar > '900'::numeric)
                                                   Heap Blocks: exact=3183
                                                   ->  Bitmap Index Scan on ix_tutar  (cost=0.00..1829.06 rows=98752 width=0) (actual time=10.079..10.079 rows=99990 loops=1)
                                                         Index Cond: (tutar > '900'::numeric)
                                 ->  Hash  (cost=18.00..18.00 rows=1000 width=13) (actual time=0.335..0.335 rows=1000 loops=2)
                                       ->  Seq Scan on sehir s  (cost=0.00..18.00 rows=1000 width=13) (actual time=0.012..0.099 rows=1000 loops=2)
 Planning Time: 3.651 ms
 Execution Time: 92.311 ms
```

**⚠️ İlk okuma tuzağı:** Bu tek koşum **92.311 ms** diyor. Ama 4 koşumluk bant **47.8–50.2 ms** çıktı — ilk koşum ısınmamış önbellekle ölçüyordu (§7 T10'un üçüncü kez tekrarı). Teşhise başlarken **bandı** al, tek koşumu değil.

**Exclusive süre — `loops` çarpanı uygulanmış (paralel düğümlerde `loops=2`):**

| Düğüm | Son satır | En yavaş çocuk | **Kendi payı** |
|---|---|---|---|
| `Parallel Bitmap Heap Scan (siparis)` | 40.109 | 10.079 | **30.030** ← 1. |
| `Parallel Hash Join` | 72.525 | 47.914 | **24.611** ← 2. |
| `Bitmap Index Scan (ix_tutar)` | 10.079 | — | **10.079** ← 3. |
| `Parallel Seq Scan (musteri)` | 7.518 | — | 7.518 |
| `Partial HashAggregate` | 84.775 | 77.756 | 7.019 |
| `Hash Join (sehir)` | 77.756 | 72.525 | 5.231 |
| `Sort` (worker) | 85.306 | 84.775 | 0.531 |
| `Sort` (final) | 92.083 | 91.785 | 0.298 |

İş **veriyi okumakta** (`Bitmap Heap Scan` + `Bitmap Index Scan` = 40 ms) ve **hash join'de** (24.6 ms). `Sort` ve agrega toplam 8 ms — oraya bakmak zaman kaybı.

#### Adım 2 — Sınıflandır: tahmin mi?

| Düğüm | Tahmin | Gerçek | Oran |
|---|---|---|---|
| `Bitmap Index Scan` | 98 752 | 99 990 | 0.99× |
| `Parallel Bitmap Heap Scan` | 41 147 | 49 995 | 0.82× |
| `Parallel Seq Scan (musteri)` | 117 647 | 100 000 | 1.18× |
| `Parallel Hash Join` | 57 645 | 49 995 | 1.15× |
| `Hash Join (sehir)` | 57 645 | 49 945 | 1.15× |
| `Partial HashAggregate` | 1 000 | 999 | 1.00× |
| `Sort` (final) | 1 000 | 999 | 1.00× |

En kötü sapma **1.18×**. Grup tahmini tam isabet — çünkü `GROUP BY s.ad` **tek tablodan** geliyor (§5 Örnek 3'ün tersi durumu: orada join'in ardındaki grup tahmini 7× şişmişti).

→ **(a) TAHMİN kategorisi ELENDİ.**

#### Adım 3 — Alternatifleri zorla ve ölç (3 koşum, üretime koymadan)

| Zorlama | Ortaya çıkan plan | Süreler (ms) | Bant |
|---|---|---|---|
| **yok (planner serbest)** | `Bitmap` + `Parallel Hash Join` | 50.785 / 49.742 / 48.326 | **48.3–50.8** |
| `enable_bitmapscan=off` | `Hash Join` + seq taramalar | 62.178 / 65.864 / 62.222 | 62.2–65.9 **kötü** |
| `enable_hashjoin=off` | `Nested Loop` + `Merge Join` | 96.706 / 79.123 / 77.755 | 77.8–96.7 **çok kötü** |
| `enable_hashagg=off` | `GroupAggregate` | 63.766 / 60.444 / 59.850 | 59.9–63.8 **kötü** |
| `max_parallel_workers_per_gather=0` | seri plan | 76.601 / 79.537 / 81.929 | 76.6–81.9 **kötü** |

Dört alternatifin dördü de daha yavaş. **Planner haklı görünüyor** — §5 Örnek 5'teki sonuç gibi.

#### Adım 4 — Ama bir adım daha: covering index

Adım 1'in dördüncü sırasındaki `Parallel Seq Scan on musteri` 200 000 satırın tamamını okuyor, oysa sorgu `musteri`'den yalnız `id` ve `sehir_id`'yi kullanıyor. [M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5'in covering index kalıbı:

```sql
CREATE INDEX ix_musteri_kapsayan ON musteri (id) INCLUDE (sehir_id);
ANALYZE musteri;
```

**Sonuç — planner index'i KULLANMADI:**
```
->  Parallel Seq Scan on musteri m  (cost=0.00..2648.47 rows=117647 width=8)
```

Ölçüm de bunu doğruluyor (3 koşum):
```
covering index kurulu : 48.779  47.902  48.039    → 47.9–48.8 ms
index düşürülmüş      : 47.329  47.188  49.136    → 47.2–49.1 ms
```
**Bantlar tamamen çakışıyor** → index kurmak ölçülebilir hiçbir şey değiştirmedi, çünkü kullanılmadı.

**Planner'ın gerekçesi maliyet:**
```
Parallel Seq Scan on musteri m                              (cost=0.00..2648.47
Parallel Index Only Scan using ix_musteri_kapsayan on ...   (cost=0.42..4043.75
```
Cost model'e göre `Seq Scan` **1.53 kat ucuz**. Peki gerçek?

#### Adım 5 — ★ Zorlayıp ölç: (b) MALİYET MODELİ hatası

```sql
SET enable_seqscan = off;   -- ÖLÇÜM ALETİ, çözüm değil
```
```
->  Parallel Index Only Scan using ix_musteri_kapsayan on musteri m  (cost=0.42..4043.75 rows=83333 width=8)
```

**4 koşum, her iki yol:**

| Plan | Cost model diyor | Süreler (ms) | Bant |
|---|---|---|---|
| `Parallel Seq Scan` (planner'ın seçimi) | **2648.47** (ucuz) | 50.245 / 48.391 / 49.359 / 47.846 | **47.8–50.2** |
| `Parallel Index Only Scan` (zorlanmış) | 4043.75 (pahalı) | 39.810 / 37.907 / 39.584 / 37.591 | **37.6–39.8** |

**Cost model 1.53× ucuz dediği planı seçti; gerçekte o plan 1.25× YAVAŞ.** Bantlar kesişmiyor.

→ **Kategori (b): MALİYET MODELİ hatası.** Tahminler doğru (Adım 2), planner'ın *hesabı* yanlış.

**Kök neden §5 Örnek 6 ile aynı:** `musteri` tablosu ve index'i tamamen shared buffer'da; cost model index okumasını `random_page_cost=4` ile fiyatlandırıyor ama gerçekte rastgele okuma yok — hepsi bellekte. Index-only scan heap'e hiç gitmediği için ([M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 5) gerçekte daha az iş yapıyor, ama model bunu göremiyor.

#### Adım 6 — Müdahale kararı ve savunma

**`enable_seqscan=off`'u üretime koymak YANLIŞ** ([M04b](M04b_planner_secimi.md) Tuzak 1; §5 Örnek 5'te aynı bayrak sınıfının başka sorguları 2.2× yavaşlattığı ölçüldü). `SET LOCAL` ile tek işleme daraltılabilir, ama bu planı veriden bağımsız olarak koda gömer — veri değişince yanlış kalır. Elde kalan üç seçenek:

| Seçenek | Bedeli | Değerlendirme |
|---|---|---|
| `random_page_cost`'u düşür | Kapsamı ne olursa olsun bu sorguda §5 Örnek 6'da **3.3× kötüleştirdi** | **Hayır** — ölçülmüş kazanç yok |
| Covering index'i **tut**, planner bir gün kullanır | Yazma maliyeti ([M10a](M10a_btree_secim_stratejisi.md) §9.4: ~2.6–4.5× `INSERT`), bugün kazanç **sıfır** | **Hayır** — ölçülmüş kazanç yok |
| Sorgunun gereksinimini sorgula | — | **Evet** |

**Asıl kazanç sorgudan gelir.** `tutar > 900` satırların ~%10'unu getiriyor ve [M10a](M10a_btree_secim_stratejisi.md) §3.2'nin kuralı gereği %10 satır ≈ tüm sayfalar (`Heap Blocks: exact=3183`, tablo 6400 sayfa, `loops=2` ile pratikte tamamı). Sorular:
- Rapor 999 şehrin **tamamını** mı istiyor, yoksa ilk 20 yeter mi? `LIMIT 20` final `Sort`'u `top-N heapsort`'a çevirir.
- Rapor günlük mü? O hâlde materialized view ([M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md)) bu 48 ms'yi sorgu anından **tamamen** kaldırır.

**Teşhisin dürüst çıktısı:** Bu sorguda **düzeltilebilir bir plan hatası var (kategori b) ama güvenli bir müdahalesi yok.** Bulguyu belgelemek, `random_page_cost`'u temsili bir sorgu kümesiyle ileride ölçmek üzere not etmek ([M17](M17_performans_tuning.md)), ve bu arada sorgunun iş gereksinimini daraltmak doğru davranıştır. "Bir şey bulduk ama şimdi dokunmuyoruz" meşru bir mühendislik sonucudur.

#### Adım 7 — `auto_explain` eşiği

```
LOAD 'auto_explain';
SET auto_explain.log_min_duration = 120;   -- ölçülen bandın (47.8-50.2) ~2.5 katı
```

**Gerekçe:** Eşiği bandın hemen üstüne (örneğin 55 ms) koymak cazip ama yanlış — §5 Örnek 10'da aynı sorgunun soğuk önbellekte **92.3 ms**, ısınmış hâlde **48 ms** sürdüğünü ölçtük. 55 ms eşiği her yeniden başlatmadan sonra alarm üretir. Bandın 2–3 katı (120 ms) normal dalgalanmayı geçer, gerçek bir regresyonu (örneğin planın `Nested Loop`'a düşmesi — Adım 3'te 77.8–96.7 ms) yakalar.

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M11](../cevaplar/M11_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1 — `loops` tuzağı.** Bir planda şu satır var:
```
->  Index Scan using ix on t (actual time=0.008..0.009 rows=1 loops=450000)
```
Bu düğüm sorgunun toplam süresinin ne kadarını açıklıyor? Sorgunun `Execution Time`'ı 5200 ms ise bu düğüm baş şüpheli mi? Hangi düğüm tipini (§5 Örnek 8) ekleyerek düzeltmeye çalışırsın?

**S2 — Kategori ayrımı.** İki sorgu geldi. (A)'da `rows=50` / `actual rows=48000`; (B)'de `rows=402623` / `actual rows=400000` ama plan yavaş. Her biri §3.4'ün hangi kategorisinde? Her biri için **ilk** yapacağın şeyi ve **yapmayacağın** şeyi yaz.

**S3 — Yanlış "düzeltme".** Bir ekip SSD'ye geçtikten sonra `random_page_cost = 1.0` yaptı. Bazı sorgular hızlandı, bazıları **çok** yavaşladı. Neden? Hangi plan geçişi olmuş olabilir (§5 Örnek 6)? Doğru yaklaşım ne olurdu?

**S4 — Eksik ölçüm.** Bir raporda "`EXPLAIN ANALYZE` 12 ms diyor ama uygulamada 800 ms sürüyor" deniyor. Üç olası neden ve her biri için hangi `EXPLAIN` seçeneğiyle/aracıyla teşhis edeceğini yaz.

**S5 — Planlama maliyeti.** 15 tablo join'leyen bir rapor sorgusu, çalıştırması 8 ms ama toplam yanıt 3 saniye. Nerede arayacaksın? İki farklı çözüm öner ve her birinin bedelini söyle.

**S6 — Motor taşıma [PostgreSQL] → [MySQL] / [SQLite].** PostgreSQL'de `EXPLAIN (ANALYZE, BUFFERS)` ile teşhis ettiğin bir sorguyu MySQL ve SQLite'ta incelemen gerekiyor. Her motorda hangi komutu kullanırsın, hangi bilgiyi **kaybedersin**, ve hangi bilgiyi PostgreSQL'de **elde edemediğin** hâlde orada bulursun (§4.5)?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| 50+ satırlık planı düğüm düğüm okuyup exclusive süre tablosu çıkarıyorum | ☐ Evet ☐ Hayır | |
| `loops` çarpanını uygulayıp toplam işi hesaplıyorum | ☐ Evet ☐ Hayır | |
| `actual time=ilk..son` çiftinden bloke edici düğümü tanıyorum | ☐ Evet ☐ Hayır | |
| `Buffers`'ın ağaçta nasıl biriktiğini okuyup fiziksel okumanın yerini buluyorum | ☐ Evet ☐ Hayır | |
| Tahmin hatasının yaprak/tepe farkını açıklıyorum | ☐ Evet ☐ Hayır | |
| Çapraz-tablo grup tahmini hatasını teşhis ediyorum ve `CREATE STATISTICS`'in sınırını biliyorum | ☐ Evet ☐ Hayır | |
| Kötü planı üç kategoriye ayırıyorum ve her birine farklı müdahale uyguluyorum | ☐ Evet ☐ Hayır | |
| Tahmin kusursuzken planın yanlış olabildiğini ölçümle gösterebiliyorum | ☐ Evet ☐ Hayır | |
| Sekiz `EXPLAIN` seçeneğini ne zaman kullanacağımı biliyorum | ☐ Evet ☐ Hayır | |
| `InitPlan`/`SubPlan`/`Memoize`'i `loops` desenlerinden ayırt ediyorum | ☐ Evet ☐ Hayır | |
| Join sırası arama uzayını ve `geqo`'nun rolünü açıklıyorum | ☐ Evet ☐ Hayır | |
| `auto_explain`'i kurup eşiğini gerekçelendirerek seçiyorum | ☐ Evet ☐ Hayır | |
| `enable_*`'ı çözüm değil **ölçüm aleti** olarak kullanıyorum | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım: ölç → sınıflandır → müdahale → 3+ koşum doğrula → savun | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M11 — QUERY PLANNER + EXPLAIN ANALYZE: GERÇEK PLAN OKUMA
──────────────────────────────────────────────────────────────
Temel Kavram     : Plan bir AĞAÇtır; veri yapraklardan köke akar.
                   Süre INCLUSIVE, rows/time loops BAŞINA.

Okuma disiplini  :
  1. loops çarpanını uygula        → toplam iş = değer × loops
  2. exclusive süre çıkar          → kendi = son − en yavaş çocuğun sonu
  3. ilk≈son ise BLOKE EDİCİ       → Sort/Hash; ilk<<son ise akış
  4. Buffers yukarı BİRİKİR        → read= nerede duruyorsa I/O orada
  5. rows= vs actual rows=         → sapma nerede DOĞUYOR

Kötü planın ÜÇ sebebi (müdahaleleri FARKLI):
  (a) TAHMİN          rows≠actual   → ANALYZE, CREATE STATISTICS  [M04b]
  (b) MALİYET MODELİ  tahmin doğru  → cost param — AMA DİKKATLİ
  (c) YENİDEN YAZIM   plan yok      → sorguyu İNSAN yazar

EXPLAIN seçenekleri:
  ANALYZE BUFFERS TIMING-OFF SETTINGS WAL VERBOSE
  MEMORY(17) SERIALIZE(17) GENERIC_PLAN(16) FORMAT-JSON

Düğüm imzaları   : InitPlan loops=1 (bir kez) · SubPlan loops=N (satır başına)
                   Memoize Hits/Misses (loops 20000 → iç tarama 50)

Altın Kural      : enable_* bir ÇÖZÜM değil, bir ÖLÇÜM ALETİdir.
                   Alternatifi zorla, ölç, sonra üretimden ÇIKAR.

Tuzak            : loops çarpanını atlamak · kök düğümü suçlamak ·
                   tahmin doğruysa plan doğru sanmak ·
                   random_page_cost'u ölçmeden düşürmek (3.3× KÖTÜ)

Ölçüm            : tahmin %0.7 hatalı, plan 1.4× YAVAŞ (Örnek 6)
                   "SSD ayarı" rpc=1.1 → 3.3× kötü (Bitmap'i atlayıp Index'e)
                   Memoize ~1.6× · geqo planlama 258× (13388→51.8 ms)
                   planlama 10 tabloda 122 ms, 14'te geqo'suz 13.4 SANİYE
                   geqo BELİRLENİMCİdir (geqo_seed=0) — folklor yanlış

Motor            : PG: BUFFERS/WAL/MEMORY/SERIALIZE/auto_explain
                   MySQL: EXPLAIN ANALYZE (loops var!) + optimizer_trace
                          (REDDEDİLEN alternatifler — PG'de YOK)
                   SQLite: maliyet YOK, süre YOK; ama VM BYTECODE (PG'de YOK)
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL — Using EXPLAIN:** https://www.postgresql.org/docs/17/using-explain.html *(§14.1; `EXPLAIN ANALYZE` semantiği, `loops`, ölçüm yükü)*
- **PostgreSQL — `EXPLAIN` komut referansı:** https://www.postgresql.org/docs/17/sql-explain.html *(PG 17'de 12 seçenek var: ANALYZE, VERBOSE, COSTS, SETTINGS, GENERIC_PLAN, BUFFERS, SERIALIZE, WAL, TIMING, SUMMARY, MEMORY, FORMAT; `MEMORY`/`SERIALIZE` PG17, `GENERIC_PLAN` PG16)*
- **PostgreSQL — Planner Method Configuration:** https://www.postgresql.org/docs/17/runtime-config-query.html *(`enable_*`, `join_collapse_limit`, `from_collapse_limit`, `geqo*` — §5 Örnek 9'un kaynağı)*
- **PostgreSQL — Genetic Query Optimizer:** https://www.postgresql.org/docs/17/geqo.html *(`geqo_seed` ve belirlenimcilik — §5 Örnek 9)*
- **PostgreSQL — `auto_explain`:** https://www.postgresql.org/docs/17/auto-explain.html
- **PostgreSQL — `pg_stat_statements`:** https://www.postgresql.org/docs/17/pgstatstatements.html *(`shared_preload_libraries` zorunluluğu — §10.2)*
- **PostgreSQL — Statistics Used by the Planner:** https://www.postgresql.org/docs/17/planner-stats.html *([M04b](M04b_planner_secimi.md)'nin temeli; buradaki ek: çok değişkenli istatistiklerin **tek ilişki** sınırı)*
- **PostgreSQL — Prepared Statements / generic vs custom plan:** https://www.postgresql.org/docs/17/sql-prepare.html *("Notes" bölümü — `GENERIC_PLAN`'ın bağlamı)*
- **MySQL — `EXPLAIN ANALYZE`:** https://dev.mysql.com/doc/refman/8.4/en/explain.html#explain-analyze
- **MySQL — Tracing the Optimizer:** https://dev.mysql.com/doc/dev/mysql-server/latest/PAGE_OPT_TRACE.html *(`optimizer_trace` — §4.4c)*
- **SQLite — EXPLAIN QUERY PLAN:** https://www.sqlite.org/eqp.html
- **SQLite — Virtual Machine Opcodes:** https://www.sqlite.org/opcode.html *(bytecode `EXPLAIN` — §4.3b)*

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M10a](M10a_btree_secim_stratejisi.md), [M10b](M10b_ozel_index_tipleri.md) ve bu modül birlikte bir teşhis takımı tamamladı: index'in ne zaman kazandığını ([M10a](M10a_btree_secim_stratejisi.md)), hangi tipin hangi operatöre hizmet ettiğini ([M10b](M10b_ozel_index_tipleri.md)), ve planı okuyup sorunun **hangi katmanda** olduğunu ([M11](M11_query_planner_explain.md)) biliyorsun. [M04b](M04b_planner_secimi.md)'nin "tahmini düzelt" tezi artık üç kategoriden biri olarak yerinde duruyor.

Ama bu modül boyunca sorguların hepsi **satırları grupladı**: `count(*)`, `sum(tutar)`, `GROUP BY sehir`. Grupladığın anda satırlar **kayboldu** — 100 085 sipariş 1000 satıra indi ve tek tek siparişleri bir daha göremedin.

Gerçek analitik raporlar ikisini birden ister: *"her siparişi listele, **yanında** o müşterinin toplam cirosunu da göster"*, *"her şehrin cirosunu ve **kendi bölgesi içindeki sırasını** yaz"*, *"her ürünün satışını ve **önceki ayla farkını** ver"*. `GROUP BY` bunu yapamaz — çünkü grupladığında satırı kaybeder.

**[M12](M12_window_functions.md) — Window Functions** bu boşluğu doldurur: `OVER`, `PARTITION BY`, frame belirtimleri. Satırları koruyarak hesap yapmanın yolu. Ve doğrudan buraya bağlanır — plan tarafında yeni bir düğümle tanışacaksın: `WindowAgg`. Onun `Sort` gerektirip gerektirmediği, `PARTITION BY` sütununun index'li olup olmamasına bağlı olacak; yani [M10a](M10a_btree_secim_stratejisi.md)'nın sıralama-kaçınma dersi (§5 Örnek 4, ~500×) orada tekrar karşına çıkacak. Bu modülde öğrendiğin exclusive süre okuması, `WindowAgg`'in maliyetini `Sort`'un maliyetinden ayırmak için gerekecek.

Sonrasında **[CMP-01](CMP01_window_functions_farklari.md)** (Window Functions farkları — PG vs MySQL) ve bu modülün doğal devamı olan **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)** (EXPLAIN planı farkları) geliyor. [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md) için gereken temel burada kuruldu: §4.5'in karşılaştırma tablosu o modülün iskeletidir.

Sıradaki: **[M12](M12_window_functions.md) — Window Functions (OVER, PARTITION BY, Frame Specs)**. Ön koşulu [M07](M07_cte.md) (CTE) ve bu modüldür.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)

### ➡️ Sıradaki Modüller
- [M17 — Performans Tuning](M17_performans_tuning.md)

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
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- [EXPLAIN ANALYZE](../kavramlar/EXPLAIN_ANALYZE.md)
- `EXPLAIN BUFFERS`
- `loops`
- `exclusive-süre`
- `inclusive-süre`
- `InitPlan`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
