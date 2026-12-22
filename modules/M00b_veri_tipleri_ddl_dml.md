---
id: M00b
title: "Veri Tipleri, DDL ve DML"
subtitle: "Tablo Kur, Veri Yaz, Değiştir, Sil"
phase: "Faz-0 Hazırlık"
difficulty: başlangıç
motors: [postgresql, sqlite, mysql]
tags:
  - sql
  - başlangıç
  - ddl
  - dml
  - veri-tipleri
prereqs: ["[[M00_ilk_adim|M00]]"]
next: ["[[M01_iliskisel_model|M01]]"]
kavramlar: ["CREATE TABLE", "veri tipi", "INSERT", "UPDATE", "DELETE", "RETURNING", "ALTER TABLE", "CAST", "CASE", "COALESCE"]
ozet: "Tablo kurmak ve veriyi değiştirmek: tip seçimi (numeric vs float, timestamptz), INSERT/UPDATE/DELETE ... RETURNING, ALTER TABLE, CAST, CASE, metin/tarih fonksiyonları; SQLite tip esnekliği ve STRICT."
type: modül
---

# MODÜL [M00b](M00b_veri_tipleri_ddl_dml.md): VERİ TİPLERİ, DDL VE DML — TABLO KUR, VERİ YAZ
## Faz: Sıfır (Hazırlık) | Motor: PostgreSQL 17 · SQLite 3.46+ · MySQL 8.4 LTS | Süre: ~3 saat

---

