---
id: M17
title: "Performans Tuning"
subtitle: "Döngü: Ölç → Darboğaz → Değiştir → Yeniden Ölç"
phase: "Faz-3 Uzmanlık"
difficulty: uzman
motors: [postgresql, sqlite, mysql]
tags:
  - performans
  - tuning
  - index-tasarımı
  - denormalizasyon
  - over-indexing
  - rls-maliyeti
prereqs: ["[[M11_query_planner_explain|M11]]", "[[M14_kilitler_deadlock|M14]]", "[[M16a_sql_injection|M16a]]", "[[M16b_yetkilendirme_rls|M16b]]"]
next: ["[[M19_operasyon|M19]]", "[[M18a_capstone_tasarim|M18a]]", "[[CMP01_window_functions_farklari|CMP-01]]"]
kavramlar: ["tuning-döngüsü", "darboğaz", "seçicilik", "covering-index", "over-indexing", "denormalizasyon", "RLS-maliyeti", "iki-taraflı-yargı"]
ozet: "ORDER BY+LIMIT ~650×, denorm okuma ~24×, covering index ~6.5×. 4 index INSERT'i ~11× yavaşlattı — over-indexing gerçek."
type: modül
---

# MODÜL [M17](M17_performans_tuning.md): Performans Tuning — Plan Okuma, Index Tasarımı, Denormalizasyon Trade-off
## Faz: Uzmanlık | Motor: PG (SQLite/MySQL karşılaştırma) | Süre: ~5 saat

---

### META
- **Bağımlılık:** [M11](M11_query_planner_explain.md) (plan okuma) + [M14](M14_kilitler_deadlock.md) (concurrency) + [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) (güvenlik katmanlarının maliyeti)
- **Sonraki:** [M19](M19_operasyon.md) (Operasyon) → [M18a](M18a_capstone_tasarim.md) (Capstone) · [CMP-01](CMP01_window_functions_farklari.md)/02/03
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m17.sql`. §5 B (Örnek 8–12) tablolarını `test_m17`'de kendisi kurar.
- **Anahtar kavramlar:** tuning metodolojisi (ölç → darboğaz → düzelt → **yeniden ölç**), `EXPLAIN (ANALYZE, BUFFERS)` darboğaz okuma, seçicilik ve index kararı, satır% ≠ sayfa%, `ORDER BY`+`LIMIT` index, denormalizasyon trade-off + trigger ile tutarlılık, index yazma cezası (over-indexing), RLS'in plan maliyeti, covering index / Index Only Scan, kullanılmayacak index yargısı, **teşhis iş akışı:** sargable yeniden yazım, genişletilmiş istatistik (`CREATE STATISTICS`), şişme ve `VACUUM`/`VACUUM FULL`, `work_mem` ve temel yapılandırma, bölümleme (budama, `DETACH`)

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)
Bu modülü tamamlayan öğrenci:
- **Hatırlar:** Tuning bir tahmin işi değil, ölçüm işidir; her değişiklik ölçülür, sonra yeniden ölçülür.
- **Anlar:** `EXPLAIN (ANALYZE, BUFFERS)` çıktısında darboğazın nasıl bulunduğunu (en pahalı düğüm, en çok buffer, satır tahmin hatası); index kazancının satırdan değil işten (sayfa/predicate) geldiğini.
- **Uygular:** Yavaş bir sorguyu ölçer, doğru index'i ekler, kazancı üçer koşumla doğrular; denormalizasyonu trigger ile tutarlı tutar.
- **Analiz eder:** Bir index'in kullanılıp kullanılmayacağını ve kazancının yazma cezasına değip değmeyeceğini seçicilikle tartar; RLS/view katmanlarının plan maliyetini okur.
- **Değerlendirir:** Read/write trade-off'unu ölçerek karara bağlar (denormalizasyon, over-indexing); "index eklersek hızlanır" refleksini ölçümle sınar.
- **Yeni durumda üretir:** Bir iş yükü için index/denormalizasyon/RLS stratejisini ölçüme dayalı tasarlar ve trade-off'larını gerekçelendirir.

---

### 2. NEDEN BU MODÜL VAR?
"Rapor sayfası 8 saniyede açılıyor, bir şeyler yap." Klasik tepki: bir yerlere index eklemek. Geliştirici beş sütuna index ekler; rapor 7.8 saniyede açılır (kayda değer değişiklik yok) ama artık her sipariş kaydı iki kat yavaş yazılıyor ve gece ETL işi zaman aşımına uğruyor. Çünkü darboğaz index'lenen sütunlarda değildi — `EXPLAIN` hiç okunmadı, ölçüm hiç yapılmadı, tahminle iş görüldü.

Performans tuning bir sezgi değil bir **döngüdür**: ölç → darboğazı bul → tek bir şeyi değiştir → yeniden ölç. Bu modül önceki modüllerin araçlarını ([M11](M11_query_planner_explain.md) plan okuma, [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md) index, [M04b](M04b_planner_secimi.md) maliyet modeli, [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) güvenlik katmanları) tek bir **karar disiplininde** birleştirir. Yeni hiçbir sözdizimi öğretmez; öğrettiği şey **yargı**dır: hangi index eklenir, hangisi eklenmez, ne zaman denormalize edilir, bir katmanın maliyeti nedir. Ölçüm olmadan tuning, karanlıkta index atmaktır.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

**Tuning döngüsü (bu modülün belkemiği):**
```
   ┌─────────────────────────────────────────────────┐
   │  1. ÖLÇ         EXPLAIN (ANALYZE, BUFFERS)        │
   │  2. DARBOĞAZ    en pahalı düğüm / en çok buffer   │
   │  3. TEK DEĞİŞİKLİK  bir index / bir ayar / şema   │
   │  4. YENİDEN ÖLÇ  aynı sorgu, üçer koşum, ayrık bant│
   └────────────────────┬────────────────────────────┘
                         └──▶ kazanç yoksa GERİ AL
