---
id: M04b
title: "Planner'ın Seçimi — Cost Model"
subtitle: "İstatistik, Seçicilik, Algoritma Geçiş Noktası"
phase: "Faz-2 Çekirdek"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - query-planner
  - cost-model
  - istatistik
  - pg_stats
  - seçicilik
  - create-statistics
prereqs: ["[[M04a_join_mekanigi|M04a]]"]
next: ["[[M06a_subquery_exists|M06a]]", "[[M11_query_planner_explain|M11]]"]
kavramlar: ["cost model", "seçicilik", "pg_stats", "n_distinct", "MCV", "histogram", "CREATE STATISTICS", "ANALYZE"]
ozet: "Maliyet aritmetiği elle doğrulandı: 6400×1 + 1M×0.01 = 16400.00. Bağımsızlık varsayımı çöküşü: tahmin 522 / gerçek 5000."
type: modül
---

# MODÜL [M04b](M04b_planner_secimi.md): PLANNER'IN SEÇİMİ — COST MODEL VE HANGİSİ NE ZAMAN KAZANIR
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 · MySQL 8.4.10 LTS | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M04a](M04a_join_mekanigi.md) (JOIN Mekaniği — Üç Algoritma İçten Dışa)
- **Sonraki:** [M06a](M06a_subquery_exists.md) (Subquery + EXISTS; sorgu kolu devam eder). Plan okumanın devamı: [M11](M11_query_planner_explain.md)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m04b.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** cost model (`seq_page_cost`, `random_page_cost`, `cpu_tuple_cost`), başlangıç/toplam maliyet çifti, seçicilik tahmini, `pg_stats`, bağımsızlık varsayımı, korelasyonlu sütun tuzağı, `CREATE STATISTICS`, bayat istatistik, algoritma geçiş noktası

> **Bu modül M04'ün ikinci yarısıdır.** [M04a](M04a_join_mekanigi.md)'da üç algoritmanın **nasıl çalıştığını** kurduk ve onları elle zorladık. Burada planner'ın **neden birini seçtiğini** öğreniyoruz.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** Beş cost model parametresini ve varsayılan değerlerini.
- **Anlar:** `cost=X..Y` çiftindeki başlangıç ve toplam maliyetin ne anlama geldiğini, `LIMIT`'in neden başlangıca baktığını.
- **Uygular:** Bir `Seq Scan`'in maliyetini katalog verisinden **elle hesaplar** ve planner'ın sayısıyla karşılaştırır.
- **Analiz eder:** `rows=` ile `actual rows=` arasındaki sapmanın kaynağını (bağımsızlık varsayımı, bayat istatistik, ifade) teşhis eder.
- **Değerlendirir:** Bir plan kötüyken sorunun algoritmada mı yoksa **kardinalite tahmininde mi** olduğunu ayırt eder.
- **Yeni durumda üretir:** `CREATE STATISTICS` ile korelasyonlu sütunlardaki tahmin hatasını düzeltir ve düzelmeyi ölçer.

---

### 2. NEDEN BU MODÜL VAR?

Bir ekip, yavaşlayan bir raporu "planner yanlış seçiyor" diye teşhis edip sorguya `enable_nestloop=off` ekledi. Rapor hızlandı. Üç ay sonra veri büyüdü, aynı sorgu bu kez o zorlama yüzünden 20 kat yavaşladı — ve kimse o satırın neden orada olduğunu hatırlamıyordu.

Asıl sorun algoritmada değildi. `EXPLAIN ANALYZE` çıktısında `rows=12` yazarken `actual rows=48000` vardı: planner 4000 kat yanılıyordu. Yanlış tahminle doğru algoritma seçilemez. Doğru müdahale `enable_*` bayrağı değil, **tahmini düzeltmekti** — o da tek bir `CREATE STATISTICS` ifadesiydi.

[M04a](M04a_join_mekanigi.md)'da algoritmaları elle zorladık; bu öğretmek için doğru, üretimde yanlıştır. Bu modül, planner'ın kararını *anlamayı* ve gerektiğinde **girdisini** düzeltmeyi öğretir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Planner bir maliyet minimize edicidir

Planner aynı sorgu için onlarca plan üretir, her birine bir **maliyet** biçer, en ucuzunu seçer. Karar üç girdiye dayanır:

```
1. Katalog     → tablo kaç sayfa (relpages), kaç satır (reltuples)
2. İstatistik  → sütun dağılımı (n_distinct, histogram, MCV)
3. Parametre   → sayfa okuma ve CPU işlemlerinin göreli maliyeti
```

**Maliyet bir zaman değildir.** Birimi "1 sayfanın sıralı okunması"dır (`seq_page_cost = 1.0`). Diğer her şey buna göre ölçeklenir. `cost=16400` "16400 milisaniye" demek değil, "16400 birim iş" demektir.

#### 3.2 Maliyet formülü — kara kutu değil, aritmetik

Bir `Seq Scan`'in maliyeti:

```
maliyet = relpages × seq_page_cost  +  reltuples × cpu_tuple_cost
```

Bu formül gerçekten çalışır ve §5 Örnek 2'de planner'ın verdiği sayıyla **birebir** eşleştiği gösterilecek. Cost model'in gizemli görünmesinin tek sebebi, kimsenin bir kez oturup hesaplamamış olmasıdır.

#### 3.3 `cost=başlangıç..toplam` — iki sayı, iki soru

```
Sort  (cost=136567.84..139067.84 rows=1000000)
       └─ başlangıç ┘  └─ toplam ┘
```

- **Başlangıç maliyeti:** ilk satırı üretmeden önce yapılması gereken iş. `Sort` için bu, **tüm veriyi sıralamaktır** — ilk satır ancak sıralama bitince gelir.
- **Toplam maliyet:** tüm satırları üretmenin maliyeti.

`Seq Scan`'in başlangıcı `0.00`'dır: ilk satır hemen gelir. Bu ayrım `LIMIT` ile kritikleşir — `LIMIT 10` toplam maliyeti değil, **başlangıç maliyetini** düşük tutan planı ister (§5 Örnek 3).

#### 3.4 Seçicilik ve bağımsızlık varsayımı

Planner `WHERE ilce=42` için "bu koşul satırların kaçta kaçını geçirir?" diye sorar. Cevabı istatistikten okur.

İki koşul birleşince **çarpar**:

```
seçicilik(A AND B) = seçicilik(A) × seçicilik(B)
```

Bu, A ve B'nin **bağımsız** olduğunu varsayar. Gerçek veride sütunlar sık sık bağımlıdır: ilçe biliniyorsa il de bilinir. O zaman formül çöker ve tahmin **kat kat düşük** çıkar (§5 Örnek 6: 522 tahmin, 5000 gerçek).

> **Anahtar sezgi:** Kötü plan neredeyse hiçbir zaman "planner aptal" değildir; **"planner'a yanlış bilgi verilmiş"**tir. Plan kötüyse önce `rows=` ile `actual rows=`'u karşılaştır — sapma oradaysa sorun tahmindedir, algoritmada değil.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Standart cost model tanımlamaz — tamamen implementasyona bırakılmıştır. Bu, [M01](M01_iliskisel_model.md) §3.5'teki deklaratiflik yetki devrinin bedelidir: motor "nasıl"ı seçme özgürlüğünü, seçim kriterini de kendi belirleyerek kullanır.

#### 4.2 PostgreSQL Davranışı `[PostgreSQL]`