### META
- **Bağımlılık:** [M00](M00_ilk_adim.md) (SELECT/FROM/WHERE/ORDER BY).
- **Sonraki:** [M01](M01_iliskisel_model.md) (İlişkisel Model & Küme-Temelli Düşünme)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m00b.sql` — boş `test_m00b` şemasını kurar. Tüm örnekler bu şemada çalışır; `egitim` şemasına yazılmaz.
- **Anahtar kavramlar:** DDL (`CREATE`/`ALTER`/`DROP`/`TRUNCATE`), DML (`INSERT`/`UPDATE`/`DELETE`), `RETURNING`, veri tipi, `numeric` vs `float`, `timestamptz`, `IDENTITY`, `DEFAULT`, `NOT NULL`, `CHECK`, `CAST`/`::`, `CASE`, `COALESCE`, `NULLIF`, metin ve tarih fonksiyonları, SQLite tip yakınlığı (affinity) ve `STRICT`
- **Mastery Gate:** Bu modülün sonunda [G0](../FINAL/G0_hazirlik.md) var.

> **Doğrulama durumu:** PostgreSQL çıktıları PGlite 0.3 (PostgreSQL 17.5) ile, SQLite çıktıları `sqlite3` 3.53 ile üretildi. MySQL blokları MySQL 8.4 dokümantasyonuna dayanır; bu modül için MySQL'de çalıştırılmadı.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** DDL (yapıyı tanımlar) ile DML'in (veriyi değiştirir) farkını; temel tipleri (`integer`, `bigint`, `numeric`, `text`, `boolean`, `date`, `timestamptz`).
- **Anlar:** Para için neden `float` değil `numeric` kullanıldığını; `timestamptz`'nin bir **an** sakladığını, `timestamp`'in ise saat dilimsiz bir duvar saati değeri olduğunu.
- **Uygular:** Kısıtlı bir tablo kurar; tek ve çok satırlı `INSERT`, koşullu `UPDATE`/`DELETE` yazar ve `RETURNING` ile etkilenen satırları görür.
- **Analiz eder:** Bir `INSERT`'in neden reddedildiğini (tip, `NOT NULL`, `CHECK`, taşma) hata mesajından bulur.
- **Değerlendirir:** `WHERE`'siz bir `UPDATE`'in riskini ve işlem içinde önce `SELECT`/`RETURNING` ile kontrol etmenin değerini.
- **Yeni durumda üretir:** Verilen bir gereksinimden ("ürünlerin fiyat bandını göster, stoksuzları sil") `CASE`'li bir rapor ve güvenli bir silme yazar.

---

### 2. NEDEN BU MODÜL VAR?

[M00](M00_ilk_adim.md) okumayı öğretti. Ama sonraki her modül bir noktada **tablo kurar ve veri yazar**: [M09](M09_veri_butunlugu.md) kısıt ihlali dener, [M13a](M13a_transaction_acid_izolasyon.md) iki oturumda `UPDATE` yarıştırır, tezgâh betikleri `CREATE TABLE ... INSERT ... SELECT` ile veri üretir. Bunları ilk kez orada görmek, asıl konuyu (kısıt, izolasyon) sözdizimi gürültüsüne gömer.

İkinci neden: **tip seçimi geri dönüşü pahalı bir karardır.** `0.1 + 0.2 ≠ 0.3` hatası, saat dilimi kayması, 2 147 483 647'de taşan bir `integer` kimlik — bunların hepsi üretimde aylar sonra fark edilir ve düzeltmesi veri göçü gerektirir. Bu modül bu hataları ilk günden, küçük bir tabloda yaptırır.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Üç komut ailesi

| Aile | Ne yapar | Komutlar |
|---|---|---|
| **DDL** (Data Definition) | Yapıyı tanımlar: tablo, sütun, kısıt | `CREATE`, `ALTER`, `DROP`, `TRUNCATE` |
| **DML** (Data Manipulation) | Satırları ekler, değiştirir, siler | `INSERT`, `UPDATE`, `DELETE` (ve `MERGE`, [M09b](M09b_upsert_merge_json.md)) |
| **DQL** (Query) | Okur | `SELECT` ([M00](M00_ilk_adim.md)) |

`SELECT` tabloyu değiştirmez; DML değiştirir. Bu yüzden DML'i her zaman **önce aynı `WHERE` ile bir `SELECT`** olarak dene: "hangi satırlar etkilenecek?"

#### 3.2 Tip bir sözleşmedir

Bir sütunun tipi, o sütuna **ne yazılabileceğini** ve onunla **hangi işlemlerin** yapılabileceğini belirler. PostgreSQL ve MySQL tipi zorlar: `integer` sütuna `'abc'` yazılamaz. SQLite varsayılan olarak zorlamaz — tip yalnız bir **eğilimdir** (affinity); `STRICT` tablolar bunu kapatır (Örnek 15).

#### 3.3 Temel tip seçimi

| Veri | Seç | Kaçın | Neden |
|---|---|---|---|
| Kimlik | `bigint GENERATED ALWAYS AS IDENTITY` | `integer` (büyüyecek tabloda), `serial` | `integer` 2 147 483 647'de taşar (Örnek 13); `IDENTITY` standarttır |
| Para | `numeric(12,2)` | `float`/`real`/`double` | İkili kayan nokta 0.1'i tam temsil edemez (Örnek 2) |
| Adet | `integer` | `numeric` | Hız ve açıklık |
| Metin | `text` (PG), `varchar(n)` yalnız gerçek iş kuralıysa | `char(n)` | PG'de `text` ve `varchar` aynı performanstadır; `char(n)` boşlukla doldurur |
| Evet/hayır | `boolean` | `'E'/'H'` metni | Geçersiz değeri tip reddeder |
| Tarih | `date` | metin `'15.01.2026'` | Metin sıralaması ve aritmetiği yanlıştır |
| An (olay zamanı) | `timestamptz` | `timestamp` | Saat dilimi değiştiğinde anlam kaybolmaz (Örnek 12) |

---

### 4. TEKNİK DERİNLİK

#### 4.1 `CREATE TABLE` anatomisi

```
CREATE TABLE ad (
  sütun  tip  [NOT NULL] [DEFAULT ifade] [CHECK (koşul)] [PRIMARY KEY | UNIQUE] [REFERENCES ...],
  ...
  [tablo düzeyi kısıtlar]
);
```

Kısıtların derinliği [M09](M09_veri_butunlugu.md)'da. Burada yalnız dördü: `NOT NULL` (boş olamaz), `DEFAULT` (verilmezse bu değer), `CHECK` (koşul doğru ya da NULL olmalı), `PRIMARY KEY` (benzersiz + `NOT NULL`).

#### 4.2 `RETURNING`

PostgreSQL ve SQLite (3.35+) `INSERT`/`UPDATE`/`DELETE`'in sonuna `RETURNING sütunlar` eklemeye izin verir: etkilenen satırlar bir `SELECT` sonucu gibi geri döner. Üretilen kimliği öğrenmenin ve "ne değişti?" sorusunu aynı ifadede cevaplamanın en güvenilir yolu budur. **MySQL 8.4'te `RETURNING` yok**: kimlik için `LAST_INSERT_ID()`, değişen satırlar için ayrı bir `SELECT` gerekir.

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18'de `RETURNING` eski ve yeni değerleri birlikte döndürebilir: `UPDATE ... RETURNING old.fiyat, new.fiyat`. Ayrıca zaman sıralı UUID üreten `uuidv7()` ve varsayılanı sanal (`VIRTUAL`) olan üretilmiş sütunlar geldi. Bu modüldeki örnekler PG 17'dendir; PG 17'de eski değeri görmek için `UPDATE ... FROM` ile önceki satırı birleştirmek ya da tetikleyici gerekir.

#### 4.3 Örtük ve açık dönüşüm

`CAST(ifade AS tip)` standarttır; `ifade::tip` PostgreSQL kısaltmasıdır. Dönüşüm başarısızsa PostgreSQL **hata verir**; SQLite sessizce `0` ya da baştaki sayıyı üretir; MySQL uyarıyla `0` üretir (strict modda `INSERT`'te hata). "Sessiz dönüşüm" en sinsi hata kaynaklarından biridir.

#### 4.4 Motor farkları (özet)

| Konu | PostgreSQL 17 | SQLite 3.46+ | MySQL 8.4 |
|---|---|---|---|
| Otomatik kimlik | `GENERATED ... AS IDENTITY` | `INTEGER PRIMARY KEY` (rowid) | `AUTO_INCREMENT` |
| `RETURNING` | ✅ | ✅ (3.35+) | ❌ → `LAST_INSERT_ID()` |
| `7 / 2` | `3` (tamsayı bölme) | `3` | `3.5000` (`DIV` tamsayı bölme) |
| Tip zorlaması | Katı | Esnek; `STRICT` ile katı | Katı (`sql_mode` STRICT varsayılan) |
| `'abc'` → integer | Hata | `0` | Uyarı/`0`, strict `INSERT`'te hata |
| `boolean` | Gerçek tip | `0/1` tamsayı | `TINYINT(1)` takma adı |
| `timestamptz` | ✅ | Yok (metin/sayı saklanır) | `TIMESTAMP` (UTC'ye çevirir), `DATETIME` (çevirmez) |
| `||` | Metin birleştirme | Metin birleştirme | Varsayılan `OR` (!) → `CONCAT()` kullan |
| `upper('ç')` | Yerel ayara göre `Ç` | Yalnız ASCII (`ç` kalır) | Collation'a göre |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Tüm PostgreSQL örnekleri `test_m00b` şemasında çalışır (`SET search_path = test_m00b, egitim, public;`).

#### Örnek 1 — İlk tablonu kur

```sql
CREATE TABLE urun_taslak (
  id       integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ad       text          NOT NULL,
  fiyat    numeric(10,2) NOT NULL CHECK (fiyat >= 0),
  stok     integer       NOT NULL DEFAULT 0,
  aktif    boolean       NOT NULL DEFAULT true,
  eklendi  timestamptz   NOT NULL DEFAULT now()
);
```
```
CREATE TABLE
```

**Yorum:** `numeric(10,2)`: toplam 10 basamak, 2'si virgülden sonra → en büyük değer 99 999 999.99. `GENERATED ALWAYS AS IDENTITY`: kimliği veritabanı üretir; elle değer yazmayı reddeder (Örnek 5). Bu örnekte kimlik bilerek `integer` — Örnek 13'te sınırını göreceksin.

#### Örnek 2 — Para neden `float` değil

```sql
SELECT 0.1::float8 + 0.2::float8 = 0.3::float8 AS float_esit,
       0.1::numeric + 0.2::numeric = 0.3::numeric AS numeric_esit,
       0.1::float8 + 0.2::float8 AS float_toplam;
