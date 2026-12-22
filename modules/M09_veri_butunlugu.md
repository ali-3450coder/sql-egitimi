---
id: M09
title: "Veri Bütünlüğü"
subtitle: "Constraint, FK, CHECK, DEFAULT, DEFERRABLE, EXCLUDE"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - constraint
  - foreign-key
  - check
  - not-null
  - deferrable
  - domain
  - exclude
  - referential-action
  - toctou
prereqs: ["[[M08_normalizasyon|M08]]"]
next: ["[[M08b_er_tasarim_migration|M08b]]", "[[M09b_upsert_merge_json|M09b]]", "[[M10a_btree_secim_stratejisi|M10a]]"]
kavramlar: ["NOT NULL", "CHECK", "PRIMARY KEY", "UNIQUE", "FOREIGN KEY", "DEFAULT", "GENERATED", "IDENTITY"]
ozet: "TOCTOU yarışı canlı kanıtlandı. CHECK(tutar>0) NULL'u kabul eder. Index'siz FK 2 büyüklük mertebesi cezalı."
type: modül
---

# MODÜL [M09](M09_veri_butunlugu.md): VERİ BÜTÜNLÜĞÜ — CONSTRAINT, FK, CHECK, DEFAULT
## Faz: Çekirdek | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~5 saat

---

### META
- **Bağımlılık:** [M08](M08_normalizasyon.md) (Şema Tasarımı + Normalizasyon)
- **Sonraki:** [M08b](M08b_er_tasarim_migration.md) (ER Tasarımı, 4NF/5NF, Şema Göçü) → [M09b](M09b_upsert_merge_json.md) (UPSERT, MERGE, JSON) → [M10a](M10a_btree_secim_stratejisi.md) (İndeksleme)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m09.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: postgresql-contrib eklentileri. İki oturumlu deneyler: `seed/oturum/`.
- **Anahtar kavramlar:** domain integrity, entity integrity, referential integrity, `NOT NULL`, `CHECK`, üç değerli mantık kaçağı, `PRIMARY KEY`, `UNIQUE`, `NULLS NOT DISTINCT`, `CREATE DOMAIN`, `DEFAULT`, `GENERATED`, `IDENTITY`, `FOREIGN KEY`, referential action matrisi (`NO ACTION`/`RESTRICT`/`CASCADE`/`SET NULL`/`SET DEFAULT`), `DEFERRABLE`, `SET CONSTRAINTS`, `NOT VALID`, `VALIDATE CONSTRAINT`, `EXCLUDE`, kısmi unique index, TOCTOU yarışı, FK index maliyeti, kilit seviyesi

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Dört bütünlük katmanını (domain, entity, referential, kullanıcı-tanımlı) ve her birinin SQL karşılığını; beş referential action'ı; `NOT VALID` → `VALIDATE` akışını.
- **Anlar:** `CHECK`'in neden NULL'u kabul ettiğini (üç değerli mantık); `PRIMARY KEY`'in `UNIQUE + NOT NULL`'dan farkını; constraint'in ne zaman satır-içi, ne zaman satırlar-arası çalıştığını.
- **Uygular:** Bir tabloya doğru action'lı FK, çoklu-sütun `CHECK`, `DOMAIN` ve kısmi unique index kurar; kirli veri üzerinde kesintisiz constraint migration'ı yapar.
- **Analiz eder:** `EXPLAIN ANALYZE` çıktısındaki `Trigger for constraint` satırını okuyup index'siz FK'yı teşhis eder; bir constraint'in yazma maliyetini ölçer.
- **Değerlendirir:** "Bu kural uygulamada mı, veritabanında mı dursun?" sorusunu yarış koşulu kanıtıyla cevaplar; `CASCADE` ile `RESTRICT` arasında iş kuralına göre seçim yapar ve savunur.
- **Yeni durumda üretir:** Sıfırdan, ihlal edilemez invaryantlarla kuşanmış bir şema tasarlar ve her invaryantı ihlal denemesiyle kanıtlar.

---

### 2. NEDEN BU MODÜL VAR?

Üretimdeki sipariş tablosunda `toplam_tutar = -4500` olan 12 satır bulundu. Muhasebe kapanışı tutmuyor. Kod tarandı: uygulamanın sipariş servisinde `if (tutar < 0) throw ...` kontrolü **var**. Ama o satırlar oradan geçmemiş — biri toplu veri düzeltme scripti çalıştırmış, biri admin panelinden başka bir kod yolundan yazmış, biri de üç yıl önce şimdi silinmiş bir mikroservisten gelmiş. Uygulama kodu üç yılda beş kez yeniden yazıldı; veri kaldı.

Sonra daha kötüsü çıktı: `siparis_kalemleri` tablosunda artık var olmayan ürünlere referans veren 340 satır. Ürün silme işlemi bir yerde `DELETE FROM urunler` ile yapılmış, FK yok. Rapor sorguları bu satırları `JOIN`'de sessizce düşürüyor — ciro raporu üç yıldır **eksik**, kimse fark etmemiş.

[M08](M08_normalizasyon.md) şemayı doğru **şekle** soktu. Bu modül o şeklin **korunmasını** sağlar. Fark şudur: normalizasyon "veri nereye yazılır" sorusunu, bütünlük "hangi veri yazılamaz" sorusunu cevaplar. İkincisi olmadan birincisi bir gün sonra bozulur.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Constraint bir kod değil, bir yüklemdir

İmperatif programcının kafasındaki model şudur: "veri yazılmadan önce bir fonksiyon çalışır, kontrol eder, uygunsa yazar." Bu model constraint'i anlamak için yanlıştır.

İlişkisel modelde bir tablo, bir **yüklemin (predicate)** doğru olduğu satırlar kümesidir. `urunler` tablosu şunu söyler: "bu satırların hepsi geçerli bir üründür." Constraint, o yüklemin **yazıya geçirilmiş kısmıdır**:

```
urunler yüklemi = (her satırın tekil bir id'si var)          ← PRIMARY KEY
                ∧ (fiyat negatif değil)                       ← CHECK
                ∧ (kategori_id gerçekten bir kategoriye işaret eder) ← FOREIGN KEY
                ∧ (ad boş olamaz)                             ← NOT NULL
```

Bu yüzden constraint "yazma anında çalışan bir kontrol" değil, **tablonun tanımının parçasıdır**. Tablo o yüklemi ihlal eden bir duruma *hiç girmez* — girmesi tanım gereği imkânsızdır. Uygulama kodundaki `if`, veritabanının dışında duran bir dilekten fazlası değildir: kod yolu atlanabilir, kod değişebilir, ikinci bir yazıcı gelebilir.

**İki mekanizmanın kapsamı arasındaki fark:**

```
                    uygulama if'i              constraint
kapsam         : o kod yolundan geçen yazımlar | TÜM yazımlar
ömür           : o sürümün ömrü                | tablonun ömrü
yazıcı sayısı  : 1 (o servis)                  | hepsi (psql, script, ORM, başka servis)
eşzamanlılık   : yarışabilir (TOCTOU)          | atomik (§5 Örnek 7)
```

#### 3.2 Dört bütünlük katmanı

Bu sınıflandırma keyfi değil; her katman **farklı bir kümeye** bakar:

```
KATMAN            NEYE BAKAR                   SQL ARACI                    GÖRÜŞ ALANI
─────────────────────────────────────────────────────────────────────────────────────────
Domain            tek sütunun tek değeri       tip, NOT NULL, CHECK, DOMAIN  1 hücre
Entity            satırın kimliği              PRIMARY KEY, UNIQUE           tablo (tüm satırlar)
Referential       satırlar arası bağ           FOREIGN KEY                   iki tablo
Kullanıcı-tanımlı iş kuralı                    CHECK (çoklu sütun), EXCLUDE  1 satır / tablo
```

Bu tablo bir **karar aracıdır**: eldeki kuralın görüş alanı ne kadar geniş, o kadar üst araca çıkmak zorundasın. "Aynı odada çakışan rezervasyon olmasın" kuralı iki *farklı satırı* karşılaştırır → `CHECK` bunu **yapamaz** (`CHECK` yalnız kendi satırını görür) → `EXCLUDE` gerekir. Bu §5 Örnek 8'de kanıtlanıyor.

#### 3.3 Üç değerli mantığın bütünlükteki karşılığı

[M02](M02_select_temelleri.md)'de öğrendiğin `NULL` semantiği burada bir **güvenlik açığına** dönüşür. Bir `CHECK` yalnızca ifadesi `FALSE` olduğunda reddeder. `UNKNOWN` **red değildir**:

```
CHECK (tutar > 0)  ile  tutar = NULL:
    NULL > 0  →  UNKNOWN  →  "FALSE değil"  →  SATIR KABUL EDİLİR
```

Yani `CHECK (tutar > 0)` yazdığında kurduğun kural aslında şudur: *"tutar ya pozitif olacak ya da hiç olmayacak."* İkincisini istemiyorsan `NOT NULL`'u ayrıca yazmak zorundasın. Bu, modülün en sık üretim hatasıdır ve §5 Örnek 1'de canlı gösteriliyor.

**Anahtar sezgi:** Constraint tablonun tanımıdır, yazma yolundaki bir kontrol değil. Bu yüzden `CHECK` üç değerli mantıkla konuşur (`NULL` geçer), `EXCLUDE` satırlar arası bakar, FK ise iki tablonun yüklemini birbirine bağlar.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

```text
-- Domain katmanı (sözdizimi şablonu, çalıştırılmaz)
sutun tip NOT NULL
sutun tip CHECK (kosul)                          -- sütun-içi
CHECK (kosul_a AND kosul_b)                      -- tablo düzeyi (çoklu sütun)
CREATE DOMAIN ad AS tip [NOT NULL] CHECK (VALUE ...)
sutun tip DEFAULT ifade
sutun tip GENERATED ALWAYS AS (ifade) STORED

-- Entity katmanı
PRIMARY KEY (sutun[, ...])
UNIQUE (sutun[, ...])

-- Referential katmanı
FOREIGN KEY (sutun) REFERENCES hedef(sutun)
  [ON DELETE {NO ACTION|RESTRICT|CASCADE|SET NULL|SET DEFAULT}]
  [ON UPDATE {...}]
  [DEFERRABLE [INITIALLY {IMMEDIATE|DEFERRED}]]

-- Sonradan ekleme / kaldırma
ALTER TABLE t ADD CONSTRAINT ad ...;
ALTER TABLE t DROP CONSTRAINT ad;
SET CONSTRAINTS {ALL | ad} {DEFERRED | IMMEDIATE};
```

> **Ön bilgi — işlem (transaction).** Bu modül kontrol zamanını anlatmak için işlem kullanır; ayrıntısı [M13a](M13a_transaction_acid_izolasyon.md)'dadır. Şimdilik bu kadarı yeter: `BEGIN;` bir işlem başlatır, arkasından gelen ifadeler **tek bir bütün** olarak ya hep birlikte kalıcı olur (`COMMIT;`) ya da hiç olmamış sayılır (`ROLLBACK;`). Bir ifade hata verirse PostgreSQL o işlemdeki sonraki ifadeleri reddeder (`current transaction is aborted`) — `ROLLBACK` ile çıkılır. `psql`'de `BEGIN` yazmazsan her ifade kendi küçük işlemidir (autocommit).