- Cost parametreleri **çalışma anında değiştirilebilir** GUC'lardır (`pg_settings`). Varsayılanlar §5 Örnek 1'de.
- `EXPLAIN` maliyeti `başlangıç..toplam` çifti olarak gösterir; `EXPLAIN ANALYZE` yanına gerçek değerleri koyar.
- İstatistikler `pg_stats` görünümünden okunabilir: `n_distinct`, `most_common_vals`, `histogram_bounds`.
- **`CREATE STATISTICS`** ile çok sütunlu istatistik tanımlanabilir (`dependencies`, `ndistinct`, `mcv`) — bağımsızlık varsayımını düzeltir (§5 Örnek 7).
- `random_page_cost` varsayılan 4.0'dır ve **dönen disk** varsayar; SSD'de 1.1 civarına çekmek plan seçimini değiştirir (§5 Örnek 10).

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18'de `enable_* = off` artık plana `disable_cost` (1e10) eklemez. Bunun yerine planner "devre dışı düğüm" sayısını karşılaştırır ve `EXPLAIN` ilgili düğümde `Disabled: true` gösterir. Bu modüldeki `cost=10000000000...` biçimli çıktılar PG 17'ye özgüdür; mekanizma (bayrak yöntemi yasaklamaz, cezalandırır) aynıdır.

#### 4.3 SQLite Davranışı `[SQLite]`

SQLite `EXPLAIN QUERY PLAN` çıktısında **maliyet göstermez**:

```
|--SCAN s
`--SEARCH k USING INTEGER PRIMARY KEY (rowid=?)
```

Ama içeride bir cost model **vardır** ve istatistik de tutar. `ANALYZE` çalıştırıldığında `sqlite_stat1` tablosunu doldurur:

```
adresler||4
kullanicilar|sqlite_autoindex_kullanicilar_1|10 1
siparis_kalemleri|sqlite_autoindex_siparis_kalemleri_1|12 2 1
```

Format: `tablo | index | satır_sayısı [index anahtarı başına ortalama satır...]`. `12 2 1` → tablo 12 satır, ilk anahtar başına ortalama 2 satır, iki anahtar birlikte 1 satır.

**Pratik sonuç:** SQLite'ta plan seçimini maliyet üzerinden tartışamazsın; yalnızca sonucu görürsün. `ANALYZE` çalıştırmak yine de önemlidir — istatistiksiz SQLite kaba varsayımlarla çalışır.

#### 4.4 MySQL Davranışı `[MySQL]`

MySQL maliyeti `EXPLAIN FORMAT=TREE` ile gösterir, ama **tek sayı** olarak (başlangıç/toplam ayrımı yok):

```
-> Nested loop inner join  (cost=1.83 rows=1.67)
    -> Filter: (s.durum = 'teslim_edildi')  (cost=1.25 rows=1.67)
        -> Table scan on s  (cost=1.25 rows=10)
    -> Single-row index lookup on k using PRIMARY (id=s.kullanici_id)  (cost=0.31 rows=1)
```

`rows=1.67` gibi **kesirli** tahminler verir — PostgreSQL tam sayıya yuvarlar.

MySQL'in ayırt edici özelliği: cost parametreleri GUC değil, **sistem tabloları**dır ve kalıcı olarak değiştirilebilir:

```sql
SELECT cost_name, default_value, cost_value FROM mysql.server_cost;
```
```
| disk_temptable_create_cost   |            20 |       NULL |
| disk_temptable_row_cost      |           0.5 |       NULL |
| key_compare_cost             |          0.05 |       NULL |
| memory_temptable_create_cost |             1 |       NULL |
| memory_temptable_row_cost    |           0.1 |       NULL |
| row_evaluate_cost            |            0.1 |       NULL |
```
```sql
SELECT cost_name, default_value, cost_value FROM mysql.engine_cost;
```
```
| io_block_read_cost     |             1 |       NULL |
| memory_block_read_cost |          0.25 |       NULL |
```

`cost_value` NULL ise varsayılan geçerlidir. `io_block_read_cost` PostgreSQL'in `seq_page_cost`'una, `memory_block_read_cost` ise buffer pool'dan okumaya karşılık gelir — PostgreSQL'de bu ayrım `effective_cache_size` üzerinden dolaylı yapılır.

**Üç motorun maliyet şeffaflığı:**

| | Maliyet gösterimi | Ayarlanabilir mi? | İstatistik |
|---|---|---|---|
| PostgreSQL | `başlangıç..toplam` | GUC (oturum/global) | `pg_stats` + `CREATE STATISTICS` |
| MySQL 8.4 | tek sayı | **sistem tablosu** (kalıcı) | `information_schema.statistics` |
| SQLite | **gösterilmez** | hayır | `sqlite_stat1` |

Daha derin karşılaştırma **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)**'e aittir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

> Ölçümler `test_perf` tezgâhında (200K müşteri, 1M sipariş). Kurulum: `psql -d sql_egitim -f seed/perf_harness.sql`, ardından `psql -d sql_egitim -f seed/tezgah/m04b.sql` (deney şeması `test_m04b`) ve oturumda `SET search_path = test_perf, egitim, public;`
> Tüm `EXPLAIN ANALYZE` ölçümleri `jit=off` ile ([M04a](M04a_join_mekanigi.md) §7 Tuzak 1).

#### Örnek 1 — Cost model parametreleri

```sql
SELECT name, setting FROM pg_settings
WHERE name IN ('seq_page_cost','random_page_cost','cpu_tuple_cost',
               'cpu_index_tuple_cost','cpu_operator_cost') ORDER BY name;
```

```
         name         | setting
----------------------+---------
 cpu_index_tuple_cost | 0.005
 cpu_operator_cost    | 0.0025
 cpu_tuple_cost       | 0.01
 random_page_cost     | 4
 seq_page_cost        | 1
```

**Yorum:** Beş sayı, tüm plan seçimlerinin temeli. Oranlara dikkat: rastgele bir sayfa okumak sıralıdan **4 kat** pahalı sayılıyor; bir satırı CPU'da işlemek bir sayfa okumanın **yüzde biri**. Bu oranlar dönen disk çağından kalma — SSD'de `random_page_cost` gerçekte 1'e yakındır (§5 Örnek 10).

#### Örnek 2 — Maliyeti elle hesapla ★

Önce katalogdan gerçek sayıları al:

```sql
SELECT relname, relpages, reltuples::bigint FROM pg_class
WHERE relname IN ('siparis','musteri') ORDER BY relname;
```

```
 relname | relpages | reltuples
---------+----------+-----------
 musteri |     1472 |    200000
 siparis |     6400 |   1000000
```

Planner ne diyor?

```sql
EXPLAIN SELECT * FROM test_perf.siparis;
```

```
 Seq Scan on siparis  (cost=0.00..16400.00 rows=1000000 width=18)
```

Şimdi §3.2'deki formülü uygula:

```sql
SELECT relpages || ' * ' || (SELECT setting FROM pg_settings WHERE name='seq_page_cost')
    || '  +  ' || reltuples::bigint || ' * ' || (SELECT setting FROM pg_settings WHERE name='cpu_tuple_cost')
    || '  =  ' || (relpages * 1.0 + reltuples * 0.01)::numeric(12,2) AS elle_hesap
FROM pg_class WHERE relname='siparis';
```

```
                elle_hesap
------------------------------------------
 6400 * 1  +  1000000 * 0.01  =  16400.00
```

**Yorum:** `16400.00` — planner'ın söylediği sayının **kuruşu kuruşuna aynısı.** Cost model bir sihir değil; katalog verisi + beş parametre ile aritmetiktir.

Başlangıç maliyeti `0.00`: `Seq Scan` ilk satırı hemen üretebilir, önce yapması gereken bir hazırlık yoktur.

#### Örnek 3 — Başlangıç maliyeti neden önemli?

```sql
EXPLAIN SELECT * FROM test_perf.siparis ORDER BY tutar;
```

```
 Sort  (cost=136567.84..139067.84 rows=1000000 width=18)
   Sort Key: tutar
   ->  Seq Scan on siparis  (cost=0.00..16400.00 rows=1000000 width=18)
```

Şimdi `LIMIT 10` ekle:

```sql
EXPLAIN SELECT * FROM test_perf.siparis ORDER BY tutar LIMIT 10;
```

```
 Limit  (cost=20570.71..20571.88 rows=10 width=18)
   ->  Gather Merge  (cost=20570.71..117799.80 rows=833334 width=18)
         Workers Planned: 2
         ->  Sort  (cost=19570.69..20612.36 rows=416667 width=18)
               Sort Key: tutar
               ->  Parallel Seq Scan on siparis  (cost=0.00..10566.67 rows=416667 width=18)