```
```
 float_esit | numeric_esit |    float_toplam
------------+--------------+---------------------
 f          | t            | 0.30000000000000004
```

**Yorum:** `float8` ikili (base-2) kesir saklar; 0.1'in ikili açılımı sonsuzdur ve kesilir. Bir milyon satırlık toplamda bu kuruş farkları birikir ve "muhasebe tutmuyor" hatası olur. `numeric` ondalık basamakları tam saklar. SQLite'ta da `0.1 + 0.2 = 0.3` → `0` (yanlış) döner.

#### Örnek 3 — `INSERT ... RETURNING`

```sql
INSERT INTO urun_taslak (ad, fiyat) VALUES ('Kalem', 12.50)
RETURNING id, ad, stok, aktif;
```
```
 id |  ad   | stok | aktif
----+-------+------+-------
  1 | Kalem |    0 | t
```

**Yorum:** Yalnız `ad` ve `fiyat` verildi; `id` kimlikten, `stok` ve `aktif` `DEFAULT`'tan geldi. `RETURNING` bunu ayrı bir sorgu olmadan gösterdi.

#### Örnek 4 — Çok satırlı `INSERT`

```sql
INSERT INTO urun_taslak (ad, fiyat, stok)
VALUES ('Defter', 45, 10), ('Silgi', 7.25, 100), ('Cetvel', 19.90, 0)
RETURNING id, ad;
```
```
 id |   ad
----+--------
  2 | Defter
  3 | Silgi
  4 | Cetvel
```

**Yorum:** Tek ifade, tek gidiş-dönüş, tek işlem: ya üçü de eklenir ya hiçbiri. Döngüde tek tek `INSERT` etmekten hem hızlı hem güvenlidir.

#### Örnek 5 — Reddedilen `INSERT`'leri okumak (kasıtlı hatalar)

```sql
INSERT INTO urun_taslak (ad, fiyat) VALUES ('Bozuk', -5);
```
```
ERROR:  new row for relation "urun_taslak" violates check constraint "urun_taslak_fiyat_check"
```
```sql
INSERT INTO urun_taslak (id, ad, fiyat) VALUES (99, 'Elle', 1);
```
```
ERROR:  cannot insert a non-DEFAULT value into column "id"
```
```sql
INSERT INTO urun_taslak (ad, fiyat) VALUES ('Pahali', 123456789.00);
```
```
ERROR:  numeric field overflow
```

**Yorum:** Üç farklı koruma: `CHECK` (iş kuralı), `GENERATED ALWAYS` (kimliği uygulama uyduramaz), `numeric(10,2)` (hassasiyet sınırı). Her hata mesajı **hangi** kuralın çiğnendiğini söyler — mesajı okumadan "SQL çalışmadı" deme.

#### Örnek 6 — Yuvarlama sessizdir

```sql
INSERT INTO urun_taslak (ad, fiyat) VALUES ('Yuvarlanan', 3.14159) RETURNING fiyat;
```
```
 fiyat
-------
  3.14
```

**Yorum:** Ölçek (virgülden sonraki basamak) aşılırsa PostgreSQL **hata vermez, yuvarlar**. Taşma (Örnek 5) hata, yuvarlama sessiz — asimetriyi bil.

#### Örnek 7 — `UPDATE ... RETURNING`

```sql
UPDATE urun_taslak SET stok = stok + 5 WHERE ad = 'Cetvel' RETURNING id, ad, stok;
```
```
 id |   ad   | stok
----+--------+------
  4 | Cetvel |    5
```

**Yorum:** `stok = stok + 5` sağ tarafta **eski** değeri okur. Bu atomik bir artırmadır: önce okuyup uygulamada toplayıp sonra yazmaktan farklı olarak araya başka bir işlem giremez ([M13a](M13a_transaction_acid_izolasyon.md)).

#### Örnek 8 — `WHERE`'siz `UPDATE` ve geri alma

```sql
BEGIN;
UPDATE urun_taslak SET fiyat = 0;          -- WHERE unutuldu!
SELECT count(*) AS sifirlanan FROM urun_taslak WHERE fiyat = 0;
```
```
UPDATE 5
 sifirlanan
------------
          5
```
```sql
ROLLBACK;
SELECT ad, fiyat FROM urun_taslak ORDER BY id;
```
```
     ad     | fiyat
------------+-------
 Kalem      | 12.50
 Defter     | 45.00
 Silgi      |  7.25
 Cetvel     | 19.90
 Yuvarlanan |  3.14
```

**Yorum:** `UPDATE 5` — tablonun tamamı. `BEGIN` ile açılmış bir işlem içinde olduğun için `ROLLBACK` her şeyi geri aldı. `BEGIN` olmadan psql her ifadeyi hemen kalıcı yapar (autocommit) ve geri dönüş yedekten olur. Kural: elle yazılan her `UPDATE`/`DELETE` → `BEGIN`, ifade, etkilenen satır sayısını kontrol, sonra `COMMIT` ya da `ROLLBACK`.

#### Örnek 9 — `DELETE ... RETURNING`

```sql
DELETE FROM urun_taslak WHERE stok = 0 RETURNING id, ad;
```
```
 id |     ad
