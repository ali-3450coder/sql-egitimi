---
id: M05
title: "Aggregate Fonksiyonlar + GROUP BY / HAVING"
subtitle: "COUNT, SUM, AVG, GROUPING SETS, ROLLUP, CUBE"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - aggregate
  - group-by
  - having
  - rollup
  - cube
  - grouping-sets
  - paralel-toplama
  - k-anonimlik
prereqs: ["[[M03_join_turleri|M03]]", "[[M02_select_temelleri|M02]]", "[[M04a_join_mekanigi|M04a]]", "[[M04b_planner_secimi|M04b]]"]
next: ["[[M04a_join_mekanigi|M04a]]", "[[M04b_planner_secimi|M04b]]", "[[M06a_subquery_exists|M06a]]"]
kavramlar: ["COUNT", "SUM", "AVG", "MIN", "MAX", "GROUP BY", "HAVING", "FILTER"]
ozet: "Fan-out sonrası şişen SUM tuzağı, AVG NULL atlama, Batches merdiveni, paralel iki aşamalı toplama."
type: modül
---

# MODÜL [M05](M05_aggregate_group_by.md): AGGREGATE FONKSİYONLAR + GROUP BY / HAVING
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 · MySQL 8.4.10 LTS | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M03](M03_join_turleri.md) (JOIN türleri), [M02](M02_select_temelleri.md) (NULL semantiği), [M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md) (plan okuma)
- **Sonraki:** [M04a](M04a_join_mekanigi.md) (planner kolu: JOIN mekaniği) → [M04b](M04b_planner_secimi.md) → [M06a](M06a_subquery_exists.md) (Subquery + EXISTS)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m05.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** aggregate function (toplama fonksiyonu), `GROUP BY`, denklik sınıfı, `HAVING`, mantıksal işlem sırası, `COUNT(*)` vs `COUNT(sütun)`, `FILTER`, `GROUPING SETS`/`ROLLUP`/`CUBE`, `GROUPING()`, `string_agg`, fan-out şişmesi, `HashAggregate` vs `GroupAggregate`, `work_mem` dökülmesi, k-anonimlik

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** `GROUP BY`'ın mantıksal işlem sırasındaki yerini (`FROM → WHERE → GROUP BY → HAVING → SELECT → ORDER BY`) ve `COUNT(*)` ile `COUNT(sütun)` arasındaki NULL farkını.
- **Anlar:** `GROUP BY`'ın bir döngü değil, satır kümesini **denklik sınıflarına bölme** işlemi olduğunu; `SELECT` listesindeki sütun kısıtının neden keyfi bir kural değil **matematiksel zorunluluk** olduğunu.
- **Uygular:** `FILTER` / `CASE WHEN` ile tek geçişte pivot raporu, `ROLLUP` ile ara toplamlı rapor, `HAVING` ile grup düzeyi filtre yazar.
- **Analiz eder:** Bir `SUM` sonucunun neden şişmiş olduğunu JOIN kardinalitesinden yola çıkarak teşhis eder; `HashAggregate` planındaki `Batches: 41` satırının ne anlama geldiğini söyler.
- **Değerlendirir:** `count(DISTINCT x)` ile "önce `DISTINCT`, sonra say" yeniden yazımı arasında **tekrar oranını ölçerek** seçim yapar; bir agrega raporunun kişisel veri sızdırıp sızdırmadığına karar verir.
- **Yeni durumda üretir:** Çok dallı bir şemada (satıcı → ürün → sipariş kalemi + yorum) fan-out'a yakalanmayan, her metriği doğru üreten performans karnesi tasarlar.

---

### 2. NEDEN BU MODÜL VAR?

Pazartesi sabahı finans ekibi Slack'ten yazıyor: "Haziran cirosu dashboard'da 356.600 TL görünüyor ama muhasebe 313.300 TL diyor. Hangisi doğru?" Dashboard'ı yazan geliştirici sorguya bakıyor — `siparisler` tablosunu `siparis_kalemleri` ile join'lemiş, sonra `SUM(siparisler.toplam_tutar)` almış. Sorgu hatasız çalışıyor, hiçbir uyarı vermiyor, sonuç makul görünüyor. Ama iki kalemli her sipariş toplama **iki kez** giriyor.

Bu hatanın maliyeti sözdizimi hatasından kat kat yüksektir: sözdizimi hatası derhal patlar, bu hata **aylarca doğru sanılır**. Yatırımcı sunumuna girer, bütçe ona göre yapılır. [M03](M03_join_turleri.md)'te fan-out'un satır sayısını şişirdiğini görmüştün (43.300 → 86.600); orada gözle fark ediliyordu çünkü satırlar ekrandaydı. `GROUP BY` bu satırları **tek bir sayıya katladığında** kanıt ortadan kalkar. Geriye sadece yanlış bir sayı kalır.

Bu modül, agrega yazmayı değil — **agreganın ne zaman yalan söylediğini görmeyi** öğretir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Agrega = katlama (fold), döngü değil

Programcı refleksi şudur:

```python
toplam = 0
for satir in siparisler:      # imperatif: satır satır gez
    toplam += satir.tutar
```

SQL'de karşılığı `SUM(tutar)`. Ama bu bir **çeviri değil**. İmperatif kodda üç şeyi sen belirlersin: gezme sırası, akümülatör, sonlandırma. SQL'de üçünü de belirtmezsin — motor satırları paralel iş parçacıklarına bölebilir, sırayı değiştirebilir, kısmi toplamları ayrı hesaplayıp sonra birleştirebilir. Bu modülde bunun gerçekten olduğunu plan çıktısında göreceksin (`Partial HashAggregate` → `Finalize GroupAggregate`).

Agrega fonksiyonu matematiksel olarak bir **katlamadır**: `çokküme → skaler`. Doğru soru "hangi sırayla toplarım?" değil, "**hangi çokkümeyi** katlıyorum?"dur.

> **Neden çokküme (multiset), küme değil?** Küme tekrar barındırmaz. `SUM` için tekrarlar kritiktir: `{100, 100}` toplamı 200'dür, küme olarak `{100}` olsaydı 100 olurdu. SQL tabloları çokkümedir — bu modülün fan-out tuzağının kökü tam olarak burasıdır.

#### 3.2 `GROUP BY` = denklik sınıflarına bölme

`GROUP BY durum` şunu yapar: `siparisler` çokkümesini, `durum` değeri aynı olan satırlar aynı sınıfa düşecek şekilde **parçalara ayırır** (partition). Sonra her parçayı ayrı ayrı katlar.

```
siparisler (10 satır)
        │
        │  GROUP BY durum   ← bölme (partition)
        ▼
┌──────────────┬──────────────┬─────────┬────────────┬────────┬──────────────┐
│teslim_edildi │ hazirlaniyor │ odendi  │ kargolandi │ iptal  │  beklemede   │
│ 1,2,7,8,10   │      9       │    4    │     3      │   6    │      5       │
└──────┬───────┴──────┬───────┴────┬────┴─────┬──────┴───┬────┴──────┬───────┘
       │              │            │          │          │           │
       │  her parça AYRI katlanır: count(*), sum(...)     │           │
       ▼              ▼            ▼          ▼           ▼           ▼
    5 / 193300     1 / 25000   1 / 35000  1 / 55000  1 / 1500   1 / 3500
```

Sonuçtaki **her satır bir sınıfı temsil eder** — artık bir sipariş değil. Bu, `SELECT` listesi kısıtının kaynağıdır:

> `SELECT durum, toplam_tutar, count(*) ... GROUP BY durum` neden hata verir? Çünkü `teslim_edildi` sınıfında **beş farklı** `toplam_tutar` vardır (45000, 75000, 30000, 5300, 38000). Sınıfın tek bir `toplam_tutar`'ı yoktur. Motor hangisini seçsin? Soru anlamsızdır — bu yüzden reddedilir.

Kural şudur: `SELECT` listesindeki her ifade ya **gruplama anahtarı** olmalı, ya da bir **agrega** ile katlanmalıdır. Üçüncü seçenek: ifade gruplama anahtarına **fonksiyonel olarak bağımlı** olmalıdır (§4.2).

#### 3.3 Mantıksal işlem sırası — `WHERE` ile `HAVING` arasındaki fark buradan çıkar

Yazma sırası ile **anlam sırası** farklıdır:

```
Yazdığın sıra:     SELECT → FROM → WHERE → GROUP BY → HAVING → ORDER BY
Anlam sırası:      FROM → WHERE → GROUP BY → HAVING → SELECT → ORDER BY
                            ▲                  ▲
                            │                  │
                     satırları eler      GRUPLARI eler
                   (gruplar HENÜZ YOK)  (agrega HAZIR)
```

Bu tek diyagram, sık sorulan üç sorunun cevabıdır:

1. **`WHERE count(*) > 1` neden hata verir?** `WHERE` çalıştığında gruplar henüz oluşmamıştır; `count(*)`'ın referans alacağı bir grup yoktur.
2. **`HAVING` neden agrega kullanabilir?** `HAVING` gruplamadan **sonra** çalışır; agregalar hesaplanmıştır.
3. **`SELECT`'te tanımladığın diğer adı (alias) `WHERE`'de neden kullanamazsın?** `SELECT` daha çalışmamıştır. (`ORDER BY` kullanabilir — `SELECT`'ten sonra gelir.)

**Anahtar sezgi:** `GROUP BY` satırları döngüyle gezmez; kümeyi denklik sınıflarına böler ve her sınıfı tek değere katlar. `WHERE` satırı, `HAVING` sınıfı eler.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

| Fonksiyon | NULL davranışı | Boş girdide |
|---|---|---|
| `count(*)` | NULL'ları **sayar** (satır sayar, değer değil) | `0` |
| `count(ifade)` | NULL olmayanları sayar | `0` |
| `count(DISTINCT ifade)` | NULL olmayan **farklı** değerleri sayar | `0` |
| `sum` / `avg` / `min` / `max` | NULL'ları **atlar** | **`NULL`** |

Bu tablodaki iki satır arasındaki uyumsuzluk (`count` → 0 ama `sum` → NULL) SQL'in en sık tökezlenen köşesidir. Standart böyle tanımlar: `SUM` boş çokkümenin toplamını 0 değil **tanımsız** sayar.

`GROUP BY` **olmayan** bir agrega sorgusu her zaman **tam olarak bir satır** döndürür — tablo boş olsa bile. `GROUP BY` **olan** bir sorgu boş tabloda **sıfır satır** döndürür. Gerçek çıktı:

```
=== K1: GROUP BY'siz agrega BOS tabloda bile 1 satir ===
 c | s
---+---
 0 |
(1 row)

--- ama GROUP BY varsa 0 satir ---
 x | count
---+-------
(0 rows)
```

Bu, "dün 0 sipariş vardı" satırının raporlardan **kaybolmasının** sebebidir.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**Fonksiyonel bağımlılık gevşetmesi.** PostgreSQL, gruplama anahtarı bir tablonun **birincil anahtarını** içeriyorsa, o tablonun diğer sütunlarını `GROUP BY`'a yazmanı istemez — çünkü PK sabitlendiğinde diğer sütunlar matematiksel olarak tektir:

```sql
SELECT k.id, k.isim, k.email, count(s.id) AS adet
FROM egitim.kullanicilar k
LEFT JOIN egitim.siparisler s ON s.kullanici_id = k.id
GROUP BY k.id            -- isim ve email YOK, yine de calisir
ORDER BY k.id LIMIT 4;
```

```
 id |  isim  |       email       | adet
----+--------+-------------------+------
  1 | Sistem | admin@egitim.io   |    0
  2 | Ali    | satici1@egitim.io |    0
  3 | Ayse   | satici2@egitim.io |    0
  4 | Mehmet | user1@egitim.io   |    3
(4 rows)
```

Bu **gevşeme değil, doğruluk**: PostgreSQL sadece kanıtlayabildiğinde izin verir. `GROUP BY k.isim` yazsaydın (PK değil) `k.email` reddedilirdi.

**`FILTER` yan tümcesi.** Standart SQL:2003 özelliği; PostgreSQL destekler, MySQL desteklemez.

```sql
SELECT count(*) FILTER (WHERE durum = 'teslim_edildi') AS teslim, ...
```

**`GROUPING SETS` / `ROLLUP` / `CUBE`** ve bunları ayırt eden `GROUPING()` fonksiyonu tam desteklenir (§5 Örnek 11, 14).

**Sıralı-küme agregaları:** `percentile_cont(0.5) WITHIN GROUP (ORDER BY tutar)` — medyan için. [M12](M12_window_functions.md)'de window function'larla birlikte derinleşecek.

#### 4.3 SQLite Davranışı [SQLite]

SQLite **bare column**'a (gruplanmamış, agrega'sız sütun) izin verir — hata vermez, sınıftan **keyfi bir satır** seçer:

```
=== S2: BARE COLUMN — PG hata verir, SQLite VERMEZ ===
    durum      toplam_tutar  adet
-------------  ------------  ----
teslim_edildi        45000.0     5      ← 5 satirdan HANGISI? Garantisi yok.
```

`teslim_edildi` sınıfında beş farklı tutar var; SQLite `45000.0` döndürdü. Bu bir **rastgelelik garantisi bile değil** — sürüm ya da plan değişince değişebilir. Üretimde buna yaslanmak sessiz veri hatasıdır.

Tek istisna **belgelenmiş bir idiyomdur**: `SELECT` listesinde tek bir `min()` veya `max()` varsa, SQLite bare column'ları **o uç değerin geldiği satırdan** seçmeyi garanti eder:

```
=== S3: MIN/MAX bare column idiyomu — satirin TAMAMI gelir ===
    durum      id  toplam_tutar  en_yuksek
-------------  --  ------------  ---------
teslim_edildi   2       75000.0    75000.0   ← id=2, gercekten en pahali siparis
```