**Constraint kontrol zamanı — üç kademe.** Standart bunu tanımlar; PostgreSQL uygular, ama `NOT DEFERRABLE` kısıtlarda bir fark var: `UNIQUE`/`PK`/`EXCLUDE` satır başına, **FK ise ifade sonunda** kontrol edilir (§5 Örnek 6'da ölçüldü; aşağıdaki self-FK testi de bunu gösterir):

| Kademe | Ne zaman kontrol edilir | Nasıl elde edilir |
|---|---|---|
| Satır başına | her satır yazıldığı an | `NOT DEFERRABLE` `UNIQUE` / `PRIMARY KEY` / `EXCLUDE` (varsayılan); `CHECK` ve `NOT NULL` her zaman satır başına ve ertelenemez |
| İfade sonunda | tüm `UPDATE`/`INSERT` bittiğinde | `NOT DEFERRABLE` **FK** (varsayılan); `DEFERRABLE INITIALLY IMMEDIATE` `UNIQUE`/`PK`/`EXCLUDE`/FK |
| İşlem sonunda | `COMMIT` anında | `DEFERRABLE INITIALLY DEFERRED` veya `SET CONSTRAINTS ALL DEFERRED` |

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

Üç motorun en tam uygulaması. [M09](M09_veri_butunlugu.md)'a özgü PG yetenekleri:

- **`EXCLUDE USING gist (a WITH =, b WITH &&)`** — `UNIQUE`'in genellemesi. `UNIQUE` "iki satırın değeri eşit olamaz" der; `EXCLUDE` operatörü sen seçersin (`&&` = çakışma). `btree_gist` extension'ı skaler sütunları GiST index'ine sokmak için gerekir.
- **`NOT VALID` + `VALIDATE CONSTRAINT`** — constraint'i iki adıma böler: (1) yeni yazımları hemen korumaya al, tabloyu tarama; (2) uygun bir zamanda eski satırları hafif kilitle doğrula. Üretimde kesintiyi ortadan kaldıran tek yol.
- **`NULLS NOT DISTINCT`** (PG 15+) — `UNIQUE`'in NULL davranışını tersine çevirir.
- **`DEFERRABLE`** tam destekli; `SET CONSTRAINTS` ile çalışma anında ertelenebilir.
- **`CREATE DOMAIN`** — tekrar eden `CHECK`'i tek yerde tanımla, tip olarak kullan.
- **Kritik:** PG, FK'nın **referans veren** (child) sütununa index **yaratmaz**. Hedef sütun `UNIQUE`/`PK` olmak zorunda olduğu için orada index vardır; child tarafı çıplak kalır. Sonuç §9.1'de ölçüldü: parent `DELETE`'i 200× yavaşlatır.

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18'de `NOT NULL` kısıtları `pg_constraint`'te (`contype = 'n'`) adlandırılmış kısıt olarak görünür ve `NOT VALID` ile eklenip sonra `VALIDATE` edilebilir (büyük tabloda kesintisiz `NOT NULL`, [M08b](M08b_er_tasarim_migration.md)). Ayrıca PK/UNIQUE için zamansal `WITHOUT OVERLAPS` kısıtları geldi (çakışan dönemleri engeller; PG 17'de karşılığı `EXCLUDE USING gist`). Bu modüldeki kısıt listeleri PG 17'dendir; PG 18'de ek `n` satırları görürsün.

#### 4.3 SQLite Davranışı [SQLite]

```
### PRAGMA foreign_keys değeri (scripts/sq wrapper açıyor):
foreign_keys
------------
           1
```

Dört önemli fark, hepsi gerçek koşumla doğrulandı:

**(a) `TEXT PRIMARY KEY` sütunu NULL kabul eder.** SQLite'ın en tehlikili bütünlük tuzağı:

```
CREATE TABLE t_pk (kod TEXT PRIMARY KEY, ad TEXT);
INSERT INTO t_pk VALUES (NULL,'birinci');
INSERT INTO t_pk VALUES (NULL,'ikinci');
SELECT count(*) AS satir, count(kod) AS dolu_kod FROM t_pk;
satir  dolu_kod
-----  --------
    2         0
```

**İki satır, sıfır dolu anahtar.** SQLite belgeleri bunu "eski bir hatanın geriye dönük uyumluluk için korunması" olarak açıklar. `INTEGER PRIMARY KEY` (rowid takma adı) farklı davranır — NULL verirsen otomatik numara üretir:

```
CREATE TABLE t_ipk (id INTEGER PRIMARY KEY, ad TEXT);
INSERT INTO t_ipk VALUES (NULL,'otomatik-numara');
id        ad
--  ---------------
 1  otomatik-numara
```

→ **Kural:** SQLite'ta `INTEGER` olmayan her `PRIMARY KEY` sütununa `NOT NULL`'u **elle** yaz.

**(b) `STRICT` tablolar tip zorlaması getirir** (3.37+). [M08](M08_normalizasyon.md)'in tip afinitesi tuzağının çözümü:

```
CREATE TABLE t_strict (id INTEGER PRIMARY KEY, tutar REAL NOT NULL) STRICT;
INSERT INTO t_strict VALUES (1,'bedava');
Error: cannot store TEXT value in REAL column t_strict.tutar

-- STRICT olmayan aynı tablo:
CREATE TABLE t_gevsek (id INTEGER PRIMARY KEY, tutar REAL NOT NULL);
INSERT INTO t_gevsek VALUES (1,'bedava');
id  tutar   typeof(tutar)
--  ------  -------------
 1  bedava  text
```

**(c) `ALTER TABLE ... ADD CHECK` beklenmedik davranır.** Belgelenmiş `ALTER TABLE` biçimleri yalnız `RENAME`/`ADD COLUMN`/`DROP COLUMN` olmasına rağmen `ADD CHECK` reddedilmiyor — ama sonucu tablodaki **mevcut veriye** bağlı:

| Tablo durumu | `ALTER TABLE ... ADD CHECK (a > 0)` sonucu |
|---|---|
| Boş | başarılı — şemaya `CHECK (a > 0)` eklenir |
| Kurala uyan satır (`a=5`) | başarılı |
| Kuralı ihlal eden satır (`a=-5`) | `Error: constraint failed` |
| **NULL satır (`a=NULL`)** | **`Error: constraint failed`** ← tutarsız |

Son satır bir iç tutarsızlıktır ve doğrulandı:

```
CREATE TABLE n1 (a INTEGER);
INSERT INTO n1 VALUES (NULL);
ALTER TABLE n1 ADD CHECK (a > 0);
Error near line 5: constraint failed
2) sema son hali:|CREATE TABLE n1 (a INTEGER)        ← şema DEĞİŞMEDİ

-- Ama aynı CHECK baştan tanımlıysa aynı NULL kabul edilir:
CREATE TABLE n2 (a INTEGER CHECK (a > 0));
INSERT INTO n2 VALUES (NULL);
3) ... -> satir:|1                                   ← YAZILDI
```

Yani SQLite'ın geriye dönük doğrulaması, kendi `INSERT` semantiğinden **daha katıdır**. PostgreSQL ikisinde de tutarlıdır:

```
PG: ADD CHECK mevcut NULL satirla BASARILI
PG: sonradan NULL INSERT da basarili, satir=2
```

→ **Kural:** SQLite'ta constraint eklemek için belgelenmiş yol tabloyu **yeniden kurmaktır**. Doğrulandı:

```sql
PRAGMA foreign_keys=OFF;
BEGIN;
CREATE TABLE t_chk_yeni (id INTEGER PRIMARY KEY, tutar NUMERIC CHECK (tutar > 0),
                         vergi NUMERIC CHECK (vergi >= 0), CHECK (tutar < 1000));
INSERT INTO t_chk_yeni SELECT id, tutar, vergi FROM t_chk;
DROP TABLE t_chk;
ALTER TABLE t_chk_yeni RENAME TO t_chk;
COMMIT;
PRAGMA foreign_keys=ON;
PRAGMA integrity_check;
```
```
ok
CREATE TABLE "t_chk" (id INTEGER PRIMARY KEY, tutar NUMERIC CHECK (tutar > 0), vergi NUMERIC CHECK (vergi >= 0), CHECK (tutar < 1000))

-- yeni constraint çalışıyor:
INSERT INTO t_chk VALUES (9, 5000, 0);
Error near line 1: CHECK constraint failed: tutar < 1000
```

**(d) `DEFERRABLE INITIALLY DEFERRED` FK'da desteklenir**, ve `PRAGMA foreign_key_check` adli bir araç sunar (§8.2). `CREATE DOMAIN` ve `EXCLUDE` yoktur:

```
CREATE DOMAIN pozitif AS NUMERIC CHECK (VALUE > 0);
Parse error near line 20: near "DOMAIN": syntax error
```

`GENERATED` sütun hem `VIRTUAL` hem `STORED` olarak var:

```
CREATE TABLE t_gen (id INTEGER PRIMARY KEY, m INTEGER, f REAL,
                    ara REAL GENERATED ALWAYS AS (m*f) VIRTUAL,
                    ara2 REAL GENERATED ALWAYS AS (m*f) STORED);
id  m   f           ara                 ara2
--  -  ----  ------------------  ------------------
 1  3  19.9  59.699999999999996  59.699999999999996
```

#### 4.4 MySQL Davranışı [MySQL]

**(a) FK, child sütununa index'i OTOMATİK yaratır** — PG'den en önemli pratik fark:

```
CREATE TABLE alt_t (id INT PRIMARY KEY, a_id INT, FOREIGN KEY (a_id) REFERENCES ana(id) ON DELETE CASCADE);
SHOW INDEX FROM alt_t;
Table  Non_unique  Key_name  Seq_in_index  Column_name  ...
alt_t  0           PRIMARY   1             id
alt_t  1           a_id      1             a_id          ← İSTEMEDİN, YARATILDI
```

Bu, MySQL'de §9.1'deki performans tuzağının **kendiliğinden kapalı** olduğu anlamına gelir. PG'den MySQL'e geçen biri bu farkı bilmezse PG tarafında bomba bırakır.

**(b) `ON DELETE SET DEFAULT` sessizce farklı davranır** — [M09](M09_veri_butunlugu.md)'un en sinsi motor farkı. DDL kabul edilir, şemada görünür, ama InnoDB çalışma anında `NO ACTION` gibi davranır:

```sql
-- [MySQL]
CREATE TABLE sd (id INT PRIMARY KEY, a INT DEFAULT 1,
                 FOREIGN KEY (a) REFERENCES ana2(id) ON DELETE SET DEFAULT);
```
```
Create Table: CREATE TABLE `sd` (
  ...
  CONSTRAINT `sd_ibfk_1` FOREIGN KEY (`a`) REFERENCES `ana2` (`id`) ON DELETE SET DEFAULT
) ENGINE=InnoDB ...                        ← şemada DURUYOR

INSERT INTO sd VALUES (1,7);
DELETE FROM ana2 WHERE id=7;               ← SET DEFAULT çalışsa a=1 olacaktı
ERROR 1451 (23000): Cannot delete or update a parent row: a foreign key constraint fails
  (`test_m09`.`sd`, CONSTRAINT `sd_ibfk_1` FOREIGN KEY (`a`) REFERENCES `ana2` (`id`))
```

Hata mesajı `ON DELETE SET DEFAULT` cümlesini bile **düşürüyor**. PostgreSQL aynı tanımla gerçekten `SET DEFAULT` uygular (§5 Örnek 4, `m_id` → 5). Bu, [M08](M08_normalizasyon.md)'deki "MySQL 8.0.16 öncesi `CHECK`'i sessizce yoksayar" tuzağının kardeşidir: *sözdizimi kabul edilmesi, semantiğin uygulandığı anlamına gelmez.*

**(c) Olmayan özellikler** — hepsi gerçek hata mesajıyla doğrulandı:

```
DEFERRABLE INITIALLY DEFERRED  → ERROR 1064 (42000): ... syntax error near 'DEFERRABLE INITIALLY DEFERRED)'
SET CONSTRAINTS ALL DEFERRED   → ERROR 1064 (42000): ... syntax error near 'ALL DEFERRED'
CREATE DOMAIN                  → ERROR 1064 (42000): ... syntax error near 'DOMAIN pozitif AS DECIMAL(10,2)...'
EXCLUDE USING gist             → ERROR 1064 (42000): ... syntax error near 'USING gist (oda WITH =))'
ADD CONSTRAINT ... NOT VALID   → ERROR 1064 (42000): ... syntax error near 'VALID'
```

`ALTER TABLE ... ADD CONSTRAINT` (NOT VALID'siz) normal çalışır ve PG'nin aksine constraint adını şemada saklar:

```
ALTER TABLE odeme ADD CONSTRAINT ck2 CHECK (tutar < 100000);
Create Table: CREATE TABLE `odeme` (
  ...
  CONSTRAINT `ck2` CHECK ((`tutar` < 100000)),
  CONSTRAINT `odeme_chk_1` CHECK ((`tutar` > 0))
)
```

**(d) Hata kodları** (üretimde hata sınıflandırması için gerekli):

| İhlal | MySQL kodu | PostgreSQL SQLSTATE |
|---|---|---|
| `CHECK` | `ERROR 3819 (HY000)` | `23514` |
| `NOT NULL` | `ERROR 1048 (23000)` | `23502` |
| `UNIQUE`/`PK` | `ERROR 1062 (23000)` | `23505` |
| FK (child yazımı) | `ERROR 1452 (23000)` | `23503` |
| FK (parent silimi) | `ERROR 1451 (23000)` | `23503` |
| `GENERATED` sütuna yazma | `ERROR 3105 (HY000)` | (hata metni: *cannot insert a non-DEFAULT value*) |

**(e) NULL davranışı PG ile aynı:** `CHECK` NULL'u kabul eder, `UNIQUE` çoklu NULL'a izin verir:

```
INSERT INTO odeme VALUES (5,NULL,'TRY');
id  tutar   para_br
1   100.00  TRY
5   NULL    TRY        ← CHECK (tutar > 0) varken NULL geçti

INSERT INTO u1 VALUES (1,NULL),(2,NULL),(3,NULL);
satir  dolu
3      0                ← UNIQUE sütununda üç NULL
```

#### 4.5 Motor karşılaştırma tablosu

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| `NOT NULL`, `UNIQUE`, `PK` | ✅ | ✅ (⚠️ TEXT PK NULL kabul eder) | ✅ |
| `CHECK` | ✅ | ✅ | ✅ (8.0.16+) |
| `CHECK`'te NULL kabulü | geçer | geçer | geçer |
| FK zorlaması | ✅ | varsayılan **KAPALI** (`PRAGMA`) | ✅ (InnoDB) |
| FK child index'i | **yaratılmaz** | yaratılmaz | **otomatik yaratılır** |
| `ON DELETE CASCADE/SET NULL/RESTRICT` | ✅ | ✅ | ✅ |
| `ON DELETE SET DEFAULT` | ✅ gerçekten uygular | ✅ | ⚠️ kabul eder, **uygulamaz** |
| `DEFERRABLE` | ✅ (tam) | ✅ (FK'da) | ❌ |
| `SET CONSTRAINTS` | ✅ | ❌ | ❌ |
| `NOT VALID` / `VALIDATE` | ✅ | ❌ | ❌ |
| `CREATE DOMAIN` | ✅ | ❌ | ❌ |
| `EXCLUDE` | ✅ | ❌ | ❌ |
| `GENERATED` (STORED/VIRTUAL) | STORED | ikisi de | ikisi de |
| Sonradan constraint ekleme | `ALTER TABLE` | tabloyu yeniden kur | `ALTER TABLE` |
| `NULLS NOT DISTINCT` | ✅ (15+) | ❌ | ❌ |
| Kirli veri tespit aracı | `VALIDATE CONSTRAINT` | `PRAGMA foreign_key_check` | manuel `LEFT JOIN` |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Tüm testler izole `test_m09` şemasında koşturuldu (`egitim` şemasına DDL yapılmadı). **Tezgâh:** `psql -d sql_egitim -f seed/tezgah/m09.sql` (önkoşul: `seed/perf_harness.sql`), sonra oturumda `SET search_path = test_m09, egitim, public;`. Öneksiz tablo adları `test_m09`'dan okunur.

#### Örnek 1: `CHECK`'in NULL kaçağı — modülün en pahalı hatası

```sql
CREATE TABLE odeme (
  id        int PRIMARY KEY,
  tutar     numeric(10,2) CHECK (tutar > 0),
  para_br   char(3)       NOT NULL
);
INSERT INTO odeme VALUES (1, 100.00, 'TRY');   -- geçerli
INSERT INTO odeme VALUES (2, -50.00, 'TRY');   -- negatif
INSERT INTO odeme VALUES (3, 0, 'TRY');        -- sıfır
INSERT INTO odeme VALUES (4, 10.00, NULL);     -- NOT NULL ihlali
INSERT INTO odeme VALUES (5, NULL, 'TRY');     -- ← tutar NULL. Geçer mi?
```

**Çıktı:**
```
--- 1) gecerli satir
INSERT 0 1
--- 2) CHECK ihlali: negatif tutar
ERROR:  new row for relation "odeme" violates check constraint "odeme_tutar_check"
DETAIL:  Failing row contains (2, -50.00, TRY).
--- 3) CHECK ihlali: sifir
ERROR:  new row for relation "odeme" violates check constraint "odeme_tutar_check"
DETAIL:  Failing row contains (3, 0.00, TRY).
--- 4) NOT NULL ihlali
ERROR:  null value in column "para_br" of relation "odeme" violates not-null constraint
DETAIL:  Failing row contains (4, 10.00, null).
--- 5) TUZAK: tutar NULL — CHECK gecer mi?
INSERT 0 1                                     ← ★ GEÇTİ
--- 6) tabloda ne var?
 id | tutar  | para_br
----+--------+---------
  1 | 100.00 | TRY
  5 |        | TRY                             ← ★ tutarı olmayan ödeme
(2 rows)
```

**Neden:** `CHECK` yalnız `FALSE` sonucunda reddeder.

```sql
SELECT NULL > 0 AS "null_gt_0", (NULL > 0) IS NULL AS "sonuc_unknown";
```
```
 null_gt_0 | sonuc_unknown
-----------+---------------
           | t                ← UNKNOWN; FALSE değil, dolayısıyla red değil
```

**Yorum:** `-50` ve `0` reddedildi ama `NULL` geçti. `tutar` sütununda `CHECK (tutar > 0)` yazarak kurduğun kural gerçekte *"pozitif ya da yok"*tur. Doğrusu her zaman ikisi birlikte:

```sql
tutar numeric(10,2) NOT NULL CHECK (tutar > 0)
```

Bu aynı üç değerli mantığın [M02](M02_select_temelleri.md) (`WHERE`), [M06a](M06a_subquery_exists.md) (`NOT IN`) ve şimdi [M09](M09_veri_butunlugu.md) (`CHECK`) ayağıdır — SQL'de NULL üç ayrı yerde aynı şekilde ısırır.

#### Örnek 2: `PRIMARY KEY` gerçekten `UNIQUE + NOT NULL` mi?

```sql
-- A) UNIQUE sütununa kaç NULL sığar?
CREATE TABLE u_klasik (id int PRIMARY KEY, vkn text UNIQUE);
INSERT INTO u_klasik VALUES (1,'111'),(2,NULL),(3,NULL),(4,NULL);
SELECT count(*) AS satir, count(vkn) AS dolu_vkn FROM u_klasik;
INSERT INTO u_klasik VALUES (5,'111');          -- dolu değer tekrarı
```

**Çıktı:**
```
INSERT 0 4
 satir | dolu_vkn
-------+----------
     4 |        1                    ← üç NULL yan yana durdu

--- ayni dolu degeri iki kez?
ERROR:  duplicate key value violates unique constraint "u_klasik_vkn_key"
DETAIL:  Key (vkn)=(111) already exists.
```

`UNIQUE` "iki satır eşit olamaz" der; `NULL = NULL` **UNKNOWN** olduğu için iki NULL "eşit değil" sayılır → sınırsız NULL sığar. PG 15'ten beri bu tersine çevrilebilir:

```sql
CREATE TABLE u_yeni (id int PRIMARY KEY, vkn text UNIQUE NULLS NOT DISTINCT);
INSERT INTO u_yeni VALUES (1,NULL);
INSERT INTO u_yeni VALUES (2,NULL);
```
```
INSERT 0 1
ERROR:  duplicate key value violates unique constraint "u_yeni_vkn_key"
DETAIL:  Key (vkn)=(null) already exists.        ← NULL'lar artık "eşit"
```

**`PRIMARY KEY` ile farkı:**

```sql
CREATE TABLE pk_test (a int PRIMARY KEY);
INSERT INTO pk_test VALUES (NULL);
```
```
ERROR:  null value in column "a" of relation "pk_test" violates not-null constraint
DETAIL:  Failing row contains (null).
```

Katalogda ilginç bir ayrıntı: `NOT NULL` ayrı bir constraint satırı olarak **görünmez**, sütun bayrağı olarak durur.

```
   conname    | contype | pg_get_constraintdef
--------------+---------+----------------------
 pk_test_pkey | p       | PRIMARY KEY (a)         ← tek constraint

 attname | attnotnull
---------+------------
 a       | t                                      ← NOT NULL burada
```

**Yorum:** Kural — `UNIQUE` sütununu kimlik olarak kullanacaksan `NOT NULL`'u ayrıca yaz, yoksa "kimliği olmayan" satırlar birikir. `PRIMARY KEY` bunu senin için yapar; farkı budur.

#### Örnek 3: `DEFAULT`, `IDENTITY`, `DOMAIN`, `GENERATED`

```sql
CREATE TABLE d_test (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                     durum text NOT NULL DEFAULT 'beklemede',
                     olusma timestamptz NOT NULL DEFAULT now());
INSERT INTO d_test (durum) VALUES ('odendi');   -- açık değer
INSERT INTO d_test DEFAULT VALUES;              -- sütun hiç yazılmadı
INSERT INTO d_test (durum) VALUES (NULL);       -- açıkça NULL yazıldı
```

**Çıktı:**
```
INSERT 0 1
--- sutunu hic yazmazsan DEFAULT devreye girer
INSERT 0 1
--- acikca NULL yazarsan DEFAULT DEVREYE GIRMEZ
ERROR:  null value in column "durum" of relation "d_test" violates not-null constraint
DETAIL:  Failing row contains (3, null, 2026-07-26 16:16:29.416494+03).
 id |   durum   | zaman_dolu
----+-----------+------------
  1 | odendi    | t
  2 | beklemede | t                   ← DEFAULT uygulandı
```

**Kritik ayrım:** `DEFAULT`, sütun **atlandığında** devreye girer. Açıkça `NULL` yazmak DEFAULT'u tetiklemez — ORM'lerin "boş alanı NULL olarak gönderme" davranışı bu yüzden `NOT NULL DEFAULT` sütunlarda hata üretir. Ayrıca `DETAIL` satırındaki `id=3`: başarısız `INSERT` bile identity dizisini tüketti (numara boşlukları normaldir).

```sql
INSERT INTO d_test (id, durum) VALUES (99,'zorla');
```
```
ERROR:  cannot insert a non-DEFAULT value into column "id"
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
```

**`DOMAIN` — kuralı tek yerde tanımla:**

```sql
CREATE DOMAIN pozitif_tutar AS numeric(12,2) NOT NULL CHECK (VALUE > 0);
CREATE DOMAIN eposta AS text CHECK (VALUE ~ '^[^@[:space:]]+@[^@[:space:]]+\.[a-z]{2,}$');
CREATE TABLE fatura (id int PRIMARY KEY, tutar pozitif_tutar, alici eposta);
INSERT INTO fatura VALUES (1, 250.00, 'ali@ornek.com');
INSERT INTO fatura VALUES (2, -1, 'ali@ornek.com');
INSERT INTO fatura VALUES (3, NULL, 'ali@ornek.com');
INSERT INTO fatura VALUES (4, 10, 'bozuk-eposta');
```
```
INSERT 0 1
--- domain CHECK ihlali
ERROR:  value for domain pozitif_tutar violates check constraint "pozitif_tutar_check"
--- domain NOT NULL ihlali (domain icinde tanimli)
ERROR:  domain pozitif_tutar does not allow null values
--- domain regex ihlali
ERROR:  value for domain eposta violates check constraint "eposta_check"
```

`DOMAIN`'in avantajı: 40 tabloda tekrarlanan `CHECK (tutar >= 0)` yerine tek tanım; kural değişirse tek yerde değişir. `NOT NULL`'u domain'in içine koymak da mümkün (yukarıda `pozitif_tutar` öyle) — Örnek 1'in tuzağını sistematik olarak kapatmanın yolu.

**`GENERATED ... STORED` — türetilmiş değeri hesaplatma:**

```sql
CREATE TABLE kalem (
  id int PRIMARY KEY, miktar int NOT NULL CHECK (miktar > 0),
  birim_fiyat numeric(10,2) NOT NULL CHECK (birim_fiyat >= 0),
  ara_toplam numeric(12,2) GENERATED ALWAYS AS (miktar * birim_fiyat) STORED);
INSERT INTO kalem (id,miktar,birim_fiyat) VALUES (1,3,19.90),(2,10,5.00);
```
```
 id | miktar | birim_fiyat | ara_toplam
----+--------+-------------+------------
  1 |      3 |       19.90 |      59.70
  2 |     10 |        5.00 |      50.00

-- elle yazmak yasak:
INSERT INTO kalem (id,miktar,birim_fiyat,ara_toplam) VALUES (3,1,1.00,999.00);
ERROR:  cannot insert a non-DEFAULT value into column "ara_toplam"
DETAIL:  Column "ara_toplam" is a generated column.

-- kaynak değişince türev de değişir:
UPDATE kalem SET miktar = 5 WHERE id = 1;
 id | miktar | birim_fiyat | ara_toplam
----+--------+-------------+------------
  1 |      5 |       19.90 |      99.50
```

**Yorum:** Bu, [M08](M08_normalizasyon.md)'in denormalizasyon tartışmasının bütünlük tarafındaki cevabıdır. `siparisler.toplam_tutar` gibi türetilmiş bir sütunu elle güncellemek yerine `GENERATED` yaparsan tutarsızlık **imkânsız** hale gelir — trigger yazmadan.

#### Örnek 4: Referential action matrisi — beşinin gerçek davranışı

```sql
CREATE TABLE musteri (id int PRIMARY KEY, ad text NOT NULL);
INSERT INTO musteri VALUES (1,'Ali'),(2,'Ayse'),(3,'Mehmet'),(4,'Fatma'),(5,'Zeynep');

CREATE TABLE c_noaction (id int PRIMARY KEY, m_id int REFERENCES musteri(id));                    -- varsayılan
CREATE TABLE c_restrict (id int PRIMARY KEY, m_id int REFERENCES musteri(id) ON DELETE RESTRICT);
CREATE TABLE c_cascade  (id int PRIMARY KEY, m_id int REFERENCES musteri(id) ON DELETE CASCADE);
CREATE TABLE c_setnull  (id int PRIMARY KEY, m_id int REFERENCES musteri(id) ON DELETE SET NULL);
CREATE TABLE c_setdef   (id int PRIMARY KEY, m_id int DEFAULT 5 REFERENCES musteri(id) ON DELETE SET DEFAULT);
```

**Çıktı:**
```
=== 1) Var olmayan parent-a referans (insert ihlali) ===
ERROR:  insert or update on table "c_cascade" violates foreign key constraint "c_cascade_m_id_fkey"
DETAIL:  Key (m_id)=(777) is not present in table "musteri".

=== 2) NO ACTION: parent sil ===
ERROR:  update or delete on table "musteri" violates foreign key constraint "c_noaction_m_id_fkey" on table "c_noaction"
DETAIL:  Key (id)=(1) is still referenced from table "c_noaction".

=== 3) RESTRICT: parent sil ===
ERROR:  update or delete on table "musteri" violates foreign key constraint "c_restrict_m_id_fkey" on table "c_restrict"
DETAIL:  Key (id)=(2) is still referenced from table "c_restrict".

=== 4) CASCADE: parent sil -> cocuk da gider ===
DELETE 1
 c_cascade_kalan
-----------------
               0                       ← çocuk satır silindi

=== 5) SET NULL: parent sil -> cocugun FK-si NULL olur ===
DELETE 1
 id | m_id
----+------
  1 |                                  ← NULL'landı

=== 6) SET DEFAULT: parent(6) sil -> cocuk DEFAULT(5) olur ===
DELETE 1
 id | m_id
----+------
  1 |    5                              ← DEFAULT değerine döndü
```

**`SET DEFAULT` tuzağı — DEFAULT var olmayan bir parent ise:**

```sql
CREATE TABLE c_setdef_kotu (id int PRIMARY KEY, m_id int DEFAULT 4242
  REFERENCES musteri(id) ON DELETE SET DEFAULT);
INSERT INTO c_setdef_kotu VALUES (1,7);
DELETE FROM musteri WHERE id=7;
```
```
ERROR:  insert or update on table "c_setdef_kotu" violates foreign key constraint "c_setdef_kotu_m_id_fkey"
DETAIL:  Key (m_id)=(4242) is not present in table "musteri".
 id | m_id
----+------
  1 |    7                              ← parent silinemedi, çocuk değişmedi
```

`SET DEFAULT`, DEFAULT değerinin **kendisi geçerli bir parent olmadıkça** silme işlemini tamamen bloke eder. Bu, tanım anında sessizce kurulan bir mayındır: `DEFAULT 4242` yazan kişi FK'yı düşünmez.

**Diğer doğrulanan davranışlar:**

```
=== 8) ON UPDATE CASCADE: parent anahtarı değişirse çocuk takip eder ===
UPDATE p_upd SET kod='TUR';
 id | kod
----+-----
  1 | TUR

=== 9) FK NULL değeri her zaman geçerlidir (referans zorunlu değil) ===
INSERT INTO c_upd VALUES (2, NULL);
INSERT 0 1                             ← FK "ya geçerli bir parent ya NULL" der

=== 10) FK hedefi UNIQUE olmak ZORUNDA ===
CREATE TABLE cocuk_hatali (x int REFERENCES hedef_unique_yok(a));
ERROR:  there is no unique constraint matching given keys for referenced table "hedef_unique_yok"
```

**Karar matrisi — hangi action, hangi iş kuralı:**

| Action | Anlamı | Ne zaman doğru |
|---|---|---|
| `NO ACTION` (varsayılan) | referans varsa silme | Belirsizlik istemediğin her yer. Güvenli varsayılan. |
| `RESTRICT` | aynı, ama **ertelenemez** | Silmenin *hiçbir koşulda* geçmemesi gerektiğinde (§5 Örnek 5) |
| `CASCADE` | çocukları da sil | Çocuk parent'ın **parçası** ise: sipariş→kalemler, kullanıcı→adresler |
| `SET NULL` | bağı kopar, satırı koru | Çocuk **bağımsız** bir varlık ise: ürün→kategori (kategori gider, ürün kalır) |
| `SET DEFAULT` | bilinen bir yedeğe bağla | "Silinmiş kullanıcı" gibi bir yer tutucu satır *gerçekten varsa* |

`egitim` şemasındaki seçimler bu mantığı izler ve gerekçesi okunabilir: `siparis_kalemleri → siparisler` `CASCADE` (kalem siparişin parçası), `urunler → kategoriler` `SET NULL` (ürün kategorisiz yaşayabilir), `odemeler → siparisler` action'sız (ödeme kaydı asla sessizce kaybolmamalı).

#### Örnek 5: `NO ACTION` ile `RESTRICT` arasındaki gerçek fark

Belgeler ikisini neredeyse eşdeğer anlatır. Fark yalnızca **erteleme** ile ortaya çıkar:

```sql
-- p2 = {1, 2} (tezgâh: seed/tezgah/m09.sql)
CREATE TABLE c_na (id int PRIMARY KEY, p int REFERENCES p2(id) ON DELETE NO ACTION DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE c_rs (id int PRIMARY KEY, p int REFERENCES p2(id) ON DELETE RESTRICT   DEFERRABLE INITIALLY DEFERRED);
INSERT INTO c_na VALUES (1, 1);
INSERT INTO c_rs VALUES (2, 2);

-- A) NO ACTION: parent'ı sil, sonra AYNI işlemde çocuğu da sil
BEGIN;
  DELETE FROM p2   WHERE id=1;
  DELETE FROM c_na WHERE p=1;
COMMIT;

-- B) RESTRICT: aynı sıra
BEGIN;
  DELETE FROM p2   WHERE id=2;
  DELETE FROM c_rs WHERE p=2;
COMMIT;
```

**Çıktı:**
```
--- A) NO ACTION + DEFERRED: parent sil, ayni islemde cocugu da sil -> GECER
BEGIN
DELETE 1
DELETE 1
COMMIT
       test       | parent_kalan
------------------+--------------
 NO ACTION sonucu |            0            ← başarıyla silindi

--- B) RESTRICT + DEFERRED: ayni sira -> RESTRICT ERTELENMEZ, ANINDA patlar
BEGIN
ERROR:  update or delete on table "p2" violates foreign key constraint "c_rs_p_fkey" on table "c_rs"
DETAIL:  Key (id)=(2) is still referenced from table "c_rs".
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
      test       | parent_kalan
-----------------+--------------
 RESTRICT sonucu |            1            ← silinemedi
```

**Yorum:** `NO ACTION` kontrolü işlemin sonuna **ertelenebilir** — "önce parent'ı sil, sonra çocukları temizle" sıralaması çalışır. `RESTRICT` `DEFERRABLE` yazılsa bile **anında** kontrol eder. Pratik kural: varsayılan `NO ACTION`'ı bırak; yalnızca "bu silme hiçbir sıralamayla geçmesin" demek istiyorsan `RESTRICT` yaz.

#### Örnek 6: Kontrol zamanının üç kademesi

Bu üç kademe, "constraint ne zaman bakar?" sorusunun tam cevabıdır — ve pratikte satır takası (`UNIQUE` çakışması) probleminin çözümüdür.

```sql
-- SIRA-1: NON-DEFERRABLE UNIQUE ile tek ifadede takas
CREATE TABLE sira_nd (id int PRIMARY KEY, poz int NOT NULL UNIQUE);
INSERT INTO sira_nd VALUES (1,1),(2,2);
UPDATE sira_nd SET poz = CASE poz WHEN 1 THEN 2 ELSE 1 END;

-- SIRA-2: DEFERRABLE INITIALLY IMMEDIATE ile AYNI takas
CREATE TABLE sira_di (id int PRIMARY KEY, poz int NOT NULL, UNIQUE (poz) DEFERRABLE INITIALLY IMMEDIATE);
INSERT INTO sira_di VALUES (1,1),(2,2);
UPDATE sira_di SET poz = CASE poz WHEN 1 THEN 2 ELSE 1 END;
```

**Çıktı:**
```
=== SIRA-1: NON-DEFERRABLE UNIQUE ile takas ===
ERROR:  duplicate key value violates unique constraint "sira_nd_poz_key"
DETAIL:  Key (poz)=(2) already exists.
 id | poz
----+-----
  1 |   1
  2 |   2                              ← takas OLMADI

=== SIRA-2: DEFERRABLE INITIALLY IMMEDIATE ile ayni takas ===
UPDATE 2
 id | poz
----+-----
  1 |   2
  2 |   1                              ← takas OLDU
```

**Neden:** `NOT DEFERRABLE` bir `UNIQUE` **satır başına** kontrol edilir — ilk satır `poz=2` olurken ikinci satır hâlâ `poz=2` olduğu için çakışır. `DEFERRABLE INITIALLY IMMEDIATE` ise **ifade sonunda** kontrol edilir; ifade bittiğinde çakışma kalmadığı için geçer. `DEFERRABLE` yazmak, kontrolü ertelemeden bile davranışı değiştirir.

Üçüncü kademe: takas **iki ayrı ifadeye** bölünürse ifade-sonu kontrolü de yetmez.

```sql
-- SIRA-3: iki ayrı ifade, IMMEDIATE modda
BEGIN;
  UPDATE sira_di SET poz=1 WHERE id=1;   -- id=2 zaten poz=1
  UPDATE sira_di SET poz=2 WHERE id=2;
COMMIT;

-- SIRA-4: aynı iki ifade, SET CONSTRAINTS ALL DEFERRED ile
BEGIN;
  SET CONSTRAINTS ALL DEFERRED;
  UPDATE sira_di SET poz=1 WHERE id=1;
  UPDATE sira_di SET poz=2 WHERE id=2;
COMMIT;
```
```
=== SIRA-3 ===
ERROR:  duplicate key value violates unique constraint "sira_di_poz_key"
DETAIL:  Key (poz)=(1) already exists.
ROLLBACK
     asama      | id | poz
----------------+----+-----
 SIRA-3 sonrasi |  1 |   2
 SIRA-3 sonrasi |  2 |   1              ← değişmedi

=== SIRA-4 ===
BEGIN / SET CONSTRAINTS / UPDATE 1 / UPDATE 1 / COMMIT
     asama      | id | poz
----------------+----+-----
 SIRA-4 sonrasi |  1 |   1
 SIRA-4 sonrasi |  2 |   2              ← takas OLDU
```

**Merdiven (`UNIQUE` / `PK` / `EXCLUDE` için):**

```
NOT DEFERRABLE               → her satırdan sonra    → tek ifadeli takas ÇÖKER
DEFERRABLE INITIALLY IMMEDIATE → her ifadeden sonra  → tek ifadeli takas GEÇER, iki ifadeli ÇÖKER
+ SET CONSTRAINTS ALL DEFERRED → COMMIT'te           → ikisi de GEÇER
```

**FK farklıdır:** `NOT DEFERRABLE` bir FK bile **ifade sonunda** kontrol edilir. Aynı `INSERT` içinde çocuğu ebeveynden önce yazmak geçer:

```sql
CREATE TABLE n (id int PRIMARY KEY, ust int REFERENCES n(id));   -- NOT DEFERRABLE
INSERT INTO n VALUES (2, 1), (1, NULL);   -- 2'nin ebeveyni 1, aynı ifadede sonra geliyor
SELECT count(*) FROM n;                   -- 2  (hata yok)
```

Aynı sıra iki **ayrı** `INSERT`'e bölünürse ilki hata verir; FK'yi işlem sonuna ertelemek için `DEFERRABLE` gerekir (aşağıdaki döngüsel FK örneği).

**Döngüsel FK — `DEFERRABLE`'ın ikinci kullanımı:** `calisan.departman_id → departman` ve `departman.yonetici_id → calisan` (`NOT NULL`). Hangisini önce yazarsan yaz, diğeri yoktur:

```
--- ertelemeden: hangisini once yazarsan yaz, patlar
ERROR:  insert or update on table "calisan" violates foreign key constraint "c_dep"
DETAIL:  Key (departman_id)=(10) is not present in table "departman".

--- ayni islemde ikisi birlikte: COMMIT-te dogrulanir, GECER
BEGIN / INSERT 0 1 / INSERT 0 1 / COMMIT
 calisan |  departman  | yonetici_id
---------+-------------+-------------
 Ali     | Muhendislik |           1

--- ertelemis olsan bile COMMIT-te tutarsizsa reddedilir
BEGIN;
  INSERT INTO calisan VALUES (2,'Veli',999);
COMMIT;
ERROR:  insert or update on table "calisan" violates foreign key constraint "c_dep"
DETAIL:  Key (departman_id)=(999) is not present in table "departman".
```

**Yorum:** Erteleme, kuralı **gevşetmez**; yalnızca kontrol **anını** öteler. `COMMIT`'te tutarlılık yine şarttır. Bu ayrım M13'te (transaction + izolasyon) tekrar karşına gelecek: constraint bir işlemin *içinde* geçici olarak ihlal edilebilir, ama işlem *sınırında* asla.

#### Örnek 7: Neden uygulama kontrolü yetmez — TOCTOU yarışı canlı

Modülün tezi. İki eşzamanlı oturum, tipik uygulama mantığını taklit ediyor: *"önce var mı bak, yoksa yaz."*

```sql
BEGIN;
  -- 1. ADIM (uygulamanın "var mı?" kontrolü)
  SELECT count(*) AS gordugu FROM :tbl WHERE email='ayni@ornek.com';
  -- 2. ADIM (kontrol ile eylem arasındaki pencere)
  SELECT pg_sleep(1);
  -- 3. ADIM (uygulama "yok" gördüğü için kör INSERT eder)
  INSERT INTO :tbl (email) VALUES ('ayni@ornek.com');
COMMIT;
```

İki tablo: `uye_kontrolsuz` (UNIQUE yok) ve `uye_korumali` (`email text UNIQUE`). İki psql oturumu **aynı anda** başlatıldı. `:tbl` bir psql değişkenidir; betik hazır: iki terminalde `psql -d sql_egitim -v tbl=test_m09.uye_kontrolsuz -f seed/oturum/m09_toctou.sql` (ikinci deneyde `uye_korumali`). Betikte bekleme 5 saniyedir, ikinci terminali bu sürede başlat.

**Çıktı — A) UNIQUE YOK:**
```
--- Oturum A ---              --- Oturum B ---
BEGIN                         BEGIN
 gordugu                       gordugu
---------                     ---------
       0                             0        ← İKİSİ DE "yok" gördü
INSERT 0 1                    INSERT 0 1
COMMIT                        COMMIT

UNIQUE yok -> satir sayisi = 2                ← ★ MÜKERRER KAYIT
```

**Çıktı — B) UNIQUE VAR:**
```
--- Oturum A ---              --- Oturum B ---
BEGIN                         BEGIN
 gordugu                       gordugu
---------                     ---------
       0                             0        ← ikisi de yine "yok" gördü
INSERT 0 1                    ERROR:  duplicate key value violates unique
COMMIT                                constraint "uye_korumali_email_key"
                              DETAIL:  Key (email)=(ayni@ornek.com) already exists.
                              ROLLBACK

UNIQUE var -> satir sayisi = 1                ← ★ TEK KAYIT
```

**Yorum:** Uygulama mantığı **iki koşumda da aynı** ve iki koşumda da doğru çalıştı — her iki oturum kontrolü yaptı, sonucu doğru okudu, kararını ona göre verdi. Fark yalnızca constraint'in varlığı. Bu, "kontrolü uygulamada yaparız" cümlesinin neden bir mühendislik hatası olduğunun kanıtıdır: kontrol ile eylem arasındaki pencere kapatılamaz — uygulama katmanı **atomik** olamaz, constraint olabilir.

Bunu uygulama tarafında düzeltmenin tek yolu ya kilit almak (`SELECT ... FOR UPDATE`, ama neyi kilitleyeceksin? satır henüz yok) ya da serializable izolasyon (M13/[M14](M14_kilitler_deadlock.md) konusu, ve maliyetli). `UNIQUE` bir satır DDL ile bedava çözer.

#### Örnek 8: `EXCLUDE` — `UNIQUE`'in yapamadığı iş

`CHECK` yalnız kendi satırını görür, `UNIQUE` yalnız eşitliğe bakar. "Aynı odada çakışan rezervasyon olmasın" kuralı ikisinin de dışındadır:

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA test_m09;
CREATE TABLE rezervasyon (
  id      int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  oda_id  int  NOT NULL,
  aralik  tsrange NOT NULL,
  EXCLUDE USING gist (oda_id WITH =, aralik WITH &&)
);
INSERT INTO rezervasyon (oda_id, aralik) VALUES (1, '[2026-08-01 10:00, 2026-08-01 12:00)');
INSERT INTO rezervasyon (oda_id, aralik) VALUES (1, '[2026-08-01 11:00, 2026-08-01 13:00)');  -- çakışıyor
INSERT INTO rezervasyon (oda_id, aralik) VALUES (1, '[2026-08-01 12:00, 2026-08-01 14:00)');  -- bitişik
INSERT INTO rezervasyon (oda_id, aralik) VALUES (2, '[2026-08-01 11:00, 2026-08-01 13:00)');  -- başka oda
```

**Çıktı:**
```
INSERT 0 1
--- ayni odada CAKISAN aralik:
ERROR:  conflicting key value violates exclusion constraint "rezervasyon_oda_id_aralik_excl"
DETAIL:  Key (oda_id, aralik)=(1, ["2026-08-01 11:00:00","2026-08-01 13:00:00")) conflicts with
         existing key (oda_id, aralik)=(1, ["2026-08-01 10:00:00","2026-08-01 12:00:00")).
--- ayni odada BITISIK (cakismayan) aralik: gecer
INSERT 0 1
--- BASKA odada ayni aralik: gecer
INSERT 0 1

 id | oda_id |                    aralik
----+--------+-----------------------------------------------
  1 |      1 | ["2026-08-01 10:00:00","2026-08-01 12:00:00")
  3 |      1 | ["2026-08-01 12:00:00","2026-08-01 14:00:00")
  4 |      2 | ["2026-08-01 11:00:00","2026-08-01 13:00:00")
```

**Yorum:** `[10:00,12:00)` ve `[12:00,14:00)` bitişik ama çakışmıyor — yarı-açık aralık (`[)`) sınır problemini kökten çözer. `EXCLUDE`'un genel formu şudur: *"iki satırın (a₁ OP₁ a₂) ∧ (b₁ OP₂ b₂) koşulunu aynı anda sağlaması yasak."* `UNIQUE`, `OP` = `=` olan özel halidir. Bu kuralı `EXCLUDE` olmadan yazmak trigger + kilit gerektirir ve Örnek 7'deki yarış koşuluna açıktır.

#### Örnek 9: `UNIQUE` constraint mi, unique index mi?

"Yalnızca aktif satırlar tekil olsun" — yaygın bir gereksinim (soft delete). `UNIQUE` constraint bunu **yapamaz**:

```sql
ALTER TABLE hesap ADD CONSTRAINT uq_aktif UNIQUE (email) WHERE (NOT silindi);
```
```
ERROR:  syntax error at or near "WHERE"
LINE 1: ...ABLE hesap ADD CONSTRAINT uq_aktif UNIQUE (email) WHERE (NOT...
                                                             ^
```

Çözüm constraint değil **kısmi (partial) unique index**:

```sql
CREATE UNIQUE INDEX uq_aktif ON hesap (email) WHERE NOT silindi;
INSERT INTO hesap (email) VALUES ('a@x.com');
INSERT INTO hesap (email) VALUES ('a@x.com');            -- ikisi de aktif
UPDATE hesap SET silindi=true WHERE email='a@x.com';
INSERT INTO hesap (email) VALUES ('a@x.com');            -- eski "silinmiş"
```
```
CREATE INDEX
INSERT 0 1
--- ayni email ikinci kez (ikisi de aktif): reddedilir
ERROR:  duplicate key value violates unique constraint "uq_aktif"
DETAIL:  Key (email)=(a@x.com) already exists.
--- ilkini "sil", sonra ayni email yeniden: gecer
UPDATE 1
INSERT 0 1
 id |  email  | silindi
----+---------+---------
  1 | a@x.com | t
  3 | a@x.com | f
```

**Denetim tuzağı:** kısmi index `pg_constraint`'te **görünmez**.

```
 unique_constraint_sayisi | unique_index_sayisi
--------------------------+---------------------
                        0 |                   2
```

**Yorum:** PG'de her `UNIQUE` constraint arkasında bir unique index vardır, ama her unique index bir constraint değildir. Constraint olanlar FK hedefi olabilir ve `pg_constraint`'te görünür; kısmi/ifadeli index'ler daha esnektir ama katalog denetimlerinden kaçar. Şema denetim scriptin `pg_constraint`'e bakıyorsa `pg_index`'e de bakmak zorundadır (§10.1).

Çoklu sütunlu `UNIQUE`'te NULL semantiği aynı şekilde devam eder:

```
INSERT INTO sepet VALUES (1,10,2);      -- ok
INSERT INTO sepet VALUES (1,10,5);      -- ERROR: duplicate key ... (m_id, urun_id)=(1, 10)
INSERT INTO sepet VALUES (1,NULL,5);    -- ok
INSERT INTO sepet VALUES (1,NULL,7);    -- ok  ← NULL içeren iki satır yan yana
cok sutunlu UNIQUE-ta NULL iceren iki satir da yazildi: 2
```

#### Örnek 10: Aynı satır iki constraint'i ihlal ederse

```sql
-- durum='askida' hem durum CHECK'ini hem indirim CHECK'ini ihlal ediyor
INSERT INTO kayit (ogr_id, kurs_id, durum, indirim) VALUES (2,2,'askida',5.0);
```
```
ERROR:  new row for relation "kayit" violates check constraint "kayit_durum_check"
DETAIL:  Failing row contains (11, 2, 2, askida, 5.000, null).
```

**Yorum:** Yalnızca **bir** constraint adı raporlanır. Bu operasyonel bir sonuç doğurur: toplu veri yükleme sırasında hataları tek tek ayıklamak "düzelt–tekrar dene" döngüsü gerektirir; bir seferde tüm ihlalleri göremezsin. Toplu yüklemede doğru yaklaşım verileri **önce sorgu ile denetlemektir** (§10.2), constraint hatalarını rehber olarak kullanmak değil.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

`egitim` şemasının bütünlük iskeletini oku. Bu sorgu tablo tanımlarını değil **yüklemleri** listeler:

```bash
psql -d sql_egitim -c "
SELECT c.conrelid::regclass AS tablo,
       CASE c.contype WHEN 'p' THEN 'PK' WHEN 'u' THEN 'UNIQUE'
                      WHEN 'f' THEN 'FK' WHEN 'c' THEN 'CHECK' END AS tip,
       pg_get_constraintdef(c.oid) AS kural
FROM pg_constraint c
WHERE c.connamespace='egitim'::regnamespace
ORDER BY c.conrelid::regclass::text, c.contype;"
```

**Gözlemle:** 11 `CHECK`, 11 `FK`, 8 `PK`, 3 `UNIQUE`. Her `FK`'nın action'ına bak ve §5 Örnek 4'ün karar matrisiyle karşılaştır: `siparis_kalemleri → siparisler` neden `CASCADE`, `odemeler → siparisler` neden action'sız? Cevabı iş anlamından türet.

#### SV2 — Modifiye Et & Hipotez Kur

**Hipotez kur, sonra koştur.** Aşağıdaki üç `INSERT`'ten hangileri geçer? Yazmadan tahmin et:

```sql
CREATE SCHEMA sv2; SET search_path=sv2;
CREATE TABLE t (
  id int PRIMARY KEY,
  a  int CHECK (a > 0),
  b  int NOT NULL CHECK (b > 0),
  c  int UNIQUE
);
INSERT INTO t VALUES (1, NULL, 5, NULL);     -- (1)
INSERT INTO t VALUES (2, NULL, 5, NULL);     -- (2)
INSERT INTO t VALUES (3, 5, NULL, 1);        -- (3)
```

Sonra koştur ve karşılaştır. Beklentin (1) ve (2) için "reddedilir" ise Örnek 1 ve 2'yi tekrar oku. Ardından tabloyu `a int NOT NULL CHECK (a > 0)` olacak şekilde düzelt ve aynı `INSERT`'leri tekrar dene.

**İkinci deney:** `c` sütununu `UNIQUE NULLS NOT DISTINCT` yap, (1) ve (2)'yi tekrar koştur. Hangisi değişti?

Temizlik: `DROP SCHEMA sv2 CASCADE;`

#### SV3 — Sıfırdan Yaz

`egitim` şemasında `siparisler.toplam_tutar` bilinçli bir denormalizasyondur ([M08](M08_normalizasyon.md) §5). Şu anda tutarlılığı **hiçbir şey garanti etmiyor** — uygulama koduna güveniliyor.

**Gereksinim:** İzole bir `sv3` şemasında `siparisler` + `siparis_kalemleri`'nin küçük bir kopyasını kur ve `toplam_tutar`'ın kalemlerle tutarsız olmasını **yapısal olarak imkânsız** kıl. En az iki farklı çözüm üret:

1. `GENERATED ALWAYS AS ... STORED` ile — neden bu **çalışmaz**? (İpucu: generated ifade başka tabloya bakabilir mi? Dene ve hata mesajını kaydet.)
2. Kalem düzeyinde `GENERATED` (`ara_toplam`) + sipariş düzeyinde tutarlılığı sorgu ile denetleyen bir `CHECK`'in neden yazılamayacağını göster.
3. Çalışan çözümü kur: kalem satırında `ara_toplam GENERATED`, sipariş toplamını ise `VIEW` ile türet — `toplam_tutar` sütununu tamamen kaldır.

**Doğrulama ölçütü:** Kurduğun yapıda tutarsız bir duruma **hiçbir `INSERT`/`UPDATE` dizisiyle** ulaşılamadığını en az üç denemeyle göster. Her denemenin gerçek hata mesajını kaydet.

#### SV4 — Üretim Senaryosu (ZORUNLU)

Bu modülün geçme koşulu. §11'deki mini projeyi **kendin tasarla** (§11'i okumadan başla), sonra karşılaştır.

**Gereksinim:** Bir kurs kayıt sistemi şeması. Aşağıdaki invaryantların **hepsi** veritabanı düzeyinde ihlal edilemez olmalı:

1. Öğrenci e-postası biçimsel olarak geçerli ve tekil
2. Öğrenci adı boş/yalnızca boşluk olamaz
3. Kurs kodu `ABC123` biçiminde ve tekil
4. Kontenjan 1–500 arası
5. Ücret negatif olamaz (ve NULL olamaz)
6. Kayıt yalnızca var olan öğrenci ve var olan kursa yapılabilir
7. Bir öğrenci aynı kursa **yalnızca bir kez aktif** kayıtlı olabilir — ama iptal edip yeniden kaydolabilir
8. `durum='iptal'` ise `iptal_ts` dolu, değilse boş olmalı (çift yönlü)
9. İndirim oranı `[0, 1)` aralığında
10. Aynı salonda çakışan oturum olamaz
11. Kayıtlı bir kurs silinemez; öğrenci silinirse kayıtları da gitmeli

**Teslim:**
- DDL (tüm constraint'ler + FK index'leri)
- Her invaryant için **bir ihlal denemesi** ve gerçek hata çıktısı (11 invaryant → en az 11 hata)
- En az 4 **geçerli** işlem çıktısı (kural doğru şeyleri engellemediğini kanıtla)
- Her FK action seçiminin bir cümlelik gerekçesi

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — `CHECK` yazıp `NOT NULL` yazmamak

```sql
tutar numeric CHECK (tutar > 0)          -- ✗ "pozitif YA DA yok"
tutar numeric NOT NULL CHECK (tutar > 0) -- ✓ "pozitif"
```
**Kanıt:** §5 Örnek 1 — `NULL` geçti, tablo "tutarı olmayan ödeme" içeriyor. Üç motorda aynı.
**Sistematik çözüm:** `CREATE DOMAIN pozitif_tutar AS numeric NOT NULL CHECK (VALUE > 0)` — kuralı bir kez doğru yaz, her yerde kullan.

#### T2 — PostgreSQL'de FK sütununa index koymamak

**Kanıt:** §9.1 — parent `DELETE`'i ~35-41 ms → ~0.1-0.3 ms (iki büyüklük mertebesi, 4 ölçüm). Plan ağacında **görünmez**; yalnız `Trigger for constraint` satırında.
**Neden yapılır:** MySQL'den gelen alışkanlık — MySQL otomatik yaratır (§4.4a), PG yaratmaz.
**Denetim:** §10.1'deki sorgu. `egitim` şemasında **9 index'siz FK** var.

#### T3 — `NOT IN`'in bütünlükteki karşılığı: `ON DELETE SET DEFAULT` mayını

```sql
m_id int DEFAULT 4242 REFERENCES musteri(id) ON DELETE SET DEFAULT   -- ✗ 4242 diye müşteri yok
```
**Kanıt:** §5 Örnek 4 — parent silme işlemi tamamen bloke oldu, hata `SET DEFAULT`'u değil FK'yı işaret etti. `DEFAULT` değeri **gerçek bir parent satır** olmalı.

#### T4 — MySQL'de `ON DELETE SET DEFAULT` yazıp çalıştığını sanmak [MySQL]

**Kanıt:** §4.4b — DDL kabul edildi, şemada göründü, çalışma anında `ERROR 1451` ile `NO ACTION` gibi davrandı. [M08](M08_normalizasyon.md)'in "MySQL 8.0.16 öncesi `CHECK`'i sessizce yoksayar" tuzağıyla aynı sınıf: **sözdizimi kabulü ≠ semantik uygulaması.**

#### T5 — SQLite'ta `TEXT PRIMARY KEY`'e güvenmek [SQLite]

**Kanıt:** §4.3a — iki satır, sıfır dolu anahtar. `INTEGER` olmayan her PK'ya `NOT NULL` yaz.

#### T6 — SQLite'ta FK'nın açık olduğunu varsaymak [SQLite]

**Kanıt:** [M08](M08_normalizasyon.md) + §8.2. `PRAGMA foreign_keys` her **bağlantıda** yeniden ayarlanır; varsayılan kapalı. Projede `scripts/sq` açıyor, ama üretim uygulamanın her bağlantısında açması gerekir.

#### T7 — Açıkça `NULL` göndermenin `DEFAULT`'u tetiklediğini sanmak

```sql
INSERT INTO d_test (durum) VALUES (NULL);   -- ✗ DEFAULT devreye GİRMEZ, NOT NULL ihlali
INSERT INTO d_test DEFAULT VALUES;          -- ✓ DEFAULT uygulanır
```
**Kanıt:** §5 Örnek 3. ORM'ler boş formu `NULL` olarak gönderir; `NOT NULL DEFAULT` sütunlarda hata üretir.

#### T8 — Kirli tabloya doğrudan constraint eklemek (üretimde kesinti)

```sql
ALTER TABLE perf_siparis ADD CONSTRAINT ck_tutar CHECK (tutar >= 0);
-- ERROR: check constraint "ck_tutar" of relation "perf_siparis" is violated by some row
```
Başarısız olsa bile tabloyu `ACCESS EXCLUSIVE` kilitler ve tam tarar. Doğrusu: tespit → temizle → `NOT VALID` → `VALIDATE` (§9.2, §10.2).

#### T9 — Kısmi unique index'i şema denetiminde kaçırmak

**Kanıt:** §5 Örnek 9 — `pg_constraint`'te 0, `pg_index`'te 2. Denetim scripti ikisine de bakmalı.

#### T10 — Bir `INSERT` hatasının tüm ihlalleri gösterdiğini sanmak

**Kanıt:** §5 Örnek 10 — iki ihlal, tek hata adı. Toplu yüklemede önce sorgu ile denetle.

#### T11 — `RESTRICT` ile `NO ACTION`'ı eşdeğer sanmak

**Kanıt:** §5 Örnek 5 — `DEFERRED` ile `NO ACTION` geçti, `RESTRICT` geçmedi. "Önce parent'ı sil, sonra çocukları temizle" akışın varsa `RESTRICT` seni bloke eder.

#### T12 — Ertelemenin kuralı gevşettiğini sanmak

**Kanıt:** §5 Örnek 6 — `DEFERRED` işlemde tutarsızlığa izin verdi ama `COMMIT`'te reddetti. Erteleme **anı** değiştirir, **kuralı** değiştirmez.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 Constraint bir savunma katmanıdır (defense in depth)

[M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da SQL injection'ı ayrıntılı göreceksin. Buradaki bağlantı şudur: injection'ın **hedefi** çoğu zaman veriyi bozmaktır (yetki yükseltme satırı eklemek, bakiye değiştirmek, sahibi değiştirmek). Parametreli sorgu ilk savunma hattıdır; constraint **ikinci** hattır ve ilk hat düştüğünde ayakta kalır.

```sql
rol text NOT NULL CHECK (rol IN ('musteri','admin','satici'))
```

Bu satır, uygulamadaki rol atama mantığı hangi yoldan atlatılırsa atlatılsın, `rol='superadmin'` yazılmasını **imkânsız** kılar. `egitim.kullanicilar` tam olarak bunu yapıyor:

```
kullanicilar_rol_check | CHECK (rol = ANY (ARRAY['musteri','admin','satici']))
```

Aynı mantık `odemeler_tutar_check | CHECK (tutar > 0)` için de geçerli: negatif tutarlı bir ödeme ("iade" simülasyonuyla bakiye şişirme) veri katmanında reddedilir.

#### 8.2 Bütünlük kontrolleri atlatılabilir — kim, nasıl, ve nasıl tespit edilir

**[PostgreSQL] `session_replication_role`.** FK ve trigger kontrollerini oturum boyunca devre dışı bırakır. Doğrulandı:

```sql
CREATE TABLE s_ana (id int PRIMARY KEY);
CREATE TABLE s_alt (id int PRIMARY KEY, a_id int REFERENCES s_ana(id));
INSERT INTO s_ana VALUES (1);

INSERT INTO s_alt VALUES (1, 999);              -- normal
SET session_replication_role = replica;
INSERT INTO s_alt VALUES (1, 999);              -- kontrol kapalı
SET session_replication_role = origin;
```
```
--- normalde:
ERROR:  insert or update on table "s_alt" violates foreign key constraint "s_alt_a_id_fkey"
DETAIL:  Key (a_id)=(999) is not present in table "s_ana".
--- session_replication_role = replica ile:
INSERT 0 1                                      ← ★ öksüz satır yazıldı
oksuz satir kaldi mi: 1
```

**Ve en tehlikeli kısmı:** FK geri açıldığında mevcut öksüz satır **kendiliğinden doğrulanmaz**. Yeni yazımlar reddedilir, eski kirlilik sessizce kalır:

```
--- FK geri aciliyor: mevcut oksuz satir KENDILIGINDEN dogrulanmaz
INSERT INTO s_alt VALUES (2, 999);
ERROR:  insert or update on table "s_alt" violates foreign key constraint "s_alt_a_id_fkey"
```

Bu ayarı kullanmak yetki gerektirir (bu koşumda kullanıcı superuser'dı: `usesuper = t`) — yani tehdit modeli "yetkili ama dikkatsiz/kötü niyetli operatör" veya "ele geçirilmiş yönetici hesabı"dır. **Adli tespit** iki yolla yapılır:

```sql
-- (a) elle: LEFT JOIN ile öksüz avı
SELECT c.id, c.a_id FROM s_alt c LEFT JOIN s_ana p ON p.id=c.a_id
 WHERE c.a_id IS NOT NULL AND p.id IS NULL;
```
```
 id | a_id
----+------
  1 |  999
```
```sql
-- (b) motora sordur: NOT VALID + VALIDATE (kirli satır varsa VALIDATE patlar)
ALTER TABLE s_alt DROP CONSTRAINT s_alt_a_id_fkey;
ALTER TABLE s_alt ADD CONSTRAINT s_alt_a_id_fkey FOREIGN KEY (a_id) REFERENCES s_ana(id) NOT VALID;
ALTER TABLE s_alt VALIDATE CONSTRAINT s_alt_a_id_fkey;
```
```
ERROR:  insert or update on table "s_alt" violates foreign key constraint "s_alt_a_id_fkey"
DETAIL:  Key (a_id)=(999) is not present in table "s_ana".
```

**[MySQL] `foreign_key_checks=0`.** Aynı açık, daha kolay erişilebilir (oturum değişkeni):

```sql
SET foreign_key_checks=0;
INSERT INTO alt_t VALUES (9,424242);
SET foreign_key_checks=1;
SELECT * FROM alt_t;
```
```
id   a_id
9    424242            ← öksüz satır yazıldı ve KALDI

-- FK yeniden açıkken öksüz sayımı:
oksuz
1                       ← MySQL de geriye dönük doğrulama YAPMAZ
```

**[SQLite] `PRAGMA foreign_keys=OFF`** — üstelik bu **varsayılan**. Karşılığında en iyi adli aracı sunuyor:

```sql
PRAGMA foreign_keys=OFF;
INSERT INTO alt_i VALUES (5, 424242);
PRAGMA foreign_key_check;
```
```
1
alt_i|5|ana|0            ← tablo | rowid | hedef tablo | FK sırası
```

**Operasyonel kural:** Toplu veri taşıma (migration, restore, ETL) sırasında FK kapatmak meşru bir tekniktir — hız için gereklidir. Ama **kapatan, açtıktan sonra doğrulamakla yükümlüdür**: PG'de `VALIDATE CONSTRAINT`, SQLite'ta `PRAGMA foreign_key_check`, MySQL'de elle `LEFT JOIN` denetimi. Hiçbir motor bunu senin için yapmaz. Bir restore scriptinin sonunda doğrulama adımı yoksa, o script sessiz veri bozulması üretebilir.

#### 8.3 Constraint'i kim düşürebilir?

```
 relname |  sahip
---------+----------
 s_alt   | postgres
```

Constraint kaldırmak (`ALTER TABLE ... DROP CONSTRAINT`) tablo **sahibi** (veya superuser) yetkisi ister — `INSERT`/`UPDATE` yetkisi yeterli değildir. Bu, en az yetki ilkesinin (least privilege) somut bir uygulamasıdır: uygulama kullanıcısı tabloya yazabilmeli ama **şemasını değiştirememeli**. Uygulama DB kullanıcısı tabloların sahibi ise, ele geçirilmiş bir uygulama tüm invaryantları tek `ALTER TABLE` ile silebilir. Ayrım [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da rol/yetki modeliyle tamamlanacak.

---

### 9. PERFORMANS BOYUTU

Tüm ölçümler `SET jit = off` ile alındı ([M04a](M04a_join_mekanigi.md) §7 kuralı). Tezgah: `test_perf`'ten türetilmiş 200 000 parent + 1 000 000 child.

#### 9.1 Index'siz FK — plan ağacında görünmeyen maliyet

`perf_siparis (musteri_id)` → `perf_musteri (id)`, `ON DELETE CASCADE`. Child FK sütununda index **yok**:

```sql
EXPLAIN (ANALYZE, BUFFERS) DELETE FROM perf_musteri WHERE id = 12345;
```

**Gerçek Plan — INDEX YOK:**
```
 Delete on perf_musteri  (cost=0.42..8.44 rows=0 width=0) (actual time=0.050..0.050 rows=0 loops=1)
   Buffers: shared hit=8 read=1
   ->  Index Scan using perf_musteri_pkey on perf_musteri  (cost=0.42..8.44 rows=1 width=6) (actual time=0.024..0.025 rows=1 loops=1)
         Index Cond: (id = 12345)
         Buffers: shared hit=3 read=1
 Planning Time: 0.096 ms
 Trigger for constraint fk_m: time=40.745 calls=1          ← ★ MALİYETİN TAMAMI BURADA
 Execution Time: 40.864 ms
```

**Gerçek Plan — INDEX VAR** (`CREATE INDEX ON perf_siparis (musteri_id)`):
```
 Delete on perf_musteri  (cost=0.42..8.44 rows=0 width=0) (actual time=0.038..0.038 rows=0 loops=1)
   Buffers: shared hit=6
   ->  Index Scan using perf_musteri_pkey on perf_musteri  (cost=0.42..8.44 rows=1 width=6) (actual time=0.024..0.025 rows=1 loops=1)
         Index Cond: (id = 12345)
         Buffers: shared hit=4
 Planning Time: 0.053 ms
 Trigger for constraint fk_m: time=0.172 calls=1
 Execution Time: 0.225 ms
```

**İki bağımsız parent satırı × iki bağımsız koşum (ikinci koşum tezgah sıfırdan kurularak alındı):**

| Silinen parent | Index yok | Index var |
|---|---|---|
| `id=12345` — koşum 1 | 40.745 ms | 0.172 ms |
| `id=54321` — koşum 1 | 36.790 ms | 0.065 ms |
| `id=12345` — koşum 2 | 36.962 ms | 0.278 ms |
| `id=54321` — koşum 2 | 34.740 ms | 0.134 ms |

**Oran hakkında dürüst ifade:** index'siz ölçümler dar bir bantta (34.7–40.7 ms, ±%8) ama index'li ölçümler bantsız (0.065–0.278 ms, 4×'lik saçılma) — çünkü sub-milisaniye bir işlemde ölçüm gürültüsü etkinin kendisiyle aynı büyüklükte. Bu yüzden **tek bir çarpan vermiyorum**: dört ölçüm çiftinin oranı 133×–566× arasında değişiyor. Söylenebilecek olan şudur: *index'siz FK kontrolü index'liye göre **iki büyüklük mertebesi** pahalıdır ve bu dört ölçümde de istikrarlı.* "240× hızlandı" demek, gürültüden dar bir iddiadır.

**Plan Yorumu — bu ölçümün asıl dersi:**

1. **Plan ağacı iki koşumda birebir aynı**: `Index Scan using perf_musteri_pkey`, `actual time=0.024..0.025`. Ana sorgu değişmedi.
2. Fark **yalnızca** `Trigger for constraint fk_m` satırında: 40.745 → 0.172 ms. Toplam sürenin %99.7'si burada.
3. **Sonuç:** FK maliyeti plan ağacında **hiç görünmez**. `EXPLAIN ANALYZE` çıktısında `Trigger for constraint` satırını okumayan biri, "plan mükemmel, Index Scan kullanıyor" der ve 40 ms'lik gerçeği kaçırır. Bu satır, RI (referential integrity) trigger'ının child tabloda yaptığı aramanın süresidir.
4. `calls=1` — tek parent silindi, tek çağrı. 10 000 satırlık bir `DELETE`'te bu `calls=10000` olur ve maliyet doğrusal büyür.

**Yapısal not (proje kuralı):** `test_perf` tamamen shared buffer'da (`read=0`/`read=1`), yani bu süreler diske dokunmayan bir üst sınırdır — gerçek diskte fark **daha büyük** olur, daha küçük olmaz. Kanıtın asıl yapısal ayağı `Trigger` satırının varlığı ve sürenin oradan gelmesidir; iki ayrı parent satırında tekrarlandı.

#### 9.2 `NOT VALID` — kesintisiz constraint ekleme ölçümü

1 000 000 satırlık tabloda 3 satır bozuk (`tutar = -1`):

```
=== 2) Naif deneme: dogrudan CHECK ekle -> tum tablo taranir, PATLAR ===
ALTER TABLE perf_siparis ADD CONSTRAINT ck_tutar CHECK (tutar >= 0);
ERROR:  check constraint "ck_tutar" of relation "perf_siparis" is violated by some row
Time: 73.502 ms

=== 4) NOT VALID: yeni yazimlari HEMEN korur, eski satirlari taramaz ===
ALTER TABLE perf_siparis ADD CONSTRAINT ck_tutar CHECK (tutar >= 0) NOT VALID;
ALTER TABLE
Time: 2.722 ms                                    ← ★ tarama YOK
 conname  | convalidated
----------+--------------
 ck_tutar | f

--- NOT VALID olmasina ragmen YENI satir reddedilir:
INSERT INTO perf_siparis (id, musteri_id, tutar) VALUES (99999999, 12345, -5);
ERROR:  new row for relation "perf_siparis" violates check constraint "ck_tutar"
Time: 0.492 ms

--- ama ESKI kirli satirlar hala orada:
 hala_kirli
------------
          3

=== 5) Kirliyi temizle, sonra VALIDATE ===
UPDATE perf_siparis SET tutar = 0 WHERE tutar < 0;    -- UPDATE 3, 71.754 ms
ALTER TABLE perf_siparis VALIDATE CONSTRAINT ck_tutar;
ALTER TABLE
Time: 73.105 ms                                   ← tam tarama, ama hafif kilitle
 conname  | convalidated
