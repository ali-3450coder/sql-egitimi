---
id: M02
title: "SELECT Temelleri"
subtitle: "Filtre, Sıralama, NULL Semantiği, Üç Değerli Mantık"
phase: "Faz-1 Temel"
difficulty: başlangıç
motors: [postgresql, sqlite, mysql]
tags:
  - select
  - null
  - filtreleme
  - sıralama
  - üç-değerli-mantık
  - collation
  - case
prereqs: ["[[M01_iliskisel_model|M01]]"]
next: ["[[M03_join_turleri|M03]]"]
kavramlar: ["WHERE", "ORDER BY", "NULL", "COALESCE", "NULLIF", "IS DISTINCT FROM", "LIKE", "ILIKE"]
ozet: "Üç değerli mantık (TRUE/FALSE/UNKNOWN), NULL yayılması, NOT IN tuzağı, deterministik sayfalama."
type: modül
---

# MODÜL [M02](M02_select_temelleri.md): SELECT TEMELLERİ — FİLTRE, SIRALAMA, NULL SEMANTİĞİ
## Faz: Temel | Motor: PostgreSQL 17.10 · SQLite 3.52.0 | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M01](M01_iliskisel_model.md) (İlişkisel Model & Küme-Temelli Düşünme)
- **Sonraki:** [M03](M03_join_turleri.md) (Çoklu Tablo — JOIN Türleri ve Sözdizimi)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m02.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** mantıksal değerlendirme sırası, üç değerli mantık (TRUE/FALSE/UNKNOWN), NULL yayılması, `NOT IN` tuzağı, `COALESCE`/`NULLIF`/`IS DISTINCT FROM`, `LIKE`/`ILIKE`, collation, `ORDER BY` + `NULLS FIRST/LAST`, deterministik sayfalama, `CASE`

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** `SELECT`'in mantıksal değerlendirme sırasını (`FROM → WHERE → SELECT → ORDER BY → LIMIT`) ve `AND`/`OR`/`NOT` için üç değerli doğruluk tablolarını.
- **Anlar:** `WHERE`'in neden yalnızca `TRUE` geçirdiğini, `UNKNOWN`'ın neden `FALSE` gibi davranıp `FALSE` *olmadığını*.
- **Uygular:** `COALESCE`, `NULLIF`, `IS DISTINCT FROM` ve motor-taşınabilir NULL sıralama ifadeleriyle NULL-güvenli sorgu yazar.
- **Analiz eder:** `NOT IN` ile `NOT EXISTS`'in aynı niyeti ifade etmesine rağmen farklı sonuç *ve* farklı plan ürettiğini `EXPLAIN` ile gösterir.
- **Değerlendirir:** Tie-breaker'sız `LIMIT`/`OFFSET` sayfalamasının neden üretimde bozulduğunu, iki farklı planın aynı sorguya farklı satır döndürmesiyle yargılar.
- **Yeni durumda üretir:** Türkçe metin arayan, NULL'a dayanıklı, deterministik sayfalanan bir arama sorgusu tasarlar.

---

### 2. NEDEN BU MODÜL VAR?

Bir ekip, müşteri listesini sayfalayan bir yönetim paneli yazdı: `ORDER BY kayit_tarihi LIMIT 50 OFFSET ?`. Test ortamında kusursuz çalıştı. Üretimde destek ekibi "bazı müşteriler hiçbir sayfada görünmüyor, bazıları iki sayfada birden çıkıyor" diye bildirdi. Kimse tekrar üretemedi — çünkü hata verinin kendisinde değil, **aynı saniyede kaydolmuş müşterilerin sıralamasının garanti edilmemiş olmasındaydı.** Veritabanı plan değiştirdiğinde eşit satırların sırası da değişti; sayfa sınırında duran kayıtlar kaydı.

Aynı ekipte ikinci bir olay: "iptal edilmemiş siparişleri getir" sorgusu `WHERE durum NOT IN (SELECT durum FROM iptal_nedenleri)` olarak yazıldı. Alt sorguya bir gün bir `NULL` düştü ve sorgu **sessizce sıfır satır** döndürmeye başladı. Hata yok, uyarı yok, log yok.

İki olayın da kaynağı aynı: SQL'in NULL semantiği ve sıralama garantileri hakkında yanlış bir sezgi. Bu modül o sezgiyi gerçek çıktıyla değiştirir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Yazım sırası ≠ değerlendirme sırası

[M01](M01_iliskisel_model.md)'de planner'ın JOIN sırasını yeniden düzenlediğini gördük. Aynı şey sorgunun *maddeleri* için de geçerlidir. Yazdığın sıra:

```
SELECT → FROM → WHERE → GROUP BY → HAVING → ORDER BY → LIMIT
```

**Mantıksal** değerlendirme sırası ise:

```
FROM → WHERE → GROUP BY → HAVING → SELECT → ORDER BY → LIMIT
```

`SELECT` sondan ikincidir. Bunun doğrudan ve şaşırtıcı bir sonucu vardır: **`SELECT`'te tanımladığın alias'ı `WHERE`'de kullanamazsın**, çünkü `WHERE` çalıştığında o alias henüz yoktur. Ama `ORDER BY`'da kullanabilirsin, çünkü o `SELECT`'ten sonra çalışır (§5 Örnek 1-2 bunu kanıtlıyor).

Bu bir kaprisi değil, sıranın mantıksal zorunluluğudur.

#### 3.2 Üç değerli mantık — SQL'in en pahalı sessizliği

Çoğu dilde mantık iki değerlidir: `TRUE`, `FALSE`. SQL'de üç değer vardır: `TRUE`, `FALSE`, **`UNKNOWN`**.

`UNKNOWN`, NULL ile yapılan her karşılaştırmadan doğar. NULL "değer yok" demek değildir; **"değer bilinmiyor"** demektir. Bilinmeyen bir sayının 5'ten büyük olup olmadığı sorusunun cevabı `TRUE` de `FALSE` de değildir.

`AND` ve `OR` bu üçüncü değerle şöyle çalışır — sezgi şudur: *bilinmeyen bir bilgi sonucu değiştirebiliyorsa sonuç da bilinmezdir; değiştiremiyorsa bilinir.*

| a | b | a AND b | a OR b |
|---|---|---------|--------|
| TRUE | UNKNOWN | **UNKNOWN** | **TRUE** ← b ne olursa olsun sonuç TRUE |
| FALSE | UNKNOWN | **FALSE** ← b ne olursa olsun sonuç FALSE | **UNKNOWN** |

**Kritik kural:** `WHERE` yalnızca `TRUE` olan satırları geçirir. `FALSE` ve `UNKNOWN` **aynı şekilde elenir.** İşte tehlike burada: elenen satırın "koşulu sağlamadığı için mi" yoksa "bilinmediği için mi" elendiğini çıktıya bakarak ayırt edemezsin.

#### 3.3 NULL yayılır

NULL bir ifadeye girerse, ifadenin tamamı NULL olur:

```
NULL + 1     → NULL
'a' || NULL  → NULL
NULL = NULL  → NULL   (UNKNOWN — TRUE değil!)
NULL <> NULL → NULL
```

Son ikisi en çok tökezletendir: **NULL kendine bile eşit değildir.** Eşitlik "iki bilinmeyen aynı mı?" sorusuna dönüşür ve cevap bilinmez.

Bu kuralın önemli istisnaları vardır: `IS NULL`/`IS DISTINCT FROM` NULL'u sorgular, `coalesce` onu değiştirir, mantık işleçleri `NULL OR TRUE = TRUE` ve `NULL AND FALSE = FALSE` verir, `concat()` NULL'u boş metin sayar. En sık karşılaşılanı aggregate fonksiyonlardır: onlar NULL'u **atlar**. `avg()` NULL olmayanların ortalamasını verir — paydası satır sayısı değil, NULL olmayan değer sayısıdır (§5 Örnek 5).

#### 3.4 Sıralama bir garanti değil, bir talimattır

[M01](M01_iliskisel_model.md)'de "relation sırasızdır" dedik. `ORDER BY` bir sıra dayatır — ama **yalnızca belirttiğin sütunlar kadar.** Eşit değerli satırların kendi aralarındaki sırası tanımsızdır ve plan değiştiğinde değişir.

`LIMIT` bunu tehlikeli hale getirir: tanımsız sıranın ilk N'ini almak, tanımsız bir cevap almaktır. §5 Örnek 12 bunu aynı veri üzerinde iki farklı planla kanıtlıyor.

> **Anahtar sezgi:** NULL bir değer değil, bir *bilgi yokluğu*dur; onunla yapılan her karşılaştırma cevabı değil belirsizliği yayar. Ve `ORDER BY` yalnızca söylediğin kadar sıralar — söylemediğin yerde veritabanı özgürdür.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Üç değerli mantık ve NULL yayılımı ISO/IEC 9075'te tanımlıdır; bu modülde iki motorda da **birebir aynı** çıktığı doğrulanmıştır (§5 Örnek 4, 14). `NULLS FIRST/LAST` ve `IS DISTINCT FROM` da standarttır. Standardın **bırakmadığı** yer sıralama detayıdır: NULL'un varsayılan konumu ve collation implementasyona bırakılmıştır — farklar tam olarak orada çıkıyor.