```

**İmperatif tuning tuzağı:** "Yavaşsa index ekle." Bu, sonucu (yavaşlık) sebebe (darboğaz) bağlamadan müdahale etmektir. Index bir **araçtır**, çözüm değil; yanlış yere konursa hem işe yaramaz hem her yazmayı vergilendirir.

**İki temel gerçek (önceki modüllerden, burada karar aracı olur):**
1. **Kazanç satırdan değil işten gelir ([M10a](M10a_btree_secim_stratejisi.md)).** Bir index'in değeri döndürdüğü satır sayısında değil, motorun **dokunmaktan kurtulduğu** sayfa/predicate sayısındadır. %1 satır getiren bir filtre, satırlar tabana yayılmışsa tablonun %99'una dokunabilir — o zaman index sayfa okumayı azaltmaz.
2. **Her kazancın bir bedeli vardır.** Bir index okumayı hızlandırır ama **her** `INSERT`/`UPDATE`/`DELETE`'i yavaşlatır. Tuning tek bir sayıyı (okuma süresi) değil, **iş yükünün tamamını** optimize etmektir.

**Ölçüm disiplini (bu modülde pazarlıksız):**
- Süre iddiası **daima üçer koşum**, bantlar ayrık ([M12](M12_window_functions.md) kuralı — tek koşumla süre yazma).
- `enable_*` bayrağı kullanan her ölçümde `SET jit=off` ([M04a](M04a_join_mekanigi.md) §7 — bayraklar maliyeti şişirir, JIT'i tetikler, ~40ms sahte süre ekler).
- İki ölçümü karşılaştırırken sorgunun **birebir aynı** olduğunu doğrula ([M05](M05_aggregate_group_by.md) dersi).
- `test_perf` çoğunlukla shared buffer içindedir; ama tablonun ilk okunuşunda ve buffer'a sığmayan taramalarda `read>0` görülür (Örnek 1'de `read=6016`). Bu yüzden iki koşumu **aynı ısınma durumunda** karşılaştır (önce bir kez ısıt) ve `read` sayısını süreyle birlikte raporla. "Diske dökülme" (`Batches>1`) ise ayrı bir konudur: işletim sistemi önbelleği yüzünden gerçek diske dokunmayabilir, bu yüzden **yapısal** bir teşhistir ([M05](M05_aggregate_group_by.md) §9.3).
- Çarpan raporlamadan önce payın **ve** paydanın kendi saçılmasını ölç ([M09](M09_veri_butunlugu.md) dersi).

**Anahtar sezgi:** Tuning'de en tehlikeli cümle "sanırım şu yüzden yavaş"tır. `EXPLAIN` konuşur; sen tahmin etmezsin.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
`EXPLAIN` standart dışıdır; her motorun kendi biçimi vardır. Ortak fikir: sorgu planını (ve `ANALYZE` ile gerçek çalışmayı) göstermek. Index/denormalizasyon kararları motora özgüdür.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- `EXPLAIN (ANALYZE, BUFFERS)`: gerçek süre, satır, **buffer** (shared hit/read/dirtied). PG 17'de `BUFFERS`, `ANALYZE` ile birlikte **varsayılan değildir** — açıkça yaz. (PG 18'de `EXPLAIN ANALYZE` buffer sayılarını varsayılan olarak gösterir; sürüme güvenmek yerine her zaman yazmak taşınabilirdir.)
- Düğüm tipleri ([M11](M11_query_planner_explain.md)): Seq Scan, Index/Bitmap/Index Only Scan, Nested Loop/Hash/Merge Join, Sort, HashAggregate/GroupAggregate, Gather (paralel).
- Maliyet modeli ([M04b](M04b_planner_secimi.md)): `random_page_cost`, `work_mem`, `effective_cache_size` planı değiştirir.
- Index bakımı: `CREATE INDEX CONCURRENTLY` ([M10a](M10a_btree_secim_stratejisi.md)), `INCLUDE` (covering), `ANALYZE` (istatistik).
- **JIT** varsayılan açık; küçük/orta sorguda gürültü kaynağı — ölçümde `SET jit=off`.

#### 4.3 SQLite Davranışı [SQLite]
- `EXPLAIN QUERY PLAN` çok **kaba**dır: `SCAN`/`SEARCH`/`USE TEMP B-TREE` — maliyet, satır tahmini, süre **yok**. `ANALYZE` (`sqlite_stat1`) tahminleri iyileştirir.
- Tek index tipi B-tree ([M10b](M10b_ozel_index_tipleri.md)); tuning esas olarak doğru index + `ANALYZE` + sorgu yeniden yazımıdır.

#### 4.4 MySQL Davranışı [MySQL]
- `EXPLAIN ANALYZE` (8.0.18+) ağaç biçiminde gerçek süre/cost/rows verir: `Nested loop`, `Covering index scan`, `Single-row index lookup`.
- InnoDB clustered index (PK) mimarisi PG'nin heap+ctid'inden farklı tuning sonuçları doğurur ([M10a](M10a_btree_secim_stratejisi.md) MOTOR FARKI: secondary index'ten PK bedava).
- **Derin PG↔MySQL plan/index karşılaştırması [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'ün konusudur;** burada yalnız biçim farkı gösterilir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

> Tüm ölçümler `test_perf` şemasında (200K müşteri + 1M sipariş, shared buffer içinde). Süre iddiaları üçer koşum + `SET jit=off`. İzole DDL (denorm/RLS) `test_m17` şemasında. **Kurulum:** `psql -d sql_egitim -f seed/tezgah/m17.sql`, sonra oturumda `SET search_path = test_perf, test_m17, egitim, public;` (öneksiz tablolar oradan okunur).

#### Örnek 1 — Metodoloji: planı oku, darboğazı bul

"2025'te aktif müşterilerin şehir bazında toplam cirosu, ilk 5":

```sql
SET jit=off;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT m.sehir_id, sum(s.tutar) AS ciro
FROM musteri m JOIN siparis s ON s.musteri_id = m.id
WHERE m.aktif AND s.tarih >= '2025-01-01'
GROUP BY m.sehir_id ORDER BY ciro DESC LIMIT 5;
```

**Çıktı (kısaltılmış — kritik düğümler):**
```
 Limit (actual time=39.233..40.467 rows=5 loops=1)
   Buffers: shared hit=1879 read=6016
   ->  Sort (Sort Key: (sum(s.tutar)) DESC; top-N heapsort Memory: 25kB)
         ->  Finalize GroupAggregate (rows=1000)
               ->  Gather Merge (Workers Launched: 2)
                     ->  Partial HashAggregate (Batches: 1  Memory: 577kB)
                           ->  Parallel Hash Join (rows=23741 loops=3)
                                 Hash Cond: (s.musteri_id = m.id)
                                 ->  Parallel Seq Scan on siparis s (rows=166194 loops=3)
                                       Filter: (tarih >= '2025-01-01')
                                       Rows Removed by Filter: 167140
                                       Buffers: shared hit=384 read=6016
                                 ->  Parallel Hash -> Parallel Seq Scan on musteri m
                                       Filter: aktif  (Rows Removed: 57143)
 Execution Time: 40.567 ms
```

**Plan Yorumu:** Darboğaz nerede? En çok buffer okuyan düğüm: **`Parallel Seq Scan on siparis`** (6016 sayfa okudu). Ama filtre `tarih >= '2025-01-01'` satırların **~yarısını** geçiriyor (166194 kalıyor, 167140 atılıyor). %50 seçicilikte bir index bu taramayı hızlandırmaz ([M10a](M10a_btree_secim_stratejisi.md): yüksek seçicilikte Seq Scan doğru karar — Örnek 6'da ölçülecek). `Batches: 1` → hash diske dökülmüyor, `work_mem` yeterli. Sonuç: bu sorgu için "index ekle" yanlış müdahale olurdu. **Metodoloji ilk dersi:** planı oku, darboğazı gör, ama darboğazın index'lenebilir olup olmadığını da gör.

#### Örnek 2 — Seçici filtre: index kazanır, ama beklediğin sebepten değil

`tutar > 990` (~%1, 9990 satır). İndex yokken Seq Scan zorunlu; ekleyip ölçelim:

```sql
-- INDEX YOK, 3 koşum:  20.6 / 20.3 / 21.7 ms
CREATE INDEX idx_siparis_tutar ON siparis(tutar);
ANALYZE siparis;
-- INDEX VAR, 3 koşum (ısınmış):  5.98 / 6.18 / 6.10 ms
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT id, musteri_id, tutar FROM siparis WHERE tutar > 990;
```

**Çıktı (index var):**
```
 Bitmap Heap Scan on siparis (actual time=1.032..5.501 rows=9990 loops=1)
   Recheck Cond: (tutar > '990'::numeric)
   Heap Blocks: exact=6370
   Buffers: shared hit=6401
   ->  Bitmap Index Scan on idx_siparis_tutar (rows=9990)
         Index Cond: (tutar > '990'::numeric)
         Buffers: shared hit=31
 Execution Time: 5.749 ms
```

**Plan Yorumu:** Index ~3.4× kazandırdı (20.8 → 6.0 ms). Ama **kritik incelik:** `Heap Blocks: exact=6370` — tablo 6400 sayfa, index sayfaları **azaltmadı** (%1 satır tabana yayılmış → [M10a](M10a_btree_secim_stratejisi.md) "satır% ≠ sayfa%"). O halde kazanç nereden? Bitmap Index Scan `tutar > 990` karşılaştırmasını **index'te** yapıyor (31 buffer); Seq Scan aynı karşılaştırmayı 1M satırın hepsinde yapıyordu. Kazanç sayfa azaltmadan değil, **ucuz predicate değerlendirmesinden** (ve paralel overhead'in kalkmasından) geldi. Ölçüm, kazancın *sebebini* de düzeltir — "index sayfa okumayı azalttı" burada yanlış olurdu.

#### Örnek 3 — `ORDER BY` + `LIMIT`: index'in gerçekten parladığı yer

```sql
-- INDEX VAR (idx_siparis_tutar), 3 koşum:  0.064 / 0.059 / 0.064 ms
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT id, tutar FROM siparis ORDER BY tutar DESC LIMIT 10;
```

**Çıktı (index var / index kapalı):**
```
-- INDEX VAR:
 Limit (actual time=0.015..0.071 rows=10 loops=1)
   Buffers: shared hit=13
   ->  Index Scan Backward using idx_siparis_tutar on siparis (rows=10)
 Execution Time: 0.082 ms