----------+--------------
 ck_tutar | t
```

| Adım | Koşum 1 | Koşum 2 (denetim) | Tarama | Kilit |
|---|---|---|---|---|
| `ADD CONSTRAINT` (naif) | 73.5 ms (+ hata) | 50.3 ms (+ hata) | tam tablo | `ACCESS EXCLUSIVE` |
| `ADD CONSTRAINT ... NOT VALID` | **2.7 ms** | **0.75 ms** | yok | `ACCESS EXCLUSIVE` (kısa) |
| `VALIDATE CONSTRAINT` | 73.1 ms | 51.7 ms | tam tablo | `SHARE UPDATE EXCLUSIVE` |

Mutlak süreler koşumlar arasında %30 oynuyor, ama **yapısal ilişki iki koşumda da aynı**: `NOT VALID` tablo boyutundan bağımsız (tarama yok, milisaniye altı–birkaç ms), `VALIDATE` tam tarama (`ADD CONSTRAINT`'in naif hâliyle aynı mertebede). Burada asıl iddia süre değil, **tarama yapılıp yapılmaması** ve bir sonraki bölümdeki kilit tipidir.

#### 9.3 Kilit seviyesi — asıl kazanç burada

Süre farkı 1 M satırda 70 ms; 500 M satırda dakikalar olur. Ama üretimdeki gerçek kazanç **kilit tipidir**:

```sql
ALTER TABLE perf_siparis DROP CONSTRAINT IF EXISTS ck_tutar;   -- §9.2'nin bıraktığı kısıtı kaldır
UPDATE perf_siparis SET tutar = 0 WHERE tutar < 0;             -- §9.2 adım 5'teki temizlik (yapmadıysan)
BEGIN;
  ALTER TABLE perf_siparis ADD CONSTRAINT ck_tutar CHECK (tutar >= 0) NOT VALID;
  SELECT mode, granted FROM pg_locks WHERE relation='test_m09.perf_siparis'::regclass AND pid=pg_backend_pid();
