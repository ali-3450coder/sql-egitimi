---
id: M00
title: "SQL'e İlk Adım"
subtitle: "İlk Sorguyu Yaz ve Çalıştır"
phase: "Faz-0 Hazırlık"
difficulty: başlangıç
motors: [postgresql, sqlite, mysql]
tags:
  - sql
  - başlangıç
  - select
  - from
  - where
  - temel
prereqs: []
next: ["[[M00b_veri_tipleri_ddl_dml|M00b]]", "[[M01_iliskisel_model|M01]]"]
kavramlar: ["SELECT", "FROM", "WHERE", "ORDER BY", "LIMIT", "DISTINCT", "AS", "LIKE"]
ozet: "SQL sıfırdan: SELECT/FROM/WHERE iskeleti, üç motorun istemcisi ve temel operatörler."
type: modül
---

# MODÜL [M00](M00_ilk_adim.md): SQL'E İLK ADIM — İLK SORGUNU YAZ VE ÇALIŞTIR
## Faz: Sıfır (Hazırlık) | Motor: PostgreSQL 17.10 · SQLite 3.52.0 · MySQL 8.4.10 LTS | Süre: ~2 saat

---

### META
- **Bağımlılık:** YOK — bu müfredatın en alt basamağı. Hiç SQL yazmamış biri için.
- **Sonraki:** [M00b](M00b_veri_tipleri_ddl_dml.md) (Veri Tipleri, DDL ve DML Temelleri) → [M01](M01_iliskisel_model.md) (İlişkisel Model & Küme-Temelli Düşünme)
- **Tezgâh / önce çalıştır:** `seed/schema_pg.sql` + `seed/fixtures.sql` (kurulum: [README](../README.md)). Ek tezgâh yok; tüm örnekler `egitim` şemasını yalnız okur.
- **Anahtar kavramlar:** veritabanı, tablo, satır, sütun, `SELECT`, `FROM`, `WHERE`, `ORDER BY`, `LIMIT`, karşılaştırma operatörleri, `AND`/`OR`, `IN`, `BETWEEN`, `LIKE`, `DISTINCT`, `AS`, sonuç seti (result set)

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Bir `SELECT` sorgusunun üç temel parçasını — hangi sütunlar (`SELECT`), hangi tablo (`FROM`), hangi satırlar (`WHERE`).
- **Anlar:** Bir tablonun satır (kayıt) ve sütun (alan) yapısını; sorgunun tabloyu değiştirmeyip ondan bir **kopya/görünüm** (sonuç seti) ürettiğini.
- **Uygular:** Tek tablodan sütun seçen, satır süzen, sıralayan ve ilk N satırı alan çalışan sorgular yazar.
- **Analiz eder:** Bir hatanın (tırnaksız metin, yanlış sütun adı) mesajını okuyup nedenini bulur.
- **Değerlendirir:** `SELECT *` ile sütunları tek tek seçmek arasında ne zaman hangisinin uygun olduğuna karar verir.
- **Yeni durumda üretir:** Kendisine verilen bir gereksinimi ("3000 TL'nin altındaki ürünler, ucuzdan pahalıya") çalışan bir sorguya çevirir.

---

### 2. NEDEN BU MODÜL VAR?

Bu müfredatın geri kalanı **derinliğe** iner: ilişkisel cebir, sorgu planlayıcı, NULL semantiği, işlem izolasyonu. Ama bu derinliğin bir zemine ihtiyacı var. [M01](M01_iliskisel_model.md) "tablo bir kümedir" diye açılıyor ve `SELECT isim FROM kullanicilar WHERE rol = 'musteri'` yazıyor — sanki bu satırı okumayı zaten biliyormuşsun gibi.

Hiç SQL yazmadıysan, o satır sana bir şey söylemez. `SELECT` ne demek? Neden `FROM`? Tırnak niye var? Bu modül tam olarak o boşluğu doldurur: **teoriden önce mekanik.** Burada bir sorgunun nasıl yazıldığını, nasıl çalıştırıldığını ve çıktısının nasıl okunduğunu öğrenirsin. Bittiğinde [M01](M01_iliskisel_model.md)'in ilk sayfası artık yabancı bir dil olmaz.

Bu modülü atlarsan ne olur? [M01](M01_iliskisel_model.md)'in "deklaratif vs imperatif" tartışması havada kalır, çünkü kıyaslanan iki şeyden birini (SQL'in kendisini) hiç görmemiş olursun. Önce yürümeyi öğren; koşmak [M01](M01_iliskisel_model.md)'de.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Veritabanı, tablo, satır, sütun

Bir **veritabanı** (database), düzenli verinin saklandığı yerdir. İçinde **tablolar** vardır. Bir tablo, bir Excel sayfası gibi düşünülebilir:

```
                     tablo: urunler
        ┌─────┬──────────────────────┬──────────┬────────────┐
        │ id  │ ad                   │ fiyat    │ stok_adedi │  ← SÜTUNLAR (alanlar)
        ├─────┼──────────────────────┼──────────┼────────────┤
 SATIR →│  1  │ Dell XPS 15 Laptop   │ 45000.00 │     12     │
 SATIR →│  2  │ MacBook Pro 14 inc   │ 75000.00 │      8     │
        │ ... │ ...                  │ ...      │    ...     │
        └─────┴──────────────────────┴──────────┴────────────┘
```

- **Sütun** (column): bir tür bilgi — her ürünün *fiyatı*. Sabit sayıda, adları bellidir.
- **Satır** (row): tek bir kayıt — *bir* ürünün tüm bilgileri. Sayısı veriyle değişir.

Bu eğitimin seed veritabanı `sql_egitim`, içinde `egitim` adlı bir şema (tablolar grubu) var: `kullanicilar`, `urunler`, `kategoriler`, `siparisler` ve daha fazlası. Bu modülde çoğunlukla `urunler` ve `kullanicilar` ile çalışacağız.

> **Not — şema öneki:** PostgreSQL'de tablolar `egitim` şemasındadır; tam adı `egitim.urunler` (`egitim` şeması + `urunler` tablosu). Bu modülde öneki açıkça yazıyoruz ki şema kavramını gör. README'deki kurulum adımı (`ALTER DATABASE sql_egitim SET search_path = egitim, public;`) sayesinde M01'den itibaren öneksiz `urunler` yazmak yeter. Bu adımı atladıysan `relation "urunler" does not exist` hatası alırsın; şimdi çalıştır. SQLite ve MySQL kurulumumuzda şema yok, doğrudan `urunler` yazılır. Örnekler PostgreSQL içindir; §4 üç motorun farkını gösterir.

#### 3.2 `SELECT` = "bana şunu göster"

SQL'de en temel iş **veri okumaktır** ve bunun komutu `SELECT`'tir. Bir `SELECT` sorgusu üç soruya cevap verir:

```
   SELECT   ad, fiyat      ←  HANGİ SÜTUNLAR? (ne görmek istiyorsun)
   FROM     urunler        ←  HANGİ TABLO?    (nereden)
   WHERE    fiyat < 5000   ←  HANGİ SATIRLAR? (hangi koşulu sağlayanlar)
```

Türkçeye çevirisi neredeyse birebir: "**`urunler`den**, fiyatı 5000'den küçük olanların **ad ve fiyatını** **göster**." Sıra yazıda `SELECT → FROM → WHERE` ama düşünce sırası "önce tablo, sonra süz, sonra seç" — bu ayrımı [M02](M02_select_temelleri.md)'de derinleştireceğiz; şimdilik yazım kalıbını öğren.

#### 3.3 Sorgu tabloyu değiştirmez — bir *sonuç seti* üretir

Kritik bir zihinsel model: `SELECT` çalıştırdığında tablo olduğu gibi kalır. Motor sana verinin bir **kopyasını / görünümünü** döndürür — buna **sonuç seti** (result set) denir. `WHERE fiyat < 5000` yazınca ucuz olmayan ürünler *silinmez*; sadece bu sorgunun cevabında görünmezler. Aynı tabloya bir sonraki sorgun tüm satırları yine getirir.

Bu, SQL'in güvenli tarafıdır: `SELECT` okur, asla yazmaz. (Veri değiştiren `INSERT`/`UPDATE`/`DELETE` ayrı komutlardır; onlar [M09](M09_veri_butunlugu.md) ve sonrasında.)

**Anahtar sezgi:** `SELECT` bir soru sorar, tabloyu değiştirmez. Cevabı bir tablo şeklinde (satırlar ve sütunlar) geri alırsın.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Sorguyu nasıl çalıştırırsın?

Her motorun kendi komut satırı istemcisi vardır. Sorguyu oraya yazıp Enter'a basarsın (sonunda `;` ile).

##### 4.1.1 PostgreSQL `[PostgreSQL]`
```bash
psql -d sql_egitim
```
Açılan istemde:
```sql
SELECT ad, fiyat FROM egitim.urunler WHERE fiyat < 5000 ORDER BY fiyat;
```
Çıkmak için `\q`.

##### 4.1.2 SQLite `[SQLite]`
```bash
sqlite3 seed/egitim.db
```
Açılan istemde:
```sql
SELECT ad, fiyat FROM urunler WHERE fiyat < 5000 ORDER BY fiyat;
```
Çıkmak için `.quit`. Tek satırlık sorgular için `./scripts/sq "SELECT ...;"` kısayolu da kullanılabilir (bkz. [README](../README.md)).
SQLite'ta **şema öneki yok** — `egitim.urunler` değil, doğrudan `urunler`.

##### 4.1.3 MySQL `[MySQL]`
```bash
mysql -u root -p --default-character-set=utf8mb4 sql_egitim
```
```sql
SELECT ad, fiyat FROM urunler WHERE fiyat < 5000 ORDER BY fiyat;
```
MySQL'de de şema öneki yok (veritabanını komutta seçtin: `sql_egitim`).

#### 4.2 Aynı sorgu, üç motor — çıktı biçimi farkı