-- INDEX KAPALI (enable_indexscan=off), 3 koşum:  42.1 / 42.0 / 41.9 ms
 Limit -> Gather Merge -> Sort (top-N heapsort) -> Parallel Seq Scan (rows=333333 loops=3)
   Buffers: shared hit=6514
 Execution Time: 50.838 ms
```

**Plan Yorumu:** İndex'li **0.06 ms** (13 buffer, Index Scan Backward 10 satırda durur); index'siz **~42 ms** (6514 buffer, 1M satırı sıralar). **~650× kazanç.** İşte index'in tartışmasız kazandığı desen: sıralı erişim + erken durma. İndex zaten `tutar` sırasında tuttuğu için motor ilk 10'u alıp durur — 1M satırı sıralamak yerine. [M10a](M10a_btree_secim_stratejisi.md)'nın "en büyük kazançlar filtreden değil ORDER BY+LIMIT'ten (~500×)" dersinin `test_perf` üzerinde doğrulanması. Örnek 2 (3.4×) ile 3 (650×) yan yana: **aynı index, farklı sorgu, iki ayrı kazanç düzeyi.**

#### Örnek 4 — Denormalizasyon trade-off + trigger ile tutarlılık ([M17](M17_performans_tuning.md)'nin sahibi) ★

"Her müşterinin toplam cirosu." Önce JOIN-agregat (baseline), sonra denormalize sütun:

```sql
-- JOIN-AGREGAT, 3 koşum:  320 / 324 / 326 ms
SELECT m.id, coalesce(sum(s.tutar),0) FROM musteri m
  LEFT JOIN siparis s ON s.musteri_id=m.id GROUP BY m.id;
-- DENORM: toplam_ciro sütunu tabloda tutulur (test_m17.musteri_d)
-- DENORM OKUMA, 3 koşum:  13.8 / 13.7 / 13.2 ms
SELECT id, toplam_ciro FROM musteri_d;
```

**Çıktı (JOIN-agregat planı):**
```
 GroupAggregate (actual time=0.077..381.608 rows=200000 loops=1)
   Buffers: shared hit=1001478 read=1962
   ->  Merge Left Join (rows=1000000)
         ->  Index Scan using musteri_pkey on musteri m (rows=200000)
         ->  Index Scan using siparis_musteri_id_idx on siparis s (rows=1000000)
 Execution Time: 386.585 ms
```

**Trigger maliyeti (10000 INSERT, `EXPLAIN ANALYZE` `Trigger` satırı):**
```
-- TRIGGER'LI:   Trigger trg_ciro: time=61.4/48.0/49.4  Execution: 77.6/63.7/64.6 ms
-- TRIGGER'SIZ:  Execution: 14.4/14.8/14.7 ms
-- TUTARLILIK:   denorm_toplam=515048048.37  ==  beklenen=515048048.37  (tutarsız müşteri: 0)
```

**Plan Yorumu:** Denormalizasyon maliyeti **taşır**, yok etmez: okuma ~24× hızlandı (322 → 13.5 ms) ama yazma ~4-5× yavaşladı (trigger 10000 INSERT'e ~48-61 ms ekliyor). Denorm sütunu doğru tutmanın yolu bir **`AFTER INSERT` trigger**'dır ([M15b](M15b_trigger_plpgsql.md) mekanizması); tutarlılık ölçüldü (denorm toplam = gerçek toplam, 0 tutarsız satır). Karar kuralı: okuma/yazma oranı okuma ağırlıklıysa (rapor, dashboard) denormalize et; yazma ağırlıklıysa JOIN'de kal. **Denormalizasyon bir tutarlılık borcudur** — trigger o borcu öder ([M08](M08_normalizasyon.md) "denorm = ölçülmüş istisna" dersinin mekanizma tarafı).

#### Örnek 5 — RLS'in plan maliyeti: politika sütununu indexle ([M16b](M16b_yetkilendirme_rls.md) borcu) ★

RLS bir `WHERE` ekler; o predicate index'lenebilir. `kiracili` (200K, 50 kiracı), `FORCE` RLS, superuser olmayan `m17_kiraci` rolü:

```sql
-- INDEXSIZ, 3 koşum:  15.1 / 15.4 / 15.2 ms  (Seq Scan, rows=4000)
CREATE INDEX idx_kiracili_k ON kiracili(kiraci); ANALYZE kiracili;
-- INDEXLI, 3 koşum:  2.06 / 1.79 / 1.72 ms
SET ROLE m17_kiraci; SET app.k='7';
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT id, ad FROM kiracili;
RESET ROLE; RESET app.k;   -- sonraki örnekler sahibi rolle çalışır
```

**Çıktı (indexli):**
```
 Bitmap Heap Scan on kiracili (actual time=0.244..1.652 rows=4000 loops=1)
   Recheck Cond: (kiraci = current_setting('app.k'::text, true))
   Heap Blocks: exact=1480
   Buffers: shared hit=1486
   ->  Bitmap Index Scan on idx_kiracili_k (rows=4000)
         Index Cond: (kiraci = current_setting('app.k'::text, true))
 Execution Time: 1.777 ms
```

**Plan Yorumu:** RLS ücretsiz değil — politika predicate'i (`kiraci = current_setting(...)`) her sorguya eklenir. İndexsiz Seq Scan ~15 ms; politika sütununu indexleyince predicate `Index Cond`'a itilir ve ~1.8 ms (~8.5×). [M16b](M16b_yetkilendirme_rls.md)'de "politika sütununu indexle" bir kuraldı; burada ölçüldü. **RLS'in maliyeti sıradan bir `WHERE`'in maliyetidir** — index'lenebilir, seçiciliğe bağlı. Çok kiracılı büyük tabloda kiracı sütununu indexlemek zorunludur; yoksa her kiracı sorgusu tam tarama yapar.

#### Örnek 6 — Kullanılmayacak index + over-indexing: iki taraflı yargı ★

**(a) Düşük seçicilikte index kazanmaz.** `tarih >= '2025-01-01'` (~%50), heap gerektiren sorgu:

```sql
CREATE INDEX idx_siparis_tarih ON siparis(tarih); ANALYZE siparis;
-- Planner bitmap SEÇTI ama kazanç var mı? 3'er koşum:
--   Bitmap (planner):    53.8 / 52.1 / 51.3 ms
--   Seq Scan (zorlanmış): 60.4 / 57.9 / 56.5 ms
```

**(b) Her index yazmayı vergilendirir.** 100000 INSERT, 0 vs 4 index (test_m17):

```sql
-- 0 INDEX, 3 koşum:  42.4 / 39.7 / 41.0 ms
-- 4 INDEX, 3 koşum:  481 / 440 / 471 ms
```

**Plan Yorumu:** (a) %50 seçicilikte index yalnız ~1.1× kazandırıyor (52 vs 57 ms, bantlar bitişik) — [M10a](M10a_btree_secim_stratejisi.md)'nın ~%38-40 devrilme eşiğinin üstünde, kazanç neredeyse yok. (b) Aynı anda, dört index INSERT'i ~11× yavaşlattı (41 → 464 ms). **İkisini birleştir:** %50'lik bir filtre için index eklemek ~1.1× okuma kazancı verir ama ~11× (index başına ~2.75×) yazma cezası getirir — write-ağırlıklı tabloda **net kayıp.** Tuning yargısının özü: index eklemeden önce hem kullanılacak mı (seçicilik, [M10a](M10a_btree_secim_stratejisi.md)) hem değecek mi (yazma cezası) sorularını **ölçerek** yanıtla. "Yavaşsa index ekle" bu iki soruyu atlar.

#### Örnek 7 — Covering index → Index Only Scan (heap'i tamamen atla)

```sql
CREATE INDEX idx_kapsayan ON siparis(tutar) INCLUDE (musteri_id);
ANALYZE siparis;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT musteri_id FROM siparis WHERE tutar > 990;
```

**Çıktı:**
```
 Index Only Scan using idx_kapsayan on siparis (actual time=0.037..0.709 rows=9990 loops=1)
   Index Cond: (tutar > '990'::numeric)
   Heap Fetches: 1
   Buffers: shared hit=5 read=38
 Execution Time: 0.927 ms