----+------------
  1 | Kalem
  6 | Yuvarlanan
```

**Yorum:** Silinen satırları görmek, "ne sildim?" sorusunu iz bırakmadan cevaplar. Gerçek sistemlerde `RETURNING`'in çıktısı bir arşiv tablosuna yazılabilir ([M07](M07_cte.md)'deki veri değiştiren CTE).

#### Örnek 10 — `ALTER TABLE`

```sql
ALTER TABLE urun_taslak ADD COLUMN barkod text;
ALTER TABLE urun_taslak RENAME COLUMN stok TO stok_adedi;
SELECT column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'test_m00b' AND table_name = 'urun_taslak'
ORDER BY ordinal_position;
```
```
 column_name |        data_type         | is_nullable | column_default
-------------+--------------------------+-------------+----------------
 id          | integer                  | NO          |
 ad          | text                     | NO          |
 fiyat       | numeric                  | NO          |
 stok_adedi  | integer                  | NO          | 0
 aktif       | boolean                  | NO          | true
 eklendi     | timestamp with time zone | NO          | now()
 barkod      | text                     | YES         |
```

Mevcut satırları olan bir tabloya `NOT NULL` sütun eklemek (kasıtlı hata):
```sql
ALTER TABLE urun_taslak ADD COLUMN kategori text NOT NULL;
```
```
ERROR:  column "kategori" of relation "urun_taslak" contains null values
```
```sql
ALTER TABLE urun_taslak ADD COLUMN kategori text NOT NULL DEFAULT 'genel';
SELECT ad, kategori FROM urun_taslak ORDER BY id;
```
```
   ad   | kategori
--------+----------
 Defter | genel
 Silgi  | genel
 Cetvel | genel
```

**Yorum:** Yeni sütun mevcut satırlarda NULL olurdu; `NOT NULL` buna izin vermez. `DEFAULT` verilince mevcut satırlar o değeri alır (PostgreSQL 11+ bunu tabloyu yeniden yazmadan yapar). Canlı sistemde sütun eklemenin, kaldırmanın ve tip değiştirmenin güvenli adımları [M08b](M08b_er_tasarim_migration.md)'de.

#### Örnek 11 — `CAST` ve dönüşüm hatası

```sql
SELECT '42'::integer + 1 AS cast_kisa,
       CAST('2026-01-15' AS date) + 30 AS otuz_gun_sonra,
       CAST(3.7 AS integer) AS yuvarla,
       3.7::numeric::text || ' TL' AS metin;
```
```
 cast_kisa | otuz_gun_sonra | yuvarla | metin
-----------+----------------+---------+--------
        43 | 2026-02-14     |       4 | 3.7 TL
```
```sql
SELECT CAST('abc' AS integer);      -- kasıtlı hata
```
```
ERROR:  invalid input syntax for type integer: "abc"
```

**Yorum:** `date + integer` = gün ekler. `CAST(3.7 AS integer)` **yuvarlar** (4), kesmez — kesmek için `trunc()`. PostgreSQL geçersiz dönüşümde durur; aynı ifade SQLite'ta `0` döndürür (Örnek 15).

#### Örnek 12 — Bölme ve sayı tipleri

```sql
SELECT 7 / 2 AS tam_bolme, 7 % 2 AS kalan, 7 / 2.0 AS ondalik,
       7::numeric / 2 AS numeric_bolme, round(10::numeric / 3, 2) AS yuvarlanmis;
```
```
 tam_bolme | kalan |      ondalik       |   numeric_bolme    | yuvarlanmis
-----------+-------+--------------------+--------------------+-------------
         3 |     1 | 3.5000000000000000 | 3.5000000000000000 |        3.33
```

**Yorum:** İki tamsayının bölümü tamsayıdır: `7 / 2 = 3`. Ortalama ya da oran hesaplarken bir tarafı `numeric`'e çevirmezsen sonuç sessizce kesilir. MySQL'de `7 / 2` = `3.5000` — aynı sorgu iki motorda farklı sonuç verir.

#### Örnek 13 — Taşma ve uzunluk sınırları (kasıtlı hatalar)

```sql
SELECT 2147483647::integer + 1;
```
```
ERROR:  integer out of range
```
```sql
SELECT 'Çok uzun bir ad'::varchar(5) AS kesilir;
```
```
 kesilir
---------
 Çok u
```
```sql
CREATE TABLE kisa (ad varchar(5));
INSERT INTO kisa VALUES ('Çok uzun bir ad');
```
```
CREATE TABLE
ERROR:  value too long for type character varying(5)
```

**Yorum:** `integer` kimlik ~2.1 milyarda biter; yoğun bir olay tablosunda bu yıllar değil aylar olabilir → büyüyecek tablolarda `bigint`. `varchar(n)`: **açık** `::varchar(5)` dönüşümü sessizce keser (standart böyle), ama **sütuna yazma** hata verir. Uzunluk sınırını yalnız gerçek bir iş kuralı varsa koy.

#### Örnek 14 — `CASE`: koşula göre değer

```sql
SELECT ad, fiyat,
       CASE WHEN fiyat >= 50000 THEN 'premium'
            WHEN fiyat >= 20000 THEN 'orta'
            ELSE 'ekonomik' END AS segment
FROM egitim.urunler
ORDER BY fiyat DESC;
```
```
          ad           |  fiyat   | segment
-----------------------+----------+----------
 MacBook Pro 14 inc    | 75000.00 | premium
 iPhone 15 Pro         | 55000.00 | premium
 Dell XPS 15 Laptop    | 45000.00 | orta
 Samsung Galaxy S24    | 35000.00 | orta
 Pixel 8 Pro           | 30000.00 | orta
 PC Gaming Tower       | 25000.00 | orta
 Mekanik Klavye Cherry |  3500.00 | ekonomik
 Kadin Kislik Mont     |  2800.00 | ekonomik
 Erkek Spor Ayakkabi   |  1800.00 | ekonomik
 USB-C Hub 10 Port     |  1500.00 | ekonomik