Birebir aynı mantıktaki sorgu üç motorda da çalışır; yalnızca **çıktının görünümü** ve şema öneki değişir.

**`[PostgreSQL]`** — çerçeveli, satır sayısı altta:
```
          ad           |  fiyat
-----------------------+---------
 USB-C Hub 10 Port     | 1500.00
 Erkek Spor Ayakkabi   | 1800.00
 Kadin Kislik Mont     | 2800.00
 Mekanik Klavye Cherry | 3500.00
(4 rows)
```

**`[SQLite]`** — varsayılan olarak `|` ayraçlı, sade:
```
USB-C Hub 10 Port|1500.0
Erkek Spor Ayakkabi|1800.0
Kadin Kislik Mont|2800.0
Mekanik Klavye Cherry|3500.0
```

**`[MySQL]`** — `+---+` çerçeveli:
```
+-----------------------+---------+
| ad                    | fiyat   |
+-----------------------+---------+
| USB-C Hub 10 Port     | 1500.00 |
| Erkek Spor Ayakkabi   | 1800.00 |
| Kadin Kislik Mont     | 2800.00 |
| Mekanik Klavye Cherry | 3500.00 |
+-----------------------+---------+
```

**Dikkat:** Üç sonuç da **aynı 4 satır**. SQLite `1500.0`, PostgreSQL `1500.00` gösteriyor — bu bir veri farkı değil, sayı biçimlendirme farkı (SQLite ondalığı farklı yazar). İçerik aynı. Bu modül boyunca çıktıları PostgreSQL biçiminde göstereceğiz; sen hangi motoru kullanıyorsan onun çerçevesini görürsün.

#### 4.3 Büyük/küçük harf ve noktalı virgül

- **Anahtar kelimeler harf duyarsızdır:** `SELECT`, `select`, `SeLeCt` aynıdır. Gelenek olarak anahtar kelimeleri BÜYÜK, tablo/sütun adlarını küçük yazarız — okunurluk için, zorunluluktan değil. Kanıt (§5 Örnek 8): `select ISIM ... where ID = 2` de çalışır.
- **Sorgu `;` ile biter.** İstemci `;` görene kadar "sorgu bitmedi" sayıp bekler. Yeni başlayanın en sık takıldığı yer: Enter'a basıp bir şey olmaması — çünkü `;` unutulmuştur.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Tüm çıktılar `sql_egitim`/`egitim` şemasından, gerçek motor koşumundan alınmıştır.

#### Örnek 1 — `SELECT *` : bütün sütunları getir

`*` "tüm sütunlar" demektir.

```sql
SELECT * FROM egitim.kategoriler;
```

```
 id |     ad     | ust_id |           olusturma
----+------------+--------+-------------------------------
  1 | Elektronik |        | 2026-07-22 01:33:34.619737+03
  2 | Bilgisayar |      1 | 2026-07-22 01:33:34.619737+03
  3 | Telefon    |      1 | 2026-07-22 01:33:34.619737+03
  ...
 10 | Erkek      |      8 | 2026-07-22 01:33:34.619737+03
(10 rows)
```

**Yorum:** 10 satır, 4 sütun (`id`, `ad`, `ust_id`, `olusturma`). `ust_id` sütununda bazı satırlar boş — bunlar **NULL** (değer yok); Elektronik ve Giyim'in üst kategorisi olmadığı için boş. NULL'ın ne olduğu [M02](M02_select_temelleri.md)'nin ana konusu; şimdilik "boş hücre" olarak gör.

`SELECT *` keşif için pratiktir ("bu tabloda ne var?") ama üretim kodunda genellikle sütunları tek tek yazmak yeğlenir (nedeni §7 Tuzak 1).

#### Örnek 2 — Sütun seçmek

```sql
SELECT ad, fiyat FROM egitim.urunler;
```

```
          ad           |  fiyat
-----------------------+----------
 Dell XPS 15 Laptop    | 45000.00
 MacBook Pro 14 inc    | 75000.00
 PC Gaming Tower       | 25000.00
 ...
 Erkek Spor Ayakkabi   |  1800.00
(10 rows)
```

**Yorum:** Tabloda başka sütunlar da var (`id`, `stok_adedi`, `kategori_id`…) ama biz yalnızca ikisini istedik. Sonuç seti tam olarak istediğin sütunları, istediğin sırada verir. `SELECT fiyat, ad` yazsaydın fiyat solda olurdu.

#### Örnek 3 — `WHERE` ile satır süzmek

```sql
SELECT ad, fiyat FROM egitim.urunler WHERE fiyat < 5000;
```

```
          ad           |  fiyat
-----------------------+---------
 USB-C Hub 10 Port     | 1500.00
 Mekanik Klavye Cherry | 3500.00
 Kadin Kislik Mont     | 2800.00
 Erkek Spor Ayakkabi   | 1800.00
(4 rows)
```