```

**Plan Yorumu:** Örnek 2'de `tutar > 990` sorgusu Bitmap Heap Scan ile 6401 buffer / ~6 ms sürüyordu (heap'e gidiyordu çünkü `musteri_id` index'te yoktu). `INCLUDE (musteri_id)` ile index sorguyu **kapsıyor** → Index Only Scan, `Heap Fetches: 1` (neredeyse hiç heap erişimi), 43 buffer / ~0.9 ms (~6.5×). [M10a](M10a_btree_secim_stratejisi.md)'nın covering/`INCLUDE` dersinin tuning uygulaması: sorgunun istediği tüm sütunlar index'teyse heap devre dışı kalır. `INCLUDE` sütunları filtrelenemez (yalnız taşınır) — sıralama/filtre sütunu index anahtarında, sadece döndürülen sütun `INCLUDE`'da olmalı.

#### B. TEŞHİS İŞ AKIŞI: İNDEX DIŞINDAKİ BEŞ KALDIRAÇ

Örnek 1–7 tek bir kaldıracı (index ve şema) işledi. Gerçek teşhiste `EXPLAIN (ANALYZE, BUFFERS)` çıktısı beş farklı soruna işaret edebilir; her birinin ilacı farklıdır:

```
 pg_stat_statements: toplam zamanın sahibi kim? (M19 Örnek 8)
        │
        ▼
 EXPLAIN (ANALYZE, BUFFERS) — en pahalı düğüm hangisi, neden?
        │
        ├─ Index olan sütunda Seq Scan + "Rows Removed" büyük, koşulda fonksiyon/cast  → SORGUYU YENİDEN YAZ (Örnek 8)
        ├─ Tahmini rows ile gerçek rows arasında 10×+ fark                             → İSTATİSTİK (Örnek 9)
        ├─ Tablo/index boyutu canlı satır sayısıyla orantısız büyük                     → ŞİŞME / BAKIM (Örnek 10)
        ├─ "external merge Disk", "Batches: >1", geçici dosyalar                       → YAPILANDIRMA: work_mem (Örnek 11)
        ├─ Sorgular hep bir zaman aralığına bakıyor; eski veri silme/arşiv pahalı      → BÖLÜMLEME (Örnek 12)
        └─ Plan hızlı ama sorgu yavaş; wait_event = Lock                               → KİLİT (M14, M19 Örnek 9)
```

Bu bölümün tüm çıktıları PGlite 0.3 (PostgreSQL 17.5) ile `test_perf` verisinden üretildi; süreler üçer koşum, `SET jit = off`. Tablolar `test_m17`'de kopya olarak kurulur, `test_perf`'e dokunulmaz.

##### Örnek 8 — Sorgu yeniden yazımı: sargable koşul ve korelasyonlu alt sorgu

```sql
CREATE TABLE test_m17.sip AS SELECT * FROM test_perf.siparis;
CREATE INDEX ix_sip_tarih ON test_m17.sip (tarih);
CREATE INDEX ix_sip_musteri ON test_m17.sip (musteri_id);
ANALYZE test_m17.sip;
```
```sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF, SUMMARY OFF)
SELECT count(*), sum(tutar) FROM test_m17.sip WHERE date_trunc('month', tarih) = '2024-03-01';
```
```
 Aggregate (actual rows=1 loops=1)
   ->  Seq Scan on sip (actual rows=42470 loops=1)
         Filter: (date_trunc('month'::text, (tarih)::timestamp with time zone) = '2024-03-01 00:00:00+00'::timestamp with time zone)
         Rows Removed by Filter: 957530
```
```sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF, SUMMARY OFF)
SELECT count(*), sum(tutar) FROM test_m17.sip WHERE tarih >= '2024-03-01' AND tarih < '2024-04-01';
```
```
 Aggregate (actual rows=1 loops=1)
   ->  Bitmap Heap Scan on sip (actual rows=42470 loops=1)
         Recheck Cond: ((tarih >= '2024-03-01'::date) AND (tarih < '2024-04-01'::date))
         Heap Blocks: exact=1632
         ->  Bitmap Index Scan on ix_sip_tarih (actual rows=42470 loops=1)
               Index Cond: ((tarih >= '2024-03-01'::date) AND (tarih < '2024-04-01'::date))
```

| Yazım | Plan | Süre (üç koşum) | Sonuç |
|---|---|---|---|
| `date_trunc('month', tarih) = ...` | Seq Scan, 957 530 satır atıldı | 212.5 / 221.7 / 195.6 ms | 42470 · 21237168.00 |
| `tarih >= ... AND tarih < ...` | Bitmap Index Scan, 1632 sayfa | 8.7 / 12.6 / 8.8 ms | 42470 · 21237168.00 |

**Yorum:** İki sorgu **aynı** sonucu verir (iki sütun da birebir eşit), ama ilkinde index'li sütun bir fonksiyonun **içinde**: B-tree `tarih` değerlerini sıralı tutar, `date_trunc(tarih)` değerlerini değil → index kullanılamaz ("sargable" değil). Yarı açık aralık (`>=` ve `<`) aynı anlamı index'in anlayacağı biçimde söyler; ~20× fark bantlar ayrık. Aynı tuzak: `WHERE lower(eposta) = ...` (ifade index'i ya da `citext`), `WHERE tutar::text LIKE '12%'`, `WHERE id + 0 = 5`, karşılaştırmada sütunun tipini değiştiren örtük dönüşüm. Ayrıca dikkat: `date_trunc` burada `date`'i `timestamptz`'ye çeviriyor — sonuç oturumun **saat dilimine** bağlı hale geliyor (sessiz bir doğruluk riski, [M00b](M00b_veri_tipleri_ddl_dml.md) Örnek 17).

Korelasyonlu alt sorguyu birleştirmeye çevirmek (tüm 200 000 müşteri için ciro):

```sql
SELECT sum(ciro) FROM (SELECT m.id, (SELECT sum(s.tutar) FROM test_m17.sip s WHERE s.musteri_id = m.id) AS ciro
                       FROM test_perf.musteri m) x;                                   -- korelasyonlu
SELECT sum(ciro) FROM (SELECT m.id, sum(s.tutar) AS ciro
                       FROM test_perf.musteri m LEFT JOIN test_m17.sip s ON s.musteri_id = m.id
                       GROUP BY m.id) x;                                              -- birleştirme
```

| Yazım | Plan özü | Süre (üç koşum) |
|---|---|---|
| Korelasyonlu | `SubPlan` × 200 000 (her müşteri için ayrı index araması) | 755.4 / 728.2 / 800.9 ms |
| `LEFT JOIN` + `GROUP BY` | `Merge Left Join` (iki index sırayla) → `GroupAggregate` | 611.0 / 594.9 / 602.5 ms |

**Yorum:** Kazanç ~1.25× — bantlar ayrık ama fark mütevazı, çünkü korelasyonlu alt sorgu her müşteri için index'ten yalnız 5 satır okuyor. Ders yönü değil **büyüklüğü** ölçmektir: korelasyonlu alt sorgu her zaman felaket değildir; iç tarafta index yoksa (her dış satır için tam tarama) fark katlarca olur ([M06a](M06a_subquery_exists.md)). Az sayıda dış satır için (`WHERE sehir_id = 7`, 200 müşteri) korelasyonlu biçim de birleştirme de milisaniyelerdir — yeniden yazım yalnız ölçülmüş darboğazda yapılır.

##### Örnek 9 — İstatistik: bağımlı sütunlarda tahmin hatası

`il` ve `ilce` bağımsız değildir: ilçe ili belirler. Planner varsayılan olarak koşulların bağımsız olduğunu varsayar ve seçicilikleri çarpar.

```sql
CREATE TABLE test_m17.adres AS
SELECT g AS id, 1 + g % 81 AS il, (1 + g % 81) * 100 + (g / 81) % 10 AS ilce
FROM generate_series(1, 200000) g;
ANALYZE test_m17.adres;
SELECT count(*) AS gercek FROM test_m17.adres WHERE il = 34 AND ilce = 3405;
EXPLAIN SELECT * FROM test_m17.adres WHERE il = 34 AND ilce = 3405;
```
```
 gercek