(10 rows)
```

**Yorum:** `CASE` dalları **yukarıdan aşağı** denenir, ilk doğru dal kazanır. Sırayı ters yazsaydın (`>= 20000` önce) MacBook da "orta" olurdu. `ELSE` yazılmazsa eşleşmeyen satırlar NULL alır.

NULL ile `CASE`:
```sql
SELECT CASE WHEN NULL = NULL THEN 'esit' ELSE 'esit degil / bilinmiyor' END AS null_case,
       CASE NULL WHEN NULL THEN 'eslesti' ELSE 'eslesmedi' END AS basit_case;
```
```
       null_case        | basit_case
------------------------+------------
 esit degil / bilinmiyor | eslesmedi
```

**Yorum:** `NULL = NULL` doğru değil, **bilinmiyor**dur; `CASE` yalnız **doğru** dalı seçer. Basit `CASE x WHEN y` biçimi de içeride `x = y` kullanır, o yüzden NULL'ı asla yakalamaz → `CASE WHEN x IS NULL THEN ...` yaz. Üç değerli mantık [M02](M02_select_temelleri.md)'nin konusu.

#### Örnek 15 — SQLite: tip bir eğilimdir

```sql
-- [SQLite]
CREATE TABLE urun_taslak (id INTEGER PRIMARY KEY, ad TEXT NOT NULL,
  fiyat NUMERIC NOT NULL CHECK (fiyat >= 0), stok INTEGER NOT NULL DEFAULT 0);
INSERT INTO urun_taslak (ad, fiyat) VALUES ('Kalem', 12.50) RETURNING id, ad, stok;
INSERT INTO urun_taslak (ad, fiyat, stok) VALUES ('Defter', 45, 'on adet');
SELECT id, ad, stok, typeof(stok) AS tip FROM urun_taslak;
```
```
id|ad|stok
1|Kalem|0
id|ad|stok|tip
1|Kalem|0|integer
2|Defter|on adet|text
```

**Yorum:** `INTEGER` sütuna `'on adet'` metni **kabul edildi** ve metin olarak saklandı. SQLite'ta sütun tipi bir "yakınlık"tır: değeri o tipe çevirmeyi dener, çeviremezse olduğu gibi saklar. `STRICT` tablo bunu kapatır:

```sql
-- [SQLite]
CREATE TABLE siki (id INTEGER PRIMARY KEY, stok INTEGER NOT NULL) STRICT;
INSERT INTO siki (stok) VALUES ('on adet');
```
```
Error near line 9: cannot store TEXT value in INTEGER column siki.stok
```

Sessiz dönüşüm ve ASCII'ye sınırlı `upper`:
```sql
-- [SQLite]
SELECT CAST('abc' AS INTEGER) AS sessiz_cast, CAST('42abc' AS INTEGER) AS onek;
SELECT upper('istanbul') AS a, upper('çağrı') AS b;
```
```
sessiz_cast|onek
0|42
a|b
ISTANBUL|çAğRı
```

**Yorum:** PostgreSQL'de hata veren `CAST('abc' AS integer)` SQLite'ta `0`. `upper()` yalnız ASCII harfleri çevirir; Türkçe karakterler için uygulamada ya da ICU eklentisiyle çevir.

#### Örnek 16 — Metin fonksiyonları ve NULL

```sql
SELECT upper('istanbul') AS buyuk, length('Çağrı') AS uzunluk, octet_length('Çağrı') AS bayt,
       'SQL' || ' ' || 'Eğitimi' AS birlesik, substring('2026-01-15' FROM 1 FOR 4) AS yil,
       trim('  boşluk  ') AS kirp, replace('a-b-c', '-', '/') AS degistir;
```
```
  buyuk   | uzunluk | bayt |  birlesik   | yil  |  kirp  | degistir
----------+---------+------+-------------+------+--------+----------
 ISTANBUL |       5 |    8 | SQL Eğitimi | 2026 | boşluk | a/b/c
```
```sql
SELECT 'Ad: ' || NULL AS operator_ile, concat('Ad: ', NULL) AS concat_ile,
       coalesce(NULL, 'yok') AS coalesce_, nullif(0, 0) AS nullif_;
```
```
 operator_ile | concat_ile | coalesce_ | nullif_
--------------+------------+-----------+---------
              | Ad:        | yok       |
```

**Yorum:** `length` karakter sayar (5), `octet_length` UTF-8 bayt (8): `Ç`, `ğ`, `ı` ikişer bayt. `||` bir NULL görünce **tüm sonucu NULL** yapar; `concat()` NULL'ı boş metin sayar. `coalesce(a, b)` ilk NULL olmayan değeri verir; `nullif(a, b)` `a = b` ise NULL verir (sıfıra bölmeyi önlemenin klasik yolu: `x / nullif(y, 0)`). Türkçe `upper('i')` sonucu yerel ayara bağlıdır (`I` ya da `İ`) — tezgâhı `C.UTF-8` ile kurduysan `I`.

#### Örnek 17 — Tarih ve zaman

```sql
SELECT date_trunc('month', timestamp '2026-03-17 14:25:00') AS ay_basi,
       extract(year FROM date '2026-03-17') AS yil,
       extract(dow FROM date '2026-03-17') AS haftanin_gunu,
       date '2026-03-17' - date '2026-01-01' AS gun_farki,
       age(date '2026-03-17', date '1990-05-20') AS yas;
```
```
       ay_basi       | yil  | haftanin_gunu | gun_farki |           yas