```

**Yorum — plan tamamen değişti:**

- `LIMIT`'siz planın başlangıç maliyeti **136.567**; `Sort` ilk satırı vermeden tüm veriyi sıralamak zorunda.
- `LIMIT 10` ile başlangıç maliyeti **20.570**'e indi — 6.6 kat düşük. Düşüşün asıl kaynağı **paralellik değil, sınırlı sıralamadır** (bounded sort): planner `LIMIT`'i `Sort`'a iletir; 1M satırın hepsini sıralamak yerine yalnız en küçük 10'unu bir yığında tutan **top-N heapsort** seçilir (`EXPLAIN ANALYZE`'de `Sort Method: top-N heapsort  Memory: 17kB`). Maliyet `N·log N` yerine `N·log 10` ile hesaplanır. Paralel planı kapatınca (`SET max_parallel_workers_per_gather = 0`) da sıralamanın başlangıç maliyeti benzer oranda (PG 17.5'te ~5.4×) düşer; işçiler yalnız taramayı bölüştürür.
- `LIMIT` yalnızca 10 satır isteyeceği için planner, ilk satırları en ucuza veren planı seçer.

Bu, iki sayılık maliyet çiftinin varlık sebebidir: aynı plan "hepsini istiyorum" için iyi, "ilk 10'unu istiyorum" için kötü olabilir.

#### Örnek 4 — Seçicilik doğru çalıştığında

```sql
EXPLAIN SELECT * FROM test_perf.siparis WHERE musteri_id = 42;
```

```
 Index Scan using siparis_musteri_id_idx on siparis  (cost=0.42..23.92 rows=5 width=18)
   Index Cond: (musteri_id = 42)
```

```sql
SELECT count(*) FROM test_perf.siparis WHERE musteri_id = 42;   -- 5
```

**Yorum:** Tahmin `rows=5`, gerçek `5`. **Tam isabet.** Tezgâhtaki her müşterinin tam 5 siparişi var; dağılım düzgün ve planner bunu istatistikten biliyor. Böyle bir tahminle doğru algoritmayı seçmek kolaydır ([M04a](M04a_join_mekanigi.md) Örnek 9'da bu sorgunun Nested Loop ile 0.017 ms'de bittiğini görmüştük).

#### Örnek 5 — Planner neye bakıyor? `pg_stats`

```sql
SELECT attname, n_distinct, null_frac,
       array_length(most_common_vals,1) AS mcv_adet,
       array_length(histogram_bounds,1) AS histogram_adet
FROM pg_stats WHERE schemaname='test_perf' AND tablename='siparis' ORDER BY attname;
```

```
  attname   | n_distinct | null_frac | mcv_adet | histogram_adet
------------+------------+-----------+----------+----------------
 id         |         -1 |         0 |          |            101
 musteri_id |   -0.18937 |         0 |          |            101
 tarih      |        730 |         0 |        2 |            101
 tutar      |      98417 |         0 |          |            101
```

**Yorum — üç sütunu okumayı öğren:**

- **`n_distinct` negatifse orandır**, pozitifse mutlak sayıdır. `id` için `-1` = "her satır benzersiz" (1.000.000 farklı değer). `musteri_id` için `-0.18937` = satırların %18,9'u kadar farklı değer ≈ 189.370 (gerçek: 200.000, %5 sapma). `tarih` için `730` mutlak sayıdır — tam doğru (2 yıllık veri).
- **`mcv_adet`** (most common values): yalnızca `tarih` için 2 değer saklanmış. Çarpık dağılımlarda planner en sık değerleri ayrıca tutar; düzgün dağılımda gerek duymaz.
- **`histogram_adet`** 101: sütun değerleri 100 eşit kovaya bölünmüş. Aralık sorgularının (`BETWEEN`, `<`) seçiciliği buradan hesaplanır.

Bu üç yapı, planner'ın veri hakkında bildiği **her şeydir**. Yanlış plan gördüğünde bakılacak ilk yer burasıdır.

#### Örnek 6 — Bağımsızlık varsayımı çöküyor ★★

`test_m04b` izole şemasında, **fonksiyonel bağımlı** iki sütun kuralım — her ilçe tam bir ile aittir:

```sql
CREATE TABLE test_m04b.adres AS
SELECT g AS id, (g % 100) AS ilce, (g % 100)/10 AS il
FROM generate_series(1,500000) g;
ANALYZE test_m04b.adres;
```

Tek tek tahminler **doğru**:

```sql
EXPLAIN SELECT * FROM test_m04b.adres WHERE ilce = 42;
--  rows=5150      (gerçek 5000)  ✅
EXPLAIN SELECT * FROM test_m04b.adres WHERE il = 4;
--  rows=50717     (gerçek 50000) ✅
```

Ama **birlikte** kullanılınca:

```sql
EXPLAIN SELECT * FROM test_m04b.adres WHERE ilce = 42 AND il = 4;
```

```
 Gather  (cost=1000.00..8215.96 rows=522 width=12)
   ->  Parallel Seq Scan on adres  (cost=0.00..7163.76 rows=307 width=12)
         Filter: ((ilce = 42) AND (il = 4))
```

```sql
SELECT count(*) FROM test_m04b.adres WHERE ilce = 42 AND il = 4;   -- 5000
```

**Tahmin 522, gerçek 5000 — 9.6 kat düşük.**

**Mekanizma (§3.4):** Planner iki koşulun bağımsız olduğunu varsayıp seçicilikleri çarptı:

```
(5150 / 500000) × (50717 / 500000) × 500000  ≈  522
```

Oysa `ilce=42` zaten `il=4`'ü **garanti ediyor**; ikinci koşul hiçbir satır elemiyor. Doğru cevap ilk koşulun kendisidir: 5000.

**Neden önemli:** Bu tahminle planner, sonuç kümesini olduğundan 10 kat küçük sanır. Küçük sonuç → Nested Loop seçer. Gerçekte sonuç büyükse, o Nested Loop milyonlarca kez döner. §2'deki 4000 kat sapma tam olarak böyle doğar.

#### Örnek 7 — `CREATE STATISTICS` ile düzeltme ★★

```sql
CREATE STATISTICS test_m04b.st_ilce_il (dependencies) ON ilce, il FROM test_m04b.adres;
ANALYZE test_m04b.adres;
EXPLAIN SELECT * FROM test_m04b.adres WHERE ilce = 42 AND il = 4;
```

```
 Gather  (cost=1000.00..8680.46 rows=5167 width=12)
   ->  Parallel Seq Scan on adres  (cost=0.00..7163.76 rows=3039 width=12)
         Filter: ((ilce = 42) AND (il = 4))
```

| | Tahmin | Gerçek | Hata |
|---|---|---|---|
| İstatistik **öncesi** | 522 | 5000 | **9.6× düşük** |
| İstatistik **sonrası** | **5167** | 5000 | **%3,3** |

⚠️ **Bu sayılar tam olarak tekrarlanmaz — ve sebebi öğretici.** `ANALYZE` tabloyu baştan sona okumaz, **rastgele örnekler**. Her çalıştırmada istatistik biraz farklı çıkar. Beş `ANALYZE` turu ölçüldü:

| | Ölçülen aralık | Gerçek | Sonuç |
|---|---|---|---|
| İstatistiksiz | **469 – 535** | 5000 | 9.4–10.7× düşük |
| İstatistikli | **4.667 – 5.333** | 5000 | **±%7 bant** |

Kendi ortamında farklı sayılar görürsen hata yapmıyorsun. Önemli olan **büyüklük mertebesi**: istatistiksiz tahmin on kat sapıyor, istatistikli tahmin gerçeğin etrafında dar bir bantta salınıyor. Planner'ın kararı için bu fark belirleyicidir; ±%7 salınım değildir.

(Örneklem boyutu `default_statistics_target` ile ayarlanır — varsayılan 100. Artırmak tahmini iyileştirir, `ANALYZE` süresini uzatır. [M17](M17_performans_tuning.md)'nin konusu.)

Planner ne öğrendi?

```sql
SELECT stxname, stxddependencies FROM pg_statistic_ext x
JOIN pg_statistic_ext_data d ON d.stxoid = x.oid WHERE stxname = 'st_ilce_il';
```

```
  stxname   |   stxddependencies