--------
    247

 Seq Scan on adres  (cost=0.00..4088.00 rows=3 width=12)
   Filter: ((il = 34) AND (ilce = 3405))
```
```sql
CREATE STATISTICS test_m17.st_adres (dependencies) ON il, ilce FROM test_m17.adres;
ANALYZE test_m17.adres;
EXPLAIN SELECT * FROM test_m17.adres WHERE il = 34 AND ilce = 3405;
SELECT stxname, stxddependencies::text FROM pg_statistic_ext s
JOIN pg_statistic_ext_data d ON d.stxoid = s.oid WHERE stxname = 'st_adres';
```
```
 Seq Scan on adres  (cost=0.00..4088.00 rows=246 width=12)
   Filter: ((il = 34) AND (ilce = 3405))

 stxname  |  stxddependencies
----------+---------------------
 st_adres | {"3 => 2": 1.000000}
```

Gruplama tahmini için `ndistinct`:
```sql
EXPLAIN SELECT il, ilce, count(*) FROM test_m17.adres GROUP BY il, ilce;      -- önce: rows=20000
CREATE STATISTICS test_m17.st_adres_nd (ndistinct) ON il, ilce FROM test_m17.adres;
ANALYZE test_m17.adres;
EXPLAIN SELECT il, ilce, count(*) FROM test_m17.adres GROUP BY il, ilce;      -- sonra: rows=810 (gerçek 810)
```
```
 HashAggregate  (cost=4588.00..4788.00 rows=20000 width=16)
   Group Key: il, ilce
   ->  Seq Scan on adres  (cost=0.00..3088.00 rows=200000 width=8)

 HashAggregate  (cost=4588.00..4596.10 rows=810 width=16)
   Group Key: il, ilce
   ->  Seq Scan on adres  (cost=0.00..3088.00 rows=200000 width=8)
```

**Yorum:** 247 satırlık sonuç için tahmin **3** (≈ 1/81 × 1/810 × 200 000) — 80× hata. Burada plan zaten Seq Scan olduğu için zararsız; ama bu satır sayısı bir join'in **dış** tarafı olsaydı, planner 3 satır için Nested Loop seçer ve 247 satırla (ya da gerçek veride 24 700 ile) dakikalarca sürerdi ([M04b](M04b_planner_secimi.md)). `dependencies` istatistiği (`attnum 3 → 2`: ilçe ili %100 belirler) tahmini 246'ya, `ndistinct` grup sayısı tahminini 20 000'den 810'a (tam doğru) çekti. Diğer istatistik kaldıraçları: çarpık bir sütun için `ALTER TABLE ... ALTER COLUMN ... SET STATISTICS 1000` (daha çok örnek ve en sık değer listesi), büyük toplu yüklemeden sonra elle `ANALYZE` (autovacuum'u bekleme), ifade index'i (ifade için istatistik toplar). Teşhis kuralı: `EXPLAIN ANALYZE`'da **tahmini ve gerçek `rows` arasında 10×'ten büyük fark** gördüğün ilk düğüm, planın yanlış gittiği yerdir.

##### Örnek 10 — Şişme: `VACUUM` yeniden kullanır, küçültmez

```sql
CREATE TABLE test_m17.sisme AS SELECT g AS id, g % 100 AS deger, repeat('x', 50) AS dolgu FROM generate_series(1, 200000) g;
ALTER TABLE test_m17.sisme ADD PRIMARY KEY (id);
SELECT pg_size_pretty(pg_relation_size('test_m17.sisme')) AS tablo, pg_size_pretty(pg_indexes_size('test_m17.sisme')) AS index;
UPDATE test_m17.sisme SET deger = deger + 1;
UPDATE test_m17.sisme SET deger = deger + 1;
SELECT pg_size_pretty(pg_relation_size('test_m17.sisme')) AS tablo, pg_size_pretty(pg_indexes_size('test_m17.sisme')) AS index;
```
```sql
VACUUM test_m17.sisme;
UPDATE test_m17.sisme SET deger = deger + 1;
SELECT pg_size_pretty(pg_relation_size('test_m17.sisme')) AS tablo, pg_size_pretty(pg_indexes_size('test_m17.sisme')) AS index;
VACUUM FULL test_m17.sisme;
SELECT pg_size_pretty(pg_relation_size('test_m17.sisme')) AS tablo, pg_size_pretty(pg_indexes_size('test_m17.sisme')) AS index;
```

| Adım | Tablo | Index |
|---|---|---|
| Başlangıç (200 000 satır) | 18 MB | 4408 kB |
| İki tam `UPDATE` | 54 MB | 9488 kB |
| `VACUUM` | 54 MB | 9488 kB |
| `VACUUM` sonrası bir tam `UPDATE` daha | 54 MB | 9488 kB |
| `VACUUM FULL` | 18 MB | 4408 kB |

**Yorum:** Her tam `UPDATE` her satırın yeni bir sürümünü yazar ([M13b](M13b_mvcc_icten_disa.md)); iki tanesi tabloyu üç katına çıkardı. `VACUUM` ölü sürümlerin alanını **yeniden kullanılabilir** işaretledi ama dosyayı küçültmedi — ve bu doğru davranıştır: sonraki `UPDATE` tabloyu büyütmeden bu boş alana yazdı (54 MB sabit). `VACUUM FULL` tabloyu yeniden yazarak 18 MB'a indirdi, ama süresince `ACCESS EXCLUSIVE` tutar (okumalar da durur). Kural: düzenli `VACUUM` (autovacuum) şişmeyi **sınırlar**; `VACUUM FULL` / `pg_repack` yalnız kalıcı olarak küçülmüş bir tablo için ve bakım penceresinde. Teşhis: tablo boyutu ÷ canlı satır sayısı, zaman içinde artıyorsa autovacuum yetişemiyor ya da xmin ufku tutuluyor (`pgstattuple`, M13b; PGlite'ta yok).

##### Örnek 11 — Yapılandırma: `work_mem` planı ve yöntemi değiştirir

```sql
SET work_mem = '1MB';
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF)
SELECT id, tutar FROM test_m17.sip ORDER BY tutar DESC, id LIMIT 100000;
SET work_mem = '64MB';
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF)
SELECT id, tutar FROM test_m17.sip ORDER BY tutar DESC, id LIMIT 100000;
```
```
 Limit (actual rows=100000 loops=1)
   ->  Sort (actual rows=100000 loops=1)
         Sort Key: tutar DESC, id
         Sort Method: external merge  Disk: 20552kB
         ->  Seq Scan on sip (actual rows=1000000 loops=1)

 Limit (actual rows=100000 loops=1)
   ->  Sort (actual rows=100000 loops=1)
         Sort Key: tutar DESC, id
         Sort Method: top-N heapsort  Memory: 10710kB
         ->  Seq Scan on sip (actual rows=1000000 loops=1)
```
```sql
SET work_mem = '1MB';
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF) SELECT musteri_id, sum(tutar) FROM test_m17.sip GROUP BY musteri_id;
SET work_mem = '64MB';
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF) SELECT musteri_id, sum(tutar) FROM test_m17.sip GROUP BY musteri_id;
RESET work_mem;
```
```
 GroupAggregate (actual rows=200000 loops=1)
   Group Key: musteri_id
   ->  Index Scan using ix_sip_musteri on sip (actual rows=1000000 loops=1)

 HashAggregate (actual rows=200000 loops=1)
   Group Key: musteri_id
   Batches: 1  Memory Usage: 57361kB
   ->  Seq Scan on sip (actual rows=1000000 loops=1)