---------------------+------+---------------+-----------+-------------------------
 2026-03-01 00:00:00 | 2026 |             2 |        75 | 35 years 9 mons 28 days
```

`timestamptz` ile `timestamp` farkı:
```sql
SET timezone = 'Europe/Istanbul';
SELECT timestamptz '2026-01-15 12:00:00+00' AS tz_ile, timestamp '2026-01-15 12:00:00+00' AS tz_siz;
SET timezone = 'UTC';
SELECT timestamptz '2026-01-15 12:00:00+00' AS tz_ile, timestamp '2026-01-15 12:00:00+00' AS tz_siz;
```
```
         tz_ile         |       tz_siz
------------------------+---------------------
 2026-01-15 15:00:00+03 | 2026-01-15 12:00:00

         tz_ile         |       tz_siz
------------------------+---------------------
 2026-01-15 12:00:00+00 | 2026-01-15 12:00:00
```

**Yorum:** `timestamptz` aynı **anı** saklar, oturumun saat dilimine göre **gösterir** (İstanbul'da 15:00, UTC'de 12:00 — ikisi aynı an). `timestamp` ise `+00`'ı **yok sayar** ve "12:00" duvar saatini saklar; hangi dilimde olduğunu bilmez. Olay zamanları (sipariş, giriş, ödeme) için `timestamptz`. `extract(dow ...)` Pazar=0'dan sayar: 17 Mart 2026 Salı → 2.

#### Örnek 18 — `INSERT ... SELECT`, `TRUNCATE`, `DROP`

```sql
INSERT INTO urun_taslak (ad, fiyat)
SELECT ad, fiyat FROM egitim.urunler WHERE fiyat < 10000
RETURNING id, ad, fiyat;
```
```
 id |          ad           |  fiyat
----+-----------------------+---------
  7 | USB-C Hub 10 Port     | 1500.00
  8 | Mekanik Klavye Cherry | 3500.00
  9 | Kadin Kislik Mont     | 2800.00
 10 | Erkek Spor Ayakkabi   | 1800.00
```
```sql
TRUNCATE urun_taslak RESTART IDENTITY;
INSERT INTO urun_taslak (ad, fiyat) VALUES ('Yeni', 1) RETURNING id;
```
```
 id
----
  1