COMMIT;   -- kısıt NOT VALID olarak kalsın; sıradaki blok onu doğrulayacak
```
```
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
```
```sql
BEGIN;
  ALTER TABLE perf_siparis VALIDATE CONSTRAINT ck_tutar;
  SELECT mode, granted FROM pg_locks WHERE relation='test_m09.perf_siparis'::regclass AND pid=pg_backend_pid();
ROLLBACK;
```
```
           mode           | granted
--------------------------+---------
 ShareUpdateExclusiveLock | t
```

**Kilit iddiasının davranışsal kanıtı:** `VALIDATE` süren bir işlem içinde tutulurken ikinci bir oturumdan okuma ve yazma denendi:

```
 es_zamanli_select
-------------------
           1000000                ← SELECT engellenmedi
INSERT 0 1                        ← INSERT de engellenmedi
```

**Yorum:** `ACCESS EXCLUSIVE` her şeyi bloke eder — `SELECT` dahil. Uzun bir tam tarama boyunca bu kilidi tutmak, üretimde kesinti demektir. `SHARE UPDATE EXCLUSIVE` okumayı ve yazmayı **engellemez** (yalnız diğer şema değişikliklerini engeller). `NOT VALID`/`VALIDATE` ayrımının değeri budur: pahalı işi hafif kilitle yapmak. `ADD ... NOT VALID` da `ACCESS EXCLUSIVE` alır ama **2.7 ms** tutar — tablo boyutundan bağımsız, çünkü tarama yok.

#### 9.4 Constraint'in yazma maliyeti — hangisi pahalı?

200 000 satır, aynı `INSERT ... SELECT`, beş farklı constraint kombinasyonu, **dört koşum** (3. ve 4. koşum tezgah sıfırdan kurularak):

| Tablo | Constraint | Koşum 1 | Koşum 2 | Koşum 3 | Koşum 4 | Bant |
|---|---|---|---|---|---|---|
| `y0` | yok | 158.9 | 151.0 | 82.0 | 205.0 | 82–205 ms |
| `y1` | `NOT NULL` + `CHECK` | 165.7 | 158.3 | 93.0 | 80.3 | 80–166 ms |
| `y2` | `PRIMARY KEY` | 360.1 | 923.1 | 220.5 | 221.2 | 220–923 ms |
| `y3` | `FOREIGN KEY` | 1304.0 | 1464.4 | 803.9 | 997.8 | 804–1464 ms |
| `y4` | hepsi | 1651.2 | 1956.3 | 1245.3 | 1296.3 | 1245–1956 ms |

**Yorum — dört koşum, iki koşumun izin vermediği kadar dürüst:**

1. **`CHECK` ve `NOT NULL` ölçüm gürültüsünün içinde kalıyor.** İlk iki koşum y1/y0 = 1.04 ve 1.05 vermişti; koşum 4'te y1 (80.3 ms) constraint'siz y0'dan (205.0 ms) **daha hızlı** çıktı. Yani `y0` sütununun kendi saçılması (82–205 ms) constraint'in etkisinden **büyük**. Doğru ifade: *`CHECK` ve `NOT NULL`'ın yazma maliyeti bu tezgahta ölçülemiyor — gürültü seviyesinin altında.* Bu, "%5 maliyet" demekten daha güçlü bir sonuçtur. **"CHECK yavaşlatır" endişesi ölçümle karşılanmıyor** — [M05](M05_aggregate_group_by.md)'in "HAVING yavaştır", [M07](M07_cte.md)'nin "CTE optimizer fence'tir" folklorlarıyla aynı sınıf.
2. **`FOREIGN KEY` her dört koşumda baskın.** y3/y0 oranı 8.2 / 9.7 / 9.8 / 4.9 — çarpan kararsız (4.9–9.8×), ama sıralama **dört koşumda da aynı**: y3 > y2 > y1 ≈ y0. Yapısal sonuç sağlam, çarpan değil. Nedeni: her satır için parent tablosunda arama + parent satırında `KEY SHARE` kilidi.
3. **`PRIMARY KEY` en kararsız sütun:** 360 / 923 / 220 / 221 ms. **Tek bir sayı verilmiyor**; söylenebilecek olan "ölçülebilir, FK'dan küçük" (bant 220–923 ms). Index sayfa bölünmelerine ve tablo durumuna duyarlı; [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)'da açıklanacak.
4. **Metodolojik ders (bu modülün kendi denetiminden çıktı):** Bir ölçümü çarpan olarak raporlamadan önce, **payın ve paydanın kendi saçılmasını** ölçmek gerekir. İki koşum "%5" gibi görünen bir etki üretebilir; dört koşum o etkinin gürültü olduğunu gösterir. Proje kuralının (`M05 work_mem` dersi) genişletilmiş hali: kararsız ölçümü tek sayıya indirmek uydurmadır — **ve iki koşum kararlılığı kanıtlamaz.**
5. **Karar:** Constraint'i performans gerekçesiyle kaldırmak neredeyse her zaman yanlış bir takastır. `CHECK`/`NOT NULL` pratikte bedavadır. FK ölçülebilir maliyetlidir ama aldığın şey "öksüz satır imkânsızdır" garantisidir — o garanti kaybolduğunda §2'deki 340 öksüz satır senaryosunu yaşarsın. Toplu yüklemede doğru teknik FK'yı **kaldırmak** değil, yükleme boyunca devre dışı bırakıp **sonra `VALIDATE` etmektir** (§8.2).

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Şema bütünlük denetimi — devraldığın veritabanına ilk bakış

Yeni bir veritabanı devraldığında ilk yapılacak dört sorgu. `egitim` + `test_perf` üzerinde gerçek çıktılarla:

```sql
-- DENETİM 1: PK'sı olmayan tablolar
SELECT n.nspname AS sema, c.relname AS tablo
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE c.relkind='r' AND n.nspname IN ('egitim','test_perf')
  AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid=c.oid AND k.contype='p')