```

**Yorum:** Aynı sıralama 1 MB'ta 20 MB'lık geçici dosyaya **dökülür** (`external merge Disk`), 64 MB'ta bellek içi `top-N heapsort` olur. Gruplamada etki daha da yapısal: 200 000 grubun hash tablosu (~56 MB) 1 MB'a sığmayacağı için planner **planı değiştirdi** (index sırasıyla `GroupAggregate`); 64 MB'ta `HashAggregate` seçti. `work_mem` sorgu başına değil **düğüm başına** ve paralel işçi başına ayrılır: `max_connections = 200` ve sorgu başına 3 sıralama düğümüyle `work_mem = 64MB` en kötü durumda ~38 GB demektir. Doğru yol global değeri şişirmek değil, ağır raporu çalıştıran oturuma/role özel artırmaktır (`SET LOCAL work_mem` ya da `ALTER ROLE rapor SET work_mem = '256MB'`). Diğer temel ayarlar ve rolleri: `shared_buffers` (PG'nin önbelleği; tipik başlangıç RAM'in ~%25'i), `effective_cache_size` (planner'a OS önbelleğini söyler, bellek ayırmaz), `random_page_cost` (SSD'de 1.1–2: index taramalarını daha cazip yapar), `maintenance_work_mem` (VACUUM ve index kurulumu). Her ayar değişikliği bu döngüye tabidir: tek değişiklik, aynı sorgu, üçer koşum.

##### Örnek 12 — Bölümleme: budama ve anlık arşivleme

```sql
CREATE TABLE test_m17.sip_p (id int, musteri_id int, tutar numeric, tarih date) PARTITION BY RANGE (tarih);
CREATE TABLE test_m17.sip_p_2024 PARTITION OF test_m17.sip_p FOR VALUES FROM ('2024-01-01') TO ('2025-01-01');
CREATE TABLE test_m17.sip_p_2025 PARTITION OF test_m17.sip_p FOR VALUES FROM ('2025-01-01') TO ('2026-01-01');
INSERT INTO test_m17.sip_p SELECT * FROM test_perf.siparis;
CREATE INDEX ON test_m17.sip_p (tarih);
ANALYZE test_m17.sip_p;
SELECT tableoid::regclass AS bolum, count(*), min(tarih)::text, max(tarih)::text
FROM test_m17.sip_p GROUP BY 1 ORDER BY 1;
```
```
        bolum        | count  |    min     |    max
---------------------+--------+------------+------------
 test_m17.sip_p_2024 | 501419 | 2024-01-01 | 2024-12-31
 test_m17.sip_p_2025 | 498581 | 2025-01-01 | 2025-12-30
```
```sql
EXPLAIN (COSTS OFF) SELECT count(*) FROM test_m17.sip_p WHERE tarih >= '2025-03-01' AND tarih < '2025-04-01';
EXPLAIN (COSTS OFF) SELECT count(*) FROM test_m17.sip_p WHERE musteri_id = 42;
```
```
 Aggregate
   ->  Bitmap Heap Scan on sip_p_2025 sip_p
         Recheck Cond: ((tarih >= '2025-03-01'::date) AND (tarih < '2025-04-01'::date))
         ->  Bitmap Index Scan on sip_p_2025_tarih_idx
               Index Cond: ((tarih >= '2025-03-01'::date) AND (tarih < '2025-04-01'::date))

 Aggregate
   ->  Append
         ->  Seq Scan on sip_p_2024 sip_p_1
               Filter: (musteri_id = 42)
         ->  Seq Scan on sip_p_2025 sip_p_2
               Filter: (musteri_id = 42)
```

Parametreli (genel) planda budama yürütme anında:
```sql
PREPARE q(date) AS SELECT count(*) FROM test_m17.sip_p WHERE tarih = $1;
SET plan_cache_mode = force_generic_plan;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF) EXECUTE q('2025-06-01');
RESET plan_cache_mode;
DEALLOCATE q;
```
```
 Aggregate (actual rows=1 loops=1)
   ->  Append (actual rows=1370 loops=1)
         Subplans Removed: 1
         ->  Bitmap Heap Scan on sip_p_2025 sip_p_1 (actual rows=1370 loops=1)
               Recheck Cond: (tarih = $1)
               ->  Bitmap Index Scan on sip_p_2025_tarih_idx (actual rows=1370 loops=1)
                     Index Cond: (tarih = $1)
