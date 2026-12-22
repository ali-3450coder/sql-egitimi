---
id: M08
title: "Şema Tasarımı + Normalizasyon"
subtitle: "1NF → BCNF → 5NF, Fonksiyonel Bağımlılık"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - normalizasyon
  - şema-tasarımı
  - 1nf
  - 2nf
  - 3nf
  - bcnf
  - fonksiyonel-bağımlılık
  - denormalizasyon
prereqs: ["[[M03_join_turleri|M03]]", "[[M07_cte|M07]]", "[[M06b_set_lateral|M06b]]", "[[M02_select_temelleri|M02]]"]
next: ["[[M09_veri_butunlugu|M09]]"]
kavramlar: ["fonksiyonel-bağımlılık", "1NF", "2NF", "3NF", "BCNF", "aday-anahtar", "süper-anahtar", "kayıpsız-birleşim"]
ozet: "Üç anomali canlı gösterildi. BCNF bedeli: bağımlılık koruma feda edilebilir. JOIN ~172ms vs tek-tablo ~37ms (~4-5×)."
type: modül
---

# MODÜL [M08](M08_normalizasyon.md): ŞEMA TASARIMI + NORMALİZASYON (1NF → BCNF → 5NF)
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 · MySQL 8.4.10 LTS | Süre: ~5 saat

---

### META
- **Bağımlılık:** [M03](M03_join_turleri.md) (JOIN — ayrıştırılmış tabloları geri birleştirmek), [M07](M07_cte.md) (CTE — kayıpsızlık kontrolü), [M06b](M06b_set_lateral.md) (`EXCEPT` — simetrik fark ile eşitlik testi), [M02](M02_select_temelleri.md) (NULL semantiği — ekleme anomalisi)
- **Sonraki:** [M09](M09_veri_butunlugu.md) — Veri Bütünlüğü (Constraint, FK, CHECK, DEFAULT — tasarımı zorlamak)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m08.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** fonksiyonel bağımlılık (FD), aday/süper/birincil anahtar, prime/non-prime öznitelik, kapanış, ekleme/güncelleme/silme anomalisi, 1NF (atomiklik), 2NF (kısmi bağımlılık), 3NF (transitif bağımlılık), BCNF (belirleyici = süper anahtar), kayıpsız birleşim (lossless join), bağımlılık koruma (dependency preservation), 4NF/5NF, bilinçli denormalizasyon, tip afinitesi

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** FD tanımını (`X → Y`); normal form merdivenini (1NF→2NF→3NF→BCNF→4NF→5NF); iki ayrıştırma kriterini (kayıpsız birleşim + bağımlılık koruma).
- **Anlar:** Üç anomalinin (ekleme/güncelleme/silme) **tek kökten** — tekrarlı veriden — doğduğunu; her normal formun bir tür bağımlılığı yasakladığını; BCNF'in 3NF'ten neyi daha katı istediğini ve bunun bedelini (bağımlılık koruma kaybı).
- **Uygular:** Aday bir FD'yi `GROUP BY ... HAVING count(DISTINCT)>1` ile veriye karşı sınar (veri bir FD'yi **çürütebilir**, kanıtlayamaz); anomalili bir tabloyu adım adım BCNF'e ayrıştırır; kayıpsızlığı Heath teoremiyle gerekçelendirir ve `EXCEPT` ile kontrol eder.
- **Analiz eder:** Verilen bir şemanın hangi normal formda olduğunu belirler; seed şemasının neden BCNF'e yakın olduğunu ve `siparisler.toplam_tutar`'ın neden **bilinçli** bir ihlal olduğunu açıklar.
- **Değerlendirir:** Normalize mi denormalize mi kararını okuma/yazma profili ve ölçülen trade-off ile verir (JOIN maliyeti vs saklama tutarsızlığı riski).
- **Yeni durumda üretir:** Gerçekçi bir "flat" tabloyu 5 normalize tabloya ayrıştırır, kayıpsızlığı gerekçelendirip veride kontrol eder, ve bir FD'nin neden korunamadığını gösterir.

---

### 2. NEDEN BU MODÜL VAR?

Bir ekip siparişleri tek "geniş" tabloda tutuyor: her satırda sipariş, müşteri (email, isim, şehir), ürün (ad, kategori, fiyat) — hepsi yan yana. Rapor yazmak kolay görünüyor, JOIN yok. Sonra üç şey oluyor. **Bir:** bir müşteri şehir değiştiriyor; geliştirici o müşterinin siparişlerinden yalnız bazılarını güncelliyor — müşteri artık iki şehirde görünüyor (güncelleme anomalisi). **İki:** yeni bir ürün kataloğa eklenmek isteniyor ama hiç siparişi yok — tablo sipariş satırı olmadan ürün tutamıyor, `NULL` dolu bir hayalet satır giriliyor (ekleme anomalisi). **Üç:** iptal edilen tek siparişi silince o müşterinin tüm kaydı buhar oluyor (silme anomalisi).

Üçü de aynı hastalık: **tekrarlı veri**. Aynı gerçeği birden çok yerde saklarsan, o yerlerin senkron kalmasını garanti edemezsin. Normalizasyon bu tekrarı sistematik olarak eler — her gerçeği **tam bir yerde** saklar. Ama bu bir din değil mühendislik: fazla normalize etmek her raporu 5 tablo join'ine çevirir; bazen bilinçli denormalizasyon (bir değeri kasıtlı tekrarlamak) doğru karardır. Bu modül hem merdiveni tırmanmayı hem de ne zaman inmeyi öğretir — ve her adımı seed şemasının **gerçek** tabloları üzerinde ölçer.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Fonksiyonel bağımlılık: tasarımın atomu

`X → Y` ("X, Y'yi belirler") demek: **iki satırın X'i aynıysa, Y'si de aynı olmak zorundadır**. Bu bir **iş kuralı**, veriden çıkarılan bir istatistik değil. `urunler` tablosunda `id → fiyat` geçerlidir (id anahtar). `email → isim`: bir email tek kişiye aittir.