Bu, PostgreSQL'de `DISTINCT ON` veya window function gerektiren "grup başına en büyük satır" problemini tek satırda çözer. Taşınabilir değildir; SQLite'a özgüdür.

**Desteklenmeyen:** `ROLLUP` / `CUBE` / `GROUPING SETS`.

```
=== S6: ROLLUP destegi? ===
Parse error near line 15: no such function: ROLLUP
  SELECT durum, count(*) FROM siparisler GROUP BY ROLLUP(durum);
                                    error here ---^
```

Hata mesajı öğreticidir: SQLite `ROLLUP`'ı bir **anahtar kelime** olarak tanımıyor, bir **fonksiyon çağrısı** sanıyor. Ara toplam istiyorsan `UNION ALL` ile elle yazacaksın.

**Desteklenen:** `FILTER` (3.30+), `group_concat`, `count(DISTINCT …)`.

**Plan:** `EXPLAIN QUERY PLAN` maliyet göstermez ama gruplama stratejisini söyler:

```
=== S7: GROUP BY plani (index yok) ===
|--SCAN siparisler
`--USE TEMP B-TREE FOR GROUP BY      ← siralamak icin gecici B-tree

=== S8: index olusturunca ===
`--SCAN siparisler USING COVERING INDEX ix_sip_durum    ← gecici B-tree YOK
```

SQLite hash tabanlı gruplama yapmaz; **her zaman sıralar**. Index sıralı okuma sağlarsa geçici B-tree kurma adımı düşer. Bu, PostgreSQL'in `HashAggregate` seçeneğine sahip olmamasının doğrudan sonucudur.

#### 4.4 MySQL Davranışı [MySQL]

**`ONLY_FULL_GROUP_BY` 8.4'te varsayılan olarak açıktır.** Doğrulanmış `sql_mode`:

```
sql_mode: ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,
          ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
```

Bare column denemesi:

```
ERROR 1055 (42000): Expression #2 of SELECT list is not in GROUP BY clause and
contains nonaggregated column 'sql_egitim.siparisler.toplam_tutar' which is not
functionally dependent on columns in GROUP BY clause; this is incompatible with
sql_mode=only_full_group_by
```