ORDER BY 1,2;
```
```
   sema    |  tablo
-----------+---------
 test_perf | siparis
(1 row)
```
PK'sız tablo = satırın kimliği yok = mükerrer satır, tek satır güncelleyememe, logical replication çalışmaz. (`test_perf.siparis` bilinçli olarak çıplaktır — o bir performans tezgahı, üretim tablosu değil.)

```sql
-- DENETİM 2: index'i olmayan FK sütunları (§9.1'in sessiz bombası)
SELECT n.nspname AS sema, c.relname AS tablo, k.conname AS fk, pg_get_constraintdef(k.oid) AS tanim
FROM pg_constraint k
JOIN pg_class c ON c.oid=k.conrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE k.contype='f' AND n.nspname IN ('egitim','test_perf')
  AND NOT EXISTS (
    SELECT 1 FROM pg_index i
    WHERE i.indrelid=k.conrelid AND (k.conkey::int[])[1] = (i.indkey::int2[])[0]::int)
ORDER BY 1,2,3;
```
```
  sema  |       tablo       |               fk               |                       tanim
--------+-------------------+--------------------------------+--------------------------------------------------------
 egitim | adresler          | adresler_kullanici_id_fkey     | FOREIGN KEY (kullanici_id) REFERENCES kullanicilar(id) ON DELETE CASCADE
 egitim | kategoriler       | kategoriler_ust_id_fkey        | FOREIGN KEY (ust_id) REFERENCES kategoriler(id) ON DELETE SET NULL
 egitim | odemeler          | odemeler_siparis_id_fkey       | FOREIGN KEY (siparis_id) REFERENCES siparisler(id)
 egitim | siparis_kalemleri | siparis_kalemleri_urun_id_fkey | FOREIGN KEY (urun_id) REFERENCES urunler(id)
 egitim | siparisler        | siparisler_adres_id_fkey       | FOREIGN KEY (adres_id) REFERENCES adresler(id) ON DELETE SET NULL
 egitim | siparisler        | siparisler_kullanici_id_fkey   | FOREIGN KEY (kullanici_id) REFERENCES kullanicilar(id)
 egitim | urunler           | urunler_kategori_id_fkey       | FOREIGN KEY (kategori_id) REFERENCES kategoriler(id) ON DELETE SET NULL
 egitim | urunler           | urunler_satici_id_fkey         | FOREIGN KEY (satici_id) REFERENCES kullanicilar(id) ON DELETE SET NULL
 egitim | yorumlar          | yorumlar_kullanici_id_fkey     | FOREIGN KEY (kullanici_id) REFERENCES kullanicilar(id) ON DELETE CASCADE