#### 4.2 PostgreSQL Davranışı `[PostgreSQL]`

- `ORDER BY ... ASC` → **NULL'lar sona**; `DESC` → **NULL'lar başa**. Mantığı: NULL "en büyük" kabul edilir, `DESC` de bunu tersine çevirir.
- `LIKE` büyük/küçük harf **duyarlıdır**; duyarsız arama için `ILIKE` vardır. Veritabanı UTF-8 bir locale ile kurulduysa `ç/Ç`, `ş/Ş`, `ğ/Ğ`, `ö/Ö`, `ü/Ü` çiftlerini katlar (§5 Örnek 8). **Ama `ı/I` ve `i/İ` çiftlerini Türkçe kurala göre katlamaz:** Unicode varsayılanında `I`'nın küçüğü `i`'dir, bu yüzden `'ılık' ILIKE 'ILIK'` → `false`. Veritabanı `C` locale ile kurulduysa ASCII dışı hiçbir harf katlanmaz.
- `COLLATE` ile sorgu bazında sıralama kuralı değiştirilebilir (`"tr-TR-x-icu"`), veritabanı collation'ı `C.UTF-8` olsa bile.
- `NOT IN` planda `hashed SubPlan` olarak, `NOT EXISTS` `Hash Right Anti Join` olarak gerçekleşir (§5 Örnek 13) — anlamsal fark plana da yansır.

#### 4.3 SQLite Davranışı `[SQLite]`

- `ORDER BY ... ASC` → **NULL'lar başa**; `DESC` → **NULL'lar sona**. **PostgreSQL'in tam tersi** (§5 Örnek 14). SQLite `NULLS FIRST/LAST`'i 3.30'dan beri destekler, ama **MySQL desteklemez** (§4.4) — üç motorda çalışan yazım için §5 Örnek 14'e bak.
- `LIKE` varsayılan olarak büyük/küçük harf **duyarsızdır — ama yalnızca ASCII için.** `cigdem`/`CIGDEM` eşleşir, `çigdem`/`ÇIGDEM` eşleşmez (§5 Örnek 8). Türkçe uygulamada bu sessiz veri kaybıdır.
- ICU collation yoktur; sıralama kod noktası sırasındadır ve Türkçe karakterler `Z`'den sonraya düşer.
- Üç değerli mantık ve `NOT IN` tuzağı PostgreSQL ile **birebir aynıdır** — bunlar standart davranıştır.
- `avg()` kayan noktada döner; PostgreSQL `numeric` döndürür. Aynı veride son basamak farklıdır (§5 Örnek 14).

#### 4.4 MySQL Davranışı `[MySQL]`

✅ **DOĞRULANDI** — MySQL 8.4.10 LTS üzerinde gerçek motorda çalıştırıldı.

**Standart davranışlar PostgreSQL ile aynı:** üç değerli mantık (`1=NULL` → `NULL`, `NULL AND 0` → `0`, `NULL OR 1` → `1`), `NOT IN` tuzağı (`0` / `1` / `1`) ve aggregate'in NULL atlaması (`avg` = `1.8571`, yani 13/7).

**Fark 1 — NULL sıralama konumu SQLite gibi, PostgreSQL'in tersi:**

```sql
SELECT id, adres_id FROM siparisler ORDER BY adres_id LIMIT 5;
-- 5 NULL · 6 NULL · 7 NULL · 1 1 · 2 1     ← NULL'lar BAŞTA
SELECT id, adres_id FROM siparisler ORDER BY adres_id DESC LIMIT 5;
-- 10 3 · 4 3 · 9 2 · 3 2 · 8 1              ← NULL'lar SONDA
```

**Fark 2 — ⚠️ `NULLS FIRST`/`NULLS LAST` DESTEKLENMİYOR:**

```sql
SELECT id FROM siparisler ORDER BY adres_id NULLS LAST LIMIT 3;
-- ERROR 1064 (42000): You have an error in your SQL syntax ... near 'NULLS LAST LIMIT 3'
```

**Bu, §5 Örnek 14'teki taşınabilirlik tavsiyesini sınırlandırır.** Orada "`NULLS FIRST/LAST` yaz" demiştik; bu PostgreSQL ve SQLite için doğru, **MySQL için değil.** Üç motorda birden çalışan yazım şudur:

```sql
-- NULL'ları sona atmak, her üç motorda:
ORDER BY (adres_id IS NULL), adres_id, id
```

`adres_id IS NULL` ifadesi `0`/`1` üretir ve önce ona göre sıralanır. Çirkin ama taşınabilir.

**Fark 3 — `LIKE` harf duyarsız, üstelik Türkçe'de de doğru:**

```sql
SELECT (SELECT count(*) FROM urunler WHERE ad LIKE '%iphone%') AS kucuk,
       (SELECT count(*) FROM urunler WHERE ad LIKE '%iPhone%') AS dogru;
-- 1 | 1     ← ikisi de eşleşti (PostgreSQL'de 0 | 1)

SELECT ('çigdem' LIKE 'ÇIGDEM'), ('cigdem' LIKE 'CIGDEM'), ('şule' LIKE 'ŞULE');
-- 1 | 1 | 1     ← ÜÇÜ DE eşleşti
```

**Bu, üç motorluk tablonun en çarpıcı satırı.** Türkçe harf katlamada MySQL, SQLite'ın başarısız olduğu yerde başarılı:

| Motor | `iphone`/`iPhone` | `çigdem`/`ÇIGDEM` | `şule`/`ŞULE` |
|---|---|---|---|
| PostgreSQL `LIKE` | ❌ eşleşmez | ❌ | ❌ |
| PostgreSQL `ILIKE` (UTF-8 locale) | ✅ | ✅ | ✅ |
| SQLite `LIKE` | ✅ | **❌ eşleşmez** | **❌** |
| **MySQL `LIKE`** | ✅ | **✅** | **✅** |

Sebebi collation'dır: şema `utf8mb4_unicode_ci` ile kuruldu (`_ci` = case-insensitive) ve Unicode katlama kuralları ASCII ile sınırlı değil. MySQL'de harf duyarlılığı sütunun collation'ına bağlıdır — `utf8mb4_0900_as_cs` gibi bir collation seçilirse duyarlı hale gelir. Dikkat: `_ci` collation'lar çoğunlukla **aksan duyarsızdır** da (`c` = `ç`, `s` = `ş`); "cicek" araması "çiçek"i de bulur. Bu istenen davranış olmayabilir.

**Tablonun göstermediği tuzak — `ı/I` ve `i/İ`:** Üç motorun hiçbiri Türkçe'nin bu iki çiftini varsayılan ayarlarla doğru katlamaz. PostgreSQL'de `'ılık' ILIKE 'ILIK'` → `false`, çünkü Unicode varsayılanında `I` → `i`. Türkçe'ye özgü doğru katlama ancak Türkçe kurallı bir collation/locale (ör. PG'de ICU `tr-TR`, MySQL'de `utf8mb4_tr_0900_ai_ci`) ile gelir.

**Taşınabilir arama:** `lower(ad) LIKE lower('%metin%')` **yalnız ASCII harfler için** taşınabilirdir. SQLite'ın `lower()`'ı ASCII dışını hiç dönüştürmez: `lower('ÇIGDEM')` → `'Çigdem'`. Türkçe metinde üç motorda aynı davranan tek sağlam çözüm, aramayı **uygulama katmanında normalize edilmiş bir sütuna** taşımaktır (§10 Desen 3).

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

> **Ön bilgi — bu bölümde henüz öğretilmemiş araçlar geçiyor.** Örneklerin bazıları kavramı *göstermek* için ileride öğretilecek araçları kullanır. Şimdilik yalnız şu kadarını bil, ayrıntısı kendi modülünde:
> - `count(*)`, `sum`, `FILTER (WHERE ...)` — toplama ve koşullu toplama → [M05](M05_aggregate_group_by.md)
> - `GROUP BY` / `HAVING` — gruplama ve grup filtresi → [M05](M05_aggregate_group_by.md)
> - `VALUES (...)` — sabit satırlardan geçici tablo; `x::tip` — PostgreSQL tür dönüşümü (`CAST(x AS tip)` ile aynı) → [M01](M01_iliskisel_model.md)
> - `EXISTS (...)` / alt sorgu — "en az bir eşleşen satır var mı" → [M06a](M06a_subquery_exists.md)
> - `JOIN` → [M03](M03_join_turleri.md); `EXPLAIN` → [M04a](M04a_join_mekanigi.md) (101)
> Bu araçları **anlamadan** örneklerin sonucunu okuyabilirsin; yazmaları beklenmiyor.

> Tüm çıktılar `sql_egitim` (PostgreSQL 17.10) ve `seed/egitim.db` (SQLite 3.52.0) üzerinde **gerçekten çalıştırılmıştır.**

#### Örnek 1 — Alias `WHERE`'de kullanılamaz

```sql
SELECT fiyat * 1.20 AS kdvli FROM urunler WHERE kdvli > 50000;
```

```
ERROR:  column "kdvli" does not exist
LINE 1: SELECT fiyat * 1.20 AS kdvli FROM urunler WHERE kdvli > 5000...
                                                        ^
```