```

Kapsam dışı satır ve arşivleme:
```sql
INSERT INTO test_m17.sip_p VALUES (0, 1, 1, '2027-02-01');          -- kasıtlı hata
```
```
ERROR:  no partition of relation "sip_p" found for row
```

| İşlem (2024 verisini, ~500 000 satır, kaldırmak) | Süre |
|---|---|
| Bölümsüz kopyada `DELETE FROM ... WHERE tarih < '2025-01-01'` | 361.8 ms (+ 500 000 ölü satır, VACUUM borcu; tablo 50 MB'ta kaldı) |
| `ALTER TABLE sip_p DETACH PARTITION sip_p_2024` | 3.3 ms (tablo ayrı durur: arşivle ya da `DROP`) |

**Yorum:** Bölüm anahtarı (`tarih`) koşulda olunca planner yalnız ilgili bölümü taradı (plan zamanında budama); parametreli genel planda budama yürütme anında yapıldı (`Subplans Removed: 1`). Bölüm anahtarı koşulda **yoksa** (`musteri_id = 42`) her bölüm taranır — bölümleme bu sorguyu hızlandırmaz, bölüm sayısı arttıkça planlama yükü de artar. Bölümlemenin asıl kazancı çoğu zaman sorgu hızı değil **yaşam döngüsüdür**: eski veriyi `DETACH`/`DROP` ile anında, şişme bırakmadan kaldırmak. Kapsam dışı satır için `DEFAULT` bölüm ya da gelecek bölümleri önceden oluşturan bir iş (ör. `pg_partman`) gerekir. Kural: tablo büyük **ve** sorguların çoğu bölüm anahtarıyla filtreliyor **ya da** zaman bazlı saklama politikası var → bölümle; yoksa index yeterlidir.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle:** Örnek 1'i koştur. `EXPLAIN (ANALYZE, BUFFERS)` çıktısında en çok buffer okuyan düğümü bul. Sonra `Rows Removed by Filter`'a bak — filtre satırların kaçta kaçını atıyor? Bu sorgu için index eklemek mantıklı mı, neden? (İpucu: seçicilik.)

**SV2 — Modifiye Et & Hipotez Kur:** Örnek 2'deki `tutar > 990` sorgusunu `tutar > 500` (~%50) yap. Hipotez: index (`idx_siparis_tutar`) hâlâ kullanılır mı, kazanç var mı? Önce tahmin et ([M10a](M10a_btree_secim_stratejisi.md) devrilme eşiğini hatırla), sonra `EXPLAIN ANALYZE` ile üçer koşum ölç. Örnek 6(a) ile karşılaştır.

**SV3 — Sıfırdan Yaz:** `test_m17`'de bir `urun(id, ad, kategori_id, fiyat)` tablosu kur (~100K satir). "Kategori başına toplam stok değeri"ni iki yolla üret: (1) canlı `GROUP BY` agregatı; (2) `kategori_ozet(kategori_id, toplam)` denorm tablosu + `AFTER INSERT/UPDATE/DELETE` trigger. Her ikisinin okuma süresini ölç, trigger'ın yazma maliyetini `EXPLAIN ANALYZE` `Trigger` satırından oku, ve trigger'ın tutarlılığını (denorm = gerçek) doğrula. Çıktıyı kaydet.

**SV4 — Üretim Senaryosu (ZORUNLU — bu tamamlanmadan M18'e geçme):** Sana yavaş bir "dashboard" sorgusu verildi: `test_perf` üzerinde "son 30 günde en çok harcayan 20 müşteri, adlarıyla". (a) Önce ölç ve darboğazı `EXPLAIN (ANALYZE, BUFFERS)` ile teşhis et. (b) En fazla **iki** index öner ve her birinin **neden** gerektiğini plana dayandır. (c) Index'leri ekle, yeniden ölç (üçer koşum), kazancı raporla. (d) Eklediğin index'lerin yazma cezasını (Örnek 6b yöntemi) ölç ve "bu dashboard için değer mi?" sorusunu okuma/yazma oranına dayanarak yanıtla. (e) Bir denormalizasyon alternatifi öner ve ne zaman tercih edileceğini gerekçelendir. Tüm ölçümleri kaydet.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

| # | Anti-pattern | Neden yanlış | Doğrusu | Kanıt |
|---|---|---|---|---|
| T1 | "Yavaşsa index ekle" (ölçmeden) | Darboğaz index'lenebilir olmayabilir | Önce `EXPLAIN`, darboğazı gör | Örnek 1 |
| T2 | "Index sayfa okumayı azaltır" (her zaman) | %1 satır tabana yayılırsa sayfa azalmaz | `Heap Blocks`'u tablo boyutuyla karşılaştır | Örnek 2 |
| T3 | Düşük seçicilikte index eklemek | ~%40 üstünde kazanç yok, yazma cezası kalır | Seçiciliği ölç ([M10a](M10a_btree_secim_stratejisi.md) eşiği) | Örnek 6a |
| T4 | Her sütuna index (over-indexing) | Her index yazmayı vergilendirir (~11× / 4 index) | Sadece kanıtlanmış kazanç için index | Örnek 6b |
| T5 | Tek koşumla süre iddiası | Gürültü sonucu tersine çevirebilir | Üçer koşum, ayrık bant | §3, [M12](M12_window_functions.md) |
| T6 | `enable_*` ile ölçüp `jit`'i unutmak | JIT ~40ms sahte süre ekler | `SET jit=off` | §3, [M04a](M04a_join_mekanigi.md) |
| T7 | Denormalize edip tutarlılığı unutmak | Denorm sütun sessizce bayatlar | `AFTER` trigger ile senkron tut | Örnek 4 |
| T8 | RLS'li tabloda politika sütununu index'lememek | Her kiracı sorgusu tam tarama | Politika sütununu indexle | Örnek 5 |
| T9 | `SELECT *` ile covering index'i imkânsız kılmak | Heap fetch zorunlu kalır | Sadece gereken sütunlar + `INCLUDE` | Örnek 7 |

**En pahalı:** T4 (over-indexing) — çünkü sessizdir. Index'ler okuma testlerinde iyi görünür; yazma cezası ancak yük altında (ETL, toplu yazma) ortaya çıkar ve o zaman teşhisi zordur.

---

### 8. GÜVENLİK GÖZÜYLE

- **`EXPLAIN` sızıntısı ([M11](M11_query_planner_explain.md) borcu):** Plan çıktısı şema adlarını, index'leri, satır sayılarını (kardinalite) ifşa eder; `EXPLAIN (VERBOSE)` sütun listelerini, `GENERIC_PLAN` parametre değeri olmadan planı verir. Tuning uçlarını (auto_explain çıktısı, "sorgu planını göster") yalnızca yönetici rolüne aç ([M16b](M16b_yetkilendirme_rls.md)), son kullanıcıya asla.
- **Denormalizasyon ve hassas veri:** Denorm sütun/tablo, kaynak tablonun RLS/sütun korumasını **kopyalamaz** ([M15a](M15a_view_materialized_view.md)/[M16b](M16b_yetkilendirme_rls.md): matview RLS almaz). Kimlik taşıyan veriyi denormalize ederken koruma kopyaya taşınmaz — agregat/anonim değer denormalize et, ham kimlik değil.
- **Tuning ve DoS:** Kötü bir plan (bayat istatistik → Nested Loop patlaması) bir DoS vektörüdür; `statement_timeout` + plan izleme (auto_explain) savunmadır. Over-indexing yazma yolunu yavaşlatarak yük altında hizmet reddine katkı yapar.

> **Etik çerçeve ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)):** İzole ölçümler `test_m17` şemasında; RLS deneyi superuser olmayan `m17_kiraci` rolüyle ([M16b](M16b_yetkilendirme_rls.md) dersi).

---

### 9. PERFORMANS BOYUTU

Bu modülün tamamı performanstır; burada ölçüm **yöntemini** özetliyoruz:
- **`EXPLAIN (ANALYZE, BUFFERS)`** tek gerçek kaynaktır. `actual time` (süre), `rows` (gerçek vs tahmin — sapma varsa istatistik/`ANALYZE` sorunu, [M04b](M04b_planner_secimi.md)), `Buffers` (I/O yükü), `loops` (Nested Loop'ta çarpılır, [M11](M11_query_planner_explain.md)).
- **Darboğaz** = en çok `Buffers` okuyan veya en çok `actual time` harcayan düğüm (exclusive süre, [M11](M11_query_planner_explain.md)).
- **Kazanç ölçümü:** aynı sorgu, üçer koşum, ısınmış cache (ilk soğuk koşumu at), ayrık bant.
- **`test_perf` uyarısı:** shared buffer içinde (`read=0` ısınınca); süre gerçek disk I/O'sunu değil CPU + bellek erişimini yansıtır. `Batches>1` yapısal teşhis, doğrudan süre değil ([M05](M05_aggregate_group_by.md) §9.3). Gerçek diskte kazanç daha da büyük olabilir (çıkarım, ölçülmedi).
- **Karar:** her tuning kararı okuma **ve** yazma etkisiyle birlikte değerlendirilir (Örnek 4, 6).

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Dashboard / rapor optimizasyonu:** Okuma-ağırlıklı, yazma nadir. Sıra: (1) en yavaş sorguları bul (`pg_stat_statements`, [M11](M11_query_planner_explain.md)); (2) her birini `EXPLAIN (ANALYZE, BUFFERS)` ile teşhis et; (3) darboğaza göre index (covering tercih et, Örnek 7) veya matview ([M15a](M15a_view_materialized_view.md)) veya denormalizasyon (Örnek 4); (4) yeniden ölç. Okuma ağırlığı denormalizasyonu/matview'i haklı çıkarır.

**Desen 2 — Yazma-ağırlıklı OLTP (sipariş alımı):** Her index ve trigger yazma yolunu yavaşlatır (Örnek 6b, 4). Sıra: minimum index (yalnız PK + kritik FK/lookup), covering index'ten kaçın (bakım pahalı), denormalizasyonu ölç ve gerekmedikçe yapma. Burada "az index" bir performans stratejisidir.

**Desen 3 — Çok kiracılı SaaS ([M16b](M16b_yetkilendirme_rls.md) + tuning):** RLS politika sütununu **daima** indexle (Örnek 5); kiracı başına veri çarpıksa kısmi index (`WHERE kiraci='büyük'`) düşün. Denormalize kiracı-başına-agregatları trigger ile tutarlı tut (Örnek 4) ve kimlik sızmasını önle (RLS kopyalanmaz — §8).

---

### 11. MİNİ PROJE

**Görev:** `test_m17`'de bir "sipariş analitiği" iş yükünü uçtan uca tune et.

1. `siparis_mp(id, musteri_id, tutar, tarih, durum)` tablosu kur (~500K satır, gerçekçi dağılım).
2. Üç sorguyu ölç ve teşhis et: (a) `durum='iptal'` filtresi (~%5); (b) `ORDER BY tutar DESC LIMIT 20`; (c) müşteri başına toplam ciro.
3. Her sorgu için doğru müdahaleyi seç ve **gerekçelendir**: (a) kısmi/normal index mi? (b) index mi? (c) denormalizasyon + trigger mi?
4. Müdahaleleri uygula, yeniden ölç (üçer koşum), kazançları raporla.
5. Tüm index'lerin toplam yazma cezasını ölç (Örnek 6b) ve iş yükü write-ağırlıklı olsaydı hangi kararları değiştireceğini yaz.

**Kanıt:** Her sorgu için önce/sonra `EXPLAIN (ANALYZE, BUFFERS)` + üçer koşum bant + karar gerekçesi. Denormalizasyon için tutarlılık doğrulaması.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M17](../cevaplar/M17_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Bir sorgu yavaş; `EXPLAIN` olmadan ilk adımın ne olmalı, neden?** "Index ekle" neden yanlış başlangıç? (§3, Örnek 1.)
2. **Örnek 2'de index 3.4× kazandırdı ama `Heap Blocks: exact=6370` (tablo 6400 sayfa). Kazanç nereden geldi?** (Örnek 2.)
3. **Bir tabloya beş index ekledin, okumalar hızlandı ama gece ETL işi iki kat yavaşladı. Neden, nasıl teşhis edersin?** (Örnek 6b.)
4. **Ne zaman denormalize edersin, ne zaman JOIN'de kalırsın? Denorm sütunu tutarlı nasıl tutarsın?** (Örnek 4.)
5. **RLS'li çok kiracılı bir tablo her kiracı sorgusunda yavaş. İlk bakacağın şey nedir?** (Örnek 5.)
6. **`WHERE extract(year FROM olusturma) = 2025` sorgusu `olusturma` index'ine rağmen tüm tabloyu tarıyor. İki düzeltme yaz; hangisini neden tercih edersin?** (Örnek 8.)
7. **Bir join sorgusunun planında dış taraf için `rows=12` tahmin edilmiş, gerçek `rows=48000`; planner Nested Loop seçmiş. Muhtemel neden ve iki düzeltme?** (Örnek 9.)
8. **Gece raporu `Sort Method: external merge Disk: 1.2GB` gösteriyor. `work_mem`'i sunucu genelinde 2 GB yapmak neden tehlikeli, doğru yol ne?** (Örnek 11.)
9. **"Tabloyu aylara bölümleyelim, her şey hızlanır" önerisini hangi iki soruyla değerlendirirsin?** (Örnek 12.)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| `EXPLAIN (ANALYZE, BUFFERS)`'tan darboğazı bulurum | ☐ Evet ☐ Hayır | Örnek 1 |
| Index kazancının sebebini (sayfa vs predicate) ayırt ederim | ☐ Evet ☐ Hayır | Örnek 2-3 |
| Denormalizasyon trade-off'unu ölçer, trigger ile tutarlı tutarım | ☐ Evet ☐ Hayır | Örnek 4 |
| RLS'in plan maliyetini okur, politika sütununu indexlerim | ☐ Evet ☐ Hayır | Örnek 5 |
| Bir index'in değip değmeyeceğini okuma+yazma ile tartarım | ☐ Evet ☐ Hayır | Örnek 6 |
| Covering index ile Index Only Scan kurarım | ☐ Evet ☐ Hayır | Örnek 7 |
| Süre iddialarını üçer koşum + jit=off ile ölçerim | ☐ Evet ☐ Hayır | §3, tümü |

---

### 14. ÖZET KART
```
M17 — PERFORMANS TUNING
─────────────────────────────────────────────
Temel Kavram     : Tuning bir DÖNGÜDÜR: ölç → darboğaz → tek değişiklik → yeniden ölç.
                   Tahmin etme; EXPLAIN konuşur. Her kazancın bir bedeli vardır.