(9 rows)
```

**Bu bizim kendi seed şemamız** ve 9 FK'sı index'siz. 10 satırlık bir öğretim veritabanında bu bir sorun değil (tam tarama 1 sayfa); 10 milyon satırlık üretimde §9.1'deki 40 ms'yi her `DELETE`'te ödersin. Ders: bu denetim bir "hata listesi" değil, **ölçekle birlikte önem kazanan bir risk listesidir**. [M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)'da index tipini seçmeyi öğrendikten sonra bu listeye dönüp hangilerinin gerçekten index istediğine karar vereceksin.

```sql
-- DENETİM 3: yarım kalmış migration (doğrulanmamış constraint)
SELECT conrelid::regclass AS tablo, conname, contype FROM pg_constraint
WHERE NOT convalidated
  AND connamespace IN ('egitim'::regnamespace,'test_perf'::regnamespace);
```
```
 tablo | conname | contype
-------+---------+---------
(0 rows)
```
`NOT VALID` bir constraint "yeni veriyi koruyor ama eski veri şüpheli" demektir. Bu sorgu boş dönmeli; dönmüyorsa biri `VALIDATE` adımını atlamış.

```sql
-- DENETİM 4: NULL kaçağı olan CHECK'ler (T1'in sistematik avı)
SELECT conrelid::regclass AS tablo, conname, pg_get_constraintdef(oid) AS tanim
FROM pg_constraint
WHERE contype='c' AND conrelid <> 0 AND connamespace='egitim'::regnamespace
  AND NOT EXISTS (SELECT 1 FROM pg_attribute a
    WHERE a.attrelid=conrelid AND a.attnum=(conkey::int[])[1] AND a.attnotnull);