**Veri bir FD'yi kanıtlayamaz, yalnız çürütebilir.** Seed'deki `siparis_kalemleri` tablosunda `urun_id → birim_fiyat` **geçerli değildir**: ürün 8 bir siparişte 2300, başka bir siparişte 3500'e satılmış. Çünkü `birim_fiyat` satış anındaki **tarihsel** fiyattır; doğru FD `(siparis_id, urun_id) → birim_fiyat`'tır. Bunu veriye bakarak değil, "fiyat değişebilir, sipariş o günkü fiyatla kalır" iş kuralından biliyoruz:
```sql
SELECT urun_id, array_agg(DISTINCT birim_fiyat) AS fiyatlar
FROM siparis_kalemleri GROUP BY urun_id HAVING count(DISTINCT birim_fiyat) > 1;
```
```
 urun_id |     fiyatlar
---------+-------------------
       8 | {2300.00,3500.00}
```
Sorgu boş dönseydi bu "FD var" demek olmazdı — yalnız "bu veri FD'yle çelişmiyor" demek olurdu.

FD'ler şemanın **anlamını** kodlar. Normalizasyon teorisi tamamen şu soru üzerine kurulu: "tablodaki FD'ler, tablonun anahtarıyla uyumlu mu?" Uyumsuzsa tekrar ve anomali doğar.

#### 3.2 Anahtarlar

- **Süper anahtar:** satırı benzersiz belirleyen öznitelik kümesi (fazlalık içerebilir).
- **Aday anahtar:** minimal süper anahtar (hiçbir özniteliği atılamaz).
- **Birincil anahtar:** seçilen aday anahtar.
- **Prime öznitelik:** herhangi bir aday anahtarın parçası. **Non-prime:** hiçbirinin parçası değil.

Bu ayrım normal formların dilidir: 2NF/3NF, non-prime özniteliklerin nasıl bağımlı olabileceğini kısıtlar.

#### 3.3 Anomaliler = tekrarın üç yüzü

```
tekrarli veri
   ├── EKLEME anomalisi : B'yi eklemek için ilgisiz A'yı da girmek zorunda kalmak
   ├── GUNCELLEME anomalisi: tekrarlı değerin bir kopyasını güncelleyip diğerini unutmak → tutarsızlık
   └── SILME anomalisi  : son satırı silince istenmeyen bir gerçeğin de yok olması
```

**Anahtar sezgi:** Normalizasyon anomalileri "yasaklamaz" — anomaliyi **mümkün kılan tekrarı** eler. Her gerçek tek yerde durursa, senkronsuzluk fiziksel olarak imkânsızlaşır.

#### 3.4 Normal form merdiveni

Her form bir önceki + yeni bir yasak:

```
1NF : her hücre ATOMİK (tekrarlı grup / çok-değerli sütun yok)
2NF : 1NF + non-prime öznitelik anahtarın TAMAMINA bağlı (kısmi bağımlılık yok)
3NF : 2NF + non-prime öznitelik yalnız anahtara bağlı (transitif bağımlılık yok)
BCNF: her FD'nin SOL tarafı (belirleyici) bir SÜPER ANAHTAR
```

BCNF en katıdır. Çoğu pratik şema 3NF veya BCNF'te durur; 4NF/5NF (çok-değerli ve birleşim bağımlılıkları) nadir, teorik tamamlık için.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL — normal formlar motor-bağımsız

Normalizasyon **mantıksal tasarım** disiplinidir; SQL standardının bir özelliği değil, ilişkisel teorinin sonucudur. Üç motorda da aynı FD analizi, aynı ayrıştırma geçerlidir. Motor farkı **kısıtları ne kadar zorladığında** ortaya çıkar (§4.2–4.4).

İki ayrıştırma kriteri:
1. **Kayıpsız birleşim (lossless join):** ayrıştırılmış tabloları JOIN'lediğinde **tam olarak** orijinali geri almalısın — ne fazla ne eksik satır. Yeterli koşul (Heath teoremi): `R(X,Y,Z)` → `R1(X,Y)` + `R2(X,Z)` ayrıştırması, `X → Y` (ya da `X → Z`) FD'si geçerliyse **her olası veri için** kayıpsızdır; yani ortak sütunlar parçalardan **birinde anahtar** olmalı. Kanıt bu teoremdir. §5 Örnek 6'daki `EXCEPT` testi ise yalnız **o anki veride** kontrol yapar: kayıplı bir ayrıştırma da şanslı bir veride testten geçebilir (§7 Tuzak 2).
2. **Bağımlılık koruma:** orijinal FD'lerin her biri, ayrıştırılmış tablolardan **birinde tek başına** zorlanabilmeli. BCNF bunu **her zaman garanti etmez** — §5 Örnek 5'in dramı.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

