---
id: M06a
title: "Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı"
subtitle: "Semi-join, anti-join, SubPlan, blind injection"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - subquery
  - exists
  - not-in
  - null-tuzağı
  - korelasyon
  - semi-join
  - anti-join
  - güvenlik
prereqs: ["[[M05_aggregate_group_by|M05]]", "[[M02_select_temelleri|M02]]", "[[M04a_join_mekanigi|M04a]]"]
next: ["[[M06b_set_lateral|M06b]]"]
kavramlar: ["subquery", "EXISTS", "NOT EXISTS", "IN", "NOT IN", "ANY", "ALL", "korelasyon"]
ozet: "NOT IN NULL tuzağı: adres_id 3 NULL → 0 satır (yanlış) / NOT EXISTS → 7 satır. ~7000× performans farkı ölçüldü."
type: modül
---

# MODÜL [M06a](M06a_subquery_exists.md): SUBQUERY — KORELASYON, EXISTS / IN VE NOT IN NULL TUZAĞI
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 · MySQL 8.4.10 LTS | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M05](M05_aggregate_group_by.md) (agrega + GROUP BY), [M02](M02_select_temelleri.md) (üç değerli mantık), [M04a](M04a_join_mekanigi.md) (join algoritmaları)
- **Sonraki:** [M06b](M06b_set_lateral.md) — SET Operatörleri (`UNION`/`INTERSECT`/`EXCEPT`) + `LATERAL`
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m06a.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** alt sorgu (subquery), skaler/satır/tablo alt sorgusu, türetilmiş tablo, korelasyon, `EXISTS`/`NOT EXISTS`, `IN`/`NOT IN`, `= ANY`/`<> ALL`, semi-join, anti-join, `NOT IN` NULL tuzağı, `SubPlan` vs `InitPlan`, `hashed SubPlan`, blind SQL injection

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Alt sorgunun üç konumunu (`SELECT`/`FROM`/`WHERE`) ve `EXISTS`/`IN`/`= ANY`/`<> ALL` eşdeğerlik zincirini.
- **Anlar:** Korelasyonun "dış satır başına yeniden değerlendirme" olduğunu; `EXISTS`'in varlık (semi-join), `NOT EXISTS`'in yokluk (anti-join) sorduğunu; ikisinin JOIN'den farkının **satır çoğaltmaması** olduğunu — [M05](M05_aggregate_group_by.md)'in fan-out dersine doğrudan bağlar.
- **Uygular:** Korelasyonlu alt sorgu ile "grup içi ortalamanın üstü", `EXISTS` ile "hiç X'i olmayan" raporu, skaler alt sorgu ile satır-içi metrik yazar.
- **Analiz eder:** Bir planda `SubPlan` ile `InitPlan`'i ayırt eder; `hashed SubPlan` ile düz `SubPlan` arasındaki uçurumu `work_mem` üzerinden açıklar; `Semi Join` / `Anti Join` düğümlerini okur.
- **Değerlendirir:** `NOT IN`'in neden hem **yanlış sonuç** hem **felaket performans** ürettiğine karar verir ve ikisinin **aynı kökten** (NULL semantiği) geldiğini gösterir.
- **Yeni durumda üretir:** `EXISTS` tabanlı bir blind injection oracle'ını kurar **ve** parametreli sorgu + hata bastırma ile kapatır.

---

### 2. NEDEN BU MODÜL VAR?

Bir e-ticaret ekibi "hiç sipariş vermemiş müşterilere kampanya maili atalım" diyor. Geliştirici en okunaklı SQL'i yazıyor:

```sql
SELECT * FROM kullanicilar WHERE id NOT IN (SELECT kullanici_id FROM siparisler);
```

Test veritabanında çalışıyor, doğru sonucu veriyor. Üretime çıkıyor. İki şey oluyor.

**Birincisi:** `siparisler.kullanici_id` bir gün bir NULL içeriyor (iptal edilmiş bir sipariş, silinmiş bir müşteri referansı). Sorgu bir anda **hiç kimseyi** döndürmüyor — kampanya boş listeye gidiyor. Hata mesajı yok, patlama yok. Sadece sessizce yanlış.

**İkincisi:** Müşteri tablosu büyüdükçe sorgu yavaşlıyor. 2000 müşteride 9 saniye, 8000'de yarım dakika. Aynı işi yapan `NOT EXISTS` sürümü 1–4 milisaniye. Bu bir "biraz yavaş" değil — **binlerce kat** fark. Üstelik `NOT IN`'in maliyeti dış satır sayısı × iç küme boyutu ile büyür: iki tablo birlikte büyüdüğünde fark katlanarak açılır.

Bu modül şunu kanıtlıyor: `NOT IN`'in yanlış sonucu ile felaket yavaşlığı **iki ayrı sorun değil**. İkisi de tek bir yerden, üç değerli mantıktan doğuyor. Mekanizmayı bilen mühendis her ikisini de tek kararla önler.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Alt sorgu = ifade konumunda bir sorgu

Alt sorgu ayrı bir kavram değil — bir `SELECT`'in, bir değerin durabileceği yere konmasıdır. Nereye konduğu **ne döndürmesi gerektiğini** belirler:

| Konum | Alt sorgu tipi | Dönmesi gereken | Örnek |
|---|---|---|---|
| `SELECT` listesi | **skaler** | tam 1 satır, 1 sütun | `(SELECT count(*) FROM s WHERE ...)` |
| `WHERE ... IN` | **tablo** (1 sütun) | N satır, 1 sütun | `WHERE id IN (SELECT ...)` |
| `WHERE ... =` | **skaler** | tam 1 satır | `WHERE x = (SELECT max(...))` |
| `FROM` | **türetilmiş tablo** | N satır, M sütun | `FROM (SELECT ...) t` |

Skaler beklenen yerde birden çok satır dönerse motor **patlar** — bu bir tercih değil, tanım gereği: bir değerin olması gereken yerde iki değer anlamsızdır (§5 Örnek 2).

#### 3.2 Korelasyon: iç içe döngünün SQL'deki tek meşru hâli

[M01](M01_iliskisel_model.md)'den beri "SQL'i döngü gibi düşünme" diyoruz. Korelasyonlu alt sorgu **istisnadır** — burada iç içe döngü sezgisi *doğrudur*:

```
korelasyonsuz:                    korelasyonlu:
  ic sorgu BIR KEZ calisir          dis_satir başına ic sorgu YENIDEN calisir
  sonuc sabittir                    for dis in dis_tablo:
  (SELECT avg(x) FROM t)                ic = SELECT avg(x) FROM t WHERE t.k = dis.k
```

Ayırt edici işaret: **iç sorgu, dış sorgunun bir sütununa referans veriyor mu?** Veriyorsa korelasyonludur. `WHERE s2.kullanici_id = s.kullanici_id` — buradaki `s` dıştan gelir; iç sorgu `s` olmadan tek başına çalışamaz.

Önemli nokta: bu **mantıksal** modeldir. Planner çoğu zaman korelasyonu ortadan kaldırıp bir join'e çevirir (§5 Örnek 9, §9). Yani "korelasyonlu = yavaş" **doğru değildir** — bu, [M05](M05_aggregate_group_by.md)'te kırdığımız "HAVING yavaştır" folklorunun kardeşidir.

#### 3.3 Semi-join ve anti-join: JOIN'in çoğaltmayan akrabaları

[M03](M03_join_turleri.md)'te JOIN'in satır çoğalttığını gördün (fan-out). [M05](M05_aggregate_group_by.md)'te bunun `SUM`'ı şişirdiğini. Çoğu zaman aslında istediğin çoğaltma değil, **varlık kontrolü**:

```
JOIN         : "eşleşen her çift için bir satır"     → çoğaltır
semi-join    : "eşleşeni OLAN sol satırlar"          → çoğaltmaz (EXISTS / IN)
anti-join    : "eşleşeni OLMAYAN sol satırlar"       → çoğaltmaz (NOT EXISTS)
```

Semi-join sol satırı en fazla bir kez döndürür — sağda kaç eşleşme olduğu önemli değildir, ilk eşleşmede "var" der ve durur. Bu, [M05](M05_aggregate_group_by.md) §11'deki fan-out probleminin **en temiz çözümüdür**: varlık soruyorsan JOIN değil `EXISTS` kullan.

**Anahtar sezgi:** `EXISTS` "bir tane var mı?" diye sorar ve ilk bulduğunda durur; `NOT IN` "hiçbiriyle eşit değil mi?" diye sorar ve bu soru NULL karşısında cevapsız (`UNKNOWN`) kalır — modülün tüm dramı bu farktan çıkar.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL — `EXISTS` / `IN` / `ANY` / `ALL` eşdeğerlikleri

Pozitif yönde (varlık) üç yazım **aynı** sonucu verir:

```
k.id IN (SELECT ...)        ≡   k.id = ANY (SELECT ...)   ≡   EXISTS (SELECT 1 ... WHERE = k.id)
```

Olumsuz yönde de üçü **mantıksal olarak** eşdeğerdir — ama yalnızca NULL yoksa:

```
k.id NOT IN (SELECT ...)    ≡   k.id <> ALL (SELECT ...)  ≡   NOT EXISTS (SELECT 1 ... WHERE = k.id)
```

Bu son satırdaki "yalnızca NULL yoksa" şartı modülün eksenidir (§4.5, §5 Örnek 4).

`ALL` ve `ANY` doğrudan karşılaştırmayla da kullanılır: `fiyat >= ALL (SELECT fiyat ...)` = "hepsinden büyük ya da eşit" = maksimum (§5 Örnek 7).

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

PostgreSQL alt sorguları planlama sırasında agresifçe **düzleştirir** (flatten):

- `IN` / `EXISTS` → `Semi Join` (Hash / Merge / Nested Loop varyantı)
- `NOT EXISTS` → `Anti Join`
- Korelasyonsuz skaler → `InitPlan` (bir kez çalışır, sonuç önbelleğe alınır)
- Korelasyonlu skaler → `SubPlan` (dış satır başına çalışır — ama sık sık join'e düzleştirilir)

`NOT IN` ise bu dönüşümlerin **dışında** kalır. Sebebi §4.5'te; sonucu §5 Örnek 8'de ölçülüyor.

#### 4.3 SQLite Davranışı [SQLite]

`NOT IN` NULL tuzağı **birebir aynıdır** (§5 Örnek 4 SQLite'ta da doğrulandı). `EXISTS`/`IN` desteklenir; `EXPLAIN QUERY PLAN` alt sorgu stratejisini adlandırır:

```
=== NOT EXISTS plani ===
|--SCAN k
`--CORRELATED SCALAR SUBQUERY 1        ← korelasyon acikca etiketli
   `--SCAN s

=== IN plani ===
|--SCAN k
`--LIST SUBQUERY 1
   |--SCAN siparisler
   `--CREATE BLOOM FILTER               ← SQLite'in semi-join optimizasyonu
```

`CREATE BLOOM FILTER` SQLite'ın kendi hızlandırması — büyük `IN` listelerinde olmayan değerleri ucuza eler.

**Desteklenmeyen:** `= ANY` / `<> ALL` sözdizimi **yoktur**:

```
=== S3: ANY/ALL destegi? ===
Parse error near line 11: near "ALL": syntax error
  SELECT id FROM urunler WHERE fiyat >= ALL (SELECT fiyat FROM urunler);
```

SQLite hedefliyorsan `ALL` yerine `>= (SELECT max(...))`, `ANY` yerine `IN`/`EXISTS` yaz.

#### 4.4 MySQL Davranışı [MySQL]

`NOT IN` NULL tuzağı MySQL'de de **aynen** vardır (§5 Örnek 4). Üç değerli mantık da aynı: `5 NOT IN (1,NULL)` → `NULL`, `5 IN (1,NULL)` → `NULL`.

MySQL 8.x alt sorgu optimizasyonunda PostgreSQL'den **bir noktada ileridir**: `NOT IN` sütunu `NOT NULL` olduğunda MySQL bunu **antijoin'e çevirebilir**, PostgreSQL çeviremez (§9.4'te karşılaştırılıyor). Doğrulanmış planlar:

```
-- IN  → duplicate-weeded nested loop (semi-join)
-> Nested loop inner join
    -> Remove duplicates from input sorted on kullanici_id
    -> Single-row covering index lookup on k using PRIMARY

-- NOT EXISTS → antijoin
-> Nested loop antijoin
    -> Covering index scan on k using email
    -> Covering index lookup on s using kullanici_id

-- NOT IN (sütun NOT NULL) → yine de antijoin'e cevrilebiliyor
-> Filter: <in_optimizer>(k.id, k.id in (select #2) is false)
    -> Materialize with deduplication
```

`ANY`/`ALL` MySQL'de **desteklenir** (SQLite'ın aksine — §5 Örnek 7 MySQL'de çalıştı).

→ Alt sorgu optimizasyon farkları [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'te (EXPLAIN planı farkları) derinleşecek.

#### 4.5 `NOT IN` + NULL: mekanizmanın çekirdeği

`x NOT IN (a, b, c)` motor tarafından şuna açılır:

```
x <> a  AND  x <> b  AND  x <> c
```

Listede bir NULL varsa — diyelim `c = NULL` — son terim `x <> NULL` olur ve bu **her zaman `UNKNOWN`'dır** ([M02](M02_select_temelleri.md): NULL ile hiçbir karşılaştırma `TRUE`/`FALSE` dönmez). Zincir:

```
(TRUE)  AND  (TRUE)  AND  (UNKNOWN)   =   UNKNOWN
```

`WHERE` yalnızca `TRUE` satırları geçirir; `UNKNOWN` geçmez. Sonuç: alt sorguda **tek bir NULL** varsa `NOT IN` **hiçbir satır döndürmez**. Doğrulanmış üç değerli mantık:

```
 5 NOT IN (1,2) | 5 NOT IN (1,NULL) | 5 IN (1,NULL) | (5<>1 AND 5<>NULL)
----------------+-------------------+---------------+--------------------
 t              |                   |               |
```

İlk sütun `TRUE`; diğer üçü **NULL** (boş görünür). `5 IN (1,NULL)` bile NULL — çünkü 5, 1'e eşit değil ama NULL'a eşit olup olmadığı bilinemez, yani "hayır" diyemeyiz.

**Pozitif `IN` neden güvenli?** `x IN (1, NULL)` = `x=1 OR x=NULL` = `x=1 OR UNKNOWN`. Eğer `x=1` ise sonuç `TRUE` (bir `TRUE`, `OR`'u kurtarır). `IN`'de NULL yanlış-negatif üretmez; yalnızca `NOT IN`'de `AND` zinciri her şeyi zehirler.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

#### Örnek 1 — Alt sorgu üç konumda

```sql
-- (a) WHERE: hangi kullanicilarin siparisi var?
SELECT id, isim FROM egitim.kullanicilar
WHERE id IN (SELECT kullanici_id FROM egitim.siparisler) ORDER BY id;

-- (b) SELECT: her musterinin siparis sayisi (skaler, korelasyonlu)
SELECT k.id, k.isim,
       (SELECT count(*) FROM egitim.siparisler s WHERE s.kullanici_id = k.id) AS siparis_adedi
FROM egitim.kullanicilar k WHERE k.rol='musteri' ORDER BY k.id;

-- (c) FROM: turetilmis tablo
SELECT durum, adet FROM (
  SELECT durum, count(*) AS adet FROM egitim.siparisler GROUP BY durum
) t WHERE adet > 1;
```

```
(a)                    (b)                            (c)
 id |  isim             id |  isim  | siparis_adedi        durum     | adet
----+--------          ----+--------+---------------    ---------------+------
  4 | Mehmet             4 | Mehmet |             3      teslim_edildi |    5
  5 | Fatma              5 | Fatma  |             2
  6 | Can                ...
 ...                    10 | Pasif  |             0
(6 rows)              (7 rows)                        (1 row)
```

**Yorum:** Üç konum, üç farklı iş. (a) tablo alt sorgusu üyelik sorar. (b) skaler alt sorgu her dış satır için bir sayı üretir — `Pasif` için **0** ([M05](M05_aggregate_group_by.md)'in `count(s.id)` çözümüyle aynı ama farklı araçla). (c) türetilmiş tablo, [M05](M05_aggregate_group_by.md)'in `GROUP BY` sonucunu bir kez daha süzmeni sağlar — `HAVING` ile de yazılabilirdi; ikisi de meşru.

#### Örnek 2 — Skaler alt sorgunun sınırı

```sql
SELECT (SELECT id FROM egitim.siparisler) AS patlar;
```

```
ERROR:  more than one row returned by a subquery used as an expression
```

Ama sıfır satır **hata değil**, NULL:

```sql
SELECT (SELECT id FROM egitim.siparisler WHERE 1=0) AS bos_donen;
```

```
 bos_donen
-----------

(1 row)
```

**Yorum:** Skaler konum "tam bir değer" ister. İki değer → hata (hangisini seçsin?). Sıfır değer → NULL ("değer yok" meşru bir skalerdir). Bu asimetri [M05](M05_aggregate_group_by.md)'in boş-küme kuralıyla aynı ailedendir: `count` 0 döner ama skaler alt sorgu NULL döner.

#### Örnek 3 — Korelasyonsuz vs korelasyonlu

```sql
-- korelasyonsuz: esik BIR KEZ hesaplanir (tum tablonun ortalamasi)
SELECT id, toplam_tutar FROM egitim.siparisler
WHERE toplam_tutar > (SELECT avg(toplam_tutar) FROM egitim.siparisler) ORDER BY id;

-- korelasyonlu: esik HER MUSTERI icin ayri (kendi ortalamasi)
SELECT s.id, s.kullanici_id, s.toplam_tutar FROM egitim.siparisler s
WHERE s.toplam_tutar > (SELECT avg(s2.toplam_tutar) FROM egitim.siparisler s2
                        WHERE s2.kullanici_id = s.kullanici_id)
ORDER BY s.id;
```

```
korelasyonsuz (esik=31330)      korelasyonlu (her musteri kendi ortalamasi)
 id | toplam_tutar               id | kullanici_id | toplam_tutar
----+--------------             ----+--------------+--------------
  1 |     45000.00                1 |            4 |     45000.00
  2 |     75000.00                2 |            4 |     75000.00
  3 |     55000.00                3 |            5 |     55000.00
  4 |     35000.00               10 |            6 |     38000.00
 10 |     38000.00
(5 rows)                        (4 rows)
```

**Yorum:** İki sorgu farklı soru soruyor. Solda "genel ortalamanın üstü" (eşik sabit 31.330). Sağda "**kendi** ortalamasının üstü" — müşteri 4'ün iki siparişi de (45.000, 75.000) kendi ortalaması 41.766'nın üstünde; sipariş 4 (kullanıcı 6, tek başına 35.000 < 38.000 ortalaması) sağda **yok** çünkü kullanıcı 6'nın diğer siparişi (38.000) ortalamayı yukarı çekiyor. Korelasyon, "her grubun kendi bağlamı" gerektiren her soruda kaçınılmazdır.

#### Örnek 4 — `NOT IN` tuzağı (seed veride kendiliğinden var)

`egitim.siparisler.adres_id` üç NULL içeriyor (siparişler 5, 6, 7 — adressiz):

```sql
SELECT count(*) AS toplam, count(adres_id) AS nullsuz, count(*)-count(adres_id) AS null_adedi
FROM egitim.siparisler;
```

```
 toplam | nullsuz | null_adedi
--------+---------+------------
     10 |       7 |          3
```

Şimdi "hiçbir siparişte adres olarak kullanılmamış kullanıcılar" — dört yazım:

```sql
-- (a) NOT IN
SELECT count(*) FROM egitim.kullanicilar WHERE id NOT IN (SELECT adres_id FROM egitim.siparisler);
-- (b) NULL suzulmus NOT IN
SELECT count(*) FROM egitim.kullanicilar WHERE id NOT IN (SELECT adres_id FROM egitim.siparisler WHERE adres_id IS NOT NULL);
-- (c) NOT EXISTS
SELECT count(*) FROM egitim.kullanicilar k WHERE NOT EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.adres_id = k.id);
-- (d) pozitif IN (karsilastirma icin)
SELECT count(*) FROM egitim.kullanicilar WHERE id IN (SELECT adres_id FROM egitim.siparisler);
```

```
(a) NOT IN          →  0    ✗ YANLIS (NULL zehirlenmesi)
(b) NULL suzulmus   →  7    ✓ dogru
(c) NOT EXISTS      →  7    ✓ dogru, NULL'a duyarsiz
(d) IN              →  3    ✓ pozitif yon NULL'dan etkilenmez
```

**Yorum:** (a) ve (b) yalnızca `WHERE adres_id IS NOT NULL` ile ayrılıyor ve sonuç **0'a karşı 7**. (a)'da alt sorgudaki tek bir NULL bile bütün `AND` zincirini `UNKNOWN`'a çevirdi (§4.5). (c) aynı doğru cevabı NULL süzmeye gerek kalmadan verdi — çünkü `NOT EXISTS` eşitlik zinciri değil, satır varlığı sorar; NULL bir "eşleşme" saymaz. (d) pozitif `IN`'in neden güvenli olduğunu gösteriyor: 3 sipariş gerçekten adres olarak 1, 2, 3 numaralı kullanıcıları işaret ediyor.

**Kural:** Olumsuz üyelik testinde **`NOT EXISTS` kullan**. `NOT IN`'i yalnızca liste sabit ve NULL içermediği kesinse kullan (§5 Örnek 10).

#### Örnek 5 — Üç değerli mantık, tuzağın kökü

```sql
SELECT 5 NOT IN (1,2)         AS "5 NOT IN (1,2)",
       5 NOT IN (1,NULL)      AS "5 NOT IN (1,NULL)",
       5 IN (1,NULL)          AS "5 IN (1,NULL)",
       (5 <> 1 AND 5 <> NULL) AS "acilimi";
```

```
 5 NOT IN (1,2) | 5 NOT IN (1,NULL) | 5 IN (1,NULL) | acilimi
----------------+-------------------+---------------+---------
 t              |                   |               |
```

**Yorum:** İlk sütun `TRUE`. Diğer üçü boş = **NULL**. `5 NOT IN (1,NULL)` ile onun açılımı `5<>1 AND 5<>NULL` birebir aynı NULL'ı verdi — bu, "`NOT IN` bir `AND` zinciridir" iddiasının **kanıtı**. Motor bu dönüşümü gerçekten yapıyor.

#### Örnek 6 — Eşdeğerlik zinciri, tek tabloda

```sql
SELECT 'IN'         AS yazim, count(*) FROM egitim.kullanicilar k WHERE k.id IN (SELECT kullanici_id FROM egitim.siparisler)
UNION ALL SELECT '= ANY',     count(*) FROM egitim.kullanicilar k WHERE k.id = ANY (SELECT kullanici_id FROM egitim.siparisler)
UNION ALL SELECT 'EXISTS',    count(*) FROM egitim.kullanicilar k WHERE EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.kullanici_id=k.id)
UNION ALL SELECT 'NOT IN',    count(*) FROM egitim.kullanicilar k WHERE k.id NOT IN (SELECT kullanici_id FROM egitim.siparisler)
UNION ALL SELECT '<> ALL',    count(*) FROM egitim.kullanicilar k WHERE k.id <> ALL (SELECT kullanici_id FROM egitim.siparisler)
UNION ALL SELECT 'NOT EXISTS', count(*) FROM egitim.kullanicilar k WHERE NOT EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.kullanici_id=k.id);
```

```
   yazim    | count
------------+-------
 IN         |     6
 = ANY      |     6
 EXISTS     |     6
 NOT IN     |     4
 <> ALL     |     4
 NOT EXISTS |     4
```

**Yorum:** Burada `siparisler.kullanici_id` **NOT NULL** olduğu için `NOT IN` de doğru çalıştı (4 = 10 kullanıcı − 6 sipariş vereni). Üç pozitif yazım 6, üç olumsuz yazım 4 — hepsi tutarlı. Örnek 4 ile farkı gör: orada alt sorgu (`adres_id`) NULL içeriyordu, burada (`kullanici_id`) içermiyor. **`NOT IN`'in güvenliği tamamen alt sorgunun NULL içerip içermediğine bağlı** — ve bunu her seferinde garanti etmek `NOT EXISTS` yazmaktan zordur.

#### Örnek 7 — `>= ALL` ile maksimum

```sql
SELECT id, ad, fiyat FROM egitim.urunler WHERE fiyat >= ALL (SELECT fiyat FROM egitim.urunler);
```

```
 id |         ad         |  fiyat
----+--------------------+----------
  2 | MacBook Pro 14 inc | 75000.00
```

**Yorum:** "Fiyatı diğer tüm fiyatlerden büyük ya da eşit" = maksimum. `MAX()` ile de yazılırdı; `ALL` bunu bir **karşılaştırma** olarak ifade eder. Dikkat: `urunler.fiyat` NOT NULL olduğu için çalıştı — eğer bir fiyat NULL olsaydı `>= ALL` yine NULL zehirlenmesine uğrardı (`x >= NULL` = UNKNOWN, `ALL` her terimin TRUE olmasını ister). [SQLite] bu sözdizimini desteklemez (§4.3).

#### Örnek 8 — `NOT IN` felaketi: doğruluk tuzağının performans ikizi

Aynı NULL semantiği, performansı da çökertir. `test_perf` üzerinde (1M sipariş) — ama `NOT IN` o kadar yavaş ki küçük müşteri örnekleriyle ölçek merdiveni kuruldu (`test_m06.m_2000` … `m_8000`).

```sql
-- NOT IN plani (musteri=2000, ic kume 1M satir)
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM test_m06.m_2000 m WHERE m.id NOT IN (SELECT musteri_id FROM test_perf.siparis);
```

```
 Aggregate  (cost=27807041.50..27807041.51 rows=1) (actual time=24846.053..24846.055 rows=1 loops=1)
   ->  Seq Scan on m_2000 m  (cost=0.00..27807039.00 rows=1000) (actual time=24846.050..24846.051 rows=0 loops=1)
         Filter: (NOT (ANY (id = (SubPlan 1).col1)))
         Rows Removed by Filter: 2000
         SubPlan 1
           ->  Materialize  (cost=0.00..25307.00 rows=1000000) (actual rows=155784 loops=2000)
                 ->  Seq Scan on siparis  (actual rows=156783 loops=1)
 Execution Time: 24846.552 ms
```

**Plan yorumu:** `SubPlan 1` `loops=2000` — 2000 dış satırın **her biri** için iç küme yeniden taranıyor (`Materialize` ile önbelleğe alınmış ama yine de dolaşılıyor). PostgreSQL bunu bir anti-join'e **çeviremiyor**, çünkü NULL semantiği "eşleşme yok" ile "eşleşme bilinmiyor"u ayırmayı gerektiriyor ve hash tabanlı anti-join bunu yapamaz. Sonuç: `2000 × 1M` mertebesinde iş.

Aynı işi `NOT EXISTS` yapınca:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM test_m06.m_2000 m WHERE NOT EXISTS (SELECT 1 FROM test_perf.siparis s WHERE s.musteri_id=m.id);
```

```
 Aggregate  (actual time=1.719..1.720 rows=1 loops=1)
   ->  Merge Right Anti Join  (actual time=1.717..1.718 rows=0 loops=1)
         Merge Cond: (s.musteri_id = m.id)
         ->  Index Only Scan using siparis_musteri_id_idx on siparis s  (actual rows=10001 loops=1)
         ->  Sort  ...  (actual rows=9996 loops=1)
 Execution Time: 2.025 ms
```

`Merge Right Anti Join` — index sıralı okumayla tek geçişte biter, üstelik ilk 10.001 satırdan sonra durur (`m.id` maksimumu geçilince).

**Ölçek merdiveni (üçer tur, `SET jit=off`):**

| müşteri | `NOT IN` (3 tur, ms) | `NOT EXISTS` (3 tur, ms) | oran |
|---|---|---|---|
| 2000 | 8757 / 3482 / 13100 | 1.03 / 1.17 / 1.03 | ~**7000×** |
| 4000 | 18976 / 20070 / 8440 | 2.25 / 1.96 / 2.06 | ~**8000×** |
| 8000 | 46128 / 15698 / 29834 | 4.26 / 4.01 / 4.04 | ~**7000×** |

**Yorum:** İki yazım da müşteri sayısıyla **kabaca doğrusal** büyüyor (medyanlar: `NOT IN` ~8.8 → 19 → 30 sn; `NOT EXISTS` 1 → 2 → 4 ms), bu yüzden oran ~7000× civarında **sabit** kalıyor. Sebep: iç küme (1M satır) sabit; `NOT IN` her dış satır için iç kümeyi taradığından maliyeti *dış satır × iç küme* çarpımıdır. Burada yalnız dış taraf büyüdüğü için büyüme doğrusal; iç küme de büyüseydi karesel olurdu. `NOT IN` ayrıca büyük değişkenlik gösteriyor (8757–13100 ms aynı sorguda). Değişkenliğin sebebi `Materialize`'in erken çıkışı: dış satır iç kümede erken eşleşme bulursa o satır için tarama kısalır; bulma sırası veriye bağlı olduğu için süre turdan tura oynar. Bu, `NOT IN`'in yalnızca yavaş değil **öngörülemez** olduğunun kanıtı.

#### Örnek 9 — `SubPlan` vs `InitPlan`: planda korelasyonu okumak

```sql
-- korelasyonlu skaler → SubPlan (dis satir basina)
EXPLAIN (COSTS OFF)
SELECT k.id, (SELECT count(*) FROM egitim.siparisler s WHERE s.kullanici_id=k.id) FROM egitim.kullanicilar k;
```

```
 Seq Scan on kullanicilar k
   SubPlan 1
     ->  Aggregate
           ->  Seq Scan on siparisler s
                 Filter: (kullanici_id = k.id)      ← k.id: dis referans = korelasyon
```

```sql
-- korelasyonsuz skaler → InitPlan (BIR KEZ)
EXPLAIN (COSTS OFF)
SELECT id FROM egitim.siparisler WHERE toplam_tutar > (SELECT avg(toplam_tutar) FROM egitim.siparisler);
```

```
 Seq Scan on siparisler
   Filter: (toplam_tutar > (InitPlan 1).col1)
   InitPlan 1                                       ← "Init" = sorgu baslamadan bir kez
     ->  Aggregate
           ->  Seq Scan on siparisler siparisler_1
```

**Plan yorumu:** Tek kelimelik fark her şeyi söyler. `InitPlan` = "sorgu başlamadan **bir kez** çalıştır, sonucu sabit tut". `SubPlan` = "**her dış satır için** çalıştırmaya hazır ol" (ama planner sık sık bunu join'e düzleştirir). Bir planda `SubPlan` görüp `loops` sayısı yüksekse, korelasyonlu alt sorgu düzleştirilememiş demektir — optimizasyon fırsatı oradadır (§9).

#### Örnek 10 — `NOT IN`'in meşru kullanımı

`NOT IN` her zaman kötü değildir — **sabit, NULL'sız liste** ile güvenli ve okunaklıdır:

```sql
SELECT id, durum FROM egitim.siparisler WHERE durum NOT IN ('iptal','beklemede') ORDER BY id;
```

```
 id |     durum
----+---------------
  1 | teslim_edildi
  2 | teslim_edildi
  3 | kargolandi
  4 | odendi
  ...
(8 rows)
```

**Yorum:** Burada liste elle yazılmış sabitlerden oluşuyor — NULL giremez, alt sorgu yok, performans sorunu yok. `NOT IN` yasak değil; **alt sorgudan gelen** `NOT IN` risklidir. Ayrım: liste derleme zamanında mı biliniyor (güvenli), yoksa çalışma zamanında bir sorgudan mı geliyor (riskli)?

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

```sql
-- 1: uc konum
SELECT id FROM egitim.kullanicilar WHERE id IN (SELECT kullanici_id FROM egitim.siparisler);
SELECT k.id, (SELECT count(*) FROM egitim.siparisler s WHERE s.kullanici_id=k.id) AS n FROM egitim.kullanicilar k;
-- 2: NOT IN tuzagi
SELECT count(*) FROM egitim.kullanicilar WHERE id NOT IN (SELECT adres_id FROM egitim.siparisler);
SELECT count(*) FROM egitim.kullanicilar k WHERE NOT EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.adres_id=k.id);
```

**Gözlem soruları:**
1. İlk iki sorgu farklı satır sayısı döndürüyor. Neden? (İpucu: biri filtreliyor, diğeri her kullanıcıyı gösterip yanına sayı koyuyor.)
2. Sorgu 2'deki iki `count` — biri **0**, diğeri **7**. Hangisi doğru ve neden? Alt sorguya `WHERE adres_id IS NOT NULL` eklemeden önce farkı açıklayabiliyor musun?

#### SV2 — Modifiye Et & Hipotez Kur

**(a)** `EXISTS` ile `count(*) > 0` aynı sonucu verir mi? Önce hipotez, sonra çalıştır:
```sql
SELECT count(*) FROM egitim.kullanicilar k WHERE EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.kullanici_id=k.id);
SELECT count(*) FROM egitim.kullanicilar k WHERE (SELECT count(*) FROM egitim.siparisler s WHERE s.kullanici_id=k.id) > 0;
```
*Hipotez:* Sonuçlar aynı mı? **Planları** nasıl farklı? Hangisi büyük veride daha hızlı olmalı ve neden?

<details><summary>Ölçülmüş cevap</summary>

Sonuç **aynı**: ikisi de 6. Ama plan farklı — `count(*) > 0` **tüm** eşleşen satırları sayar, `EXISTS` **ilkinde durur**. `test_perf`'te 8000 müşteriyle üçer tur:

```
EXISTS: 4.657 / 4.594 / 4.831 ms      count(*)>0: 7.749 / 8.388 / 7.840 ms
```

`EXISTS` erken çıkış sayesinde ~%40 hızlı. `count(*) > 0` planında `Aggregate → Index Only Scan` var — her müşterinin **bütün** siparişlerini sayıyor, oysa varlık için biri yeterli. **Varlık soruyorsan sayma; `EXISTS` kullan.**
</details>

**(b)** `NOT IN`'i `test_m06.m_2000` üzerinde kendin ölç (dikkat: 5–10 sn sürer):
```sql
SET jit=off;
EXPLAIN (ANALYZE) SELECT count(*) FROM test_m06.m_2000 m WHERE m.id NOT IN (SELECT musteri_id FROM test_perf.siparis);
EXPLAIN (ANALYZE) SELECT count(*) FROM test_m06.m_2000 m WHERE NOT EXISTS (SELECT 1 FROM test_perf.siparis s WHERE s.musteri_id=m.id);
```
*Hipotez:* Kaç kat fark bekliyorsun? Planlarda `SubPlan`/`Materialize` ile `Anti Join` düğümlerini bul. `loops` sayısı `NOT IN`'de neden bu kadar yüksek?

#### SV3 — Sıfırdan Yaz

**Gereksinim:** "Hiç satılmamış ürünleri" listele (id, ad, fiyat). Ürün, hiçbir `siparis_kalemleri` satırında geçmiyorsa satılmamıştır. **`NOT EXISTS` kullan** ve neden `NOT IN` seçmediğini bir cümleyle gerekçelendir.

<details><summary>Referans çözüm ve doğrulanmış çıktı</summary>

```sql
SELECT u.id, u.ad, u.fiyat FROM egitim.urunler u
WHERE NOT EXISTS (SELECT 1 FROM egitim.siparis_kalemleri sk WHERE sk.urun_id = u.id)
ORDER BY u.id;
```

```
 id |         ad          |  fiyat
----+---------------------+---------
  9 | Kadin Kislik Mont   | 2800.00
 10 | Erkek Spor Ayakkabi | 1800.00
(2 rows)
```

**Neden `NOT EXISTS`:** `siparis_kalemleri.urun_id` NOT NULL olsa da, `NOT EXISTS` (a) NULL'a duyarsızdır — gelecekte kolon değişse bile doğru kalır, (b) anti-join'e düzleşir, `NOT IN`'in `SubPlan` felaketine düşmez. İki gerekçe de "gelecekteki ben"i korur.
</details>

#### SV4 — Üretim Senaryosu (ZORUNLU — bu yapılmadan [M06b](M06b_set_lateral.md)'ye geçme)

**Senaryo.** Güvenlik ekibi bir sızma testi raporu getiriyor: uygulamanın arama kutusu üzerinden **blind SQL injection** ile admin parola hash'inin ilk karakterleri sızdırılabiliyormuş. Senin görevin önce saldırıyı **anlamak** (izole şemada yeniden üretmek), sonra **kapatmak**.

İzole tezgâh (gerçek veri değil):
```sql
CREATE SCHEMA test_security;
CREATE TABLE test_security.uye (id int PRIMARY KEY, kadi text, sifre_hash text, rol text);
INSERT INTO test_security.uye VALUES
 (1,'admin','$2b$12$AAAA','admin'),(2,'ayse','$2b$12$BBBB','musteri'),(3,'mert','$2b$12$CCCC','musteri');
```

**Görevler:**
1. Uygulama `WHERE kadi = '<girdi>'` sorgusunu string birleştirmeyle kuruyor. Saldırganın `kadi` alanına enjekte ettiği `EXISTS` ifadesiyle bir **boolean oracle** kur: doğru tahminde 1, yanlışta 0 dönsün.
2. Oracle'ı kullanarak hash'in **ilk karakterini** karakter karakter tara (`A`, `B`, `C`, `X` dene). Hangi karakterin `TRUE` döndürdüğünü göster.
3. **Kapat:** Aynı sorguyu parametreli (prepared statement) yaz. Enjekte edilen ifadenin neden artık **veri** olarak ele alınıp çalıştırılamadığını açıkla.
4. **Savun:** Güvenlik ekibine bir paragraf — parametreli sorgu tek başına yeterli mi? Hata mesajı bastırma, `EXISTS`'in yan-kanal olarak neden özellikle tehlikeli olduğu (satır döndürmese bile boolean sızdırır), ve rate limiting'in rolü. Gerekçelendir.

Çözümler ve doğrulanmış çıktılar §8'dedir; **önce kendin yaz.**

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — Alt sorgudan gelen `NOT IN` + NULL (en tehlikelisi)

**Kanıt:** `NOT IN (SELECT adres_id ...)` → 0 satır; `NOT EXISTS` → 7 satır (Örnek 4). Alt sorguda tek NULL bütün sonucu boşaltır.
**Neden yanlış:** `x NOT IN (..., NULL)` = `... AND x<>NULL` = `... AND UNKNOWN` = `UNKNOWN`; `WHERE` geçirmez.
**Doğrusu:** Alt sorgudan gelen olumsuz üyelikte **daima `NOT EXISTS`**. `NOT IN`'i yalnızca elle yazılmış sabit, NULL'sız listede kullan (Örnek 10).

#### Tuzak 2 — `NOT IN`'in gizli performans felaketi

**Kanıt:** `m_2000`'de `NOT IN` ~9000 ms, `NOT EXISTS` ~1 ms — **~7000×** (Örnek 8). Maliyet dış satır × iç küme ile büyür; bu ölçümde oran sabit kaldı.
**Neden:** NULL semantiği anti-join dönüşümünü yasaklar; planner `SubPlan` + `Materialize` ile dış satır başına iç kümeyi dolaşmak zorunda kalır (`loops=2000`).
**Doğrusu:** `NOT EXISTS`. Aynı sonuç, anti-join, doğrusal ölçek.

#### Tuzak 3 — Varlık için `count(*) > 0`

**Kanıt:** `EXISTS` 4.6 ms, `count(*) > 0` 7.8 ms — %40 fazla (SV2a). `count` bütün eşleşmeleri sayar, `EXISTS` ilkinde durur.
**Doğrusu:** Varlık soruyorsan `EXISTS`; sayı gerçekten lazımsa `count`.

#### Tuzak 4 — Skaler alt sorgunun çoklu satırda patlaması

**Kanıt:** `(SELECT id FROM siparisler)` → `ERROR: more than one row returned` (Örnek 2).
**Neden:** Skaler konum tam bir değer ister.
**Doğrusu:** `LIMIT 1` (bilinçli seçimse), agrega (`max`/`min`), ya da `IN`/`EXISTS`'e geç. Çoklu satır *bekliyorsan* konumu yanlış seçmişsindir.

#### Tuzak 5 — Korelasyonu yanlışlıkla kurmak

Alt sorguda dış tabloya *niyetsiz* referans, sorguyu sessizce korelasyonlu yapar ve `SubPlan` olarak her satırda çalıştırır:
```sql
-- alt sorgu s.kullanici_id yerine yanlislikla k.id yazarsa korelasyon kurulur
SELECT k.id FROM egitim.kullanicilar k
WHERE k.id IN (SELECT k.id FROM egitim.siparisler s);   -- s.kullanici_id demek istiyordun
```
**Doğrusu:** Alt sorgu içindeki her sütunun hangi tablodan geldiğini niteleyerek (`s.`, `k.`) yaz. Nitelenmemiş sütun, dıştaki bir sütunla çakışırsa sessizce korelasyon olur.

#### Tuzak 6 — Korelasyonlu alt sorguyu `SELECT` listesinde çoğaltmak

Aynı korelasyonlu alt sorguyu birden çok sütunda tekrarlamak, her birini ayrı çalıştırır:
```sql
-- alt sorgu IKI KEZ calisir
SELECT k.id,
  (SELECT count(*) FROM siparisler s WHERE s.kullanici_id=k.id) AS adet,
  (SELECT sum(toplam_tutar) FROM siparisler s WHERE s.kullanici_id=k.id) AS toplam
FROM kullanicilar k;
```
**Doğrusu:** Tek bir `LEFT JOIN ... GROUP BY` veya `LATERAL` ([M06b](M06b_set_lateral.md)) ile bir kez topla. [M05](M05_aggregate_group_by.md) §11'in fan-out'suz karne deseni tam olarak bunun içindi.

---

### 8. GÜVENLİK GÖZÜYLE — `EXISTS` tabanlı blind injection

Alt sorgu, saldırgana en güçlü araçlardan birini verir: **boolean oracle**. `EXISTS` bir satır bile döndürmese de, sorgunun *sonuç döndürüp döndürmediği* bir bit sızdırır — ve bit bit her şey sızdırılabilir.

#### 8.1 Görev 1 — oracle kurmak

Uygulama `WHERE kadi = '<girdi>'` sorgusunu string birleştirmeyle kuruyor. Saldırgan `kadi` alanına şunu enjekte ediyor:

```
ayse' AND EXISTS(SELECT 1 FROM uye WHERE rol='admin' AND sifre_hash LIKE '$2b$12$A%') --
```

Sorgu şuna dönüşüyor (izole tezgâhta çalıştırıldı):

```sql
-- dogru tahmin (hash gercekten $2b$12$A ile basliyor)
SELECT count(*) FROM test_security.uye
WHERE kadi = 'ayse' AND EXISTS (SELECT 1 FROM test_security.uye WHERE rol='admin' AND sifre_hash LIKE '$2b$12$A%');
-- → 1

-- yanlis tahmin
SELECT count(*) ... AND sifre_hash LIKE '$2b$12$Z%';
-- → 0
```

```
 sonuc_TRUE     sonuc_FALSE
------------    -------------
          1                0
```

**Yorum:** Saldırgan admin hash'ini *görmüyor*. Ama "1 mi 0 mı?" — giriş başarılı mı, sayfa farklı mı render ediliyor mu, yanıt süresi değişti mi — bir **tek biti** gözlemleyebiliyor. `A` doğru, `Z` yanlış. Bir bit sızdı.

#### 8.2 Görev 2 — karakter karakter sızdırma

```sql
SELECT ch AS denenen,
       EXISTS (SELECT 1 FROM test_security.uye
               WHERE rol='admin' AND sifre_hash LIKE '$2b$12$' || ch || '%') AS eslesti
FROM (VALUES ('A'),('B'),('C'),('X')) v(ch) ORDER BY ch;
```

```
 denenen | eslesti
---------+---------
 A       | t
 B       | f
 C       | f
 X       | f
```

**Yorum:** İlk karakter `A`. Aynı teknik ikinci karaktere (`LIKE '$2b$12$Aa%'`, `'$2b$12$Ab%'`… deneme deneme; `_` joker olduğu için aday karakter açıkça yazılır), üçüncüye… Her karakter ~birkaç yüz istek. Otomatize edilince tüm hash dakikalar içinde çıkar. **Hiçbir hata mesajı gerekmez, hiçbir veri doğrudan görünmez** — bu yüzden "blind".

#### 8.3 Görev 3 — parametreli sorgu

```python
# YANLIS — string birlestirme, girdi SQL METNINE karisiyor
cur.execute(f"SELECT id, rol FROM uye WHERE kadi = '{girdi}'")

# DOGRU — parametreli, girdi VERI olarak baglaniyor
cur.execute("SELECT id, rol FROM uye WHERE kadi = %s", (girdi,))
```

**Neden çalışır:** Parametreli sorguda SQL metni ile veri **ayrı kanallardan** gider. `girdi` içinde `' AND EXISTS(...) --` olsa bile motor bunu `kadi` sütununda **aranacak bir dize** olarak görür — "böyle bir kullanıcı adı" arar, bulamaz, boş döner. Enjekte edilen `EXISTS` asla SQL olarak *ayrıştırılmaz*, dolayısıyla *çalıştırılmaz*. Oracle ölür.

#### 8.4 Görev 4 — savunma katmanları

| Kontrol | Ne yapar | Sınırı |
|---|---|---|
| **Parametreli sorgu** | Girdiyi veri kanalına hapseder — **birincil savunma** | Tanımlayıcı (kolon/tablo adı) parametreleştirilemez ([M05](M05_aggregate_group_by.md) §8.6, beyaz liste gerekir) |
| Hata mesajı bastırma | Sözel oracle'ı (SQL hatası sızması) kapatır | Boolean/zaman yan-kanalını kapatmaz — cevap farkı yeter |
| Tek tip yanıt (başarı=başarısızlık aynı sayfa) | Boolean oracle'ı köreltir | Zamanlama farkı kalabilir (`EXISTS` + ağır alt sorgu) |
| Rate limiting | Bit-bit sızdırmayı yavaşlatır/durdurur | Tek başına yeterli değil; savunmayı derinleştirir |
| En az yetki (parola hash'i ayrı role) | Sızsa bile erişim kısıtlı | Uygulama katmanı disiplini gerektirir |

**Uygulama kuralı:** Parametreli sorgu **zorunlu ama tek başına yetmez**. `EXISTS` yan-kanalı özellikle sinsidir çünkü sorgu *hiçbir satır döndürmeden* bilgi sızdırır — sadece davranış farkı (sayfa, süre, durum kodu) yeter. Katmanla: parametreli sorgu + tek tip yanıt + rate limiting + en az yetki. Rol bazlı erişim ve RLS ile bu katmanı [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da tamamlayacağız.

Tüm örnekler `test_security` şemasında izole çalıştırıldı; gerçek hedef sisteme dokunulmadı ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)).

---

### 9. PERFORMANS BOYUTU

#### 9.1 `NOT IN` → `NOT EXISTS`: mekanizmanın tam teşhisi

Örnek 8'de `NOT IN`'in `SubPlan` + `Materialize` ile çöktüğünü gördük. Peki bu **kaçınılmaz** mı, yoksa bir parametreyle düzelir mi? İki hipotezi ölçtüm.

**Hipotez 1 — "Kolonu `NOT NULL` yaparsam PostgreSQL anti-join'e çevirir."** Yanlış:

```sql
-- her iki taraf da NOT NULL, 1M satirlik ic kume
EXPLAIN (ANALYZE) SELECT count(*) FROM test_m06.m_nn m
WHERE m.id NOT IN (SELECT musteri_id FROM test_m06.siparis_nn);   -- her iki kolon NOT NULL
```

```
 Filter: (NOT (ANY (id = (SubPlan 1).col1)))
 SubPlan 1
   ->  Materialize (actual rows=195464 loops=2000)
 Execution Time: 14657.430 ms
```

`NOT NULL` olmasına rağmen **hâlâ `SubPlan`** — PostgreSQL 17 bu dönüşümü sütun kısıtından türetmiyor. Aynı veride `NOT EXISTS` → `Hash Right Anti Join`, **51 ms** (287× fark).

**Hipotez 2 — "`work_mem` yeterse `hashed SubPlan`'e geçer."** Doğru — ve asıl mekanizma bu:

```
work_mem = 4MB   →  Materialize (loops=2000)         →  10259 ms
work_mem = 256MB →  hashed SubPlan 1                 →    212 ms
```

**Teşhis:** `NOT IN` küçük iç kümeyi `hashed SubPlan`'e sığdırabilirse hash lookup'la makul çalışır; sığdıramazsa `Materialize` + satır-başına-tarama'ya düşer ve çöker. Ama bu bile bir anti-join değildir — `hashed SubPlan` yine de NULL semantiğini korumak için her satırı ayrı kontrol eder. `NOT EXISTS`'in `Anti Join`'i her iki durumda da üstündür.

> **Kural:** `NOT IN`'i alt sorguyla asla kullanma. Ne doğruluğu (NULL tuzağı) ne performansı (`SubPlan` çöküşü) alt sorgu bağlamında güvenilir; ikisi de aynı NULL semantiğinden doğar. `NOT EXISTS` her iki sorunu tek yazımla çözer.

#### 9.2 Semi-join: `IN` ile `EXISTS` gerçekten farklı mı?

[M05](M05_aggregate_group_by.md)'te "HAVING yavaştır" folklorunu çürüttük. Benzer folklor: "`EXISTS`, `IN`'den hızlıdır." Ölçelim — `test_perf`, 200K müşteri:

```
IN     →  Parallel Hash Semi Join  →  Execution Time: 117.966 ms
EXISTS →  Parallel Hash Semi Join  →  Execution Time: 110.814 ms
```

**Yorum:** İki plan **birebir aynı düğüm** (`Parallel Hash Semi Join`), aynı `Hash Cond`, süre farkı (118 vs 111 ms) gürültü bandında. PostgreSQL ikisini de aynı semi-join'e düzleştiriyor. "`EXISTS` `IN`'den hızlıdır" **pozitif yönde yanlıştır** — fark yalnızca **olumsuz** yönde (`NOT IN` vs `NOT EXISTS`) ortaya çıkar, orada da devasadır.

#### 9.3 Korelasyonlu alt sorgu = yavaş mı? Hayır — planner düzleştirir

```
SELECT ... WHERE EXISTS (SELECT 1 FROM siparis s WHERE s.musteri_id=m.id)
→  Parallel Hash Semi Join   (korelasyon join'e dondu, loops=1)
```

Korelasyonlu yazdın ama plan `Nested Loop` üzerinden satır-satır dönmüyor — hash semi-join'e düzleşti. §3.2'nin sözü: korelasyon **mantıksal** bir modeldir; fiziksel plan çoğu zaman onu ortadan kaldırır. "Korelasyonlu alt sorgu yavaştır" da bir folklordur; gerçek soru planın ne yaptığıdır.

#### 9.4 Motor farkı — `NOT IN` optimizasyonu

| | PostgreSQL 17 | MySQL 8.4 |
|---|---|---|
| `IN` | `Semi Join` | duplicate-weeded nested loop (semi-join) |
| `NOT EXISTS` | `Anti Join` | `Nested loop antijoin` |
| `NOT IN` (kolon **nullable**) | `SubPlan` (çevrilemez) | `SubPlan`-benzeri |
| `NOT IN` (kolon **NOT NULL**) | **hâlâ `SubPlan`** | **antijoin'e çevirebilir** |

MySQL, `NOT IN` sütununun `NOT NULL` olduğunu görürse `<in_optimizer>` ile materialization + antijoin uygulayabiliyor (§4.4 planı). PostgreSQL 17 bunu yapmıyor. **Pratik sonuç değişmez:** her iki motorda da alt sorgu ile `NOT EXISTS` yaz — taşınabilir, doğru ve her iki motorda en iyi plan. → [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'te derinleşecek.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — "Hiç X'i olmayan" raporları (`NOT EXISTS`)

"Hiç sipariş vermemiş müşteriler", "hiç satılmamış ürünler", "faturası kesilmemiş siparişler", "adresi olmayan kullanıcılar" — hepsi aynı iskelet:

```sql
-- İskelet: SELECT * FROM ana a WHERE NOT EXISTS (SELECT 1 FROM cocuk c WHERE c.ana_id = a.id);
-- Seed'de somut hali — hiç satılmamış ürünler:
SELECT u.id, u.ad FROM urunler u
WHERE NOT EXISTS (SELECT 1 FROM siparis_kalemleri k WHERE k.urun_id = u.id);
```

Bu, veri temizliği ve raporlamanın en sık sorgularından biridir. `LEFT JOIN ... WHERE c.id IS NULL` ile de yazılır (anti-join'in "orphan" deyimi) — ikisi de aynı plana düşer ve **birebir aynı sonucu verir** (satılmamış ürünlerde ölçüldü: `NOT EXISTS`→2, `LEFT JOIN IS NULL`→2). `NOT IN` **asla** bu iş için kullanılmamalı (§9.1).

#### Desen 2 — Satır-içi metrik (skaler korelasyonlu alt sorgu)

Bir listeye "yanına bir sayı" eklemek — her satır için bağlamsal bir metrik:

```sql
SELECT k.id, k.isim, k.soyisim, k.aktif,
  CASE WHEN NOT EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.kullanici_id=k.id)
       THEN 'hic siparis yok' ELSE 'siparis var' END AS siparis_durumu,
  CASE WHEN NOT EXISTS (SELECT 1 FROM egitim.yorumlar y WHERE y.kullanici_id=k.id)
       THEN 'hic yorum yok' ELSE 'yorum var' END AS yorum_durumu,
  (SELECT count(*) FROM egitim.adresler a WHERE a.kullanici_id=k.id) AS adres_adedi
FROM egitim.kullanicilar k WHERE k.rol='musteri' ORDER BY k.id;
```

```
 id |  isim  |  soyisim  | aktif | siparis_durumu  | yorum_durumu  | adres_adedi
----+--------+-----------+-------+-----------------+---------------+-------------
  4 | Mehmet | Demir     | t     | siparis var     | yorum var     |           2
  ...
 10 | Pasif  | Kullanici | f     | hic siparis yok | hic yorum yok |           0
(7 rows)
```

**Ne zaman skaler alt sorgu, ne zaman JOIN?** Az sayıda metrik ve okunabilirlik önceliğinde skaler alt sorgu nettir. Metrik sayısı artarsa ([M05](M05_aggregate_group_by.md) §11'in satıcı karnesi) her biri ayrı `SubPlan` olur — o zaman `LEFT JOIN ... GROUP BY` veya `LATERAL`'a ([M06b](M06b_set_lateral.md)) geç. Kural: **iki-üç metrik → skaler alt sorgu; daha fazlası → join tabanlı toplama.**

#### Desen 3 — "En büyük N" korelasyonla ([M06b](M06b_set_lateral.md)'ye köprü)

"Her müşterinin en pahalı siparişi":

```sql
SELECT s.id, s.kullanici_id, s.toplam_tutar FROM egitim.siparisler s
WHERE s.toplam_tutar = (SELECT max(s2.toplam_tutar) FROM egitim.siparisler s2 WHERE s2.kullanici_id=s.kullanici_id)
ORDER BY s.kullanici_id;
```

```
 id | kullanici_id | toplam_tutar
----+--------------+--------------
  2 |            4 |     75000.00
  3 |            5 |     55000.00
 10 |            6 |     38000.00
  ...
(6 rows)
```

Korelasyonlu alt sorgu "grup içi maksimum"u ifade eder. [M06b](M06b_set_lateral.md)'de `LATERAL` ile "her müşterinin en pahalı **3** siparişi" (grup başına N satır) yazacağız — skaler alt sorgunun yapamadığı iş. [M12](M12_window_functions.md)'de aynı problemi window function (`ROW_NUMBER() OVER (PARTITION BY ...)`) ile çözeceğiz; üç araç, üç okunabilirlik/performans dengesi.

---

### 11. MİNİ PROJE — Sessiz Müşteri Segmentasyonu

**Görev.** Pazarlama ekibi müşterileri etkinliklerine göre segmentlere ayırmak istiyor. Her müşteri (rol='musteri') için tek satır üret:
- Sipariş durumu (hiç sipariş yok / var)
- Yorum durumu (hiç yorum yok / var)
- Adres adedi
- **Segment etiketi:** "pasif" (ne sipariş ne yorum), "sessiz alıcı" (sipariş var, yorum yok), "aktif" (ikisi de var)

Doğal ilk deneme çoklu `LEFT JOIN` olurdu — ama [M05](M05_aggregate_group_by.md) §11'de bunun fan-out ürettiğini öğrendik. Burada **varlık** soruyoruz, sayı değil; o yüzden `EXISTS` doğru araç.

<details><summary>Referans çözüm ve doğrulanmış çıktı</summary>

```sql
SELECT k.id, k.isim, k.soyisim,
  (SELECT count(*) FROM egitim.adresler a WHERE a.kullanici_id=k.id) AS adres_adedi,
  CASE
    WHEN NOT EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.kullanici_id=k.id)
     AND NOT EXISTS (SELECT 1 FROM egitim.yorumlar   y WHERE y.kullanici_id=k.id)
      THEN 'pasif'
    WHEN NOT EXISTS (SELECT 1 FROM egitim.yorumlar y WHERE y.kullanici_id=k.id)
      THEN 'sessiz alici'
    ELSE 'aktif'
  END AS segment
FROM egitim.kullanicilar k
WHERE k.rol = 'musteri'
ORDER BY k.id;
```

Yapı `test_perf` benzeri ölçekte de doğru çalışır çünkü her `EXISTS` semi-join'e düzleşir ve fan-out üretmez. Segment mantığı **sıralı** `CASE`'e dayanır: önce en kısıtlı koşul (pasif = iki NOT EXISTS), sonra ara koşul (sessiz alıcı), en sonda varsayılan (aktif). Sıra bozulursa "sessiz alıcı" dalı "pasif"leri de yakalar.

**Doğrulama — her segmentin bağımsız sayımı:**

```sql
-- 7 musteriden: pasif=1 (Pasif), sessiz alici=0, aktif=6
SELECT count(*) FROM egitim.kullanicilar k WHERE k.rol='musteri'
  AND NOT EXISTS (SELECT 1 FROM egitim.siparisler s WHERE s.kullanici_id=k.id)
  AND NOT EXISTS (SELECT 1 FROM egitim.yorumlar y WHERE y.kullanici_id=k.id);  -- → 1
```

Seed veride tüm sipariş verenlerin yorumu da var, o yüzden "sessiz alıcı" segmenti bu veride **boş** — ama mantık doğru; farklı veride dolacaktır. (Bunu doğrulamak için bir müşterinin yorumunu geçici silip segmentin değiştiğini gözlemleyebilirsin — izole kopyada.)
</details>

**Teslim edilecekler:** (1) çalışan segmentasyon sorgusu, (2) her segmentin bağımsız `count` doğrulaması, (3) neden `LEFT JOIN` yerine `EXISTS` seçtiğinin fan-out gerekçesi, (4) `CASE` sırasının neden önemli olduğunun açıklaması.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M06a](../cevaplar/M06a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Şu iki sorgu farklı sayı döndürüyor. Neden, ve hangisi "kaç müşterinin siparişi var?" sorusunun doğru cevabı?
```sql
SELECT count(*) FROM egitim.kullanicilar WHERE id IN (SELECT kullanici_id FROM egitim.siparisler);
SELECT count(*) FROM egitim.siparisler;
```

**S2.** Bir meslektaşın "hiç adresi olmayan kullanıcılar" için şunu yazmış ve boş sonuç alıyor:
```sql
SELECT * FROM egitim.kullanicilar WHERE id NOT IN (SELECT adres_id FROM egitim.siparisler);
```
Hatayı **teşhis et** (neden boş?), iki farklı yolla düzelt, ve hangisini üretimde tercih edeceğini gerekçelendir.

**S3.** "Kendi ortalamasının üzerinde harcayan müşterileri" (müşteri bazında) listele. Bu neden korelasyonlu bir alt sorgu gerektirir — korelasyonsuz yazılabilir mi? Yaz ve çalıştır.

**S4.** Bu sorgu `test_m06.m_8000` üzerinde ~30 saniye sürüyor:
```sql
SELECT count(*) FROM test_m06.m_8000 m WHERE m.id NOT IN (SELECT musteri_id FROM test_perf.siparis);
```
Plandaki hangi düğüm ve hangi `loops` değeri darboğazı ele veriyor? Sorguyu **~4 milisaniyeye** düşür (yazımı değiştir) ve yeni planı göster. Bir de: `work_mem`'i 256MB yapmak bu `NOT IN`'i ne kadar iyileştirir, `NOT EXISTS` seviyesine iner mi? *(İpucu: ölçtüm — `work_mem` yazımı `hashed SubPlan`'e geçirip ~211 ms'ye indiriyor; ama bu hâlâ `NOT EXISTS`'in ~4 ms'sinin 50 katı. §9.1'e bak: parametre ayarı yazım hatasını kapatmaz.)*

**S5.** `5 IN (1, NULL)` sorgusu neden `TRUE` değil? `5 IN (5, NULL)` ne döndürür? İkisini de çalıştır ve üç değerli mantıkla açıkla.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Alt sorguyu üç konumda (SELECT/FROM/WHERE) doğru tiple yazarım | ☐ Evet ☐ Hayır | |
| Korelasyonlu ile korelasyonsuz alt sorguyu ayırt eder, hangisinin ne zaman gerektiğini bilirim | ☐ Evet ☐ Hayır | |
| `EXISTS`/`IN`/`= ANY` eşdeğerliğini ve olumsuz yöndeki NULL kırılmasını açıklarım | ☐ Evet ☐ Hayır | |
| `NOT IN` NULL tuzağını üç değerli mantıktan türetirim | ☐ Evet ☐ Hayır | |
| `NOT IN`'in performans felaketini `SubPlan`/`Materialize` üzerinden teşhis ederim | ☐ Evet ☐ Hayır | |
| Olumsuz üyelik için refleks olarak `NOT EXISTS` yazarım | ☐ Evet ☐ Hayır | |
| Planda `SubPlan` ile `InitPlan`'i, `Semi Join` ile `Anti Join`'i ayırırım | ☐ Evet ☐ Hayır | |
| Varlık için `count(*)>0` yerine `EXISTS` kullanmam gerektiğini bilirim | ☐ Evet ☐ Hayır | |
| `EXISTS` tabanlı blind injection oracle'ını kurar ve parametreli sorguyla kapatırım | ☐ Evet ☐ Hayır | |
| Üç motorun `NOT IN`/`ANY`/`ALL` desteğini ve tuzağın ortaklığını karşılaştırırım | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M06a — SUBQUERY: KORELASYON, EXISTS/IN, NOT IN NULL TUZAĞI
──────────────────────────────────────────────────────────────
Temel Kavram     : Alt sorgu = ifade konumunda sorgu. Korelasyon =
                   dış satır başına yeniden değerlendirme (ama planner
                   çoğu zaman join'e düzleştirir — "korelasyon=yavaş" folklor).

Semi/Anti-join   : EXISTS  → "var mı?" ilk eşleşmede durur (çoğaltmaz)
                   NOT EXISTS → "yok mu?" anti-join
                   JOIN'in aksine satır ÇOĞALTMAZ → M05 fan-out çözümü

Anahtar Sözdizimi:
  WHERE EXISTS (SELECT 1 FROM c WHERE c.a_id = a.id)
  WHERE NOT EXISTS (...)                      -- olumsuz üyelik: DAİMA bu
  WHERE x IN (SELECT ...)  ≡  = ANY  ≡  EXISTS
  (SELECT count(*) FROM ... WHERE = dis.k)    -- skaler korelasyonlu
  fiyat >= ALL (SELECT fiyat ...)             -- = MAX ([SQLite]'ta yok)

NOT IN TUZAĞI    : Alt sorguda TEK NULL → NOT IN HİÇBİR satır döndürmez.
                   x NOT IN (1,NULL) = x<>1 AND x<>NULL = ... AND UNKNOWN
                   Doğrusu: NOT EXISTS (NULL'a duyarsız).
                   Pozitif IN güvenli (OR zinciri, bir TRUE kurtarır).

Performans ikizi : Aynı NULL semantiği NOT IN'i anti-join'e çevrilemez
                   yapar → SubPlan+Materialize, loops=N → ~7000× yavaş.
                   NOT NULL kolon bile PG'de kurtarmaz; work_mem
                   hashed SubPlan'e geçirir ama Anti Join'i yenemez.

Plan okuma       : InitPlan → bir kez  ·  SubPlan → satır başına
                   Semi Join → EXISTS/IN  ·  Anti Join → NOT EXISTS
                   Filter: NOT(ANY(... SubPlan)) → NOT IN felaketi

Altın Kural      : Olumsuz üyelikte NOT EXISTS. NOT IN'i yalnızca
                   elle yazılmış, sabit, NULL'sız listede kullan.
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL 17 — Subquery Expressions (`EXISTS`, `IN`, `ANY`, `ALL`):** https://www.postgresql.org/docs/17/functions-subquery.html
- **PostgreSQL 17 — Subqueries (FROM ve scalar):** https://www.postgresql.org/docs/17/sql-expressions.html#SQL-SYNTAX-SCALAR-SUBQUERIES
- **PostgreSQL Wiki — `NOT IN` vs `NOT EXISTS`:** https://wiki.postgresql.org/wiki/Don%27t_Do_This#Don.27t_use_NOT_IN
- **PostgreSQL 17 — `EXPLAIN` (SubPlan/InitPlan):** https://www.postgresql.org/docs/17/using-explain.html
- **SQLite — `EXISTS`, `IN` operatörleri:** https://sqlite.org/lang_expr.html#the_in_and_not_in_operators
- **SQLite — Query Planner (`EXPLAIN QUERY PLAN`):** https://sqlite.org/eqp.html
- **MySQL 8.4 — Subqueries with `EXISTS`/`NOT EXISTS`:** https://dev.mysql.com/doc/refman/8.4/en/exists-and-not-exists-subqueries.html
- **MySQL 8.4 — Optimizing `IN`/`NOT IN` Subqueries:** https://dev.mysql.com/doc/refman/8.4/en/subquery-optimization.html
- **OWASP — Blind SQL Injection:** https://owasp.org/www-community/attacks/Blind_SQL_Injection

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde alt sorgunun **ifade konumunda bir sorgu** olduğunu, korelasyonun grup-içi bağlamı ifade ettiğini, ve `EXISTS`/`NOT EXISTS`'in JOIN'i çoğaltmadan varlık/yokluk sorduğunu kurduk. [M05](M05_aggregate_group_by.md)'in iki borcunu da ödedik: `EXISTS`'in mekanizması artık açık, ve satır-içi metrik deseni kuruldu.

Ama iki sınıra dayandık.

**Birincisi §10 Desen 3'te:** korelasyonlu alt sorgu "her müşterinin **en pahalı** siparişi"ni (grup başına **tek** satır) verebiliyor. Ya "her müşterinin en pahalı **3** siparişi" istersek? Skaler alt sorgu tek değer döndürür; grup başına N satır döndüremez. **`LATERAL`** tam da bunu yapar — dış satır başına çalışan ama **tablo** döndüren bir alt sorgu.

**İkincisi:** Bu modül boyunca hep **tek** sorgunun sonucunu süzdük. Ya iki ayrı sorgunun sonuçlarını **birleştirmek**, **kesiştirmek** veya **farkını almak** istersek — "hem sipariş hem yorum vermiş kullanıcılar" (kesişim), "sipariş vermiş ama yorum yapmamışlar" (fark)? Bunları `EXISTS` zinciriyle yazdık ama küme cebiri bunların **doğal dilidir**.

**[M06b](M06b_set_lateral.md) — SET Operatörleri (`UNION`/`INTERSECT`/`EXCEPT`) + `LATERAL`** her ikisini kurar. Orada `UNION` ile `UNION ALL` arasındaki tekilleştirme farkının ([M05](M05_aggregate_group_by.md)'in `count(DISTINCT)` dersine bağlanır) ve `LATERAL`'ın korelasyonlu alt sorguyu nasıl `FROM`'a taşıdığını göreceksin. [M07](M07_cte.md)'de tüm bu alt sorgular CTE'ye taşınıp okunabilir hâle gelecek.

**[M06b](M06b_set_lateral.md)'ye geçmeden SV4'ü tamamla.** Blind injection oracle'ını kendi elinle kurup parametreli sorguyla kapatmadan, "SQL injection = ' OR 1=1" klişesinin ötesine geçemezsin — ve `EXISTS`'in veri döndürmeden bilgi sızdırabildiğini görmeden §8'in savunma katmanları ezber kalır.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)

### ➡️ Sıradaki Modüller
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- `subquery`
- `EXISTS`
- `NOT EXISTS`
- [IN](../kavramlar/NOT_IN_Tuzagi.md)
- [NOT IN](../kavramlar/NOT_IN_Tuzagi.md)
- `ANY`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