```
```
 tablo | conname | tanim
-------+---------+-------
(0 rows)
```

**Bu boş sonuç doğrulandı, varsayılmadı.** Sıfır dönen bir sorgu, "sorgu bozuk" ile "gerçekten temiz" arasında ayrım yapmadan rapor edilemez. İki kontrol yapıldı:

*(a) Sorgu satır bulabiliyor mu?* Aynı sorgu `test_m09` şemasında (bilinen-pozitif: `odeme.tutar` nullable + `CHECK`):
```
         tablo         |       conname       |                      tanim
-----------------------+---------------------+-------------------------------------------------
 test_m09.odeme        | odeme_tutar_check   | CHECK ((tutar > (0)::numeric))
 test_m09.perf_siparis | ck_tutar            | CHECK ((tutar >= (0)::numeric))
 test_m09.n_pg         | n_pg_a_check        | CHECK ((a > 0))
```
Sorgu çalışıyor. *(Not: ilk denemede domain `CHECK`'leri de `conrelid=0` ile listeye düşmüştü; yukarıdaki `conrelid <> 0` filtresi onun düzeltmesidir.)*

*(b) `egitim` gerçekten temiz mi?* `CHECK`'li 11 sütunun `NOT NULL` durumu:
```
       tablo       |    sutun     | not_null |               conname
-------------------+--------------+----------+-------------------------------------
 kullanicilar      | rol          | t        | kullanicilar_rol_check
 urunler           | fiyat        | t        | urunler_fiyat_check
 urunler           | stok_adedi   | t        | urunler_stok_adedi_check
 siparisler        | durum        | t        | siparisler_durum_check
 siparisler        | toplam_tutar | t        | siparisler_toplam_tutar_check
 siparis_kalemleri | birim_fiyat  | t        | siparis_kalemleri_birim_fiyat_check
 siparis_kalemleri | miktar       | t        | siparis_kalemleri_miktar_check
 odemeler          | durum        | t        | odemeler_durum_check
 odemeler          | tutar        | t        | odemeler_tutar_check
 odemeler          | yontem       | t        | odemeler_yontem_check
 yorumlar          | puan         | t        | yorumlar_puan_check
(11 rows)
```
11/11 `NOT NULL`. Seed şeması T1 tuzağına düşmemiş — boş sonuç gerçek.

#### 10.2 Sıfır kesintili constraint migration playbook

Canlı, büyük, kirli bir tabloya constraint eklemenin üretim akışı. §9.2'de her adımı ölçüldü:

```sql
-- ADIM 0 (yalnız tezgâhta tekrar denemek için; üretimde YOK): §9'un temizlediği durumu geri kur
--   psql -d sql_egitim -f seed/tezgah/m09.sql      ya da:
ALTER TABLE perf_siparis DROP CONSTRAINT IF EXISTS ck_tutar;
UPDATE perf_siparis SET tutar = -1 WHERE id IN (7, 42, 99);

-- ADIM 1: Kirliliği ÖLÇ (kilit almadan, salt okuma)
SELECT count(*) AS kirli FROM perf_siparis WHERE tutar < 0;
--  kirli
-- -------
--      3

-- ADIM 2: Kirli satırları TESPİT ET ve incele (silmeden önce anla)
SELECT id, musteri_id, tutar FROM perf_siparis WHERE tutar < 0 ORDER BY id;
--  id | musteri_id | tutar
-- ----+------------+-------
--   7 |          8 |    -1
--  42 |         43 |    -1
--  99 |        100 |    -1

-- ADIM 3: Kanamayı DURDUR — yeni kirli veri girişini engelle (2.7 ms, tarama yok)
ALTER TABLE perf_siparis ADD CONSTRAINT ck_tutar CHECK (tutar >= 0) NOT VALID;