```
```sql
DROP TABLE kisa;
DROP TABLE kisa;              -- kasıtlı hata: ikinci kez
DROP TABLE IF EXISTS kisa;    -- hata yok
```
```
DROP TABLE
ERROR:  table "kisa" does not exist
NOTICE:  table "kisa" does not exist, skipping
DROP TABLE
```

**Yorum:** Kimlikler 7'den başladı: 5 numarası Örnek 5'te reddedilen bir `INSERT`'te harcandı, 1 ve 6 silindi — **kimlikte boşluk normaldir**, ardışık olduğuna güvenme. `TRUNCATE` tüm satırları dosyayı yeniden oluşturarak siler (hızlı, satır başına iş yok, `DELETE` trigger'ları çalışmaz — [M15b](M15b_trigger_plpgsql.md)); `RESTART IDENTITY` sayacı sıfırlar. `IF EXISTS` betikleri tekrar çalıştırılabilir yapar — tezgâh betiklerinin hepsi bu yüzden `DROP ... IF EXISTS` ile başlar.

#### Örnek 19 — MySQL karşılıkları (çalıştırılmadı)

```sql
-- [MySQL] 8.4 — doküman tabanlı; bu modül için çalıştırılmadı
CREATE TABLE urun_taslak (
  id     BIGINT AUTO_INCREMENT PRIMARY KEY,
  ad     VARCHAR(200) NOT NULL,
  fiyat  DECIMAL(10,2) NOT NULL CHECK (fiyat >= 0),
  stok   INT NOT NULL DEFAULT 0
);
INSERT INTO urun_taslak (ad, fiyat) VALUES ('Kalem', 12.50);
SELECT LAST_INSERT_ID();                 -- RETURNING yok
SELECT 7 / 2, 7 DIV 2;                    -- 3.5000 ve 3
SELECT CONCAT('SQL', ' ', 'Eğitimi');     -- || varsayılan olarak mantıksal OR
```

**Yorum:** Üç taşınabilirlik tuzağı: `RETURNING` yok, `/` ondalık böler, `||` metin birleştirmez (`PIPES_AS_CONCAT` modu açık değilse). `CHECK` kısıtları MySQL 8.0.16'dan beri uygulanır; daha eski sürümler sessizce yok sayardı.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle
Örnek 1–9'u sırayla çalıştır. Her `INSERT`/`UPDATE`/`DELETE`'ten önce "kaç satır etkilenecek, `RETURNING` ne gösterecek?" diye yaz.
1. Örnek 3'te `stok` ve `aktif` değerleri nereden geldi?
2. Örnek 8'de `ROLLBACK` yerine `COMMIT` yazsaydın verileri nasıl geri getirirdin?

#### SV2 — Modifiye Et & Hipotez Kur
**(a)** Örnek 1'deki `fiyat` tipini `real` yap; `INSERT ... VALUES ('Test', 0.1), ('Test', 0.2)` sonra `SELECT sum(fiyat) = 0.3 FROM urun_taslak WHERE ad = 'Test'`. Tahmin et, çalıştır.
**(b)** `CASE` sırasını tersine çevir (önce `>= 20000`). Hangi satırların segmenti değişir?
**(c)** `SELECT 'Ad: ' || NULL` ve `SELECT concat('Ad: ', NULL)` sonuçlarını önceden tahmin et.

#### SV3 — Sıfırdan Yaz
`test_m00b` şemasında bir `kitap` tablosu kur: `id` (kimlik), `baslik` (boş olamaz), `isbn` (13 karakter, benzersiz), `fiyat` (negatif olamaz), `yayin_tarihi` (tarih), `stokta` (evet/hayır, varsayılan evet). Sonra:
1. Tek ifadede 5 kitap ekle, `RETURNING` ile kimlikleri gör.
2. Her kuralı (boş başlık, aynı ISBN, negatif fiyat) çiğneyen bir `INSERT` yaz ve hata mesajını kaydet.
3. 2020'den önce yayımlanmış kitapların fiyatını %10 indir — önce `SELECT` ile etkilenecekleri say, sonra `BEGIN; UPDATE ... RETURNING; COMMIT;`.

#### SV4 — Üretim Senaryosu
Bir veri göçünde `fiyat` sütunu metin olarak gelmiş: `'1.250,50'`, `'899'`, `'ücretsiz'`, `NULL`. `numeric` bir sütuna taşıyan, dönüştürülemeyen satırları **ayrı listeleyen** (sessizce 0 yapmadan) bir yöntem yaz. İpucu: önce `CASE WHEN deger ~ '^[0-9.,]+$' THEN ... END` ile geçerli olanları ayıkla; `replace` ile binlik ayırıcıyı ve ondalık virgülü düzelt.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**T1 — Para için `float`.** Örnek 2. *Doğrusu:* `numeric(p,s)`; ya da kuruş cinsinden `bigint`.

**T2 — `WHERE`'siz `UPDATE`/`DELETE`.** Örnek 8. *Doğrusu:* Önce aynı `WHERE` ile `SELECT count(*)`; elle yapılan değişiklik `BEGIN` içinde, `RETURNING` ya da etkilenen satır sayısıyla kontrol.

**T3 — Tamsayı bölmesini unutmak.** `sum(x) / count(*)` iki tamsayıysa sonuç kesilir. *Doğrusu:* `sum(x)::numeric / count(*)` ya da `avg(x)`.

**T4 — Olay zamanı için `timestamp`.** Sunucu ya da oturum saat dilimi değişince değerlerin anlamı kayar. *Doğrusu:* `timestamptz`.

**T5 — Kimliklerin ardışık olduğunu varsaymak.** Örnek 18. Geri alınan işlemler, reddedilen satırlar ve önbelleklenen sıra değerleri boşluk bırakır. *Doğrusu:* Sıra numarası iş kuralıysa (fatura no) ayrı, kilitli bir sayaçla üret.

**T6 — `||` ile birleştirirken NULL.** Tek bir NULL sütun tüm metni NULL yapar (Örnek 16). *Doğrusu:* `concat()`, `concat_ws()` ya da `coalesce(sutun, '')`.

**T7 — SQLite'ın tip esnekliğine güvenmek.** Örnek 15. *Doğrusu:* Yeni SQLite tablolarında `STRICT`; uygulamada doğrulama.

**T8 — `integer` kimlik.** Örnek 13. *Doğrusu:* Büyüyecek her tablo için `bigint`; dönüşüm sonradan büyük bir tabloda tam yeniden yazma gerektirir.

---

### 8. GÜVENLİK GÖZÜYLE

- DML yetkisi okuma yetkisinden ayrıdır: raporlama rolüne yalnız `SELECT` ver ([M16b](M16b_yetkilendirme_rls.md)).
- `INSERT`'e değer koyarken metni asla birleştirerek sorgu kurma; uygulamada **parametre** kullan ([M16a](M16a_sql_injection.md)). Bu modüldeki sabit değerler yalnız öğretim içindir.
- `TRUNCATE` ve `DROP` geri alınamaz gibi davranır (PostgreSQL'de işlem içinde geri alınabilirler, ama çoğu araç autocommit çalışır). Üretimde bu yetkiler uygulama rolünde olmamalı.

---

### 9. PERFORMANS BOYUTU

- Çok satırlı `INSERT` (Örnek 4) ve `INSERT ... SELECT` (Örnek 18), satır başına ayrı ifadeden çok daha hızlıdır: tek ayrıştırma, tek gidiş-dönüş, tek işlem. Büyük yüklemeler için `COPY` ([M19](M19_operasyon.md)).
- `DELETE FROM t` her satırı tek tek siler ve ölü satır bırakır ([M13b](M13b_mvcc_icten_disa.md)); `TRUNCATE t` anında boşaltır.
- Tip genişliği diski ve önbelleği etkiler: `bigint` 8, `integer` 4 bayt. Fark tek başına küçüktür; index'lerde ve milyarlarca satırda birikir. Doğruluk (taşmama) önce gelir.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Ekle ve kimliği al.** `INSERT ... RETURNING id` (PG/SQLite); MySQL'de `LAST_INSERT_ID()` aynı bağlantıda.

**Desen 2 — Güvenli elle düzeltme.**
```sql
BEGIN;
SELECT count(*) FROM urun_taslak WHERE ad = 'Yeni';        -- beklenen: 1
UPDATE urun_taslak SET fiyat = 2 WHERE ad = 'Yeni' RETURNING id, fiyat;
COMMIT;                                                    -- sayı beklenenden farklıysa ROLLBACK
```

**Desen 3 — Rapor sütunu türetmek.** `CASE` ile segment, `coalesce` ile varsayılan, `round(x::numeric, 2)` ile gösterim.

**Desen 4 — Tekrar çalıştırılabilir betik.** `DROP TABLE IF EXISTS`, `CREATE TABLE IF NOT EXISTS`, `ADD COLUMN IF NOT EXISTS`.

---

### 11. MİNİ PROJE — "Kırtasiye Stoku"

`test_m00b` şemasında:
1. `urun` (kimlik, ad, kategori, birim_fiyat `numeric(10,2)`, stok, eklendi `timestamptz`) tablosunu kısıtlarıyla kur.
2. 12 ürün ekle (en az 3 kategori, en az 2 stoksuz).
3. Stok değeri raporu: ürün, `stok * birim_fiyat` (2 basamak), stok durumu (`CASE`: 0 → 'tükendi', <10 → 'az', diğer → 'yeterli').
4. Bir kategorideki tüm fiyatlara %8 zam (işlem içinde, `RETURNING` ile).
5. Stoksuz ürünleri sil ve sildiklerini `RETURNING` ile listele.
6. `ALTER TABLE` ile `tedarikci` sütunu ekle (varsayılan `'bilinmiyor'`, `NOT NULL`).

Teslim: betik + her adımın gerçek çıktısı.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M00b](../cevaplar/M00b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Bir e-ticaret tablosunda sepet toplamını `real` sütunda tutan bir ekip "kuruş farkı" şikâyeti alıyor. Nedeni nedir, hangi tipe geçmeli ve geçiş neden pahalıdır?

**S2.** `SELECT 10 / 4, 10 / 4.0, 10::numeric / 4;` sonuçlarını çalıştırmadan tahmin et; sonra doğrula. Aynı ilk ifade MySQL'de ne döndürür?

**S3.** `UPDATE hesap SET bakiye = bakiye * 1.1;` yazıldı ve çalıştırıldı (autocommit). Bunun ne yaptığını ve önlemek için hangi iki alışkanlığı edinmen gerektiğini yaz.

**S4.** `CASE WHEN puan >= 50 THEN 'geçti' WHEN puan >= 85 THEN 'pekiyi' ELSE 'kaldı' END` neden hiç 'pekiyi' üretmez? `puan` NULL ise sonuç nedir?

**S5.** Aynı `INSERT INTO t (stok) VALUES ('on adet')` PostgreSQL'de hata, SQLite'ta başarılı. Neden? SQLite'ta hata almak için ne yaparsın?

**S6.** Bir uygulama `created_at timestamp` sütununa sunucu saatini yazıyor; sunucular İstanbul'dan Frankfurt'a taşınınca raporlar 2 saat kayıyor. Hangi tip bu sorunu önlerdi ve neden?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Kısıtlı bir tablo kurabiliyorum (`NOT NULL`, `DEFAULT`, `CHECK`, kimlik) | ☐ Evet ☐ Hayır | |
| Para, tarih ve an için doğru tipi seçip gerekçelendirebiliyorum | ☐ Evet ☐ Hayır | |
| `INSERT`/`UPDATE`/`DELETE` yazıp `RETURNING` ile sonucu görüyorum | ☐ Evet ☐ Hayır | |
| Elle değişikliği işlem içinde yapıp geri alabiliyorum | ☐ Evet ☐ Hayır | |
| `CAST`, `CASE`, `coalesce`, `nullif` kullanabiliyorum | ☐ Evet ☐ Hayır | |
| Bir `INSERT` hatasının hangi kuraldan geldiğini mesajdan buluyorum | ☐ Evet ☐ Hayır | |
| PG/SQLite/MySQL arasındaki 3 tip/DML farkını sayabiliyorum | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M00b — VERİ TİPLERİ, DDL, DML
──────────────────────────────────────────────────────────
DDL              : CREATE / ALTER / DROP / TRUNCATE  (yapı)
DML              : INSERT / UPDATE / DELETE          (satırlar)
RETURNING        : etkilenen satırları geri döndürür (PG, SQLite; MySQL'de yok)
Para             : numeric(p,s) — float ASLA
An               : timestamptz — timestamp duvar saatidir
Kimlik           : bigint GENERATED ALWAYS AS IDENTITY; boşluk normaldir
7 / 2            : PG/SQLite 3, MySQL 3.5000
CAST hatası      : PG durur; SQLite 0 döndürür; MySQL uyarı + 0
CASE             : ilk doğru dal kazanır; NULL hiçbir WHEN'e eşit değil
NULL || 'x'      : NULL  →  concat() / coalesce()
Güvenli değişiklik: BEGIN → SELECT count → UPDATE ... RETURNING → COMMIT/ROLLBACK
SQLite           : tip = eğilim; STRICT ile katı
```