Katı ve tam kısıt zorlaması — normalizasyonun teorik varsayımlarını gerçekten uygular:
- **Tip zorlaması katı:** `numeric` sütuna `'bedava'` → `ERROR: invalid input syntax`. 1NF'in "her sütun tek bir domain'den" varsayımı motor tarafından güvenceye alınır (§5 Örnek 7).
- `CHECK`, `FOREIGN KEY`, `UNIQUE`, `NOT NULL` tam zorlanır ([M09](M09_veri_butunlugu.md)'da derinleşir).
- Seed şeması (`schema_pg.sql`) 33 adlandırılmış kısıtla (8 PK, 11 FK, 3 UNIQUE, 11 CHECK; `NOT NULL`'lar hariç, `pg_constraint` sayımı) BCNF'e yakın normalize — bu modülün canlı analiz malzemesi.

#### 4.3 SQLite Davranışı [SQLite]

- **Tip afinitesi:** SQLite sütun tipini bir "öneri" sayar; `NUMERIC` sütuna `'bedava'` **metin olarak girer** (§5 Örnek 7). Yani 1NF'in domain bütünlüğünü **motor zorlamaz** — tasarımcı disiplinine kalır. Bu, SQLite'ta normalizasyonu daha da önemli kılar: motor seni kurtarmaz.
- `CHECK` **zorlanır** (`CHECK constraint failed`); FK ise **varsayılan kapalı** — `PRAGMA foreign_keys=ON` gerekir (`scripts/sq` wrapper bunu açar). FK kapalıyken referans bütünlüğü sessizce ihlal edilebilir.

#### 4.4 MySQL Davranışı [MySQL]

- `CHECK` constraint **8.0.16+'da zorlanır** (`ERROR 3819`); **daha eski sürümler sözdizimini kabul edip sessizce yok sayardı** — eski şemalarda tehlikeli bir tuzak (§5 Örnek 8).
- FK yalnız **InnoDB** motorunda zorlanır (`ERROR 1452`); MyISAM'da yok sayılır. Seed InnoDB kullanır.
- Strict SQL mode'da tip zorlaması katı (`ERROR 1366: Incorrect integer value`).
→ Kısıt zorlama farkları [M09](M09_veri_butunlugu.md) ve CMP'de derinleşir.

#### 4.5 BCNF vs 3NF: kritik ayrım

3NF, non-prime özniteliğin transitif bağımlılığını yasaklar ama **prime** özniteliğe izin verir. BCNF bu boşluğu kapatır: **her** belirleyici süper anahtar olmalı. Sonuç: bazı tablolar 3NF'tir ama BCNF değildir (§5 Örnek 5).

Bedel: BCNF ayrıştırması **kayıpsızdır** ama bağımlılığı **koruyamayabilir** — orijinalde tek tabloda zorlanan bir FD, ayrıştırma sonrası ancak iki tabloyu JOIN'leyerek kontrol edilebilir hâle gelir. Bu, "her zaman BCNF'e git" demenin neden yanlış olduğunun teorik sebebidir: bazen 3NF'te durup FD'yi korumak, BCNF'e gidip onu kaybetmekten iyidir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Tüm örnekler izole `test_m08` şemasında; anlatı seed'in gerçek yapısını taklit eder.

#### Örnek 1 — Üç anomali canlı (denormalize `siparis_flat`)

Kötü tasarım: her satırda müşteri + ürün + kategori tekrar ediyor:
```
 siparis_id | musteri_email | musteri_sehir | urun_ad    | kategori_ad | birim_fiyat | miktar
------------+---------------+---------------+------------+-------------+-------------+--------
          1 | mehmet@x.io   | Istanbul      | Dell XPS   | Laptop      |       45000 |      1
          1 | mehmet@x.io   | Istanbul      | USB-C Hub  | Aksesuar    |        1500 |      2
          2 | fatma@x.io    | Ankara        | Dell XPS   | Laptop      |       45000 |      1
          3 | mehmet@x.io   | Istanbul      | Galaxy S24 | Telefon     |       35000 |      1
```

**(1) Güncelleme anomalisi** — Mehmet'in şehrini yalnız sipariş 1'de değiştir:
```sql
UPDATE test_m08.siparis_flat SET musteri_sehir='Izmir' WHERE siparis_id=1;
SELECT DISTINCT musteri_email, musteri_sehir FROM test_m08.siparis_flat WHERE musteri_email='mehmet@x.io';
```
```
 musteri_email | musteri_sehir
---------------+---------------
 mehmet@x.io   | Istanbul        ← sipariş 3 hâlâ eski
 mehmet@x.io   | Izmir           ← sipariş 1 yeni
```
Mehmet artık **iki şehirde**. Tek gerçek (şehir) iki yerde saklandığı için senkronsuz.

**(2) Ekleme anomalisi** — siparişsiz "Pixel 8" ürününü eklemek:
```sql
INSERT INTO test_m08.siparis_flat (siparis_id, urun_id, urun_ad, kategori_ad, birim_fiyat)
VALUES (NULL, 6, 'Pixel 8', 'Telefon', 30000);
```
```
 siparis_id | urun_ad | musteri_email
------------+---------+---------------
            | Pixel 8 |                 ← NULL dolu hayalet satır
```
Ürünü tanımlamak için **olmayan bir sipariş** uydurmak zorunda kaldık.

**(3) Silme anomalisi** — Fatma'nın tek siparişini sil:
```sql
DELETE FROM test_m08.siparis_flat WHERE siparis_id=2;
SELECT count(*) AS fatma_kaldi_mi FROM test_m08.siparis_flat WHERE musteri_email='fatma@x.io';
```
```
 fatma_kaldi_mi
----------------
              0                    ← Fatma tamamen yok oldu
```
Sipariş verisini silmek istedik, müşteri verisini de kaybettik.

#### Örnek 2 — 1NF: atomik olmayan sütun

```sql
CREATE TABLE test_m08.kotu_1nf (musteri_id int, telefonlar text);
INSERT INTO test_m08.kotu_1nf VALUES (1,'0532-111, 0533-222'),(2,'0534-333');
-- "0533 numarası olan müşteri?" → string içinde arama (yavaş, index'lenemez, kırılgan)
SELECT musteri_id FROM test_m08.kotu_1nf WHERE telefonlar LIKE '%0533%';
```
1NF çözümü — her telefon ayrı satır:
```sql
CREATE TABLE test_m08.iyi_1nf (musteri_id int, telefon text);
INSERT INTO test_m08.iyi_1nf
  SELECT musteri_id, trim(unnest(string_to_array(telefonlar,','))) FROM test_m08.kotu_1nf;
```
```
 musteri_id | telefon
------------+----------
          1 | 0532-111
          1 | 0533-222
          2 | 0534-333
```
Artık her telefon atomik: index'lenebilir, `=` ile aranır, üçüncü telefon eklemek yeni satır (şema değişikliği değil).

#### Örnek 3 — 2NF: bileşik anahtarın parçasına kısmi bağımlılık

Anahtar `(siparis_id, urun_id)`, ama `urun_ad` yalnız `urun_id`'ye bağlı:
```sql
CREATE TABLE test_m08.kotu_2nf (
  siparis_id int, urun_id int, urun_ad text, miktar int,
  PRIMARY KEY (siparis_id, urun_id)
);
INSERT INTO test_m08.kotu_2nf VALUES (1,1,'Dell XPS',1),(1,5,'USB-C Hub',2),(2,1,'Dell XPS',1),(3,7,'Galaxy S24',1);
-- urun_ad, urun_id ile tekrar ediyor. Veriyi FD adayına karşı sına:
SELECT urun_id, count(*) AS satir, count(DISTINCT urun_ad) AS ad_cesidi
FROM test_m08.kotu_2nf GROUP BY urun_id ORDER BY urun_id;
```
```
 urun_id | satir | ad_cesidi
---------+-------+-----------
       1 |     2 |         1     ← Dell XPS 2 satırda tekrar, hep aynı ad
       5 |     1 |         1
       7 |     1 |         1
```
`urun_id=1` iki satırda ve `ad_cesidi=1` → veri `urun_id → urun_ad` FD'siyle **çelişmiyor**. FD'nin varlığını iş kuralı söyler ("bir ürünün tek adı vardır"); sorgu yalnız bu kuralı çiğneyen satır olmadığını doğrular. Bu FD anahtarın **parçasına** bağlı = kısmi bağımlılık = 2NF ihlali. Çözüm: `urun_ad`'ı ayrı `urun` tablosuna çıkar. `urun_id → urun_ad` geçerli olduğu için ayrıştırma Heath teoremine göre kayıpsız; veride kontrol:
```sql
CREATE TABLE test_m08.urun_2nf  AS SELECT DISTINCT urun_id, urun_ad FROM test_m08.kotu_2nf;
CREATE TABLE test_m08.kalem_2nf AS SELECT siparis_id, urun_id, miktar FROM test_m08.kotu_2nf;
SELECT count(*) FROM test_m08.kalem_2nf k JOIN test_m08.urun_2nf u USING (urun_id);
-- 4  (orijinal satır sayısı korundu)
```

#### Örnek 4 — 3NF: transitif bağımlılık (non-prime → non-prime)

Anahtar `urun_id`; ama `urun_id → kategori_id → kategori_ad` (transitif):
```sql
CREATE TABLE test_m08.kotu_3nf (urun_id int PRIMARY KEY, urun_ad text, kategori_id int, kategori_ad text);
INSERT INTO test_m08.kotu_3nf VALUES (1,'Dell XPS',4,'Laptop'),(2,'MacBook Air',4,'Laptop'),(7,'Galaxy S24',5,'Telefon');
-- Kategori 4'ün adını tek satırda değiştir:
UPDATE test_m08.kotu_3nf SET kategori_ad='Dizustu' WHERE urun_id=1;
SELECT DISTINCT kategori_id, kategori_ad FROM test_m08.kotu_3nf WHERE kategori_id=4;
```
```
 kategori_id | kategori_ad
-------------+-------------
           4 | Dizustu        ← urun 1
           4 | Laptop         ← urun 2, güncellenmedi
```
Aynı kategori iki adla. `kategori_ad`, anahtar `urun_id`'ye **dolaylı** (kategori_id üzerinden) bağlı olduğu için tekrar ediyor. Çözüm: kategoriyi ayrı tabloya çıkar → kategori adı tek yerde, güncelleme tek satır.

#### Örnek 5 — BCNF: 3NF sağlar ama BCNF ihlal + bağımlılık koruma kaybı

Klasik "ders kaydı": `(ogrenci, ders) → hoca` **ve** `hoca → ders` (her hoca tek ders verir). Aday anahtarlar: `(ogrenci,ders)` ve `(ogrenci,hoca)`. `hoca` bir belirleyici ama süper anahtar değil → **BCNF ihlali**. `ders` prime olduğu için **3NF sağlanır**.
```sql
CREATE TABLE test_m08.kayit (ogrenci text, ders text, hoca text, PRIMARY KEY(ogrenci,ders));
INSERT INTO test_m08.kayit VALUES ('Ali','Matematik','Hoca_A'),('Ayse','Matematik','Hoca_A'),
                                 ('Can','Matematik','Hoca_A'),('Ali','Fizik','Hoca_B');
-- hoca -> ders tekrarı:
SELECT hoca, count(*) satir, count(DISTINCT ders) ders_cesidi FROM test_m08.kayit GROUP BY hoca ORDER BY hoca;
```
```
 hoca   | satir | ders_cesidi
--------+-------+-------------
 Hoca_A |     3 |           1     ← Hoca_A hep Matematik, 3 kez tekrar
 Hoca_B |     1 |           1
```
BCNF ayrıştırması: `{hoca, ders}` + `{ogrenci, hoca}`. Ortak sütun `hoca`, `hoca_ders`'in anahtarı → Heath teoremine göre kayıpsız (join 4 satırı geri verir). **Ama bağımlılık korunmaz.**
```sql
CREATE TABLE test_m08.hoca_ders    (hoca text PRIMARY KEY, ders text NOT NULL);
CREATE TABLE test_m08.ogrenci_hoca (ogrenci text, hoca text REFERENCES test_m08.hoca_ders, PRIMARY KEY (ogrenci, hoca));
INSERT INTO test_m08.hoca_ders    SELECT DISTINCT hoca, ders FROM test_m08.kayit;
INSERT INTO test_m08.ogrenci_hoca SELECT ogrenci, hoca FROM test_m08.kayit;
```
Her iki tablonun tek başına kabul ettiği, ama birlikte `(ogrenci,ders)→hoca`'yı bozan ekleme:
```sql
INSERT INTO test_m08.hoca_ders VALUES ('Hoca_C','Matematik');  -- hoca->ders geçerli (Hoca_C tek ders)
INSERT INTO test_m08.ogrenci_hoca VALUES ('Ali','Hoca_C');     -- ogrenci_hoca geçerli
SELECT ogrenci, ders, hoca FROM test_m08.ogrenci_hoca oh JOIN test_m08.hoca_ders hd USING(hoca)
WHERE ogrenci='Ali' AND ders='Matematik' ORDER BY hoca;
```
```
 ogrenci |   ders    | hoca
---------+-----------+--------
 Ali     | Matematik | Hoca_A
 Ali     | Matematik | Hoca_C     ← Ali aynı dersi İKİ hocadan alıyor
```
Orijinal FD `(ogrenci,ders)→hoca` artık **tek bir tabloda zorlanamıyor** — ancak iki tabloyu JOIN'leyerek yakalanır. BCNF kayıpsızlığı garantiledi ama bu FD'nin korunmasını feda etti. İşte "her zaman BCNF" demenin bedeli: bazen 3NF'te durup FD'yi korumak daha doğru.

#### Örnek 6 — Kayıpsız birleşim: Heath gerekçesi + `EXCEPT` kontrolü ( [M06b](M06b_set_lateral.md)/[M07](M07_cte.md) bağlanır)

Tam `siparis_flat` → 5 tabloya (musteri, kategori, urun, siparis, kalem) BCNF ayrıştırması. Örnek 1 `siparis_flat`'ı bozduğu için tezgâhtaki bozulmamış kopya `flat_orijinal` kullanılır. Her adımda ortak sütun bir parçanın anahtarıdır (`musteri_email`, `kategori_id`, `urun_id`, `siparis_id`) — kayıpsızlığın **kanıtı** budur. Veride kontrol: geri JOIN'lenen = orijinal, **simetrik fark boş**:
```sql
CREATE TABLE test_m08.n_musteri  AS SELECT DISTINCT musteri_email, musteri_isim, musteri_sehir FROM test_m08.flat_orijinal;
CREATE TABLE test_m08.n_kategori AS SELECT DISTINCT kategori_id, kategori_ad FROM test_m08.flat_orijinal;
CREATE TABLE test_m08.n_urun     AS SELECT DISTINCT urun_id, urun_ad, kategori_id, birim_fiyat FROM test_m08.flat_orijinal;
CREATE TABLE test_m08.n_siparis  AS SELECT DISTINCT siparis_id, musteri_email FROM test_m08.flat_orijinal;
CREATE TABLE test_m08.n_kalem    AS SELECT siparis_id, urun_id, miktar FROM test_m08.flat_orijinal;

WITH geri AS (
  SELECT k.siparis_id, m.musteri_email, m.musteri_isim, m.musteri_sehir,
         u.urun_id, u.urun_ad, u.kategori_id, kat.kategori_ad, u.birim_fiyat, k.miktar
  FROM test_m08.n_kalem k
  JOIN test_m08.n_siparis s   ON s.siparis_id = k.siparis_id
  JOIN test_m08.n_musteri m   ON m.musteri_email = s.musteri_email
  JOIN test_m08.n_urun u      ON u.urun_id = k.urun_id
  JOIN test_m08.n_kategori kat ON kat.kategori_id = u.kategori_id
)
SELECT (SELECT count(*) FROM (SELECT * FROM geri EXCEPT SELECT * FROM test_m08.flat_orijinal) a) AS geri_fazla,
       (SELECT count(*) FROM (SELECT * FROM test_m08.flat_orijinal EXCEPT SELECT * FROM geri) b) AS orijinal_fazla;
```
```
 geri_fazla | orijinal_fazla
------------+----------------
          0 |              0     ← her iki yön boş → bu veride kayıp yok
```
`EXCEPT` ([M06b](M06b_set_lateral.md)) her iki yönde sıfır fark verdi: bu veride geri birleştirilen tam olarak orijinal. Testin rolü **güvenlik ağı**dır (yanlış yazılmış bir `CREATE TABLE ... AS` ya da gözden kaçmış bir FD ihlalini yakalar); "her veri için kayıpsız" garantisini ise yukarıdaki anahtar gerekçesi verir. Test **iki yönde** yapılır çünkü `EXCEPT` tek yönlüdür ve `EXCEPT` küme işlemi olduğu için kopya satırlar için ayrıca `count(*)` karşılaştır.

#### Örnek 7 — Tip afinitesi: 1NF'i motor zorlar mı? [motor farkı]

```sql
-- Aynı DDL, üç motor
CREATE TABLE t (id int, fiyat numeric); INSERT INTO t VALUES (2, 'bedava');
```
```
[PostgreSQL] ERROR: invalid input syntax for type numeric: "bedava"    ← reddeder
[SQLite]     2 | bedava | text                                          ← metin olarak KABUL eder
[MySQL]      ERROR 1366: Incorrect integer value: 'bedava'              ← strict mode reddeder
```
SQLite'ın **tip afinitesi** domain bütünlüğünü zorlamaz — `numeric` sütuna metin girer. Sonuç: SQLite'ta 1NF'in "her sütun tek domain" garantisi **tasarımcıya** kalır; motor arkanı toplamaz. PG ve MySQL (strict) reddeder.

#### Örnek 8 — CHECK / FK zorlaması [motor farkı]

```sql
CREATE TABLE u (id int, puan int CHECK(puan BETWEEN 1 AND 5)); INSERT INTO u VALUES (1, 9);
```
```
[PostgreSQL] (reddeder — M09'da)
[SQLite]     Error: CHECK constraint failed: puan BETWEEN 1 AND 5     ← zorlar
[MySQL]      ERROR 3819: Check constraint 'u_chk_1' is violated       ← 8.0.16+ zorlar
```
FK:
```
[MySQL/InnoDB] ERROR 1452: a foreign key constraint fails            ← zorlar
[SQLite]       yalnız PRAGMA foreign_keys=ON iken (varsayılan KAPALI)
```
Uyarı: MySQL 8.0.16 **öncesi** `CHECK`'i sözdizimsel kabul edip **sessizce yok sayardı** — eski şema taşırken kontrol et. SQLite'ta FK varsayılan kapalı; `scripts/sq` wrapper `PRAGMA foreign_keys=ON` ile açar.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle:**
Örnek 1'in `siparis_flat` tablosunu kur ve üç anomaliyi sırayla tetikle. Her birinde "hangi tek gerçek birden çok yerde saklandığı için bu oldu?" sorusunu yanıtla. Güncelleme anomalisinde Mehmet'in iki şehirde görünmesini kendi gözünle doğrula.

**SV2 — Modifiye Et & Hipotez Kur:**
Örnek 3'teki 2NF ihlalinde, `miktar` sütununu düşün: `miktar` neye bağlı — `urun_id`'ye mi, `siparis_id`'ye mi, ikisine birden mi? **Tahmin et**, sonra `GROUP BY urun_id HAVING count(DISTINCT miktar)>1` ile test et. `miktar`'ın neden `urun` tablosuna değil `kalem` tablosunda kalması gerektiğini açıkla.

**SV3 — Sıfırdan Yaz:**
Gereksinim: Örnek 5'teki `kayit` tablosunu (BCNF ihlali) kendin kur, BCNF'e ayrıştır, kayıpsızlığı Heath koşuluyla gerekçelendir ve `EXCEPT` ile kontrol et. Sonra bağımlılık koruma kaybını göster: iki tabloya tek başına geçerli ama birlikte `(ogrenci,ders)→hoca`'yı bozan bir çift `INSERT` yaz ve JOIN'de ihlali göster.
Referans (kayıpsızlık): `{hoca,ders}` ⋈ `{ogrenci,hoca}` orijinal 4 satırı geri vermeli.

**SV4 — Üretim Senaryosu (ZORUNLU):**
İzole `test_m08` şemasında gerçekçi bir 10 sütunlu `siparis_flat` kur (Örnek 6). Onu 5 normalize tabloya (musteri/kategori/urun/siparis/kalem) BCNF'e ayrıştır. Her ayrıştırma adımı için hangi FD'nin Heath koşulunu sağladığını yaz; sonra **`EXCEPT` ile her iki yönde** kontrol et (`geri_fazla=0`, `orijinal_fazla=0`). Sonra ölç: normalize okuma (5 tablo JOIN) vs denormalize okuma (tek tablo) — hangisinin ne zaman kazandığına karar ver. Şemayı `DROP SCHEMA test_m08 CASCADE` ile temizle.
SV4 tamamlanmadan modül bitmez — bir tabloyu elinle ayrıştırıp kayıpsızlığı gerekçelendirmeden ve kontrol etmeden, normalizasyon soyut bir kural listesi olarak kalır; anomaliyi **önlemeyi** ancak yaparak öğrenirsin.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**Tuzak 1 — Aşırı normalizasyon (over-normalization).**
Her FD'yi ayrı tabloya çıkarmak, basit bir raporu 6 tablo join'ine çevirir. §9'da ölçtük: tek denormalize tablo okuma ~37 ms, JOIN ~172 ms (~4-5×). **Doğrusu:** okuma-ağırlıklı, nadir değişen veride bilinçli denormalizasyon meşru. Kural değil trade-off.

**Tuzak 2 — Kayıplı ayrıştırma (lossy decomposition).**
Ortak sütun **hiçbir tabloda anahtar değilse** JOIN uydurma satırlar üretebilir (orijinalde olmayan kombinasyonlar) — sessiz veri bozulması. Daha sinsi olanı: kayıplı bir ayrıştırma **bugünkü veride** `EXCEPT` testinden geçebilir:
```sql
CREATE TABLE test_m08.r (a int, b text, c text);
INSERT INTO test_m08.r VALUES (1,'x','p'),(2,'y','q');      -- b tesadüfen tekil
CREATE TABLE test_m08.r_ab AS SELECT a, b FROM test_m08.r;   -- ortak sütun b,
CREATE TABLE test_m08.r_bc AS SELECT b, c FROM test_m08.r;   -- hiçbir parçada anahtar değil
SELECT (SELECT count(*) FROM (SELECT a,b,c FROM test_m08.r_ab JOIN test_m08.r_bc USING (b) EXCEPT SELECT * FROM test_m08.r) x) AS geri_fazla,
       (SELECT count(*) FROM (SELECT * FROM test_m08.r EXCEPT SELECT a,b,c FROM test_m08.r_ab JOIN test_m08.r_bc USING (b)) y) AS orijinal_fazla;
```
```
 geri_fazla | orijinal_fazla
------------+----------------
          0 |              0     ← test geçti, ama ayrıştırma kayıplı
```
`(3,'x','r')` satırı eklenip parçalar yeniden üretilince aynı test `geri_fazla = 2` verir: `(1,x,r)` ve `(3,x,p)` uydurma satırları. **Doğrusu:** kayıpsızlığı **tasarımla** sağla (her ayrıştırmada ortak sütunlar bir parçanın anahtarı olsun, Heath teoremi), `EXCEPT`'i iki yönde **kontrol** olarak çalıştır (§5 Örnek 6). `geri_fazla` veya `orijinal_fazla` sıfır değilse ayrıştırma kesin bozuk; sıfırsa yalnız "bu veride sorun yok".

**Tuzak 3 — "Her zaman BCNF" dogması.**
BCNF bazen bağımlılık korumayı feda eder (§5 Örnek 5): korunması gereken bir FD ayrıştırma sonrası tek tabloda zorlanamaz hâle gelir. **Doğrusu:** korunması kritik bir FD varsa 3NF'te durmak, BCNF'e gidip FD'yi kaybetmekten iyi olabilir. Kararı FD'nin iş önemi verir.

**Tuzak 4 — Motorun 1NF'i zorladığını varsaymak [SQLite].**
SQLite tip afinitesi yüzünden `numeric` sütuna metin girer (§5 Örnek 7); virgüllü liste bir `text` sütunda mutlu mutlu durur. **Doğrusu:** SQLite'ta atomiklik ve domain disiplini **tamamen tasarımcıda**; motor sessiz kalır. `CHECK` ile domain'i açıkça zorla.

---

### 8. GÜVENLİK GÖZÜYLE

Normalizasyonun güvenlik boyutu dolaylı ama gerçek:

**1. Denormalize tekrar = tutarsız yetki kararı.** Kullanıcı rolü/sahiplik bilgisi birden çok tabloda tekrarlanıyorsa (denormalizasyon), bir kopya güncellenip diğeri unutulduğunda **yetki kontrolü yanlış tabloya bakabilir**. Örnek: `siparis.musteri_id` ile denormalize `siparis.musteri_email` ayrışırsa, email üzerinden yapılan erişim kontrolü eski sahibi görebilir. Normalize tasarım (tek gerçek) bu sınıf hatayı yapısal olarak eler.

**2. `NULL` dolu hayalet satırlar = filtre bypass yüzeyi.** Ekleme anomalisinin ürettiği yarım satırlar (§5 Örnek 1-2) `WHERE aktif=true` gibi filtrelerden beklenmedik şekilde geçebilir/kaçabilir; raporlar ve yetki sorguları bu hayalet satırlarda tutarsızlaşır.

**3. Domain bütünlüğü = enjeksiyon sonrası hasar sınırı.** `CHECK`/tip kısıtları (1NF domain disiplini) motor katmanında zorlanırsa, uygulama katmanı atlatılsa (injection) bile veritabanı geçersiz durumu reddeder — savunmada derinlik. SQLite'ın gevşek tip afinitesi bu katmanı zayıflatır; kritik veride açık `CHECK` şart.

Not: Saldırı kodu yok; normalizasyon savunma-in-depth'in tasarım katmanı. Aktif injection [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da.

---

### 9. PERFORMANS BOYUTU

#### 9.1 Denormalizasyon trade-off'u — ölçüm (test_perf, 1M satır)

"Her siparişin müşteri şehri" iki yolla:
```
NORMALIZE  (JOIN musteri ON id):        ~172-290 ms
DENORMALIZE (sehir_id siparişe kopyalı): ~37-49 ms
```
Denormalize okuma **~4-5× hızlı** — JOIN'in maliyeti gerçek. Ama bedeli: müşteri şehir değiştirince o müşterinin **tüm** siparişlerini güncellemek gerekir (güncelleme anomalisi riski) ve unutulursa §5 Örnek 1'in tutarsızlığı. Karar:

| Profil | Tercih | Neden |
|---|---|---|
| Yazma-ağırlıklı, sık değişen | **Normalize** | tutarlılık; tek yerde güncelle |
| Okuma-ağırlıklı, nadir değişen, JOIN darboğaz | **Denormalize** | okuma hızı; tekrar bilinçli kabul |

#### 9.2 Seed'in bilinçli denormalizasyonu: `siparisler.toplam_tutar`

`toplam_tutar` kalemlerden **türetilebilir** (`sum(miktar*birim_fiyat)`) ama saklanmış — kasıtlı denormalizasyon. Tutarlı mı, kontrol:
```sql
SELECT s.id, s.toplam_tutar AS saklanan,
       (SELECT sum(miktar*birim_fiyat) FROM siparis_kalemleri WHERE siparis_id=s.id) AS hesaplanan,
       s.toplam_tutar = coalesce((SELECT sum(miktar*birim_fiyat) FROM siparis_kalemleri WHERE siparis_id=s.id),0) AS eslesme
FROM siparisler s LIMIT 6;
```
```
 id | saklanan | hesaplanan | eslesme
----+----------+------------+---------
  1 | 45000.00 |   45000.00 | t
  2 | 75000.00 |   75000.00 | t
  ...                          (hepsi t)
```
Neden saklanır? Sipariş listesi her açılışta kalemleri toplamak yerine hazır değeri okur (okuma-ağırlıklı ekran). Bedeli: kalem değişince `toplam_tutar` **trigger veya uygulama ile** senkron tutulmalı ([M09](M09_veri_butunlugu.md)/M15). Bu, "normalizasyon dogma değil" dersinin seed'deki canlı örneğidir.

**Uyarı ([ölçüm kuralı](../CALISMA_KURALLARI.md#ölçüm-kuralları)):** test_perf shared-buffer içi; süreler JOIN'in CPU maliyetini yansıtır, disk I/O'yu değil. Trade-off yapısal (JOIN vs tarama), süre onu görünür kılar.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — OLTP normalize çekirdek + OLAP denormalize rapor katmanı.**
Üretim sistemleri genelde ikisini birden kullanır: işlem tabloları (sipariş, ödeme) BCNF/3NF normalize — tutarlılık kritik; raporlama/analitik katmanı (data warehouse, materialized view) bilinçli denormalize — okuma hızı kritik. Aynı veri iki temsille yaşar; ETL/materialized view senkron tutar ([M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md)). Seed'in `siparisler.toplam_tutar`'ı bu desenin mikro örneği.

**Desen 2 — Anomalili legacy şemayı BCNF'e taşıma (migration).**
Devralınan "geniş tablo" şemasını normalize etmek: FD'leri iş kurallarından çıkar ve veriye karşı sına (§5 kalıbı `GROUP BY ... HAVING count(DISTINCT)>1` — ihlal eden satırlar taşımadan önce temizlenmeli), tabloları anahtar üzerinden ayrıştır, kayıpsızlığı `EXCEPT` ile iki yönde kontrol et (§5 Örnek 6), FK'lerle bağla ([M09](M09_veri_butunlugu.md)). Bu kontrol migration'ın "bu taşımada veri kaybetmedim" güvencesidir — üretim taşımasında atlanamaz.

---

### 11. MİNİ PROJE — "Flat Tabloyu BCNF'e Taşı" (tam ayrıştırma + kayıpsızlık gerekçesi ve kontrolü)

**Görev:** 10 sütunlu gerçekçi `siparis_flat` tablosunu (sipariş + müşteri + ürün + kategori iç içe) beş normalize tabloya ayrıştır, kayıpsızlığı gerekçelendir ve kontrol et. Tezgâh bu proje için ayrı bir şemada 3 satırlık bir `siparis_flat` hazırlar (`test_m08_proje`).

FD analizi:
- `musteri_email → musteri_isim, musteri_sehir`
- `urun_id → urun_ad, kategori_id, birim_fiyat`
- `kategori_id → kategori_ad`
- `siparis_id → musteri_email`
- `(siparis_id, urun_id) → miktar`

Ayrıştırma (her FD'nin solu kendi tablosunun anahtarı):
```sql
SET search_path = test_m08_proje, egitim, public;
CREATE TABLE n_musteri  AS SELECT DISTINCT musteri_email, musteri_isim, musteri_sehir FROM siparis_flat;
CREATE TABLE n_kategori AS SELECT DISTINCT kategori_id, kategori_ad FROM siparis_flat;
CREATE TABLE n_urun     AS SELECT DISTINCT urun_id, urun_ad, kategori_id, birim_fiyat FROM siparis_flat;
CREATE TABLE n_siparis  AS SELECT DISTINCT siparis_id, musteri_email FROM siparis_flat;
CREATE TABLE n_kalem    AS SELECT siparis_id, urun_id, miktar FROM siparis_flat;
SELECT 'musteri' tablo, count(*) satir FROM n_musteri UNION ALL SELECT 'kategori', count(*) FROM n_kategori
UNION ALL SELECT 'urun', count(*) FROM n_urun UNION ALL SELECT 'siparis', count(*) FROM n_siparis
UNION ALL SELECT 'kalem', count(*) FROM n_kalem;
```
```
 tablo    | satir
----------+-------
 musteri  |     2
 kategori |     2
 urun     |     2
 siparis  |     2
 kalem    |     3
```

**Kayıpsızlık:** gerekçe her adımdaki anahtar (Heath); kontrol §5 Örnek 6 sorgusunun bu şemadaki hâli (`test_m08.` önekleri kaldırılır, `flat_orijinal` yerine `siparis_flat`):
```
 geri_fazla | orijinal_fazla
------------+----------------
          0 |              0     ← her iki yön boş: ayrıştırma KAYIPSIZ
```

Her gerçek artık **tam bir yerde**: müşteri şehri `n_musteri`'de tek satır (güncelleme anomalisi imkânsız), ürün `n_urun`'de siparişten bağımsız tanımlanabilir (ekleme anomalisi yok), sipariş silmek müşteriyi etkilemez (silme anomalisi yok). Beş tablo, sıfır tekrar, kayıpsız — bu, seed şemasının (`kullanicilar`/`urunler`/`kategoriler`/`siparisler`/`siparis_kalemleri`) tasarım mantığının ta kendisidir.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M08](../cevaplar/M08_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Anomaliyi teşhis et:** Bir `calisan(id, departman, departman_binasi)` tablosunda aynı departman farklı binalarda görünüyor. Hangi normal form ihlali, hangi anomali sınıfı, nasıl düzeltirsin?
2. **FD tespiti:** Bir tabloda `X → Y` FD'sinin olup olmadığını tek bir SQL sorgusuyla nasıl test edersin? (İpucu: §5'te tekrar kullandığımız kalıp)
3. **Kayıpsızlık:** İki tabloya ayırdın ama `EXCEPT` testinde `orijinal_fazla=2` çıktı. Bu ne anlama gelir, ayrıştırmanın nesi yanlış?
4. **BCNF bedeli:** 3NF sağlayan ama BCNF sağlamayan bir tablo BCNF'e ayrıştırıldığında ne kaybedilebilir? Bu neden bazen 3NF'te durmayı haklı çıkarır? (§5 Örnek 5)
5. **Denormalizasyon kararı:** `siparisler.toplam_tutar` neden kasıtlı olarak denormalize saklanmış? Bunun bedeli nedir ve nasıl ödenir? (§9.2)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Üç anomaliyi canlı tetikler ve kökenini açıklarım | ☐ Evet ☐ Hayır | SV1 |
| Bir tabloda FD'yi SQL ile tespit ederim | ☐ Evet ☐ Hayır | §5 Örnek 3-4 |
| 1NF/2NF/3NF ihlalini ayırt eder ve düzeltirim | ☐ Evet ☐ Hayır | §5 Örnek 2-4 |
| BCNF ihlalini tanır, 3NF'ten farkını açıklarım | ☐ Evet ☐ Hayır | §5 Örnek 5 |
| Kayıpsızlığı Heath koşuluyla gerekçelendirir, `EXCEPT` ile iki yönde kontrol ederim | ☐ Evet ☐ Hayır | SV4, §11 |
| Bağımlılık koruma kaybını gösteririm | ☐ Evet ☐ Hayır | SV3, §5 Örnek 5 |
| Normalize/denormalize kararını trade-off ile veririm | ☐ Evet ☐ Hayır | §9 |
| Motorların 1NF/CHECK/FK zorlama farkını bilirim | ☐ Evet ☐ Hayır | §5 Örnek 7-8 |

---

### 14. ÖZET KART
```
M08 — ŞEMA TASARIMI + NORMALİZASYON
─────────────────────────────────────────────
Temel Kavram     : Tekrarlı veri = anomali kaynağı. Normalizasyon her gerçeği
                   TEK yerde saklar → senkronsuzluk fiziksel olarak imkânsızlaşır
Merdiven:
  1NF  : atomik değer (tekrarlı grup / çok-değerli sütun yok)
  2NF  : 1NF + kısmi bağımlılık yok (bileşik anahtarın parçasına)
  3NF  : 2NF + transitif bağımlılık yok (non-prime → non-prime)
  BCNF : her belirleyici bir süper anahtar
İki kriter:
  Kayıpsız birleşim : geri JOIN = orijinal (EXCEPT iki yönde 0/0)
  Bağımlılık koruma : her FD tek tabloda zorlanabilir (BCNF garanti ETMEZ)
Altın Kural      : Normalize = varsayılan; denormalize = ölçülmüş, bilinçli istisna
Tuzak            : Aşırı normalizasyon; kayıplı ayrıştırma; "her zaman BCNF" dogması
─────────────────────────────────────────────
FD çürütme testi: SELECT X FROM t GROUP BY X HAVING count(DISTINCT Y)>1  (satır dönerse X→Y yok;
             boş dönmesi FD'yi kanıtlamaz)
Kayıpsızlık: ortak sütun bir parçada anahtar (Heath) = kanıt; EXCEPT iki yönde = kontrol
Motor farkı: SQLite tip afinitesi 1NF domain'i ZORLAMAZ (metin numeric'e girer);
             MySQL CHECK 8.0.16+ zorlar (öncesi sessiz); FK SQLite'ta varsayılan kapalı
```

---

### 15. İLERİ OKUMA
- *A Relational Model of Data for Large Shared Data Banks* — E. F. Codd (1970) — ilişkisel modelin ve normalizasyonun kökü
- *Further Normalization of the Data Base Relational Model* — E. F. Codd (1971) — 2NF/3NF
- PostgreSQL 17 — *Data Definition* (constraints, tip sistemi): postgresql.org/docs/17/ddl.html
- SQLite — *Datatypes In SQLite* (tip afinitesi): sqlite.org/datatype3.html
- MySQL 8.4 — *CHECK Constraints*: dev.mysql.com/doc/refman/8.4/en/create-table-check-constraints.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde yön değişti: [M01](M01_iliskisel_model.md)-[M07](M07_cte.md) var olan şemayı **sorguluyordu**, [M08](M08_normalizasyon.md) şemayı **tasarladı**. FD'nin tasarımın atomu olduğunu, üç anomalinin tek kökten (tekrar) doğduğunu, 1NF→BCNF merdiveninin her basamağının bir bağımlılık türünü yasakladığını kurduk. Kayıpsızlığı `EXCEPT` ile ([M06b](M06b_set_lateral.md)), ayrıştırmayı JOIN ile ([M03](M03_join_turleri.md)) kanıtladık — önceki modüller bu modülün araçlarıydı. Ve seed şemasının neden böyle tasarlandığını (33 kısıt, `toplam_tutar` denormalizasyonu) artık analiz edebiliyorsun.

Ama bir boşluk var. Normalize tasarımı **çizdik** ama motora nasıl **zorlatırız**? `musteri_email` gerçekten benzersiz mi kalacak? `n_kalem.siparis_id` var olmayan bir siparişe işaret edemesin diye ne yapar? `puan` 1-5 dışına çıkamasın diye? §5 Örnek 8'de `CHECK`/FK'nin motor farklarına dokunduk ama zorlamanın kendisini — nasıl tanımlanır, ne zaman tetiklenir, `ON DELETE CASCADE` ne yapar — kurmadık. **[M09](M09_veri_butunlugu.md) — Veri Bütünlüğü (Constraint, FK, CHECK, DEFAULT)** tam bunu yapar: normalizasyonun çizdiği kuralları motorun **garanti ettiği** kısıtlara çevirir. Tasarımı bildin; şimdi onu ihlal edilemez kılmayı öğreneceksin.

**[M09](M09_veri_butunlugu.md)'a geçmeden SV4'ü tamamla.** Bir flat tabloyu elinle 5 tabloya ayrıştırıp kayıpsızlığı gerekçelendirmeden ve kontrol etmeden, [M09](M09_veri_butunlugu.md)'daki FK'lerin neden o sütunlara konduğunu göremezsin — kısıtlar normalizasyon kararlarının motor katmanındaki izdüşümüdür.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)

### ➡️ Sıradaki Modüller
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- `fonksiyonel-bağımlılık`
- `1NF`
- `2NF`
- `3NF`
- `BCNF`
- `aday-anahtar`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