MySQL de PostgreSQL gibi **fonksiyonel bağımlılık** tanır — `GROUP BY k.id` yazınca `k.isim`, `k.email` sorunsuz geçti (§5 Örnek 10b'nin MySQL karşılığı doğrulandı).

`ONLY_FULL_GROUP_BY` kapatılabilir ve MySQL 5.7 öncesi kodun çalışmasını sağlar:

```
=== M3: ONLY_FULL_GROUP_BY kapatilirsa (YAPMA) ===
| durum         | toplam_tutar | adet |
| teslim_edildi |     45000.00 |    5 |     ← SQLite gibi keyfi satir
```

**Bunu yapma.** Eski kodu çalıştırmak için değil, **hatayı görmemek** için kapatılır ve tam olarak §2'deki dashboard hatası sınıfını üretir.

**Ara toplamlar:** MySQL `WITH ROLLUP` destekler, `GROUPING SETS`/`CUBE` **desteklemez**:

```
ERROR 1064 (42000): You have an error in your SQL syntax; ... near 'SETS ((durum),())'
```

`GROUPING()` fonksiyonu (8.0+) mevcuttur:

```
+---------------+------+------+-----------+
| satir         | ozet | adet | tutar     |
+---------------+------+------+-----------+
| beklemede     |    0 |    1 |   3500.00 |
| ...           |      |      |           |
| >>> TOPLAM    |    1 |   10 | 313300.00 |
+---------------+------+------+-----------+
```

**`FILTER` yoktur:**

```
ERROR 1064 (42000): ... near '(WHERE durum='iptal') FROM siparisler'
```

Taşınabilir karşılık `CASE WHEN`'dir ve iki motorda da aynı sonucu verdi (`311800.00`).

**`GROUP_CONCAT` sessizce keser.** Varsayılan `group_concat_max_len = 1024` bayt; aşıldığında sonuç **kesilir** ve sorgu **başarılı görünür**:

```
SET SESSION group_concat_max_len = 8;
+---------------+----------+
| durum         | kesik    |
+---------------+----------+
| teslim_edildi | 1|2|7|8| |     ← "10" kayboldu
+---------------+----------+

SHOW WARNINGS;
| Warning | 1260 | Row 5 was cut by GROUP_CONCAT() |
```

Uyarı vardır ama çoğu istemci kütüphanesi uyarıları okumaz. PostgreSQL `string_agg`'in böyle bir sınırı yoktur.

**`HAVING` diğer ad (alias) kabul eder** — PostgreSQL etmez:

```sql
SELECT kullanici_id, count(*) AS adet FROM siparisler
GROUP BY kullanici_id HAVING adet > 1;    -- [MySQL] calisir, [PostgreSQL] hata
```

MySQL'de çalıştı (3 satır). PostgreSQL'de `HAVING count(*) > 1` yazmak zorundasın. Taşınabilirlik istiyorsan agregayı açık yaz.

**Plan:**

```
=== M11: EXPLAIN FORMAT=TREE ===
-> Table scan on <temporary>
    -> Aggregate using temporary table
        -> Table scan on siparisler  (cost=1.25 rows=10)
```

`Aggregate using temporary table` = PostgreSQL'in `HashAggregate`'ine karşılık gelen düğüm. Index sıralı girdi sağlarsa `Group aggregate`'e döner:

```
-> Filter: (count(0) > 1)  (cost=2.25 rows=3.16) (actual time=0.0165..0.0193 rows=3 loops=1)
    -> Group aggregate: count(0), count(0)  (actual time=0.0156..0.0182 rows=6 loops=1)
        -> Covering index scan on siparisler using kullanici_id  (actual rows=10 loops=1)
```

`Filter` düğümünün `Group aggregate`'in **üstünde** olması, `HAVING`'in gruplamadan sonra çalıştığının plan düzeyinde kanıtıdır — §3.3 diyagramı burada somutlaşıyor.

→ Plan farkları [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'te, izolasyon farkları [CMP-02](CMP02_izolasyon_mvcc_farklari.md)'de derinleşecek.

#### 4.5 Üç motor özeti

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| Bare column | **Hata** | İzin verir (keyfi) | **Hata** (`ONLY_FULL_GROUP_BY`) |
| PK ile fonksiyonel bağımlılık | Var | Konu dışı | Var |
| `min`/`max` bare column idiyomu | Yok | **Var (garantili)** | Yok |
| `FILTER (WHERE …)` | **Var** | **Var** (3.30+) | Yok |
| `ROLLUP` | Var | **Yok** | Var (`WITH ROLLUP`) |
| `GROUPING SETS` / `CUBE` | **Var** | Yok | **Yok** |
| `GROUPING()` | Var | Yok | Var |
| Dize birleştirme | `string_agg` (sınırsız) | `group_concat` | `GROUP_CONCAT` (**1024 bayt, sessiz kesme**) |
| `HAVING`'de alias | Yok | Var | **Var** |
| Gruplama stratejisi | Hash **veya** Sort | **Sadece Sort** | Temp table **veya** Sort |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Tüm çıktılar `sql_egitim` veritabanındaki `egitim` şemasından, gerçek motor koşumundan alınmıştır.

#### Örnek 1 — Katlamanın temeli: 10 satır → 1 satır

```sql
SELECT count(*) AS siparis_sayisi,
       sum(toplam_tutar) AS ciro,
       round(avg(toplam_tutar),2) AS ortalama,
       min(toplam_tutar) AS en_dusuk,
       max(toplam_tutar) AS en_yuksek
FROM egitim.siparisler;
```

```
 siparis_sayisi |   ciro    | ortalama | en_dusuk | en_yuksek
----------------+-----------+----------+----------+-----------
             10 | 313300.00 | 31330.00 |  1500.00 |  75000.00
(1 row)
```

**Yorum:** `GROUP BY` yok → tüm tablo **tek bir denklik sınıfıdır**. Beş agrega aynı sınıfı beş farklı şekilde katlar. `313300.00 / 10 = 31330.00` — `avg` gerçekten `sum/count` ile tutarlı, çünkü bu sütunda NULL yok. Örnek 13'te bu tutarlılığın bozulduğunu göreceğiz.

#### Örnek 2 — `COUNT` varyantları: aynı tablodan üç farklı sayı

```sql
SELECT count(*)                     AS yildiz,
       count(adres_id)              AS adres_dolu,
       count(DISTINCT kullanici_id) AS farkli_musteri,
       count(DISTINCT durum)        AS farkli_durum
FROM egitim.siparisler;
```

```
 yildiz | adres_dolu | farkli_musteri | farkli_durum
--------+------------+----------------+--------------
     10 |          7 |              6 |            6
(1 row)
```

**Yorum:** Tek tablo, dört farklı doğru cevap.
- `count(*)` = 10: **satır** sayar; içeriğe bakmaz.
- `count(adres_id)` = 7: `adres_id` NULL olan 3 sipariş (5, 6, 7) **sayılmadı**. `count(sütun)` sessizce `WHERE sütun IS NOT NULL` uygular.
- `count(DISTINCT kullanici_id)` = 6: 10 sipariş 6 müşteriye ait.

"Kaç sipariş var?" sorusunun cevabı hangi sütunu saydığına göre değişiyorsa, soru yeterince kesin sorulmamıştır.

#### Örnek 3 — Boş küme: `count` 0, `sum` NULL

```sql
SELECT count(*) AS cnt, sum(toplam_tutar) AS toplam, avg(toplam_tutar) AS ort
FROM egitim.siparisler WHERE durum = 'yok_boyle_bir_durum';
```

```
 cnt | toplam | ort
-----+--------+-----
   0 |        |
(1 row)
```

**Yorum:** Bir satır döndü (`GROUP BY` yok), ama `toplam` ve `ort` **NULL**. Uygulama kodun `sum` sonucunu doğrudan bir sayıya atıyorsa burada `NullPointerException` alırsın. `coalesce(sum(...), 0)` refleks olmalı.

SQLite'ta aynı davranış (`typeof` ile tip doğrulandı):

```
=== S9: bos kume — count 0, sum NULL ===
0|||null
```

#### Örnek 4 — `GROUP BY`: bölme işlemi

```sql
SELECT durum, count(*) AS adet, sum(toplam_tutar) AS tutar
FROM egitim.siparisler
GROUP BY durum
ORDER BY adet DESC, durum;
```

```
     durum     | adet |   tutar
---------------+------+-----------
 teslim_edildi |    5 | 193300.00
 beklemede     |    1 |   3500.00
 hazirlaniyor  |    1 |  25000.00
 iptal         |    1 |   1500.00
 kargolandi    |    1 |  55000.00
 odendi        |    1 |  35000.00
(6 rows)
```

**Yorum:** 6 satır = 6 denklik sınıfı. `adet` sütunu toplamı `5+1+1+1+1+1 = 10` — girdi satır sayısına eşit. **Bu her zaman böyle olmalıdır**: `GROUP BY` satır kaybetmez, gruplar. `count(*)` toplamı girdiden farklıysa ya `WHERE` süzmüştür ya da bir JOIN satır çoğaltmıştır. Bu, fan-out'u yakalamanın en ucuz kontrolüdür.

Tutar toplamı da `313300.00` — Örnek 1 ile birebir aynı.

#### Örnek 5 — `WHERE` mi `HAVING` mi? Gruplama anahtarında ikisi de çalışır

```sql
-- (a) WHERE ile
SELECT kullanici_id, count(*) AS adet FROM egitim.siparisler
WHERE kullanici_id >= 5 GROUP BY kullanici_id ORDER BY kullanici_id;

-- (b) HAVING ile
SELECT kullanici_id, count(*) AS adet FROM egitim.siparisler
GROUP BY kullanici_id HAVING kullanici_id >= 5 ORDER BY kullanici_id;
```

Her ikisi de:

```
 kullanici_id | adet
--------------+------
            5 |    2
            6 |    2
            7 |    1
            8 |    1
            9 |    1
(5 rows)
```

**Yorum:** Aynı sonuç. `kullanici_id` gruplama anahtarı olduğu için grup düzeyinde de satır düzeyinde de anlamlıdır. Planlarını Örnek 16'da karşılaştıracağız — sonuç şaşırtıcı.

#### Örnek 6 — `HAVING`'in `WHERE` ile yapılamayanı

```sql
SELECT kullanici_id, count(*) AS adet, sum(toplam_tutar) AS harcama
FROM egitim.siparisler
GROUP BY kullanici_id
HAVING count(*) > 1
ORDER BY harcama DESC;
```

```
 kullanici_id | adet |  harcama
--------------+------+-----------
            4 |    3 | 125300.00
            5 |    2 |  80000.00
            6 |    2 |  73000.00
(3 rows)
```

Aynı koşulu `WHERE`'e taşımayı denersek:

```sql
SELECT kullanici_id FROM egitim.siparisler WHERE count(*) > 1 GROUP BY kullanici_id;
```

```
ERROR:  aggregate functions are not allowed in WHERE
LINE 1: SELECT kullanici_id FROM egitim.siparisler WHERE count(*) > ...
                                                         ^
```

**Yorum:** Hata mesajı §3.3'ün doğrudan ifadesidir. `WHERE` satır süzerken gruplar henüz yoktur, dolayısıyla `count(*)`'ın bağlanacağı bir şey yoktur.

#### Örnek 7 — LEFT JOIN + `count(*)`: sıfırın bire dönüşmesi

```sql
SELECT k.id, k.isim, count(*) AS yanlis_adet, count(s.id) AS dogru_adet
FROM egitim.kullanicilar k
LEFT JOIN egitim.siparisler s ON s.kullanici_id = k.id
GROUP BY k.id, k.isim
ORDER BY k.id;
```

```
 id |  isim  | yanlis_adet | dogru_adet
----+--------+-------------+------------
  1 | Sistem |           1 |          0
  2 | Ali    |           1 |          0
  3 | Ayse   |           1 |          0
  4 | Mehmet |           3 |          3
  5 | Fatma  |           2 |          2
  6 | Can    |           2 |          2
  7 | Zeynep |           1 |          1
  8 | Emre   |           1 |          1
  9 | Selin  |           1 |          1
 10 | Pasif  |           1 |          0
(10 rows)
```

**Yorum:** Bu tablo modülün en önemli çıktısıdır. `Sistem`, `Ali`, `Ayse` ve `Pasif` kullanıcılarının **hiç siparişi yok**. LEFT JOIN bunlar için `s.*` sütunları NULL olan **bir satır** üretir. `count(*)` o satırı sayar → **1**. `count(s.id)` NULL'ı atlar → **0**.

Kritik nokta: `yanlis_adet` sütununda `Ali` (0 sipariş) ile `Zeynep` (1 sipariş) **ayırt edilemiyor** — ikisi de 1. Yanlış sonuç, doğru sonuçtan görünüş olarak ayırt edilemez. LEFT JOIN'in ardından **daima** `count(<sağ tablonun NOT NULL bir sütunu>)` yaz.

Aynı tuzak `sum` için de geçerlidir:

```sql
SELECT k.id, k.isim, count(s.id) AS adet,
       sum(s.toplam_tutar) AS ham_toplam,
       coalesce(sum(s.toplam_tutar), 0) AS guvenli_toplam
FROM egitim.kullanicilar k
LEFT JOIN egitim.siparisler s ON s.kullanici_id = k.id
WHERE k.rol = 'musteri'
GROUP BY k.id, k.isim ORDER BY k.id;
```

```
 id |  isim  | adet | ham_toplam | guvenli_toplam
----+--------+------+------------+----------------
  4 | Mehmet |    3 |  125300.00 |      125300.00
 ...
 10 | Pasif  |    0 |            |              0
(7 rows)
```

#### Örnek 8 — `FILTER`: tek geçişte pivot [PostgreSQL]

```sql
SELECT count(*) AS toplam,
       count(*) FILTER (WHERE durum = 'teslim_edildi') AS teslim,
       count(*) FILTER (WHERE durum = 'iptal')         AS iptal,
       sum(toplam_tutar) FILTER (WHERE durum <> 'iptal') AS gecerli_ciro,
       round(avg(toplam_tutar) FILTER (WHERE toplam_tutar > 10000), 2) AS buyuk_ort
FROM egitim.siparisler;
```

```
 toplam | teslim | iptal | gecerli_ciro | buyuk_ort
--------+--------+-------+--------------+-----------
     10 |      5 |     1 |    311800.00 |  43285.71
(1 row)
```

**Yorum:** Beş farklı süzgeç, **tablo bir kez okunarak**. Alternatif — beş ayrı sorgu veya beş skaler alt sorgu — tabloyu beş kez okurdu. `311800.00 = 313300.00 - 1500.00` (iptal edilen sipariş 6 çıkarıldı) — elle doğrulandı.

Taşınabilir `CASE WHEN` karşılığı aynı sonucu verdi:

```
 toplam | teslim | iptal | gecerli_ciro
--------+--------+-------+--------------
     10 |      5 |     1 |    311800.00
```

`count(CASE WHEN … THEN 1 END)` çalışır çünkü `CASE`'in `ELSE`'i yoksa NULL döner ve `count(ifade)` NULL'ı atlar. `sum(CASE WHEN … THEN sütun END)` de aynı mantıkla çalışır. MySQL'de tek seçenek budur (§4.4).

#### Örnek 9 — Fan-out: modülün merkezi tehlikesi

```sql
SELECT sum(s.toplam_tutar) AS sisik_ciro, count(*) AS satir_sayisi
FROM egitim.siparisler s
JOIN egitim.siparis_kalemleri sk ON sk.siparis_id = s.id;
```

```
 sisik_ciro | satir_sayisi
------------+--------------
  356600.00 |           12
(1 row)
```

**Yorum:** Gerçek ciro `313300.00` (Örnek 1). Buradaki `356600.00` **43.300 TL fazla**. Sebep aritmetiktir: `siparis_kalemleri` 12 satır, `siparisler` 10 satır. Sipariş 8 ve sipariş 10'un ikişer kalemi var → bu iki siparişin `toplam_tutar`'ı **ikişer kez** toplandı:

```
313300.00 + 5300.00 (siparis 8) + 38000.00 (siparis 10) = 356600.00   ✓ birebir
```

`satir_sayisi = 12` bu teşhisin ipucudur: `siparisler`'den okuduğunu sandığın sorgu 12 satır işliyor, oysa tabloda 10 sipariş var.

**Doğru yaklaşım — "1'e karşı N" tarafını ayrı topla:**

```sql
SELECT s.id, s.toplam_tutar, count(sk.id) AS kalem_adedi,
       sum(sk.miktar * sk.birim_fiyat) AS kalem_toplami
FROM egitim.siparisler s
JOIN egitim.siparis_kalemleri sk ON sk.siparis_id = s.id
GROUP BY s.id, s.toplam_tutar
ORDER BY s.id;
```

```
 id | toplam_tutar | kalem_adedi | kalem_toplami
----+--------------+-------------+---------------
  1 |     45000.00 |           1 |      45000.00
 ...
  8 |      5300.00 |           2 |       5300.00
 ...
 10 |     38000.00 |           2 |      38000.00
(10 rows)
```

`s.id` (birincil anahtar) gruplama anahtarı olduğu için her sipariş **tam olarak bir satır** üretir; `toplam_tutar` bir kez görünür, kalemler ise doğru toplanır. `kalem_toplami` her satırda `toplam_tutar` ile eşleşti — veri tutarlı.

> **Altın kural:** Bir sütunu `SUM`'lamadan önce sor: "Bu sütunun sahibi olan tablodan bu sorguda kaç satır geliyor?" Cevap tablonun satır sayısından fazlaysa toplamın şişmiştir.

#### Örnek 10 — `string_agg` / `array_agg` ve agrega içinde `ORDER BY`

```sql
SELECT kat.ad AS kategori,
       count(*) AS urun_adedi,
       string_agg(u.ad, ', ' ORDER BY u.fiyat DESC) AS urunler,
       array_agg(u.fiyat ORDER BY u.fiyat DESC) AS fiyatlar
FROM egitim.urunler u
JOIN egitim.kategoriler kat ON kat.id = u.kategori_id
GROUP BY kat.ad
ORDER BY urun_adedi DESC, kategori;
```

```
  kategori  | urun_adedi |                 urunler                  |      fiyatlar
------------+------------+------------------------------------------+---------------------
 Android    |          2 | Samsung Galaxy S24, Pixel 8 Pro          | {35000.00,30000.00}
 Bilgisayar |          2 | Mekanik Klavye Cherry, USB-C Hub 10 Port | {3500.00,1500.00}
 Laptop     |          2 | MacBook Pro 14 inc, Dell XPS 15 Laptop   | {75000.00,45000.00}
 Erkek      |          1 | Erkek Spor Ayakkabi                      | {1800.00}
 ...
(7 rows)
```

**Yorum:** `ORDER BY`'ın **agrega çağrısının içinde** olduğuna dikkat et — dıştaki `ORDER BY`'dan bağımsızdır. İçtekini yazmazsan birleştirme sırası **garantisizdir** ve plan değişince sessizce değişir. Rapor çıktısı iki koşumda farklı görünüyorsa sebebi genellikle budur.

#### Örnek 11 — `ROLLUP`: ara toplam

```sql
SELECT durum, count(*) AS adet, sum(toplam_tutar) AS tutar
FROM egitim.siparisler
GROUP BY ROLLUP (durum)
ORDER BY durum NULLS LAST;
```

```
     durum     | adet |   tutar
---------------+------+-----------
 beklemede     |    1 |   3500.00
 hazirlaniyor  |    1 |  25000.00
 iptal         |    1 |   1500.00
 kargolandi    |    1 |  55000.00
 odendi        |    1 |  35000.00
 teslim_edildi |    5 | 193300.00
               |   10 | 313300.00     ← ozet satiri (durum = NULL)
(7 rows)
```

**Yorum:** `ROLLUP (durum)` = `GROUPING SETS ((durum), ())`. Boş küme `()` "hiç gruplama" demektir → tüm tablo tek sınıf → genel toplam. Motor tabloyu **bir kez** okuyup iki gruplama seviyesini birlikte üretir; iki ayrı sorgu + `UNION ALL` yazmaktan ucuzdur.

#### Örnek 12 — `GROUPING SETS` ve `CUBE`: seçtiğin kesitler

```sql
SELECT a.sehir, s.durum,
       grouping(a.sehir) AS g_sehir, grouping(s.durum) AS g_durum,
       count(*) AS adet, sum(s.toplam_tutar) AS tutar
FROM egitim.siparisler s
JOIN egitim.adresler a ON a.id = s.adres_id
GROUP BY GROUPING SETS ((a.sehir, s.durum), (a.sehir), ())
ORDER BY a.sehir NULLS LAST, s.durum NULLS LAST;
```

```
  sehir   |     durum     | g_sehir | g_durum | adet |   tutar
----------+---------------+---------+---------+------+-----------
 Ankara   | hazirlaniyor  |       0 |       0 |    1 |  25000.00
 Ankara   | kargolandi    |       0 |       0 |    1 |  55000.00
 Ankara   |               |       0 |       1 |    2 |  80000.00   ← sehir ara toplami
 Istanbul | teslim_edildi |       0 |       0 |    3 | 125300.00
 Istanbul |               |       0 |       1 |    3 | 125300.00
 Izmir    | odendi        |       0 |       0 |    1 |  35000.00
 Izmir    | teslim_edildi |       0 |       0 |    1 |  38000.00
 Izmir    |               |       0 |       1 |    2 |  73000.00
          |               |       1 |       1 |    7 | 278300.00   ← genel toplam
(9 rows)
```

`CUBE (sehir, durum)` ise **tüm** alt kümeleri üretir — `(sehir,durum)`, `(sehir)`, `(durum)`, `()`:

```
  sehir   |     durum     | adet
----------+---------------+------
 Ankara   | hazirlaniyor  |    1
 ...
          | hazirlaniyor  |    1     ← durum bazinda ara toplam (CUBE'de VAR)
          | kargolandi    |    1
          | odendi        |    1
          | teslim_edildi |    4
          |               |    7
(13 rows)
```

**Yorum:** İki gözlem.
1. `GROUPING SETS` 9 satır, `CUBE` 13 satır — fark tam olarak `(durum)` tek başına kesitidir (4 satır). `CUBE` = 2ⁿ kesit; iki sütunda 4, üç sütunda 8. Sütun sayısını artırmadan önce bunu hesapla.
2. Genel toplam **7**, tüm tablo 10 değil — çünkü `JOIN egitim.adresler` `adres_id` NULL olan 3 siparişi düşürdü. Bu bir hata değil, `INNER JOIN`'in doğal sonucu; ama "toplam neden 10 değil?" sorusunun cevabı budur ve raporlarda mutlaka sorulur.

#### Örnek 13 — `AVG`'nin NULL yalanı

`egitim` şemasında NULL'lı sayısal sütun yok, bu yüzden izole şemada kurgulandı (şemayı önce `psql -d sql_egitim -f seed/tezgah/m05.sql` ile hazırla):

```sql
CREATE TABLE test_m05.anket (id int PRIMARY KEY, bolum text NOT NULL, puan int);
INSERT INTO test_m05.anket VALUES
 (1,'satis',10),(2,'satis',NULL),(3,'satis',NULL),(4,'satis',2),
 (5,'destek',6),(6,'destek',6),(7,'destek',6),(8,'destek',6);

SELECT bolum, count(*) AS satir, count(puan) AS cevaplayan, sum(puan) AS toplam,
       avg(puan) AS avg_fonksiyonu,
       sum(puan)::numeric / count(*) AS elle_satir_basina
FROM test_m05.anket GROUP BY bolum ORDER BY bolum;
```

```
 bolum  | satir | cevaplayan | toplam |   avg_fonksiyonu   | elle_satir_basina
--------+-------+------------+--------+--------------------+--------------------
 destek |     4 |          4 |     24 | 6.0000000000000000 | 6.0000000000000000
 satis  |     4 |          2 |     12 | 6.0000000000000000 | 3.0000000000000000
(2 rows)
```

**Yorum:** İki bölümün `avg` değeri **birebir aynı: 6.0**. Ama `destek` dört tutarlı 6 puanı temsil ediyor; `satis` ise iki cevap (10 ve 2) ve **iki cevapsız** anketi. `avg` paydayı `count(puan) = 2` aldı. Satır başına gerçek memnuniyet 3.0.

`AVG` NULL'ı "veri yok" değil, "**bu satır hiç olmamış**" gibi işler. Cevapsızlık bilgi taşıyorsa (anket, ölçüm, sensör) `avg` yanıltır. Doğru karar bilinçli olmalıdır: `avg(coalesce(puan, 0))` (cevapsızı 0 say) veya `sum(puan)/count(*)` (satır başına) veya `count(puan)` cevap oranını **yanına yaz**. Sessizce `avg` yazmak üçünü de seçmemektir.

#### Örnek 14 — `GROUPING()`: gerçek NULL ile özet NULL'ı ayırmak

`ROLLUP`'ın ürettiği özet satırı gruplama sütununu NULL yapar. Peki veride **zaten** NULL varsa?

```sql
SELECT a.sehir, grouping(a.sehir) AS ozet_mi, count(*) AS adet, sum(s.toplam_tutar) AS tutar
FROM egitim.siparisler s
LEFT JOIN egitim.adresler a ON a.id = s.adres_id
GROUP BY ROLLUP (a.sehir)
ORDER BY grouping(a.sehir), a.sehir NULLS FIRST;
```

```
  sehir   | ozet_mi | adet |   tutar
----------+---------+------+-----------
          |       0 |    3 |  35000.00     ← GERCEK NULL: adres girilmemis 3 siparis
 Ankara   |       0 |    2 |  80000.00
 Istanbul |       0 |    3 | 125300.00
 Izmir    |       0 |    2 |  73000.00
          |       1 |   10 | 313300.00     ← OZET satiri
(5 rows)
```

**Yorum:** İki satırın `sehir` sütunu da boş, ama anlamları taban tabana zıt. `sehir IS NULL` ile ayıramazsın — ikisi de doğru döner. `grouping()` tek güvenilir ayırt edicidir: `0` = gerçek veri, `1` = özet.

Okunabilir hâli:

```
       satir        | adet |   tutar
--------------------+------+-----------
 (adres girilmemis) |    3 |  35000.00
 Ankara             |    2 |  80000.00
 Istanbul           |    3 | 125300.00
 Izmir              |    2 |  73000.00
 >>> GENEL TOPLAM   |   10 | 313300.00
(5 rows)
```

Genel toplam `313300.00` — Örnek 1 ile aynı. `LEFT JOIN` kullandığımız için Örnek 12'deki 7 satır sorunu yok.

#### Örnek 15 — `HAVING` içinde NULL: sessizce kaybolan grup

```sql
SELECT a.sehir, count(*) AS adet
FROM egitim.siparisler s LEFT JOIN egitim.adresler a ON a.id = s.adres_id
GROUP BY a.sehir HAVING a.sehir <> 'Ankara' ORDER BY a.sehir NULLS LAST;
```

```
  sehir   | adet
----------+------
 Istanbul |    3
 Izmir    |    2
(2 rows)
```

**Yorum:** NULL grubu (3 sipariş) **kayboldu**. `NULL <> 'Ankara'` sonucu `false` değil `NULL`'dır; `HAVING` NULL'ı geçirmez. [M02](M02_select_temelleri.md)'nin üç değerli mantığı grup düzeyinde de aynen geçerlidir. Doğrusu:

```sql
HAVING a.sehir IS DISTINCT FROM 'Ankara'
```

```
  sehir   | adet
----------+------
 Istanbul |    3
 Izmir    |    2
          |    3      ← NULL grubu KORUNDU
(3 rows)
```

#### Örnek 16 — Plan: `HAVING` gerçekten `WHERE`'den yavaş mı? (yaygın inanışın sınanması)

`test_perf` tezgâhı: 1.000.000 sipariş, 200.000 müşteri, `musteri_id` üzerinde B-tree index.

```sql
-- (a) WHERE ile
EXPLAIN (ANALYZE, BUFFERS)
SELECT musteri_id, count(*) FROM test_perf.siparis WHERE musteri_id < 100 GROUP BY musteri_id;
```

```
 GroupAggregate  (cost=0.42..30.98 rows=457 width=12) (actual time=0.011..0.054 rows=99 loops=1)
   Group Key: musteri_id
   Buffers: shared hit=4
   ->  Index Only Scan using siparis_musteri_id_idx on siparis  (cost=0.42..24.12 rows=457 width=4)
                                                    (actual time=0.007..0.024 rows=495 loops=1)
         Index Cond: (musteri_id < 100)
         Heap Fetches: 0
 Execution Time: 0.097 ms
```

```sql
-- (b) HAVING ile — ayni kosul
EXPLAIN (ANALYZE, BUFFERS)
SELECT musteri_id, count(*) FROM test_perf.siparis GROUP BY musteri_id HAVING musteri_id < 100;
```

```
 GroupAggregate  (cost=0.42..30.98 rows=457 width=12) (actual time=0.004..0.046 rows=99 loops=1)
   Group Key: musteri_id
   Buffers: shared hit=4
   ->  Index Only Scan using siparis_musteri_id_idx on siparis  (cost=0.42..24.12 rows=457 width=4)
                                                    (actual time=0.002..0.019 rows=495 loops=1)
         Index Cond: (musteri_id < 100)
         Heap Fetches: 0
 Execution Time: 0.054 ms
```

**Plan yorumu — beklentiyi bozan sonuç:** İki plan **birebir aynı**. Aynı maliyet (`0.42..30.98`), aynı düğümler, aynı `Index Cond`, aynı `Buffers: shared hit=4`. PostgreSQL, agrega **içermeyen** bir `HAVING` koşulunu optimizasyon sırasında `WHERE`'e **iter** (predicate pushdown).

Yani "`HAVING` yavaştır" kuralı bu durumda **yanlıştır** — ölçümle çürütüldü. Buna rağmen `WHERE` yazmalısın, ama gerekçe performans değil:
1. **Niyet bildirimi:** `WHERE` "bu satırlar beni ilgilendirmiyor" der, `HAVING` "bu grup beni ilgilendirmiyor" der. Okuyucuya doğru zihinsel modeli verir.
2. **Taşınabilirlik:** Her motor bu itmeyi yapmaz. Optimizasyona güvenmek yerine niyeti yaz.

Agrega **içeren** `HAVING` ise itilemez:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT musteri_id, count(*) FROM test_perf.siparis GROUP BY musteri_id HAVING count(*) > 12;
```

```
 GroupAggregate  (cost=0.42..28188.30 rows=63123 width=12) (actual time=92.440..92.441 rows=0 loops=1)
   Group Key: musteri_id
   Filter: (count(*) > 12)
   Rows Removed by Filter: 200000
   Buffers: shared hit=1422
   ->  Index Only Scan using siparis_musteri_id_idx on siparis (actual time=0.004..40.633 rows=1000000 loops=1)
 Execution Time: 92.451 ms
```

**Yorum:** `Filter` düğümü `GroupAggregate`'in **üstünde**. `Rows Removed by Filter: 200000` — 200.000 grubun **tamamı** hesaplandı, sonra hepsi elendi (sonuç 0 satır). Bu iş kaçınılmazdır: bir grubun `count(*)`'ını bilmek için o grubun tüm satırlarını okumak gerekir. 92 ms'nin 40 ms'si tarama, kalanı toplama.

#### Örnek 17 — `HashAggregate` vs `GroupAggregate`: planner ne zaman hangisini seçer?

**(a) 730 grup, index yok → paralel `HashAggregate`**

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT tarih, count(*), sum(tutar) FROM test_perf.siparis GROUP BY tarih;
```

```
 Finalize GroupAggregate  (cost=14735.54..14929.61 rows=730 width=44) (actual time=58.556..60.744 rows=730 loops=1)
   Group Key: tarih
   ->  Gather Merge  (cost=14735.54..14905.88 rows=1460 width=44) (actual rows=2190 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Sort  (cost=13735.51..13737.34 rows=730 width=44) (actual rows=730 loops=3)
               Sort Key: tarih
               Sort Method: quicksort  Memory: 99kB
               ->  Partial HashAggregate  (cost=13691.67..13700.79 rows=730 width=44) (actual rows=730 loops=3)
                     Group Key: tarih
                     Batches: 1  Memory Usage: 553kB
                     ->  Parallel Seq Scan on siparis (actual rows=333333 loops=3)
 Execution Time: 60.793 ms
```

**Plan yorumu — iki aşamalı toplama:** Üç işçi (2 worker + leader, `loops=3`) 1.000.000 satırı bölüşüyor (`actual rows=333333`). Her biri **kendi kısmi hash tablosunu** kuruyor (`Partial HashAggregate`, 730 grup, 553 kB). `Gather Merge` 3 × 730 = **2190** kısmi sonucu topluyor, `Finalize GroupAggregate` bunları **730**'a indiriyor.

Bu, §3.1'deki iddianın kanıtıdır: motor toplama sırasını sen belirlemediğin için işi paralel bölebildi. `sum` ve `count` bu bölmeye izin verir çünkü **birleştirilebilirler** (`sum(a∪b) = sum(a)+sum(b)`).

`Batches: 1` = hash tablosu belleğe sığdı, disk kullanılmadı.

**(b) 200.000 grup, index var → `GroupAggregate`, sıralama bedava**

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT musteri_id, count(*), sum(tutar) FROM test_perf.siparis GROUP BY musteri_id;
```

```
 GroupAggregate  (cost=0.42..55455.01 rows=189370 width=44) (actual time=0.011..237.583 rows=200000 loops=1)
   Group Key: musteri_id
   Buffers: shared hit=1001421
   ->  Index Scan using siparis_musteri_id_idx on siparis  (cost=0.42..45587.89 rows=1000000 width=10)
                                                    (actual time=0.005..125.110 rows=1000000 loops=1)
 Execution Time: 242.102 ms
```

**Yorum:** Burada `HashAggregate` **hiç düşünülmedi**. Index `musteri_id` sırasında okuma sağlıyor; sıralı girdide `GroupAggregate` grup değiştiğinde akümülatörü sıfırlayıp sonucu yayınlar — **hiç bellek tutmaz**. 200.000 gruplu bir hash tablosu ise yüzlerce MB ister.

`Buffers: shared hit=1001421` yüksek çünkü index scan her satır için heap'e gidiyor (`Index Scan`, `Index Only Scan` değil — `tutar` sütunu index'te yok).

**(c) Index yasaklanınca → `HashAggregate` + disk dökülmesi**

```sql
SET enable_indexscan = off; SET enable_bitmapscan = off;   -- work_mem = 4MB (varsayilan)
EXPLAIN (ANALYZE, BUFFERS) SELECT musteri_id, count(*), sum(tutar) FROM test_perf.siparis GROUP BY musteri_id;
```

```
 HashAggregate  (cost=82962.50..95095.25 rows=189370 width=44) (actual time=184.403..341.168 rows=200000 loops=1)
   Group Key: musteri_id
   Planned Partitions: 8  Batches: 41  Memory Usage: 8273kB  Disk Usage: 31624kB
   Buffers: shared hit=6400, temp read=4369 written=7866
   ->  Seq Scan on siparis  (cost=0.00..16400.00 rows=1000000 width=10) (actual time=0.008..36.463 rows=1000000 loops=1)
 Execution Time: 348.195 ms
```

**Plan yorumu — dökülmenin (spill) anatomisi:** `Batches: 41`. PostgreSQL 8 parça planladı ama 4 MB yetmeyince **41 turda** işlemek zorunda kaldı. `Disk Usage: 31624kB` = 31 MB geçici dosya. `temp written=7866` bloklar diske yazıldı, `temp read=4369` geri okundu.

Bu satır darboğaz teşhisinin altın anahtarıdır: **`Batches` 1'den büyükse hash tablosu `work_mem`'e sığmamıştır.**

**(d) `work_mem` 256 MB → dökülme yok**

```sql
SET work_mem = '256MB';
```

```
 HashAggregate  (cost=23900.00..26267.12 rows=189370 width=44) (actual time=243.015..301.596 rows=200000 loops=1)
   Group Key: musteri_id
   Batches: 1  Memory Usage: 94225kB
   Buffers: shared hit=6400
 Execution Time: 309.395 ms
```

**Yorum:** `Batches: 1`, disk kullanımı **sıfır**, `temp` satırı yok. Süre 348 → 309 ms.

Asıl çarpıcı olan **maliyettir**: `82962.50` → `23900.00`, 3,5 kat düşüş. `work_mem` sadece yürütmeyi hızlandırmaz, **planner'ın kararını değiştirir** — bu maliyetle `HashAggregate` artık `GroupAggregate`'e karşı yarışabilir hâle gelir. [M04b](M04b_planner_secimi.md)'de gördüğün cost model'in ayarlanabilir bir parametreye nasıl tepki verdiğinin ikinci örneğidir.

> [!WARNING]
> **Uyarı:** `work_mem` **bağlantı ve düğüm başınadır**. 256 MB × 100 eşzamanlı bağlantı × sorgu başına birkaç hash düğümü = OOM. Oturum düzeyinde ölçüp, sunucu düzeyinde ölçülü uygula.

#### Örnek 18 — `count(DISTINCT)`: "yeniden yaz" tavsiyesinin sınanması

Yaygın tavsiye: "`count(DISTINCT x)` yavaştır, önce `DISTINCT` alıp sonra say." Bunu **ölçelim**.

**Durum A — tekrar oranı 1:1** (her `(tarih, musteri_id)` çifti benzersiz; ölçüldü: 1.000.000 satır → 1.000.000 farklı çift)

```sql
-- (a1) dogrudan
SELECT tarih, count(DISTINCT musteri_id) FROM test_perf.siparis GROUP BY tarih;
```

```
 GroupAggregate  (cost=129732.34..137239.64 rows=730 width=12) (actual time=233.965..367.158 rows=730 loops=1)
   Group Key: tarih
   ->  Sort  (cost=129732.34..132232.34 rows=1000000 width=8) (actual rows=1000000 loops=1)
         Sort Key: tarih, musteri_id
         Sort Method: external merge  Disk: 17704kB
         ->  Seq Scan on siparis (actual rows=1000000 loops=1)
 Execution Time: 368.954 ms
```

```sql
-- (a2) yeniden yazim
SELECT tarih, count(*) FROM (SELECT DISTINCT tarih, musteri_id FROM test_perf.siparis) d GROUP BY tarih;
```

```
 HashAggregate  (cost=85196.75..85198.75 rows=200 width=12) (actual time=487.167..487.204 rows=730 loops=1)
   ->  HashAggregate  (cost=72650.00..82356.20 rows=189370 width=8) (actual rows=1000000 loops=1)
         Group Key: siparis.tarih, siparis.musteri_id
         Planned Partitions: 4  Batches: 21  Memory Usage: 10289kB  Disk Usage: 27440kB
 Execution Time: 490.126 ms
```

**Durum B — tekrar oranı ~42:1** (ay × şehir; ölçüldü: 1.000.000 satır → 24.000 farklı çift)

| | Doğrudan `count(DISTINCT)` | Yeniden yazım |
|---|---|---|
| Plan | `Sort` + `GroupAggregate`, `external merge Disk: 21616kB` | çift `HashAggregate`, `Batches: 1` |
| Süre | 628.201 ms | 423.473 ms |

**Üçer tur tekrarlanmış ölçümler:**

| Senaryo | `count(DISTINCT)` | Yeniden yazım | Kazanan |
|---|---|---|---|
| Tekrar 1:1 | 300.651 / 296.260 / 298.516 ms | 414.119 / 402.298 / 405.596 ms | **`count(DISTINCT)`** (~1,36×) |
| Tekrar ~42:1 | 527.879 / 523.149 / 523.097 ms | 358.176 / 347.269 / 357.171 ms | **Yeniden yazım** (~1,48×) |

**Plan yorumu — kuralın türetilmesi:** `count(DISTINCT)` PostgreSQL'de tek geçişte hash'lenemez; her grup için ayrı bir tekilleştirme yapısı gerektiğinden planner girdiyi `(grup_anahtarı, distinct_sütunu)` üzerine **sıralar**. Bu 1M satırda 17–21 MB'lık `external merge` demektir.

Yeniden yazım bu sıralamayı iki hash adımıyla değiştirir. Kazancı **tekilleştirmenin ne kadar satır attığına** bağlıdır:
- Tekrar 1:1 ise ilk `HashAggregate` hiçbir şey atmaz — 1M satır girer, 1M çıkar. Üstelik `Batches: 21` ile diske döküldü. Bedavaya iki hash kurdun; **kaybettin**.
- Tekrar 42:1 ise ilk adım 1M → 24.000 indirir; ikinci adım neredeyse bedava, sıralama tamamen ortadan kalkar. **Kazandın**.

> **Kural (ölçümden türetilmiştir, ezber değil):** Yeniden yazım ancak `satır_sayısı / farklı_çift_sayısı` oranı yüksekken kazanır. Yazmadan önce bu oranı ölç:
> ```sql
> SELECT count(*) AS satir,
>        (SELECT count(*) FROM (SELECT DISTINCT grup_kolonu, distinct_kolonu FROM t) d) AS cift;
> ```
> Oran ~1 ise `count(DISTINCT)`'te kal. Bu, [M04b](M04b_planner_secimi.md)'nin "kötü planı bayrakla örtme, önce ölç" dersinin agrega tarafındaki karşılığıdır.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

Aşağıdakileri sırayla çalıştır. Her birinde **çıktıya bakmadan önce** tahminini bir kenara yaz.

```sql
-- 1
SELECT count(*), count(adres_id), count(DISTINCT kullanici_id) FROM egitim.siparisler;
-- 2
SELECT durum, count(*) AS adet FROM egitim.siparisler GROUP BY durum ORDER BY adet DESC;
-- 3
SELECT k.id, k.isim, count(*) AS a, count(s.id) AS b
FROM egitim.kullanicilar k LEFT JOIN egitim.siparisler s ON s.kullanici_id = k.id
GROUP BY k.id, k.isim ORDER BY k.id;
```

**Gözlem soruları:**
1. Sorgu 2'deki `adet` sütununun toplamı kaçtır? Bu sayının `siparisler` satır sayısına eşit olması **zorunlu mu**, tesadüf mü?
2. Sorgu 3'te `a` ve `b` sütunlarının farklı olduğu satırların ortak özelliği nedir?
3. Sorgu 3'ün sonucuna bakarak "kaç müşterimiz hiç sipariş vermedi?" sorusunu **yanlış** cevaplamak için hangi sütunu kullanmak gerekir?

#### SV2 — Modifiye Et & Hipotez Kur

Her adımda **önce hipotezini yaz**, sonra çalıştır, sonra farkı açıkla.

**(a)** Bu sorguda `count(*)`'ı `count(adres_id)` ile değiştir:
```sql
SELECT durum, count(*) AS satir FROM egitim.siparisler GROUP BY durum ORDER BY durum;
```
*Hipotez:* Hangi satırlar değişir, hangileri aynı kalır? Neden?

<details><summary>Gerçek çıktı (önce tahmin et)</summary>

```
     durum     | satir | adresli
---------------+-------+---------
 beklemede     |     1 |       0
 hazirlaniyor  |     1 |       1
 iptal         |     1 |       0
 kargolandi    |     1 |       1
 odendi        |     1 |       1
 teslim_edildi |     5 |       4
(6 rows)
```
`beklemede` ve `iptal` grupları **0**'a düştü; `teslim_edildi` 5 → 4. `adres_id` NULL olan üç sipariş (5, 6, 7) bu üç gruba dağılmıştı.
</details>

**(b)** Aşağıdaki iki sorguyu `EXPLAIN (ANALYZE, BUFFERS)` ile çalıştır:
```sql
SELECT musteri_id, count(*) FROM test_perf.siparis WHERE musteri_id < 100 GROUP BY musteri_id;
SELECT musteri_id, count(*) FROM test_perf.siparis GROUP BY musteri_id HAVING musteri_id < 100;
```
*Hipotez:* Hangisi daha hızlı olacak ve **kaç kat**? Planları karşılaştır. Cevabın §5 Örnek 16 ile uyuşuyor mu?

**(c)** `work_mem`'i düşür, dökülmeyi kendi gözünle gör:
```sql
SET enable_indexscan = off; SET enable_bitmapscan = off;
SET work_mem = '1MB';
EXPLAIN (ANALYZE) SELECT musteri_id, count(*) FROM test_perf.siparis GROUP BY musteri_id;
SET work_mem = '512MB';   -- ayni sorguyu tekrarla
RESET ALL;
```
*Hipotez:* `Batches` değeri 4 MB'daki 41'e göre nasıl değişir? `Disk Usage` artar mı azalır mı? **Süre** ile `Batches` arasında doğrusal bir ilişki var mı?

> Üçüncü soruya dikkat — cevabı "evet" değil. Altı değerlik ölçülmüş referans tablosu §9.3'te; önce kendi ölçümünü yap, sonra karşılaştır.

> **Ölçüm kuralı ([M04a](M04a_join_mekanigi.md) §7):** `enable_*` bayrağı kullandığın **her** süre ölçümünde `SET jit = off;` yaz. Bayraklar maliyeti 1e10'a şişirir, bu JIT eşiğini aşar ve ölçüme ~40 ms sahte süre ekler.

#### SV3 — Sıfırdan Yaz

**Gereksinim:** Finans ekibi için aylık ciro raporu. İstenenler:
- Her ay için: sipariş sayısı, iptal sayısı, **iptaller hariç** net ciro
- Ayların sonunda bir **genel toplam** satırı, `TOPLAM` etiketli
- Sıralama: aylar kronolojik, toplam en sonda

Yaz, çalıştır, sonra referansla karşılaştır.

<details><summary>Referans çözüm ve doğrulanmış çıktı</summary>

```sql
SELECT CASE WHEN grouping(date_trunc('month', olusturma)) = 1 THEN 'TOPLAM'
            ELSE to_char(date_trunc('month', olusturma), 'YYYY-MM') END AS ay,
       count(*) AS siparis,
       count(*) FILTER (WHERE durum = 'iptal') AS iptal,
       sum(toplam_tutar) FILTER (WHERE durum <> 'iptal') AS net_ciro
FROM egitim.siparisler
GROUP BY ROLLUP (date_trunc('month', olusturma))
ORDER BY grouping(date_trunc('month', olusturma)), 1;
```

```
   ay    | siparis | iptal | net_ciro
---------+---------+-------+-----------
 2026-04 |       1 |     0 |  38000.00
 2026-05 |       1 |     0 |   5300.00
 2026-06 |       2 |     0 |  75000.00
 2026-07 |       6 |     1 | 193500.00
 TOPLAM  |      10 |     1 | 311800.00
(5 rows)
```

**Neden bu şekilde:**
- `ORDER BY grouping(...)` **önce** gelir; yoksa `'TOPLAM'` dizesi alfabetik olarak `2026-04`'ten önce gelir ve toplam en üstte çıkar.
- Etiketleme `grouping()` ile yapılır, `IS NULL` ile değil (Örnek 14).
- `siparis` sütununda `FILTER` yok — iptaller **sayılır** ama ciroya **girmez**. Rapor okuyanın iki bilgiyi ayrı görmesi gerekir.
- Doğrulama: `311800.00` = `313300.00 − 1500.00`; `38000+5300+75000+193500 = 311800` ✓
</details>

#### SV4 — Üretim Senaryosu (ZORUNLU — bu yapılmadan [M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)'ya geçme)

**Senaryo.** İK direktörü, tüm çalışanların görebileceği bir "maaş şeffaflığı" panosu istiyor: departman ve şehir kırılımında ortalama maaş. "Bireysel maaş göstermiyoruz, sadece ortalama — o yüzden KVKK sorunu yok" diyor.

Aşağıdaki tabloyla çalış (izole şema, gerçek veri değil):

```sql
CREATE TABLE test_m05.calisan (id int PRIMARY KEY, departman text, sehir text, maas numeric(10,2));
INSERT INTO test_m05.calisan VALUES
 (1,'muhendislik','Istanbul',180000),(2,'muhendislik','Istanbul',165000),
 (3,'muhendislik','Istanbul',210000),(4,'muhendislik','Ankara',155000),
 (5,'muhendislik','Ankara',148000),(6,'satis','Istanbul',95000),
 (7,'satis','Istanbul',102000),(8,'satis','Izmir',88000),
 (9,'ik','Istanbul',120000),(10,'yonetim','Istanbul',450000);
```

**Görevler:**
1. Direktörün istediği "masum" raporu yaz. Çıktıya bak ve **kaç kişinin maaşının doğrudan ifşa olduğunu** say.
2. Bir **k-anonimlik eşiği** uygula (k = 3). Kaç grup hayatta kalıyor? Rapor hâlâ işe yarıyor mu?
3. Bastırılan grupların **kişi sayısı** yayınlanmaya devam etsin, maaşları gizlensin. Yaz.
4. Aynı tabloda `HAVING count(*) >= 3` ile **departman** bazında bir rapor daha yayınla. Şimdi §8'deki fark saldırısını uygula: iki raporu birleştirerek bastırılmış bir grubun ortalamasını **geri hesapla**. Hesabını SQL ile doğrula.
5. **Savun:** Direktöre bir paragraf yaz — bu panonun neden `HAVING count(*) >= k` ile bile güvenli olmadığını, hangi ek kontrolün gerektiğini gerekçelendir.

Çözümlerin ve doğrulanmış çıktıları §8'dedir; **önce kendin yaz.**

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — Fan-out'la şişen `SUM` (en pahalısı)

```sql
-- YANLIS
SELECT sum(s.toplam_tutar) FROM egitim.siparisler s
JOIN egitim.siparis_kalemleri sk ON sk.siparis_id = s.id;   -- 356600.00
```

**Neden yanlış:** JOIN, çok kalemli siparişleri çoğaltır; `sum` her kopyayı sayar.
**Kanıt:** Gerçek ciro `313300.00`; fark `43300.00` = sipariş 8 (`5300`) + sipariş 10 (`38000`) — birebir hesaplandı (Örnek 9).
**Doğrusu:** "1" tarafını PK ile grupla (`GROUP BY s.id`), veya "N" tarafını alt sorguda önceden topla, veya sadece varlık kontrolü gerekiyorsa `EXISTS` kullan:
```sql
SELECT sum(s.toplam_tutar) FROM egitim.siparisler s
WHERE EXISTS (SELECT 1 FROM egitim.siparis_kalemleri sk WHERE sk.siparis_id = s.id);  -- 313300.00 ✓
```
**Ucuz kontrol:** `count(*)` toplamını girdi satır sayısıyla karşılaştır (Örnek 4).

#### Tuzak 2 — LEFT JOIN sonrası `count(*)`

```sql
-- YANLIS
SELECT k.id, count(*) FROM egitim.kullanicilar k
LEFT JOIN egitim.siparisler s ON s.kullanici_id = k.id GROUP BY k.id;
```
**Neden yanlış:** Eşleşmeyen kullanıcı için NULL'lı bir satır üretilir; `count(*)` onu **1** sayar.
**Kanıt:** `Ali` (0 sipariş) ve `Zeynep` (1 sipariş) ikisi de `1` döndü (Örnek 7).
**Doğrusu:** `count(s.id)` — sağ tablonun NOT NULL bir sütununu say. `sum` için `coalesce(sum(...), 0)`.

#### Tuzak 3 — `AVG`'nin NULL'ları paydadan düşürmesi

**Kanıt:** İki bölüm de `avg = 6.0000`, ama biri 4/4 cevaplı, diğeri 2/4 (Örnek 13). Satır başına gerçek değer 6.0 ve 3.0.
**Doğrusu:** Cevapsızlık bilgi taşıyorsa niyetini açık yaz — `avg(coalesce(x,0))` ya da `sum(x)/count(*)`. Her hâlükârda `count(x)`'i rapora **komşu sütun** olarak koy; okuyucu paydayı görsün.

#### Tuzak 4 — `HAVING` içinde NULL karşılaştırması

```sql
HAVING a.sehir <> 'Ankara'     -- NULL gruplari SESSIZCE duser
```
**Kanıt:** 3 siparişlik NULL grubu kayboldu (Örnek 15).
**Doğrusu:** `HAVING a.sehir IS DISTINCT FROM 'Ankara'` — NULL grubu korunur.

#### Tuzak 5 — `ROLLUP` özet satırını `IS NULL` ile ayırt etmek

```sql
CASE WHEN sehir IS NULL THEN 'TOPLAM' ELSE sehir END    -- gercek NULL'lari da 'TOPLAM' yapar
```
**Kanıt:** Örnek 14'te iki ayrı satırın `sehir`'i NULL: biri 3 adressiz sipariş, diğeri 10 siparişlik özet.
**Doğrusu:** `CASE WHEN grouping(sehir) = 1 THEN 'TOPLAM' ...`

#### Tuzak 6 — `string_agg` / `GROUP_CONCAT` içinde `ORDER BY` yazmamak

```sql
string_agg(u.ad, ', ')                        -- sira GARANTISIZ
string_agg(u.ad, ', ' ORDER BY u.fiyat DESC)  -- deterministik
```
**Neden önemli:** Sıra plana bağlıdır; paralel plana geçince değişir. "Rapor dün farklıydı" şikâyetinin sık sebebi.
**[MySQL] ek risk:** `GROUP_CONCAT` 1024 baytta **sessizce keser** — sadece `SHOW WARNINGS`'de görünür (§4.4). Uzun liste bekliyorsan `group_concat_max_len`'i yükselt **veya** listeyi satır olarak döndür.

#### Tuzak 7 — `count(DISTINCT)`'i refleksle yeniden yazmak

**Kanıt:** Tekrar 1:1 iken yeniden yazım **1,36× yavaşladı** (298 → 405 ms); tekrar 42:1 iken **1,48× hızlandı** (523 → 353 ms). Ölçümler üçer tur (Örnek 18).
**Doğrusu:** Yazmadan önce tekrar oranını ölç. Tek satırlık sorgu, dakikalarca tartışmadan ucuz.

#### Tuzak 8 — Alt toplamları toplamak (`DISTINCT` toplanmaz)

`sum` ve `count(*)` alt toplamlardan `sum` ile, `min`/`max` alt sonuçlardan yine `min`/`max` ile **yeniden agregelenebilir**. `count(DISTINCT …)` ve `avg` ise alt sonuçlardan doğru hesaplanamaz (`avg` için `sum`/`count` ikilisini taşı). Ürün bazında `count(DISTINCT siparis_id)` alıp satıcı düzeyinde `sum`'lamak, aynı siparişte satıcının iki ürünü varsa **iki kez** sayar:

```
            yontem             | siparis_sayisi
-------------------------------+----------------
 alt-toplamlari topla (YANLIS) |              3
 dogrudan DISTINCT (DOGRU)     |              2
```

`egitim` verisinde bu çakışma **yok** (kontrol edildi: 0 satır), bu yüzden mini projede iki yöntem aynı sonucu verir — ama bu **veriye bağlı bir tesadüftür**, doğruluk garantisi değil. `avg` için de aynı: ortalamaların ortalaması ≠ genel ortalama; `sum(puan)/sum(adet)` ile hesapla.

---

### 8. GÜVENLİK GÖZÜYLE — agrega çıkarım sızıntısı

Agrega "anonimleştirir" sanılır. Aksine: **agrega, bireysel veriyi yayınlamanın dolaylı bir yoludur.**

#### 8.1 Görev 1 — küçük grup doğrudan ifşadır

```sql
SELECT departman, sehir, count(*) AS kisi, round(avg(maas),2) AS ort_maas
FROM test_m05.calisan GROUP BY departman, sehir ORDER BY departman, sehir;
```

```
  departman  |  sehir   | kisi | ort_maas
-------------+----------+------+-----------
 ik          | Istanbul |    1 | 120000.00     ← tek kisi: maasi ACIKCA yaziyor
 muhendislik | Ankara   |    2 | 151500.00
 muhendislik | Istanbul |    3 | 185000.00
 satis       | Istanbul |    2 |  98500.00
 satis       | Izmir    |    1 |  88000.00     ← tek kisi
 yonetim     | Istanbul |    1 | 450000.00     ← tek kisi (ve CEO oldugu belli)
(6 rows)
```

`count(*) = 1` olan grupta `avg` = o kişinin maaşıdır. Üç kişi ifşa oldu. `count(*) = 2` olan grupta da bir çalışan kendi maaşını bildiği için diğerininkini **çıkarabilir**: `2 × 98500 − 95000 = 102000`.

#### 8.2 Görev 2 — k-anonimlik eşiği

```sql
SELECT departman, sehir, count(*) AS kisi, round(avg(maas),2) AS ort_maas
FROM test_m05.calisan GROUP BY departman, sehir
HAVING count(*) >= 3 ORDER BY departman, sehir;
```

```
  departman  |  sehir   | kisi | ort_maas
-------------+----------+------+-----------
 muhendislik | Istanbul |    3 | 185000.00
(1 row)
```

Altı gruptan **biri** kaldı. Bu, k-anonimliğin gerçek bedelidir: mahremiyet ile faydanın takası. Direktöre gösterilecek sayı budur.

#### 8.3 Görev 3 — bastırılanı sayıya katmadan raporlamak

```sql
SELECT coalesce(g.etiket,'(bastirildi)') AS grup, sum(g.kisi) AS kisi
FROM (SELECT CASE WHEN count(*) >= 3 THEN departman || ' / ' || sehir END AS etiket,
             count(*) AS kisi
      FROM test_m05.calisan GROUP BY departman, sehir) g
GROUP BY 1 ORDER BY kisi DESC, grup;
```

```
          grup          | kisi
------------------------+------
 (bastirildi)           |    7
 muhendislik / Istanbul |    3
(2 rows)
```

Toplam `7 + 3 = 10` — kimse kaybolmadı. Kişi sayıları hassas değil; maaşlar bastırıldı.

#### 8.4 Görev 4 — fark saldırısı: k eşiği **tek başına yetmez**

İki "güvenli" rapor yayınladık. İkincisi departman bazında:

```sql
SELECT departman, count(*) AS kisi, min(maas), max(maas), round(avg(maas),2) AS ort
FROM test_m05.calisan GROUP BY departman HAVING count(*) >= 3;
```

```
  departman  | kisi | en_dusuk  | en_yuksek |    ort
-------------+------+-----------+-----------+-----------
 muhendislik |    5 | 148000.00 | 210000.00 | 171600.00
 satis       |    3 |  88000.00 | 102000.00 |  95000.00
(2 rows)
```

Her iki rapor da `count(*) >= 3` kuralına uyuyor. Ama saldırgan ikisini **çıkarır**:

```sql
WITH yayinlanan AS (
  SELECT 5::numeric AS n_tum, 171600.00::numeric AS ort_tum,   -- rapor 2: muhendislik
         3::numeric AS n_ist, 185000.00::numeric AS ort_ist    -- rapor 1: muhendislik/Istanbul
)
SELECT n_tum - n_ist AS cikarilan_kisi,
       round((n_tum*ort_tum - n_ist*ort_ist) / (n_tum - n_ist), 2) AS cikarilan_ort_maas
FROM yayinlanan;
```

```
 cikarilan_kisi | cikarilan_ort_maas
----------------+--------------------
              2 |          151500.00
```

Gerçek değerle karşılaştırma:

```sql
SELECT count(*) AS kisi, round(avg(maas),2) AS ort
FROM test_m05.calisan WHERE departman='muhendislik' AND sehir='Ankara';
```

```
 kisi |    ort
------+-----------
    2 | 151500.00     ← BIREBIR ayni
```

**Bastırılmış grup geri hesaplandı.** Hiçbir sorgu kural ihlal etmedi; sızıntı **iki raporun kesişiminde** doğdu.

Dahası, `min`/`max` yayınlamak eşikten bağımsız olarak **iki bireyi doğrudan ifşa eder**: `satis` departmanının en yükseği `102000` — bu bir kişinin tam maaşıdır.

#### 8.5 Savunma deseni

| Kontrol | Ne yapar | Sınırı |
|---|---|---|
| `HAVING count(*) >= k` | Küçük grupları bastırır | Fark saldırısını **durdurmaz** |
| `min`/`max` yayınlamama | Uç bireyleri gizler | Yüzdelik (`percentile_cont`) de sızdırabilir |
| Kesişen kırılımları **birlikte** yayınlamama | Fark saldırısını kırar | Yönetimsel disiplin gerektirir; teknik zorlaması yok |
| Sorgu günlüğü + oran sınırı | Tekrarlı sorgulamayla haritalama | Tespit eder, önlemez |
| Gürültü ekleme (diferansiyel mahremiyet) | Matematiksel garanti | Doğruluk kaybı; ayrı uzmanlık alanı |

**Uygulama kuralı:** Agrega raporunu bir **veri yayını** olarak ele al, bir sorgu olarak değil. Görünüm (view) katmanında k eşiğini zorunlu kıl, `min`/`max`'ı beyaz listeye bağla, ve **hangi kırılım kombinasyonlarının birlikte yayınlandığını** kaydet. Rol bazlı erişimle bu katmanı kilitlemeyi [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da (Güvenlik — RLS + yetkilendirme) yapacağız.

#### 8.6 Enjeksiyon notu

`GROUP BY` ve `ORDER BY`'a giden **sütun adları** parametre olarak bağlanamaz — parametre yer tutucusu değer içindir, tanımlayıcı (identifier) değil. Kullanıcıdan gelen "şuna göre grupla" seçimi dize birleştirmeyle SQL'e giriyorsa enjeksiyon kapısıdır.

```python
# YANLIS — parametrelestirilemez, dogrudan birlestirme
cur.execute(f"SELECT {kolon}, count(*) FROM siparisler GROUP BY {kolon}")

# DOGRU — beyaz liste, kullanici girdisi SQL'e hic girmez
IZINLI = {"durum": "durum", "ay": "date_trunc('month', olusturma)"}
if kolon not in IZINLI:
    raise ValueError("gecersiz gruplama")
cur.execute(f"SELECT {IZINLI[kolon]} AS g, count(*) FROM siparisler GROUP BY 1")
```

Beyaz liste tek doğru savunmadır: kullanıcı girdisi bir **anahtar** seçer, SQL metnine dönüşmez. Kaçış karakterleriyle temizlemek bu bağlamda yetersizdir. Detaylar [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da.

---

### 9. PERFORMANS BOYUTU

#### 9.1 Karar ağacı — planner hangi düğümü seçer?

```
GROUP BY <anahtar>
      │
      ├─ Girdi zaten <anahtar> sirali mi? (index / onceki Sort / Merge Join)
      │        EVET → GroupAggregate      : bellek O(1), sifir ek is
      │
      └─ HAYIR
               ├─ Tahmini grup sayisi × satir genisligi work_mem'e sigar mi?
               │        EVET → HashAggregate  : Batches: 1
               │        HAYIR → HashAggregate + dokulme (Batches > 1, Disk Usage)
               │                veya Sort + GroupAggregate
               └─ Paralel plan mumkun mu? → Partial HashAggregate → Finalize
```

#### 9.2 Ölçülmüş karşılaştırma — `GROUP BY tarih` (730 grup, 1M satır)

`test_perf.siparis` üzerinde dört yapılandırma ölçüldü. `(tarih, tutar)` kapsayıcı index'i **kurulup ölçüldükten sonra düşürüldü**; tezgâh belgelenmiş hâline döndürüldü.

| # | Yapılandırma | Plan | `Buffers` | Süre |
|---|---|---|---|---|
| 1 | Varsayılan (paralel, index yok) | `Partial HashAggregate` → `Finalize GroupAggregate` | `hit=6416` | **56.159 ms** |
| 2 | `(tarih,tutar)` index + `enable_seqscan=off` | `Parallel Index Only Scan` → `Partial GroupAggregate` | `hit=3 read=3834` | 72.496 ms |
| 3 | Paralellik kapalı, seq scan | `Seq Scan` → `HashAggregate` | `hit=6400` | 144.741 ms |
| 4 | Paralellik kapalı, index only scan | `Index Only Scan` → `GroupAggregate` | `hit=3835` | **115.701 ms** |

**Yorum — iki ayrı ders:**

1. **Kapsayıcı index tek başına kazandırıyor.** Tek iş parçacığında karşılaştır (satır 3 vs 4): index only scan `145 → 116 ms` ve okunan blok `6400 → 3835`. Index dar (`tarih`, `tutar`), heap geniş (dört sütun); daha az sayfa okunuyor ve sıralı geldiği için `GroupAggregate` hiç bellek tutmuyor (`Heap Fetches: 0`).

2. **Ama planner index'i yine de seçmedi — ve haklıydı.** Index kurulu ve `ANALYZE` yapılmış hâlde bile varsayılan plan `Parallel Seq Scan` + `Partial HashAggregate` oldu (satır 1: 56 ms). Zorla index'e itince (satır 2) **72 ms** — daha yavaş. Sebep: paralel seq scan işi üç iş parçacığına böler; `Parallel Index Only Scan` de bölünür ama B-tree üzerinden dolaşmak ardışık okuma kadar ucuz değildir.

> **Çıkarım:** "`GROUP BY` için sütuna index at" otomatik bir kazanç değildir. 730 grup / 1M satır oranında paralel hash toplama kazanır. Index, **grup sayısı toplam satıra yakınken** (`GroupAggregate`'in bellek avantajı belirleyici olduğunda) veya **paralellik yokken** kazanır. Kurup ölç, sonra bırak.

#### 9.3 `work_mem` — dökülmenin bedeli

`GROUP BY musteri_id` (200.000 grup), index yasaklı:

Altı `work_mem` değeri **aynı sorguyla** taranarak ölçüldü (SV2(c)'nin referans cevabı):

| `work_mem` | `Batches` | `Memory Usage` | `Disk Usage` | Süre |
|---|---|---|---|---|
| 1 MB | **161** | 2105 kB | 30672 kB | 329.565 ms |
| 4 MB (varsayılan) | **41** | 8273 kB | 31624 kB | 344.978 ms |
| 16 MB | **5** | 32817 kB | 19888 kB | 301.980 ms |
| 64 MB | **1** | 90129 kB | — | 289.991 ms |
| 256 MB | **1** | 94225 kB | — | 280.548 ms |
| 512 MB | **1** | 94225 kB | — | 287.070 ms |

**Yorum — iki ayrı okuma:**

1. **`Batches` monotonik ve öngörülebilir:** 161 → 41 → 5 → 1. Bellek dörde katlandıkça parça sayısı kabaca dörtte bire iner. 64 MB'ta dökülme tamamen biter; ötesi (`256`, `512`) `Memory Usage`'ı `94225 kB`'de sabitler — hash tablosunun gerçek boyutu budur, fazlası kullanılmaz. **Ayırdığın belleğin tamamı harcanmaz; ihtiyacın kadarı harcanır.**

2. **Süre monotonik DEĞİL — ve bu önemli.** 1 MB (330 ms), 4 MB'tan (345 ms) **daha hızlı** çıktı; 161 parça 41 parçayı yendi. `Batches` 161'den 1'e inerken toplam kazanç yalnızca ~%15 ve gürültü bandına yakın. Sebep: `test_perf` tamamen shared buffer'da (`shared hit=6400`, `read=0`) ve geçici dosyalar işletim sistemi sayfa önbelleğine düşüyor — yani "diske dökülme" burada gerçek diske dokunmuyor.

> **Çıkarım:** `Batches > 1` **yapısal** bir teşhistir (hash tablosu sığmadı), doğrudan bir **süre** teşhisi değil. Bu tezgâhta bedeli küçük; soğuk diskte, büyük satırlarda veya eşzamanlı yük altında çok daha büyük olur. `work_mem`'i `Batches`'i gördün diye değil, **ölçtüğün süre kazancı bağlantı sayısıyla çarpıldığında hâlâ anlamlıysa** yükselt.

Maliyet tarafındaki etki ise nettir ve §5 Örnek 17'de ölçüldü: 4 MB'ta `82962.50`, 256 MB'ta `23900.00`. Planner `HashAggregate`'i 3,5 kat ucuz görmeye başlar — bu, süre değişmese bile **başka bir sorguda plan seçimini** değiştirebilir.

#### 9.4 Teşhis kontrol listesi

Yavaş bir `GROUP BY` sorgusunda plana bak, sırayla:

1. **`Batches: N` (N > 1)?** → Hash tablosu `work_mem`'e sığmadı. Oturumda `work_mem`'i yükseltip **ölç**; kalıcı yapmadan önce eşzamanlılıkla çarp.
2. **`Sort Method: external merge  Disk: …`?** → Sıralama diske döküldü. `count(DISTINCT)` kullanıyorsan Örnek 18'in oran testini uygula.
3. **`Rows Removed by Filter` büyük ve `Filter` `GroupAggregate` üstünde?** → `HAVING` grupları hesaplayıp atıyor. Koşul agrega içermiyorsa `WHERE`'e taşı (PostgreSQL zaten itiyor olabilir — Örnek 16 — ama diğer motorlarda itmeyebilir).
4. **`actual rows` ≫ `rows` (tahmin)?** → İstatistik bayat veya bağımsızlık varsayımı çökmüş. `ANALYZE` çalıştır; çok sütunlu gruplama ise `CREATE STATISTICS` ([M04b](M04b_planner_secimi.md)).
5. **`loops=1` ve tablo büyük?** → Paralellik devreye girmemiş. `max_parallel_workers_per_gather`, tablo boyutu eşiği, veya paralel-güvensiz fonksiyon kullanımına bak.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — Tek geçişte durum panosu (`FILTER` pivotu)

Uygulama panoları tipik olarak "toplam / bekleyen / tamamlanan / iptal" sayaçlarını **ayrı sorgularla** çeker; her biri tabloyu bir kez tarar. Tek `FILTER` sorgusu bunu bire indirir:

```sql
SELECT date_trunc('month', olusturma) AS ay,
       count(*)                                          AS toplam,
       count(*) FILTER (WHERE durum = 'teslim_edildi')   AS tamamlanan,
       count(*) FILTER (WHERE durum = 'iptal')           AS iptal,
       round(100.0 * count(*) FILTER (WHERE durum = 'iptal') / count(*), 1) AS iptal_yuzdesi,
       sum(toplam_tutar) FILTER (WHERE durum <> 'iptal') AS net_ciro
FROM egitim.siparisler GROUP BY 1 ORDER BY 1;
```

```
     ay     | toplam | tamamlanan | iptal | iptal_yuzdesi | net_ciro
------------+--------+------------+-------+---------------+-----------
 2026-04-01 |      1 |          1 |     0 |           0.0 |  38000.00
 2026-05-01 |      1 |          1 |     0 |           0.0 |   5300.00
 2026-06-01 |      2 |          2 |     0 |           0.0 |  75000.00
 2026-07-01 |      6 |          1 |     1 |          16.7 | 193500.00
(4 rows)
```

Kritik ayrıntı: `iptal_yuzdesi` paydası `count(*)`, `count(iptal)` değil. Bu tür oranları hesaplarken payda seçimini **açıkça** yaz; `avg` ile örtük payda kullanmak Tuzak 3'e açılır. MySQL'de `CASE WHEN` ile aynısı yazılır (§4.4).

#### Desen 2 — Fan-out'suz çok metrikli karne (dallara ayrılmış ön toplama)

Bir varlığın **birden fazla çocuk tablosu** varsa (satıcı → ürün → {sipariş kalemi, yorum}) tek JOIN zinciri kartezyen çarpım üretir. Üretimde doğru desen, her dalı **kendi alt sorgusunda** toplayıp sonra bağlamaktır:

```sql
SELECT sat.isim || ' ' || sat.soyisim AS satici,
       count(DISTINCT u.id)                     AS urun_sayisi,
       coalesce(sum(sat_ozet.satilan), 0)       AS satilan_adet,
       coalesce(sum(sat_ozet.ciro), 0)          AS ciro,
       round(sum(yor_ozet.puan_toplami)::numeric
             / nullif(sum(yor_ozet.yorum_adedi), 0), 2) AS ort_puan
FROM egitim.kullanicilar sat
JOIN egitim.urunler u ON u.satici_id = sat.id
LEFT JOIN (SELECT urun_id, sum(miktar) AS satilan, sum(miktar*birim_fiyat) AS ciro
           FROM egitim.siparis_kalemleri GROUP BY urun_id) sat_ozet ON sat_ozet.urun_id = u.id
LEFT JOIN (SELECT urun_id, count(*) AS yorum_adedi, sum(puan) AS puan_toplami
           FROM egitim.yorumlar GROUP BY urun_id) yor_ozet ON yor_ozet.urun_id = u.id
WHERE sat.rol = 'satici'
GROUP BY sat.id, sat.isim, sat.soyisim;
```

Her alt sorgu `urun_id` başına **tek satır** üretir; `u` ile birleşme 1:1 olur, çoğaltma imkânsızlaşır. `ort_puan`'ın `sum(puan)/sum(adet)` ile hesaplandığına dikkat: `avg(avg)` yanlış olurdu (Tuzak 8). §11'de bu desenin yanlış ve doğru sürümlerinin sayısal farkını göreceksin.

[M07](M07_cte.md)'de bu alt sorguları CTE'ye taşıyıp okunabilirliği artıracağız; mantık aynı kalacak.

#### Desen 3 — Rapor ara toplamları uygulama katmanında değil, veritabanında

Raporlama ekipleri sık sık detay satırlarını çekip toplamı uygulama kodunda hesaplar. Bu (a) tüm satırları ağ üzerinden taşır, (b) toplama mantığını iki yere kopyalar, (c) sayfalama (pagination) devreye girince toplamı bozar. `ROLLUP` üçünü de çözer: tek sorgu, motor tarafında hesap, detay ve toplam **tek sonuç kümesinde** (SV3'te uygulandı).

Taşınabilirlik notu: PostgreSQL ve MySQL `ROLLUP` destekler, SQLite desteklemez (§4.3). SQLite hedefliyorsan `UNION ALL` ile elle yaz — ama tabloyu iki kez tarayacağını bil.

---

### 11. MİNİ PROJE — Satıcı Performans Karnesi

**Görev.** Satıcı başına tek satırlık bir karne üret: ürün sayısı, farklı sipariş sayısı, satılan adet, ciro, ortalama puan, yorum sayısı.

Doğal ilk deneme, dört tabloyu zincirleme bağlamaktır:

```sql
-- ILK DENEME
SELECT sat.isim || ' ' || sat.soyisim AS satici,
       count(DISTINCT u.id) AS urun_sayisi,
       count(DISTINCT sk.siparis_id) AS siparis_sayisi,
       coalesce(sum(sk.miktar), 0) AS satilan_adet,
       coalesce(sum(sk.miktar * sk.birim_fiyat), 0) AS ciro,
       round(avg(y.puan), 2) AS ort_puan,
       count(y.id) AS yorum_sayisi
FROM egitim.kullanicilar sat
JOIN egitim.urunler u ON u.satici_id = sat.id
LEFT JOIN egitim.siparis_kalemleri sk ON sk.urun_id = u.id
LEFT JOIN egitim.yorumlar y ON y.urun_id = u.id
WHERE sat.rol = 'satici'
GROUP BY sat.id, sat.isim, sat.soyisim
ORDER BY ciro DESC;
```

```
   satici   | urun_sayisi | siparis_sayisi | satilan_adet |   ciro    | ort_puan | yorum_sayisi
------------+-------------+----------------+--------------+-----------+----------+--------------
 Ali Yilmaz |           5 |              6 |            9 | 227500.00 |     4.50 |            4
 Ayse Kaya  |           5 |              6 |            6 | 130800.00 |     3.67 |            6
(2 rows)
```

Sorgu çalıştı, sayılar makul görünüyor, hiçbir uyarı yok. **Üçü yanlış.**

**Bağımsız doğrulama** — her metriği kendi tablosundan tek başına hesapla:

```sql
SELECT u.satici_id, sum(sk.miktar) AS satilan, sum(sk.miktar*sk.birim_fiyat) AS ciro
FROM egitim.siparis_kalemleri sk JOIN egitim.urunler u ON u.id = sk.urun_id GROUP BY u.satici_id;

SELECT u.satici_id, count(*) AS yorum, round(avg(y.puan),2) AS ort
FROM egitim.yorumlar y JOIN egitim.urunler u ON u.id = y.urun_id GROUP BY u.satici_id;
```

```
 satici_id | satilan |   ciro          satici_id | yorum | ort
-----------+---------+-----------     -----------+-------+------
         2 |       8 | 182500.00               2 |     4 | 4.50
         3 |       6 | 130800.00               3 |     4 | 3.50
```

**Karşılaştırma tablosu:**

| Metrik | İlk deneme | Gerçek | Durum |
|---|---|---|---|
| Ali — satılan adet | 9 | **8** | ✗ şişik |
| Ali — ciro | 227500.00 | **182500.00** | ✗ **45.000 TL fazla** |
| Ali — yorum sayısı | 4 | 4 | ✓ |
| Ayşe — satılan adet | 6 | 6 | ✓ |
| Ayşe — ciro | 130800.00 | 130800.00 | ✓ |
| Ayşe — yorum sayısı | 6 | **4** | ✗ şişik |
| Ayşe — ortalama puan | 3.67 | **3.50** | ✗ |

**Teşhis.** İki `LEFT JOIN` zincirleme bağlandığı için, hem kalemi hem yorumu olan bir ürün **kartezyen çarpım** üretir: `kalem_sayısı × yorum_sayısı` satır. Ürün bazında gerçek dağılım:

```sql
SELECT u.satici_id, u.id AS urun,
       (SELECT count(*) FROM egitim.siparis_kalemleri sk WHERE sk.urun_id=u.id) AS kalem,
       (SELECT count(*) FROM egitim.yorumlar y WHERE y.urun_id=u.id) AS yorum
FROM egitim.urunler u WHERE u.satici_id IN (2,3) ORDER BY u.satici_id, u.id;
```

```
 satici_id | urun | kalem | yorum | uretilen_satir
-----------+------+-------+-------+----------------
         2 |    1 |     1 |     2 |              2     ← Ali: kalem 2 KEZ sayilir
         2 |    2 |     1 |     1 |              1
         2 |    4 |     1 |     1 |              1
         2 |    7 |     3 |     0 |              3     ← yorum yok, kalem dogru
         2 |   10 |     0 |     0 |              0
         3 |    3 |     1 |     1 |              1
         3 |    5 |     2 |     1 |              2     ← Ayse: yorum 2 KEZ sayilir
         3 |    6 |     1 |     1 |              1
         3 |    8 |     2 |     1 |              2     ← Ayse: yorum 2 KEZ sayilir
         3 |    9 |     0 |     0 |              0
```

Şişme yönü **satıcıya göre ters**:
- **Ali'nin** tek sorunlu ürünü `urun 1`: **1 kalem, 2 yorum**. Kalem satırı iki kez çoğalır → cirosu `45000` fazla sayılır (`227500 − 182500 = 45000` ✓). Yorumlar tekrarlanmaz (her biri bir kez) → yorum sayısı ve puanı **doğru** kalır.
- **Ayşe'nin** sorunlu ürünleri `urun 5` ve `urun 8`: her biri **2 kalem, 1 yorum**. Bu kez yorum satırı ikişer kez çoğalır → yorum sayısı `4 → 6`, puan ortalaması `3.50 → 3.67`. Kalemler tekrarlanmaz → cirosu **doğru** kalır.

Yani aynı sorgu bir satıcının **cirosunu**, diğerinin **puanını** bozdu. Hata deseni düzensiz olduğu için tablo gözle "tutarlı" görünüyor — bu yüzden ancak bağımsız doğrulamayla yakalanır.

`count(DISTINCT u.id)` ve `count(DISTINCT sk.siparis_id)` doğru çıktı; `DISTINCT` çoğaltmayı emdi. Ama `sum` ve `avg` için `DISTINCT` **çözüm değil** (Tuzak 8): `sum(DISTINCT miktar)` farklı miktarları toplar, satılan adedi değil.

**Doğru çözüm — her dal ayrı toplanır (Desen 2):**

```sql
SELECT sat.isim || ' ' || sat.soyisim AS satici,
       count(DISTINCT u.id)                        AS urun_sayisi,
       coalesce(sum(sat_ozet.siparis_adedi), 0)    AS siparis_sayisi,
       coalesce(sum(sat_ozet.satilan), 0)          AS satilan_adet,
       coalesce(sum(sat_ozet.ciro), 0)             AS ciro,
       round(sum(yor_ozet.puan_toplami)::numeric
             / nullif(sum(yor_ozet.yorum_adedi), 0), 2) AS ort_puan,
       coalesce(sum(yor_ozet.yorum_adedi), 0)      AS yorum_sayisi
FROM egitim.kullanicilar sat
JOIN egitim.urunler u ON u.satici_id = sat.id
LEFT JOIN (
    SELECT urun_id, count(DISTINCT siparis_id) AS siparis_adedi,
           sum(miktar) AS satilan, sum(miktar * birim_fiyat) AS ciro
    FROM egitim.siparis_kalemleri GROUP BY urun_id
) sat_ozet ON sat_ozet.urun_id = u.id
LEFT JOIN (
    SELECT urun_id, count(*) AS yorum_adedi, sum(puan) AS puan_toplami
    FROM egitim.yorumlar GROUP BY urun_id
) yor_ozet ON yor_ozet.urun_id = u.id
WHERE sat.rol = 'satici'
GROUP BY sat.id, sat.isim, sat.soyisim
ORDER BY ciro DESC;
```

```
   satici   | urun_sayisi | siparis_sayisi | satilan_adet |   ciro    | ort_puan | yorum_sayisi
------------+-------------+----------------+--------------+-----------+----------+--------------
 Ali Yilmaz |           5 |              6 |            8 | 182500.00 |     4.50 |            4
 Ayse Kaya  |           5 |              6 |            6 | 130800.00 |     3.50 |            4
(2 rows)
```

**Yedi metriğin yedisi de bağımsız doğrulamayla eşleşti.**

**Dürüstlük notu — hâlâ bir gizli varsayım var.** `siparis_sayisi` sütunu ürün başına `count(DISTINCT siparis_id)` değerlerini `sum`'lıyor. `DISTINCT` toplanamaz (Tuzak 8): aynı siparişte bir satıcının **iki ürünü** varsa o sipariş iki kez sayılır. Bu veride öyle bir çakışma **yok** (kontrol edildi: sorgu 0 satır döndü), bu yüzden `6` doğru çıktı — ama bu **veriye bağlı bir tesadüftür**. Genel doğru çözüm, sipariş sayısını ayrı bir satıcı-düzeyi alt sorgudan almaktır:

```sql
SELECT u.satici_id, count(DISTINCT sk.siparis_id) AS gercek_farkli_siparis
FROM egitim.siparis_kalemleri sk JOIN egitim.urunler u ON u.id = sk.urun_id
GROUP BY u.satici_id;
-- satici 2 → 6, satici 3 → 6   (bu veride ayni; baska veride farkli olabilir)
```

**Teslim edilecekler:** (1) çalışan doğru sorgu, (2) her metrik için bağımsız doğrulama sorgusu ve çıktısı, (3) ilk denemenin neden yanlış olduğunu kardinalite üzerinden açıklayan kısa gerekçe, (4) `siparis_sayisi` varsayımını ele alma kararın ve gerekçesi.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M05](../cevaplar/M05_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

Hepsi gerçek çalıştırma gerektirir. Cevabını **çıktıyla** destekle.

**S1.** Aşağıdaki sorgu 10 satır döndürüyor ama `egitim.kullanicilar`'da 10 kullanıcı, `egitim.siparisler`'de 10 sipariş var. `toplam` sütununun toplamı neden 10 değil?
```sql
SELECT k.id, count(*) AS toplam FROM egitim.kullanicilar k
LEFT JOIN egitim.siparisler s ON s.kullanici_id = k.id GROUP BY k.id;
```
*(İpucu: sütunun toplamını hesapla, sonra Örnek 7'ye bak.)*

**S2.** Şu sorgu `ERROR` veriyor. Hatayı bul, **iki farklı yolla** düzelt ve ikisinin ne zaman farklı sonuç vereceğini açıkla:
```sql
SELECT durum, kullanici_id, count(*) FROM egitim.siparisler GROUP BY durum;
```

**S3.** Bir meslektaşın `HAVING`'i `WHERE`'e taşıyarak sorguyu "optimize ettiğini" söylüyor ve %40 hızlanma iddia ediyor. `test_perf.siparis` üzerinde `musteri_id < 100` koşuluyla iddiayı sına. Hızlanma gerçek mi? Ölçtüğün şey ne olabilir? *(İpucu: her iki sorguyu üçer kez çalıştır ve `Planning Time` ile `Execution Time`'ı ayrı ayrı karşılaştır.)*

**S4.** Bu sorgu 1M satırlık tabloda 348 ms sürüyor. Plandaki **tek bir satır** darboğazı ele veriyor. Hangisi ve niçin?
```
HashAggregate  (actual time=184.403..341.168 rows=200000 loops=1)
  Group Key: musteri_id
  Planned Partitions: 8  Batches: 41  Memory Usage: 8273kB  Disk Usage: 31624kB
  Buffers: shared hit=6400, temp read=4369 written=7866
  ->  Seq Scan on siparis (actual time=0.008..36.463 rows=1000000 loops=1)
```
Bir parametre değiştirerek düzelt ve **yeni planı** göster. Bu parametreyi sunucu genelinde aynı değere çekmenin riski nedir?

**S5.** `test_m05.calisan` tablosunda `HAVING count(*) >= 2` eşiğiyle departman × şehir raporu yayınlandı. Bir çalışan kendi maaşını biliyor. Hangi grupta bu çalışan bir başkasının maaşını **tam olarak** hesaplayabilir? SQL ile göster ve eşiği kaça çıkarman gerektiğini gerekçelendir.

**S6.** Aşağıdaki iki sorgudan hangisi daha hızlıdır — ve **cevap veriden mi sorgudan mı** bağımsızdır? Ölç, sonra kararını bir kuralla ifade et.
```sql
SELECT tarih, count(DISTINCT musteri_id) FROM test_perf.siparis GROUP BY tarih;
SELECT tarih, count(*) FROM (SELECT DISTINCT tarih, musteri_id FROM test_perf.siparis) d GROUP BY tarih;
```

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Mantıksal işlem sırasını yazabilir, `WHERE`/`HAVING` farkını buradan türetebilirim | ☐ Evet ☐ Hayır | |
| `count(*)`, `count(sütun)`, `count(DISTINCT sütun)` farkını NULL üzerinden açıklarım | ☐ Evet ☐ Hayır | |
| `GROUP BY`'lı ve `GROUP BY`'sız agreganın boş tablodaki davranış farkını bilirim | ☐ Evet ☐ Hayır | |
| LEFT JOIN sonrası `count(*)` tuzağını kodda görür görmez yakalarım | ☐ Evet ☐ Hayır | |
| Şişmiş bir `SUM`'ı kardinalite muhakemesiyle teşhis eder, aritmetiğini gösteririm | ☐ Evet ☐ Hayır | |
| `FILTER` ile tek geçişte pivot yazar, MySQL için `CASE WHEN`'e çeviririm | ☐ Evet ☐ Hayır | |
| `ROLLUP` özet satırını `grouping()` ile gerçek NULL'dan ayırırım | ☐ Evet ☐ Hayır | |
| `avg`'nin NULL paydası yüzünden yanılttığı bir durum kurgulayabilirim | ☐ Evet ☐ Hayır | |
| Planda `HashAggregate` ile `GroupAggregate`'i ayırt eder, planner'ın seçimini gerekçelendiririm | ☐ Evet ☐ Hayır | |
| `Batches: N > 1` satırını görüp `work_mem` darboğazı teşhisi koyarım | ☐ Evet ☐ Hayır | |
| `count(DISTINCT)` yeniden yazımına **ölçerek** karar veririm | ☐ Evet ☐ Hayır | |
| Bir agrega raporunda k-anonimlik ihlalini ve fark saldırısı riskini tespit ederim | ☐ Evet ☐ Hayır | |
| Üç motorun bare column / `ROLLUP` / `FILTER` desteğini karşılaştırırım | ☐ Evet ☐ Hayır | |
| Çok dallı şemada fan-out'suz çok metrikli karne tasarlarım | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M05 — AGGREGATE FONKSİYONLAR + GROUP BY / HAVING
──────────────────────────────────────────────────────────────
Temel Kavram     : GROUP BY döngü değil, kümeyi denklik
                   sınıflarına bölüp her sınıfı tek değere katlar.

Mantıksal sıra   : FROM → WHERE → GROUP BY → HAVING → SELECT → ORDER BY
                            ▲                   ▲
                     satır eler          GRUP eler

Anahtar Sözdizimi:
  SELECT k, count(*), sum(x) FROM t GROUP BY k HAVING count(*) > 1;
  count(*) FILTER (WHERE kosul)              -- [PG][SQLite]
  count(CASE WHEN kosul THEN 1 END)          -- tasinabilir
  GROUP BY ROLLUP (a, b) / GROUPING SETS / CUBE
  grouping(a) = 1  →  ozet satiri, gercek NULL degil
  string_agg(x, ', ' ORDER BY y)             -- ic ORDER BY sart
  coalesce(sum(x), 0)                        -- bos kumede NULL gelir

NULL cetveli     : count(*) NULL sayar · count(x) saymaz
                   sum/avg/min/max NULL atlar · bos kumede NULL doner
                   GROUP BY'siz agrega bos tabloda bile 1 satir

Altın Kural      : Bir sütunu SUM'lamadan önce sor —
                   "bu sütunun tablosundan kaç satır geliyor?"
                   Tablonun satır sayısından fazlaysa toplam şişkindir.

Tuzak            : LEFT JOIN + count(*) → sıfır yerine 1 döner.
                   Daima count(<sag tablonun NOT NULL sutunu>).

Plan okuma       : Batches: N>1     → work_mem yetmedi, diske döküldü
                   external merge   → sıralama diske döküldü
                   Filter, GroupAggregate ÜSTÜNDE → HAVING gruplari eliyor
                   Partial→Finalize → paralel iki asamali toplama

Ölçüm refleksi   : count(DISTINCT) yeniden yazimi ancak
                   satir/farkli_cift orani YUKSEKKEN kazanir. Ölç.
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

Birincil kaynaklar:

- **PostgreSQL 17 — Aggregate Functions:** https://www.postgresql.org/docs/17/functions-aggregate.html
- **PostgreSQL 17 — `GROUP BY` and `HAVING`:** https://www.postgresql.org/docs/17/queries-table-expressions.html#QUERIES-GROUP
- **PostgreSQL 17 — `GROUPING SETS`, `CUBE`, `ROLLUP`:** https://www.postgresql.org/docs/17/queries-table-expressions.html#QUERIES-GROUPING-SETS
- **PostgreSQL 17 — Resource Consumption (`work_mem`):** https://www.postgresql.org/docs/17/runtime-config-resource.html#GUC-WORK-MEM
- **PostgreSQL 17 — `EXPLAIN` kullanımı:** https://www.postgresql.org/docs/17/using-explain.html
- **SQLite — Aggregate Functions:** https://sqlite.org/lang_aggfunc.html
- **SQLite — Bare columns in an aggregate query:** https://sqlite.org/lang_select.html#bareagg *(min/max idiyomunun resmî tanımı)*
- **MySQL 8.4 — `GROUP BY` Handling / `ONLY_FULL_GROUP_BY`:** https://dev.mysql.com/doc/refman/8.4/en/group-by-handling.html
- **MySQL 8.4 — `GROUP BY` Modifiers (`WITH ROLLUP`):** https://dev.mysql.com/doc/refman/8.4/en/group-by-modifiers.html
- **MySQL 8.4 — `GROUP_CONCAT()`:** https://dev.mysql.com/doc/refman/8.4/en/aggregate-functions.html#function_group-concat

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde kümeyi **katlamayı** öğrendin: satırlar gruplara, gruplar tek değerlere indi. Ama iki yerde tıkandık ve ikisi de aynı yere işaret ediyor.

Birincisi §11'de: satıcı karnesini doğru yazmak için ana sorgunun **içine** iki ayrı toplama sorgusu gömmek zorunda kaldık. O gömülü sorgular birer **alt sorgudur (subquery)** ve şu an okunması zor bir yığın hâlinde.

İkincisi §5 Örnek 9'da: "kalemi olan siparişler" için `EXISTS` kullandık ama ne yaptığını açıklamadık — `EXISTS`, JOIN'in aksine satır **çoğaltmaz**, sadece varlık sorar. Fan-out'tan kaçınmanın en temiz yolu çoğu zaman budur.

**[M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md) — Subquery: Korelasyonlu Sorgular, SET Operatörleri, `EXISTS`/`IN`** her ikisini de kurar. Orada `EXISTS` ile `IN`'in NULL karşısında **neden farklı davrandığını** ([M02](M02_select_temelleri.md)'nin üç değerli mantığı geri geliyor) ve korelasyonlu alt sorgunun planda `Nested Loop` olarak nasıl göründüğünü ([M04a](M04a_join_mekanigi.md)'nın join algoritmaları geri geliyor) göreceksin.

[M07](M07_cte.md)'de ise bu alt sorgular CTE'ye taşınacak ve §11'in çözümü okunabilir hâle gelecek. [M12](M12_window_functions.md)'de aynı verileri **katlamadan** analiz etmeyi öğreneceksin: window function'lar grupları özetler ama satırları korur — `GROUP BY`'ın tam karşıt kutbu.

**[M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)'ya geçmeden SV4'ü tamamla.** Fark saldırısını kendi elinle kurmadan, "ortalama yayınlamak güvenlidir" sezgisi kırılmaz — ve bu sezgi kırılmadan §8'deki savunma deseni ezber olarak kalır.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)

### ➡️ Sıradaki Modüller
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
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
- `COUNT`
- `SUM`
- `AVG`
- `MIN`
- `MAX`
- `GROUP BY`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
