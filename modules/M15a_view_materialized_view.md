---
id: M15a
title: "View + Materialized View"
subtitle: "Sorguyu İsimlendirme, REFRESH, View Fence, Bağımlılık"
phase: "Faz-3 Uzmanlık"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - view
  - materialized-view
  - refresh
  - security-invoker
  - predicate-pushdown
  - view-fence
prereqs: ["[[M12_window_functions|M12]]", "[[M09_veri_butunlugu|M09]]", "[[M13b_mvcc_icten_disa|M13b]]", "[[M14_kilitler_deadlock|M14]]"]
next: ["[[M15b_trigger_plpgsql|M15b]]"]
kavramlar: ["VIEW", "MATERIALIZED VIEW", "REFRESH", "REFRESH CONCURRENTLY", "predicate-pushdown", "view-fence", "WITH CHECK OPTION", "security_invoker"]
ozet: "View = saklanan sorgu, matview = tarifi iliştirilmiş tablo. REFRESH CONCURRENTLY diferansiyel. Matview RLS almaz."
type: modül
---

# MODÜL [M15a](M15a_view_materialized_view.md): View + Materialized View — Sorguyu İsimlendirme ve Saklama
## Faz: Uzmanlık | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~4-5 saat

---

### META
- **Bağımlılık:** [M12](M12_window_functions.md) (Window Functions) · [M09](M09_veri_butunlugu.md) (Constraint) · [M13b](M13b_mvcc_icten_disa.md) (MVCC) · [M14](M14_kilitler_deadlock.md) (Kilitler)
- **Sonraki:** [M15b](M15b_trigger_plpgsql.md) (Trigger + PL/pgSQL)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m15a.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: rol oluşturma yetkisi (CREATEROLE ya da superuser).
- **Anahtar kavramlar:** view, rewriter, view flattening, predicate pushdown, otomatik güncellenebilir view, `WITH CHECK OPTION` (LOCAL/CASCADED), materialized view, `REFRESH`, `REFRESH ... CONCURRENTLY`, diferansiyel yenileme, `security_invoker`, bağımlılık izleme

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** `CREATE VIEW` / `CREATE MATERIALIZED VIEW` / `REFRESH` sözdizimini; `WITH CHECK OPTION`'ın varsayılanının `CASCADED` olduğunu; `CONCURRENTLY`'nin UNIQUE index şartını.
- **Anlar:** View'ün saklanan bir *sorgu*, matview'ün saklanan bir *tablo* olduğunu; rewriter'ın view'ü planlamadan **önce** alt sorgu olarak yerine koyduğunu, planner'ın da bu alt sorguyu çoğu zaman düzleştirdiğini; bu yüzden view'in kendi başına bir maliyeti olmadığını.
- **Uygular:** Bir view'i `WITH CHECK OPTION` ile yazma-güvenli hale getirir; matview'e UNIQUE index kurup kesintisiz yenileme kurar.
- **Analiz eder:** `EXPLAIN` çıktısında view'ün düzleşip düzleşmediğini (`Subquery Scan` var mı?) okur; predicate'in view içine itilip itilmediğini teşhis eder.
- **Değerlendirir:** Bir raporlama ihtiyacı için view mi matview mi gerektiğine yenileme maliyeti ↔ sorgu sıklığı ↔ bayatlık toleransı üçgeninde karar verir ve savunur.
- **Yeni durumda üretir:** İki katmanlı (matview = depolama/index, view = iş mantığı) bir raporlama yığını tasarlar; yenileme penceresini kilit davranışıyla birlikte planlar.

---

### 2. NEDEN BU MODÜL VAR?

Yönetim paneli her sabah 09:00'da açılıyor ve "en çok ciro yapan müşteriler" widget'ı 200 ms yerine 4 saniye sürüyor. Sorgu 1 milyon satırı her seferinde baştan gruplayıp topluyor; günde 4000 kez. Biri "bunu bir view yapalım, hızlanır" diyor — hiçbir şey değişmiyor, çünkü view sorguyu hızlandırmaz, **isimlendirir**. Başkası `MATERIALIZED VIEW` kuruyor; panel 45 kat hızlanıyor ama iki hafta sonra finans ekibi ciro rakamlarının bir gün geride olduğunu fark ediyor. Yenileme ekleniyor; bu kez her gece 03:00'te panel 40 saniye boyunca **tamamen erişilemez** oluyor, çünkü düz `REFRESH` tablonun tamamını `ACCESS EXCLUSIVE` kilidiyle kapatıyor ([M14](M14_kilitler_deadlock.md)'ün kuyruk tuzağı burada birebir tekrar ediyor).

Bu modül o üç kararın hangisinin ne zaman doğru olduğunu — ve dördüncü seçeneğin (`REFRESH ... CONCURRENTLY`) neyi ne bedelle çözdüğünü — ölçerek gösterir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Kapalılık (closure) özelliği

İlişkisel modelin [M01](M01_iliskisel_model.md)'de öğrendiğin temel özelliği: **bir ilişki üzerinde çalışan sorgunun sonucu yine bir ilişkidir.** Girdi de çıktı da aynı türden nesnedir. Bu kapalılığın doğrudan sonucu şudur: eğer bir sorgunun sonucu bir ilişkiyse, o sorguya bir **isim** verip ilişki beklenen her yerde kullanabilirsin.

İşte view budur. Yeni bir mekanizma değil, kapalılığın faturasıdır.

```
TABLO      : isim  ->  disk uzerinde satirlar
VIEW       : isim  ->  bir SORGU AGACI          (disk yok)
MATVIEW    : isim  ->  disk uzerinde satirlar + uretim tarifi
```

#### 3.2 Programcının tuzağı: "view bir önbellektir"

İmperatif alışkanlık view'ü şöyle okur: *"sorguyu bir kez çalıştırır, sonucu saklar, sonra oradan okurum."* **Yanlış.** PostgreSQL'de view, planlamadan bile önce, **rewriter** aşamasında sorgu ağacına yerine konur. Yani şunu yazdığında:

```sql
SELECT ad FROM v_aktif_urun WHERE fiyat > 20000;
```

planner'ın gördüğü şey view değil, şudur:

```sql
SELECT ad FROM urunler WHERE aktif = true AND fiyat > 20000;
```

İki predicate **tek bir `Filter`'da birleşir**. Bu yüzden view ne hızlandırır ne yavaşlatır — görünmezdir. Bunu §5 Örnek 1'de plan kimliğiyle kanıtlayacağız.

Bu, [M07](M07_cte.md)'de kırdığımız "CTE optimizer fence'tir" folklorunun kardeşidir. Aynı sınıf: bir isimlendirme aracının performans aracı sanılması.

#### 3.3 Peki matview neden var?

View hiçbir şey saklamadığına göre, **her okumada tam bedeli ödersin**. Matview bu bedeli zamanda kaydırır: bir kez öde, çok kez oku. Karşılığında üç şey satın alırsın ve üç şey kaybedersin:

| Kazanç | Kayıp |
|---|---|
| Okuma ucuzlar (ölçüm: 45×) | Veri **bayatlar** |
| **Index kurulabilir** (view'e kurulamaz) | Disk tüketir (ölçüm: 12 MB) |
| Plan basitleşir (Seq Scan / Index Scan) | Yenileme **kilit** alır |

**Anahtar sezgi:** View saklanan veri değil saklanan **sorgudur**; materialized view ise bir view değil, yanına tarifi iliştirilmiş bir **tablodur**. Diğer her fark bu tek cümleden türer.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

SQL-92 view'leri ve `WITH CHECK OPTION`'ı (`LOCAL` / `CASCADED` ile) tanımlar; otomatik güncellenebilirlik kurallarını da standart belirler (tek tablo, agrega/`DISTINCT`/`GROUP BY`/`HAVING`/`LIMIT`/küme operatörü/window fonksiyonu yok).

**`MATERIALIZED VIEW` çekirdek SQL standardının parçası değildir.** Oracle'da doğmuş, PostgreSQL 9.3'te benimsenmiş bir satıcı uzantısıdır. Taşınabilirlik hedefliyorsan bu, view ile matview arasındaki en sert sınırdır.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

- View bir `pg_class` satırıdır, `relkind = 'v'`, `pg_relation_size` = **0 bayt**.
- Rewriter view'ün adını tanımındaki sorguyla **alt sorgu olarak** değiştirir; o alt sorguyu dış sorguya **düzleştiren** (pull-up / flattening) **planner**'dır. Düzleşemediği durumlarda (agrega, window, `LIMIT`, `security_barrier`…) plana `Subquery Scan` düğümü girer ve view gerçek bir **fence**'e dönüşür (§5 Örnek 3).
- Otomatik güncellenebilirlik PG 9.3+ ile gelir; `information_schema.views.is_updatable` bunu söyler.
- `WITH CHECK OPTION` çıplak yazıldığında **`CASCADED`**'dir (`reloptions` ile doğruladık).
- `security_invoker` PG **15+**. Varsayılan `false` — yani view, sahibinin yetkisiyle çalışır ve bir **yetki köprüsüdür**.
- Matview `relkind = 'm'`; index alır, `ANALYZE` ister, autovacuum kapsamındadır.
- Bağımlılıklar `pg_depend` ile **katı biçimde izlenir**: bağımlı view varken taban sütunu veya tabloyu düşüremezsin.

#### 4.3 SQLite Davranışı [SQLite]

- View'ler **salt okunurdur.** `INSERT`/`UPDATE`/`DELETE` → `cannot modify <view> because it is a view`. Yazma yalnızca `INSTEAD OF` trigger ile mümkündür (**[M15b](M15b_trigger_plpgsql.md)**).
- `WITH CHECK OPTION` **yok** (syntax error).
- `MATERIALIZED VIEW` **yok** (syntax error). Yerine `CREATE TABLE ... AS` + elle tazeleme.
- Bağımlılık izleme **yok**: taban tablo düşürülür, view katalogda kalır, sorgu anında patlar.
- View düzleştirmesi PG ile aynı şekilde çalışır (ölçüldü).

#### 4.4 MySQL Davranışı [MySQL]

- View'ler güncellenebilir; `WITH CHECK OPTION` `LOCAL`/`CASCADED` ile **çalışır** (varsayılan `CASCADED`).
- **`ALGORITHM`** seçeneği PG'de yoktur: `MERGE` (düzleştir) / `TEMPTABLE` (geçici tabloya maddeleştir) / `UNDEFINED`. Yani MySQL'de fence'i **ilan edebilirsin**; PG'de fence sana *dayatılır*.
- `ALGORITHM=TEMPTABLE` view'i **güncellenemez** kılar (`IS_UPDATABLE=NO`, `ERROR 1288`).
- `SQL SECURITY DEFINER | INVOKER` — PG'nin `security_invoker`'ının karşılığı, ve MySQL'de bu **view başına** yıllardır vardır.
- **`MATERIALIZED VIEW` yok** (`ERROR 1064`).
- Bağımlılık izleme **yok**: `DROP TABLE` sessizce geçer, view bozulur, `ERROR 1356` sorgu anında gelir.

#### 4.5 Karar özeti

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| View | ✅ | ✅ | ✅ |
| View'e yazma | ✅ otomatik | ❌ (trigger şart) | ✅ otomatik |
| `WITH CHECK OPTION` | ✅ LOCAL/CASCADED | ❌ | ✅ LOCAL/CASCADED |
| Materialized view | ✅ | ❌ | ❌ |
| Kesintisiz yenileme | ✅ `CONCURRENTLY` | — | — |
| Invoker güvenliği | ✅ PG15+ | — | ✅ `SQL SECURITY` |
| Fence'i ilan etme | ❌ (dayatılır) | ❌ | ✅ `ALGORITHM` |
| Bağımlılık izleme | ✅ katı | ❌ | ❌ |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

Tezgah: `egitim` şeması (10 kullanıcı) + `test_perf` (200K müşteri / 1M sipariş) + izole `test_m15a` şeması. Kurulum: `psql -d sql_egitim -f seed/tezgah/m15a.sql` (önkoşul `seed/perf_harness.sql`), sonra oturumda `SET search_path = test_m15a, egitim, public;`. `test_m15a.urun`, `v_aktif` ve §8'in tabloları buradan gelir, diğer view'leri örnekler kendisi kurar.

---

#### Örnek 1: View görünmezdir — plan kimliği

```sql
CREATE VIEW test_m15a.v_aktif_urun AS
  SELECT id, kategori_id, ad, fiyat, stok_adedi FROM urunler WHERE aktif = true;
```

**View üzerinden:**
```sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT ad, fiyat FROM test_m15a.v_aktif_urun WHERE fiyat > 20000;
```
```
                          QUERY PLAN                           
---------------------------------------------------------------
 Seq Scan on urunler (actual time=0.006..0.007 rows=6 loops=1)
   Filter: (aktif AND (fiyat > '20000'::numeric))
   Rows Removed by Filter: 4
   Buffers: shared hit=1
 Planning Time: 0.943 ms
 Execution Time: 0.025 ms
```

**Düz sorgu:**
```sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT ad, fiyat FROM urunler WHERE aktif = true AND fiyat > 20000;
```
```
                          QUERY PLAN                           
---------------------------------------------------------------
 Seq Scan on urunler (actual time=0.005..0.006 rows=6 loops=1)
   Filter: (aktif AND (fiyat > '20000'::numeric))
   Rows Removed by Filter: 4
   Buffers: shared hit=1
 Planning Time: 0.188 ms
 Execution Time: 0.017 ms
```

**Plan Yorumu:** İki plan **birebir aynı**. Planda `v_aktif_urun` adı **hiç geçmiyor** — rewriter view'ü tanımındaki alt sorguyla değiştirdi, planner da o alt sorguyu düzleştirip doğrudan `urunler`'i taradı. Daha da önemlisi view'in `aktif = true` predicate'i ile dışarıdan gelen `fiyat > 20000` predicate'i **tek bir `Filter` satırında birleşti**. Bu, view'in bir katman değil bir *makro* olduğunun kanıtıdır.

Depolama tarafı da aynı şeyi söyler:
```
   relname    | relkind | bayt 
--------------+---------+------
 v_aktif_urun | v       |    0
```

> **Not:** Planning Time farkı (0.94 vs 0.19 ms) view'in maliyeti değildir; ilk çağrının katalog okumasıdır (`Buffers: shared hit=75 read=2` vs `hit=65`). Tekrarda kapanır ve tek koşum olduğu için süre iddiası olarak **kullanılmamıştır**.

---

#### Örnek 2: Agrega view'e predicate itilir — "view yavaştır" folkloru

1 milyon satırı gruplayan bir view'e tek müşteri sorarsak, PG önce 1M satırı gruplayıp sonra mı filtreler?

```sql
CREATE VIEW test_m15a.v_musteri_ozet AS
  SELECT musteri_id, count(*) AS siparis_sayisi, sum(tutar) AS ciro
  FROM test_perf.siparis GROUP BY musteri_id;

EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM test_m15a.v_musteri_ozet WHERE musteri_id = 42;
```
```
 GroupAggregate  (cost=0.42..23.90 rows=1 width=44) (actual time=1.615..1.615 rows=1 loops=1)
   Buffers: shared read=8
   ->  Index Scan using siparis_musteri_id_idx on siparis  (cost=0.42..23.87 rows=5 width=10) (actual time=1.501..1.604 rows=5 loops=1)
         Index Cond: (musteri_id = 42)
         Buffers: shared read=8
 Planning Time: 0.311 ms
 Execution Time: 1.654 ms
```

**Plan Yorumu:** `Index Cond: (musteri_id = 42)` — predicate agrega view'in **içine, index'e kadar itildi**. 8 buffer, 5 satır okundu. 1 milyon satır gruplanıp sonra filtrelenmedi.

Bu neden mümkün? Çünkü `musteri_id` **`GROUP BY` anahtarıdır**. Bir grubu elemek diğer grupların agregalarını değiştiremez — gruplar bağımsızdır. Planner bunu bilir ve filtreyi aşağı indirir.

**Folklor serisinin beşinci halkası:** [M05](M05_aggregate_group_by.md) "HAVING yavaştır", [M07](M07_cte.md) "CTE fence'tir", [M09](M09_veri_butunlugu.md) "CHECK yavaşlatır", [M10b](M10b_ozel_index_tipleri.md) "LIKE '%..%' index kullanamaz" ve şimdi **"view bir katmandır, yavaşlatır."** Beşi de ölçümle kırıldı.

---

#### Örnek 3: View gerçekten fence olduğunda — window fonksiyonu

Örnek 2'nin kuralı "predicate her zaman itilir" **değildir**. Sınırı bulalım:

```sql
CREATE VIEW test_m15a.v_pencere AS
  SELECT id, musteri_id, tutar,
         row_number() OVER (ORDER BY tutar DESC) AS sira
  FROM test_perf.siparis;

EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM test_m15a.v_pencere WHERE musteri_id = 42;
```
```
 Subquery Scan on v_pencere  (cost=133148.36..163148.34 rows=5 width=22) (actual time=526.421..600.273 rows=5 loops=1)
   Filter: (v_pencere.musteri_id = 42)
   Rows Removed by Filter: 999995
   Buffers: shared hit=200 read=6203, temp read=3182 written=3196
   ->  WindowAgg  (cost=133148.36..150648.34 rows=1000000 width=22) (actual time=302.443..572.672 rows=1000000 loops=1)
         ->  Sort  (cost=133148.34..135648.34 rows=1000000 width=14) (actual time=301.888..468.711 rows=1000000 loops=1)
               Sort Key: siparis.tutar DESC
               Sort Method: external merge  Disk: 25456kB
               ->  Seq Scan on siparis  (cost=0.00..16400.00 rows=1000000 width=14) (actual time=22.109..74.218 rows=1000000 loops=1)
 Execution Time: 733.390 ms
```

**Plan Yorumu:** İşte fence. `Subquery Scan` düğümü belirdi ve `Filter` **onun üstünde** — yani 1 milyon satırın tamamı sıralandı (25 MB diske döküldü), `row_number()` hepsi için hesaplandı, sonra 999.995 tanesi atıldı.

Sebep semantiktir, kapris değil: `row_number()` **tüm satır kümesine** bağlıdır. Satırları önceden elersen hayatta kalanların sıra numarası **değişir**. Planner filtreyi aşağı itemez çünkü itmek sonucu bozar.

---

#### Örnek 4: Aynı view, `PARTITION BY` eklendi — fence kalkar

Tek kelime değişikliğiyle kural tersine döner:

```sql
CREATE VIEW test_m15a.v_pencere_bolumlu AS
  SELECT id, musteri_id, tutar,
         row_number() OVER (PARTITION BY musteri_id ORDER BY tutar DESC) AS sira
  FROM test_perf.siparis;

SET jit=off;
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM test_m15a.v_pencere_bolumlu WHERE musteri_id = 42;
```
```
 WindowAgg  (cost=23.94..24.01 rows=5 width=22) (actual time=0.360..0.375 rows=5 loops=1)
   Buffers: shared hit=11
   ->  Sort  (cost=23.92..23.94 rows=5 width=14) (actual time=0.341..0.341 rows=5 loops=1)
         Sort Key: siparis.tutar DESC
         Sort Method: quicksort  Memory: 25kB
         ->  Index Scan using siparis_musteri_id_idx on siparis  (cost=0.42..23.87 rows=5 width=14) (actual time=0.149..0.225 rows=5 loops=1)
               Index Cond: (musteri_id = 42)
 Execution Time: 0.665 ms
```

**Plan Yorumu:** `Subquery Scan` gitti, `Index Cond` geldi, buffer 6403 → 11. Çünkü `musteri_id` artık **bölümleme sütunu**: bölümler birbirinden bağımsız olduğu için bir bölümü elemek diğerlerinin `row_number()`'ını değiştirmez — Örnek 2'deki `GROUP BY` mantığının birebir aynısı.

**Süre ölçümü (üçer koşum, `SET jit=off`):**

| View | Koşum 1 | Koşum 2 | Koşum 3 |
|---|---|---|---|
| `v_pencere` (bölümsüz) | 502.243 ms | 476.729 ms | 471.434 ms |
| `v_pencere_bolumlu` | 0.098 ms | 0.088 ms | 0.081 ms |

Bantlar ayrık ve örtüşmüyor: **~5000×**.

> **Kural:** Bir view'in fence olup olmadığını tahmin etme — `EXPLAIN`'de `Subquery Scan` düğümü ve `Rows Removed by Filter` satırını ara. Fence'in sebebi neredeyse her zaman şudur: view'in dışındaki filtre, view'in **hesabını değiştirecek** olduğu için itilemez.

---

#### Örnek 5: Hangi view'e yazılabilir? — katalog söyler

```sql
SELECT table_name, is_updatable, is_insertable_into
FROM information_schema.views WHERE table_schema='test_m15a' ORDER BY table_name;
```
```
    table_name     | is_updatable | is_insertable_into 
-------------------+--------------+--------------------
 v_aktif           | YES          | YES
 v_aktif_urun      | YES          | YES
 v_musteri_ozet    | NO           | NO
 v_pencere         | NO           | NO
 v_pencere_bolumlu | NO           | NO
```

**Yorum:** Otomatik güncellenebilirlik bir tahmin değil, katalogdan okunabilen bir gerçektir. Agrega ve window içeren üç view `NO`; tek tablodan düz seçim yapan ikisi `YES`. Kural: motorun her çıktı satırını **tek bir taban satıra geri eşleyebilmesi** gerekir.

Güncellenebilir view gerçekten yazar:
```sql
UPDATE test_m15a.v_aktif SET fiyat = 550 WHERE ad='Klavye';
SELECT ad, fiyat FROM test_m15a.urun WHERE ad='Klavye';
```
```
UPDATE 1
   ad   | fiyat  
--------+--------
 Klavye | 550.00
```

---

#### Örnek 6: KAYBOLAN SATIR — `WITH CHECK OPTION` olmadan yazmak

Bu modülün en pahalı tuzağı. View `fiyat < 1000` filtreli; içine 5000 TL'lik ürün yazıyoruz:

```sql
CREATE VIEW test_m15a.v_ucuz AS
  SELECT id, ad, fiyat, satici_id FROM test_m15a.urun WHERE fiyat < 1000;

INSERT INTO test_m15a.v_ucuz (ad, fiyat, satici_id) VALUES ('Pahali Ekran', 5000, 1);
```
```
INSERT 0 1
```

**Başarı raporlandı.** Şimdi arayalım:
```sql
SELECT count(*) AS view_de FROM test_m15a.v_ucuz WHERE ad='Pahali Ekran';
SELECT id, ad, fiyat FROM test_m15a.urun WHERE ad='Pahali Ekran';
```
```
 view_de 
---------
       0

 id |      ad      |  fiyat  
----+--------------+---------
  6 | Pahali Ekran | 5000.00
```

**Yorum:** Satır **yazıldı** ama view'de **görünmüyor**. Uygulama `INSERT 0 1` aldı, sonra kendi yazdığı kaydı okuyamıyor. Bu, üretimde "kayıt kayboldu" ticket'ı olarak gelir ve saatlerce taban tabloya bakılmadan aranır.

Ve tehlikeli olan tarafı: satır **var**. Toplamlara, FK'lara, `UNIQUE` çakışmalarına dahil — sadece o view'den görünmüyor.

---

#### Örnek 7: `WITH CHECK OPTION` — aynı deney, koruma açık

```sql
CREATE VIEW test_m15a.v_ucuz_korumali AS
  SELECT id, ad, fiyat, satici_id FROM test_m15a.urun WHERE fiyat < 1000
  WITH CHECK OPTION;

INSERT INTO test_m15a.v_ucuz_korumali (ad, fiyat, satici_id) VALUES ('Pahali Ekran', 5000, 1);
```
```
ERROR:  new row violates check option for view "v_ucuz_korumali"
DETAIL:  Failing row contains (7, Pahali Ekran, 5000.00, t, 1).
```

Satırı view'den **kaçıran** `UPDATE` de reddedilir:
```sql
UPDATE test_m15a.v_ucuz_korumali SET fiyat = 9999 WHERE ad='Klavye';
```
```
ERROR:  new row violates check option for view "v_ucuz_korumali"
DETAIL:  Failing row contains (1, Klavye, 9999.00, t, 1).
```

View'in **içinde kalan** `UPDATE` geçer:
```sql
UPDATE test_m15a.v_ucuz_korumali SET fiyat = 600 WHERE ad='Klavye';
```
```
UPDATE 1
   ad   | fiyat  
--------+--------
 Klavye | 600.00
```

**Yorum:** `WITH CHECK OPTION`, view'in `WHERE` cümlesini bir **yazma kısıtına** dönüştürür. [M09](M09_veri_butunlugu.md)'un `CHECK` constraint'iyle akrabadır ama farkı önemlidir: `CHECK` tabloya *her* yoldan gelen yazımı bağlar; `WITH CHECK OPTION` yalnız **o view üzerinden** geçen yazımı bağlar. Taban tabloya doğrudan yazan biri hâlâ 5000 TL'lik satır koyabilir.

---

#### Örnek 8: `LOCAL` mi `CASCADED` mi? — sessiz güvenlik yanılsaması

İki katmanlı view kuralım: alt katman `fiyat < 1000` (korumasız), üst katman `satici_id = 1`.

```sql
CREATE VIEW test_m15a.v_alt AS
  SELECT id, ad, fiyat, satici_id FROM test_m15a.urun WHERE fiyat < 1000;

CREATE VIEW test_m15a.v_ust_local   AS SELECT * FROM test_m15a.v_alt
  WHERE satici_id = 1 WITH LOCAL CHECK OPTION;
CREATE VIEW test_m15a.v_ust_cascade AS SELECT * FROM test_m15a.v_alt
  WHERE satici_id = 1 WITH CASCADED CHECK OPTION;
```

**Test 1 — LOCAL, kendi koşulunu ihlal:**
```sql
INSERT INTO test_m15a.v_ust_local (ad,fiyat,satici_id) VALUES ('T1', 500, 9);
```
```
ERROR:  new row violates check option for view "v_ust_local"
DETAIL:  Failing row contains (8, T1, 500.00, t, 9).
```

**Test 2 — LOCAL, ALTTAKİ view'in koşulunu ihlal:**
```sql
INSERT INTO test_m15a.v_ust_local (ad,fiyat,satici_id) VALUES ('T2', 5000, 1);
```
```
INSERT 0 1
```

**Test 3 — CASCADED, aynı ihlal:**
```sql
INSERT INTO test_m15a.v_ust_cascade (ad,fiyat,satici_id) VALUES ('T3', 5000, 1);
```
```
ERROR:  new row violates check option for view "v_alt"
DETAIL:  Failing row contains (10, T3, 5000.00, t, 1).
```

**Sonuç:**
```sql
SELECT (SELECT count(*) FROM test_m15a.v_alt WHERE ad='T2') AS v_alt,
       (SELECT count(*) FROM test_m15a.v_ust_local WHERE ad='T2') AS v_ust_local,
       (SELECT count(*) FROM test_m15a.urun WHERE ad='T2') AS tablo;
```
```
 v_alt | v_ust_local | tablo 
-------+-------------+-------
     0 |           0 |     1
```

**Plan/Davranış Yorumu:** `WITH LOCAL CHECK OPTION` yazmak, **korumayı açtığını sanarken Örnek 6'daki kaybolan satır hatasını aynen üretir** — T2 tabloya girdi ve **iki view'de de görünmüyor**. `CASCADED` ise zinciri aşağı yürüdü ve hatayı ihlal edilen view'in adıyla (`v_alt`) verdi.

Çıplak `WITH CHECK OPTION` hangisi? Katalog söyler:
```sql
SELECT c.relname, c.reloptions FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='test_m15a' AND c.relkind='v' AND c.reloptions IS NOT NULL ORDER BY c.relname;
```
```
     relname     |       reloptions        
-----------------+-------------------------
 v_ucuz_korumali | {check_option=cascaded} 
 v_ust_cascade   | {check_option=cascaded} 
 v_ust_local     | {check_option=local}    
```

> **Kural:** Varsayılan `CASCADED`'dir ve **doğru varsayılandır**. `LOCAL`'i yalnızca alt katmanların kasıtlı olarak gevşek olmasını istiyorsan yaz — ve o zaman bile bunun kaybolan satır ürettiğini bilerek yaz.

---

#### Örnek 9: Matview bir tablodur — `relkind` ve boyut

```sql
CREATE MATERIALIZED VIEW test_m15a.mv_musteri_ozet AS
  SELECT musteri_id, count(*) AS siparis_sayisi, sum(tutar) AS ciro, max(tarih) AS son_siparis
  FROM test_perf.siparis GROUP BY musteri_id;
```
```
SELECT 200000
```

```sql
SELECT c.relname, c.relkind, pg_size_pretty(pg_relation_size(c.oid)) AS boyut
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='test_m15a' AND c.relname IN ('v_musteri_ozet','mv_musteri_ozet');
```
```
     relname     | relkind |  boyut  
-----------------+---------+---------
 mv_musteri_ozet | m       | 12 MB   
 v_musteri_ozet  | v       | 0 bytes 
```

**Yorum:** Aynı `SELECT`, iki nesne. Biri 0 bayt (`relkind='v'`), diğeri 12 MB (`relkind='m'`). `CREATE MATERIALIZED VIEW` çıktısının `SELECT 200000` olması da tesadüf değil — bu bir DDL değil, gerçekten 200.000 satır **yazan** bir işlemdir.

---

#### Örnek 10: Okuma maliyeti — 45× ve yapısal sebebi

**View (her seferinde 1M satırı grupla):**
```
 GroupAggregate  (cost=0.42..55514.74 rows=198936 width=44) (actual time=0.031..257.257 rows=200000 loops=1)
   Group Key: siparis.musteri_id
   Buffers: shared hit=1001421
   ->  Index Scan using siparis_musteri_id_idx on siparis  (actual time=0.014..136.419 rows=1000000 loops=1)
         Buffers: shared hit=1001421
 Execution Time: 262.227 ms
```

**Matview (hazır 200K satırı oku):**
```
 Seq Scan on mv_musteri_ozet  (cost=0.00..3047.04 rows=157504 width=48) (actual time=0.005..8.389 rows=200000 loops=1)
   Buffers: shared hit=1472
```

**Süre ölçümü (üçer koşum, `SET jit=off`, `TIMING OFF`):**

| Kaynak | Koşum 1 | Koşum 2 | Koşum 3 |
|---|---|---|---|
| `v_musteri_ozet` (view) | 216.123 ms | 221.065 ms | 217.971 ms |
| `mv_musteri_ozet` (matview) | 4.839 ms | 4.907 ms | 4.937 ms |

**Plan Yorumu:** Bantlar ayrık: **~45×**. Ama asıl kanıt süre değil, **buffer**: 1.001.421 vs 1.472 → **680×**. Bu yapısal bir ölçüdür ([M12](M12_window_functions.md) dersi: yapısal iddia tek koşumla yazılabilir, süre iddiası asla) ve farkın *nereden* geldiğini söyler — matview 1 milyon satıra hiç dokunmuyor, çünkü onlar zaten özetlenmiş halde diskte.

---

#### Örnek 11: Bedelin adı — bayatlık

```sql
SELECT 'view' AS kaynak, * FROM test_m15a.v_musteri_ozet WHERE musteri_id=42
UNION ALL SELECT 'matview', musteri_id, siparis_sayisi, ciro FROM test_m15a.mv_musteri_ozet WHERE musteri_id=42;
```
```
 kaynak  | musteri_id | siparis_sayisi |         ciro          
---------+------------+----------------+-----------------------
 view    |         42 |              5 | 1233.9500000000000000
 matview |         42 |              5 | 1233.9500000000000000
```

Taban tabloya yeni sipariş:
```sql
INSERT INTO test_perf.siparis (id, musteri_id, tutar, tarih) VALUES (1000001, 42, 12345.67, DATE '2026-07-28');
```

Aynı sorgu:
```
 kaynak  | musteri_id | siparis_sayisi |          ciro          
---------+------------+----------------+------------------------
 view    |         42 |              6 | 13579.6200000000000000
 matview |         42 |              5 |  1233.9500000000000000
```

**Yorum:** Aynı soru, iki cevap. View gerçeği söylüyor (6 sipariş / 13.579,62), matview eski gerçeği (5 / 1.233,95). Matview kullanan her sistem, bu farkın **kabul edilebilir olduğu** bir iş kararı vermiş olmak zorundadır. "Ciro paneli 15 dakika geride olabilir" bir karardır; "hesap bakiyesi 15 dakika geride olabilir" değildir.

```sql
REFRESH MATERIALIZED VIEW test_m15a.mv_musteri_ozet;
SELECT * FROM test_m15a.mv_musteri_ozet WHERE musteri_id=42;
```
```
REFRESH MATERIALIZED VIEW
 musteri_id | siparis_sayisi |          ciro          | son_siparis 
------------+----------------+------------------------+-------------
         42 |              6 | 13579.6200000000000000 | 2026-07-28
```

---

#### Örnek 12: `CONCURRENTLY`'nin ön şartı

```sql
REFRESH MATERIALIZED VIEW CONCURRENTLY test_m15a.mv_musteri_ozet;
```
```
ERROR:  cannot refresh materialized view "test_m15a.mv_musteri_ozet" concurrently
HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
```

**Yorum:** Bu keyfi bir kısıt değil, **algoritmanın gereğidir**. İkinci ön şart: matview **dolu** olmalıdır — `WITH NO DATA` ile kurulmuş (hiç doldurulmamış) bir matview `CONCURRENTLY` ile yenilenemez, ilk doldurma düz `REFRESH` ile yapılır. `CONCURRENTLY` eski içerikle yeni içeriği **satır satır eşleştirip farkı uygular**; eşleştirme için her satırı tekil olarak tanımlayan bir anahtar gerekir. Örnek 15 bunu sayaçla kanıtlayacak.

```sql
CREATE UNIQUE INDEX mv_ozet_pk ON test_m15a.mv_musteri_ozet (musteri_id);
```

---

#### Örnek 13: [M14](M14_kilitler_deadlock.md)'ün ölçülmemiş iddiası — REFRESH hangi kilidi alır?

[M14](M14_kilitler_deadlock.md) §4.2'de `REFRESH ... CONCURRENTLY = EXCLUSIVE` iddiası **belgeye dayanıyordu ve ölçülmemişti**. Burada ölçülüyor.

**A oturumu düz REFRESH tutarken `pg_locks`:**
```sql
BEGIN; REFRESH MATERIALIZED VIEW test_m15a.mv_musteri_ozet; SELECT pg_sleep(6); COMMIT;
-- (B oturumundan)
SELECT l.mode, l.granted, c.relname FROM pg_locks l JOIN pg_class c ON c.oid=l.relation
WHERE c.relname IN ('mv_musteri_ozet','mv_ozet_pk') ORDER BY c.relname, l.mode;
```
```
        mode         | granted |     relname     
---------------------+---------+-----------------
 AccessExclusiveLock | t       | mv_musteri_ozet
 ExclusiveLock       | t       | mv_musteri_ozet
 ShareLock           | t       | mv_musteri_ozet
 AccessExclusiveLock | t       | mv_ozet_pk
```

**A oturumu `CONCURRENTLY` tutarken:**
```
       mode       | granted |     relname     
------------------+---------+-----------------
 AccessShareLock  | t       | mv_musteri_ozet
 ExclusiveLock    | t       | mv_musteri_ozet
 RowExclusiveLock | t       | mv_musteri_ozet
 AccessShareLock  | t       | mv_ozet_pk
 RowExclusiveLock | t       | mv_ozet_pk
```

**Yorum:** [M14](M14_kilitler_deadlock.md)'ün iddiası **doğrulandı**:

| Komut | En güçlü kilit |
|---|---|
| `REFRESH MATERIALIZED VIEW` | **`ACCESS EXCLUSIVE`** |
| `REFRESH MATERIALIZED VIEW CONCURRENTLY` | **`EXCLUSIVE`** |

`CONCURRENTLY`'nin ayrıca `RowExclusiveLock` alması da bilgi taşıyor: bu komut matview'e **satır yazıyor** (`INSERT`/`DELETE`), yani onu bir tablo gibi güncelliyor. Düz REFRESH'te bu yok — o tabloyu **baştan yazıyor**.

---

#### Örnek 14: Kilidin davranışsal sonucu — [M14](M14_kilitler_deadlock.md) matrisinin öngörüsü

[M14](M14_kilitler_deadlock.md)'ün 64 hücrelik matrisi şunu söyler: `EXCLUSIVE` yalnızca `ACCESS SHARE` ile uyumludur; `ACCESS EXCLUSIVE` hiçbir şeyle uyumlu değildir. Düz `SELECT` `ACCESS SHARE` alır. Öngörü: **`CONCURRENTLY` sırasında SELECT çalışmalı, düz REFRESH sırasında engellenmeli.**

**Deney 1 — düz REFRESH sırasında SELECT:**
```sql
SET lock_timeout='2s'; SELECT count(*) FROM test_m15a.mv_musteri_ozet;
```
```
ERROR:  canceling statement due to lock timeout
```

**Deney 2 — `CONCURRENTLY` sırasında SELECT:**
```
 count  
--------
 200000
```

**Yorum:** Öngörü tuttu. Aynı komut, aynı veri, tek kelime fark: biri paneli **tamamen kapatıyor**, diğeri hiç dokunmuyor. [M14](M14_kilitler_deadlock.md)'ün matrisi burada tahmin aracı olarak çalıştı — teori önce yazıldı, ölçüm sonra doğruladı.

**Bedeli (üçer koşum, duvar saati):**

| Komut | Koşum 1 | Koşum 2 | Koşum 3 |
|---|---|---|---|
| `REFRESH` | 0.36 s | 0.37 s | 0.37 s |
| `REFRESH ... CONCURRENTLY` | 0.94 s | 0.95 s | 0.93 s |

Bantlar ayrık: `CONCURRENTLY` **~2.6× yavaş**. Kesintisizlik bedavaya gelmiyor.

---

#### Örnek 15: `CONCURRENTLY` yalnız DEĞİŞENİ yazar — diferansiyel yenileme

`CONCURRENTLY` neden yavaş, ve neden UNIQUE index istiyor? Sayaçlar söylüyor.

**Taban tabloda 3 müşteri değişti, sonra `CONCURRENTLY`:**
```sql
SELECT pg_stat_reset_single_table_counters('test_m15a.mv_musteri_ozet'::regclass);
INSERT INTO test_perf.siparis VALUES (1000002,7,10,'2026-07-28'),(1000003,8,10,'2026-07-28'),(1000004,9,10,'2026-07-28');
REFRESH MATERIALIZED VIEW CONCURRENTLY test_m15a.mv_musteri_ozet;
SELECT n_tup_ins, n_tup_upd, n_tup_del, n_dead_tup FROM pg_stat_user_tables WHERE relname='mv_musteri_ozet';
```
```
 n_tup_ins | n_tup_upd | n_tup_del | n_dead_tup 
-----------+-----------+-----------+------------
         3 |         0 |         3 |          3
```

**Hiçbir şey değişmemişken düz REFRESH:**
```
 n_tup_ins | n_tup_upd | n_tup_del | n_dead_tup 
-----------+-----------+-----------+------------
    200000 |         0 |         0 |          0
```

**Yorum:** İki bambaşka strateji, sayılarla:

| | `CONCURRENTLY` | Düz `REFRESH` |
|---|---|---|
| Yazılan satır | **tam olarak fark kadar** (3 ins + 3 del) | **her zaman hepsi** (200.000) |
| Ölü satır | fark kadar (3) → `VACUUM` gerektirir | **0** (yeni heap'e yazar, eskisini atar) |
| Kilit | `EXCLUSIVE` | `ACCESS EXCLUSIVE` |
| Süre | 0.93–0.95 s | 0.36–0.37 s |

Bu tablo `CONCURRENTLY`'nin neden yavaş olduğunu da açıklıyor: 3 satırlık farkı **bulmak** için 200.000 satırı geçici bir tabloya üretip eskisiyle karşılaştırması gerekiyor. Ve fark uygulaması `DELETE`+`INSERT` olduğu için **[M13b](M13b_mvcc_icten_disa.md)'nin ölü satırlarını üretiyor** — sık `CONCURRENTLY` yenilenen büyük bir matview şişer ve `VACUUM` ister. Düz `REFRESH` bu sorunu hiç yaşamaz çünkü her seferinde temiz bir heap yazar.

> **Not:** Taban veride hiçbir değişiklik yokken `CONCURRENTLY` çalıştırıldığında `n_dead_tup` **0** ölçüldü — fark boşsa hiçbir satır yazılmıyor. Şişme, yenileme sıklığıyla değil **değişim hacmiyle** orantılıdır.

---

#### Örnek 16: Matview'in asıl sebebi — index

```sql
CREATE INDEX ON test_m15a.v_musteri_ozet (musteri_id);
```
```
ERROR:  cannot create index on relation "v_musteri_ozet"
DETAIL:  This operation is not supported for views.
```

```sql
CREATE INDEX mv_ozet_ciro ON test_m15a.mv_musteri_ozet (ciro DESC);
```

**En yüksek cirolu 5 müşteri — matview:**
```
 Limit  (cost=0.42..0.70 rows=5 width=10) (actual time=0.022..0.045 rows=5 loops=1)
   Buffers: shared hit=5 read=3
   ->  Index Scan using mv_ozet_ciro on mv_musteri_ozet  (actual time=0.021..0.043 rows=5 loops=1)
```

**Aynı sorgu — view:**
```
 Limit  (cost=58308.35..58308.36 rows=5 width=36) (actual time=315.651..315.654 rows=5 loops=1)
   Buffers: shared hit=1001428
   ->  Sort  (cost=58308.35..58805.69 rows=198936 width=36) (actual time=315.650..315.652 rows=5 loops=1)
         Sort Key: v_musteri_ozet.ciro DESC
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Subquery Scan on v_musteri_ozet  (actual time=0.036..296.319 rows=200000 loops=1)
```

**Plan Yorumu:** **8 buffer vs 1.001.428 buffer.** Matview'in varlık sebebi budur ve "hızlı okuma"dan daha derindir: bir view **türetilmiş** bir sonuçtur ve türetilmiş sonuçlara index kurulamaz. Matview onu fiziksel hale getirdiği anda [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)'nin bütün cephaneliği (B-tree, kısmi index, `INCLUDE`, ifade index'i) **agrega sonucu üzerinde** kullanılabilir hale gelir.

Bu, [M10a](M10a_btree_secim_stratejisi.md)'nın "en büyük kazanç `ORDER BY` + `LIMIT`'te" kuralının doğrudan uygulanışıdır: `ciro DESC` üzerinde index olduğu için `Sort` düğümü tamamen kalktı.

---

#### Örnek 17: `security_invoker` — view bir yetki köprüsüdür

```sql
CREATE ROLE m15a_analist LOGIN;
GRANT USAGE ON SCHEMA test_m15a TO m15a_analist;
CREATE VIEW test_m15a.v_definer AS SELECT id, ad, fiyat FROM test_m15a.urun;
CREATE VIEW test_m15a.v_invoker WITH (security_invoker = true) AS SELECT id, ad, fiyat FROM test_m15a.urun;
GRANT SELECT ON test_m15a.v_definer, test_m15a.v_invoker TO m15a_analist;
```

Analistin taban tabloda yetkisi **yok**:
```sql
SELECT has_table_privilege('m15a_analist','test_m15a.urun','SELECT');
```
```
 f
```

**Üç erişim denemesi:**
```sql
SET ROLE m15a_analist; SELECT count(*) FROM test_m15a.v_definer;   -- varsayilan
SET ROLE m15a_analist; SELECT count(*) FROM test_m15a.v_invoker;   -- security_invoker=true
SET ROLE m15a_analist; SELECT count(*) FROM test_m15a.urun;        -- dogrudan
```
```
 count 
-------
     4

ERROR:  permission denied for table urun

ERROR:  permission denied for table urun
```

**Yorum:** Varsayılan view, taban tabloda **hiç yetkisi olmayan** kullanıcıya 4 satır okuttu. Bu bir hata değil, **tasarım**: view'in tanımı sahibinin yetkisiyle çalışır. Bu sayede view bir **yetki köprüsü** olur — sütun maskeleme ve satır filtreleme için birincil araçtır (§8).

Ama aynı özellik, farkında olmadan kurulmuş bir view'i bir **veri sızıntısına** çevirir. `security_invoker = true` köprüyü kapatır: view artık çağıranın yetkisiyle çalışır ve doğrudan erişimle **aynı** hatayı verir.

> **Devir:** Bu farkın RLS ile birleşimi ve `SECURITY DEFINER` fonksiyonlardaki `search_path` sabitlemesi **[M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)**'nın konusudur. [M15a](M15a_view_materialized_view.md) temel farkı ölçtü; [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) savunmayı kurar.

---

#### Örnek 18: Matview'de güvenlik seçeneği YOK

```sql
CREATE MATERIALIZED VIEW test_m15a.mv_sec WITH (security_invoker = true) AS SELECT id, isim FROM egitim.kullanicilar;
```
```
ERROR:  unrecognized parameter "security_invoker"
```

```sql
CREATE MATERIALIZED VIEW test_m15a.mv_kul AS SELECT id, isim, rol FROM egitim.kullanicilar;
ALTER MATERIALIZED VIEW test_m15a.mv_kul ENABLE ROW LEVEL SECURITY;
```
```
SELECT 10
ERROR:  ALTER action ENABLE ROW SECURITY cannot be performed on relation "mv_kul"
DETAIL:  This operation is not supported for materialized views.
```

```sql
GRANT SELECT ON test_m15a.mv_kul TO m15a_analist;
SET ROLE m15a_analist; SELECT count(*) FROM test_m15a.mv_kul;
```
```
 count 
-------
    10
```

**Yorum — ve bu ciddi bir üretim riskidir:** Matview `security_invoker` **desteklemez** ve RLS **kabul etmez**. Yani her matview zorunlu olarak:
1. bir **yetki köprüsüdür** (kapatma seçeneği yok), ve
2. verinin **fiziksel bir kopyasıdır**.

Sonuç: RLS ile satır bazında koruduğun bir tabloyu maddeleştirirsen, **korumayı maddeleştirmiş olmazsın** — `SELECT` yetkisi olan herkes kopyanın tamamını görür. Hassas veride matview kurmadan önce hangi satırların/sütunların kopyaya gireceğine karar vermek zorundasın; koruma **yenileme sorgusunun `WHERE`'ine** yazılmalıdır, sonradan eklenemez.

[M13b](M13b_mvcc_icten_disa.md)'nin `pageinspect` dersiyle aynı aile: veriyi bir yere **kopyalamak**, oradaki erişim kontrolünü kopyalamaz.

---

#### Örnek 19: MySQL — fence'i ilan edebildiğin tek motor [MySQL]

PG'de fence sana *dayatılır* (Örnek 3). MySQL'de **seçersin**:

```sql
CREATE ALGORITHM=MERGE     VIEW v_merge     AS SELECT id,ad,fiyat,satici_id FROM urun WHERE fiyat<1000;
CREATE ALGORITHM=TEMPTABLE VIEW v_temptable AS SELECT id,ad,fiyat,satici_id FROM urun WHERE fiyat<1000;
```

**`MERGE` planı:**
```
        table: urun
         type: ALL
         rows: 3
        Extra: Using where
```

**`TEMPTABLE` planı:**
```
  select_type: PRIMARY
        table: <derived2>
         rows: 2
...
  select_type: DERIVED
        table: urun
         rows: 3
```

**Plan Yorumu:** `MERGE`'de tablo doğrudan `urun` — PG'nin rewriter'ıyla aynı davranış. `TEMPTABLE`'da `<derived2>` ve ayrı bir `DERIVED` satırı belirdi: view geçici bir tabloya maddeleştirildi. Bu, PG'nin `Subquery Scan`'inin MySQL'deki karşılığıdır — farkı, **sen istediğin için** oluşmasıdır.

Bedeli var:
```sql
UPDATE v_temptable SET fiyat=555 WHERE ad='Klavye';
```
```
ERROR 1288 (HY000): The target table v_temptable of the UPDATE is not updatable
```

Katalog:
```sql
SELECT TABLE_NAME, IS_UPDATABLE, CHECK_OPTION, SECURITY_TYPE FROM information_schema.VIEWS WHERE TABLE_SCHEMA='test_m15a';
```
```
+-----------------+--------------+--------------+---------------+
| TABLE_NAME      | IS_UPDATABLE | CHECK_OPTION | SECURITY_TYPE |
+-----------------+--------------+--------------+---------------+
| v_merge         | YES          | NONE         | DEFINER       |
| v_temptable     | NO           | NONE         | DEFINER       |
| v_ucuz          | YES          | NONE         | DEFINER       |
| v_ucuz_korumali | YES          | CASCADED     | DEFINER       |
+-----------------+--------------+--------------+---------------+
```

**MySQL'in geri kalanı PG ile uyumlu:** kaybolan satır aynı şekilde oluşuyor (`view_de=0, tabloda=1`), `WITH CHECK OPTION` çalışıyor (`ERROR 1369 CHECK OPTION failed`), varsayılan `CASCADED`, varsayılan güvenlik `DEFINER`. Ayrılık matview'de:
```sql
CREATE MATERIALIZED VIEW mv_test AS SELECT satici_id, count(*) c FROM urun GROUP BY satici_id;
```
```
ERROR 1064 (42000): You have an error in your SQL syntax; ... near 'MATERIALIZED VIEW mv_test ...'
```

**Dürüst red** — [M12](M12_window_functions.md)'nin `GROUPS`/`EXCLUDE` davranışıyla aynı sınıf, [M09](M09_veri_butunlugu.md)'un `ON DELETE SET DEFAULT` sessiz kabulünün tersi.

---

#### Örnek 20: SQLite — view'ler salt okunur [SQLite]

```sql
CREATE VIEW v_ucuz AS SELECT id,ad,fiyat,satici_id FROM urun WHERE fiyat<1000;
INSERT INTO v_ucuz (ad,fiyat,satici_id) VALUES ('X',100,1);
```
```
Parse error near line 1: cannot modify v_ucuz because it is a view
```
```sql
UPDATE v_ucuz SET fiyat=1 WHERE ad='Klavye';
```
```
Parse error near line 1: cannot modify v_ucuz because it is a view
```
```sql
CREATE VIEW v_k AS SELECT id,ad,fiyat FROM urun WHERE fiyat<1000 WITH CHECK OPTION;
```
```
Parse error near line 1: near "WITH": syntax error
```
```sql
CREATE MATERIALIZED VIEW mv AS SELECT satici_id, count(*) FROM urun GROUP BY satici_id;
```
```
Parse error near line 1: near "MATERIALIZED": syntax error
```

**Ama düzleştirme PG ile aynı çalışıyor:**
```sql
EXPLAIN QUERY PLAN SELECT * FROM v_ucuz WHERE fiyat > 400;
EXPLAIN QUERY PLAN SELECT id,ad,fiyat,satici_id FROM urun WHERE fiyat<1000 AND fiyat>400;
```
```
QUERY PLAN
`--SEARCH urun USING INDEX i_fiyat (fiyat>? AND fiyat<?)
--- duz ---
QUERY PLAN
`--SEARCH urun USING INDEX i_fiyat (fiyat>? AND fiyat<?)
```

**Plan Yorumu:** İki plan birebir aynı ve iki aralık predicate'i **tek bir index aramasında** birleşti — Örnek 1'in SQLite'taki tekrarı. Yani "view saklanan sorgudur" tezi **üç motorda da** doğrulandı; ayrıldıkları yer yazma ve maddeleştirme tarafı.

Matview yerine taşınabilir desen:
```sql
CREATE TABLE mv_satici AS SELECT satici_id, count(*) AS adet, sum(fiyat) AS toplam FROM urun GROUP BY satici_id;
SELECT * FROM mv_satici;
```
```
1|2|800
2|1|800
```
Tazelemesi **senin sorumluluğundadır** — `REFRESH` yok. Otomatikleştirmek trigger ister ([M15b](M15b_trigger_plpgsql.md)).

---

#### Örnek 21: Bağımlılık izleme — PG yalnız, diğer ikisi bomba bırakıyor

Aynı deney, üç motor: bağımlı view varken taban tabloyu düşür.

**PostgreSQL:**
```sql
DROP TABLE test_m15a.urun;
```
```
ERROR:  cannot drop table test_m15a.urun because other objects depend on it
DETAIL:  view test_m15a.v_aktif depends on table test_m15a.urun
view test_m15a.v_ucuz depends on table test_m15a.urun
...
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```
Sütun düşürmek de engellenir:
```
ERROR:  cannot drop column barkod of table test_m15a.urun because other objects depend on it
DETAIL:  view test_m15a.v_yildiz depends on column barkod of table test_m15a.urun
```

**MySQL:**
```sql
DROP TABLE urun;        -- SESSIZCE GECER
SELECT * FROM v_ucuz;
```
```
ERROR 1356 (HY000): View 'test_m15a.v_ucuz' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
```
View hâlâ katalogda:
```
+-----------------+
| TABLE_NAME      |
+-----------------+
| v_merge         |
| v_temptable     |
| v_ucuz          |
| v_ucuz_korumali |
+-----------------+
```
Teşhis aracı:
```sql
CHECK TABLE v_ucuz;
```
```
| test_m15a.v_ucuz | check | Error    | View ... references invalid table(s) ... |
| test_m15a.v_ucuz | check | error    | Corrupt                                  |
```

**SQLite:**
```sql
DROP TABLE urun; SELECT 'DROP gecti';
```
```
DROP gecti
```
```sql
SELECT * FROM v_ucuz;
```
```
Parse error near line 1: no such table: main.urun
```

**Yorum — ve bu bir taşıma tuzağıdır:** PG hatayı **DDL anında** verir; MySQL ve SQLite **sorgu anında** verir. Yani MySQL'de yeşil geçen bir migration, arkasında sessizce bozulmuş view'ler bırakır ve fatura üretimde, ilk sorguda gelir.

Aynı sınıfın ikinci örneği — sütun yeniden adlandırma:
```sql
-- MySQL
ALTER TABLE urun RENAME COLUMN ad TO urun_basligi;   -- gecti
SELECT * FROM v_api;
```
```
ERROR 1356 (HY000): View 'test_m15a.v_api' references invalid table(s) or column(s) ...
```

PG'de aynı işlem view tanımını **kendiliğinden yeniden yazar** ve hiçbir şey bozulmaz (§10.2). Bu, [M09](M09_veri_butunlugu.md)'un "sözdizimi kabulü ≠ semantik uygulaması" kuralının DDL'deki karşılığıdır: **DDL kabulü ≠ referans geçerliliği.**

**MySQL'de savunma:** Şema göçünden sonra tüm view'leri denetle —
```sql
SELECT CONCAT('CHECK TABLE ', TABLE_NAME, ';') FROM information_schema.VIEWS WHERE TABLE_SCHEMA = DATABASE();
```

---

#### Örnek 22: `REFRESH` istatistik toplamaz — tahmin hatası join'i bozuyor

Autovacuum kapalı, hiç `ANALYZE` görmemiş taze bir matview:

```sql
CREATE MATERIALIZED VIEW test_m15a.mv_taze WITH (autovacuum_enabled=false) AS
  SELECT musteri_id, count(*) AS adet, sum(tutar) AS ciro FROM test_perf.siparis GROUP BY musteri_id;

SET jit=off;
EXPLAIN (ANALYZE, TIMING OFF) SELECT * FROM test_m15a.mv_taze WHERE ciro > 5000;
```
```
 Seq Scan on mv_taze  (cost=0.00..3088.00 rows=48213 width=44) (actual rows=1 loops=1)
   Filter: (ciro > '5000'::numeric)
```
```sql
SELECT last_analyze, last_autoanalyze FROM pg_stat_user_tables WHERE relname='mv_taze';
```
```
 last_analyze | last_autoanalyze 
--------------+------------------
              | 
```

**Tahmin 48.213, gerçek 1.** İkisi de `NULL` — ne `CREATE` ne `REFRESH` istatistik topluyor.

Elle `ANALYZE`:
```
 Seq Scan on mv_taze  (cost=0.00..3780.00 rows=20 width=18) (actual rows=1 loops=1)
```

**Şimdi [M11](M11_query_planner_explain.md)'in kuralı: hata ağaçta yukarı katlanıyor mu?**

```sql
EXPLAIN (ANALYZE, TIMING OFF)
SELECT m.id FROM test_perf.musteri m JOIN test_m15a.mv_taze v ON v.musteri_id=m.id WHERE v.ciro>5000;
```

**İstatistik yokken:**
```
 Hash Join  (cost=6754.00..11128.56 rows=48213 width=4) (actual rows=1 loops=1)
   Hash Cond: (v.musteri_id = m.id)
   ->  Seq Scan on mv_taze v  (cost=0.00..3088.00 rows=48213 width=4) (actual rows=1 loops=1)
         Rows Removed by Filter: 199999
   ->  Hash  (cost=3472.00..3472.00 rows=200000 width=4) (actual rows=200000 loops=1)
         Buckets: 262144  Batches: 2  Memory Usage: 5574kB
```

**`ANALYZE` sonrası:**
```
 Gather  (cost=1000.42..3808.24 rows=20 width=4) (actual rows=1 loops=1)
   Workers Planned: 1
   ->  Nested Loop  (cost=0.42..2806.24 rows=12 width=4) (actual rows=0 loops=2)
         ->  Parallel Seq Scan on mv_taze v  (cost=0.00..2750.59 rows=12 width=4) (actual rows=0 loops=2)
```

**Plan Yorumu:** Yaprakta 48.213 vs 1 hatası, üstteki düğümde **join algoritmasını değiştirdi**. İstatistik yokken planner 48.213 satır bekleyip `Hash Join` seçti ve 200.000 satırlık bir hash tablosu kurdu — `Batches: 2`, yani **diske döküldü**. İstatistikle birlikte `Nested Loop`'a geçti ve hash tablosunu hiç kurmadı.

Bu, [M11](M11_query_planner_explain.md)'in "tahmin hatası ağaçta yukarı doğru katlanır" kuralının ve [M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md)'nin join algoritması seçiminin matview bağlamındaki birleşimidir. Ve düzeltmesi tek satırdır:

```sql
REFRESH MATERIALIZED VIEW CONCURRENTLY mv;
ANALYZE mv;                                  -- BU SATIR OLMADAN yenileme YARIM
```

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

```sql
CREATE VIEW test_m15a.lab_v AS
  SELECT musteri_id, count(*) AS adet FROM test_perf.siparis GROUP BY musteri_id;

EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM test_m15a.lab_v WHERE musteri_id = 42;
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM test_m15a.lab_v WHERE adet > 3;
```

**Gözlemlenecek:** İki sorgu da aynı view'e gidiyor ama planları farklı olacak. Birinci sorguda `Index Cond` göreceksin (predicate `GROUP BY` anahtarında → itilebilir). İkincide `Filter` agreganın **üstünde** kalacak (predicate agrega **sonucunda** → itilemez, çünkü `adet` ancak gruplama bittikten sonra vardır).

**Soru:** Bu, `WHERE` ile `HAVING` arasındaki farkın ([M05](M05_aggregate_group_by.md)) view'e yansımasıdır. Neden?

---

#### SV2 — Modifiye Et & Hipotez Kur

Örnek 3 ve 4'ü kendi verinle tekrarla. Önce **tahmin yaz**, sonra koştur:

```sql
-- A
CREATE VIEW lab_w1 AS SELECT id, musteri_id, tutar,
  rank() OVER (ORDER BY tutar DESC) r FROM test_perf.siparis;
-- B
CREATE VIEW lab_w2 AS SELECT id, musteri_id, tutar,
  rank() OVER (PARTITION BY musteri_id ORDER BY tutar DESC) r FROM test_perf.siparis;
-- C
CREATE VIEW lab_w3 AS SELECT id, musteri_id, tutar,
  sum(tutar) OVER (PARTITION BY musteri_id) t FROM test_perf.siparis;
```

Üçüne de `WHERE musteri_id = 42` uygula.

**Hipotez kur:** Hangilerinde `Subquery Scan` çıkacak? Neden? `C`'de window fonksiyonu `ORDER BY` içermiyor — bu sonucu değiştirir mi?

**Sonra koştur ve karşılaştır.** Tahminin tutmadıysa, planın hangi satırı seni yanılttı?

---

#### SV3 — Sıfırdan Yaz

**Gereksinim:** `test_m15a.urun` tablosunda satıcı 1'in kendi ürünlerini yönetebileceği bir view yaz. View şunları **garanti etmeli**:
1. Satıcı 1 yalnızca kendi ürünlerini görebilir.
2. Başka bir satıcı adına ürün **ekleyemez**.
3. Kendi ürününü başka satıcıya **devredemez**.
4. Başkasının ürününü silemez.

**Çözüm ve doğrulama:**
```sql
CREATE VIEW test_m15a.v_satici1_urun AS
  SELECT id, ad, fiyat, satici_id FROM test_m15a.urun WHERE satici_id = 1
  WITH CASCADED CHECK OPTION;
```

```sql
-- 1) kendi urununu ekleyebilir
INSERT INTO test_m15a.v_satici1_urun (ad,fiyat,satici_id) VALUES ('Kulaklik',450,1) RETURNING id,ad,satici_id;
```
```
 id |    ad    | satici_id 
----+----------+-----------
 11 | Kulaklik |         1
INSERT 0 1
```
```sql
-- 2) baskasinin adina ekleyemez
INSERT INTO test_m15a.v_satici1_urun (ad,fiyat,satici_id) VALUES ('Sahte',450,2);
```
```
ERROR:  new row violates check option for view "v_satici1_urun"
DETAIL:  Failing row contains (12, Sahte, 450.00, t, 2, null).
```
```sql
-- 3) devredemez
UPDATE test_m15a.v_satici1_urun SET satici_id=2 WHERE ad='Kulaklik';
```
```
ERROR:  new row violates check option for view "v_satici1_urun"
DETAIL:  Failing row contains (11, Kulaklik, 450.00, t, 2, null).
```
```sql
-- 4) baskasinin urununu silemez
DELETE FROM test_m15a.v_satici1_urun WHERE ad='Webcam';
```
```
DELETE 0
```

**Dikkat edilecek:** 4. madde için ayrıca bir şey yazmadık — view'in `WHERE`'i okuma tarafını zaten filtrelediği için `DELETE` hiçbir satır bulamadı (`DELETE 0`). 2 ve 3 ise `WITH CHECK OPTION` olmadan **sessizce geçerdi**. Yani okuma korumasını view filtresi, yazma korumasını `CHECK OPTION` sağlar — **ikisi ayrı mekanizmadır**.

---

#### SV4 — Üretim Senaryosu **(ZORUNLU — bu tamamlanmadan [M15b](M15b_trigger_plpgsql.md)'ye geçme)**

**Gereksinim:** Günde 4000 kez açılan bir yönetim paneli için "en çok ciro yapan müşteriler" widget'ı. Kısıtlar:
- Panel sorgusu **10 ms altında** olmalı.
- Veri en fazla **15 dakika** geride olabilir.
- Yenileme sırasında panel **hiçbir zaman** hata almamalı.

**Çözüm:**
```sql
CREATE MATERIALIZED VIEW test_m15a.mv_panel AS
  SELECT s.musteri_id, count(*) AS siparis, sum(s.tutar) AS ciro, max(s.tarih) AS son
  FROM test_perf.siparis s GROUP BY s.musteri_id;

CREATE UNIQUE INDEX mv_panel_pk   ON test_m15a.mv_panel (musteri_id);  -- CONCURRENTLY icin ZORUNLU
CREATE INDEX        mv_panel_ciro ON test_m15a.mv_panel (ciro DESC);   -- panel sorgusu icin
ANALYZE test_m15a.mv_panel;                                            -- REFRESH bunu YAPMAZ (Ornek 22)
```

**Panel sorgusu:**
```sql
EXPLAIN (ANALYZE, BUFFERS, TIMING OFF)
SELECT musteri_id, ciro FROM test_m15a.mv_panel ORDER BY ciro DESC LIMIT 5;
```
```
 Limit  (cost=0.42..0.70 rows=5 width=10) (actual rows=5 loops=1)
   Buffers: shared hit=5 read=3
   ->  Index Scan using mv_panel_ciro on mv_panel  (cost=0.42..11091.85 rows=200000 width=10) (actual rows=5 loops=1)
```

**Kesintisizlik testi** — yenileme sürerken paneli üç kez sorgula (`lock_timeout='2s'`):
```
  panel sorgusu 1: 200000
  panel sorgusu 2: 200000
  panel sorgusu 3: 200000
```

**Savun:** Üç kısıt da karşılandı — 8 buffer'lık `Index Scan`, 15 dakikalık cron ile `CONCURRENTLY` yenileme, ve yenileme boyunca sıfır hata. Düz `REFRESH` seçseydin üçüncü kısıt **her yenilemede** ihlal edilecekti (Örnek 14).

**Ek soru:** Yenileme aralığını 15 dakikadan 10 saniyeye indirmek isteseydin ne değişirdi? (İpucu: Örnek 15'in ölü satır tablosu ve Örnek 14'ün 0.93 s'si.)

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — `WITH CHECK OPTION`'sız yazılabilir view

**Yanlış:**
```sql
CREATE VIEW v_ucuz AS SELECT * FROM urun WHERE fiyat < 1000;
INSERT INTO v_ucuz (ad,fiyat,satici_id) VALUES ('Pahali Ekran',5000,1);   -- INSERT 0 1
```
**Neden yanlış:** Satır yazılır ama view'de görünmez (Örnek 6: view 0, tablo 1). Uygulama başarı alır, sonra kendi kaydını bulamaz.
**Doğrusu:** View'e yazılacaksa `WITH CHECK OPTION` **zorunludur**. Yazılmayacaksa `GRANT` ile yazma yetkisini kapat.

---

#### T2 — `WITH LOCAL CHECK OPTION`'ı "koruma" sanmak

**Yanlış:** İç içe view zincirinde `LOCAL` yazmak.
**Neden yanlış:** Örnek 8'de `LOCAL`, alt view'in koşulunu ihlal eden T2 satırının geçmesine izin verdi — ve satır **iki view'de de görünmez** oldu. Yani koruma açıkken tam olarak T1'in hatası üretildi.
**Doğrusu:** `CASCADED` (varsayılan). `LOCAL`'i yalnız bilinçli bir istisna olarak yaz.
**Kanıt:** `v_alt=0, v_ust_local=0, tablo=1`.

---

#### T3 — `SELECT *` ile view kurmak

**Yanlış:**
```sql
CREATE VIEW v_yildiz AS SELECT * FROM urun;
ALTER TABLE urun ADD COLUMN barkod text;
SELECT * FROM v_yildiz;   -- barkod YOK
```
**Neden yanlış:** PG yıldızı **yaratma anında açar** ve sabitler. Saklanan tanım:
```
 SELECT id, ad, fiyat, aktif, satici_id FROM test_m15a.urun;
```
Yeni sütun view'e **asla** girmez. Beklenti "view her zaman tabloyu yansıtır" olduğu için bu sessiz bir sapmadır.
**Doğrusu:** View'lerde sütunları **açıkça** yaz. Bu ayrıca §10.2'deki sözleşme kararlılığının da ön şartıdır.

---

#### T4 — `CREATE OR REPLACE VIEW`'ün gerçekten ne yapabildiğini bilmemek

```sql
-- SONA sutun eklemek: calisir
CREATE OR REPLACE VIEW v_yildiz AS SELECT id, ad, fiyat, aktif, satici_id, barkod FROM urun;   -- CREATE VIEW

-- sutun silmek: HATA
CREATE OR REPLACE VIEW v_yildiz AS SELECT id, ad FROM urun;
```
```
ERROR:  cannot drop columns from view
```
```sql
-- sutun tipini degistirmek: HATA
CREATE OR REPLACE VIEW v_yildiz AS SELECT id, ad::varchar(10) AS ad, ... FROM urun;
```
```
ERROR:  cannot change data type of view column "ad" from text to character varying(10)
```
**Doğrusu:** `CREATE OR REPLACE` yalnız **sona sütun ekler**. Sütun silmek/tip değiştirmek için `DROP VIEW` + `CREATE VIEW` gerekir — ve bağımlı nesneler varsa zinciri de yeniden kurmalısın. Bu yüzden view sütun sırasını baştan düşün.

---

#### T5 — Matview'i `ANALYZE`'sız bırakmak

`REFRESH` istatistik toplamaz (Örnek 22). Sonucu bir sonraki tuzaktan daha ağırdır çünkü **plan seçimini** bozar.
**Doğrusu:** Yenileme betiğin daima şu ikiliyi çalıştırsın:
```sql
REFRESH MATERIALIZED VIEW CONCURRENTLY mv_panel;
ANALYZE mv_panel;
```

---

#### T6 — Düz `REFRESH`'i canlı sistemde çalıştırmak

**Neden yanlış:** `ACCESS EXCLUSIVE` alır (Örnek 13) ve [M14](M14_kilitler_deadlock.md)'ün **kuyruk tuzağını** tetikler: yenileme beklerken arkasına giren zararsız `SELECT`'ler de bloke olur.
**Doğrusu:** UNIQUE index + `CONCURRENTLY`. Ayrıca [M14](M14_kilitler_deadlock.md) kuralı gereği yenileme betiğine `SET lock_timeout` koy — `CONCURRENTLY` bile başka bir DDL'in arkasında kuyruğa girebilir.

---

#### T7 — MySQL/SQLite'ta view'i "bağımlılık korur" sanmak

Üç motorun aynı deneydeki davranışı (§4.5 ve Örnek 20-21) taşımada en sık kırılan varsayımdır. PG'de geçmeyen bir migration MySQL'de **yeşil geçer** ve view'i bozuk bırakır.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 View'in birincil güvenlik işi: sütun maskeleme

Analist ekibi kullanıcı tablosunu görmeli ama `sifre_hash` ve `email`'i **görmemeli**. View bunu yapının kendisiyle çözer:

```sql
CREATE VIEW test_m15a.v_kullanici_guvenli AS
  SELECT id, isim, soyisim, rol, aktif, kayit_tarihi FROM egitim.kullanicilar WHERE aktif;
GRANT SELECT ON test_m15a.v_kullanici_guvenli TO m15a_analist;
```

```sql
SET ROLE m15a_analist; SELECT count(*) FROM egitim.kullanicilar;
```
```
ERROR:  permission denied for schema egitim
```
```sql
SET ROLE m15a_analist; SELECT * FROM test_m15a.v_kullanici_guvenli ORDER BY id LIMIT 3;
```
```
 id |  isim  | soyisim  |  rol   | aktif |         kayit_tarihi          
----+--------+----------+--------+-------+-------------------------------
  1 | Sistem | Yonetici | admin  | t     | 2026-07-22 01:33:34.621595+03
  2 | Ali    | Yilmaz   | satici | t     | 2026-07-22 01:33:34.621595+03
  3 | Ayse   | Kaya     | satici | t     | 2026-07-22 01:33:34.621595+03
```
```sql
SET ROLE m15a_analist; SELECT sifre_hash FROM test_m15a.v_kullanici_guvenli LIMIT 1;
```
```
ERROR:  column "sifre_hash" does not exist
```

**Savunma deseni:** Gizli sütun yalnızca *gösterilmiyor* değil, view'in ad uzayında **mevcut değil**. Filtreleme uygulama katmanında yapılsaydı, bir `SELECT *` hatası veya bir hata ayıklama log'u hash'i sızdırabilirdi. Burada sızdıracak bir şey yok.

#### 8.2 Aynı özelliğin riski: istemsiz yetki köprüsü

Örnek 17 gösterdi: varsayılan view, taban tabloda **hiç yetkisi olmayan** role veri okutur. Bu, 8.1'i mümkün kılan mekanizmanın ta kendisidir — ama denetlenmezse sızıntıdır.

**Denetim sorgusu — hangi view'ler köprü kuruyor?**
```sql
SELECT n.nspname, c.relname,
       COALESCE((c.reloptions::text LIKE '%security_invoker=true%'), false) AS invoker
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind = 'v' AND n.nspname NOT IN ('pg_catalog','information_schema');
```
`invoker = false` olan her satır bir köprüdür. Köprü **istenmiyorsa** `security_invoker = true` ekle:
```sql
ALTER VIEW v_definer SET (security_invoker = true);
```

> **[M09](M09_veri_butunlugu.md) dersinin tekrarı:** Sıfır dönen bir denetim sorgusunu bilinen-pozitifle doğrula. Yukarıdaki sorguyu yazdıktan sonra kasıtlı olarak bir `security_invoker` view'i kurup listede `true` ile göründüğünü teyit et; yoksa "hiç köprü yok" ile "sorgu bozuk" ayrımını yapamazsın.

#### 8.3 Satır filtresi olan view bir güvenlik sınırı DEĞİLDİR — `security_barrier`

8.1 **sütun** gizledi: olmayan sütun sızdırılamaz. **Satır** gizlemek farklıdır. `WHERE sahip = 'ali'` filtreli bir view, kullanıcının yazdığı ucuz bir fonksiyonu **view'in kendi filtresinden önce** çalıştırabilir — çünkü planner düzleştirdiği koşulları maliyete göre sıralar:

```sql
CREATE FUNCTION test_m15a.sizdir(text) RETURNS boolean LANGUAGE plpgsql COST 0.0000001 AS $$
BEGIN INSERT INTO test_m15a.casus_log VALUES ($1); RETURN true; END $$;

CREATE VIEW test_m15a.v_ali AS SELECT id, not_metni FROM test_m15a.hesap_notu WHERE sahip = 'ali';
SELECT * FROM test_m15a.v_ali WHERE test_m15a.sizdir(not_metni);   -- 1 satır döner
SELECT deger FROM test_m15a.casus_log ORDER BY deger;                -- ama log...
```
```
    deger
--------------
 ali notu
 ayse GIZLI          ← view'in GİZLEDİĞİ satırlar fonksiyona ulaştı
 ayse GIZLI 2
```
Plan sebebi gösteriyor — iki koşul tek `Filter`'da, ucuz olan önde:
```
 Seq Scan on hesap_notu
   Filter: (test_m15a.sizdir(not_metni) AND (sahip = 'ali'::text))
```

**Savunma — `security_barrier`:**
```sql
TRUNCATE test_m15a.casus_log;
CREATE VIEW test_m15a.v_ali_bariyer WITH (security_barrier = true) AS
  SELECT id, not_metni FROM test_m15a.hesap_notu WHERE sahip = 'ali';
SELECT * FROM test_m15a.v_ali_bariyer WHERE test_m15a.sizdir(not_metni);
SELECT deger FROM test_m15a.casus_log ORDER BY deger;
```
```
  deger
----------
 ali notu            ← yalnız view'in izin verdiği satır
```
```
 Subquery Scan on v_ali_bariyer
   Filter: test_m15a.sizdir(v_ali_bariyer.not_metni)
   ->  Seq Scan on hesap_notu
         Filter: (sahip = 'ali'::text)
```
Bariyer, view'in koşullarını **önce** uygular; dışarıdan gelen bir koşul ancak fonksiyonu `LEAKPROOF` işaretliyse (yalnız superuser işaretleyebilir) içeri itilir. Bedeli: optimizasyon fırsatı azalır (§5 Örnek 3'teki fence gibi). **Kural:** satır gizleyen view'i yetki aracı olarak kullanıyorsan `security_barrier = true` yaz — ya da daha iyisi, satır güvenliğini RLS'e bırak ([M16b](M16b_yetkilendirme_rls.md); RLS politikaları zaten bariyer gibi davranır).

(Deney PG 17.5 üzerinde superuser ile koşturuldu; mekanizma rol bağımsızdır: koşul sırası planner kararıdır.)

#### 8.4 Matview: kapatılamayan köprü

Örnek 18'in bulgusu güvenlik açısından bu modülün en sert maddesidir:

| | View | Materialized View |
|---|---|---|
| `security_invoker` | ✅ PG15+ | ❌ `unrecognized parameter` |
| RLS | ✅ (taban tabloda uygulanır) | ❌ `not supported` |
| Veri nerede | taban tabloda | **fiziksel kopya** |

**Sonuç ve kural:** RLS ile korunan bir tabloyu maddeleştirmek, **korumayı devre dışı bırakmakla eşdeğerdir.** Koruma sonradan eklenemez; yenileme sorgusunun `WHERE`'ine yazılmalıdır:

```sql
-- YANLIS: tum satirlar kopyalanir, sonra "korumaya calisilir"
CREATE MATERIALIZED VIEW mv_rapor AS SELECT * FROM hassas_tablo;

-- DOGRU: kopyaya yalniz paylasilabilir olan girer
CREATE MATERIALIZED VIEW mv_rapor AS
  SELECT bolge, count(*) AS adet, avg(tutar) AS ort   -- kimlik tasiyan sutun YOK
  FROM hassas_tablo GROUP BY bolge;
```

Agregasyon burada bir performans aracı değil, bir **anonimleştirme** aracıdır. [M13b](M13b_mvcc_icten_disa.md)'nin `pageinspect` dersiyle aynı aile: veriyi kopyalamak, erişim kontrolünü kopyalamaz.

#### 8.4 Etik sınır

Bu bölümdeki tüm testler izole `test_m15a` şemasında ve özel olarak oluşturulmuş `m15a_analist` rolüyle yapıldı; rol ve şema modül sonunda düşürüldü. Saldırı yönü değil, **denetim ve savunma** yönü gösterildi.

---

### 9. PERFORMANS BOYUTU

#### 9.1 View'in maliyeti sıfırdır — ama fence'in değildir

| Durum | Plan imzası | Ölçüm |
|---|---|---|
| Düzleşen view | view adı planda **yok** | düz sorguyla birebir aynı plan (Örnek 1) |
| Predicate itilen agrega view | `Index Cond` | 8 buffer (Örnek 2) |
| Fence olan view | `Subquery Scan` + `Rows Removed by Filter` | 471–502 ms (Örnek 3) |
| Fence kalkan view | `Index Cond` | 0.081–0.098 ms (Örnek 4) |

**Teşhis reçetesi:** View yavaşsa view'i suçlama; `EXPLAIN`'de `Subquery Scan` ara. Varsa, dışarıdaki filtrenin neden itilemediğini sor — cevap neredeyse her zaman "çünkü itmek view'in hesabını değiştirir"dir.

#### 9.2 Matview'in kazancı ve başabaş noktası

Ölçülmüş rakamlar:

| Metrik | View | Matview |
|---|---|---|
| Tam okuma süresi | 216–221 ms | 4.8–4.9 ms |
| Tam okuma buffer | 1.001.421 | 1.472 |
| `ORDER BY ciro LIMIT 5` buffer | 1.001.428 | 8 |
| Disk | 0 bayt | 12 MB |

**Başabaş hesabı (ölçülen değerlerden):** Sorgu başına kazanç ≈ 218 − 4.9 ≈ **213 ms**. `CONCURRENTLY` yenileme bedeli ≈ **0.94 s**.

$$\text{başabaş} = \frac{940 \text{ ms}}{213 \text{ ms}} \approx 4.4 \text{ sorgu / yenileme aralığı}$$

Yani yenileme aralığında **5'ten fazla** sorgu geliyorsa matview kârdadır. SV4'ün senaryosunda (günde 4000 sorgu, 15 dk aralık → aralık başına ~42 sorgu) matview açık ara kârlı. Ama 15 dakikada 2 kez açılan bir rapor için matview **zarardır** — hem CPU hem disk hem bayatlık ödersin.

> Bu hesap bu tezgaha özeldir ve `test_perf` tamamen shared buffer içindedir ([ölçüm kuralı](../CALISMA_KURALLARI.md#ölçüm-kuralları)). Gerçek diskte view tarafı daha da pahalıya gelir, yani başabaş noktası **daha da düşer** — matview lehine. Bu bir çıkarımdır, ölçülmemiştir.

#### 9.3 Yenileme stratejisi seçimi

| Kriter | Düz `REFRESH` | `CONCURRENTLY` |
|---|---|---|
| Kilit | `ACCESS EXCLUSIVE` | `EXCLUSIVE` |
| Okuma engellenir mi? | **Evet** (lock timeout) | **Hayır** (200000 döndü) |
| Süre | 0.36–0.37 s | 0.93–0.95 s |
| Yazılan satır | hep hepsi (200.000) | yalnız fark (3) |
| Ölü satır / şişme | yok | fark kadar → `VACUUM` |
| UNIQUE index şartı | yok | **var** |

**Karar kuralı:**
- Bakım penceresinde, kimse okumazken → **düz `REFRESH`** (2.6× hızlı, şişme yok).
- Canlı sistemde, okuma sürerken → **`CONCURRENTLY`** (tek doğru seçenek).
- Çok sık yenileme + büyük değişim hacmi → `CONCURRENTLY` + autovacuum ayarı; ya da yenilemeyi seyrekleştir.

#### 9.4 İstatistik borcu — tahmin hatası ağaçta yukarı katlanıyor

Bkz. Örnek 22. Kısaca: `REFRESH` `ANALYZE` yapmaz, ve eksik istatistik yaprakta 48.213 vs 1 hatası üretip **üstteki join'in algoritmasını değiştirir**. [M11](M11_query_planner_explain.md)'in "tahmin hatası yukarı katlanır" kuralının matview bağlamındaki karşılığı.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 İki katmanlı raporlama yığını

Matview ve view rakip değil, **katmandır**:

```
mv_panel   (matview) -> DEPOLAMA + INDEX katmani. Pahali agregasyon burada donar.
   |
v_vip      (view)    -> IS MANTIGI katmani. Esik, bicimleme, filtre burada; bedava degisir.
```

```sql
CREATE VIEW test_m15a.v_vip AS SELECT musteri_id, ciro FROM test_m15a.mv_panel WHERE ciro > 3000;

EXPLAIN (ANALYZE, BUFFERS, TIMING OFF) SELECT * FROM test_m15a.v_vip ORDER BY ciro DESC LIMIT 3;
```
```
 Limit  (cost=0.42..0.72 rows=3 width=10) (actual rows=3 loops=1)
   Buffers: shared hit=6
   ->  Index Scan using mv_panel_ciro on mv_panel  (cost=0.42..8191.06 rows=80647 width=10) (actual rows=3 loops=1)
```

**Neden bu desen:** Üstteki view düzleştiği için matview'in **index'ini kullanabiliyor** (6 buffer). "VIP eşiği 3000 değil 5000 olsun" talebi geldiğinde tek bir `CREATE OR REPLACE VIEW` yeter — 12 MB'lık matview'e ve yenileme cron'una **hiç dokunmazsın**. İş mantığını maddeleştirilmiş katmanın içine gömseydin, her eşik değişikliği tam bir yenileme gerektirecekti.

Ters yön de çalışır (view üzerine matview):
```sql
CREATE MATERIALIZED VIEW test_m15a.mv_uzerine AS SELECT * FROM test_m15a.v_musteri_ozet WHERE ciro > 3000;
```
```
SELECT 79998
```

Ve PG zinciri korur:
```sql
DROP MATERIALIZED VIEW test_m15a.mv_panel;
```
```
ERROR:  cannot drop materialized view test_m15a.mv_panel because other objects depend on it
DETAIL:  view test_m15a.v_vip depends on materialized view test_m15a.mv_panel
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

---

#### 10.2 View = sözleşme kararlılığı (anti-corruption layer)

Uygulama `urun_adi` alanını okuyor. Veritabanı ekibi taban sütunu yeniden adlandırmak istiyor. Normalde bu, koordineli bir deploy demektir.

```sql
CREATE VIEW test_m15a.v_api AS
  SELECT id, ad AS urun_adi, fiyat AS birim_fiyat FROM test_m15a.urun WHERE aktif;
```
```
 id | urun_adi | birim_fiyat 
----+----------+-------------
  1 | Klavye   |      600.00
  2 | Mouse    |      300.00
```

Taban sütunu yeniden adlandır:
```sql
ALTER TABLE test_m15a.urun RENAME COLUMN ad TO urun_basligi;
SELECT * FROM test_m15a.v_api ORDER BY id LIMIT 2;
```
```
 id | urun_adi | birim_fiyat 
----+----------+-------------
  1 | Klavye   |      600.00
  2 | Mouse    |      300.00
```

**View tanımı kendini yeniden yazdı:**
```sql
SELECT pg_get_viewdef('test_m15a.v_api'::regclass, true);
```
```
 SELECT id,
    urun_basligi AS urun_adi,
    fiyat AS birim_fiyat
   FROM test_m15a.urun
  WHERE aktif;
```

**Yorum:** PG view tanımını sütun **adıyla** değil `pg_attribute` numarasıyla saklar. Sütun yeniden adlandırılınca tanım otomatik güncellendi ve **istemci sözleşmesi (`urun_adi`) hiç bozulmadı** — tek satır uygulama kodu değişmeden şema göçü yapıldı.

Bu desen, uygulamanın hiçbir zaman taban tabloya doğrudan bakmaması gerektiğinin en güçlü gerekçesidir: view, şemayı istemciden **ayırır**.

> ⚠️ **Bu desen taşınabilir DEĞİLDİR.** MySQL aynı testte view'i bozar (Örnek 21). Çok motorlu bir üründe bu güvence yalnız PG'de vardır.

---

#### 10.3 Yenileme betiği — üretim şablonu

[M14](M14_kilitler_deadlock.md)'ün `lock_timeout` kuralı ve T5'in `ANALYZE` borcu birlikte:

```sql
SET lock_timeout = '5s';
REFRESH MATERIALIZED VIEW CONCURRENTLY test_m15a.mv_panel;
ANALYZE test_m15a.mv_panel;
```

Neden her satır gerekli:
- `lock_timeout` → `CONCURRENTLY` bile başka bir DDL'in kuyruğunda beklerse sonsuza kadar asılı kalmasın ([M14](M14_kilitler_deadlock.md): varsayılan 0 = **sınırsız**).
- `CONCURRENTLY` → panel okumaları kesilmesin (Örnek 14).
- `ANALYZE` → plan seçimi bozulmasın (Örnek 22).

Başarısızlıkta üstel geri çekilme + **jitter** ile yeniden dene ([M13a](M13a_transaction_acid_izolasyon.md) kuralı).

---

### 11. MİNİ PROJE

**Görev:** `egitim` şeması için üç katmanlı bir "satıcı performans paneli" kur.

**Gereksinimler:**
1. **Depolama katmanı:** Her satıcı için ürün sayısı, toplam stok değeri, ortalama yorum puanı içeren bir matview. Kesintisiz yenilenebilir olmalı.
2. **Mantık katmanı:** Matview üzerine, "riskli satıcı" tanımını (ortalama puan < 3.0 **veya** stok değeri = 0) uygulayan bir view.
3. **Yazma katmanı:** Satıcıların yalnız kendi ürünlerini düzenleyebildiği, `WITH CHECK OPTION` korumalı bir view.
4. **Güvenlik:** Mantık katmanı bir rapor rolüne açılacak; rolün taban tablolarda yetkisi olmayacak. Matview'e hangi sütunların girdiğini §8.3'e göre gerekçelendir.
5. **İşletme:** Yenileme betiğini §10.3 şablonuyla yaz.

**Teslim edilecek:**
- Çalışan DDL (izole `test_m15a` şemasında).
- Her katman için `EXPLAIN` çıktısı; mantık katmanının matview index'ini **kullandığının** kanıtı (`Index Scan`, düşük buffer).
- `WITH CHECK OPTION`'ın 2 pozitif + 2 negatif testi (SV3 formatında).
- Yenileme sırasında rapor sorgusunun kesilmediğinin kanıtı.
- Bir paragraflık gerekçe: **Neden matview, neden view değil?** Başabaş hesabını §9.2 yöntemiyle kendi sorgu sıklığın için yap.

**Değerlendirme ölçütü:** Mantık katmanı `Subquery Scan` üretiyorsa katmanlama yanlıştır — düzelt ve neden düzeldiğini açıkla.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M15a](../cevaplar/M15a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Aşağıdaki view yavaş. Sebebi nedir ve **view'i değiştirmeden** çözebilir misin?
```sql
CREATE VIEW v AS SELECT *, row_number() OVER (ORDER BY tutar DESC) r FROM test_perf.siparis;
SELECT * FROM v WHERE musteri_id = 42;
```
*(Beklenen: `EXPLAIN` ile `Subquery Scan` + `Rows Removed by Filter: 999995` göster; sebebin `row_number()`'ın tüm kümeye bağlı olması olduğunu açıkla; çözümün view'i **değiştirmeden mümkün olmadığını** savun — `PARTITION BY musteri_id` eklemek gerekir, ki bu view'in anlamını değiştirir. "Çözülemez" doğru cevaptır.)*

**S2.** Bu kod `INSERT 0 1` döndürüyor ama uygulama kaydı bulamıyor. Hatayı bul ve düzelt.
```sql
CREATE VIEW v_bekleyen AS SELECT id, durum, toplam_tutar FROM siparisler WHERE durum='beklemede';
INSERT INTO v_bekleyen (durum, toplam_tutar, ...) VALUES ('odendi', 100, ...);
```

**S3.** Bir matview `REFRESH ... CONCURRENTLY` ile yenilenmek isteniyor ama hata veriyor. Hatayı üret, mesajı oku, düzelt — ve `CONCURRENTLY`'nin bu şartı **neden** koyduğunu Örnek 15'in sayaçlarıyla açıkla.

**S4.** İki oturum aç. Birinde düz `REFRESH`, diğerinde `SELECT` çalıştır. Sonra aynısını `CONCURRENTLY` ile yap. Gözlemlediğin farkı **[M14](M14_kilitler_deadlock.md)'ün kilit çatışma matrisiyle** açıkla — hangi hücre bu davranışı öngörüyordu?

**S5.** Yeni kurulmuş bir matview'e join yapan bir sorgu `Hash Join` seçiyor ve 200.000 satırlık hash tablosu kuruyor; oysa sonuç 1 satır. `ANALYZE` sonrası plan `Nested Loop`'a dönüyor. Bu neden oldu ve yenileme betiğine hangi satırı eklemelisin?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| View'ün planda görünmediğini `EXPLAIN` ile gösterebiliyorum | ☐ Evet ☐ Hayır | Örnek 1 |
| Bir view'in fence olup olmadığını plandan teşhis edebiliyorum | ☐ Evet ☐ Hayır | `Subquery Scan` ara |
| Predicate'in neden itilebildiğini/itilemediğini açıklayabiliyorum | ☐ Evet ☐ Hayır | Örnek 2 vs 3 vs 4 |
| Güncellenebilir view'i katalogdan doğrulayabiliyorum | ☐ Evet ☐ Hayır | `information_schema.views` |
| `WITH CHECK OPTION`'ı doğru kurup 4 senaryoyla test ediyorum | ☐ Evet ☐ Hayır | SV3 |
| `LOCAL` ile `CASCADED` farkını üretebiliyorum | ☐ Evet ☐ Hayır | Örnek 8 |
| Matview'in kilit davranışını ölçebiliyorum | ☐ Evet ☐ Hayır | Örnek 13-14 |
| `CONCURRENTLY`'nin diferansiyel olduğunu sayaçla gösteriyorum | ☐ Evet ☐ Hayır | Örnek 15 |
| View/matview başabaş hesabı yapabiliyorum | ☐ Evet ☐ Hayır | §9.2 |
| Matview'in RLS/`security_invoker` almadığını biliyor ve tasarımı buna göre yapıyorum | ☐ Evet ☐ Hayır | Örnek 18, §8.3 |
| Üç motorun view farklarını sayabiliyorum | ☐ Evet ☐ Hayır | §4.5 |

---

### 14. ÖZET KART

```
M15a — VIEW + MATERIALIZED VIEW
─────────────────────────────────────────────────────
Temel Kavram     : View saklanan VERI degil saklanan SORGUDUR;
                   matview bir view degil, tarifi iliskili bir TABLODUR.

Anahtar Sözdizimi:
  CREATE VIEW v AS SELECT ... WITH CHECK OPTION;      -- varsayilan CASCADED
  ALTER VIEW v SET (security_invoker = true);         -- PG15+, kopruyu kapat
  CREATE MATERIALIZED VIEW mv AS SELECT ...;
  CREATE UNIQUE INDEX ON mv (anahtar);                -- CONCURRENTLY icin SART
  REFRESH MATERIALIZED VIEW CONCURRENTLY mv;          -- EXCLUSIVE, okuma serbest
  ANALYZE mv;                                         -- REFRESH bunu YAPMAZ

Olculmus Sayilar :
  view vs duz sorgu       : plan BIREBIR ayni, view 0 bayt
  agrega view pushdown    : Index Cond, 8 buffer
  window fence            : 471-502 ms  ->  PARTITION BY ile 0.081-0.098 ms
  view vs matview okuma   : 216-221 ms  vs  4.8-4.9 ms  (buffer 1.001.421 vs 1.472)
  REFRESH kilidi          : ACCESS EXCLUSIVE  |  CONCURRENTLY: EXCLUSIVE
  REFRESH suresi          : 0.36-0.37 s       |  CONCURRENTLY: 0.93-0.95 s
  yazilan satir           : 200.000 (hep)     |  CONCURRENTLY: 3 (yalniz fark)
  ANALYZE'siz matview     : tahmin 48.213  vs  gercek 1

Altın Kural      : View'e YAZILACAKSA WITH CHECK OPTION zorunludur;
                   matview CANLI sistemde yenilenecekse CONCURRENTLY zorunludur.

Tuzak            : "INSERT 0 1" aldigi halde kaydini bulamayan uygulama
                   -> CHECK OPTION yok (ya da LOCAL yazilmis).
─────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- PostgreSQL — `CREATE VIEW`: https://www.postgresql.org/docs/17/sql-createview.html *(güncellenebilirlik kuralları ve `security_invoker`)*
- PostgreSQL — `CREATE MATERIALIZED VIEW`: https://www.postgresql.org/docs/17/sql-creatematerializedview.html
- PostgreSQL — `REFRESH MATERIALIZED VIEW`: https://www.postgresql.org/docs/17/sql-refreshmaterializedview.html *(`CONCURRENTLY` şartları)*
- PostgreSQL — Rule System / Views: https://www.postgresql.org/docs/17/rules-views.html *(rewriter'ın view'ü nasıl yerine koyduğu)*
- PostgreSQL — Explicit Locking: https://www.postgresql.org/docs/17/explicit-locking.html *(Örnek 13'ün kilit modları)*
- SQLite — `CREATE VIEW`: https://sqlite.org/lang_createview.html *(salt okunurluk)*
- MySQL — `CREATE VIEW`: https://dev.mysql.com/doc/refman/8.4/en/create-view.html
- MySQL — View Algorithms: https://dev.mysql.com/doc/refman/8.4/en/view-algorithms.html *(`MERGE` / `TEMPTABLE`)*
- MySQL — Updatable Views: https://dev.mysql.com/doc/refman/8.4/en/view-updatability.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M15a](M15a_view_materialized_view.md) **bildirimsel** yarıyı bitirdi: bir sorguya isim verdik (`VIEW`), o ismi fiziksel hale getirdik (`MATERIALIZED VIEW`), ve yazma tarafını bildirimsel bir kısıtla koruduk (`WITH CHECK OPTION`). Hepsinin ortak yanı şu: **motora ne istediğimizi söyledik, nasıl yapacağını değil.**

Ama üç duvara çarptık ve üçü de aynı yere işaret ediyor:

1. **SQLite'ta view'e yazılamıyor** (`cannot modify ... because it is a view`) — ve çözümün adı `INSTEAD OF` trigger.
2. **`WITH CHECK OPTION` yalnız view'in kendi `WHERE`'ini zorlayabiliyor.** "Fiyat, kategorinin tavan fiyatını geçmesin" gibi **başka bir tabloya bakan** bir kural bildirimsel olarak ifade edilemez.
3. **Matview yenilemesi elle tetiklenmek zorunda.** "Taban veri değişince kendiliğinden güncellensin" için bir **olay** mekanizması gerekiyor.

Üçünün de cevabı prosedürel taraftadır. **[M15b](M15b_trigger_plpgsql.md) (Trigger + PL/pgSQL)** mantığı veritabanının içine taşır ve şu borçları kapatır:
- [M14](M14_kilitler_deadlock.md)'ün ikinci ölçülmemiş iddiası: `CREATE TRIGGER` = `SHARE ROW EXCLUSIVE` ([M15a](M15a_view_materialized_view.md) burada `REFRESH CONCURRENTLY = EXCLUSIVE`'i ölçtü, sıra ikincisinde).
- [M13a](M13a_transaction_acid_izolasyon.md) §10.1 ve [M14](M14_kilitler_deadlock.md) §10.1'in sözde kod / bash olarak verdiği `40001`/`40P01` retry deseni — bu kez **veritabanının içinde**, `EXCEPTION WHEN` ile.
- [M15a](M15a_view_materialized_view.md)'nın Örnek 17'de açtığı `SECURITY DEFINER` konusunun tehlikeli tarafı (savunması **[M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)**'da kurulacak).

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M12 — Window Functions](M12_window_functions.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)

### ➡️ Sıradaki Modüller
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- `VIEW`
- `MATERIALIZED VIEW`
- `REFRESH`
- `REFRESH CONCURRENTLY`
- `predicate-pushdown`
- `view-fence`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