`WHERE` çalıştığında `SELECT` henüz değerlendirilmemiştir (§3.1). Alias yoktur.

#### Örnek 2 — Ama `ORDER BY`'da kullanılabilir

```sql
SELECT ad, fiyat * 1.20 AS kdvli FROM urunler ORDER BY kdvli DESC LIMIT 3;
```

```
         ad         |   kdvli
--------------------+------------
 MacBook Pro 14 inc | 90000.0000
 iPhone 15 Pro      | 66000.0000
 Dell XPS 15 Laptop | 54000.0000
(3 rows)
```

**Yorum:** Aynı alias biri hata veriyor, diğeri çalışıyor. Fark keyfî değil — `ORDER BY`, `SELECT`'ten *sonra* değerlendirilir. Değerlendirme sırasını bilmek bu iki davranışı ezberlemeyi gereksiz kılar.

Doğru çözüm ifadeyi tekrarlamaktır (`WHERE fiyat * 1.20 > 50000`) — aynı 3 satırı döndürür.

#### Örnek 3 — Üç değerli mantık doğruluk tablosu

```sql
SELECT a::text AS a, b::text AS b,
       (a AND b)::text AS "a AND b",
       (a OR  b)::text AS "a OR b",
       (NOT a)::text   AS "NOT a"
FROM (VALUES (true,true),(true,false),(true,NULL),
             (false,false),(false,NULL),(NULL,NULL)) AS t(a,b);
```

```
   a   |   b   | a AND b | a OR b | NOT a
-------+-------+---------+--------+-------
 true  | true  | true    | true   | false
 true  | false | false   | true   | false
 true  |       |         | true   | false
 false | false | false   | false  | true
 false |       | false   |        | true
       |       |         |        |
(6 rows)
```

*(boş hücre = NULL / UNKNOWN)*

**Yorum — iki satırı özellikle oku:**

- **`true AND NULL` → NULL**, ama **`true OR NULL` → true.** `OR`'da ilk operand `TRUE` ise ikincisinin ne olduğu sonucu değiştiremez; bilinmezlik yutulur.
- **`false AND NULL` → false**, ama **`false OR NULL` → NULL.** Simetrik durum.

Kural: *bilinmeyen bilgi sonucu değiştirebiliyorsa sonuç bilinmez; değiştiremiyorsa bilinir.* Ezber gerekmiyor.

#### Örnek 4 — `WHERE` `FALSE` ile `UNKNOWN`'ı ayırt etmez

```sql
SELECT count(*) FILTER (WHERE adres_id > 0)       AS kosul_true,
       count(*) FILTER (WHERE NOT (adres_id > 0)) AS kosul_false,
       count(*)                                   AS toplam
FROM siparisler;
```

```
 kosul_true | kosul_false | toplam
------------+-------------+--------
          7 |           0 |     10
```

**Yorum:** 7 satır `TRUE`, 0 satır `FALSE`, toplam 10. Kayıp 3 satır nerede? Onlar `UNKNOWN` — `adres_id` NULL olan siparişler. Ne `koşul` ne de `NOT koşul` onları yakalıyor. İki değerli mantıkta `X + NOT X = toplam` olurdu; SQL'de olmuyor. **Bu eşitliğin bozulması üç değerli mantığın imzasıdır.**

#### Örnek 5 — NULL yayılması ve `avg()` tuzağı

```sql
SELECT (NULL + 1) AS toplama, ('a' || NULL) AS birlestirme,
       (NULL = NULL)::text AS esitlik, (NULL <> NULL)::text AS esitsizlik;
```

```
 toplama | birlestirme | esitlik | esitsizlik
---------+-------------+---------+------------
         |             |         |
```

Dördü de NULL. **`NULL = NULL` bile NULL** — NULL kendine eşit değildir.

```sql
SELECT count(*) AS satir, count(adres_id) AS null_olmayan, sum(adres_id) AS toplam,
       avg(adres_id) AS ortalama_yanlis,
       sum(adres_id)::numeric / count(*) AS ortalama_10a_bolunmus
FROM siparisler;
```

```
 satir | null_olmayan | toplam |  ortalama_yanlis   | ortalama_10a_bolunmus
-------+--------------+--------+--------------------+-----------------------
    10 |            7 |     13 | 1.8571428571428571 |    1.3000000000000000
```