---

### 15. İLERİ OKUMA

- PostgreSQL 17 Docs — *Data Types* (Ch. 8), *Data Definition* (Ch. 5), *Data Manipulation* (Ch. 6), `INSERT`/`UPDATE`/`DELETE` referansı (`RETURNING`).
- SQLite — *Datatypes In SQLite* (type affinity), *STRICT Tables*, *RETURNING*.
- MySQL 8.4 Reference Manual — *Data Types*, *LAST_INSERT_ID()*, *Arithmetic Operators* (`/`, `DIV`), *Server SQL Modes* (`PIPES_AS_CONCAT`, `STRICT_TRANS_TABLES`).

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Artık tablo kurabiliyor, veri yazıp değiştirebiliyorsun. Ama tabloyu nasıl **böleceğine** — bir müşterinin adresleri neden ayrı tabloda, sipariş kalemleri neden siparişin içinde değil — henüz karar vermedin. [M01](M01_iliskisel_model.md) tablonun matematiksel bir küme olduğunu ve SQL'in neden döngü değil küme işlemiyle düşündüğünü kurar; [M08](M08_normalizasyon.md) ve [M08b](M08b_er_tasarim_migration.md) bölme kararlarını gerekçelendirir.

**Geçmeden önce [G0 kapısını](../FINAL/G0_hazirlik.md) yardımsız çöz.**

---

## 🔗 Bağlantılar

### ➡️ Sıradaki Modüller
- [M01 — İlişkisel Model & Küme-Temelli Düşünme](M01_iliskisel_model.md)

### ⬅️ Önceki
- [M00 — SQL'e İlk Adım](M00_ilk_adim.md)

### 💡 Temel Kavramlar
- `CREATE TABLE` · `INSERT` · `UPDATE` · `DELETE` · `RETURNING`
- `numeric` · `timestamptz` · `CAST` · `CASE` · `COALESCE`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