-- ADIM 4: Eski kirliliği TEMİZLE (iş sahibiyle kararlaştırılmış kuralla; batch'lere böl)
UPDATE perf_siparis SET tutar = 0 WHERE tutar < 0;

-- ADIM 5: DOĞRULA (hafif kilit: SELECT ve INSERT engellenmez)
ALTER TABLE perf_siparis VALIDATE CONSTRAINT ck_tutar;

-- ADIM 6: KANITLA
SELECT conname, convalidated FROM pg_constraint WHERE conname='ck_tutar';
--  conname  | convalidated
-- ----------+--------------
--  ck_tutar | t
```

Adım 3 sıralamanın kalbidir: temizlik başlamadan **önce** kapıyı kapatırsın. Aksi halde adım 4 çalışırken uygulama yeni kirli satır yazar ve adım 5 patlar. Bu akış [MySQL] ve [SQLite]'ta yoktur (§4.4c/§4.3c) — orada tablo kopyalama (`pt-online-schema-change` benzeri araçlar veya tabloyu yeniden kurma) gerekir.

#### 10.3 Türetilmiş değeri constraint'le güvenceye almak

[M08](M08_normalizasyon.md)'de `siparisler.toplam_tutar` bilinçli bir denormalizasyon olarak bırakıldı ve tutarlılığı uygulama koduna emanet edildi. `GENERATED ALWAYS AS ... STORED` bu emaneti ortadan kaldırır (§5 Örnek 3): `ara_toplam` sütununa yazmak **imkânsız**, kaynak değişince türev **otomatik** güncelleniyor. Trigger'a göre avantajı: trigger atlatılabilir (`session_replication_role`), generated sütun atlatılamaz — o bir depolama kuralıdır.

Sınırı bilmek şart: generated ifade yalnız **aynı satırın** sütunlarını görebilir. Sipariş toplamını kalemlerden hesaplamak (tablolar arası) generated ile yapılamaz — orada ya `VIEW` (her sorguda hesapla) ya materialized view ([M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md)) ya trigger gerekir. SV3 tam olarak bu sınırı keşfetmeni istiyor.

---

### 11. MİNİ PROJE

**Görev:** SV4'ün gereksinim listesini karşılayan kurs kayıt şeması. Aşağıdaki çözüm gerçek koşumla doğrulanmıştır — kendi çözümünü yazdıktan sonra karşılaştır.

```sql
CREATE SCHEMA test_m09_proje;
SET search_path = test_m09_proje;

-- Tekrar eden domain kuralları tek yerde (T1'i sistematik kapat)
CREATE DOMAIN eposta_d AS text
  CHECK (VALUE ~ '^[^@[:space:]]+@[^@[:space:]]+\.[a-z]{2,}$');
CREATE DOMAIN para_d AS numeric(12,2) CHECK (VALUE >= 0);

CREATE TABLE ogrenci (
  id       int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  eposta   eposta_d NOT NULL UNIQUE,                       -- inv. 1
  ad       text     NOT NULL CHECK (length(btrim(ad)) > 0),-- inv. 2
  kayit_ts timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE kurs (
  id        int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kod       text NOT NULL UNIQUE CHECK (kod ~ '^[A-Z]{3}[0-9]{3}$'),  -- inv. 3
  ad        text NOT NULL,
  kontenjan int  NOT NULL CHECK (kontenjan BETWEEN 1 AND 500),        -- inv. 4
  ucret     para_d NOT NULL                                            -- inv. 5
);

CREATE TABLE oturum (
  id      int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kurs_id int NOT NULL REFERENCES kurs(id) ON DELETE CASCADE,
  salon   text NOT NULL,
  zaman   tsrange NOT NULL,
  EXCLUDE USING gist (salon WITH =, zaman WITH &&)          -- inv. 10
);

CREATE TABLE kayit (
  id        int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ogr_id    int NOT NULL REFERENCES ogrenci(id) ON DELETE CASCADE,   -- inv. 6, 11
  kurs_id   int NOT NULL REFERENCES kurs(id)    ON DELETE RESTRICT,  -- inv. 6, 11
  durum     text NOT NULL DEFAULT 'aktif' CHECK (durum IN ('aktif','iptal','tamamlandi')),
  indirim   numeric(4,3) NOT NULL DEFAULT 0 CHECK (indirim >= 0 AND indirim < 1),  -- inv. 9
  iptal_ts  timestamptz,
  CHECK ((durum = 'iptal') = (iptal_ts IS NOT NULL))       -- inv. 8, çift yönlü
);

-- FK sütunlarına index — PG otomatik yaratmaz (T2, §9.1)
CREATE INDEX ON oturum (kurs_id);
CREATE INDEX ON kayit  (ogr_id);
CREATE INDEX ON kayit  (kurs_id);

-- inv. 7: "yalnızca bir kez AKTİF" → constraint yapamaz, kısmi index yapar (§5 Örnek 9)
CREATE UNIQUE INDEX uq_aktif_kayit ON kayit (ogr_id, kurs_id) WHERE durum = 'aktif';
```

**Tasarım gerekçeleri:**

| Karar | Gerekçe |
|---|---|
| `eposta_d`, `para_d` domain | Kural birden fazla tabloda geçiyor; tek tanım, tek değişiklik noktası |
| `NOT NULL` + `CHECK` her yerde birlikte | T1: `CHECK` tek başına NULL'a açık |
| `oturum → kurs` `CASCADE` | Oturum kursun **parçası**; kurs yoksa oturumun anlamı yok |
| `kayit → kurs` `RESTRICT` | Kayıt mali/akademik bir kayıttır; kayıtlı kurs sessizce silinemez (inv. 11) |
| `kayit → ogrenci` `CASCADE` | KVKK silme talebinde öğrencinin kayıtları da gitmeli (inv. 11) |
| `CHECK ((durum='iptal') = (iptal_ts IS NOT NULL))` | Çift yönlü eşdeğerlik; tek yönlü `CHECK` ters durumu kaçırırdı |
| Kısmi unique index | `UNIQUE (ogr_id,kurs_id)` iptal sonrası yeniden kaydı da yasaklardı — iş kuralına aykırı |
| `GENERATED ... IDENTITY` | `serial`'in standart karşılığı; `ALWAYS` elle id yazımını engeller |

**Doğrulama — 14 ihlal denemesi, hepsi reddedildi:**

```
--- I1: bozuk eposta
ERROR:  value for domain eposta_d violates check constraint "eposta_d_check"
--- I2: bos ad (sadece bosluk)
ERROR:  new row for relation "ogrenci" violates check constraint "ogrenci_ad_check"
DETAIL:  Failing row contains (4, bos@ornek.com,    , 2026-07-26 16:27:06.463439+03).
--- I3: mukerrer eposta
ERROR:  duplicate key value violates unique constraint "ogrenci_eposta_key"
DETAIL:  Key (eposta)=(ali@ornek.com) already exists.
--- I4: kurs kodu formati bozuk
ERROR:  new row for relation "kurs" violates check constraint "kurs_kod_check"
DETAIL:  Failing row contains (3, sql-1, Bozuk, 10, 100.00).
--- I5: kontenjan araligi disi
ERROR:  new row for relation "kurs" violates check constraint "kurs_kontenjan_check"
DETAIL:  Failing row contains (4, ABC123, Kontenjan, 0, 100.00).
--- I6: negatif ucret (domain)
ERROR:  value for domain para_d violates check constraint "para_d_check"
--- I7: var olmayan ogrenciye kayit (FK)
ERROR:  insert or update on table "kayit" violates foreign key constraint "kayit_ogr_id_fkey"
DETAIL:  Key (ogr_id)=(999) is not present in table "ogrenci".
--- I8: ayni ogrenci ayni kursa IKINCI aktif kayit (kismi unique index)
ERROR:  duplicate key value violates unique constraint "uq_aktif_kayit"
DETAIL:  Key (ogr_id, kurs_id)=(1, 1) already exists.
--- I9: durum=iptal ama iptal_ts NULL (coklu-sutun invaryant)
ERROR:  new row for relation "kayit" violates check constraint "kayit_check"
DETAIL:  Failing row contains (5, 1, 2, iptal, 0.000, null).
--- I10: durum=aktif ama iptal_ts dolu (ayni invaryant, ters yon)
ERROR:  new row for relation "kayit" violates check constraint "kayit_check"
DETAIL:  Failing row contains (6, 1, 2, aktif, 0.000, 2026-07-26 16:27:06.465969+03).
--- I11: gecersiz durum degeri (iptal_ts NULL: yalniz durum CHECK'i ihlal edilsin)
ERROR:  new row for relation "kayit" violates check constraint "kayit_durum_check"
DETAIL:  Failing row contains (7, 1, 2, askida, 0.000, null).
--- I12: indirim >= 1
ERROR:  new row for relation "kayit" violates check constraint "kayit_indirim_check"
DETAIL:  Failing row contains (8, 1, 2, aktif, 1.000, null).
--- I13: ayni salonda cakisan oturum (EXCLUDE)
ERROR:  conflicting key value violates exclusion constraint "oturum_salon_zaman_excl"
DETAIL:  Key (salon, zaman)=(A1, ["2026-09-01 11:00:00","2026-09-01 13:00:00")) conflicts with
         existing key (salon, zaman)=(A1, ["2026-09-01 09:00:00","2026-09-01 12:00:00")).
--- I14: kayitli kursu silmeye calis (ON DELETE RESTRICT)
ERROR:  update or delete on table "kurs" violates foreign key constraint "kayit_kurs_id_fkey" on table "kayit"
DETAIL:  Key (id)=(1) is still referenced from table "kayit".
```

**Doğrulama — geçerli işlemler engellenmiyor (bu adım atlanamaz):**

```
--- G1: iptal (durum+iptal_ts birlikte) -> gecer
UPDATE 1
--- G2: iptal sonrasi ayni kursa YENIDEN aktif kayit -> gecer (kismi index)
INSERT 0 1
--- G3: cakismayan oturum -> gecer
INSERT 0 1
--- G4: baska salonda ayni saat -> gecer
INSERT 0 1

 id | ogr_id | kurs_id | durum | iptal_zamani_var
----+--------+---------+-------+------------------
  1 |      1 |       1 | iptal | t
  2 |      2 |       1 | aktif | f
  9 |      1 |       1 | aktif | f          ← aynı öğrenci, aynı kurs, yeniden aktif

 id | kurs_id | salon |                     zaman
----+---------+-------+-----------------------------------------------
  1 |       1 | A1    | ["2026-09-01 09:00:00","2026-09-01 12:00:00")
  3 |       2 | A1    | ["2026-09-01 12:00:00","2026-09-01 14:00:00")   ← bitişik, çakışmıyor
  4 |       2 | B2    | ["2026-09-01 09:00:00","2026-09-01 12:00:00")   ← farklı salon
```

**Neden ikinci blok zorunlu:** Aşırı kısıtlayıcı bir şema, ihlal testlerinin hepsini geçer ve yine de kullanılamaz. `UNIQUE (ogr_id, kurs_id)` yazsaydım I8 yine reddedilirdi — ama G2 de reddedilirdi ve iş kuralı bozulurdu. Constraint tasarımının doğruluk ölçütü tek taraflı değildir: **yanlışı engellemek ve doğruyu engellememek**.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M09](../cevaplar/M09_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

Hepsi gerçek koşum gerektirir. Cevapları modülde var ama önce kendin dene.

**S1 — Hatayı bul ve düzelt.** Aşağıdaki tablo "her ürünün pozitif fiyatı ve stoğu vardır" niyetiyle yazıldı. Niyeti ihlal eden bir satır yaz ve tabloyu düzelt:
```sql
CREATE TABLE urun_v1 (
  id int PRIMARY KEY,
  ad text,
  fiyat numeric CHECK (fiyat > 0),
  stok int CHECK (stok >= 0)
);
```
*(İpucu: en az üç ayrı ihlal yolu var — biri `ad`'da.)*

**S2 — Bu `DELETE` neden yavaş?** `test_perf` benzeri bir tabloda tek satırlık bir parent `DELETE`'i 40 ms sürüyor, ama `EXPLAIN ANALYZE` planı `Index Scan` gösteriyor ve `actual time=0.025 ms`. Çelişki nerede? Hangi satıra bakmalısın ve nasıl düzeltirsin?

**S3 — Takas problemi.** `poz` sütunu `UNIQUE` olan bir tabloda iki satırın `poz` değerini takas etmen gerekiyor. Üç farklı çözüm yaz ve hangisinin neden çalıştığını açıkla. Constraint tanımını değiştirmen gereken durum hangisi?

**S4 — Motor farkı avı.** Şu tanım üç motorda üç farklı davranır. Her birinde ne olur, neden?
```sql
CREATE TABLE t (
  kod TEXT PRIMARY KEY,
  m_id INT DEFAULT 1 REFERENCES ana(id) ON DELETE SET DEFAULT
);
```

**S5 — Migration tasarımı.** 80 milyon satırlık canlı `odeme` tablosuna `CHECK (tutar > 0)` eklemen gerekiyor. Tabloda 1 200 negatif satır var. Uygulama saniyede 300 yazma yapıyor ve kesinti kabul edilemez. Adım adım plan yaz; her adımda hangi kilidin alındığını ve neden kabul edilebilir olduğunu belirt. Adım sıralamasını değiştirsen ne bozulur?

**S6 — Yarış koşulu.** Bir ekip arkadaşın diyor: "`UNIQUE` constraint'e gerek yok, biz zaten `INSERT`'ten önce `SELECT` ile kontrol ediyoruz." Ona iki oturumla kanıt üret. Kanıtın uygulama mantığının **doğru çalıştığını** da göstermesi gerekir — aksi halde "kodumuzda bug var" der.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| `CHECK`'in NULL'u neden kabul ettiğini açıklayıp doğru yazabiliyorum | ☐ Evet ☐ Hayır | |
| `PRIMARY KEY` / `UNIQUE` / `NOT NULL` farkını NULL semantiğiyle anlatabiliyorum | ☐ Evet ☐ Hayır | |
| Beş referential action'ı iş kuralına göre seçip gerekçelendirebiliyorum | ☐ Evet ☐ Hayır | |
| `NO ACTION` ile `RESTRICT` farkını canlı gösterebiliyorum | ☐ Evet ☐ Hayır | |
| Kontrolün üç kademesini (satır/ifade/işlem) `UNIQUE` takasıyla kanıtlayabiliyorum | ☐ Evet ☐ Hayır | |
| Uygulama kontrolünün yetmediğini iki oturumla kanıtlayabiliyorum | ☐ Evet ☐ Hayır | |
| `EXPLAIN ANALYZE`'da `Trigger for constraint` satırını okuyup FK index eksiğini teşhis edebiliyorum | ☐ Evet ☐ Hayır | |
| `NOT VALID` → `VALIDATE` akışını kilit seviyeleriyle savunabiliyorum | ☐ Evet ☐ Hayır | |
| `EXCLUDE`'un `UNIQUE`/`CHECK` ile yapılamayanı neden yaptığını açıklayabiliyorum | ☐ Evet ☐ Hayır | |
| Kısmi unique index'in ne zaman gerektiğini ve denetimde neden kaçtığını biliyorum | ☐ Evet ☐ Hayır | |
| Üç motorun FK/CHECK/DEFERRABLE farklarını sayabiliyorum | ☐ Evet ☐ Hayır | |
| Devraldığım şemada bütünlük denetimi sorgularını yazabiliyorum | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım: 11 invaryant + 11 ihlal + geçerli işlem kanıtı | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M09 — VERİ BÜTÜNLÜĞÜ: CONSTRAINT, FK, CHECK, DEFAULT
──────────────────────────────────────────────────────────────
Temel Kavram     : Constraint tablonun tanımıdır (yüklem), yazma
                   yolundaki bir kontrol değil. Bu yüzden atlatılamaz,
                   yarışamaz ve kod sürümlerini aşarak yaşar.

Anahtar Sözdizimi:
  tutar numeric NOT NULL CHECK (tutar > 0)        -- ikisi HER ZAMAN birlikte
  CHECK ((durum='iptal') = (iptal_ts IS NOT NULL))-- çoklu sütun, çift yönlü
  FOREIGN KEY (x) REFERENCES t(id) ON DELETE CASCADE
  EXCLUDE USING gist (oda WITH =, aralik WITH &&) -- satırlar arası (PG)
  CREATE UNIQUE INDEX u ON t (a) WHERE aktif      -- kısmi tekillik
  ALTER TABLE t ADD CONSTRAINT c CHECK (...) NOT VALID;  -- 2.7 ms
  ALTER TABLE t VALIDATE CONSTRAINT c;                   -- hafif kilit
  CREATE INDEX ON child (fk_sutunu);              -- PG yaratmaz, sen yaz

Kontrol zamanı   : NOT DEFERRABLE      → her satırdan sonra (UNIQUE/PK/EXCLUDE)
                                         her ifadeden sonra (FK)
                   DEFERRABLE IMMEDIATE→ her ifadeden sonra
                   SET CONSTRAINTS ALL DEFERRED → COMMIT'te

Altın Kural      : Kuralı veriye yaz, koda değil. Kod üç yılda beş kez
                   değişir; veri kalır.

Tuzak            : CHECK (x > 0) NULL'u KABUL EDER (UNKNOWN ≠ FALSE).
                   NOT NULL'u ayrıca yaz.

Ölçüm            : index'siz FK → parent DELETE 34.7-40.7 ms vs 0.07-0.28 ms
                   (iki büyüklük mertebesi, 4 ölçüm); maliyet plan ağacında
                   DEĞİL, "Trigger for constraint" satırında.
                   Yazma: CHECK/NOT NULL gürültü altında (ölçülemiyor),
                   FK baskın (4 koşumda da y3 > y2 > y1 ≈ y0).

Motor            : PG: hepsi | SQLite: TEXT PK NULL alır, FK varsayılan
                   kapalı, DOMAIN/EXCLUDE/NOT VALID yok
                   MySQL: FK index'i otomatik, SET DEFAULT SESSİZCE
                   çalışmaz, DEFERRABLE/DOMAIN/EXCLUDE/NOT VALID yok
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

Birincil kaynaklar (blog değil):

- **PostgreSQL — Constraints:** https://www.postgresql.org/docs/17/ddl-constraints.html
  *(§5.5; `EXCLUDE`, `NULLS NOT DISTINCT`, `DEFERRABLE` dahil)*
- **PostgreSQL — `ALTER TABLE`:** https://www.postgresql.org/docs/17/sql-altertable.html
  *(`NOT VALID`, `VALIDATE CONSTRAINT` ve her alt komutun aldığı kilit seviyesi — "Notes" bölümü)*
- **PostgreSQL — Explicit Locking / kilit çatışma matrisi:** https://www.postgresql.org/docs/17/explicit-locking.html
  *(§9.3'teki `ACCESS EXCLUSIVE` vs `SHARE UPDATE EXCLUSIVE` farkının resmi tablosu)*
- **PostgreSQL — `CREATE DOMAIN`:** https://www.postgresql.org/docs/17/sql-createdomain.html
- **PostgreSQL — Generated Columns:** https://www.postgresql.org/docs/17/ddl-generated-columns.html
- **PostgreSQL — `session_replication_role`:** https://www.postgresql.org/docs/17/runtime-config-client.html
- **SQLite — `PRIMARY KEY` ve bilinen NULL davranışı:** https://www.sqlite.org/lang_createtable.html#the_primary_key
  *("...this bug is now part of the SQLite file format" ifadesi §4.3a'nın kaynağı)*
- **SQLite — Foreign Key Support:** https://www.sqlite.org/foreignkeys.html
  *(§2 "Enabling", `PRAGMA foreign_key_check`, deferred FK)*
- **SQLite — `ALTER TABLE` ve tablo yeniden kurma yordamı:** https://www.sqlite.org/lang_altertable.html
  *(§7'deki 12 adımlı resmi yordam — §4.3c'nin kaynağı)*
- **SQLite — STRICT Tables:** https://www.sqlite.org/stricttables.html
- **MySQL — `CHECK` Constraints:** https://dev.mysql.com/doc/refman/8.4/en/create-table-check-constraints.html
- **MySQL — FOREIGN KEY Constraints:** https://dev.mysql.com/doc/refman/8.4/en/create-table-foreign-keys.html
  *(`SET DEFAULT` hakkındaki uyarı ve otomatik index yaratma davranışı burada)*
- **MySQL — Generated Columns:** https://dev.mysql.com/doc/refman/8.4/en/create-table-generated-columns.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modül iki yerde eksik bıraktığı bir konuya işaret etti.

**Birincisi index.** §9.1'de FK sütununa index koymanın parent `DELETE`'ini iki büyüklük mertebesi hızlandırdığını ölçtün, ama *hangi* index'i koyduğunu düşünmedin — `CREATE INDEX ON perf_siparis (musteri_id)` varsayılan olarak B-tree yarattı. §10.1'deki denetim `egitim` şemasında 9 index'siz FK buldu ve orada "bunların hangisi gerçekten index istiyor?" sorusu cevapsız kaldı. Ayrıca `UNIQUE` constraint'in arkasında bir index olduğunu, `EXCLUDE`'un GiST index kullandığını, kısmi index'in `WHERE` cümlesi alabildiğini gördün — hepsi index tipleri hakkında henüz sormadığın soruların cevabıydı.

**[M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md) — İndeksleme** tam olarak burayı açar: B-tree nasıl çalışır, GIN/GiST/BRIN ne zaman doğru olur, seçicilik (selectivity) index kararını nasıl belirler, ve bir index'in yazma maliyeti okuma kazancını ne zaman aşar. §9.4'te ölçtüğün "PK'nın yazma maliyeti" (360–923 ms, kararsız) o modülde index sayfa bölünmeleriyle açıklanacak.

**İkincisi eşzamanlılık.** §5 Örnek 7'de iki oturumun aynı anda "yok" görüp ikisinin de yazdığını gördün — bu bir **izolasyon** olayıdır. §5 Örnek 6'da constraint'in `COMMIT` anında kontrol edilebildiğini, §8.2'de FK'nın bir oturum boyunca kapatılabildiğini gördün. Bunların hepsi transaction sınırlarıyla ilgili ve **M13 (Transaction + ACID + İzolasyon + MVCC)** ile **[M14](M14_kilitler_deadlock.md) (Concurrency + Kilitler + Deadlock)** konusudur. §9.3'te gördüğün kilit modları (`ACCESS EXCLUSIVE`, `SHARE UPDATE EXCLUSIVE`) [M14](M14_kilitler_deadlock.md)'ün kilit çatışma matrisinin ön tadımıdır. Ayrıca FK'nın parent satırında `KEY SHARE` kilidi alması (§9.4'teki FK maliyetinin kaynağı) [M14](M14_kilitler_deadlock.md)'te bir deadlock senaryosu olarak geri gelecek.

Sıradaki: **[M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md) — İndeksleme (B-tree / GIN / GiST / BRIN + Seçim Stratejisi)**. Ön koşulu bu modüldü.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)

### ➡️ Sıradaki Modüller
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- `NOT NULL`
- `CHECK`
- `PRIMARY KEY`
- `UNIQUE`
- `FOREIGN KEY`
- `DEFAULT`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