Anahtar Sözdizimi:
  EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) <sorgu>;   -- tek gerçek kaynak
  SET jit=off;  -- enable_* ile ölçerken (M04a)
  CREATE INDEX ... INCLUDE (col);  -- covering -> Index Only Scan
  CREATE TRIGGER ... AFTER INSERT ...  -- denorm tutarlılığı
  CREATE INDEX ON t(rls_politika_sutunu);  -- RLS maliyeti
Altın Kural      : Index eklemeden önce İKİ soruyu ölç: kullanılacak mı (seçicilik)
                   ve değecek mi (yazma cezası). Süre daima üçer koşum.
Tuzak            : "Yavaşsa index ekle" (ölçmeden) + over-indexing (~11×/4 index).
Teşhis kaldıraçları:
  fonksiyon(sütun) = x  → aralığa çevir (sargable)            ~20×  (Ör. 8)
  tahmin ≠ gerçek 10×+  → ANALYZE / CREATE STATISTICS          (Ör. 9)
  boyut ≫ canlı veri    → VACUUM (yeniden kullanım); FULL küçültür, kilitler (Ör. 10)
  Disk: / Batches > 1   → work_mem — oturum/rol düzeyinde       (Ör. 11)
  zaman aralığı + saklama → bölümleme; DETACH ~3 ms vs DELETE ~360 ms (Ör. 12)
─────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA
- PostgreSQL — `EXPLAIN`: https://www.postgresql.org/docs/17/sql-explain.html · Using EXPLAIN: https://www.postgresql.org/docs/17/using-explain.html
- PostgreSQL — Index'ler ve tuning: https://www.postgresql.org/docs/17/indexes.html · `INCLUDE`: https://www.postgresql.org/docs/17/indexes-index-only-scans.html
- PostgreSQL — `pg_stat_statements`: https://www.postgresql.org/docs/17/pgstatstatements.html · `auto_explain`: https://www.postgresql.org/docs/17/auto-explain.html
- PostgreSQL — Populating a database / bulk load: https://www.postgresql.org/docs/17/populate.html
- MySQL — `EXPLAIN ANALYZE`: https://dev.mysql.com/doc/refman/8.4/en/explain.html
- SQLite — `EXPLAIN QUERY PLAN`: https://www.sqlite.org/eqp.html · Query planner: https://www.sqlite.org/queryplanner.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M17](M17_performans_tuning.md) tuning döngüsünü ve karar disiplinini kurdu: ölç → darboğaz → değiştir → yeniden ölç; her kararı okuma **ve** yazma etkisiyle tart. Önceki modüllerin araçları ([M11](M11_query_planner_explain.md) plan, [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md) index, [M04b](M04b_planner_secimi.md) maliyet, [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) güvenlik katmanları) tek bir yargıda birleşti.

**M18 (Capstone)** tüm müfredatı tek bir gerçek uygulama veritabanında birleştirir: şema tasarımı ([M08](M08_normalizasyon.md) normalizasyon) + bütünlük ([M09](M09_veri_butunlugu.md)) + index/tuning ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)/[M11](M11_query_planner_explain.md)/**[M17](M17_performans_tuning.md)**) + concurrency (M13/[M14](M14_kilitler_deadlock.md)) + güvenlik ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)) + analitik sorgular ([M05](M05_aggregate_group_by.md)/[M07](M07_cte.md)/[M12](M12_window_functions.md)). Capstone'da sen bir veritabanını sıfırdan kurar, doldurur, analitik bir sorgu paketi yazar ve bir **optimizasyon raporu** üretirsin — bu rapor tam olarak [M17](M17_performans_tuning.md)'nin metodolojisini uygular: her yavaş sorguyu ölç, darboğazı teşhis et, müdahale et, kazancı üçer koşumla belgele.

Kalan karşılaştırma modülleri ([CMP-01](CMP01_window_functions_farklari.md)/02/03) motor farklarını derinleştirir; **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)** özellikle bu modülün açık bıraktığı PG↔MySQL EXPLAIN/index davranış karşılaştırmasını (Örnek §4.4'te yalnız biçim gösterildi) ölçerek tamamlar.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)

### ➡️ Sıradaki Modüller
- [M18a — Capstone I — Domain Tasarımı](M18a_capstone_tasarim.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)

### 💡 Temel Kavramlar
- `tuning-döngüsü`
- `darboğaz`
- `seçicilik`
- `covering-index`
- `over-indexing`
- `denormalizasyon`
- Kartlar: [Genişletilmiş İstatistik](../kavramlar/Genisletilmis_Istatistik.md) · [Bölümleme](../kavramlar/Bolumleme.md) · [Şişme](../kavramlar/Sisma.md) · [VACUUM](../kavramlar/VACUUM.md)

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
