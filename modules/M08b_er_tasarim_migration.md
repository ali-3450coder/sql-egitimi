---
id: M08b
title: "ER Tasarımı, 4NF/5NF ve Şema Göçü"
subtitle: "Gereksinimden Diyagrama, Diyagramdan Canlı Şema Değişikliğine"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - şema-tasarımı
  - er-modelleme
  - 4nf
  - 5nf
  - migration
prereqs: ["[[M08_normalizasyon|M08]]", "[[M09_veri_butunlugu|M09]]", "[[M14_kilitler_deadlock|M14]]"]
next: ["[[M09b_upsert_merge_json|M09b]]"]
kavramlar: ["varlık-ilişki", "kardinalite", "çok-değerli-bağımlılık", "birleşim-bağımlılığı", "migration", "expand-contract", "NOT VALID"]
ozet: "ER diyagramını Mermaid ile çiz ve katalogla doğrula; 4NF (çok değerli bağımlılık) ve 5NF (birleşim bağımlılığı) ihlallerini EXCEPT ile kanıtla; hangi ALTER'ın tabloyu yeniden yazdığını ve hangi kilidi aldığını ölç; sürümlü, tekrar çalıştırılabilir göç ve expand-contract."
type: modül
---

# MODÜL [M08b](M08b_er_tasarim_migration.md): ER TASARIMI, 4NF/5NF VE ŞEMA GÖÇÜ
## Faz: Çekirdek | Motor: PostgreSQL 17 · SQLite 3.46+ · MySQL 8.4 LTS | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M08](M08_normalizasyon.md) (FD, BCNF, kayıpsız birleşim), [M09](M09_veri_butunlugu.md) (kısıtlar, FK). Kilit modları için [M14](M14_kilitler_deadlock.md)'e ileri atıf var; tablo burada verilir.
- **Sonraki:** [M09b](M09b_upsert_merge_json.md) (UPSERT, MERGE, JSON)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m08b.sql` — `test_m08b` şemasını ve §5 C'nin `musteri` (10 000) / `siparis` (20 000) tablolarını kurar.
- **Anahtar kavramlar:** varlık, ilişki, kardinalite (1:1, 1:N, N:M), ara tablo, zayıf varlık, Mermaid `erDiagram`, çok değerli bağımlılık (MVD), 4NF, birleşim bağımlılığı (JD), 5NF, sürümlü göç, `schema_migrations`, tablo yeniden yazımı, `NOT VALID` + `VALIDATE`, `CREATE INDEX CONCURRENTLY`, expand-contract, toplu geri doldurma (backfill)

> **Doğrulama durumu:** Tüm PostgreSQL çıktıları PGlite 0.3 (PostgreSQL 17.5) ile üretildi. PGlite tek oturumludur: kilit modları bir işlem içinden `pg_locks` ile okundu; "başka oturum bekler" iddiaları [M14](M14_kilitler_deadlock.md)'in çatışma matrisine dayanır. MySQL notları doküman tabanlıdır.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Kardinalite türlerini ve N:M ilişkinin neden ara tablo gerektirdiğini; MVD ve JD tanımlarını.
- **Anlar:** 4NF'in BCNF'ten farkını (bağımsız iki çok değerli olgu aynı tabloda) ve 5NF ayrıştırmasının yalnız bir **iş kuralı** geçerliyse kayıpsız olduğunu.
- **Uygular:** Gereksinimden Mermaid ER diyagramı çizer, DDL'e çevirir ve diyagramı katalog sorgusuyla doğrular.
- **Analiz eder:** Bir `ALTER TABLE`'ın tabloyu yeniden yazıp yazmadığını ve hangi kilidi aldığını ölçer.
- **Değerlendirir:** Canlı tabloda kolon yeniden adlandırma, `NOT NULL` ekleme ve FK ekleme için kesinti riskini değerlendirip adımlı plan seçer.
- **Yeni durumda üretir:** Sürümlü, tekrar çalıştırılabilir bir göç dosyası ve expand-contract planı yazar.

---

### 2. NEDEN BU MODÜL VAR?

[M08](M08_normalizasyon.md) **verilmiş** bir tabloyu normalleştirmeyi öğretti. Gerçek işte tablo verilmez: bir gereksinim metni verilir ("bir müşterinin birden çok adresi olur, sipariş bir adrese gider..."). Bu metinden varlıkları, ilişkileri ve kardinaliteyi çıkarmak ayrı bir beceridir ve hataları en pahalı olanıdır — yanlış kardinalite, aylar sonra "bir siparişin iki adresi olabilir mi?" sorusu geldiğinde veri göçü demektir.

İkinci yarı: şema **değişir**. Üretimde 50 milyon satırlık bir tabloya `ALTER TABLE ... ALTER COLUMN TYPE bigint` yazmak, dakikalarca süren ve tüm okuma/yazmaları durduran bir kilit demektir. Hangi değişikliğin anlık, hangisinin tabloyu yeniden yazdığını bilmeden şema göçü yapmak, kesintiyi şansa bırakmaktır.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Varlık, ilişki, kardinalite

- **Varlık:** Kendi kimliği olan, hakkında olgu tuttuğun şey (müşteri, ürün, sipariş) → tablo.
- **İlişki:** Varlıklar arası bağ (müşteri sipariş **verir**) → FK ya da ara tablo.
- **Kardinalite:** Bir taraftaki bir örneğe diğer taraftan kaç örnek bağlanabilir.

| Kardinalite | Örnek | Fiziksel karşılık |
|---|---|---|
| 1:N | kullanıcı → adresler | "N" tarafında FK (`adresler.kullanici_id`) |
| 1:1 | kullanıcı → profil | FK + `UNIQUE` |
| N:M | sipariş ↔ ürün | Ara tablo (`siparis_kalemleri`), iki FK, bileşik `UNIQUE` |
| Opsiyonel | sipariş → adres (olmayabilir) | FK sütunu `NULL` olabilir |
| Zorunlu | adres → kullanıcı (her adresin sahibi var) | FK sütunu `NOT NULL` |

**Kural:** Kardinaliteyi "genelde" değil "**her zaman / hiçbir zaman**" sorusuyla belirle: "Bir sipariş **hiçbir zaman** iki adrese gitmez mi?" Cevap "şimdilik" ise ara tablo düşün.

#### 3.2 BCNF yetmediğinde: 4NF ve 5NF

BCNF, fonksiyonel bağımlılıklardan (`X → Y`: X bir Y belirler) doğan tekrarı temizler. İki tür tekrar FD ile ifade edilemez:

- **Çok değerli bağımlılık (MVD), `X ↠ Y`:** X, Y'nin bir **kümesini** belirler ve bu küme tablodaki diğer sütunlardan bağımsızdır. Bir kursun eğitmen kümesi ile kitap kümesi birbirinden bağımsızsa, tek tabloda tutmak her eğitmen × her kitap kombinasyonunu yazmayı zorunlu kılar. **4NF:** önemsiz olmayan her MVD'nin solu süper anahtardır.
- **Birleşim bağımlılığı (JD):** Tablo, üç (ya da daha çok) projeksiyonunun birleşimine eşittir, ama ikisinin birleşimine eşit değildir. Bu ancak döngüsel bir **iş kuralı** varsa doğrudur. **5NF:** her JD anahtarlardan çıkar.

Pratikte 4NF ihlali sık görülür (birbirinden bağımsız iki liste aynı tabloda); 5NF ihlali nadirdir ve iş kuralı değişince ayrıştırma kayıplı hale gelir (Örnek 5).

#### 3.3 Şema göçü: iki soru

Her `ALTER` için sor:
1. **Tabloyu yeniden yazar mı?** Yazarsa süre tablo boyutuyla orantılıdır.
2. **Hangi kilidi alır ve ne kadar tutar?** `ACCESS EXCLUSIVE` okumaları da durdurur; kısa tutulursa sorun değildir, yeniden yazmayla birleşirse kesintidir.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Mermaid `erDiagram` sözdizimi

```
erDiagram
    KULLANICILAR ||--o{ ADRESLER : "sahibidir"
```
Uç işaretleri: `||` tam olarak bir · `o|` sıfır ya da bir · `|{` bir ya da çok · `o{` sıfır ya da çok. Sol uç soldaki varlığın, sağ uç sağdaki varlığın kaç örnek bağlanabileceğini söyler. GitHub ve Obsidian Mermaid bloklarını doğrudan çizer.

#### 4.2 ALTER TABLE: yeniden yazım ve kilit (PostgreSQL 17)

| İşlem | Yeniden yazım | Kilit | Not |
|---|---|---|---|
| `ADD COLUMN` (default yok ya da kararlı default) | Hayır | `ACCESS EXCLUSIVE` (kısa) | PG 11+ default'u katalogda saklar |
| `ADD COLUMN ... DEFAULT random()` (volatile) | **Evet** | `ACCESS EXCLUSIVE` | Her satır farklı değer alacağı için |
| `ALTER TYPE varchar(50) → varchar(100)`, `varchar → text` | Hayır | `ACCESS EXCLUSIVE` (kısa) | İkili uyumlu |
| `ALTER TYPE integer → bigint` | **Evet** | `ACCESS EXCLUSIVE` (süre boyunca) | Kimlik genişletme pahalıdır |
| `DROP COLUMN` | Hayır | `ACCESS EXCLUSIVE` (kısa) | Sütun gizlenir, alan sonra geri kazanılır |
| `ADD CONSTRAINT ... CHECK/FK NOT VALID` | Hayır | `ACCESS EXCLUSIVE` (CHECK) / `SHARE ROW EXCLUSIVE` (FK) | Mevcut satırları taramaz |
| `VALIDATE CONSTRAINT` | Hayır | `SHARE UPDATE EXCLUSIVE` | Tarar ama yazmaları durdurmaz |
| `SET NOT NULL` | Hayır | `ACCESS EXCLUSIVE` | Geçerli bir `CHECK (x IS NOT NULL)` varsa taramayı atlar (PG 12+) |
| `CREATE INDEX` | — | `SHARE` | Yazmaları durdurur |
| `CREATE INDEX CONCURRENTLY` | — | `SHARE UPDATE EXCLUSIVE` | İşlem bloğu içinde çalışmaz |

Her satır §5 C'de ölçüldü. **Kuyruk etkisi:** kısa bir `ACCESS EXCLUSIVE` bile, önünde uzun süren bir sorgu varsa onu bekler ve beklerken **arkasındaki tüm sorguları** bekletir ([M14](M14_kilitler_deadlock.md)). Bu yüzden her göç adımı `SET lock_timeout = '2s'` ile çalıştırılır ve başarısızsa tekrar denenir.

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18 `ALTER TABLE ... ADD CONSTRAINT ... NOT NULL ... NOT VALID` destekler. PG 17'deki "`CHECK (x IS NOT NULL) NOT VALID` → `VALIDATE` → `SET NOT NULL`" dolambacına gerek kalmaz. Üretilmiş sütunların varsayılanı PG 18'de **sanal** (`VIRTUAL`, saklanmaz) oldu. `STORED` yazılmadan eklenen üretilmiş sütun tabloyu yeniden yazmaz, ama okumada hesaplanır.

#### 4.3 Motor farkları

| Konu | PostgreSQL 17 | SQLite 3.46+ | MySQL 8.4 (InnoDB) |
|---|---|---|---|
| DDL işlem içinde geri alınabilir mi | ✅ (çoğu) | ✅ | ❌ — DDL örtük `COMMIT` yapar |
| Sütun ekleme | Anlık (kararlı default) | Anlık (`ADD COLUMN`, kısıtlı) | `ALGORITHM=INSTANT` (8.0.12+) |
| Tip değiştirme | `ALTER COLUMN TYPE` | Yok → tabloyu yeniden kur (12 adımlı tarif) | `ALGORITHM=INPLACE/COPY` |
| Kısıtı sonra doğrulama | `NOT VALID` + `VALIDATE` | Yok | Yok (`CHECK` eklenirken tüm tablo kontrol edilir) |
| Eşzamanlı index | `CONCURRENTLY` | Yok (tek yazar) | Online DDL (`LOCK=NONE`) |

SQLite'ta `ALTER TABLE` yalnız `RENAME TABLE`, `RENAME COLUMN`, `ADD COLUMN`, `DROP COLUMN` destekler; geri kalan her şey "yeni tabloyu kur, veriyi kopyala, eskisini sil, yeniden adlandır" tarifiyle yapılır. MySQL'de bir göç betiğinin ortasında hata olursa önceki DDL'ler **geri alınmaz** — göç araçlarının "yarım uygulanmış göç" durumunu ayrıca yönetmesi gerekir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Tüm örnekler `SET search_path = test_m08b, egitim, public;` ile çalışır.

#### A. ER MODELLEME

##### Örnek 1 — Eğitim şemasının ER diyagramı ve katalogla doğrulama

```mermaid
erDiagram
    KULLANICILAR ||--o{ ADRESLER : "sahibidir"
    KULLANICILAR ||--o{ SIPARISLER : "verir"
    KULLANICILAR |o--o{ URUNLER : "satar"
    KULLANICILAR ||--o{ YORUMLAR : "yazar"
    ADRESLER |o--o{ SIPARISLER : "teslimat"
    KATEGORILER |o--o{ URUNLER : "siniflar"
    KATEGORILER |o--o{ KATEGORILER : "ust"
    SIPARISLER ||--|{ SIPARIS_KALEMLERI : "icerir"
    URUNLER ||--o{ SIPARIS_KALEMLERI : "satilir"
    SIPARISLER ||--o{ ODEMELER : "odenir"
    URUNLER ||--o{ YORUMLAR : "hakkinda"
```

Diyagram bir iddiadır; doğrulaması katalogdadır:

```sql
SELECT c.conrelid::regclass::text AS cocuk, a.attname AS fk_sutun,
       c.confrelid::regclass::text AS ebeveyn, c.confdeltype AS silme
FROM pg_constraint c
JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY (c.conkey)
WHERE c.contype = 'f' AND c.connamespace = 'egitim'::regnamespace
ORDER BY 1, 2;
```
```
       cocuk       |   fk_sutun   |   ebeveyn    | silme
-------------------+--------------+--------------+-------
 adresler          | kullanici_id | kullanicilar | c
 kategoriler       | ust_id       | kategoriler  | n
 odemeler          | siparis_id   | siparisler   | a
 siparis_kalemleri | siparis_id   | siparisler   | c
 siparis_kalemleri | urun_id      | urunler      | a
 siparisler        | adres_id     | adresler     | n
 siparisler        | kullanici_id | kullanicilar | a
 urunler           | kategori_id  | kategoriler  | n
 urunler           | satici_id    | kullanicilar | n
 yorumlar          | kullanici_id | kullanicilar | c
 yorumlar          | urun_id      | urunler      | c
(11 rows)
```

**Yorum:** 11 FK = diyagramdaki 11 kenar. `silme`: `c` CASCADE, `n` SET NULL, `a` NO ACTION. Zorunlu/opsiyonel uç, FK sütununun `NOT NULL` olup olmamasından gelir: `siparisler.adres_id` NULL olabilir → `|o` (sıfır ya da bir adres). Diyagramın **gösteremediği** iki kural: `siparis_kalemleri`'nin `UNIQUE (siparis_id, urun_id)`'si (aynı ürün bir siparişte bir kez) ve "bir siparişin en az bir kalemi olmalı" (`||--|{`) — ikincisini şema **zorlamaz**; sipariş kalemsiz eklenebilir. Diyagramla şema arasındaki her fark ya bir hata ya da uygulamaya bırakılmış bir kuraldır; hangisi olduğunu yaz.

#### B. 4NF VE 5NF

##### Örnek 2 — 4NF ihlali: bağımsız iki liste aynı tabloda

Bir kursun birden çok eğitmeni ve birden çok kitabı var; hangi eğitmenin hangi kitabı kullandığı **anlamsız** (tüm eğitmenler tüm kitapları kullanıyor).

```sql
CREATE TABLE kurs_egitmen_kitap (kurs text, egitmen text, kitap text, PRIMARY KEY (kurs, egitmen, kitap));
INSERT INTO kurs_egitmen_kitap VALUES
 ('SQL','Ayse','Ders Notu'),('SQL','Ayse','PG Kitabi'),('SQL','Ayse','Is Ornekleri'),
 ('SQL','Mehmet','Ders Notu'),('SQL','Mehmet','PG Kitabi'),('SQL','Mehmet','Is Ornekleri'),
 ('Python','Ayse','Python 101');
SELECT kurs, count(*) AS satir, count(DISTINCT egitmen) AS egitmen, count(DISTINCT kitap) AS kitap
FROM kurs_egitmen_kitap GROUP BY kurs ORDER BY kurs;
```
```
  kurs  | satir | egitmen | kitap
--------+-------+---------+-------
 Python |     1 |       1 |     1
 SQL    |     6 |       2 |     3
```

**Yorum:** Tablo BCNF'tedir — tek anahtar üç sütunun tamamı, önemsiz olmayan FD yok. Yine de SQL kursu için 2 × 3 = 6 satır yazıldı: `kurs ↠ egitmen` ve `kurs ↠ kitap`. Yeni bir kitap eklemek **iki** satır (her eğitmen için) gerektirir. Bunu unutursan:

```sql
INSERT INTO kurs_egitmen_kitap VALUES ('SQL','Ayse','Performans Rehberi');
SELECT egitmen, count(*) AS kitap_sayisi FROM kurs_egitmen_kitap
WHERE kurs = 'SQL' GROUP BY egitmen ORDER BY egitmen;
```
```
 egitmen | kitap_sayisi
---------+--------------
 Ayse    |            4
 Mehmet  |            3
```

**Yorum:** Şimdi tablo "Mehmet bu kitabı kullanmıyor" diyor — bu bilgi hiç verilmedi; kısmi ekleme yanlış bir olgu üretti. Bu bir **ekleme anomalisidir** ve hiçbir FD ile yakalanmaz.

##### Örnek 3 — 4NF ayrıştırması ve kayıpsızlık kanıtı

```sql
DELETE FROM kurs_egitmen_kitap WHERE kitap = 'Performans Rehberi';
CREATE TABLE kurs_egitmen AS SELECT DISTINCT kurs, egitmen FROM kurs_egitmen_kitap;
CREATE TABLE kurs_kitap   AS SELECT DISTINCT kurs, kitap   FROM kurs_egitmen_kitap;
SELECT (SELECT count(*) FROM kurs_egitmen_kitap) AS orijinal,
       (SELECT count(*) FROM kurs_egitmen) + (SELECT count(*) FROM kurs_kitap) AS ayrisik,
       (SELECT count(*) FROM (SELECT kurs, egitmen, kitap FROM kurs_egitmen JOIN kurs_kitap USING (kurs)
                              EXCEPT SELECT * FROM kurs_egitmen_kitap) x) AS fazla,
       (SELECT count(*) FROM (SELECT * FROM kurs_egitmen_kitap
                              EXCEPT SELECT kurs, egitmen, kitap FROM kurs_egitmen JOIN kurs_kitap USING (kurs)) x) AS eksik;
```
```
 orijinal | ayrisik | fazla | eksik
----------+---------+-------+-------
        7 |       7 |     0 |     0
```

**Yorum:** İki yönlü `EXCEPT` sıfır → ayrıştırma kayıpsız ([M08](M08_normalizasyon.md) Örnek 6'nın yöntemi). Satır sayısı bu küçük örnekte eşit (7 = 3 + 4), ama büyüme farklıdır: 10 eğitmen × 20 kitap tek tabloda 200, ayrışıkta 30 satır. Asıl kazanç sayı değil, **yeni kitap = tek satır** olması.

##### Örnek 4 — 5NF: üç tablolu ayrıştırma ve iş kuralı

Tedarik: hangi tedarikçi hangi parçayı hangi projeye veriyor. İş kuralı (döngüsel): *Bir tedarikçi bir parçayı satıyorsa, bir proje o parçayı kullanıyorsa ve o tedarikçi o projeye tedarik yapıyorsa, o parçayı o projeye o tedarikçi verir.*

```sql
CREATE TABLE tedarik (tedarikci text, parca text, proje text, PRIMARY KEY (tedarikci, parca, proje));
INSERT INTO tedarik VALUES ('Acme','vida','Kopru'),('Acme','somun','Tunel'),('Beta','vida','Tunel'),('Acme','vida','Tunel');
CREATE TABLE ted_parca   AS SELECT DISTINCT tedarikci, parca FROM tedarik;
CREATE TABLE parca_proje AS SELECT DISTINCT parca, proje     FROM tedarik;
CREATE TABLE proje_ted   AS SELECT DISTINCT proje, tedarikci FROM tedarik;

SELECT 'iki tablo' AS birlesim, count(*) AS satir,
  (SELECT count(*) FROM (SELECT tp.tedarikci, tp.parca, pp.proje FROM ted_parca tp JOIN parca_proje pp USING (parca)
                         EXCEPT SELECT * FROM tedarik) x) AS sahte
FROM ted_parca tp JOIN parca_proje pp USING (parca)
UNION ALL
SELECT 'uc tablo', count(*),
  (SELECT count(*) FROM (SELECT tp.tedarikci, tp.parca, pp.proje FROM ted_parca tp JOIN parca_proje pp USING (parca)
                         JOIN proje_ted pt ON pt.proje = pp.proje AND pt.tedarikci = tp.tedarikci
                         EXCEPT SELECT * FROM tedarik) x)
FROM ted_parca tp JOIN parca_proje pp USING (parca)
JOIN proje_ted pt ON pt.proje = pp.proje AND pt.tedarikci = tp.tedarikci;
```
```
 birlesim  | satir | sahte
-----------+-------+-------
 iki tablo |     5 |     1
 uc tablo  |     4 |     0
```
```sql
SELECT tp.tedarikci, tp.parca, pp.proje FROM ted_parca tp JOIN parca_proje pp USING (parca)
EXCEPT SELECT * FROM tedarik;
```
```
 tedarikci | parca | proje
-----------+-------+-------
 Beta      | vida  | Kopru
```

**Yorum:** Hiçbir iki projeksiyonun birleşimi tabloyu geri vermez (burada `ted_parca ⋈ parca_proje` sahte bir "Beta vida'yı Köprü'ye veriyor" satırı üretti). Üçünün birleşimi tam olarak geri verir → tabloda bir **birleşim bağımlılığı** var ve üç ikili tabloya ayrıştırma (5NF) kayıpsız.

##### Örnek 5 — Kural geçersizse 5NF ayrıştırması kayıplıdır

İş kuralı değişti: Acme artık Tünel projesine vida vermiyor (ama somun vermeye devam ediyor, Beta da Tünel'e vida veriyor).

```sql
DELETE FROM tedarik WHERE (tedarikci, parca, proje) = ('Acme','vida','Tunel');
TRUNCATE ted_parca, parca_proje, proje_ted;
INSERT INTO ted_parca   SELECT DISTINCT tedarikci, parca FROM tedarik;
INSERT INTO parca_proje SELECT DISTINCT parca, proje     FROM tedarik;
INSERT INTO proje_ted   SELECT DISTINCT proje, tedarikci FROM tedarik;
SELECT tp.tedarikci, tp.parca, pp.proje
FROM ted_parca tp JOIN parca_proje pp USING (parca)
JOIN proje_ted pt ON pt.proje = pp.proje AND pt.tedarikci = tp.tedarikci
EXCEPT SELECT * FROM tedarik;
```
```
 tedarikci | parca | proje
-----------+-------+-------
 Acme      | vida  | Tunel
```

**Yorum:** Üç tablo hâlâ "Acme vida satar", "Tünel vida kullanır", "Acme Tünel'e tedarik yapar" der; birleşim silinen olguyu **geri üretir**. Ayrıştırma ancak döngüsel kural her zaman doğruysa geçerlidir. Bu yüzden 5NF bir veri sorusu değil bir **iş kuralı** sorusudur: kuralı iş birimine doğrulatmadan üç tabloya bölme. Kural yoksa doğru tasarım üçlü tablodur (Örnek 4'ün orijinali).

#### C. ŞEMA GÖÇÜ

##### Örnek 6 — Hangi ALTER tabloyu yeniden yazar?

`pg_relation_filenode()` tablonun diskteki dosya numarasıdır; yeniden yazım yeni bir dosya oluşturur.

```sql
CREATE TEMP TABLE olcum (adim text, dosya oid);
INSERT INTO olcum VALUES ('baslangic', pg_relation_filenode('test_m08b.musteri'));
ALTER TABLE musteri ADD COLUMN segment text NOT NULL DEFAULT 'standart';
INSERT INTO olcum VALUES ('ADD COLUMN DEFAULT sabit', pg_relation_filenode('test_m08b.musteri'));
ALTER TABLE musteri ADD COLUMN kayit timestamptz NOT NULL DEFAULT now();
INSERT INTO olcum VALUES ('ADD COLUMN DEFAULT now()', pg_relation_filenode('test_m08b.musteri'));
ALTER TABLE musteri ADD COLUMN rast float8 DEFAULT random();
INSERT INTO olcum VALUES ('ADD COLUMN DEFAULT random()', pg_relation_filenode('test_m08b.musteri'));
ALTER TABLE musteri ALTER COLUMN ad TYPE varchar(100);
INSERT INTO olcum VALUES ('varchar(50) -> varchar(100)', pg_relation_filenode('test_m08b.musteri'));
ALTER TABLE musteri ALTER COLUMN ad TYPE text;
INSERT INTO olcum VALUES ('varchar -> text', pg_relation_filenode('test_m08b.musteri'));
ALTER TABLE musteri ALTER COLUMN puan TYPE bigint;
INSERT INTO olcum VALUES ('integer -> bigint', pg_relation_filenode('test_m08b.musteri'));
ALTER TABLE musteri DROP COLUMN rast;
INSERT INTO olcum VALUES ('DROP COLUMN', pg_relation_filenode('test_m08b.musteri'));
SELECT adim,
       CASE WHEN lag(dosya) OVER (ORDER BY ctid) IS NULL THEN '-'
            WHEN dosya = lag(dosya) OVER (ORDER BY ctid) THEN 'hayir' ELSE 'EVET' END AS yeniden_yazildi
FROM olcum ORDER BY ctid;
```
```
            adim             | yeniden_yazildi
-----------------------------+-----------------
 baslangic                   | -
 ADD COLUMN DEFAULT sabit    | hayir
 ADD COLUMN DEFAULT now()    | hayir
 ADD COLUMN DEFAULT random() | EVET
 varchar(50) -> varchar(100) | hayir
 varchar -> text             | hayir
 integer -> bigint           | EVET
 DROP COLUMN                 | hayir
```

**Yorum:** `now()` işlem boyunca sabittir (STABLE) — tüm satırlar aynı değeri alacağı için PostgreSQL değeri katalogda bir kez saklar. `random()` her satırda farklıdır (VOLATILE) → her satırın gerçekten yazılması gerekir. `integer → bigint` satır biçimini değiştirir → tam yeniden yazım ve süre boyunca `ACCESS EXCLUSIVE`. 10 000 satırda fark edilmez; 500 milyon satırlık bir olay tablosunda saatlerdir. Büyük tabloda kimlik genişletme için: yeni `bigint` sütun ekle, trigger ile eşle, toplu geri doldur, kısa bir kilitle sütunları değiştir (Örnek 10'un deseni).

##### Örnek 7 — Hangi işlem hangi kilidi alır?

PGlite tek oturumludur; kilidi alan işlemin içinden `pg_locks`'u okuruz.

```sql
BEGIN;
ALTER TABLE musteri ADD COLUMN notlar text;
SELECT 'ADD COLUMN' AS islem, string_agg(mode, ', ') FROM pg_locks WHERE relation = 'test_m08b.musteri'::regclass;
ROLLBACK;
```
```
   islem    |     string_agg
------------+---------------------
 ADD COLUMN | AccessExclusiveLock
```

Aynı kalıpla ölçülen diğerleri:

| İşlem | `pg_locks.mode` |
|---|---|
| `ADD CONSTRAINT ... CHECK (puan IS NOT NULL) NOT VALID` | `AccessExclusiveLock` |
| `VALIDATE CONSTRAINT puan_dolu` | `ShareUpdateExclusiveLock` |
| `ALTER COLUMN puan SET NOT NULL` (geçerli CHECK varken) | `AccessExclusiveLock` |
| `CREATE INDEX ix_musteri_puan ON musteri (puan)` | `ShareLock` |

**Yorum:** `ADD COLUMN` anlık olsa da **en güçlü** kilidi alır: kısa sürer ama önündeki uzun bir sorguyu bekler ve beklerken kuyruğu tıkar → `lock_timeout`. `VALIDATE` tarama yapar ama `SHARE UPDATE EXCLUSIVE` okumalarla **ve yazmalarla** uyumludur — uzun sürmesi kesinti yaratmaz. `CREATE INDEX` `SHARE` alır → index kurulurken `INSERT/UPDATE/DELETE` bekler.

##### Örnek 8 — `NOT NULL` ve FK'yı canlı tabloya eklemek

`NOT NULL`: önce `NOT VALID` CHECK (anlık), sonra `VALIDATE` (tarar, yazmaları durdurmaz), sonra `SET NOT NULL` (geçerli CHECK sayesinde taramasız, anlık), en son CHECK'i kaldır.

```sql
ALTER TABLE musteri ADD CONSTRAINT puan_dolu CHECK (puan IS NOT NULL) NOT VALID;
ALTER TABLE musteri VALIDATE CONSTRAINT puan_dolu;
ALTER TABLE musteri ALTER COLUMN puan SET NOT NULL;
ALTER TABLE musteri DROP CONSTRAINT puan_dolu;
```

FK aynı desenle:
```sql
BEGIN;
ALTER TABLE siparis ADD CONSTRAINT fk_siparis_musteri FOREIGN KEY (musteri_id) REFERENCES musteri (id) NOT VALID;
SELECT c.relname, string_agg(l.mode, ', ' ORDER BY l.mode)
FROM pg_locks l JOIN pg_class c ON c.oid = l.relation
WHERE c.relname IN ('musteri','siparis') GROUP BY 1 ORDER BY 1;
COMMIT;
```
```
 relname |              string_agg
---------+---------------------------------------
 musteri | AccessShareLock, ShareRowExclusiveLock
 siparis | AccessShareLock, ShareRowExclusiveLock
```
```sql
BEGIN;
ALTER TABLE siparis VALIDATE CONSTRAINT fk_siparis_musteri;
SELECT c.relname, string_agg(l.mode, ', ' ORDER BY l.mode)
FROM pg_locks l JOIN pg_class c ON c.oid = l.relation
WHERE c.relname IN ('musteri','siparis') GROUP BY 1 ORDER BY 1;
COMMIT;
```
```
 relname |               string_agg
---------+-----------------------------------------
 musteri | AccessShareLock, RowShareLock
 siparis | AccessShareLock, ShareUpdateExclusiveLock
```
```sql
INSERT INTO siparis (musteri_id) VALUES (99999);     -- kasıtlı hata
```
```
ERROR:  insert or update on table "siparis" violates foreign key constraint "fk_siparis_musteri"
```

**Yorum:** `NOT VALID` FK, **yeni** satırlar için hemen zorlanır (son `INSERT` reddedildi), ama mevcut 20 000 satırı taramaz. `VALIDATE` tarar; bu sırada `siparis` üzerinde yalnız `SHARE UPDATE EXCLUSIVE`, `musteri` üzerinde `ROW SHARE` tutar — iki tabloya da yazma sürer. `NOT VALID` olmadan `ADD FOREIGN KEY` aynı taramayı `SHARE ROW EXCLUSIVE` altında yapar: tarama boyunca iki tabloya da yazma durur.

##### Örnek 9 — `CREATE INDEX CONCURRENTLY` işlem içinde çalışmaz

```sql
BEGIN;
CREATE INDEX CONCURRENTLY ix_musteri_puan ON musteri (puan);   -- kasıtlı hata
ROLLBACK;
```
```
ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
```

**Yorum:** `CONCURRENTLY` kendi içinde birden çok işlem kullanır (önce boş index'i kaydet, sonra iki tarama). Göç araçları her göçü varsayılan olarak bir işleme sardığı için bu satır o araçta ayrı, "işlemsiz" bir göç olarak işaretlenmelidir. Başarısız olursa geride `INVALID` bir index kalır: `SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid;` ile bul, `DROP INDEX CONCURRENTLY` ile sil, tekrar dene.

##### Örnek 10 — Sürümlü, tekrar çalıştırılabilir göç

```sql
CREATE TABLE schema_migrations (surum text PRIMARY KEY, uygulandi timestamptz NOT NULL DEFAULT now());

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM schema_migrations WHERE surum = '0007_musteri_eposta') THEN
    ALTER TABLE musteri ADD COLUMN eposta text;
    INSERT INTO schema_migrations (surum) VALUES ('0007_musteri_eposta');
  END IF;
END $$;
```

Aynı blok ikinci kez çalıştırıldığında hiçbir şey yapmaz:
```sql
SELECT surum FROM schema_migrations;
```
```
        surum
---------------------
 0007_musteri_eposta
```

**Yorum:** Değişiklik ve "uygulandı" kaydı **aynı işlemde**: ya ikisi de olur ya hiçbiri (PostgreSQL'de DDL işlem içindedir; MySQL'de değildir — §4.3). Göç dosyaları sıra numarasıyla adlandırılır (`0007_...sql`), uygulandıktan sonra **asla değiştirilmez**; düzeltme yeni bir göçtür. Flyway, Liquibase, Alembic, sqitch gibi araçlar bu tabloyu ve sıralamayı senin yerine tutar; mekanizma budur.

##### Örnek 11 — Expand-contract: sütunu kesintisiz yeniden adlandırmak

`ALTER TABLE ... RENAME COLUMN ad TO tam_ad` anlıktır ama eski kodu **anında** kırar: dağıtım sırasında eski sürüm hâlâ `ad`'ı okur. Expand-contract adımları:

1. **Expand:** yeni sütunu ekle ve yazmaları eşle.
```sql
ALTER TABLE musteri ADD COLUMN tam_ad text;
CREATE FUNCTION musteri_ad_esle() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.tam_ad := NEW.ad; RETURN NEW; END $$;
CREATE TRIGGER trg_ad_esle BEFORE INSERT OR UPDATE OF ad ON musteri
FOR EACH ROW EXECUTE FUNCTION musteri_ad_esle();
```
2. **Backfill:** mevcut satırları küçük partilerle doldur (her parti kısa bir işlem; kilitler ve WAL patlaması yok).
```sql
UPDATE musteri SET tam_ad = ad
WHERE id IN (SELECT id FROM musteri WHERE tam_ad IS NULL ORDER BY id LIMIT 4000);
SELECT count(*) FILTER (WHERE tam_ad IS NULL) AS kalan FROM musteri;
```
```
 kalan
-------
  6000
```
Kalan 0 olana kadar tekrarla (burada iki parti daha). Bu arada eklenen yeni satırları trigger doldurur:
```sql
UPDATE musteri SET tam_ad = ad WHERE id IN (SELECT id FROM musteri WHERE tam_ad IS NULL ORDER BY id LIMIT 4000);
UPDATE musteri SET tam_ad = ad WHERE id IN (SELECT id FROM musteri WHERE tam_ad IS NULL ORDER BY id LIMIT 4000);
INSERT INTO musteri (ad, puan) VALUES ('yeni musteri', 5);
SELECT count(*) FILTER (WHERE tam_ad IS NULL) AS kalan,
       count(*) FILTER (WHERE tam_ad IS DISTINCT FROM ad) AS uyusmaz,
       count(*) AS toplam
FROM musteri;
```
```
 kalan | uyusmaz | toplam
-------+---------+--------
     0 |       0 |  10001
```
3. **Okumaları geçir:** uygulamanın yeni sürümü `tam_ad`'ı okur (ve yazar).
4. **Contract:** eski sürüm tamamen devreden çıktıktan sonra trigger'ı ve `ad`'ı kaldır (`DROP TRIGGER`, `DROP COLUMN ad`), gerekirse `tam_ad`'a `NOT NULL` (Örnek 8 deseni).

**Yorum:** Her adım ayrı bir dağıtım ve ayrı bir göçtür; her adımda **geri dönüş** mümkündür (4. adıma kadar eski sütun yerinde). `uyusmaz = 0` denetimi contract'tan önceki kabul testidir.

##### Örnek 12 — SQLite ve MySQL karşılıkları (çalıştırılmadı)

```sql
-- [SQLite] Tip değiştirme: 12 adımlı tarifin özü
PRAGMA foreign_keys = OFF;
BEGIN;
CREATE TABLE musteri_yeni (id INTEGER PRIMARY KEY, ad TEXT NOT NULL, puan INTEGER NOT NULL);
INSERT INTO musteri_yeni (id, ad, puan) SELECT id, ad, coalesce(puan, 0) FROM musteri;
DROP TABLE musteri;
ALTER TABLE musteri_yeni RENAME TO musteri;
-- index'leri, trigger'ları, view'leri yeniden kur
PRAGMA foreign_key_check;
COMMIT;
PRAGMA foreign_keys = ON;
```
```sql
-- [MySQL] 8.4 — anlık sütun ekleme; algoritma desteklenmezse hata verir (sessizce kopyalamaz)
ALTER TABLE musteri ADD COLUMN segment VARCHAR(20) NOT NULL DEFAULT 'standart', ALGORITHM=INSTANT;
ALTER TABLE musteri MODIFY puan BIGINT, ALGORITHM=INPLACE, LOCK=NONE;   -- tip değişimi INPLACE desteklemez → hata
```

**Yorum:** `ALGORITHM=` ve `LOCK=` açıkça yazmak, MySQL'de beklenmedik bir tablo kopyasına karşı sigortadır: istenen algoritma mümkün değilse ifade çalışmadan hata verir.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle
Örnek 1'i çalıştır ve Mermaid diyagramını Obsidian'da ya da GitHub'da aç. Diyagramdaki her kenarın sorgu çıktısında bir satırı olduğunu tek tek işaretle. Hangi iki kural diyagramda var, şemada yok?

#### SV2 — Modifiye Et & Hipotez Kur
**(a)** Örnek 6'ya `ALTER TABLE musteri ALTER COLUMN puan TYPE numeric(10,2)` ve `ALTER TABLE musteri ALTER COLUMN tam_ad TYPE varchar(20)` ekle. Önce hangisinin yeniden yazacağını tahmin et.
**(b)** Örnek 2'ye üçüncü bir eğitmen ekle. Tek tabloda kaç satır eklemen gerekir? Ayrışık tabloda kaç?

#### SV3 — Sıfırdan Yaz
Gereksinim: *"Bir kütüphane üyelere kitap ödünç verir. Bir kitabın birden çok kopyası olur; ödünç verilen şey kopyadır. Bir üye aynı anda en fazla 3 kopya alabilir. Bir kitabın birden çok yazarı, bir yazarın birden çok kitabı olur. Gecikmede ceza yazılır; ceza ödünç kaydına bağlıdır."*
1. Varlıkları ve kardinaliteyi tablo halinde yaz; her biri için "her zaman / hiçbir zaman" cümlesi.
2. Mermaid `erDiagram` çiz.
3. DDL'i yaz, kur ve Örnek 1'in katalog sorgusuyla diyagramı doğrula.
4. Hangi kural şemada zorlanamıyor (ipucu: "en fazla 3")? Nasıl zorlarsın ([M15b](M15b_trigger_plpgsql.md))?

#### SV4 — Üretim Senaryosu
`siparis.musteri_id` (`integer`) 2 milyar sınırına yaklaşıyor; tablo 300 milyon satır ve 7/24 yazılıyor. Kesintisiz `bigint`'e geçiş için adım adım göç planı yaz: her adımın SQL'i, aldığı kilit, tahmini süresi (tarama mı, anlık mı), geri dönüş yolu ve kabul testi. Planı `test_m08b.siparis` üzerinde küçük ölçekte uygula.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**T1 — Kardinaliteyi bugünkü veriden çıkarmak.** "Şu an herkesin tek adresi var" → 1:1 tasarım; ertesi ay ikinci adres gelir. *Doğrusu:* İş kuralını sor; emin değilsen genel olanı (1:N) seç.

**T2 — Bağımsız listeleri aynı tabloya koymak.** Örnek 2. *Doğrusu:* Her bağımsız çok değerli olgu kendi tablosunda (4NF).

**T3 — 5NF'i kuralsız uygulamak.** Örnek 5. *Doğrusu:* Döngüsel kural iş biriminden doğrulanmadan üçlü ilişkiyi bölme.

**T4 — Büyük tabloda tek adımlı `ALTER TYPE`.** Örnek 6. *Doğrusu:* Yeni sütun + eşleme + backfill + değiştirme.

**T5 — `lock_timeout`'suz göç.** Anlık bir `ADD COLUMN` uzun bir rapor sorgusunu bekler ve tüm trafiği arkasında biriktirir. *Doğrusu:* `SET lock_timeout = '2s';` ve yeniden deneme.

**T6 — Uygulanmış göç dosyasını düzenlemek.** Ortamlar arasında şema ayrışır. *Doğrusu:* Her düzeltme yeni bir göç.

**T7 — Tek dağıtımda yeniden adlandırma.** Eski kod dağıtım süresince kırılır. *Doğrusu:* Expand-contract (Örnek 11).

**T8 — Başarısız `CONCURRENTLY` sonrası `INVALID` index'i unutmak.** Yazma maliyeti öder, okumaya hiç yaramaz. *Doğrusu:* `pg_index.indisvalid` denetimi göç sonrası kontrol listesinde.

---

### 8. GÜVENLİK GÖZÜYLE

- Göçleri uygulama rolüyle değil, ayrı bir **göç rolüyle** çalıştır: uygulama rolünde `CREATE`/`ALTER`/`DROP` yetkisi olmamalı ([M16b](M16b_yetkilendirme_rls.md)).
- Expand-contract sırasında yeni sütun, eski sütunun yetki ve RLS politikalarını **otomatik almaz** (sütun düzeyi `GRANT`, politika ifadeleri). Contract'tan önce yetkileri denetle.
- Kişisel veri sütunu eklerken (e-posta, telefon) ER aşamasında saklama süresini ve silme yolunu tasarla ([M19](M19_operasyon.md), KVKK).

---

### 9. PERFORMANS BOYUTU

- Yeniden yazım süresi tablo boyutuyla doğrusaldır ve WAL üretir (replikasyon gecikmesi). Ölçüm: göçü üretim boyutunda bir kopyada `\timing` ile çalıştır.
- Backfill parti boyutu: çok büyük → uzun işlem, xmin ufku geride ([M13b](M13b_mvcc_icten_disa.md)), replika gecikmesi; çok küçük → toplam süre uzar. Tipik başlangıç 1 000–10 000 satır, partiler arasında kısa bekleme.
- 4NF ayrıştırması yazmaları küçültür; okuma tarafında kombinasyon gerekiyorsa `JOIN` maliyeti gelir — ama çoğu sorgu yalnız bir listeyi ister ("kursun kitapları").

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Diyagram kodda yaşar.** Mermaid bloğu `README`'de; CI'da Örnek 1'in sorgusu ile kenar sayısı karşılaştırılır.

**Desen 2 — Göç kontrol listesi:** `lock_timeout` ayarlı mı · yeniden yazım var mı · işlem dışı adım var mı (`CONCURRENTLY`) · geri dönüş göçü yazıldı mı · kabul sorgusu (0 satır) hazır mı.

**Desen 3 — Kimlik genişletme:** yeni `bigint` sütun + trigger + backfill + `NOT VALID` kısıtlar + kısa kilitle ad değişimi (SV4).

**Desen 4 — Ayrı göç ve dağıtım:** Göç, kodun hem eski hem yeni sürümüyle uyumlu olmalı ("geriye uyumlu göç"); yıkıcı adım (contract) her zaman ayrı ve sonraki sürümdedir.

---

### 11. MİNİ PROJE — "Etkinlik Bileti" Şeması ve İlk Üç Göç

1. Gereksinim: etkinlik, mekân, salon, koltuk, bilet, müşteri, indirim kodu. Kardinalite tablosu + Mermaid diyagramı.
2. `0001_baslangic.sql`: DDL (kısıtlarla), `schema_migrations` kaydıyla, iki kez çalıştırılabilir.
3. `0002_bilet_fiyat_numeric.sql`: `fiyat` sütununu `integer`'dan `numeric(10,2)`'ye expand-contract ile taşı.
4. `0003_koltuk_fk.sql`: `NOT VALID` + `VALIDATE` ile FK.
5. Her göç için: aldığı kilitler (Örnek 7 yöntemi), yeniden yazım olup olmadığı (Örnek 6 yöntemi), kabul sorgusu.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M08b](../cevaplar/M08b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** "Bir çalışanın birden çok becerisi ve birden çok konuştuğu dili vardır" bilgisi tek tabloda `(calisan, beceri, dil)` olarak tutuluyor. Tablo hangi normal formu ihlal ediyor? Bir çalışan yeni bir dil öğrendiğinde kaç satır eklenmeli?

**S2.** Örnek 4'teki üçlü tabloyu iki tabloya (`ted_parca`, `parca_proje`) bölmek neden yanlıştır? Hangi sorguyla kanıtlarsın?

**S3.** `ALTER TABLE olay ADD COLUMN islendi boolean NOT NULL DEFAULT false;` 400 milyon satırlık tabloda ne kadar sürer ve neden? `DEFAULT gen_random_uuid()` olsaydı?

**S4.** Bir göç `ALTER TABLE siparis ADD COLUMN not text;` 40 saniye sürdü ve bu sürede tüm API istekleri zaman aşımına uğradı. Ama sütun ekleme anlık bir işlem. Ne oldu ve bir sonraki göçte ne yaparsın?

**S5.** Canlı bir tabloya FK eklemenin iki adımlı yolunu yaz ve her adımın aldığı kilidi söyle. Tek adımlı `ADD FOREIGN KEY`'den farkı nedir?

**S6.** Bir ekip MySQL'de beş DDL içeren bir göç dosyası çalıştırıyor; üçüncüsü hata veriyor. PostgreSQL'de aynı durumda şema hangi durumda kalır, MySQL'de hangi durumda?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Gereksinim metninden varlık ve kardinalite çıkarıyorum | ☐ Evet ☐ Hayır | |
| Mermaid ER diyagramı çizip katalogla doğruluyorum | ☐ Evet ☐ Hayır | |
| 4NF ihlalini tanıyıp `EXCEPT` ile kayıpsız ayrıştırıyorum | ☐ Evet ☐ Hayır | |
| 5NF ayrıştırmasının hangi kurala bağlı olduğunu açıklıyorum | ☐ Evet ☐ Hayır | |
| Bir `ALTER`'ın yeniden yazıp yazmadığını ve kilidini ölçüyorum | ☐ Evet ☐ Hayır | |
| `NOT VALID` + `VALIDATE` ve expand-contract planı yazıyorum | ☐ Evet ☐ Hayır | |
| Tekrar çalıştırılabilir, sürümlü göç dosyası yazıyorum | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M08b — ER TASARIMI, 4NF/5NF, ŞEMA GÖÇÜ
──────────────────────────────────────────────────────────
Kardinalite       : "her zaman / hiçbir zaman" sorusuyla; N:M → ara tablo
Diyagram          : Mermaid erDiagram; doğrulama pg_constraint (contype='f')
4NF               : bağımsız iki liste aynı tabloda → ayır (X ↠ Y)
5NF               : üçlü ilişki 3 ikiliye ancak döngüsel İŞ KURALI varsa
Kayıpsızlık       : iki yönlü EXCEPT = 0
Yeniden yazım     : volatile DEFAULT, int→bigint, çoğu tip değişimi
Anlık             : ADD COLUMN (sabit/stable default), varchar genişletme, DROP COLUMN
Kilit             : ALTER çoğunlukla ACCESS EXCLUSIVE → lock_timeout!
Canlı kısıt       : ADD ... NOT VALID  →  VALIDATE (SHARE UPDATE EXCLUSIVE)
NOT NULL          : CHECK NOT VALID → VALIDATE → SET NOT NULL → DROP CHECK
Index             : CREATE INDEX CONCURRENTLY — işlem bloğu dışında
Göç               : sıra numaralı, değişmez, schema_migrations ile aynı işlemde
Yeniden adlandırma: expand → backfill (partili) → okumaları geçir → contract
MySQL             : DDL örtük COMMIT; ALGORITHM=/LOCK= açıkça yaz
```

---

### 15. İLERİ OKUMA

- PostgreSQL 17 Docs — *ALTER TABLE* (Notes: hangi alt komutun yeniden yazdığı ve kilit seviyeleri), *Explicit Locking* (13.3), *CREATE INDEX* (Building Indexes Concurrently).
- Fagin, R. (1977) — *Multivalued Dependencies and a New Normal Form for Relational Databases* (4NF); Fagin (1979) — *Normal Forms and Relational Database Operators* (5NF/PJNF).
- SQLite — *ALTER TABLE* (Making Other Kinds Of Table Schema Changes).
- MySQL 8.4 Reference Manual — *Online DDL Operations*, *Statements That Cause an Implicit Commit*.
- Mermaid — *Entity Relationship Diagrams*.

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Şemayı tasarladın ve güvenle değiştirebiliyorsun. Bir sonraki gerçek dünya sorusu veri **akışıdır**: aynı kayıt iki kez gelirse? Dış sistemden gelen bir liste mevcut tabloyla nasıl birleştirilir? Yapısı önceden bilinmeyen öznitelikler nerede tutulur? [M09b](M09b_upsert_merge_json.md) `INSERT ... ON CONFLICT`, `MERGE` ve `jsonb` ile bu soruları cevaplar — ve `jsonb`'nin ne zaman bu modüldeki normal tasarımın yerine **geçmemesi** gerektiğini ölçer.

---

## 🔗 Bağlantılar

### ➡️ Sıradaki Modüller
- [M09b — UPSERT, MERGE ve JSON](M09b_upsert_merge_json.md)

### ⬅️ Önceki
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md) · [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)

### 💡 Temel Kavramlar
- ER modelleme · kardinalite · 4NF · 5NF
- `NOT VALID` · `VALIDATE` · `CONCURRENTLY` · expand-contract
- Kartlar: [Şema Göçü](../kavramlar/Sema_Gocu.md) · [Normalizasyon](../kavramlar/Normalizasyon.md) · [Kilitler](../kavramlar/Kilitler.md)

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