------------+----------------------
 st_ilce_il | {"2 => 3": 1.000000}
```

**Yorum:** `"2 => 3": 1.000000` — "2 numaralı sütun (ilce), 3 numaralı sütunu (il) **1.0 derecede belirler**". Yani tam fonksiyonel bağımlılık. Planner artık `il=4` koşulunun ek bir eleme yapmadığını biliyor.

**Tek DDL ifadesi, 9.6 kat hatayı %3'e indirdi.** §2'deki ekibin `enable_nestloop=off` yerine yapması gereken şey buydu.

#### Örnek 8 — `CREATE STATISTICS`'in sınırı

```sql
EXPLAIN SELECT * FROM test_perf.musteri WHERE sehir_id = 5 AND id % 1000 = 5;
```

```
 Gather  (cost=1000.00..4530.92 rows=1 width=23)
   ->  Parallel Seq Scan on musteri  (cost=0.00..3530.82 rows=1 width=23)
         Filter: ((sehir_id = 5) AND ((id % 1000) = 5))
```

```sql
SELECT count(*) FROM test_perf.musteri WHERE sehir_id = 5 AND id % 1000 = 5;   -- 200
```

**Tahmin 1, gerçek 200 — 200 kat sapma.** Ve buraya `CREATE STATISTICS (dependencies) ON sehir_id, id` eklemek **işe yaramaz** (denendi, `rows=1` kaldı).

**Neden:** `id % 1000` bir **ifadedir**, düz sütun değil. Sütun istatistikleri ifadelerin dağılımını bilmez; planner ifade için sabit bir varsayılan seçicilik kullanır.

**Çözümler:** (a) PostgreSQL 14+ ile ifade üzerinde istatistik: `CREATE STATISTICS ... ON (id % 1000), sehir_id FROM ...`; (b) ifadeyi kalıcı bir sütuna (generated column) taşımak; (c) ifade index'i kurmak — index'in kendi istatistiği olur ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)).

**Genel ders:** `WHERE` içinde sütunu bir ifadeye sarmak yalnızca index kullanımını engellemez ([M02](M02_select_temelleri.md) §10, [M04a](M04a_join_mekanigi.md) §8.2), **kardinalite tahminini de kör eder.** İki ayrı ceza, tek sebep.

#### Örnek 9 — Geçiş noktası: seçicilik algoritmayı seçiyor ★

Aynı sorgu, yalnızca eşik değişiyor:

```sql
EXPLAIN (COSTS OFF) SELECT count(*) FROM test_perf.siparis s
  JOIN test_perf.musteri m ON m.id=s.musteri_id WHERE s.musteri_id < 1000;
```

```
 Aggregate
   ->  Nested Loop
         ->  Index Only Scan using siparis_musteri_id_idx on siparis s
               Index Cond: (musteri_id < 1000)
         ->  Index Only Scan using musteri_pkey on musteri m
               Index Cond: (id = s.musteri_id)
```

```sql
-- yalnızca 1000 → 2000
EXPLAIN (COSTS OFF) ... WHERE s.musteri_id < 2000;
```

```
 Finalize Aggregate
   ->  Gather
         ->  Partial Aggregate
               ->  Hash Join
                     Hash Cond: (m.id = s.musteri_id)
                     ->  Parallel Seq Scan on musteri m
                     ->  Hash
                           ->  Index Only Scan using siparis_musteri_id_idx on siparis s
                                 Index Cond: (musteri_id < 2000)
```

**İkili aramayla geçiş noktası daraltıldı:**

| Eşik | Seçilen algoritma |
|---|---|
| < 1.000 | Nested Loop |
| < 1.100 | Nested Loop |
| **< 1.300** | **Hash Join** ← geçiş burada |
| < 2.000 | Hash Join |

Maliyetlere bakınca kararın gerekçesi görünür:

```
< 1000:  Nested Loop  (cost=4415.26)  rows=4610
< 2000:  Hash Join    (cost=5179.23)  rows=5426
```

**Yorum:** `< 1000`'de Nested Loop 4415'e mal oluyor; iç tarafı 4610 kez index'le taramak ucuz. Eşik büyüdükçe bu tekrar sayısı artıyor ve bir noktada `musteri` tablosunu bir kez tarayıp hash'lemek daha ucuz hale geliyor.

**Bu, [M04a](M04a_join_mekanigi.md)'nın sorusunun cevabıdır:** "Hangisi ne zaman kazanır?" — sabit bir kural yok, **seçiciliğe bağlı bir eşik** var ve planner onu maliyetle buluyor. [M04a](M04a_join_mekanigi.md) Örnek 6'da geniş sonuçta Merge/Hash, Örnek 9'da dar sonuçta Nested Loop kazanmıştı; işte aradaki sınır.

#### Örnek 10 — `random_page_cost` planı değiştiriyor

```sql
SHOW random_page_cost;   -- 4
EXPLAIN SELECT * FROM test_perf.siparis WHERE musteri_id BETWEEN 1 AND 20000;
```

```
 Bitmap Heap Scan on siparis  (cost=1573.39..9449.93 rows=98436 width=18)
   Recheck Cond: ((musteri_id >= 1) AND (musteri_id <= 20000))
   ->  Bitmap Index Scan on siparis_musteri_id_idx  (cost=0.00..1548.79 rows=98436 width=0)
```

```sql
SET random_page_cost = 1.1;   -- SSD gerçekliği
EXPLAIN SELECT * FROM test_perf.siparis WHERE musteri_id BETWEEN 1 AND 20000;
```

```
 Index Scan using siparis_musteri_id_idx on siparis  (cost=0.42..8924.99 rows=98436 width=18)
```

**Yorum:** Tek parametre değişti, plan **`Bitmap Heap Scan`'den `Index Scan`'e** geçti.

- `random_page_cost=4` iken planner rastgele erişimden korkar; önce bitmap kurup sayfaları sıralı okumayı tercih eder.
- `1.1` iken rastgele erişim ucuzdur; doğrudan index taraması kazanır.

> **Sayıların oynaklığı üzerine not ([M11](M11_query_planner_explain.md) sınır düzenlemesinde yeniden koşuldu).** Yukarıdaki maliyet sayıları `ANALYZE`'ın o anki **örneklemine** bağlıdır. Aradan geçen `ANALYZE` koşumlarından sonra aynı iki sorgu şunu verdi: `Bitmap Heap Scan (cost=1617.59..9535.40 rows=101187)` ve `Index Scan (cost=0.42..8965.16 rows=101187)` — yani maliyetler ~%3, satır tahmini ~%2.8 kaydı. **Plan tipi değişimi (Bitmap → Index Scan) aynen tekrarlandı.** Ders: bir maliyet sayısı bir *ölçüm*dür, sabit değil; iki plan arasındaki **karar** ise istatistik gürültüsüne karşı dayanıklıdır. Bir plan iddiasını sayıya değil karara dayandır.

**Üretim notu:** Varsayılan `4.0` dönen disk varsayar. SSD/NVMe üzerinde `1.1`–`2.0` gerçeğe çok daha yakındır ve index kullanımını artırır. Ama bu **sunucu geneli** bir karardır; ölçmeden değiştirilmemelidir. Ayrıca `effective_cache_size`'ı doğru ayarlamak çoğu zaman daha büyük kazanç sağlar ([M17](M17_performans_tuning.md)).

> **İkinci bağımsız ölçüm — [M10a](M10a_btree_secim_stratejisi.md) §9.2.** Bu parametrenin etkisi [M10a](M10a_btree_secim_stratejisi.md)'da farklı bir eksende yeniden ölçüldü: aynı sorgu üzerinde `random_page_cost`'u 1.0'dan 8.0'a tarayarak `Bitmap Heap Scan → Seq Scan` devrilme eşiğinin **%70'ten %30'a** kaydığı gösterildi. Burada gördüğün "tek parametre planı değiştirir" gözlemi, orada "eşik diye ezberlenen yüzdeler aslında bu parametrenin fonksiyonudur" sonucuna dönüşüyor. İki ölçüm kasıtlı olarak ayrı tutuldu — burada *plan tipi* değişimi, orada *eşik konumu* değişimi ölçülüyor.

#### Örnek 11 — Bayat istatistik

```sql
CREATE TABLE test_m04b.buyuyen (id INT, deger INT);
INSERT INTO test_m04b.buyuyen SELECT g, g%10 FROM generate_series(1,100) g;
ANALYZE test_m04b.buyuyen;
EXPLAIN SELECT * FROM test_m04b.buyuyen WHERE deger = 5;
```

```
 Seq Scan on buyuyen  (cost=0.00..2.25 rows=10 width=8)
