---
id: M01
title: "İlişkisel Model & Küme-Temelli Düşünme"
subtitle: "Relation, tuple, attribute, ilişkisel cebir"
phase: "Faz-1 Temel"
difficulty: başlangıç
motors: [postgresql, sqlite, mysql]
tags:
  - ilişkisel-model
  - küme-teorisi
  - null
  - ilişkisel-cebir
  - deklaratif
prereqs: ["[[M00_ilk_adim|M00]]", "[[M00b_veri_tipleri_ddl_dml|M00b]]"]
next: ["[[M02_select_temelleri|M02]]"]
kavramlar: ["relation", "tuple", "attribute", "domain", "PRIMARY KEY", "NULL", "DISTINCT", "ilişkisel-cebir"]
ozet: "İlişkisel cebir (σπ×⋈∪∩−), küme vs bag farkı, NULL'a ilk temas, deklaratif düşünme."
type: modül
---

# MODÜL [M01](M01_iliskisel_model.md): İLİŞKİSEL MODEL & KÜME-TEMELLİ DÜŞÜNME
## Faz: Temel | Motor: PostgreSQL 17.10 · SQLite 3.52.0 | Süre: ~3 saat

---

### META
- **Bağımlılık:** [M00](M00_ilk_adim.md) (SQL'e İlk Adım — temel `SELECT`/`FROM`/`WHERE` sözdizimi) + [M00b](M00b_veri_tipleri_ddl_dml.md) (veri tipleri, `CREATE TABLE`, `INSERT`/`UPDATE`/`DELETE`, işlem). Hiç SQL yazmadıysan önce [M00](M00_ilk_adim.md)'ı bitir; bu modül temel sorgu yazmayı bildiğini varsayar ve *neden* öyle olduğuna iner.
- **Sonraki:** [M02](M02_select_temelleri.md) (SELECT Temelleri — Filtre, Sıralama, NULL Semantiği)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m01.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** relation (ilişki), tuple, attribute, domain (değer kümesi), küme vs bag (çoklu küme), ilişkisel cebir (σ π × ⋈ ∪ ∩ −), kapalılık (closure), deklaratif sorgulama, aday anahtar, NULL'un ilk teması

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Bir relation'ın matematiksel tanımını (tuple kümesi), ilişkisel cebirin altı temel operatörünü ve SQL karşılıklarını.
- **Anlar:** SQL tablosunun neden *küme* değil *bag* olduğunu ve `DISTINCT`'in bu sapmanın telafisi olarak var olduğunu.
- **Uygular:** σ (seçim), π (izdüşüm), × (kartezyen), ∪/∩/− operatörlerini seed veritabanında SQL'e çevirir.
- **Analiz eder:** İki farklı yazılmış ama mantıksal olarak eşdeğer sorgunun aynı execution plan'a düştüğünü `EXPLAIN` ile gösterir.
- **Değerlendirir:** PostgreSQL'in katı domain zorlamasıyla SQLite'ın tip afinitesi arasındaki tercihi, veri bütünlüğü riski açısından yargılar.
- **Yeni durumda üretir:** Verilen bir iş kuralını döngü kurmadan, tek bir küme ifadesi olarak yazar.

---

### 2. NEDEN BU MODÜL VAR?

Bir e-ticaret ekibinde raporlama görevi alan bir backend geliştirici, "son 30 günde birden fazla sipariş veren müşterileri bul" isteğini şöyle çözdü: uygulama katmanında tüm kullanıcıları çekti, her biri için ayrı bir sorgu ile siparişleri saydı, sonuçları Python'da filtreledi. 10 kullanıcıda çalıştı. Üretimde 400.000 kullanıcı vardı; rapor 40 dakika sürdü ve veritabanını bağlantı havuzu tükenene kadar zorladı.

Hata sorgu sözdiziminde değildi — **düşünme modelindeydi**. Geliştirici SQL'i "satır satır gezilecek bir veri kaynağı" olarak gördü. Oysa SQL'in tamamı, tek bir işlemde *kümeler* üzerinde tanımlanmış cebir üzerine kuruludur. Bu modül, o modeli en baştan doğru kurar. Buradaki her sonraki modül (JOIN, GROUP BY, window function, index) bu temelin üstüne oturur; temel yanlışsa hepsi ezber olur.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Relation nedir?

Matematikte bir **relation**, domain'lerin kartezyen çarpımının bir alt kümesidir:

```
R ⊆ D₁ × D₂ × ... × Dₙ
```

Somutlaştıralım. `kullanicilar` tablosunun basitleştirilmiş hali:

```
D_id   = { 1, 2, 3, ... }                  (tam sayılar)
D_rol  = { 'musteri', 'admin', 'satici' }  (izinli roller)

R ⊆ D_id × D_rol
R = { (1,'admin'), (2,'satici'), (4,'musteri'), ... }
```

Buradan üç sonuç doğrudan çıkar — ve üçü de programcı sezgisine terstir:

| Özellik | Sonuç | Programcı sezgisi neden yanılır |
|---------|-------|--------------------------------|
| Küme **sırasızdır** | Satırların "doğal sırası" YOKTUR | Array/list düşünürsün, ama `ORDER BY` yoksa sıra garanti değildir |
| Küme **tekrarsızdır** | Aynı tuple iki kez bulunamaz | Tabloya aynı satırı iki kez yazabilirsin — teori burada çatlar (§3.2) |
| Tuple **konumla değil isimle** erişilir | `SELECT *` sütun sırasına bel bağlamak kırılgandır | `row[0]` refleksi |

#### 3.2 SQL'in teoriden ilk sapması: tablo bir *bag*'dir

İlişkisel model küme der; SQL **bag** (çoklu küme / multiset) uygular. Yani SQL tablosu tekrar eden satır barındırabilir.

Bu tarihsel bir taviz: tekrarı otomatik elemek her sorguda sıralama veya hash gerektirir; bu da pahalıdır. SQL "istersen sen ödersin" der — ve faturayı `DISTINCT` olarak keser.

**`DISTINCT` bir stil tercihi değil, teoriye geri dönüş operatörüdür.** Kavramsal olarak nereye ait olduğunu bilmek, onu ne zaman yazacağını da belirler.

#### 3.3 İlişkisel cebir — altı operatör

Her SQL sorgusu, planner tarafından bu operatörlerin bir ağacına çevrilir:

| Cebir | Ad | SQL karşılığı | Ne yapar |
|-------|-----|--------------|----------|
| σ (sigma) | selection / seçim | `WHERE` | Satırları **süzer** (yatay kesim) |
| π (pi) | projection / izdüşüm | `SELECT` listesi | Sütunları **seçer** (dikey kesim) |
| × | cartesian product | `CROSS JOIN` | Her satırı her satırla eşler |
| ⋈ | join / birleşim | `JOIN ... ON` | σ(×) — koşullu kartezyen |
| ∪ ∩ − | union, intersect, difference | `UNION`, `INTERSECT`, `EXCEPT` | Küme işlemleri |

#### 3.4 Kapalılık (closure) — SQL'in birleştirilebilirliğinin kaynağı

Her operatörün girdisi bir relation, **çıktısı da bir relation**'dır. Sistem kendi üzerine kapalıdır.

Pratik sonucu şudur: bir sorgunun çıktısını başka bir sorgunun girdisi yapabilirsin. Subquery ([M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)), CTE ([M07](M07_cte.md)) ve view ([M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md)) ayrı ayrı öğrenilecek "özellikler" değildir — hepsi kapalılığın doğal sonucudur. Bunu şimdi kavrarsan, o modüller sana yeni bir şey öğretmeyecek; sadece sözdizimi verecek.

#### 3.5 Deklaratif vs imperatif — asıl kırılma noktası

İmperatif dilde **nasıl** yapılacağını yazarsın:

```python
sonuc = []
for k in kullanicilar:          # sen döngüyü kurdun
    if k.rol == 'musteri':      # sen filtreyi sıraladın
        sonuc.append(k.isim)    # sen belleği yönettin
```

SQL'de yalnızca **ne** istediğini yazarsın:

```sql
SELECT isim FROM kullanicilar WHERE rol = 'musteri';
```

Döngüyü kimin kuracağına, filtreyi ne zaman uygulayacağına, belleği nasıl yöneteceğine **query planner** karar verir. Bu bir kolaylık değil, bir yetki devridir: planner'ın istatistik (§ [M11](M11_query_planner_explain.md)) ve index (§ [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)) bilgisi senden fazladır. Ona ne istediğini söylersen seni geçer; nasıl yapacağını dikte edersen elini bağlarsın.

> **Anahtar sezgi:** SQL'de satır düşünmezsin, küme düşünürsün. `for` döngüsü kurma isteği geldiğinde, o istek neredeyse her zaman bir JOIN, bir GROUP BY veya bir küme operatörünün maskelenmiş halidir.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

ISO/IEC 9075 tabloları **bag** olarak tanımlar. `UNION`, `INTERSECT`, `EXCEPT` varsayılan olarak **küme** semantiğindedir (tekrarı siler); `ALL` eklendiğinde bag semantiğine döner. Bu asimetri kritiktir: `SELECT` bag üretir, küme operatörleri küme üretir.

#### 4.2 PostgreSQL Davranışı `[PostgreSQL]`

- Domain zorlaması **katıdır**: bir `INT` sütuna metin yazılamaz, denenirse ifade hata verir.
- Sayısal daraltmada **sessiz yuvarlama** yapar: `3.7` → `4` (hata değil!). Bu, katı motorda bile dikkat gerektiren bir kenar durumdur.
- Üç küme operatörünü de (`UNION`/`INTERSECT`/`EXCEPT`) ve `ALL` varyantlarını tam destekler.
- `ALTER TABLE ... ADD PRIMARY KEY` destekler; tekrar varsa unique index kurulamadığı için reddeder.

#### 4.3 SQLite Davranışı `[SQLite]`

- **Tip afinitesi** uygular: sütun tipi bir *öneri*dir, zorlama değil. `INTEGER` sütuna `'merhaba'` yazılabilir ve `text` olarak saklanır (§5, Örnek 8).
- `NUMERIC` bir **afinitedir**, kesin ondalık tip değildir: `NUMERIC`/`DECIMAL(10,2)` sütuna yazılan `19.99` tam sayıya çevrilemediği için `REAL` (kayan nokta) olarak saklanır → para hesabında kayan nokta riski ([M09](M09_veri_butunlugu.md)'da ele alınır).
- `ALTER TABLE ... ADD PRIMARY KEY` **desteklenmez** — tabloyu yeniden oluşturmak gerekir.
- Küme operatörleri ve NULL semantiği PostgreSQL ile aynıdır (§5'te doğrulandı).

#### 4.4 MySQL Davranışı `[MySQL]`

✅ **DOĞRULANDI** — MySQL 8.4.10 LTS üzerinde gerçek motorda çalıştırıldı.

**Küme operatörleri çalışıyor.** `INTERSECT` ve `EXCEPT` MySQL 8.0.31'de eklendi; bu sürümde PostgreSQL ile aynı sonucu veriyor:

```sql
SELECT urun_id FROM siparis_kalemleri WHERE siparis_id=8
INTERSECT SELECT urun_id FROM siparis_kalemleri WHERE siparis_id=10;   -- 7
-- EXCEPT ile → 8
```

Bag/küme ayrımı (`10` / `3`) ve kartezyen çarpım (`100`) da PostgreSQL ile birebir aynı.

**Domain zorlaması — PostgreSQL ile SQLite arasında bir orta yol.** MySQL'in davranışı `sql_mode`'a bağlıdır ve varsayılan **katıdır**:

```sql
SELECT @@sql_mode;
-- ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,
-- ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
```

`STRICT_TRANS_TABLES` açıkken PostgreSQL gibi reddeder:

```sql
INSERT INTO domain_testi VALUES ('merhaba');
-- ERROR 1366 (HY000): Incorrect integer value: 'merhaba' for column 'x' at row 1
INSERT INTO domain_testi VALUES (3.7);
SELECT x FROM domain_testi;   -- 1, 4  ← PostgreSQL gibi yuvarladı
```

Ama katı mod **kapatılabilir** ve o zaman SQLite'a benzer davranır — üstelik veriyi `0`'a çevirerek:

```sql
SET SESSION sql_mode='';
INSERT INTO domain_testi VALUES ('merhaba');
SELECT x FROM domain_testi;   -- 1, 4, 0   ← 'merhaba' sessizce 0 oldu
SHOW WARNINGS;
-- Warning | 1366 | Incorrect integer value: 'merhaba' for column 'x' at row 1
```

**Üç motorun karşılaştırması:**

| Motor | `INT` sütuna `'merhaba'` | Sonuç |
|---|---|---|
| PostgreSQL 17 | **Her zaman reddeder** | `ERROR` |
| MySQL 8.4 (varsayılan) | **Reddeder** | `ERROR 1366` |
| MySQL 8.4 (`sql_mode=''`) | Kabul eder, `0` yazar | yalnızca `Warning` |
| SQLite 3.52 | Kabul eder, `text` saklar | sessiz |

**Ders:** MySQL'de veri bütünlüğü bir *yapılandırma* meselesidir. `sql_mode` üretimde denetlenmesi gereken bir ayardır — çünkü aynı `INSERT` iki sunucuda farklı davranabilir ve fark yalnızca bir `Warning` olarak görünür.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

> **Ön bilgi — bu bölümde henüz öğretilmemiş araçlar geçiyor.** Örneklerin bazıları kavramı *göstermek* için ileride öğretilecek araçları kullanır. Şimdilik yalnız şu kadarını bil, ayrıntısı kendi modülünde:
> - `count(*)` — satır sayar; `count(sutun)` NULL olmayanları sayar → [M05](M05_aggregate_group_by.md)
> - `GROUP BY` — satırları gruplayıp grup başına bir sonuç üretir → [M05](M05_aggregate_group_by.md)
> - `JOIN` — iki tabloyu bir koşulla yan yana getirir → [M03](M03_join_turleri.md)
> - Alt sorgu `(SELECT ...)` — bir sorgunun içinde başka sorgu → [M06a](M06a_subquery_exists.md)
> - `ctid` — PostgreSQL'de satırın fiziksel adresi (sayfa, sıra); kimlik değildir, değişebilir → [M13b](M13b_mvcc_icten_disa.md)
> - `EXPLAIN ANALYZE` — sorguyu çalıştırıp planını ve süresini gösterir → [M04a](M04a_join_mekanigi.md) (101), [M11](M11_query_planner_explain.md)
> Bu araçları **anlamadan** örneklerin sonucunu okuyabilirsin; yazmaları beklenmiyor.

> Aşağıdaki tüm çıktılar `sql_egitim` veritabanında PostgreSQL 17.10 ve `seed/egitim.db` üzerinde SQLite 3.52.0 ile **gerçekten çalıştırılmıştır.**

#### Örnek 1 — Tablo bir bag'dir

```sql
SELECT rol FROM kullanicilar ORDER BY rol;
```

```
   rol
---------
 admin
 musteri
 musteri
 musteri
 musteri
 musteri
 musteri
 musteri
 satici
 satici
(10 rows)
```

10 satır, ama yalnızca 3 farklı değer. Bu bir küme değildir.

#### Örnek 2 — `DISTINCT` ile kümeye dönüş

```sql
SELECT DISTINCT rol FROM kullanicilar ORDER BY rol;
```

```
   rol
---------
 admin
 musteri
 satici
(3 rows)
```

#### Örnek 3 — İki kardinaliteyi yan yana koy

```sql
SELECT count(*) AS bag_kardinalite,
       count(DISTINCT rol) AS kume_kardinalite
FROM kullanicilar;
```

```
 bag_kardinalite | kume_kardinalite
-----------------+------------------
              10 |                3
```

**Yorum:** `count(*)` bag'in boyu, `count(DISTINCT rol)` π(rol) izdüşümünün gerçek küme boyu. Aradaki 7 fark, SQL'in teoriden sapmasının sayısal ölçüsüdür.

#### Örnek 4 — σ (seçim): `WHERE`

```sql
SELECT id, isim, rol FROM kullanicilar WHERE rol = 'satici' ORDER BY id;
```

```
 id | isim |  rol
----+------+--------
  2 | Ali  | satici
  3 | Ayse | satici
(2 rows)
```

#### Örnek 5 — π (izdüşüm) tekrar üretir

```sql
SELECT rol FROM kullanicilar WHERE rol <> 'admin' ORDER BY rol;   -- 9 satır
SELECT DISTINCT rol FROM kullanicilar WHERE rol <> 'admin';       -- 2 satır
```

```
(9 rows)     ← π bag olarak
(2 rows)     ← π küme olarak
```

**Yorum:** Cebirde π(rol) her zaman kümedir. SQL'de değildir. Fark tam olarak `DISTINCT` kadardır.

#### Örnek 6 — × (kartezyen çarpım)

```sql
SELECT (SELECT count(*) FROM kullanicilar) AS sol,
       (SELECT count(*) FROM urunler)      AS sag,
       (SELECT count(*) FROM kullanicilar CROSS JOIN urunler) AS carpim;
```

```
 sol | sag | carpim
-----+-----+--------
  10 |  10 |    100
```

**Yorum:** |R × S| = |R| · |S|. 10×10 = 100 — çarpımsal büyüme. 400.000 kullanıcı × 50.000 ürün = 20 milyar satır. Kazara kartezyen (`ON` koşulu unutulmuş JOIN), üretimde veritabanı düşüren en yaygın hatadır. [M03](M03_join_turleri.md)'te bunun sözdizimsel tuzağını göreceğiz.

#### Örnek 7 — ∪ ∩ − : küme operatörleri

```sql
-- ∪ UNION (küme: tekrarı siler)
SELECT sehir FROM adresler WHERE kullanici_id = 4
UNION
SELECT sehir FROM adresler WHERE kullanici_id = 5;
```

```
  sehir
----------
 Ankara
 Istanbul
(2 rows)
```

```sql
-- ∪ UNION ALL (bag: tekrarı korur)
SELECT sehir FROM adresler WHERE kullanici_id = 4
UNION ALL
SELECT sehir FROM adresler WHERE kullanici_id = 5;
```

```
  sehir
----------
 Istanbul
 Istanbul
 Ankara
(3 rows)
```

**Yorum:** Kullanıcı 4'ün iki adresi de İstanbul'da. `UNION` bunu tek satıra indirdi, `UNION ALL` korudu. **Aradaki fark bir performans ayarı değil, anlamsal bir karardır** — "kaç farklı şehir?" ile "kaç adres kaydı?" farklı sorulardır. `UNION ALL` ayrıca daha ucuzdur (tekrar eleme adımı yoktur); tekrar zaten imkânsızsa `ALL` kullanmak hem doğru hem hızlıdır.

```sql
-- ∩ INTERSECT: iki siparişte de geçen ürün
SELECT urun_id FROM siparis_kalemleri WHERE siparis_id = 8
INTERSECT
SELECT urun_id FROM siparis_kalemleri WHERE siparis_id = 10;
```

```
 urun_id
---------
       7
(1 row)
```

```sql
-- − EXCEPT: 8'de olup 10'da olmayan
SELECT urun_id FROM siparis_kalemleri WHERE siparis_id = 8
EXCEPT
SELECT urun_id FROM siparis_kalemleri WHERE siparis_id = 10;
```

```
 urun_id
---------
       8
(1 row)
```

#### Örnek 8 — Domain zorlaması: iki motor, iki felsefe

Bu, [M01](M01_iliskisel_model.md)'in en önemli motor farkıdır.

```sql
-- [PostgreSQL] test_m01 izole şemasında
CREATE TABLE test_m01.domain_testi (x INT);
INSERT INTO test_m01.domain_testi VALUES (1);
INSERT INTO test_m01.domain_testi VALUES ('merhaba');
INSERT INTO test_m01.domain_testi VALUES (3.7);
SELECT x, pg_typeof(x) AS gercek_tip FROM test_m01.domain_testi;
```

```
CREATE TABLE
INSERT 0 1
ERROR:  invalid input syntax for type integer: "merhaba"
LINE 1: INSERT INTO test_m01.domain_testi VALUES ('merhaba');
                                                  ^
INSERT 0 1
 x | gercek_tip
---+------------
 1 | integer
 4 | integer
(2 rows)
```

```sql
-- [SQLite] aynı test
CREATE TABLE test_m01_domain (x INTEGER);
INSERT INTO test_m01_domain VALUES (1), ('merhaba'), (3.7);
SELECT x, typeof(x) AS gercek_tip FROM test_m01_domain;
```

```
   x     gercek_tip
-------  ----------
      1  integer
merhaba  text
    3.7  real
```

**Yorum — üç ayrı ders:**

1. **PostgreSQL domain'i zorlar.** `'merhaba'` reddedildi. D_x = tam sayılar kümesi ihlal edilemedi; relation matematiksel tanımına sadık kaldı.
2. **SQLite domain'i zorlamaz.** `INTEGER` sütunda `text` ve `real` yan yana duruyor. SQLite'ta sütun tipi bir *afinite*dir — bir niyet beyanı, bir kısıt değil. İlişkisel teorinin domain kavramı burada uygulanmamıştır.
3. **Katı motorda bile sessiz dönüşüm var:** `3.7` hata vermedi, `4`'e yuvarlandı. PostgreSQL "reddet" ile "sessizce dönüştür" arasında tipe göre karar verir. Fiyat/miktar sütunlarında bu, fark edilmeyen veri kaybı demektir — [M09](M09_veri_butunlugu.md)'da `CHECK` ile kapatacağız.

#### Örnek 9 — Bag'i kümeye zorlamak: PRIMARY KEY

```sql
CREATE TABLE test_m01.cogul (x INT);
INSERT INTO test_m01.cogul VALUES (1),(1),(2);
SELECT x FROM test_m01.cogul ORDER BY x;
```

```
 x
---
 1
 1
 2
(3 rows)
```

```sql
ALTER TABLE test_m01.cogul ADD PRIMARY KEY (x);
```

```
ERROR:  could not create unique index "cogul_pkey"
DETAIL:  Key (x)=(1) is duplicated.
```

Tekrarı temizleyip yeniden dene:

```sql
DELETE FROM test_m01.cogul WHERE ctid NOT IN
  (SELECT min(ctid) FROM test_m01.cogul GROUP BY x);
ALTER TABLE test_m01.cogul ADD PRIMARY KEY (x);
SELECT x FROM test_m01.cogul ORDER BY x;
```

```
DELETE 1
ALTER TABLE
 x
---
 1
 2
(2 rows)
```

**Yorum:** İşte tam olarak bu, **bag'in kümeye dönüştüğü an**. Tablo varsayılan olarak bag'dir; `PRIMARY KEY` (veya `UNIQUE`) eklediğin anda o sütun üzerinde relation'ın tekrarsızlık aksiyomunu geri getirmiş olursun. Anahtar tasarımı bir "iyi pratik" değil, teorik doğruluğu geri kazanma işlemidir.

`[SQLite]` aynı işlem SQLite'ta yapılamaz:

```
Parse error near line 12: near "PRIMARY": syntax error
  ALTER TABLE test_m01_cogul ADD PRIMARY KEY (x);
                   error here ---^
```

SQLite'ta anahtar sonradan eklenemez; tablo yeniden oluşturulmalıdır. **Tasarım sırasında anahtarı düşünmemenin bedeli SQLite'ta çok daha ağırdır.**

#### Örnek 10 — Deklaratiflik kanıtı: yazım sırası planı değiştirmez

```sql
-- A: kullanicilar önce yazıldı
EXPLAIN (COSTS OFF)
SELECT k.isim, s.toplam_tutar
FROM kullanicilar k JOIN siparisler s ON s.kullanici_id = k.id
WHERE k.rol = 'musteri';
```

```
                      QUERY PLAN
-------------------------------------------------------
 Hash Join
   Hash Cond: (s.kullanici_id = k.id)
   ->  Seq Scan on siparisler s
   ->  Hash
         ->  Seq Scan on kullanicilar k
               Filter: ((rol)::text = 'musteri'::text)
(6 rows)
```

```sql
-- B: siparisler önce yazıldı — TERS SIRA
EXPLAIN (COSTS OFF)
SELECT k.isim, s.toplam_tutar
FROM siparisler s JOIN kullanicilar k ON k.id = s.kullanici_id
WHERE k.rol = 'musteri';
```

```
                      QUERY PLAN
-------------------------------------------------------
 Hash Join
   Hash Cond: (s.kullanici_id = k.id)
   ->  Seq Scan on siparisler s
   ->  Hash
         ->  Seq Scan on kullanicilar k
               Filter: ((rol)::text = 'musteri'::text)
(6 rows)
```

**Plan yorumu — satır satır:**

- İki plan **karakter karakter aynı.** Yazdığın sıra planner için bir bilgi değil, sadece bir ifade biçimidir.
- `Hash Join`: planner küçük tabloyu (`kullanicilar`) belleğe hash tablosu olarak alıp diğerini üzerinden geçirmeyi seçti. Mekaniği [M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md)'te.
- `Filter: ((rol)::text = 'musteri'::text)` **`Hash` düğümünün altında** duruyor: planner `WHERE` filtresini join'den *önce* uyguladı. Sen sorguda `WHERE`'i en sona yazmıştın; planner onu aşağı itti (*predicate pushdown*). Daha az satır hash'lenir.
- `Seq Scan`: index kullanılmadı. Bu tablolarda 10 satır var; rastgele erişim maliyeti sıralı okumadan yüksektir. Planner **doğru** karar verdi. Index'in ne zaman kazandığı [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)'un konusudur.

**Ders:** `WHERE`'i "verimli" sırayla yazmak, JOIN'leri "doğru" sırayla dizmek — bunlar SQL'de anlamsızdır. Sorguyu **okunabilirlik** için düzenle; verimliliği planner'a bırak.

#### Örnek 11 — Kartezyenin planda görünüşü

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM kullanicilar CROSS JOIN urunler;
```

```
                           QUERY PLAN
----------------------------------------------------------------
 Aggregate (actual rows=1 loops=1)
   ->  Nested Loop (actual rows=100 loops=1)
         ->  Seq Scan on kullanicilar (actual rows=10 loops=1)
         ->  Materialize (actual rows=10 loops=10)
               ->  Seq Scan on urunler (actual rows=10 loops=1)
 Planning Time: 0.024 ms
 Execution Time: 0.019 ms
(7 rows)
```

**Plan yorumu:**

- `Nested Loop` + **`Hash Cond` yok** = birleşme koşulu yok = kartezyen. Bu, plandaki kazara kartezyen imzasıdır; öğrenmesi gereken ilk teşhis işaretidir.
- `Materialize ... loops=10`: `urunler` bir kez okunup belleğe alındı, sonra 10 kez **yeniden tarandı**. `actual rows=10` iç düğümde tek geçişin satırı, `loops=10` tekrar sayısı → toplam 10×10 = 100.
- `Nested Loop actual rows=100` çarpımı doğruluyor.

#### Örnek 12 — Kapalılık: sorgunun çıktısı yine relation

```sql
SELECT rol, adet FROM (
  SELECT rol, count(*) AS adet FROM kullanicilar GROUP BY rol
) AS ozet
WHERE adet > 1
ORDER BY adet DESC;
```

```
   rol   | adet
---------+------
 musteri |    7
 satici  |    2
(2 rows)
```

**Yorum:** İçteki sorgu bir relation üretti (`ozet`), dıştaki onu bir tabloymuş gibi süzdü. `admin` (adet=1) elendi. Bu yapıyı [M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)'da subquery, [M07](M07_cte.md)'de CTE olarak yeniden göreceksin — ikisi de aynı kapalılık ilkesinin farklı sözdizimleri.

#### Örnek 13 — NULL ile ilk temas

```sql
SELECT (SELECT count(*) FROM siparisler WHERE adres_id = NULL)  AS esitlik_ile,
       (SELECT count(*) FROM siparisler WHERE adres_id IS NULL) AS is_null_ile,
       count(*)        AS toplam_satir,
       count(adres_id) AS adresli_satir
FROM siparisler;
```

```
 esitlik_ile | is_null_ile | toplam_satir | adresli_satir
-------------+-------------+--------------+---------------
           0 |           3 |           10 |             7
(1 row)
```

**Yorum:** `adres_id = NULL` **hata vermedi, sessizce 0 döndürdü.** Çünkü NULL "bilinmeyen"dir; bilinmeyene eşitlik sorusunun cevabı `TRUE` değil `UNKNOWN`'dır ve `WHERE` yalnızca `TRUE` olan satırları geçirir. Sessiz yanlış sonuç, gürültülü hatadan tehlikelidir. `count(*)` (10) satır sayar, `count(adres_id)` (7) NULL olmayan **değer** sayar. Üç değerli mantığın tamamı [M02](M02_select_temelleri.md)'de.

#### Örnek 14 — SQLite doğrulaması: aynı sorgular, aynı sonuçlar

```
##### S1 bag/küme kardinalite
bag_kardinalite  kume_kardinalite
---------------  ----------------
             10                 3

##### S3 INTERSECT / EXCEPT
urun_id = 7          (INTERSECT)
urun_id = 8          (EXCEPT)

##### S4 NULL semantiği
esitlik_ile  is_null_ile  toplam_satir  adresli_satir
          0            3            10              7
```

**Yorum:** Küme cebiri ve NULL semantiği iki motorda **birebir aynı**. Farklar tip sisteminde (Örnek 8) ve şema evriminde (Örnek 9) yoğunlaşıyor. Bu ayrımı bilmek taşınabilir SQL yazmanın temelidir.

Tip farkının somut görüntüsü:

```
##### S5 [SQLite]
 isim     ciro    tip
------  --------  ----
Mehmet  125300.0  real
```

```
##### [PostgreSQL] aynı sorgu
  isim  | siparis |   ciro
--------+---------+-----------
 Mehmet |       3 | 125300.00
```

`125300.0` (SQLite `real` = IEEE 754 kayan nokta) vs `125300.00` (PostgreSQL `numeric` = tam duyarlıklı ondalık). **Aynı sayı, farklı garanti.** Para ile çalışırken bu fark [M09](M09_veri_butunlugu.md)'da kritik hale gelecek.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

```bash
psql -d sql_egitim
```

```sql
SELECT durum FROM siparisler;
SELECT DISTINCT durum FROM siparisler;
SELECT count(*), count(DISTINCT durum) FROM siparisler;
```

**Gözlem sorusu:** İkinci sorgu kaç satır azalttı? Bu azalma tam olarak neyi ölçüyor?

#### SV2 — Modifiye Et & Hipotez Kur

Çalıştırmadan **önce** her birinin kaç satır döndüreceğini bir kâğıda yaz, sonra doğrula:

```sql
-- (a)
SELECT sehir FROM adresler UNION SELECT sehir FROM adresler;
-- (b)
SELECT sehir FROM adresler UNION ALL SELECT sehir FROM adresler;
-- (c)
SELECT sehir FROM adresler INTERSECT SELECT sehir FROM adresler;
-- (d)
SELECT sehir FROM adresler EXCEPT SELECT sehir FROM adresler;
```

**Hipotez kontrolü:** (a), (c) ve (d)'nin sonuçları küme teorisinden *önceden* bilinebilir mi? (R ∪ R = R, R ∩ R = R, R − R = ∅). (b) neden bu kuralı bozuyor? Bozan şey SQL mi, yoksa senin R'yi küme sanman mı?

#### SV3 — Sıfırdan Yaz

Aşağıdakileri **döngü kurmadan, tek sorgu** ile yaz. Her birini çalıştırıp doğrula:

1. Hiç sipariş vermemiş kullanıcıların e-postaları. *(İpucu: `EXCEPT`. `kullanici_id` kümesi ile düşün.)*
2. Hem yorum yapmış hem sipariş vermiş kullanıcıların id'leri. *(İpucu: `INTERSECT`.)*
3. `siparisler` tablosunda kaç farklı `adres_id` var? Bunu `count(*)` ile karşılaştır. `count(DISTINCT adres_id)` NULL'ları sayıyor mu? Örnek 13'teki 3 NULL nereye gitti?
4. Bir kartezyen çarpımın kardinalitesini `kategoriler` × `kullanicilar` için önce **hesapla**, sonra `count(*)` ile doğrula.

#### SV4 — Üretim Senaryosu `[ZORUNLU — atlanamaz]`

**Gereksinim:** Pazarlama ekibi "kampanya gönderilecek şehir listesi" istiyor. Liste **tekrarsız** olmalı ve yalnızca **aktif** kullanıcıların adreslerinden gelmeli.

**Görevler:**
1. Sorguyu yaz ve çalıştır.
2. `UNION` mi `DISTINCT` mi kullandın? **Neden o?** İkisi de çalışıyorsa hangisi bu problemi daha dürüst ifade ediyor?
3. `EXPLAIN (ANALYZE)` çıktısını al. Tekrar eleme planda hangi düğüm olarak görünüyor (`HashAggregate`? `Unique`? `Sort`?)?
4. **Savun:** Bu liste 400.000 kullanıcıya ölçeklenseydi, planda ne değişmesini beklerdin ve neden?

> Bu modül **keystone** değildir, ama SV4 tamamlanmadan [M02](M02_select_temelleri.md)'ye geçme — [M02](M02_select_temelleri.md)'nin NULL semantiği doğrudan buradaki küme sezgisine yaslanır.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — `ORDER BY` olmadan sıra varsaymak

```sql
SELECT isim FROM kullanicilar LIMIT 3;   -- ❌ "ilk 3" diye bir şey yok
```

**Neden yanlış:** Relation sırasızdır. Bugün gelen sıra ekleme sırası olabilir; `VACUUM`, plan değişimi veya paralel tarama sonrası değişir. Sessizce.

**Doğrusu:**
```sql
SELECT isim FROM kullanicilar ORDER BY id LIMIT 3;   -- ✅
```

**Kanıt:** Örnek 10'da planner `Seq Scan` seçti; index eklendiğinde `Index Scan`'e geçer ve okuma sırası tamamen değişir. Plan değişince "sıra" da değişir.

#### Tuzak 2 — Refleks `DISTINCT`

```sql
SELECT DISTINCT k.isim FROM kullanicilar k JOIN siparisler s ON ...  -- ❌ şüpheli
```

**Neden yanlış:** Tekrar çıkıyorsa bu genelde bir *semptom*dur — JOIN kardinalitesi yanlış kurulmuştur. `DISTINCT` semptomu örter, hastalığı bırakır ve her çalıştırmada sıralama/hash maliyeti ödetir.

**Doğrusu:** Önce "tekrar neden çıkıyor?" sorusunu cevapla. Genelde cevap `EXISTS`'tir ([M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)). Tekrar *gerçekten* isteniyorsa `DISTINCT` doğru araçtır — refleks olarak değil, karar olarak yaz.

#### Tuzak 3 — `= NULL`

```sql
WHERE adres_id = NULL   -- ❌ her zaman 0 satır, hata bile vermez
```

**Kanıt:** Örnek 13 — gerçek çıktı `0` iken `IS NULL` `3` döndürdü.

**Doğrusu:** `WHERE adres_id IS NULL`

#### Tuzak 4 — İhtiyaç yokken `UNION`

```sql
SELECT ... UNION SELECT ...   -- ❌ tekrar zaten imkânsızsa
```

**Neden yanlış:** `UNION` her zaman tekrar eleme adımı ekler. Kümeler tanımı gereği ayrıksa bu iş boşa yapılır.

**Doğrusu:** `UNION ALL`. Örnek 7'de farkı gördün: aynı veri, 2 satır vs 3 satır — ama ayrık kümelerde sonuç aynı olur, sadece maliyet düşer.

#### Tuzak 5 — Uygulama katmanında döngü (§2'deki asıl hata)

```python
for k in kullanicilar:                          # ❌ N+1 sorgu
    siparisler = db.query("... WHERE kullanici_id = ?", k.id)
```

**Neden yanlış:** N+1 ağ gidiş-dönüşü, planner devre dışı, index işe yaramaz.

**Doğrusu:** Tek JOIN + `GROUP BY` ([M03](M03_join_turleri.md)/[M05](M05_aggregate_group_by.md)). Kural: **döngü kurma isteği geldiğinde, o bir küme işlemidir.**

#### Tuzak 6 — `SELECT *` ile sütun konumuna güvenmek

**Neden yanlış:** Tuple'a konumla değil isimle erişilir (§3.1). `ALTER TABLE` sütun ekleyince `row[2]` sessizce başka sütunu gösterir.

**Doğrusu:** Sütunları açıkça isimlendir.

---

### 8. GÜVENLİK GÖZÜYLE

*(Faz profili: Temel → ★☆☆☆☆ — burada yalnızca tohum atılır, asıl işlem [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da.)*

Bu modülün güvenlikle tek ama önemli teması **domain zorlamasıdır**. Örnek 8'de PostgreSQL `'merhaba'`yı bir `INT` sütuna kabul etmedi. Bu yalnızca veri kalitesi değil, bir **savunma katmanıdır**: tip sistemi, beklenmeyen yükün veriye girmesini şemanın kendisinde durdurur.

SQLite'ta bu katman yoktur — `INTEGER` sütunda `text` durabilir (gerçek çıktı, Örnek 8). Uygulama o değeri sayı sanıp string olarak sorguya gömerse, enjeksiyon yüzeyi doğrudan genişler.

Çıkarılacak kural, [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da genişletilecek biçimiyle: **doğrulamayı tek katmana yığma.** Şema kısıtları (domain, `CHECK`, `NOT NULL`) uygulama doğrulamasının yedeği değil, son savunma hattıdır — uygulama katmanı atlatıldığında ayakta kalan tek şey odur.

`test_m01` şemasının varlığı da bu modülün etik çerçevesinin ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)) uygulamasıdır: yıkıcı deneyler seed şemasında değil, izole şemada yapılır.

---

### 9. PERFORMANS BOYUTU

*(Faz profili: Temel → ★☆☆☆☆)*

Bu seviyede tek bir performans dersi var, ama pahalı olanı: **kardinalite çarpımsaldır.**

| İşlem | Kardinalite | 10×10 seed | 400K × 50K üretim |
|-------|------------|-----------|-------------------|
| σ (WHERE) | ≤ \|R\| | ≤ 10 | ≤ 400.000 |
| π (SELECT) | = \|R\| (bag) | 10 | 400.000 |
| × (CROSS JOIN) | \|R\| · \|S\| | **100** | **20.000.000.000** |

Örnek 11'de `Materialize ... loops=10` düğümünü gördün. `loops` değeri iç tarafın kaç kez yeniden tarandığını söyler — kartezyenin maliyeti tam olarak orada görünür. Seed'de 0.019 ms; üretim ölçeğinde saatler.

**Şimdilik tek eyleme dönük kural:** her JOIN yazdığında `ON` koşulunun orada olduğunu doğrula. `EXPLAIN` çıktısında `Hash Cond` / `Join Filter` **olmayan** bir `Nested Loop` görürsen, o kartezyendir ve büyük olasılıkla kazadır.

Ölçüm disiplininin kendisi (`EXPLAIN ANALYZE` okuma, cost model, buffer) [M11](M11_query_planner_explain.md)'in konusu. Burada sadece teşhis işaretini tanıyoruz.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — Fark tespiti ile veri mutabakatı (`EXCEPT`)

Ödeme sağlayıcısının gönderdiği işlem listesiyle kendi `odemeler` tablon uyuşmuyor. İmperatif refleks: iki listeyi çekip uygulamada karşılaştırmak. Küme refleksi:

```sql
-- Bizde olup sağlayıcıda olmayan
SELECT siparis_id FROM odemeler WHERE durum = 'basarili'
EXCEPT
SELECT siparis_id FROM test_m01.saglayici_mutabakat;
-- Sağlayıcıda olup bizde olmayan
SELECT siparis_id FROM test_m01.saglayici_mutabakat
EXCEPT
SELECT siparis_id FROM odemeler WHERE durum = 'basarili';
```

(Tezgâhtaki örnek listede bilerek bir kayıt eksik, bir kayıt fazla: ilk sorgu bir, ikinci sorgu bir satır döndürür.)

İki yönlü `EXCEPT` mutabakatın tamamıdır. Bu desen finans, envanter ve göç (migration) doğrulamasının belkemiğidir — "iki küme aynı mı?" sorusu her ikisinin de boş olmasıyla cevaplanır.

#### Desen 2 — Kohort kesişimi (`INTERSECT`)

"Hem son 30 günde alışveriş yapmış **hem de** yorum bırakmış kullanıcılar" — pazarlamanın klasik hedefleme sorusu.

```sql
SELECT kullanici_id FROM siparisler WHERE olusturma > NOW() - INTERVAL '30 days'
INTERSECT
SELECT kullanici_id FROM yorumlar;
```

Karmaşık `AND` zincirleri yerine kohortları küme olarak ifade etmek, sorguyu hem okunur hem de doğrulanabilir kılar: her kohortu ayrı ayrı sayıp kesişimle karşılaştırabilirsin.

#### Desen 3 — Migration doğrulaması (kardinalite kontrolü)

Şema taşımadan sonra ilk kontrol her zaman aynıdır — Örnek 3'ün üretim hali:

```sql
SELECT count(*) AS satir, count(DISTINCT dogal_anahtar) AS tekil FROM test_m01.yeni_tablo;
-- satir = 4, tekil = 3  → taşıma bir tekrar üretmiş
```

İkisi eşit değilse taşıma tekrar üretmiştir. Bu tek satır, Örnek 9'daki "bag mı küme mi?" sorusunun operasyonel karşılığıdır ve sayısız bozuk migration'ı yakalar.

---

### 11. MİNİ PROJE

**Görev:** `egitim` şeması için bir **küme-temelli veri sağlığı raporu** yaz.

Tek bir sorgu (veya birkaç `UNION ALL`'lı blok) üret; her satır bir kontrol adı ve sonucunu döndürsün:

| Kontrol | Beklenen |
|---------|----------|
| Tekrar eden e-posta sayısı | 0 |
| Sipariş vermemiş kullanıcı sayısı | ? (`EXCEPT` ile bul) |
| Kalemi olmayan sipariş sayısı | ? |
| Ödemesi olmayan sipariş sayısı | ? |
| `adres_id` NULL olan sipariş sayısı | 3 (Örnek 13'te doğrulandı) |

**Kurallar:**
- Hiçbir JOIN'de `ON` koşulu eksik olmayacak.
- Her kontrolü çalıştır, gerçek çıktıyı kaydet.
- Her satır için tek cümle gerekçe: bu kontrol hangi *anomaliyi* yakalar?

**Teslim:** Çalışan SQL + gerçek çıktı + gerekçeler. Beklenmedik bir sayı çıkarsa **onu açıkla** — seed verisi kasıtlı olarak bazı boşluklar içerir.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M01](../cevaplar/M01_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. `SELECT rol FROM kullanicilar` 10 satır, `SELECT DISTINCT rol` 3 satır döndürüyor. İlişkisel teoriye göre hangisi π(rol) izdüşümünün *doğru* sonucudur ve SQL neden diğerini varsayılan yapmıştır?

2. Aşağıdaki sorgu 0 satır döndürüyor ama tabloda `adres_id`'si boş 3 sipariş var. Hatayı bul, düzelt, **çalıştırarak** doğrula:
   ```sql
   SELECT * FROM siparisler WHERE adres_id = NULL;
   ```

3. Bir meslektaşın `EXPLAIN` çıktısında şunu görüyor:
   ```
   Nested Loop  (actual rows=2400000 loops=1)
     ->  Seq Scan on siparisler
     ->  Materialize
           ->  Seq Scan on kullanicilar
   ```
   Sorgu neden yavaş? Plandaki **hangi tek işaret** teşhisi koydurur? (İpucu: Örnek 11 ile karşılaştır — orada da aynı işaret vardı.)

4. `SELECT sehir FROM adresler UNION SELECT sehir FROM adresler` neden girdiyle aynı sonucu verir, ama `UNION ALL` vermez? Cevabını küme aksiyomlarıyla (R ∪ R = R) gerekçelendir.

5. `INTEGER` tanımlı bir sütuna `'merhaba'` yazmayı dene — önce PostgreSQL'de, sonra SQLite'ta. Sonuçlar neden farklı ve bu fark hangi motorda uygulama katmanına daha fazla sorumluluk yükler? (Gerçek çalıştırma gerektirir; `test_m01` şemasını kullan.)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Relation'ı küme olarak tanımlarım; sırasızlık/tekrarsızlık sonuçlarını söylerim | ☐ Evet ☐ Hayır | |
| SQL tablosunun neden bag olduğunu ve `DISTINCT`'in rolünü açıklarım | ☐ Evet ☐ Hayır | |
| σ, π, ×, ⋈, ∪, ∩, − operatörlerini SQL'e çeviririm | ☐ Evet ☐ Hayır | |
| `UNION` / `UNION ALL` arasında **anlamsal** gerekçeyle seçim yaparım | ☐ Evet ☐ Hayır | |
| `= NULL` ile `IS NULL` farkını çalıştırarak gösteririm | ☐ Evet ☐ Hayır | |
| `EXPLAIN`'de kazara kartezyeni teşhis ederim | ☐ Evet ☐ Hayır | |
| Yazım sırasının planı değiştirmediğini kanıtlarım | ☐ Evet ☐ Hayır | |
| PG'nin domain zorlaması ile SQLite tip afinitesini karşılaştırırım | ☐ Evet ☐ Hayır | |
| Döngü refleksini küme ifadesine çeviririm | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım ve plan sorusunu savundum | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M01 — İLİŞKİSEL MODEL & KÜME-TEMELLİ DÜŞÜNME
─────────────────────────────────────────────────
Temel Kavram     : Relation bir tuple kümesidir; SQL bunu
                   bag olarak uygular — fark DISTINCT kadardır.
Anahtar Sözdizimi:
  SELECT DISTINCT rol FROM kullanicilar;        -- π (küme)
  SELECT * FROM t WHERE rol = 'satici';         -- σ
  SELECT ... FROM a CROSS JOIN b;               -- ×  (|a|·|b|)
  ... UNION / UNION ALL / INTERSECT / EXCEPT;   -- ∪ ∩ −
  WHERE x IS NULL;                              -- ASLA = NULL
Altın Kural      : Ne istediğini söyle, nasıl'ı planner'a bırak.
                   Döngü kurma isteği = maskelenmiş küme işlemi.
Tuzak            : ORDER BY'sız sıra varsaymak · refleks DISTINCT ·
                   = NULL · ON'suz JOIN (kartezyen)
Motor Farkı      : PG domain'i zorlar; SQLite zorlamaz
                   ('merhaba' INTEGER sütunda text olarak durur)
─────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

*(Yalnızca birincil kaynaklar — blog yok.)*

- **PostgreSQL 17 — Queries / Table Expressions:** https://www.postgresql.org/docs/17/queries.html
- **PostgreSQL 17 — Combining Queries (UNION/INTERSECT/EXCEPT):** https://www.postgresql.org/docs/17/queries-union.html
- **PostgreSQL 17 — Data Types:** https://www.postgresql.org/docs/17/datatype.html
- **SQLite — Datatypes In SQLite (tip afinitesi; Örnek 8'in kaynağı):** https://www.sqlite.org/datatype3.html
- **SQLite — Quirks, Caveats and Gotchas:** https://www.sqlite.org/quirks.html
- **SQLite — ALTER TABLE kısıtları (Örnek 9'un kaynağı):** https://www.sqlite.org/lang_altertable.html
- **Codd, E.F. (1970), "A Relational Model of Data for Large Shared Data Banks", CACM 13(6)** — bu modüldeki her şeyin kaynağı; §1'i okumak yeterli.

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde relation'ın *ne* olduğunu kurduk ve `WHERE`'i σ operatörü olarak tanıttık. Ama bir soruyu kasten yarım bıraktık: **Örnek 13'te `adres_id = NULL` neden hata vermeden 0 satır döndürdü?**

Cevap, SQL'in `TRUE`/`FALSE` değil **üç değerli mantık** (`TRUE`/`FALSE`/`UNKNOWN`) kullanmasıdır. Bu, tüm SQL'deki en verimli sessiz-hata kaynağıdır: `NOT IN` alt sorgusunun beklenmedik biçimde boş dönmesinden, `CHECK` kısıtının NULL'u geçirmesine kadar.

**[M02](M02_select_temelleri.md) — SELECT Temelleri: Filtre, Sıralama, NULL Semantiği** bu mantığı baştan sona kurar; §3.1'de "sıra garanti değildir" dediğimiz konuyu `ORDER BY` ile kapatır ve σ operatörünü üretim düzeyinde kullanmayı öğretir.

Devam etmeden önce SV4'ü tamamla — [M02](M02_select_temelleri.md)'nin NULL tartışması buradaki küme sezgisine doğrudan yaslanıyor.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M00 — SQL'e İlk Adım](M00_ilk_adim.md)

### ➡️ Sıradaki Modüller
- [M02 — SELECT Temelleri](M02_select_temelleri.md)

### 🗂️ Aynı Faz: Faz-1 Temel
- [M02 — SELECT Temelleri](M02_select_temelleri.md)

### 💡 Temel Kavramlar
- `relation`
- `tuple` (satır)
- `attribute`
- `domain`
- `PRIMARY KEY`
- [NULL](../kavramlar/NULL_Semantigi.md)

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