**Yorum:** 10 üründen yalnızca fiyatı 5000'in altındaki **4'ü** geldi. Sıra fiyata göre değil, satırların tabloya yazılış sırasına göre çıktı: `ORDER BY` yoksa sıra **garanti değildir** (§4.2'deki sorgular bu yüzden `ORDER BY fiyat` içerir). `WHERE`, her satıra "bu koşulu sağlıyor musun?" diye sorar; sağlayanlar geçer. Diğer 6 ürün *silinmedi* — sadece bu cevapta yok.

#### Örnek 4 — Metin koşulu (tırnak zorunlu)

```sql
SELECT isim, soyisim, rol FROM egitim.kullanicilar WHERE rol = 'satici';
```

```
 isim | soyisim |  rol
------+---------+--------
 Ali  | Yilmaz  | satici
 Ayse | Kaya    | satici
(2 rows)
```

**Yorum:** Metin değerleri **tek tırnak** içinde yazılır: `'satici'`. Tırnaksız yazarsan motor onu bir sütun adı sanır ve hata verir (§5 Örnek 7). Sayılarda tırnak yok (`fiyat < 5000`), metinde var (`rol = 'satici'`).

#### Örnek 5 — `ORDER BY` ile sıralamak

```sql
SELECT ad, fiyat FROM egitim.urunler ORDER BY fiyat DESC;
```

```
          ad           |  fiyat
-----------------------+----------
 MacBook Pro 14 inc    | 75000.00
 iPhone 15 Pro         | 55000.00
 Dell XPS 15 Laptop    | 45000.00
 ...
 USB-C Hub 10 Port     |  1500.00
(10 rows)
```

**Yorum:** `ORDER BY fiyat DESC` = "fiyata göre azalan (**DESC**ending) sırala". Artan için `ASC` (varsayılan, yazmasan da olur). Sıralama olmadan satırların hangi sırada geleceği **garantisiz**dir — belirli bir sıra istiyorsan `ORDER BY` yaz.

#### Örnek 6 — `LIMIT` ile ilk N satır

```sql
SELECT ad, fiyat FROM egitim.urunler ORDER BY fiyat DESC LIMIT 3;
```

```
         ad         |  fiyat
--------------------+----------
 MacBook Pro 14 inc | 75000.00
 iPhone 15 Pro      | 55000.00
 Dell XPS 15 Laptop | 45000.00
(3 rows)
```

**Yorum:** `LIMIT 3` yalnızca ilk 3 satırı getirir. `ORDER BY` ile birleşince "en pahalı 3 ürün" gibi sık sorulan bir soruya dönüşür. `LIMIT 1` yazsaydın yalnız en pahalıyı alırdın. Sıra + limit = "en üstteki N" kalıbı, tüm raporlamanın temelidir.

#### Örnek 7 — `AND` ve `OR` ile birden çok koşul

```sql
-- AND: iki kosul da saglanmali
SELECT ad, fiyat, stok_adedi FROM egitim.urunler WHERE fiyat < 40000 AND stok_adedi > 10;
```

```
          ad           |  fiyat   | stok_adedi
-----------------------+----------+------------
 Samsung Galaxy S24    | 35000.00 |         15
 USB-C Hub 10 Port     |  1500.00 |         50
 Mekanik Klavye Cherry |  3500.00 |         25
 Kadin Kislik Mont     |  2800.00 |         30
(4 rows)
```

```sql
-- OR: kosullardan BIRI yeter
SELECT isim, rol FROM egitim.kullanicilar WHERE rol = 'admin' OR rol = 'satici';
```

```
  isim  |  rol
--------+--------
 Sistem | admin
 Ali    | satici
 Ayse   | satici
(3 rows)
```

**Yorum:** `AND` her iki koşulu da ister (hem ucuz **hem** stoklu). `OR` en az birini ister (admin **veya** satıcı). Türkçedeki "ve"/"veya" ile birebir örtüşür.

#### Örnek 8 — Anahtar kelimeler harf duyarsız

```sql
select ISIM, SoYiSiM from egitim.kullanicilar where ID = 2;
```

```
 isim | soyisim
------+---------
 Ali  | Yilmaz
(1 row)
```

**Yorum:** Küçük `select`, karışık `SoYiSiM`, hepsi çalıştı — SQL anahtar kelimeleri ve (PostgreSQL'de) sütun adları harf duyarsızdır. Ama okunabilirlik için gelenek: anahtar kelimeler BÜYÜK. Bu modülün geri kalanında öyle yazıyoruz.

#### Örnek 9 — `IN`, `BETWEEN`, `LIKE`: pratik süzgeçler

```sql
-- IN: bir listeden herhangi biri (OR zincirinin kisa hali)
SELECT isim, rol FROM egitim.kullanicilar WHERE rol IN ('admin','satici');
```
```
  isim  |  rol
--------+--------
 Sistem | admin
 Ali    | satici
 Ayse   | satici
(3 rows)
```

```sql
-- BETWEEN: bir aralik (iki uc dahil)
SELECT ad, fiyat FROM egitim.urunler WHERE fiyat BETWEEN 2000 AND 5000 ORDER BY fiyat;
```
```
          ad           |  fiyat
-----------------------+---------
 Kadin Kislik Mont     | 2800.00
 Mekanik Klavye Cherry | 3500.00
(2 rows)
```

```sql
-- LIKE: metin deseni (% = herhangi bir sey)
SELECT ad FROM egitim.urunler WHERE ad LIKE '%Pro%';
```
```
         ad
--------------------
 MacBook Pro 14 inc
 iPhone 15 Pro
 Pixel 8 Pro
(3 rows)
```

**Yorum:** `IN ('admin','satici')` = `rol='admin' OR rol='satici'` — aynı iş, daha kısa (Örnek 7 OR'u ile karşılaştır: birebir aynı 3 satır). `BETWEEN 2000 AND 5000` iki ucu da dahil eder. `LIKE '%Pro%'` = "içinde 'Pro' geçen" — `%` "burada herhangi bir şey olabilir" demektir. Bu üç araç günlük sorgu yazımının belkemiğidir.

#### Örnek 10 — `DISTINCT` ve `AS`

```sql
-- DISTINCT: tekrarli degerleri teke indir
SELECT DISTINCT rol FROM egitim.kullanicilar;
```
```
   rol
---------
 musteri
 satici
 admin
(3 rows)
```

```sql
-- AS: sonuc sutununa takma ad ver
SELECT ad AS urun_adi, fiyat AS tl_fiyat FROM egitim.urunler LIMIT 2;
```
```
      urun_adi      | tl_fiyat
--------------------+----------
 Dell XPS 15 Laptop | 45000.00
 MacBook Pro 14 inc | 75000.00
(2 rows)
```

**Yorum:** `kullanicilar`da 10 satır var ama yalnızca **3 farklı** rol; `DISTINCT` tekrarları eledi. `AS` çıktı sütununa daha okunaklı bir başlık verir (tabloyu değiştirmez, sadece bu sonucun başlığını). `DISTINCT` [M01](M01_iliskisel_model.md)'in küme kavramına, `AS` [M02](M02_select_temelleri.md)'nin alias kurallarına köprüdür.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

Motor istemcini aç (§4.1) ve şunları sırayla çalıştır. Her birinde çıktıya bakmadan önce "kaç satır gelecek?" diye tahmin et.

```sql
SELECT * FROM egitim.kullanicilar;
SELECT isim, rol FROM egitim.kullanicilar;
SELECT isim, rol FROM egitim.kullanicilar WHERE rol = 'musteri';
```

**Gözlem soruları:**
1. İlk sorgu kaç sütun döndürdü? İkincisi kaç? Tablodaki veri değişti mi, yoksa sadece gördüğün mü?
2. Üçüncü sorgu neden daha az satır döndürdü? Elenen satırlar tablodan silindi mi?

#### SV2 — Modifiye Et & Hipotez Kur

**(a)** Bu sorgudaki `<` işaretini `>` yap, sonra `ORDER BY fiyat` ekle. Önce tahmin: kaç satır, hangi sırada?
```sql
SELECT ad, fiyat FROM egitim.urunler WHERE fiyat < 5000;
```

**(b)** `LIMIT 2` ekle. Sonra `ORDER BY fiyat DESC` de ekle. İki değişikliğin sonucu nasıl etkilediğini açıkla — hangisi "hangi satırlar", hangisi "kaç satır"ı belirliyor?

**(c)** `WHERE rol = 'satici'` sorgusundaki tırnakları kaldır (`rol = satici`). Ne olur? Hata mesajını oku — motor `satici`yi ne sanıyor?

#### SV3 — Sıfırdan Yaz

**Gereksinim:** `urunler` tablosundan, fiyatı **3000 TL'nin altındaki** ürünleri, **ucuzdan pahalıya** sıralı olarak, yalnızca **ad ve fiyat** sütunlarıyla listele.

Yaz, çalıştır, sonra referansla karşılaştır.

<details><summary>Referans çözüm ve doğrulanmış çıktı</summary>

```sql
SELECT ad, fiyat FROM egitim.urunler WHERE fiyat < 3000 ORDER BY fiyat;
```

```
         ad          |  fiyat
---------------------+---------
 USB-C Hub 10 Port   | 1500.00
 Erkek Spor Ayakkabi | 1800.00
 Kadin Kislik Mont   | 2800.00
(3 rows)
```

**Kontrol listesi:** (1) yalnız `ad, fiyat` — `SELECT *` değil; (2) `WHERE fiyat < 3000` — sayı, tırnaksız; (3) `ORDER BY fiyat` — `ASC` varsayılan, ucuzdan pahalıya; (4) `;` ile bitti.
</details>

#### SV4 — Üretim Senaryosu (bu yapılmadan [M01](M01_iliskisel_model.md)'e geçme)

**Senaryo.** Bir yönetici panosu için üç küçük sorgu isteniyor. Üçünü de kendin yaz, çalıştır ve çıktısını **kaydet** ([M01](M01_iliskisel_model.md)'e geçerken elinde çalışan örnekler olsun):

1. `kullanicilar` tablosundaki **kaç farklı rol** olduğunu göster. *(İpucu: `DISTINCT`.)*
2. **En pahalı 3 ürünün** adını ve fiyatını göster. *(İpucu: `ORDER BY ... DESC` + `LIMIT`.)*
3. Adında **"Pro"** geçen ürünleri göster. *(İpucu: `LIKE`.)*

Her sorgu için: yazdığın SQL + gerçek çıktı + bir cümleyle "bu sorgu ne yapıyor". Referanslar §5 Örnek 10, 6 ve 9'dadır — ama **önce kendin dene.**

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — `SELECT *`'a alışkanlık

```sql
SELECT * FROM egitim.urunler;   -- keşif için tamam, üretimde riskli
```
**Neden dikkat:** `*` bugün 10 sütun getirir, tabloya yarın sütun eklenirse sorgun sessizce daha fazla veri taşır; uygulama kodu sütun sırasına bel bağlamışsa kırılır. Keşifte (`bu tabloda ne var?`) serbest; kalıcı sorguda **sütunları adıyla yaz**.
**Doğrusu:** `SELECT ad, fiyat FROM ...`

#### Tuzak 2 — Metni tırnaksız yazmak

```sql
SELECT * FROM egitim.kullanicilar WHERE rol = admin;   -- HATA
```
```
ERROR:  column "admin" does not exist
```
**Neden:** Tırnaksız `admin`i motor bir **sütun adı** sanır. Metin değeri her zaman tek tırnak: `'admin'`. Üç motorda da aynı hata: SQLite `no such column: admin`, MySQL `Unknown column 'admin'`.
**Doğrusu:** `WHERE rol = 'admin'`

#### Tuzak 3 — `;` unutmak

İstemci sorguyu çalıştırmaz, yeni satırda bekler (bazen `->` veya `...>` ipucu verir). Yeni başlayanın "takıldım, hiçbir şey olmuyor" anının en sık sebebi.
**Doğrusu:** Her sorguyu `;` ile bitir.

#### Tuzak 4 — Sütun adını yanlış yazmak

```sql
SELECT isimm FROM egitim.kullanicilar;   -- fazladan m
```
```
ERROR:  column "isimm" does not exist
HINT:  Perhaps you meant to reference the column "kullanicilar.isim".
```
**Neden:** Sütun adı birebir doğru olmalı. PostgreSQL yardımsever bir `HINT` verir (doğrusunu önerir) — hata mesajını **oku**, çoğu zaman çözüm oradadır.
**Doğrusu:** `SELECT isim ...` — tablonun sütun adlarını görmek için önce `SELECT * FROM ... LIMIT 1` çalıştır.

#### Tuzak 5 — `ORDER BY` olmadan sıra beklemek

`ORDER BY` yazmazsan satırların sırası **garantisiz**dir; bugün id sırasında gelebilir, yarın başka türlü. "Sonuçlar karışık geliyor" bir hata değil, sıra belirtmemiş olmanın sonucudur.
**Doğrusu:** Belirli bir sıra istiyorsan her zaman `ORDER BY` ekle.

---

### 8. GÜVENLİK GÖZÜYLE

Bu seviyede güvenlik tek bir alışkanlıkla başlar: **`SELECT` okur, veriyi değiştirmez.** Bu modülün hiçbir sorgusu tabloya dokunmadı — hepsi güvenle tekrar çalıştırılabilir. Veri değiştiren komutlar (`INSERT`, `UPDATE`, `DELETE`, `DROP`) ayrıdır ve dikkat ister; onları [M09](M09_veri_butunlugu.md)'dan itibaren, geri alma (transaction) güvenlik ağıyla birlikte göreceğiz.

Bir uyarı bugünden: uygulamalar SQL sorgularını çoğu zaman kullanıcı girdisiyle kurar (arama kutusu vb.). Girdiyi doğrudan sorgu metnine yapıştırmak **SQL injection** açığıdır — bu, müfredatın en ciddi güvenlik konularından biri ([M06a](M06a_subquery_exists.md) §8 ve [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)). Şimdilik bilmen gereken tek şey: elle sorgu yazmak ile uygulamanın sorgu üretmesi farklı sorumluluklar taşır; ikincisinin güvenli yolu "parametreli sorgu"dur ve zamanı gelince göreceğiz.

---

### 9. PERFORMANS BOYUTU

Bu seviyede tek pratik kural: **yalnızca ihtiyacın olan sütunu ve satırı iste.** `SELECT *` ile tüm sütunları çekmek, `WHERE`/`LIMIT` olmadan milyonlarca satır taramak — küçük seed veride fark etmez ama büyük tabloda yavaşlığın ilk sebebidir.

Bir sorgunun *neden* yavaş olduğunu ve motorun onu *nasıl* çalıştırdığını okumak (`EXPLAIN`), bu müfredatın en güçlü becerilerinden biridir — ama önce sorgu yazmayı akıcılaştırman gerek. Plan okuma [M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md) ve [M11](M11_query_planner_explain.md)'de; oraya vardığında bu modülde yazdığın sorguların motor içinde nasıl bir yol izlediğini göreceksin.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — "En üstteki N" (`ORDER BY ... DESC LIMIT n`)
"En pahalı 5 ürün", "en yeni 10 sipariş", "en çok stoklu 3 ürün" — hepsi tek kalıp:
```sql
SELECT ad, fiyat FROM egitim.urunler ORDER BY fiyat DESC LIMIT 5;
```
Dashboard'ların, "öne çıkanlar" bölümlerinin, sıralama tablolarının temeli budur.

#### Desen 2 — Basit arama (`LIKE`)
Kullanıcının yazdığı bir kelimeyi ürün adında aramak:
```sql
SELECT ad, fiyat FROM egitim.urunler WHERE ad LIKE '%Pro%';
```
Gerçek uygulamalarda bu, büyük/küçük harf duyarsız arama (`ILIKE` [PostgreSQL]) ve tam-metin aramaya ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)'daki GIN index) evrilir — ama iskeleti bu.

#### Desen 3 — Filtreli liste
Bir kategorideki, belirli fiyat aralığındaki, stokta olan ürünler — kullanıcının seçtiği filtrelerin `AND` ile birleşimi:
```sql
SELECT ad, fiyat FROM egitim.urunler
WHERE fiyat BETWEEN 1000 AND 40000 AND stok_adedi > 0
ORDER BY fiyat;
```
Her e-ticaret "filtrele" ekranının arkasında bunun bir sürümü çalışır.

---

### 11. MİNİ PROJE — "Ürün Vitrini" Sorgu Seti

**Görev.** Küçük bir ürün vitrini sayfası için dört sorgu yaz. Hepsi tek tablo (`egitim.urunler`), tek `SELECT`. Her biri için: SQL + çıktı + bir cümle açıklama.

1. **Vitrin ana listesi:** tüm ürünlerin adı ve fiyatı, pahalıdan ucuza sıralı.
2. **Bütçe köşesi:** 3000 TL altı ürünler, ucuzdan pahalıya.
3. **Tükenenler:** stok adedi 0 olan ürünler (ad + stok).
4. **Öne çıkan:** en pahalı tek ürün.

<details><summary>Referans çözümler ve doğrulanmış çıktılar</summary>

```sql
-- 1
SELECT ad, fiyat FROM egitim.urunler ORDER BY fiyat DESC;
-- 10 satir, MacBook (75000) en ustte, USB-C Hub (1500) en altta

-- 2
SELECT ad, fiyat FROM egitim.urunler WHERE fiyat < 3000 ORDER BY fiyat;
-- 3 satir: USB-C Hub 1500, Erkek Spor Ayakkabi 1800, Kadin Kislik Mont 2800

-- 3
SELECT ad, stok_adedi FROM egitim.urunler WHERE stok_adedi = 0;
```
```
         ad          | stok_adedi
---------------------+------------
 Erkek Spor Ayakkabi |          0
(1 row)
```
```sql
-- 4
SELECT ad, fiyat FROM egitim.urunler ORDER BY fiyat DESC LIMIT 1;
```
```
         ad         |  fiyat
--------------------+----------
 MacBook Pro 14 inc | 75000.00
(1 row)
```

Dört sorgu da §5'te öğrenilen araçların (sütun seçimi, `WHERE`, `ORDER BY`, `LIMIT`) birer birleşimidir — yeni hiçbir kavram yok, yalnızca birleştirme.
</details>

**Teslim:** 4 çalışan sorgu + çıktıları + birer cümle. Bu, [M01](M01_iliskisel_model.md)'e geçmeden "tek tablodan okuma"yı gerçekten yapabildiğinin kanıtı.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M00](../cevaplar/M00_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

Hepsi gerçek çalıştırma gerektirir; cevabını çıktıyla destekle.

**S1.** `SELECT ad FROM egitim.urunler` ile `SELECT * FROM egitim.urunler` arasındaki fark nedir? Hangi durumda hangisini kullanırsın?

**S2.** Şu sorgu hata veriyor. Nedenini bul ve düzelt:
```sql
SELECT ad, fiyat FROM egitim.urunler WHERE ad = MacBook Pro 14 inc;
```

**S3.** "En ucuz 2 ürünü" getiren bir sorgu yaz. `ORDER BY`'ın yönünü (`ASC`/`DESC`) neden bu şekilde seçtiğini açıkla.

**S4.** `WHERE fiyat < 40000 AND stok_adedi > 10` sorgusu 4 satır döndürüyor. `AND`'i `OR` yaparsan satır sayısı artar mı azalır mı? Önce tahmin et, sonra çalıştırıp doğrula.

**S5.** `SELECT DISTINCT rol FROM egitim.kullanicilar` neden 3 satır döndürüyor, oysa tabloda 10 kullanıcı var? `DISTINCT`'i kaldırırsan ne olur?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Motor istemcisini açıp bir sorgu çalıştırabiliyorum | ☐ Evet ☐ Hayır | |
| `SELECT`/`FROM`/`WHERE`'in her birinin ne yaptığını söyleyebiliyorum | ☐ Evet ☐ Hayır | |
| Belirli sütunları seçip belirli satırları süzebiliyorum | ☐ Evet ☐ Hayır | |
| `ORDER BY` ve `LIMIT` ile "en üstteki N" sorgusu yazıyorum | ☐ Evet ☐ Hayır | |
| Metni tırnak içinde, sayıyı tırnaksız yazmam gerektiğini biliyorum | ☐ Evet ☐ Hayır | |
| `AND`/`OR`/`IN`/`BETWEEN`/`LIKE` ile koşul kurabiliyorum | ☐ Evet ☐ Hayır | |
| Bir hata mesajını okuyup (yanlış sütun, tırnaksız metin) nedenini buluyorum | ☐ Evet ☐ Hayır | |
| `SELECT`'in tabloyu değiştirmediğini, bir sonuç seti ürettiğini anlıyorum | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M00 — SQL'E İLK ADIM
──────────────────────────────────────────────────────────
Temel Kavram     : Tablo = satırlar (kayıtlar) + sütunlar (alanlar).
                   SELECT okur, tabloyu DEĞİŞTİRMEZ; sonuç seti döndürür.

Sorgu iskeleti   : SELECT <sütunlar>    ← ne görmek istiyorsun
                   FROM   <tablo>       ← nereden
                   WHERE  <koşul>       ← hangi satırlar
                   ORDER BY <sütun> [DESC]   ← sırala
                   LIMIT  <n>;          ← ilk N

Anahtar Sözdizimi:
  SELECT * FROM urunler;                 -- tüm sütunlar
  SELECT ad, fiyat FROM urunler;         -- seçili sütunlar
  WHERE fiyat < 5000                     -- sayı: tırnaksız
  WHERE rol = 'satici'                   -- metin: tek tırnak
  WHERE rol IN ('admin','satici')        -- listeden biri
  WHERE fiyat BETWEEN 2000 AND 5000      -- aralık (iki uç dahil)
  WHERE ad LIKE '%Pro%'                  -- metin deseni (% = herhangi)
  ORDER BY fiyat DESC LIMIT 3            -- en pahalı 3
  SELECT DISTINCT rol ...                -- tekrarları sil
  SELECT ad AS urun_adi ...              -- sütuna takma ad

Altın Kural      : Yalnızca ihtiyacın olan sütunu ve satırı iste.
Tuzak            : Metni tırnaksız yazmak → "column does not exist".
                   Her sorgu ; ile biter.
──────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL 17 — `SELECT`:** https://www.postgresql.org/docs/17/sql-select.html
- **PostgreSQL 17 — Tutorial: The SELECT Statement:** https://www.postgresql.org/docs/17/tutorial-select.html
- **SQLite — `SELECT`:** https://sqlite.org/lang_select.html
- **MySQL 8.4 — `SELECT` Statement:** https://dev.mysql.com/doc/refman/8.4/en/select.html
- **PostgreSQL 17 — Pattern Matching (`LIKE`):** https://www.postgresql.org/docs/17/functions-matching.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Artık tek bir tablodan sütun seçip satır süzebiliyor, sıralayıp sınırlayabiliyorsun. `SELECT ad, fiyat FROM egitim.urunler WHERE fiyat < 5000` satırı artık yabancı değil — her parçasının ne yaptığını biliyorsun.

Ama bir şeyi fark etmiş olabilirsin: `DISTINCT` (Örnek 10) "tekrarları sil" dedi. Neden bir tablo aynı satırı iki kez barındırabilir ki? `WHERE rol = 'satici'` "koşulu sağlayanlar" dedi — peki koşul bir NULL (boş hücre, Örnek 1'deki `ust_id`) ile karşılaşınca ne olur? Bu sorular seni SQL'in *neden* böyle davrandığına götürür.

**[M01](M01_iliskisel_model.md) — İlişkisel Model & Küme-Temelli Düşünme** tam buradan başlar: bir tablonun aslında ne olduğunu (küme mi, çokküme mi?), `SELECT`'in ilişkisel cebirdeki karşılığını, ve programlama alışkanlıklarının (döngü, sıra) SQL'de neden işe yaramadığını kurar. Bu modülde *nasıl* yazıldığını öğrendin; [M01](M01_iliskisel_model.md) *neden* öyle olduğunu verir — ve o "neden", ilerideki her modülün temelidir.

**[M01](M01_iliskisel_model.md)'e geçmeden SV4'ü ve mini projeyi tamamla.** Sorgu yazmak yüzerek öğrenilir; okuyarak değil. Elinde kendi yazdığın, çalışan bir avuç sorgu olmadan [M01](M01_iliskisel_model.md)'in teorisi soyut kalır.

---

## 🔗 Bağlantılar

### ➡️ Sıradaki Modüller
- [M01 — İlişkisel Model & Küme-Temelli Düşünme](M01_iliskisel_model.md)

### 💡 Temel Kavramlar
- `SELECT`
- `FROM`
- `WHERE`
- `ORDER BY`
- `LIMIT`
- `DISTINCT`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