```

Tablo 5000 kat büyüyor, ama `ANALYZE` **çalıştırılmıyor**:

```sql
INSERT INTO test_m04b.buyuyen SELECT g, g%10 FROM generate_series(101,500000) g;
EXPLAIN (ANALYZE, TIMING OFF) SELECT count(*) FROM test_m04b.buyuyen WHERE deger = 5;
```

```
 ->  Parallel Seq Scan on buyuyen  (cost=0.00..3840.21 rows=13018 width=0) (actual rows=25000 loops=2)
       Filter: (deger = 5)
       Rows Removed by Filter: 225000
 Execution Time: 12.020 ms
```

`ANALYZE` sonrası:

```
 ->  Parallel Seq Scan on buyuyen  (cost=0.00..5889.47 rows=29451 width=0) (actual rows=25000 loops=2)
 Execution Time: 10.846 ms
```

**Yorum — beklenenden ilginç bir sonuç:**

Paralel düğümde iki sayı **farklı ölçektedir**: `actual rows` döngü başına ortalamadır (`loops=2` → toplam gerçek 50.000), tahmin ise **işçi başınadır** ve toplamı bulmak için *paralel bölene* çarpılır. 1 işçi + lider için bölen **1.7**'dir (lider kendi payının ~%70'ini taşır: 1 + (1 − 0.3)).

| Durum | Tahmin (işçi başı) | Tahmin (toplam = ×1.7) | Gerçek toplam | Hata |
|---|---|---|---|---|
| 100 satırlık istatistik | 10 | 10 | — | — |
| Büyüdü, `ANALYZE` yok | **13.018** | ~22.100 | 50.000 | **~%56 düşük** |
| `ANALYZE` sonrası | ~29.000 | ~50.000 | 50.000 | **≈ %0** |

*(Tahmini işçi başı satırla doğrudan `actual rows` ile kıyaslamak yanlış sonuç verir: önceki sürümde "%48 düşük / %17 yüksek" yazıyordu — iki ölçeği karıştırmanın tipik hatası.)*

**Bir ayrıntı — hangi sayı tekrarlanır, hangisi tekrarlanmaz:** `13.018` her koşuda **birebir aynı** çıkar, çünkü örneklemeden değil, `relpages` büyümesinin deterministik ölçeklenmesinden gelir. `ANALYZE` sonrası değer ise turdan tura oynar (ölçülen: 29.039 · 29.275 · 29.451) — çünkü artık gerçek örneklem devrededir (Örnek 7'deki aynı sebep).

Dikkat: `ANALYZE` yapılmadığında tahmin **10'da kalmadı**, 13.018'e çıktı. Çünkü PostgreSQL `reltuples`'ı körü körüne kullanmaz; tablonun **fiziksel sayfa sayısındaki büyümeyi** görüp tahmini ölçekler. Bu bir güvenlik ağıdır — ama yalnızca satır sayısını düzeltir, **dağılımı düzeltmez**.

Bu örnekte dağılım değişmediği için hata sınırlı kaldı (~%56) ve `ANALYZE` onu tamamen kapattı. Gerçek sistemlerde yeni veri genelde yeni değerler getirir; o zaman histogram ve MCV bayatlar ve hata çok daha büyük olur.

**Üretimde:** `autovacuum` varsayılan olarak `ANALYZE`'ı otomatik çalıştırır. Ama toplu yükleme (bulk load) sonrası otomatik tetikleme gecikebilir; büyük `INSERT`/`COPY` işlemlerinden sonra **elle `ANALYZE`** çalıştırmak standart pratiktir.

---

### 6. LABORATUVAR — SV1 → SV4

*(Faz profili: Çekirdek → Laboratuvar ★★★★☆)*

**Ön koşul:** `psql -d sql_egitim -f seed/perf_harness.sql`

#### SV1 — Çalıştır & Gözlemle

```sql
SELECT relname, relpages, reltuples::bigint FROM pg_class WHERE relname='musteri';
EXPLAIN SELECT * FROM test_perf.musteri;
```

**Gözlem sorusu:** `musteri` için maliyeti Örnek 2'deki formülle elle hesapla. Planner'ın sayısıyla tutuyor mu? (`relpages=1472`, `reltuples=200000` → beklenen sonucu kendin bul.)

#### SV2 — Modifiye Et & Hipotez Kur

Çalıştırmadan önce her birinin planını **tahmin et**, sonra doğrula:

```sql
-- (a)
EXPLAIN SELECT * FROM test_perf.siparis ORDER BY tutar LIMIT 1;
-- (b)
EXPLAIN SELECT * FROM test_perf.siparis ORDER BY tutar LIMIT 100000;
-- (c)
SET random_page_cost = 1.1;
EXPLAIN SELECT * FROM test_perf.siparis WHERE musteri_id BETWEEN 1 AND 50000;
RESET random_page_cost;
```

**Hipotez kontrolü:** (a) ile (b) neden farklı plan seçiyor? Başlangıç maliyeti hangi noktada önemsizleşiyor? (c)'de plan değişti mi, değişmediyse neden?

#### SV3 — Sıfırdan Yaz

1. `test_perf.siparis` üzerinde tahminin **isabetli** olduğu bir `WHERE` yaz; `rows=` ile `actual rows=`'u karşılaştırarak kanıtla.
2. Tahminin **saptığı** bir sorgu yaz (ipucu: iki korelasyonlu koşul veya bir ifade). Sapma oranını hesapla.
3. Örnek 6'daki tabloyu kendin kur, `CREATE STATISTICS`'siz ve `CREATE STATISTICS`'li tahminleri tablola.
4. `ndistinct` tipli istatistik (`CREATE STATISTICS ... (ndistinct) ON ...`) ne zaman işe yarar? `GROUP BY ilce, il` sorgusunda tahmini ölçerek göster.
5. Örnek 9'daki geçiş noktasını **`musteri` tarafından** bul: `WHERE m.id < N` ile tarama yap, algoritmanın değiştiği N'i belirle. Neden `siparis` tarafındakinden farklı?

#### SV4 — Üretim Senaryosu `[ZORUNLU]`

**Senaryo:** §2'deki rapor sana devredildi. Sorgu şu:

```sql
SELECT count(*) FROM test_m04b.adres WHERE ilce = 42 AND il = 4;
```

Bir meslektaşın "planner yanlış seçiyor" deyip başına `SET enable_seqscan=off;` eklemiş.

**Görevler:**
1. `EXPLAIN (ANALYZE)` al. `rows=` ile `actual rows=` arasındaki sapmayı **sayısal olarak** raporla.
2. Sapmanın kök nedenini §3.4'e dayanarak açıkla. Sorun algoritmada mı, tahminde mi?
3. `enable_seqscan=off`'u **kaldır** ve doğru müdahaleyi uygula. Tahmin ne kadar düzeldi?
4. Meslektaşının çözümüyle seninkini karşılaştır: veri 10 kat büyüdüğünde hangisi ayakta kalır ve **neden**?
5. `CREATE STATISTICS` ücretsiz mi? `ANALYZE` süresine etkisini ölç (`\timing` ile istatistikli ve istatistiksiz karşılaştır). Hangi durumda bu maliyeti ödemezsin?

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — Kötü planı `enable_*` ile "düzeltmek" ★★

```sql
SET enable_nestloop = off;   -- ❌ semptomu örter
```

**Neden yanlış:** Üç ayrı zarar verir. (a) Kök neden (yanlış tahmin) yerinde kalır. (b) Veri değişince zorlama yanlış tarafa çalışır — §2'deki 20 kat yavaşlama. (c) [M04a](M04a_join_mekanigi.md) §7'de kanıtlandığı gibi maliyeti 10 milyar şişirip **JIT'i tetikler**.

**Doğrusu:** Önce `rows=` ile `actual rows=`'u karşılaştır. Sapma varsa `CREATE STATISTICS` veya `ANALYZE`. Sapma yoksa sorun gerçekten başka yerdedir (index eksikliği, `work_mem`).

#### Tuzak 2 — `WHERE`'de sütunu ifadeye sarmak

```sql
WHERE id % 1000 = 5           -- ❌ tahmin rows=1, gerçek 200
WHERE lower(ad) = 'x'         -- ❌ index de kullanılmaz
```

**Kanıt:** Örnek 8 — 200 kat sapma, ve `CREATE STATISTICS` düz sütunlarda tanımlıysa işe yaramaz.

**Doğrusu:** İfade index'i ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)), ifade üzerinde istatistik, veya generated column.

#### Tuzak 3 — Maliyeti milisaniye sanmak

`cost=16400` **16400 ms değildir.** Birimi "bir sayfanın sıralı okunması"dır. İki planın maliyetini karşılaştırabilirsin; maliyetten süre tahmin edemezsin.

#### Tuzak 4 — Toplu yüklemeden sonra `ANALYZE` unutmak

**Kanıt:** Örnek 11 — 5000 kat büyüyen tabloda toplam tahmin ~%56 saptı. PostgreSQL sayfa büyümesini görüp kısmen telafi eder, ama **dağılımı** düzeltmez.

**Doğrusu:** Büyük `INSERT`/`COPY` sonrası elle `ANALYZE`.

#### Tuzak 5 — `random_page_cost`'u ölçmeden değiştirmek

Örnek 10'da `4 → 1.1` planı değiştirdi. Cazip görünür, ama bu **sunucu geneli** bir karardır ve tüm sorguları etkiler. Depolama gerçekten SSD değilse index'e aşırı yönelme performansı düşürür.

**Doğrusu:** Önce `effective_cache_size`'ı doğru ayarla; `random_page_cost`'u ancak ölçümle değiştir ([M17](M17_performans_tuning.md)).

#### Tuzak 6 — `n_distinct`'in işaretini yanlış okumak

`n_distinct = -0.18937` "eksi bir şey" değil, **orandır**: satırların %18,9'u kadar farklı değer. Pozitif değer mutlak sayıdır. Karıştırmak, istatistiği tamamen yanlış yorumlamaya yol açar (Örnek 5).

---

### 8. GÜVENLİK GÖZÜYLE

*(Faz profili: Çekirdek → ★★★☆☆)*

#### 8.1 İstatistikler bilgi sızdırır

`pg_stats` görünümü **gerçek veri değerlerini** içerir: `most_common_vals` sütunda en sık geçen değerleri, `histogram_bounds` ise dağılımın sınır değerlerini açıkça saklar.

PostgreSQL bunu bilir ve `pg_stats`'a erişimi kısıtlar: görünüm her satırı `has_column_privilege(..., 'SELECT')` ile süzer, yani kullanıcı yalnız **okuma yetkisi olduğu sütunların** istatistiklerini görür — sütun düzeyinde `GRANT SELECT (ad) ON ...` verilmişse `maas` sütununun MCV/histogram'ı görünmez. (Ham `pg_statistic` tablosu yalnız superuser'a açıktır.) Kalan riskler başka yerdedir: (1) tablo sahibi ve superuser her şeyi görür; (2) `CREATE STATISTICS` ile oluşturulan genişletilmiş istatistikler (`pg_stats_ext`, `pg_stats_ext_exprs`) ayrı görünümlerdir ve erişim kuralları sütun izninden farklı işler — hassas tabloda kullanmadan önce sürümünün belgesini kontrol et; ifade istatistikleri **ifadenin değerlerini** saklar; (3) okuyabildiğin sütunlar üzerinden `EXPLAIN`'in satır tahminleri dağılım hakkında ipucu verir (§8.2).

**Savunma:** Gerçekten hassas sütunlar (maaş, TC kimlik, sağlık verisi) **ayrı tabloda** tutulmalı, aynı tabloda sütun izniyle korunmaya çalışılmamalıdır. Kolon bazlı gizlilik, satır bazlı güvenlikle (RLS — [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)) birlikte tasarlanmalıdır.

#### 8.2 Kardinalite tahmini bir zamanlama kanalıdır

Örnek 9'da gördük: seçicilik değişince plan değişiyor ve **süre kategorik olarak farklılaşıyor** (Nested Loop ↔ Hash Join). Bir saldırgan, yanıt süresini ölçerek sorgunun kaç satır döndürdüğü hakkında çıkarım yapabilir — sonuç kendisine gösterilmese bile.

Klasik örnek: "kullanıcı adı var mı?" sorgusu sonucu gizlese bile, var olan ve olmayan kullanıcı için farklı plan/süre üretiyorsa bilgi sızar.

**Savunma:** Kimlik doğrulama gibi hassas yollarda sabit-zamanlı davranış hedefle; sonucu uygulama katmanında normalize et. Bu, SQL'den çok uygulama tasarımı meselesidir ama kökü plan seçiminde olduğu için burada anılmayı hak eder.

#### 8.3 `CREATE STATISTICS` yetkisi

`CREATE STATISTICS` tablo sahibi yetkisi gerektirir — yani rastgele bir kullanıcı ekleyemez. Ama tersi de doğru: **istatistik nesnesi tablo ile birlikte `DROP` edilir.** Şema göçlerinde tablo yeniden oluşturulursa istatistikler sessizce kaybolur ve planlar bozulur.

**Savunma:** `CREATE STATISTICS` ifadelerini şema tanımının parçası olarak versiyonla; migration script'lerine dahil et.

---

### 9. PERFORMANS BOYUTU

*(Faz profili: Çekirdek → ★★★☆☆)*

Bu modülün performans dersi tek cümlede: **planı değil, plana giden bilgiyi optimize et.**

**Ölçülmüş sonuçlar:**

| Müdahale | Tahmin öncesi | Tahmin sonrası | Hata |
|---|---|---|---|
| `CREATE STATISTICS (dependencies)` | 522 | **5.167** | 9.6× → **%3,3** |
| `ANALYZE` (bayat istatistik) | 13.018 (işçi başı; toplam ~22.100) | 29.451 (toplam ~50.000) | ~%56 → ≈%0 |
| İfade üzerinde istatistik yok | 1 | — | **200× (düzelmedi)** |

**Teşhis akışı — plan kötüyse sırayla sor:**

```
1. rows= ile actual rows= arasında büyük sapma var mı?
   ├─ EVET → tahmin sorunu
   │   ├─ Tablo yakında çok büyüdü mü?      → ANALYZE
   │   ├─ Koşullar korelasyonlu mu?          → CREATE STATISTICS (dependencies)
   │   ├─ GROUP BY çok sütunlu mu?           → CREATE STATISTICS (ndistinct)
   │   └─ Sütun ifadeye mi sarılmış?         → ifade index'i / generated column
   └─ HAYIR → tahmin doğru, sorun başka yerde
       ├─ Batches > 1 mi?                    → work_mem (M04a §5)
       ├─ loops çok büyük mü?                → index eksik (M10)
       └─ Sort düğümü pahalı mı?             → index sırası kullanılabilir mi (M04a Örnek 6)