**Yorum:** `avg()` 13/**7** = 1.857 hesapladı, 13/**10** = 1.3 değil. Aggregate'ler NULL'u atlar; payda satır sayısı değil, **NULL olmayan değer sayısıdır.** "Ortalama sipariş tutarı" gibi bir metrikte bu fark, eksik veriyi görmezden gelerek ortalamayı sistematik olarak yukarı çeker. Hangisini istediğin bir iş kararıdır — ama bilmeden seçmek hatadır.

#### Örnek 6 — `NOT IN` tuzağı ★

Bu modülün en pahalı hatası.

```sql
SELECT
  (SELECT count(*) FROM adresler a
     WHERE a.id NOT IN (SELECT adres_id FROM siparisler))                        AS not_in_ham,
  (SELECT count(*) FROM adresler a
     WHERE a.id NOT IN (SELECT adres_id FROM siparisler WHERE adres_id IS NOT NULL)) AS not_in_null_suzulmus,
  (SELECT count(*) FROM adresler a
     WHERE NOT EXISTS (SELECT 1 FROM siparisler s WHERE s.adres_id = a.id))      AS not_exists;
```

```
 not_in_ham | not_in_null_suzulmus | not_exists
------------+----------------------+------------
          0 |                    1 |          1
```

Doğru cevap **1**'dir:

```sql
SELECT a.id, a.baslik, a.sehir FROM adresler a
WHERE NOT EXISTS (SELECT 1 FROM siparisler s WHERE s.adres_id = a.id);
```

```
 id | baslik |  sehir
----+--------+----------
  4 | Is     | Istanbul
(1 row)
```

**Mekanizma — neden 0 döndü?** `siparisler.adres_id` içinde 3 NULL var. `4 NOT IN (1, 2, 3, NULL)` ifadesi şuna açılır:

```
NOT (4 = 1 OR 4 = 2 OR 4 = 3 OR 4 = NULL)
NOT (FALSE OR FALSE OR FALSE OR UNKNOWN)
NOT (UNKNOWN)
UNKNOWN          → WHERE bunu eler
```

Bir tek NULL, **tüm sorgunun her satırını** eler. Hata yok, uyarı yok — sadece boş sonuç. §2'deki ikinci olay tam olarak buydu.

**Savunma:** `NOT IN` yerine `NOT EXISTS` kullan. `NOT EXISTS` satır *varlığını* sorar, değer karşılaştırması yapmaz; NULL'a bağışıktır. Alt sorguda NULL ihtimali varsa `NOT IN` her zaman yanlış araçtır.

#### Örnek 7 — NULL-güvenli araçlar

```sql
SELECT id, coalesce(adres_id, -1) AS coalesce_ile,
       nullif(durum, 'iptal')     AS nullif_ile,
       (adres_id IS DISTINCT FROM NULL) AS null_dan_farkli_mi
FROM siparisler ORDER BY id LIMIT 5;
```

```
 id | coalesce_ile |  nullif_ile   | null_dan_farkli_mi
----+--------------+---------------+--------------------
  1 |            1 | teslim_edildi | t
  2 |            1 | teslim_edildi | t
  3 |            2 | kargolandi    | t
  4 |            3 | odendi        | t
  5 |           -1 | beklemede     | f
(5 rows)
```

**Yorum:** `COALESCE` ilk NULL olmayanı döndürür (id=5'te `-1`). `NULLIF(a,b)` a=b ise NULL üretir — NULL *oluşturmak* için. `IS DISTINCT FROM` ise `=`'in NULL-güvenli halidir: `=` UNKNOWN döndürürken bu `TRUE`/`FALSE` döndürür (id=5 için `f`). Üçü birlikte NULL'la çalışmanın standart takımıdır.

#### Örnek 8 — `LIKE` ve Türkçe ★

```sql
-- [PostgreSQL]
SELECT (SELECT count(*) FROM urunler WHERE ad LIKE  '%iphone%') AS like_kucuk,
       (SELECT count(*) FROM urunler WHERE ad LIKE  '%iPhone%') AS like_dogru,
       (SELECT count(*) FROM urunler WHERE ad ILIKE '%iphone%') AS ilike_ile;
```

```
 like_kucuk | like_dogru | ilike_ile
------------+------------+-----------
          0 |          1 |         1
```

```sql
-- [SQLite] aynı sorgu
SELECT (SELECT count(*) FROM urunler WHERE ad LIKE '%iphone%') AS like_kucuk,
       (SELECT count(*) FROM urunler WHERE ad LIKE '%iPhone%') AS like_dogru;
```

```
like_kucuk  like_dogru
----------  ----------
         1           1
```

PostgreSQL `'%iphone%'` için **0** buldu; SQLite **1**. Aynı veri, aynı sorgu, zıt sonuç.

Şimdi asıl mesele — SQLite'ın duyarsızlığı **ASCII ile sınırlıdır:**

```sql
-- [SQLite]
SELECT ('çigdem' LIKE 'ÇIGDEM') AS c_cedilla_katlandi,
       ('cigdem' LIKE 'CIGDEM') AS ascii_c_katlandi,
       ('şule'   LIKE 'ŞULE')   AS s_cedilla_katlandi,
       ('sule'   LIKE 'SULE')   AS ascii_s_katlandi;
```

```
c_cedilla_katlandi  ascii_c_katlandi  s_cedilla_katlandi  ascii_s_katlandi
------------------  ----------------  ------------------  ----------------
                 0                 1                   0                 1
```

```sql
-- [PostgreSQL] ILIKE aynı testte
SELECT ('çigdem' ILIKE 'ÇIGDEM') AS c_cedilla, ('şule' ILIKE 'ŞULE') AS s_cedilla;
```

```
 c_cedilla | s_cedilla
-----------+-----------
 t         | t
```

**Yorum — Türkçe bir uygulama için kritik:** SQLite'ın `LIKE`'ı **yarı duyarsızdır.** `cigdem` yazan kullanıcı `CIGDEM` kaydını bulur; `çigdem` yazan `ÇIGDEM` kaydını **bulamaz.** Kullanıcı arama kutusuna "şule" yazdığında "ŞULE" kaydı dönmez — ve hiçbir hata oluşmaz, sonuç sadece eksiktir. İngilizce test verisiyle bu hata asla yakalanmaz.

PostgreSQL `ILIKE` bu iki durumu doğru katlar (UTF-8 locale'li veritabanında). Ama Türkçe'nin en tehlikeli çiftinde o da yanılır:

```sql
-- [PostgreSQL]
SELECT ('ılık' ILIKE 'ILIK') AS noktasiz_i, ('istanbul' ILIKE 'İSTANBUL') AS noktali_i;
```

```
 noktasiz_i | noktali_i
------------+-----------
 f          | t
```

`I`'nın Unicode varsayılan küçüğü `i`'dir, Türkçe'deki gibi `ı` değil. "ILIK" yazan kullanıcı "ılık" kaydını bulamaz.

**`lower()` taşınabilir mi?** Yalnız ASCII için. SQLite'ın `lower()`'ı ASCII dışındaki harflere dokunmaz:

```sql
-- [SQLite]
SELECT lower('ÇIGDEM') AS sonuc, lower('ÇIGDEM') LIKE lower('%çigdem%') AS eslesti;
```

```
sonuc   eslesti
------  -------
Çigdem  0
```

Yani `lower(ad) LIKE lower('%metin%')` Türkçe arama için üç motorda aynı sonucu **vermez**. Sağlam çözüm §10 Desen 3'te: yazma anında uygulama katmanında normalize edilmiş bir arama sütunu.

#### Örnek 9 — Collation: Türkçe sıralama

```sql
SELECT datcollate FROM pg_database WHERE datname = current_database();
```

```
 datcollate
------------
 C.UTF-8
```

```sql
CREATE TABLE test_m02.isimler (ad TEXT);
INSERT INTO test_m02.isimler VALUES
  ('Ali'),('Can'),('Cigdem'),('Çigdem'),('Zeynep'),('Ömer'),('Sule'),('Şule');
SELECT ad FROM test_m02.isimler ORDER BY ad;
```

```
   ad
--------
 Ali
 Can
 Cigdem
 Sule
 Zeynep
 Çigdem       ← Z'den SONRA
 Ömer
 Şule
(8 rows)
```

```sql
SELECT ad FROM test_m02.isimler ORDER BY ad COLLATE "tr-TR-x-icu";
```

```
   ad
--------
 Ali
 Can
 Cigdem
 Çigdem
 Ömer
 Sule
 Şule
 Zeynep
(8 rows)
```

**Yorum:** `C.UTF-8` collation karakterleri **kod noktası** sırasına göre dizer. `Ç` (U+00C7), `Z` (U+005A)'dan büyük olduğu için Türkçe karakterlerin tamamı listenin sonuna düşer. Kullanıcıya "alfabetik liste" diye sunulan şey Türkçe alfabede değildir.

`COLLATE "tr-TR-x-icu"` doğru sırayı verir: `C < Ç`, `O < Ö`, `S < Ş`. Bu, veritabanı collation'ını değiştirmeden **sorgu bazında** yapılabilir — mevcut sistemlerde en pratik çözüm budur.

`[SQLite]` SQLite'ta ICU eklentisi olmadan bu seçenek **yoktur**; aynı liste her zaman kod noktası sırasında gelir:

```
Ali · Can · Cigdem · Sule · Zeynep · Çigdem · Ömer · Şule
```

#### Örnek 10 — NULL'un `ORDER BY`'daki yeri `[PostgreSQL]`

```sql
SELECT id, adres_id FROM siparisler ORDER BY adres_id LIMIT 5;
```

```
 id | adres_id
----+----------
  8 |        1
  2 |        1
  1 |        1
  9 |        2
  3 |        2
```

```sql
SELECT id, adres_id FROM siparisler ORDER BY adres_id NULLS FIRST LIMIT 5;
```

```
 id | adres_id
----+----------
  6 |
  5 |
  7 |
  1 |        1
  2 |        1
```

```sql
SELECT id, adres_id FROM siparisler ORDER BY adres_id DESC LIMIT 5;
```

```
 id | adres_id
----+----------
  7 |
  5 |
  6 |
 10 |        3
  4 |        3
```

**Yorum:** PostgreSQL'de `ASC` → NULL'lar sona, `DESC` → NULL'lar başa. NULL "en büyük" muamelesi görür ve `DESC` bunu ters çevirir. `NULLS FIRST/LAST` ile bu davranış açıkça ezilebilir. ⚠️ Ama bu sözdizimi **MySQL'de yoktur**; üç motorda birden çalışan alternatif için Örnek 14'e bak.

#### Örnek 11 — Alias gölgelemesi tuzağı

```sql
SELECT id, coalesce(adres_id::text,'NULL') AS adres_id
FROM siparisler ORDER BY adres_id LIMIT 5;
```

```
 id | adres_id
----+----------
  8 | 1
  2 | 1
  1 | 1
  9 | 2
  3 | 2
```

**Yorum:** Burada `ORDER BY adres_id` **gerçek sütunu değil, çıktı alias'ını** sıraladı — yani `text` tipindeki `coalesce` sonucunu. Metin sıralamasında `'NULL'` dizgesi `'3'`ten sonra gelir, sayısal sıralama değil sözlük sıralaması uygulanır. `NULLS FIRST` eklesen bile etkisi olmaz, çünkü o sütunda artık gerçek NULL yoktur.

Bu tuzağı modülü hazırlarken **kendi testimde yaşadım**: `NULLS FIRST` çalışmıyor sandım, oysa yanlış sütunu sıralıyordum. Alias'a gerçek bir sütun adı vermek (`AS adres_id`) `ORDER BY`'ı sessizce yeniden yönlendirir. **Alias'lara sütun adlarından farklı isimler ver.**

#### Örnek 12 — `LIMIT` determinizmi ★

`durum` sütununda eşitlik var mı?

```sql
SELECT durum, count(*) FROM siparisler GROUP BY durum HAVING count(*) > 1;
```

```
     durum     | count
---------------+-------
 teslim_edildi |     5
```

5 satır eşit. Şimdi aynı sorguyu iki farklı planla çalıştıralım — `test_m02.sip` kopyası üzerinde:

```sql
-- Plan A: Sort ile
SELECT id FROM test_m02.sip ORDER BY durum LIMIT 6;
```

```
 id
----
  5
  9
  6
  3
  4
 10        ← 6. satır
```

```sql
-- Plan B: index taraması ile (aynı sorgu!)
CREATE INDEX ON test_m02.sip(durum);
SET enable_sort = off;
EXPLAIN (COSTS OFF) SELECT id FROM test_m02.sip ORDER BY durum LIMIT 6;
```

```
                 QUERY PLAN
---------------------------------------------
 Limit
   ->  Index Scan using sip_durum_idx on sip
```

```sql
SELECT id FROM test_m02.sip ORDER BY durum LIMIT 6;
```

```
 id
----
  5
  9
  6
  3
  4
  1        ← 6. satır DEĞİŞTİ
```

**Yorum — bu modülün en önemli kanıtı:** Aynı sorgu, aynı veri, aynı `ORDER BY`. Yalnızca plan değişti ve **6. satır `10`'dan `1`'e döndü.** Hiçbir kural ihlal edilmedi — `ORDER BY durum` yalnızca `durum`'a göre sıralama sözü verir; eşit satırların sırası hakkında hiçbir söz vermez.

Üretimde bu, §2'deki sayfalama hatasıdır: sayfa sınırındaki satır plan değişince kayar, kullanıcı bazı kayıtları hiç görmez, bazılarını iki kez görür.

**Çözüm — tie-breaker ekle:**

```sql
SELECT id, durum FROM siparisler ORDER BY durum, id LIMIT 6;
```

```
 id |     durum
----+---------------
  5 | beklemede
  9 | hazirlaniyor
  6 | iptal
  3 | kargolandi
  4 | odendi
  1 | teslim_edildi
```

**Kural:** `LIMIT`/`OFFSET` kullanan her sorgunun `ORDER BY`'ı, sonucu **tek bir sıraya** indirgemelidir. Pratikte: sıralama anahtarlarının sonuna benzersiz bir sütun (genelde birincil anahtar) ekle. Maliyeti sıfıra yakındır, alternatifi tekrar üretilemeyen üretim hatasıdır.

#### Örnek 13 — Plan farkı: `Sort` → top-N heapsort, `NOT IN` → `NOT EXISTS`

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF) SELECT id FROM siparisler ORDER BY toplam_tutar;
```

```
 Sort (actual rows=10 loops=1)
   Sort Key: toplam_tutar
   Sort Method: quicksort  Memory: 25kB
   ->  Seq Scan on siparisler (actual rows=10 loops=1)
```

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF) SELECT id FROM siparisler ORDER BY toplam_tutar LIMIT 3;
```

```
 Limit (actual rows=3 loops=1)
   ->  Sort (actual rows=3 loops=1)
         Sort Key: toplam_tutar
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Seq Scan on siparisler (actual rows=10 loops=1)
```

**Yorum:** `LIMIT` eklenince `Sort Method` **`quicksort`'tan `top-N heapsort`'a** geçti. Planner "hepsini sıralamama gerek yok, en küçük 3'ünü tutan bir heap yeter" dedi. `LIMIT` bir sonuç kırpıcı değil, **planner'a verilen bir bilgidir** — algoritmayı değiştirir.

Şimdi Örnek 6'daki iki sorgunun planları:

```sql
EXPLAIN (COSTS OFF) SELECT * FROM adresler a WHERE a.id NOT IN (SELECT adres_id FROM siparisler);
```

```
 Seq Scan on adresler a
   Filter: (NOT (ANY (id = (hashed SubPlan 1).col1)))
   SubPlan 1
     ->  Seq Scan on siparisler
```

```sql
EXPLAIN (COSTS OFF) SELECT * FROM adresler a WHERE NOT EXISTS (SELECT 1 FROM siparisler s WHERE s.adres_id = a.id);
```

```
 Hash Right Anti Join
   Hash Cond: (s.adres_id = a.id)
   ->  Seq Scan on siparisler s
   ->  Hash
         ->  Seq Scan on adresler a
```

**Yorum — [M01](M01_iliskisel_model.md)'in dersini keskinleştiren nokta:** [M01](M01_iliskisel_model.md) Örnek 10'da "yazım sırası planı değiştirmez" demiştik. Burada tam tersi görünüyor gibi — ama değil. Fark şu: [M01](M01_iliskisel_model.md)'deki iki sorgu **anlamsal olarak özdeşti**, bunlar değil. `NOT IN` NULL karşısında farklı sonuç veriyor (0 vs 1), dolayısıyla planner onları aynı sayamaz.

`NOT EXISTS` gerçek bir **anti-join**'e dönüştü — tek geçişte hash tabanlı, ölçeklenebilir. `NOT IN` ise NULL semantiğini korumak zorunda olduğu için `SubPlan` filtresine hapsoldu. Yani `NOT EXISTS` hem **doğru** hem **hızlıdır**; `NOT IN`'in bu senaryoda hiçbir avantajı yoktur.

**Kural:** Plan farkı gördüğünde önce "bu iki sorgu gerçekten aynı şeyi mi soruyor?" diye sor. Genelde cevap hayırdır ve fark oradadır.

#### Örnek 14 — SQLite karşılaştırması: nerede aynı, nerede zıt

```sql
-- [SQLite] NULL varsayılan konumu
SELECT id, ifnull(adres_id,'—') AS adres FROM siparisler ORDER BY adres_id LIMIT 5;
```

```
id  adres
--  -----
 5  —          ← NULL'lar BAŞTA (PostgreSQL'de sonda!)
 6  —
 7  —
 1      1
 2      1
```

```sql
SELECT id, ifnull(adres_id,'—') AS adres FROM siparisler ORDER BY adres_id DESC LIMIT 5;
```

```
id  adres
--  -----
 4      3          ← DESC'te NULL'lar SONDA (PostgreSQL'de başta!)
10      3
 3      2
 9      2
 1      1
```

```sql
-- [SQLite] üç değerli mantık ve NOT IN — PostgreSQL ile AYNI
SELECT (1=NULL) AS unknown_, (NULL AND 0) AS null_ve_false, (NULL OR 1) AS null_veya_true;
```

```
unknown_  null_ve_false  null_veya_true
--------  -------------  --------------
                      0               1
```

```
-- NOT IN tuzağı [SQLite]
not_in_ham  not_in_suzulmus  not_exists
----------  ---------------  ----------
         0                1           1
```

```
-- aggregate NULL atlama [SQLite]
satir  null_olmayan  toplam   ortalama_yanlis    ortalama_10a
   10             7      13  1.8571428571428572           1.3
```

**Karşılaştırma tablosu:**

| Davranış | PostgreSQL 17.10 | SQLite 3.52.0 | MySQL 8.4.10 LTS | Taşınabilir mi? |
|----------|------------------|---------------|--------------|-----------------|
| Üç değerli mantık | UNKNOWN | UNKNOWN | UNKNOWN | ✅ Aynı — standart |
| `NOT IN` + NULL | 0 satır | 0 satır | 0 satır | ✅ Aynı — standart tuzak |
| Aggregate NULL atlar | 13/7 | 13/7 | 13/7 | ✅ Aynı |
| `ORDER BY ASC` NULL | **sonda** | **başta** | **başta** | ❌ aşağıdaki ifadeyi kullan |
| `ORDER BY DESC` NULL | **başta** | **sonda** | **sonda** | ❌ Aynı şekilde |
| `NULLS FIRST/LAST` | ✅ | ✅ | **❌ sözdizimi hatası** | ❌ **taşınabilir değil** |
| `LIKE` harf duyarlılığı | **duyarlı** | ASCII'de duyarsız | **duyarsız** | ❌ ASCII'de `lower()`; Türkçe'de normalize sütun |
| Türkçe karakterde `LIKE` | `ILIKE` katlar (ı/I hariç) | **katlamaz** | **katlar** (aksanı da yok sayar) | ❌ Sessiz veri kaybı riski |
| `lower('Ç')` | `ç` (UTF-8 locale) | **`Ç`** (yalnız ASCII) | `ç` | ❌ |
| `ı`/`I` katlama | ❌ (`I`→`i`) | ❌ | ❌ (genel `_ci` collation'da) | ❌ Türkçe collation veya normalize sütun |
| Türkçe collation | `COLLATE "tr-TR-x-icu"` | **yok** | collation'a bağlı | ❌ Uygulama katmanı |
| `avg()` son basamağı | `...571` (numeric) | `...572` (real) | `1.8571` (decimal) | ⚠️ Kayan nokta |

**Yorum:** Standardın tanımladığı yerde (mantık, NULL, aggregate) **üç motor da birebir aynı.** Standardın implementasyona bıraktığı yerde (sıralama, collation, harf katlama) sistematik olarak farklı.

**⚠️ Önemli uyarı — `NULLS FIRST/LAST` taşınabilir değildir.** Sık duyulan "taşınabilir kod yazıyorsan `NULLS FIRST/LAST` yaz" tavsiyesi yanlıştır. MySQL'de denemek bunu **çürütür**: MySQL bu sözdizimini desteklemiyor (`ERROR 1064`). Üç motorda birden çalışan tek yazım şudur:

```sql
-- NULL'ları sona atmak — PostgreSQL, SQLite ve MySQL'de aynı sonuç:
SELECT id FROM siparisler ORDER BY (adres_id IS NULL), adres_id, id;
```

Üç motorda da çalıştırıldı, **birebir aynı**:

```
PostgreSQL : 1 2 8 3 9 4 10 5 6 7
SQLite     : 1 2 8 3 9 4 10 5 6 7
MySQL      : 1 2 8 3 9 4 10 5 6 7
```

`adres_id IS NULL` boolean `0`/`1` üretir; önce ona göre sıralandığı için NULL'lar sona düşer. Tie-breaker (`id`) hâlâ zorunludur (Örnek 12).

**⚠️ Bonus tuzak — MySQL türetilmiş tablodaki `ORDER BY`'ı atar.** Bu ifadeyi doğrularken önce şöyle test etmiştim:

```sql
SELECT group_concat(id) FROM (SELECT id FROM siparisler ORDER BY (adres_id IS NULL), adres_id, id) t;
```

PostgreSQL ve SQLite doğru sırayı verdi, MySQL **NULL'ları başa aldı**. Bir an ifadenin taşınabilir olmadığını sandım. Gerçek sebep farklıydı: MySQL, alt sorgudaki (derived table) `ORDER BY`'ı optimize edip **atıyor** — `EXPLAIN` çıktısında `filesort` yok, düz index taraması var. Doğrudan çalıştırınca üç motor da aynı sonucu verdi.

**Ders:** Alt sorguya `ORDER BY` yazıp dış sorgunun o sırayı koruyacağını varsayma. Sıralama **en dış sorguda** olmalıdır — bu, [M01](M01_iliskisel_model.md) §3.1'deki "relation sırasızdır" ilkesinin doğrudan bir sonucudur ve MySQL bunu en agresif uygulayan motordur.

**Türkçe `LIKE`'ta beklenmedik sıralama:** MySQL, SQLite'ın başarısız olduğu yerde başarılı — `'çigdem' LIKE 'ÇIGDEM'` MySQL'de `1`, SQLite'ta `0`. Yani "SQLite hoşgörülü, MySQL katı" gibi bir genelleme burada tersine dönüyor. Motor davranışı özellik bazında ölçülmelidir; genel karakter atfetmek yanıltır.

`avg()`'nin son basamağındaki `1` vs `2` farkı da [M01](M01_iliskisel_model.md)'de gördüğümüz `numeric` vs `real` ayrımının devamıdır — SQLite kayan noktada hesaplıyor.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

```sql
SELECT count(*) FILTER (WHERE adres_id > 0)       AS kosul_true,
       count(*) FILTER (WHERE NOT (adres_id > 0)) AS kosul_false,
       count(*)                                   AS toplam
FROM siparisler;
```

**Gözlem sorusu:** `kosul_true + kosul_false` neden `toplam`'a eşit değil? Eksik satırlar hangi mantıksal değere sahip ve bu, iki değerli mantıkta mümkün olur muydu?

#### SV2 — Modifiye Et & Hipotez Kur

Her biri için **çalıştırmadan önce** tahminini yaz:

```sql
-- (a) kaç satır?
SELECT count(*) FROM siparisler WHERE adres_id NOT IN (1, 2, NULL);
-- (b) kaç satır?
SELECT count(*) FROM siparisler WHERE adres_id IN (1, 2, NULL);
-- (c) (a) + (b) toplam 10 eder mi?
-- (d) NULL'u listeden çıkarınca (a) ve (b) nasıl değişir?
```

**Hipotez kontrolü:** (a) ve (b)'nin toplamı neden 10 değil? Örnek 4'teki `X + NOT X ≠ toplam` gözlemiyle aynı kök nedene mi dayanıyor?

#### SV3 — Sıfırdan Yaz

Her birini yaz, çalıştır, doğrula:

1. Adresi olmayan siparişlerin id'leri — `IS NULL` ile.
2. Hiç kullanılmamış adresleri bul. **`NOT IN` ile yaz, sonucu gör; sonra `NOT EXISTS` ile yaz.** İkisi neden farklı?
3. Ürünleri KDV'li fiyata göre azalan sırala, ilk 5'i al. `LIMIT` kullandığın için **tie-breaker eklemeyi unutma** — neden gerekli olduğunu bir cümleyle yaz.
4. Ürün adında büyük/küçük harf duyarsız "pro" araması yap — hem PostgreSQL hem SQLite'ta çalışacak **tek bir sorgu** yaz. (İpucu: `ILIKE` taşınabilir değil.)
5. `siparisler`'i `adres_id`'ye göre sırala; NULL'lar **her iki motorda da** sonda olsun.

#### SV4 — Üretim Senaryosu `[ZORUNLU]`

**Gereksinim:** Yönetim paneline "sipariş arama" ekranı yapılıyor. Gereksinimler:

- Kullanıcı bir metin girer; `durum` alanında **büyük/küçük harf duyarsız** aranır (Türkçe karakterler dahil).
- Sonuçlar **tutara göre azalan** sıralanır.
- Sayfa başına 3 kayıt, `LIMIT`/`OFFSET` ile sayfalanır.
- Adresi olmayan siparişler de **listede görünmelidir.**

**Görevler:**
1. Sorguyu yaz ve 1., 2., 3. sayfaları çalıştır. Hiçbir siparişin kaybolmadığını veya tekrar etmediğini **id'leri karşılaştırarak** doğrula.
2. Tie-breaker'ı hangi sütuna koydun ve neden o? Örnek 12'ye atıfla savun.
3. `EXPLAIN (ANALYZE)` al. `Sort Method` ne? `LIMIT`'i kaldırınca değişiyor mu? Neden?
4. Aynı sorguyu SQLite'ta çalıştır. **Değiştirmen gereken kaç yer var?** Her birini Örnek 14'teki tabloya bağla.
5. **Savun:** Bu ekran 2 milyon siparişe ölçeklenseydi `OFFSET 50000` neden sorun olurdu? (Cevabı [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)/[M17](M17_performans_tuning.md)'de derinleşecek — burada sezgini yaz.)

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — `NOT IN` ile NULL içerebilen alt sorgu ★

```sql
WHERE id NOT IN (SELECT adres_id FROM siparisler)   -- ❌ sessizce 0 satır
```

**Neden yanlış:** Tek bir NULL tüm sonucu `UNKNOWN` yapar (Örnek 6). **Kanıt:** `not_in_ham = 0`, doğru cevap `1`.

**Doğrusu:** `WHERE NOT EXISTS (SELECT 1 FROM siparisler s WHERE s.adres_id = a.id)` — hem doğru hem daha hızlı (Örnek 13: anti-join).

#### Tuzak 2 — Tie-breaker'sız `LIMIT`/`OFFSET` ★

```sql
ORDER BY durum LIMIT 6            -- ❌ 6. satır plana göre değişir
```

**Kanıt:** Örnek 12 — aynı sorgu iki planda `10` ve `1` döndürdü.

**Doğrusu:** `ORDER BY durum, id LIMIT 6`

#### Tuzak 3 — `avg()`'nin paydasını varsaymak

```sql
SELECT avg(adres_id) FROM siparisler;   -- ❌ 13/7, 13/10 değil
```

**Doğrusu:** Satır sayısına bölmek istiyorsan açıkça yaz: `sum(x)::numeric / count(*)`, ya da `avg(coalesce(x,0))`. Hangisini istediğin bir iş kararıdır.

#### Tuzak 4 — NULL varsayılan sıralamasına güvenmek

```sql
ORDER BY adres_id            -- ❌ PG'de NULL sonda, SQLite'ta başta
```

**Doğrusu:** `ORDER BY adres_id NULLS LAST` — niyetini yaz, varsayılana güvenme.

#### Tuzak 5 — Alias'a sütun adı vermek

```sql
SELECT coalesce(adres_id::text,'NULL') AS adres_id ... ORDER BY adres_id  -- ❌ alias gölgeler
```

**Kanıt:** Örnek 11 — sayısal değil metin sıralaması yapıldı, `NULLS FIRST` etkisiz kaldı.

**Doğrusu:** Alias'a farklı isim ver (`AS adres_gosterim`).

#### Tuzak 6 — `LIKE`'ın harf duyarlılığını taşınabilir sanmak

```sql
WHERE ad LIKE '%iphone%'   -- ❌ PG'de 0, SQLite'ta 1 satır
```

**Doğrusu:** ASCII metinde `WHERE lower(ad) LIKE lower('%iphone%')`. Türkçe harf içeren metinde bu da yetmez: SQLite'ta `lower()` yalnız ASCII'yi dönüştürür, `ı/I` hiçbir motorda varsayılan olarak doğru katlanmaz (Örnek 8). Türkçe arama için normalize edilmiş arama sütunu kullan (§10 Desen 3).

#### Tuzak 7 — `= NULL` ([M01](M01_iliskisel_model.md)'den devam)

`WHERE x = NULL` her zaman 0 satır. `IS NULL` kullan. Örnek 5: `NULL = NULL` bile NULL.

---

### 8. GÜVENLİK GÖZÜYLE

*(Faz profili: Temel → ★☆☆☆☆ — tohum; asıl işlem [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da.)*

Bu modülün güvenlikle bağı **`LIKE` ve kullanıcı girdisi** üzerindendir.

Arama kutusu, kullanıcı metnini doğrudan sorguya taşıyan en yaygın yüzeydir. İki ayrı risk vardır ve karıştırılmamalıdır:

**1. Enjeksiyon ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'nın konusu).** Metni string birleştirmeyle sorguya gömmek klasik açıktır. Savunma parametreli sorgudur — burada sadece ilkesini kuruyoruz:

```sql
-- ❌ uygulama katmanında: "... WHERE ad LIKE '%" + girdi + "%'"
-- ✅ parametreli:
SELECT * FROM urunler WHERE ad ILIKE '%' || $1 || '%';
```

**2. Joker karakter enjeksiyonu (daha az bilinen).** Parametreli sorgu kullansan bile, kullanıcının girdiği `%` ve `_` karakterleri hâlâ **joker olarak yorumlanır.** Bu bir enjeksiyon değil, bir **yetki sızıntısıdır** ve parametreli sorgu bunu çözmez.

Ölçüldü — kullanıcı arama kutusuna tek bir `%` yazıyor:

```sql
-- Girdi: '%'  → parametre olarak geçirilse bile joker kalır
SELECT count(*) FROM urunler WHERE ad LIKE '%' || '%' || '%';
--  10   ← TÜM tablo döndü
```

Savunma `ESCAPE` ile jokeri kaçırmaktır:

```sql
SELECT count(*) FROM urunler WHERE ad LIKE '%' || '\%' || '%' ESCAPE '\';
--  0    ← 'yüzde işareti içeren ürün' arandı, doğru sonuç

-- Normal arama bozulmuyor:
SELECT count(*) FROM urunler WHERE ad LIKE '%' || 'Pro' || '%' ESCAPE '\';
--  3
```

Uygulama katmanında kullanıcı girdisindeki `%`, `_` ve kaçış karakterinin kendisi escape edilmelidir.

Ayrıca bu modülün NULL dersinin doğrudan bir güvenlik sonucu var: **`NOT IN` tuzağı bir erişim kontrolü sorgusunda kullanılırsa sessizce boş küme döndürür.** "Yasaklı olmayan kayıtları getir" mantığı `NOT IN` ile yazılmışsa ve yasaklı listesine bir NULL düşerse, sorgu sıfır satır döner — bu *fail-closed* olduğu için şanslıyız. Ters kurulumda (`IN` ile "izinli olanlar") aynı NULL yanlış yöne çalışabilir. **Erişim kontrolü mantığını NULL'a duyarlı operatörlerle kurma.**

Deneyler yine `test_m02` izole şemasında yapıldı ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)).

---

### 9. PERFORMANS BOYUTU

*(Faz profili: Temel → ★☆☆☆☆)*

Bu modülde iki ölçülmüş performans dersi var.

**1. `LIMIT` algoritmayı değiştirir.** Örnek 13'te doğrulandı:

| Sorgu | Sort Method |
|-------|-------------|
| `ORDER BY toplam_tutar` | `quicksort  Memory: 25kB` |
| `ORDER BY toplam_tutar LIMIT 3` | `top-N heapsort  Memory: 25kB` |

`LIMIT` sonuç kırpıcı değil, planner'a verilen bilgidir. Tüm kümeyi sıralamak yerine N boyutunda bir heap tutulur. 10 satırda fark yok; milyonlarca satırda `LIMIT` olan ve olmayan sorgu farklı karmaşıklık sınıflarındadır.

**2. `NOT EXISTS` anti-join'e dönüşür, `NOT IN` dönüşemez.** Örnek 13'te doğrulandı:

| Sorgu | Plan |
|-------|------|
| `NOT IN (...)` | `Seq Scan` + `hashed SubPlan` filtresi |
| `NOT EXISTS (...)` | `Hash Right Anti Join` |

Anti-join tek geçişte hash tabanlı çalışır ve join algoritmalarının tamamından ([M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md)) yararlanır. `NOT IN` NULL semantiğini korumak zorunda olduğu için bu dönüşümü alamaz. **Yani `NOT EXISTS` tercihi doğruluk *ve* performans için aynı anda doğrudur** — nadir bir durum, çünkü genelde ikisi arasında ödünleşim olur.

**3. `OFFSET N` sunucunun N satırı üretip atmasını gerektirir — ölçüldü.**

`test_perf` tezgâhında (1M satır, `seed/perf_harness.sql`), her ölçüm `SET jit=off` ile:

```sql
SELECT id FROM test_perf.siparis ORDER BY tutar, id LIMIT 20 OFFSET <N>;
```

| `OFFSET` | Süre | Oran |
|---|---|---|
| 0 | 38.3 ms | 1× |
| 1.000 | 35.7 ms | ~1× |
| 50.000 | **178.0 ms** | 4.6× |
| 500.000 | **257.5 ms** | 6.7× |

Sonuç kümesi her seferinde **aynı 20 satır**, ama süre 6.7 kat artıyor. Çünkü `OFFSET 500000` beş yüz bin satırı sıralayıp üretip **çöpe atıyor**; sen yalnızca sonraki 20'sini alıyorsun.

**Keyset pagination** ([M17](M17_performans_tuning.md)'nin konusu) aynı işi sabit maliyetle yapar:

```sql
SELECT id FROM test_perf.siparis WHERE (tutar,id) > (500.00, 0) ORDER BY tutar, id LIMIT 20;
-- Execution Time: 32.5 ms   ← index YOKKEN bile OFFSET 500000'den 8 kat hızlı
```

Bu ölçümde `(tutar, id)` üzerinde index **yoktu**: plan yine `Seq Scan` + top-N sıralaması yaptı, ama 500 000 satırı üretip atmadığı için hızlandı. Keyset'in asıl gücü sıralama sütunlarına uyan bir index'le ortaya çıkar:

```sql
CREATE INDEX ON test_perf.siparis (tutar, id);
EXPLAIN (COSTS OFF)
SELECT id FROM test_perf.siparis WHERE (tutar,id) > (500.00, 0) ORDER BY tutar, id LIMIT 20;
-- Limit -> Index Scan using siparis_tutar_id_idx ... Index Cond: (ROW(tutar, id) > ROW(500.00, 0))
```

Fark şudur: `OFFSET` "kaçıncı satır" diye sorar ve saymak için hepsini üretir; keyset "hangi değerden sonrası" diye sorar ve uygun index varsa oradan doğrudan konumlanır. (SV4 sorusu 5 bunu soruyor.)

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — Deterministik sayfalama sözleşmesi

Her sayfalanan endpoint için değişmez kural:

```sql
SELECT id, durum, toplam_tutar
FROM siparisler
ORDER BY toplam_tutar DESC, id DESC   -- ← id tie-breaker
LIMIT 3 OFFSET 0;
```

Ekip kuralı olarak şöyle formüle edilir: *"`LIMIT` içeren hiçbir sorgu, `ORDER BY`'ının son elemanı benzersiz bir sütun olmadan merge edilemez."* Code review'da tek bakışta denetlenebilir ve §2'deki hata sınıfını tamamen kapatır.

#### Desen 2 — NULL'u iş anlamına çevirmek

Raporlarda NULL'u ham bırakmak son kullanıcıyı yanıltır. `COALESCE` ile anlamlandır:

```sql
SELECT id,
       coalesce(adres_id::text, 'Adres girilmemiş') AS adres_durumu,
       coalesce(nullif(durum,'iptal'), 'İPTAL EDİLDİ') AS durum_gosterim
FROM siparisler ORDER BY id;
```

**Ama dikkat:** Bunu `WHERE`'de değil `SELECT`'te yap. `WHERE coalesce(adres_id,-1) = -1` yazmak sütunu bir ifadeye sarar ve index kullanımını engeller ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)'da *sargability* olarak göreceğiz). Filtreleme için `IS NULL` kullan, sunum için `COALESCE`.

#### Desen 3 — Taşınabilir harf duyarsız arama

Örnek 8'in ortaya çıkardığı sorunun üretim çözümü:

```sql
-- ASCII arama terimleri için üç motorda aynı davranan taban
SELECT * FROM urunler WHERE lower(ad) LIKE lower('%pro%');
```

Bu taban yalnız ASCII harflerde güvenilir (Örnek 8). Türkçe metin için aşağıdaki normalize sütun deseni gerekir.

PostgreSQL'de bunu hızlandırmak için ifade index'i kurulur ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)). 200.000 satırlık bir tabloda ölçüldü:

```sql
CREATE INDEX ON test_m02_idx.urun (lower(ad));
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT id FROM test_m02_idx.urun WHERE lower(ad) = lower('Urun_12345');
```

```
Index Scan using urun_lower_idx on urun (actual rows=1 loops=1)
Execution Time: 0.047 ms
```

`Seq Scan` değil **`Index Scan`** — planner ifade index'ini tanıdı. Kritik nokta: index'teki ifade (`lower(ad)`) ile sorgudaki ifade **birebir aynı** olmalıdır; `upper(ad)` yazsaydın index kullanılmazdı.

**Türkçe için üç motorda aynı davranan çözüm — normalize arama sütunu.** Harf katlamayı veritabanına bırakma; uygulama katmanında Türkçe kurallarıyla yap ve sonucu ayrı bir sütunda sakla. Uygulama yazarken ve ararken **aynı** normalizasyonu uygular (ör. Python: `metin.replace('I','ı').replace('İ','i').lower()`; Java: `toLowerCase(Locale.forLanguageTag("tr"))`):

```sql
-- [PostgreSQL] — SQLite/MySQL'de aynı DDL çalışır (tip adları uyarlanarak)
CREATE TABLE test_m02.kisi (id INT PRIMARY KEY, ad TEXT NOT NULL, ad_arama TEXT NOT NULL);
INSERT INTO test_m02.kisi VALUES
  (1, 'ÇİĞDEM', 'çiğdem'),    -- ad_arama'yı uygulama doldurdu
  (2, 'ILIK',   'ılık'),
  (3, 'Şule',   'şule');
CREATE INDEX ON test_m02.kisi (ad_arama);
-- Kullanıcı "ŞULE" yazdı; uygulama aynı kuralla "şule" yaptı:
SELECT id, ad FROM test_m02.kisi WHERE ad_arama LIKE '%' || 'şule' || '%';
```

```
 id |  ad
----+------
  3 | Şule
```

Karşılaştırma artık yalnız bayt eşitliğine dayandığı için PostgreSQL, SQLite ve MySQL aynı sonucu verir. (MySQL'de bu sütunu `utf8mb4_bin` collation ile tanımla ki `_ci` collation'ın aksan katlaması araya girmesin.)

---

### 11. MİNİ PROJE

**Görev:** `egitim` şeması için **NULL-güvenli sipariş raporu** yaz.

Tek sorgu, şu sütunlarla, `siparisler` üzerinden:

| Sütun | Kural |
|-------|-------|
| `id` | — |
| `durum_grubu` | `CASE` ile: `teslim_edildi` → `tamamlandi`, `iptal` → `iptal`, diğer → `surecte` |
| `adres_durumu` | NULL ise `'Adres yok'`, değilse adres id'si |
| `tutar_bandi` | `CASE` ile: <5000 `düşük`, 5000–50000 `orta`, >50000 `yüksek` |

**Kurallar:**
- Sonuç `tutar_bandi`'na göre azalan, sonra `id`'ye göre artan sıralansın — **tie-breaker zorunlu.**
- Hiçbir satır NULL yüzünden kaybolmasın; sonuç **tam 10 satır** olmalı. (Bu senin doğrulama testin: 10'dan az geldiyse bir yerde NULL eliyorsun.)
- `EXPLAIN (ANALYZE)` al, `Sort Method`'u kaydet.
- Aynı sorguyu SQLite'ta çalıştır; değiştirmen gereken her yeri Örnek 14 tablosuna bağlayarak listele.

**Referans değer:** `CASE` gruplaması doğru çalışırsa `tamamlandi` grubunda 5 satır olmalı — Örnek 12'de doğrulandı.

**Teslim:** Çalışan SQL + gerçek çıktı + `EXPLAIN` + SQLite fark listesi.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M02](../cevaplar/M02_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. Aşağıdaki sorgu 0 satır döndürüyor ama `adresler`'de kullanılmamış bir adres var. Hatayı bul, `EXPLAIN` ile iki çözümün planını karşılaştır, hangisinin neden hem doğru hem hızlı olduğunu açıkla:
   ```sql
   SELECT * FROM adresler a WHERE a.id NOT IN (SELECT adres_id FROM siparisler);
   ```

2. `count(*) FILTER (WHERE x > 0)` ile `count(*) FILTER (WHERE NOT (x > 0))` toplamı neden satır sayısına eşit olmayabilir? İki değerli mantıkta bu mümkün olur muydu?

3. Bir meslektaşın `ORDER BY olusturma DESC LIMIT 20 OFFSET 40` ile sayfalıyor ve "bazı kayıtlar kayboluyor" diyor. Tabloda `olusturma` benzersiz değil. Teşhisi koy ve düzeltmeyi **çalıştırarak** kanıtla. (İpucu: Örnek 12'yi kendi verinde tekrarla.)

4. `SELECT fiyat*1.2 AS kdvli FROM urunler WHERE kdvli > 100` neden hata veriyor ama `ORDER BY kdvli` çalışıyor? Cevabını değerlendirme sırasıyla gerekçelendir.

5. Türkçe bir kullanıcı arama kutusuna `şule` yazıyor, veritabanında `ŞULE` kaydı var. Hangi motorda bulunur, hangisinde bulunmaz? **İkisinde de çalışan** bir sorgu yaz ve iki motorda da doğrula.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Mantıksal değerlendirme sırasını sayar, alias kuralını açıklarım | ☐ Evet ☐ Hayır | |
| `AND`/`OR` üç değerli doğruluk tablosunu ezbersiz türetirim | ☐ Evet ☐ Hayır | |
| `WHERE`'in `FALSE` ile `UNKNOWN`'ı ayırt etmediğini gösteririm | ☐ Evet ☐ Hayır | |
| `NOT IN` tuzağını mekanizmasıyla açıklar, `NOT EXISTS`'e çeviririm | ☐ Evet ☐ Hayır | |
| `COALESCE`/`NULLIF`/`IS DISTINCT FROM` arasında doğru seçim yaparım | ☐ Evet ☐ Hayır | |
| `avg()`'nin paydasının ne olduğunu bilir, gerekirse ezerim | ☐ Evet ☐ Hayır | |
| İki motorda NULL sıralama farkını bilir, `NULLS FIRST/LAST` yazarım | ☐ Evet ☐ Hayır | |
| Türkçe `LIKE`/collation tuzağını gösterir, taşınabilir çözüm yazarım | ☐ Evet ☐ Hayır | |
| Tie-breaker'sız `LIMIT`'in neden bozuk olduğunu **kanıtlarım** | ☐ Evet ☐ Hayır | |
| `Sort Method`'un `LIMIT` ile değiştiğini `EXPLAIN`'de gösteririm | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım; sayfalar arası kayıp/tekrar olmadığını doğruladım | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M02 — SELECT TEMELLERİ: FİLTRE, SIRALAMA, NULL SEMANTİĞİ
──────────────────────────────────────────────────────────
Temel Kavram     : NULL bir değer değil, bilgi yokluğudur.
                   Karşılaştırması UNKNOWN üretir ve WHERE
                   UNKNOWN'ı FALSE gibi sessizce eler.
Değerlendirme    : FROM → WHERE → GROUP BY → HAVING
                   → SELECT → ORDER BY → LIMIT
Anahtar Sözdizimi:
  WHERE x IS NULL / IS NOT NULL          -- asla = NULL
  WHERE NOT EXISTS (SELECT 1 ...)        -- asla NOT IN
  coalesce(x, varsayilan) / nullif(a,b)
  x IS DISTINCT FROM y                   -- NULL-güvenli =
  ORDER BY (x IS NULL), x, id            -- NULL konumu + tie-breaker
                                         -- (NULLS LAST MySQL'de YOK)
  lower(ad) LIKE lower('%metin%')        -- taşınabilir YALNIZ ASCII'de
  ad_arama LIKE '%normalize_metin%'      -- Türkçe: uygulama normalize eder
  ad COLLATE "tr-TR-x-icu"               -- Türkçe sıralama [PG]
Altın Kural      : LIMIT içeren her sorgunun ORDER BY'ı
                   sonucu TEK bir sıraya indirgemelidir.
Tuzak            : NOT IN + NULL = sessiz 0 satır ·
                   tie-breaker'sız LIMIT · avg() paydası ·
                   alias gölgelemesi · LIKE harf duyarlılığı
Motor Farkı      : ASC'te NULL → PG sonda / SQLite başta
                   LIKE → PG duyarlı / SQLite ASCII'de duyarsız
                   ('çigdem' vs 'ÇIGDEM' SQLite'ta EŞLEŞMEZ)
                   'ılık' ILIKE 'ILIK' → PG'de de false
──────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL 17 — Comparison Functions and Operators** (`IS DISTINCT FROM`, NULL davranışı): https://www.postgresql.org/docs/17/functions-comparison.html
- **PostgreSQL 17 — Pattern Matching (`LIKE`/`ILIKE`/`ESCAPE`):** https://www.postgresql.org/docs/17/functions-matching.html
- **PostgreSQL 17 — Sorting Rows (`ORDER BY`, `NULLS FIRST/LAST`):** https://www.postgresql.org/docs/17/queries-order.html
- **PostgreSQL 17 — `LIMIT` and `OFFSET`** (determinizm uyarısı resmî belgede): https://www.postgresql.org/docs/17/queries-limit.html
- **PostgreSQL 17 — Collation Support:** https://www.postgresql.org/docs/17/collation.html
- **SQLite — NULL Handling** (motor karşılaştırma tablosu): https://www.sqlite.org/nulls.html
- **SQLite — `LIKE` operatörü ve ASCII sınırı** (Örnek 8'in kaynağı): https://www.sqlite.org/lang_expr.html#like
- **SQLite — Datatypes / karşılaştırma ve sıralama:** https://www.sqlite.org/datatype3.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde tek tablo üzerinde σ (seçim) operatörünü üretim düzeyinde kullandık: filtreledik, NULL'a karşı savunduk, sıraladık, deterministik sayfaladık.

Ama iki kez sınırımıza çarptık. Örnek 6'da "kullanılmamış adresleri bul" sorusunu cevaplamak için `adresler` ve `siparisler` tablolarını **birlikte** düşünmek zorunda kaldık. Örnek 13'te `NOT EXISTS`'in planı `Hash Right Anti Join` çıktı — bir *join* algoritması, ama JOIN'i henüz öğrenmedik.

**[M03](M03_join_turleri.md) — Çoklu Tablo: JOIN Türleri ve Sözdizimi** bu boşluğu kapatır: `INNER`, `LEFT`, `RIGHT`, `FULL` ve [M01](M01_iliskisel_model.md)'de kardinalitesini hesapladığımız `CROSS JOIN`. Özellikle `LEFT JOIN` bu modülle doğrudan bağlantılıdır — çünkü eşleşme bulamadığında ürettiği şey **NULL**'dur ve buradaki her NULL kuralı orada tekrar geçerli olur.

[M03](M03_join_turleri.md)'e geçmeden SV4'ü tamamla: sayfalama hatasını kendi elinle üretip düzeltmeden, tie-breaker kuralı bir slogan olarak kalır.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M01 — İlişkisel Model & Küme-Temelli Düşünme](M01_iliskisel_model.md)

### ➡️ Sıradaki Modüller
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)

### 🗂️ Aynı Faz: Faz-1 Temel
- [M01 — İlişkisel Model & Küme-Temelli Düşünme](M01_iliskisel_model.md)

### 💡 Temel Kavramlar
- `WHERE`
- `ORDER BY`
- [NULL](../kavramlar/NULL_Semantigi.md)
- `COALESCE`
- `NULLIF`
- `IS DISTINCT FROM`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