```

Bu akış, [M04a](M04a_join_mekanigi.md)'nın teşhis rehberiyle birleşince join performansının tamamını kapsar.

**Maliyeti unutma:** `CREATE STATISTICS` bedava değildir — `ANALYZE` süresini uzatır ve her istatistik nesnesi bakım gerektirir. Yalnızca **ölçülmüş** bir tahmin hatası varsa ekle. SV4 sorusu 5 bunu inceletiyor.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — Tahmin sapması avı

Üretimde kötü planları sistematik bulmanın yolu, tahmin/gerçek oranını taramaktır:

```sql
EXPLAIN (ANALYZE, FORMAT JSON) <sorgu>;
```

JSON'da her düğümde `Plan Rows` (tahmin) ve `Actual Rows` (gerçek) alanları bulunur. Oranı 10'u aşan düğümler incelenmeye değerdir ([M04a](M04a_join_mekanigi.md) §10 Desen 2'de bu JSON'un nasıl ayrıştırıldığını gösterdik).

`auto_explain` eklentisi bunu üretimde otomatikleştirir: belirli süreyi aşan sorguların planlarını loga yazar. Yavaş sorgu avında standart araçtır.

#### Desen 2 — Migration'ın parçası olarak istatistik

Korelasyonlu sütunlar bir **şema özelliğidir**, geçici bir durum değil. Dolayısıyla istatistik tanımı da şemayla birlikte yaşamalıdır:

```sql
-- migration/003_adres_istatistik.sql
CREATE TABLE adres (id BIGSERIAL PRIMARY KEY, ilce INT, il INT);
CREATE STATISTICS st_adres_ilce_il (dependencies, ndistinct) ON ilce, il FROM adres;
```

§8.3'te belirtildiği gibi istatistik, tablo `DROP` edilirse kaybolur. Migration'a yazılmazsa bir gün sessizce yok olur ve plan bozulur.

#### Desen 3 — Toplu yükleme sonrası `ANALYZE`

ETL ve veri göçü akışlarının değişmez son adımı:

```sql
COPY hedef_tablo FROM '/veri/dosya.csv' CSV;
ANALYZE hedef_tablo;          -- ← atlanırsa sonraki sorgular bayat istatistikle çalışır
```

Örnek 11'de bunun etkisini ölçtük. `autovacuum` eninde sonunda çalışır, ama "eninde sonunda" ilk raporun yanlış planla koşmasını engellemez. Büyük yüklemelerde `ANALYZE`'ı akışın parçası yap.

---

### 11. MİNİ PROJE

**Görev:** `test_perf` ve kendi kuracağın bir tablo üzerinde **tahmin doğruluğu raporu** üret.

Şu sorgu ailesi için `rows=` ve `actual rows=` değerlerini tablola:

| # | Sorgu | Tahmin | Gerçek | Oran |
|---|---|---|---|---|
| 1 | `WHERE musteri_id = 42` | | | |
| 2 | `WHERE musteri_id < 1000` | | | |
| 3 | `WHERE tutar BETWEEN 100 AND 200` | | | |
| 4 | `WHERE id % 1000 = 5` (tek başına) | | | |
| 4b | `WHERE sehir_id=5 AND id % 1000 = 5` | | | |
| 5 | `WHERE ilce=42 AND il=4` (kendi tablon, istatistiksiz) | | | |
| 6 | Aynı sorgu, `CREATE STATISTICS` sonrası | | | |

**Kurallar:**
- Her ölçüm `EXPLAIN (ANALYZE, TIMING OFF)` ile, `jit=off`.
- Oran = gerçek / tahmin. **1.0'a ne kadar yakın, o kadar iyi.**
- Sapması en büyük iki sorgu için kök nedeni yaz (bağımsızlık varsayımı / ifade / bayat istatistik).
- 5 ve 6'yı karşılaştırıp `CREATE STATISTICS`'in kazancını yüzde olarak ver.

**Referans değerler** (hepsi çalıştırılarak doğrulandı):

| # | Tahmin | Gerçek | Oran |
|---|---|---|---|
| 1 | 5 | 5 | **1.00** ✅ |
| 2 | 4.610 | 4.995 | 1.08 ✅ |
| 3 | 97.833 | 100.010 | 1.02 ✅ |
| 4 | 1.000 | 200 | **0.20** ← 5× *fazla* tahmin |
| 4b | 1 | 200 | **200** ← 200× *az* tahmin |
| 5 | 522 | 5.000 | **9.58** |
| 6 | 5.167 | 5.000 | **0.97** ✅ |

⚠️ 5 ve 6 `ANALYZE` örneklemesine bağlıdır; senin ölçümün 5 için 469–535, 6 için 4.667–5.333 aralığında çıkabilir (§5 Örnek 7). Oranı raporla, sayıyı değil.

**4 ile 4b'yi karşılaştır — öğretici bir çift.** Aynı ifade tek başınayken planner 1.000 tahmin ediyor (5 kat *fazla*), `sehir_id=5` ile birleşince 1'e düşüyor (200 kat *az*). Yani ifade tahmini sadece yanlış değil, **yönü bile tutarsız**: tek başına şişiriyor, çarpım devreye girince çöküyor. Bu, §3.4'teki bağımsızlık varsayımının ifade belirsizliğiyle birleştiğinde nasıl katlandığını gösterir.

**Teslim:** Doldurulmuş tablo + iki kök neden analizi + `CREATE STATISTICS` kazanç yüzdesi.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M04b](../cevaplar/M04b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. `EXPLAIN` çıktısında `cost=0.00..16400.00` görüyorsun. İki sayı ne anlama geliyor ve `Sort` düğümünde neden ilk sayı sıfır olmaz?

2. Bir tabloda `relpages=1472`, `reltuples=200000`. `Seq Scan`'in maliyetini elle hesapla, sonra `EXPLAIN` ile doğrula. Tuttu mu?

3. Şu planda sorun ne? Teşhisini koy ve **iki farklı** müdahale öner; hangisini neden tercih edersin?
   ```
   Nested Loop  (cost=0.42..8.87 rows=1 width=12) (actual rows=5000 loops=1)
   ```

4. `n_distinct = -0.5` ne demektir? Tabloda 1.000.000 satır varsa kaç farklı değer beklenir?

5. Bir meslektaşın `SET enable_seqscan=off` ekleyerek raporu hızlandırmış. Bu çözümün üç ayrı sakıncasını say (biri [M04a](M04a_join_mekanigi.md)'dan). Doğru müdahaleyi `test_m04b.adres` üzerinde **çalıştırarak** göster.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Beş cost parametresini ve varsayılanlarını sayarım | ☐ Evet ☐ Hayır | |
| `Seq Scan` maliyetini elle hesaplar, planner ile doğrularım | ☐ Evet ☐ Hayır | |
| Başlangıç/toplam maliyet ayrımını `LIMIT` ile açıklarım | ☐ Evet ☐ Hayır | |
| `pg_stats`'ta `n_distinct`/MCV/histogram okurum | ☐ Evet ☐ Hayır | |
| Bağımsızlık varsayımının nerede çöktüğünü gösteririm | ☐ Evet ☐ Hayır | |
| `CREATE STATISTICS` ile tahmin hatasını düzeltir, ölçerim | ☐ Evet ☐ Hayır | |
| İstatistiğin ifadelerde neden çalışmadığını bilirim | ☐ Evet ☐ Hayır | |
| Algoritma geçiş noktasını deneyle bulurum | ☐ Evet ☐ Hayır | |
| Bayat istatistiği teşhis eder, `ANALYZE` ile düzeltirim | ☐ Evet ☐ Hayır | |
| Kötü planda "algoritma mı, tahmin mi?" ayrımını yaparım | ☐ Evet ☐ Hayır | |
| Üç motorun maliyet şeffaflığı farkını açıklarım | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım; `enable_*` yerine doğru müdahaleyi uyguladım | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M04b — PLANNER'IN SEÇİMİ: COST MODEL
──────────────────────────────────────────────────────────
Temel Kavram     : Kötü plan = planner'a yanlış bilgi.
                   Önce rows= ile actual rows='u karşılaştır.
Cost parametreleri (PG varsayılan):
  seq_page_cost 1.0 · random_page_cost 4.0
  cpu_tuple_cost 0.01 · cpu_index_tuple_cost 0.005
  cpu_operator_cost 0.0025
Maliyet formülü (elle doğrulandı):
  Seq Scan = relpages×seq_page_cost + reltuples×cpu_tuple_cost
  6400×1 + 1000000×0.01 = 16400.00  ← planner ile BİREBİR
cost=başlangıç..toplam
  Seq Scan  → 0.00 (ilk satır hemen)
  Sort      → yüksek (önce hepsini sıralar)
  LIMIT başlangıcı optimize eder, toplamı değil
Seçicilik:
  seçicilik(A AND B) = sel(A) × sel(B)  ← BAĞIMSIZLIK varsayımı
  Korelasyonluysa çöker: 522 tahmin / 5000 gerçek (9.6×)
  CREATE STATISTICS (dependencies) → 5167 (%3.3 hata)
  İfadelerde ÇALIŞMAZ: id%1000 → 1 tahmin / 200 gerçek
Geçiş noktası (ölçüldü):
  <1100 Nested Loop · <1300 Hash Join
  "Hangisi kazanır" sabit değil, seçiciliğe bağlı eşik
Altın Kural      : enable_* ile planı ZORLAMA — tahmini DÜZELT.
                   Zorlama veri değişince yanlış tarafa çalışır
                   ve JIT'i tetikler (M04a §7).
Tuzak            : maliyeti ms sanmak · n_distinct işaretini
                   yanlış okumak · toplu yükleme sonrası ANALYZE
                   unutmak · random_page_cost'u ölçmeden değiştirmek
Motor Farkı      : PG başlangıç..toplam + CREATE STATISTICS
                   MySQL tek sayı + mysql.server_cost tablosu (kalıcı)
                   SQLite maliyeti HİÇ göstermez (sqlite_stat1 tutar)
──────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL 17 — Planner Cost Constants:** https://www.postgresql.org/docs/17/runtime-config-query.html#RUNTIME-CONFIG-QUERY-CONSTANTS
- **PostgreSQL 17 — Row Estimation Examples** (bu modülün aritmetiğinin kaynağı): https://www.postgresql.org/docs/17/row-estimation-examples.html
- **PostgreSQL 17 — Extended Statistics (`CREATE STATISTICS`):** https://www.postgresql.org/docs/17/planner-stats.html#PLANNER-STATS-EXTENDED
- **PostgreSQL 17 — `CREATE STATISTICS` referansı:** https://www.postgresql.org/docs/17/sql-createstatistics.html
- **PostgreSQL 17 — `pg_stats` görünümü:** https://www.postgresql.org/docs/17/view-pg-stats.html
- **PostgreSQL 17 — `auto_explain`:** https://www.postgresql.org/docs/17/auto-explain.html
- **MySQL 8.4 — The Optimizer Cost Model:** https://dev.mysql.com/doc/refman/8.4/en/cost-model.html
- **SQLite — `ANALYZE` ve `sqlite_stat1`:** https://www.sqlite.org/lang_analyze.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

M04 tamamlandı. [M04a](M04a_join_mekanigi.md)'da üç join algoritmasının **nasıl** çalıştığını, burada planner'ın **neden** birini seçtiğini kurduk. Artık bir plan çıktısına bakıp hem düğümleri okuyabiliyor hem de kararın gerekçesini sorgulayabiliyorsun.

Ama şimdiye kadar hep **satırları** birleştirdik. Oysa gerçek raporların çoğu satırları birleştirmez, **özetler**: "şehir başına ciro", "aylık sipariş sayısı", "müşteri başına ortalama sepet".

**[M05](M05_aggregate_group_by.md) — Aggregate Fonksiyonlar + GROUP BY / HAVING** bu boşluğu doldurur. Ve doğrudan buraya bağlanır: [M03](M03_join_turleri.md) Örnek 10'da fan-out'un toplamları şişirdiğini görmüştük (43.300 → 86.600); orada tohumu atılan sorun [M05](M05_aggregate_group_by.md)'te `GROUP BY` ile birleşince asıl tehlikeli halini alır. Ayrıca bu modülde tanıştığımız `HashAggregate` düğümü ([M04a](M04a_join_mekanigi.md) §8.1'de bellek çarpanını ölçerken görmüştük) orada ana konu olacak — `Batches` satırı `GROUP BY` için de geçerlidir.

[M05](M05_aggregate_group_by.md)'e geçmeden SV4'ü tamamla: `enable_*` refleksini `CREATE STATISTICS` refleksiyle değiştirmek, bu müfredatın en yüksek getirili alışkanlık değişimidir.

---

#### Bu modülün [M11](M11_query_planner_explain.md)'e devrettikleri (sınır kaydı)

Bu modül planner'ın **kararını** öğretti: maliyet nasıl hesaplanır, tahmin nereden gelir, tahmin bozulunca ne yapılır. Ama `EXPLAIN` çıktısının kendisini bir **belge olarak okumayı** öğretmedi. Aşağıdaki konular **[M11](M11_query_planner_explain.md) — Query Planner + EXPLAIN ANALYZE**'ın sahasıdır ve burada bilinçli olarak açılmadı:

| Konu | Neden burada değil |
|---|---|
| Plan **ağacını** düğüm düğüm okuma: bir düğümün *kendi* harcadığı süre, `actual time` değerlerinin çok düğümlü planda çıkarılması | `loops=` ve `actual time` [M04a](M04a_join_mekanigi.md)'da (Plan okuma 101 + `loops` sayacı) **tanıtıldı**; burada tek/iki düğümlü planlar yeterliydi, derin ağaç okuma ayrı bir disiplin |
| `EXPLAIN` seçenekleri: `SETTINGS`, `WAL`, `VERBOSE`, `MEMORY`, `SERIALIZE`, `GENERIC_PLAN`, `FORMAT` | `ANALYZE` ve `BUFFERS` [M04a](M04a_join_mekanigi.md)'nın 101 kutusunda tanıtıldı; geri kalanı burada yalnız *kullanıldı*, *öğretilmedi* |
| `InitPlan` / `SubPlan` / `Materialize` / `Memoize` düğümleri | Alt sorgu ve önbellekleme düğümleri; M06-[M07](M07_cte.md)'nin plan tarafı |
| Tahmin hatasının **çok düğümlü planda yukarı doğru katlanması** | Burada tek predicate'in tek tablodaki sapmasını ölçtük (Örnek 6: 522 vs 5000). Zincirde hatanın nasıl büyüdüğü [M11](M11_query_planner_explain.md)'in konusu |
| **Join sırası** arama uzayı: `join_collapse_limit`, `from_collapse_limit`, `geqo_threshold` | Burada planner'ın hangi **algoritmayı** seçtiğini işledik; hangi **sırayla** birleştirdiğini değil |
| Üretim araçları: `auto_explain`, `pg_stat_statements` | Tek sorgu teşhisi burada; sistem geneli profil [M11](M11_query_planner_explain.md)'de |
| **Tahmin doğru ama maliyet yanlış** durumu | Bu modülün tezi "sapma varsa tahmini düzelt". [M10b](M10b_ozel_index_tipleri.md)'de planner'ın tahmini *kusursuzken* yanlış plan seçtiği iki vaka ölçüldü — o istisna [M11](M11_query_planner_explain.md)'de işlenecek |

Bu tablo iki modülün sınırını çizer: burada bilerek yarım bırakılan her konu [M11](M11_query_planner_explain.md)'de ele alınır.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)

### ➡️ Sıradaki Modüller
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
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
- [cost model](../kavramlar/cost_model.md)
- `seçicilik`
- `pg_stats`
- `n_distinct`
- `MCV`
- `histogram`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
