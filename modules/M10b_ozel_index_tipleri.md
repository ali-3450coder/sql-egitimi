---
id: M10b
title: "Özel Index Tipleri"
subtitle: "Hash, GIN, GiST, BRIN, pg_trgm, Tam Metin"
phase: "Faz-2 Çekirdek"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - gin
  - gist
  - brin
  - hash-index
  - pg_trgm
  - jsonb-index
  - fulltext
  - spatial
  - opclass
prereqs: ["[[M10a_btree_secim_stratejisi|M10a]]"]
next: ["[[M11_query_planner_explain|M11]]"]
kavramlar: ["GIN", "GiST", "BRIN", "Hash Index", "pg_trgm", "opclass", "jsonb_ops", "jsonb_path_ops"]
ozet: "LIKE '%..%' index kullanamaz folkloru kırıldı: gin_trgm_ops ile 56×. BRIN değeri tablonun DÜZENİNDE."
type: modül
---

# MODÜL [M10b](M10b_ozel_index_tipleri.md): ÖZEL İNDEX TİPLERİ — HASH / GIN / GiST / BRIN / pg_trgm
## Faz: Çekirdek | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M10a](M10a_btree_secim_stratejisi.md) (B-tree ve Seçim Stratejisi)
- **Sonraki:** [M11](M11_query_planner_explain.md) (Query Planner + EXPLAIN ANALYZE)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m10b.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: postgresql-contrib eklentileri.
- **Anahtar kavramlar:** erişim metodu (access method), operatör sınıfı (opclass), Hash index, GIN (ters index / inverted index), `@>` kapsama, `&&` kesişim, `jsonb_ops` vs `jsonb_path_ops`, GiST (dengeli ağaç genellemesi), aralık çakışması, KNN / `<->` mesafe sıralaması, BRIN (blok aralığı özeti), fiziksel correlation, `CLUSTER`, `pg_trgm` trigram, `LIKE '%...%'`, `text_pattern_ops`, `gin_trgm_ops` vs `gist_trgm_ops`, `bloom`, `btree_gin`/`btree_gist`, FULLTEXT, SPATIAL, FTS5

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Altı PostgreSQL erişim metodunu ve her birinin desteklediği operatör sınıflarını; BRIN'in ön koşulunu; GIN ile GiST'in ayrıldığı noktayı.
- **Anlar:** Bir index tipinin neden yalnız belirli operatörlere hizmet ettiğini (opclass mekanizması); GIN'in ters index olarak "bir satırda birden çok aranabilir öğe" problemini nasıl çözdüğünü; BRIN'in değerinin neden %100 fiziksel sıralamaya bağlı olduğunu.
- **Uygular:** Dizi, `jsonb`, aralık ve metin sütunlarına doğru index tipini kurar; `CLUSTER` ile BRIN'i etkinleştirir; `LIKE '%...%'` sorgusunu indeksler.
- **Analiz eder:** `Heap Blocks: lossy=` ile `exact=` arasındaki farkı okuyup BRIN'in çalışıp çalışmadığını söyler; bir index tipinin *yanlış* seçildiği durumu plandan teşhis eder.
- **Değerlendirir:** "Doğru index tipi" ile "index'in işe yaraması"nın farklı şeyler olduğuna karar verir — tip doğru olsa bile seçicilik kuralının geçerli olduğunu ölçümle savunur.
- **Yeni durumda üretir:** Beş farklı arama gereksinimini beş farklı index tipiyle karşılayan bir arama altyapısı tasarlar, disk maliyetini ve **kazanmayan** index'i gerekçelendirir.

---

### 2. NEDEN BU MODÜL VAR?

Ürün arama özelliği geliştiriliyor. Gereksinimler basit görünüyor: etikete göre filtrele, JSON özelliklerinde ara, açıklama metninde kelime ara, tarih aralığı seç. Ekip [M10a](M10a_btree_secim_stratejisi.md)'yı öğrenmiş, hepsine B-tree kuruyor. Hiçbiri çalışmıyor.

`etiketler @> ARRAY['indirimli']` → B-tree kurulu ama plan `Seq Scan` (§5 Örnek 1'de ölçüldü, index görmezden gelinir). `aciklama LIKE '%su gecirmez%'` → "LIKE index kullanamaz, mecburen tam tarama" deniyor ve kabul ediliyor. Tarih raporu için 21 MB'lık B-tree kuruluyor — oysa aynı işi **24 kB**'lık bir index yapabiliyordu (§5 Örnek 6: 900 kat küçük).

Sorun bilgi eksikliği değil, **yanlış soru**. [M10a](M10a_btree_secim_stratejisi.md) boyunca "index kurayım mı, hangi sütuna, hangi sırada" sorusunu sordun. Bu modülün sorusu farklı: **"bu veri tipi ve bu operatör için hangi erişim metodu var?"** B-tree tek bir sıralanabilir değer varsayar; dizi, `jsonb` ve metin bu varsayımı tanım gereği bozar.

[M09](M09_veri_butunlugu.md) §5 Örnek 8'de `EXCLUDE USING gist (...)` yazmış ve "gist" kelimesini açıklamadan geçmiştik. §5 Örnek 5'te o borcu ödüyoruz.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Index bir veri yapısı değil, bir sözleşmedir

PostgreSQL'de index tipi seçmek "hangi ağaç" sorusu değildir. Her erişim metodu (access method) belirli **operatörlerle** çalışmayı taahhüt eder; bu taahhüde **operatör sınıfı (opclass)** denir. Katalogda görülebilir:

```
Erişim metotları (pg_am): btree hash gist gin spgist brin
```

Bunun pratik anlamı şudur: `CREATE INDEX ... USING btree (etiketler)` **kurulur**, hata vermez, yer kaplar — ama `etiketler @> ARRAY['x']` sorgusuna **hiç hizmet etmez**, çünkü `@>` operatörü B-tree'nin opclass'ında yoktur. §5 Örnek 1'de bu tam olarak ölçüldü: B-tree kurulu, plan yine `Seq Scan`.

```
                     desteklediği temel operatörler
btree  : <  <=  =  >=  >   BETWEEN   ORDER BY        ← tek sıralanabilir değer
hash   : =                                            ← yalnız eşitlik
gin    : @>  <@  &&  ?  @@  (dizi/jsonb/tsvector)    ← BİR SATIRDA ÇOK ÖĞE
gist   : &&  @>  <<  >>  <->  (aralık/geometri)      ← ÇAKIŞMA + MESAFE
brin   : <  <=  =  >=  >   (blok özeti üzerinden)    ← FİZİKSEL SIRA gerektirir
spgist : =  <<  >>  <-> (bölünmüş uzay)              ← nokta/metin ön eki; KNN PG12+ (point)
```

**Anahtar sezgi:** Index tipi seçimi, sütunun *tipinden* değil sorgunun *operatöründen* çıkar. Aynı `text` sütuna sorguya göre btree (`=`), gin_trgm (`LIKE '%..%'`) veya gist_trgm (`<->`) kurulur — üçü farklı sorulara cevap verir.

#### 3.2 GIN: ters index — bir satırda birden çok anahtar

B-tree'nin temel varsayımı "her satır → bir anahtar"dır. Dizi, `jsonb` ve metin bunu bozar: bir satırda 5 etiket, 20 JSON anahtarı, 200 kelime olabilir. GIN (Generalized Inverted Index) bu ilişkiyi **tersine çevirir**:

```
TABLO                                    GIN (ters index)
┌────┬────────────────────────────┐      ┌──────────────┬──────────────┐
│ 1  │ {kitap, roman, indirimli}  │      │ elektronik   │ → 4, 7, 12   │
│ 4  │ {elektronik, kablosuz}     │  ⟹   │ indirimli    │ → 1, 7, 19   │
│ 7  │ {elektronik, sarj, indir.} │      │ kablosuz     │ → 4, 22      │
└────┴────────────────────────────┘      │ kitap        │ → 1, 33      │
                                          └──────────────┴──────────────┘
                                          anahtar → satır listesi (posting list)
```

Bu yapı iki şeyi mümkün kılar: (a) tek bir öğeyi aramak (`@> ARRAY['indirimli']` → doğrudan posting list), (b) birden çok öğeyi **kesiştirmek** (`@> ARRAY['elektronik','indirimli']` → iki listenin kesişimi). Bedeli: yazma pahalıdır (bir satır 5 etiket taşıyorsa 5 index girdisi güncellenir) ve **sıralama yapamaz** — posting list'ler satır kimliğine göre sıralıdır, anahtara göre mesafeye göre değil. Bu son cümle GIN ile GiST'in ayrım noktasıdır (§5 Örnek 8).

#### 3.3 BRIN: index değil, özet

BRIN (Block Range INdex) diğerlerinden kategorik olarak farklıdır: **satırları indekslemez, blok aralıklarını özetler.** Varsayılan olarak her 128 sayfa için tek bir min/max çifti tutar:

```
TABLO (6400 sayfa)                     BRIN (3 sayfa!)
sayfa    0-127   : tarih 2024-01-01 … 2024-01-15  →  [min, max]
sayfa  128-255   : tarih 2024-01-15 … 2024-02-01  →  [min, max]
sayfa  256-383   : tarih 2024-02-01 … 2024-02-18  →  [min, max]
...
```

Sorgu `tarih BETWEEN '2024-02-01' AND '2024-02-07'` gelince BRIN şunu söyler: *"3. aralıkta olabilir, diğerlerinde kesinlikle yok."* Sonra o 128 sayfa okunup satır satır elenir — bu yüzden plan `Heap Blocks: lossy=` gösterir (`exact=` değil).

**Ve buradan BRIN'in tek ön koşulu doğar:** veri fiziksel olarak sıralı **olmalıdır**. Sıralı değilse her blok aralığının min/max'ı neredeyse tüm değer aralığını kapsar, hiçbir blok elenemez, index işe yaramaz. Bu bir "ince ayar" değil, mekanizmanın kendisidir — §5 Örnek 6'da aynı iki index ve aynı iki sorguyla, yalnız fiziksel sırayı değiştirerek rollerin **tamamen takas olduğunu** ölçüyoruz.

#### 3.4 [M10a](M10a_btree_secim_stratejisi.md)'nın kuralı burada da geçerli

[M10a](M10a_btree_secim_stratejisi.md) §3.2'nin dersi — *satır yüzdesi ≠ sayfa yüzdesi* — özel index tipleri için de aynen geçerlidir ve bu modülün en çok atlanan noktasıdır. Doğru **tipi** seçmek, index'in **kazanacağı** anlamına gelmez. §5 Örnek 3'te GIN'in %43 seçicilikte sorguyu yavaşlattığını, §11'de GIN trgm'in %25 seçicilikte 2.5 kat yavaşlattığını ölçüyoruz. Tip doğruluğu bir ön koşuldur, yeterli koşul değil.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Index standardın parçası olmadığı gibi ([M10a](M10a_btree_secim_stratejisi.md) §4.1), **index tipi** standardın çok daha uzağındadır. `USING <metot>` sözdizimi PostgreSQL'e özgüdür; MySQL ve SQLite'ta karşılığı yoktur (§4.3, §4.4). Bu bölümün tamamı motor-özgüdür.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

**Altı erişim metodu ve karar tablosu:**

| Metot | Ne zaman | Boyut (1M satır ölçümü) | Sınırı |
|---|---|---|---|
| **btree** | `=`, aralık, `ORDER BY` — %90 durum | 21 MB | tek sıralanabilir değer |
| **hash** | yalnız `=`, çok uzun anahtarlar | 6576 kB (btree 6184 kB) | aralık ❌, sıralama ❌ |
| **gin** | dizi, `jsonb`, tam metin, trigram | 712 kB (dizi) – 10 MB (trgm) | sıralama ❌, yazma pahalı |
| **gist** | aralık çakışması, geometri, **KNN** | 5544 kB | kayıplı (recheck gerekir) |
| **brin** | fiziksel sıralı büyük tablo | **24 kB** | correlation ≈ 1 şart |
| **spgist** | nokta, metin öneki, IP | — | opclass seçimi az |

**Operatör sınıfları (opclass) — aynı tip, farklı sözleşme:**

```sql
CREATE INDEX ON t USING gin (j);                      -- jsonb_ops (varsayılan)
CREATE INDEX ON t USING gin (j jsonb_path_ops);       -- daha küçük, ? desteklemez
CREATE INDEX ON t USING gin (metin gin_trgm_ops);     -- LIKE '%..%'
CREATE INDEX ON t USING gist (metin gist_trgm_ops);   -- KNN <-> sıralaması
CREATE INDEX ON t (metin text_pattern_ops);           -- btree ama LIKE 'onek%' için
```

Opclass seçimi **davranışı** değiştirir, sadece performansı değil: §5 Örnek 4'te `jsonb_path_ops` ile kurulan index `?` operatörünü **hiç** desteklemiyor ve sorgu `Seq Scan`'e düşüyor.

**Ek modüller** (bu modülde `test_m10b` şemasına kuruldu):
- `pg_trgm` — trigram; `LIKE '%..%'`, `similarity()`, `<->` mesafesi
- `btree_gin` / `btree_gist` — skaler tipleri GIN/GiST index'ine sokar ([M09](M09_veri_butunlugu.md)'daki `EXCLUDE USING gist (oda_id WITH =, ...)` bunu gerektirir)
- `bloom` — çok sütunlu, rastgele kombinasyonlu eşitlik sorguları için olasılıksal filtre

#### 4.3 SQLite Davranışı [SQLite]

**SQLite'ın tek index tipi B-tree'dir.** Index tipi sözdizimi **yoktur**:

```
CREATE INDEX ix1 ON t USING gin (ad);
Parse error near line 4: near "USING": syntax error
  CREATE INDEX ix1 ON t USING gin (ad);
                        ^--- error here
```

Karşılığı **sanal tablo (virtual table)** mekanizmasıdır — index değil, ayrı bir tablo. Tam metin için **FTS5**:

```sql
CREATE VIRTUAL TABLE urun_fts USING fts5(ad, aciklama);
INSERT INTO urun_fts (ad, aciklama) VALUES
 ('urun_1','Bu urun dayanikli bir cihaz olup kablosuz calisir'), ...;

SELECT ad FROM urun_fts WHERE urun_fts MATCH 'kablosuz';        -- terim
SELECT ad FROM urun_fts WHERE urun_fts MATCH 'sarj*';           -- önek
SELECT ad FROM urun_fts WHERE urun_fts MATCH 'urun AND manuel'; -- boolean
```
```
urun_1
urun_2
urun_3
```

Plan, sanal tablo erişimini açıkça gösterir:
```
EXPLAIN QUERY PLAN SELECT ad FROM urun_fts WHERE urun_fts MATCH 'kablosuz';
`--SCAN urun_fts VIRTUAL TABLE INDEX 0:M2
```

`bm25()` ile alaka sıralaması yapılabilir. Ölçümde üç dokümanın hepsinde `calisir` geçtiği için skorlar `0.0` çıktı (idf sıfır) — **beklenen davranış**, bir arıza değil:
```
SELECT ad, round(bm25(urun_fts),4) AS skor FROM urun_fts WHERE urun_fts MATCH 'calisir' ORDER BY bm25(urun_fts);
urun_1|0.0
urun_2|0.0
urun_3|0.0
```

**SQLite'ta `LIKE` ve index — belgelenmiş bir tuzak.** Normal tabloda:
```
EXPLAIN QUERY PLAN SELECT id FROM urun WHERE aciklama LIKE 'kablosuz%';   -- ÖNEK
`--SCAN urun                                                              ← index YOK sayıldı
```
Index var olduğu hâlde kullanılmadı. Sebep: SQLite'ta `LIKE` **varsayılan olarak harf duyarsızdır** (ASCII için), index ise `BINARY` collation'da. Çözüm iki tane:
```sql
CREATE INDEX ix_nocase ON urun (aciklama COLLATE NOCASE);
EXPLAIN QUERY PLAN SELECT id FROM urun WHERE aciklama LIKE 'kablosuz%';
```
```
`--SEARCH urun USING COVERING INDEX ix_nocase (aciklama>? AND aciklama<?)   ← ARALIK oldu
```
```sql
-- ya da GLOB (harf duyarlı, BINARY collation ile çalışır)
EXPLAIN QUERY PLAN SELECT id FROM urun WHERE aciklama GLOB 'kablosuz*';
```
```
`--SEARCH urun USING COVERING INDEX ix_acik (aciklama>? AND aciklama<?)
```

İçerik aramasında ise hiçbir çözüm yok — FTS5'e geçmek gerekir:
```
EXPLAIN QUERY PLAN SELECT id FROM urun WHERE aciklama LIKE '%kablosuz%';
`--SCAN urun
```

#### 4.4 MySQL Davranışı [MySQL]

**GIN, GiST, BRIN, SP-GiST yoktur.** Dördü de sözdizimi hatası verir:

```
CREATE INDEX ix ON t USING gin (etiket);     → ERROR 1064 (42000): ... near 'USING gin (etiket)'
CREATE INDEX ix_gist ON t USING gist (id);   → ERROR 1064 (42000): ... near 'USING gist (id)'
CREATE INDEX ix_brin ON t USING brin (id);   → ERROR 1064 (42000): ... near 'USING brin (id)'
CREATE INDEX ix_spgist ON t USING spgist (id); → ERROR 1064 (42000): ... near 'USING spgist (id)'
```

**`USING HASH` ise sinsi bir tuzak** — sözdizimi konumu farklı (sütun listesinden *sonra*) ve InnoDB'de **sessizce yoksayılır**:

```sql
CREATE INDEX ix_h ON urun (ad) USING HASH;   -- hata YOK
SHOW INDEX FROM urun;
```
```
Table  Key_name  Index_type
urun   ix_h      BTREE            ← HASH istedin, BTREE aldın
```

`MEMORY` motorunda gerçekten HASH olur:
```sql
CREATE TABLE m (id INT, ad VARCHAR(50), INDEX (ad) USING HASH) ENGINE=MEMORY;
SELECT index_name, index_type FROM information_schema.statistics WHERE table_name='m';
```
```
INDEX_NAME  INDEX_TYPE
ad          HASH
```

Bu, [M09](M09_veri_butunlugu.md) §4.4b'deki `ON DELETE SET DEFAULT` tuzağıyla **aynı sınıftır**: sözdizimi kabul edilir, semantik uygulanmaz. MySQL'de bir DDL'in hata vermemesi, istediğini elde ettiğin anlamına gelmez — `SHOW INDEX` / `SHOW CREATE TABLE` ile **doğrula**.

**MySQL'in karşılıkları:**

| PostgreSQL | MySQL karşılığı | Sınırı |
|---|---|---|
| GIN + `tsvector` | `FULLTEXT INDEX` + `MATCH ... AGAINST` | yalnız metin; dizi/jsonb yok |
| GIN + `gin_trgm_ops` | **yok** — `LIKE '%..%'` tam tarama | — |
| GiST (geometri) | `SPATIAL INDEX` (R-tree) | yalnız uzamsal tipler |
| GIN + `jsonb` | **yok** — generated column + B-tree | yol başına bir sütun |
| BRIN | **yok** | — |

```sql
CREATE FULLTEXT INDEX ft_aciklama ON urun (aciklama);
SELECT id, ad FROM urun WHERE MATCH(aciklama) AGAINST('kablosuz' IN NATURAL LANGUAGE MODE);
```
```
id  ad
1   urun_1
```

`LIKE '%...%'` için hiçbir index yolu yok:
```
EXPLAIN SELECT id FROM urun WHERE aciklama LIKE '%kablosuz%';
         type: ALL
possible_keys: NULL
          key: NULL
        Extra: Using where          ← tam tarama
```

**JSON sütununa doğrudan index kurulamaz** — açık ve yararlı bir hata mesajıyla reddedilir:
```sql
CREATE INDEX ix_json ON urun (ozellikler);
```
```
ERROR 3152 (42000): JSON column 'ozellikler' supports indexing only via
generated columns on a specified JSON path.
```
Yol: her aranacak JSON yolu için ayrı bir generated column:
```sql
ALTER TABLE urun ADD COLUMN renk VARCHAR(20) AS (ozellikler->>'$.renk') STORED,
                 ADD INDEX ix_renk (renk);
SHOW INDEX FROM urun;
```
```
Table Key_name    Column_name Index_type
urun  PRIMARY     id          BTREE
urun  ix_renk     renk        BTREE
urun  ft_aciklama aciklama    FULLTEXT
```
PostgreSQL'de tek bir GIN index'i **tüm** JSON yollarına hizmet ederken (§5 Örnek 4), MySQL'de her yol için ayrı sütun + ayrı index gerekir. Şema esnekliği açısından temel bir fark.

#### 4.5 Motor karşılaştırma tablosu

| Yetenek | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| Index tipi sözdizimi | `USING btree/hash/gin/gist/brin/spgist` | **yok** (tek tip: B-tree) | `USING BTREE/HASH` (konum: sütundan sonra) |
| Hash index | ✅ gerçek | ❌ | ⚠️ InnoDB'de **sessizce BTREE**; MEMORY'de gerçek |
| Dizi kapsama (`@>`) | ✅ GIN | ❌ | ❌ |
| `jsonb` index | ✅ GIN (tüm yollar) | ❌ | ⚠️ generated column + B-tree (yol başına) |
| Tam metin | ✅ GIN + `tsvector` | ✅ FTS5 (sanal tablo) | ✅ `FULLTEXT` |
| `LIKE '%..%'` index'i | ✅ `gin_trgm_ops` | ❌ | ❌ |
| `LIKE 'onek%'` index'i | ✅ (`text_pattern_ops` ile `Index Cond`) | ⚠️ `COLLATE NOCASE` veya `GLOB` şart | ✅ |
| Benzerlik / KNN (`<->`) | ✅ `gist_trgm_ops` | ❌ | ❌ |
| Aralık çakışması (`&&`) | ✅ GiST | ❌ | ❌ |
| Uzamsal | ✅ GiST/SP-GiST (PostGIS) | ✅ R-Tree modülü | ✅ `SPATIAL` (R-tree) |
| Blok özeti (BRIN) | ✅ | ❌ | ❌ |
| Opclass seçimi | ✅ (davranışı değiştirir) | ❌ | ❌ |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

Tezgah: izole `test_m10b` şeması — 1 000 000 satır `siparis` (BRIN deneyi için) ve 200 000 satır `urun` (dizi + `jsonb` + metin). Tüm ölçümler `SET jit = off`. **Kurulum:** `psql -d sql_egitim -f seed/tezgah/m10b.sql`, sonra oturumda `SET search_path = test_m10b, egitim, public;` (öneksiz tablolar oradan okunur). Betik metin içeriklerini formülle yeniden kurar; oranlar aynıdır ama buffer/süre sayıları metindekinden farklı çıkabilir.

`urun` tezgahının yapısı:
```
 id |        etiketler        |                           ozellikler                           |                  aciklama
----+-------------------------+----------------------------------------------------------------+---------------------------------------------
  1 | {kitap,roman,indirimli} | {"renk": "mavi", "stok": {"adet": 1, "depo": 1}, "agirlik": 2} | Bu urun hafif bir alet olup sarjli calisir.
```

#### Örnek 1: B-tree diziyi indeksler ama `@>`'ye hizmet etmez

Modülün açılış kanıtı. Önce index'siz:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE etiketler @> ARRAY['indirimli'];
```
```
 Finalize Aggregate  (cost=8402.62..8402.63 rows=1 width=8) (actual time=13.837..15.230 rows=1 loops=1)
   Buffers: shared hit=2845 read=3776
   ->  Parallel Seq Scan on urun  (cost=0.00..7313.67 rows=35495 width=0) (actual time=0.161..11.394 rows=28572 loops=3)
         Filter: (etiketler @> '{indirimli}'::text[])
         Rows Removed by Filter: 38095
 Execution Time: 15.272 ms
```

Şimdi **B-tree kuruyorum** — hata vermez, kurulur:

```sql
CREATE INDEX btree_etiket ON urun (etiketler);
ANALYZE urun;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE etiketler @> ARRAY['indirimli'];
```
```
 Finalize Aggregate  (cost=8403.27..8403.28 rows=1 width=8) (actual time=14.078..15.682 rows=1 loops=1)
   Buffers: shared hit=3254 read=3360
   ->  Parallel Seq Scan on urun  (cost=0.00..7313.67 rows=35755 width=0) (actual time=0.112..11.385 rows=28572 loops=3)
         Filter: (etiketler @> '{indirimli}'::text[])
         Rows Removed by Filter: 38095
 Execution Time: 15.699 ms
```

**Plan Yorumu:** Plan **birebir aynı** — `Parallel Seq Scan`, aynı `Filter`, aynı buffer mertebesi. 15 MB'lık bir index kuruldu, hiçbir sorguya hizmet etmiyor, ama her `INSERT`'te güncelleniyor ([M10a](M10a_btree_secim_stratejisi.md) §9.4: saf zarar). Sebep §3.1: `@>` operatörü `btree` opclass'ında yok.

```
 indexrelname | boyut
--------------+--------
 btree_etiket | 15 MB      ← işe yaramayan index
 gin_etiket   | 712 kB     ← işini yapan index (21× küçük)
```

**Ders:** `CREATE INDEX`'in hata vermemesi, index'in işe yarayacağı anlamına gelmez. Doğrulama tek yoldan geçer: `EXPLAIN`'de index adının **`Index Cond`** satırında görünmesi.

#### Örnek 2: GIN — dizi kapsama ve kesişim

```sql
CREATE INDEX gin_etiket ON urun USING gin (etiketler);
```

Etiket dağılımı (seçicilik kararının verisi):
```
   etiket   | count | pct
------------+-------+------
 indirimli  | 85715 | 42.9
 elektronik | 57143 | 28.6
 kitap      | 57143 | 28.6
 giyim      | 28572 | 14.3
 ...        | 28571 | 14.3
```

**Çoklu öğe kapsama (`@>` — hepsi):**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE etiketler @> ARRAY['elektronik','indirimli'];
```
```
 Aggregate  (cost=6844.18..6844.19 rows=1 width=8) (actual time=8.148..8.149 rows=1 loops=1)
   Buffers: shared hit=6277
   ->  Bitmap Heap Scan on urun  (cost=200.69..6782.27 rows=24766 width=0) (actual time=3.548..7.309 rows=28572 loops=1)
         Recheck Cond: (etiketler @> '{elektronik,indirimli}'::text[])
         Heap Blocks: exact=6244
         ->  Bitmap Index Scan on gin_etiket  (cost=0.00..194.50 rows=24766 width=0) (actual time=3.022..3.022 rows=28572 loops=1)
               Index Cond: (etiketler @> '{elektronik,indirimli}'::text[])
               Buffers: shared hit=33
 Execution Time: 8.162 ms
```

**Kesişim (`&&` — herhangi biri):**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE etiketler && ARRAY['mutfak','oyuncak'];
```
```
 Bitmap Heap Scan on urun  (cost=368.29..7299.82 rows=52762 width=0) (actual time=2.925..8.897 rows=57142 loops=1)
   Recheck Cond: (etiketler && '{mutfak,oyuncak}'::text[])
   Heap Blocks: exact=6244
   ->  Bitmap Index Scan on gin_etiket  (cost=0.00..355.10 rows=52762 width=0) (actual time=2.402..2.403 rows=57142 loops=1)
         Index Cond: (etiketler && '{mutfak,oyuncak}'::text[])
         Buffers: shared hit=15
 Execution Time: 10.608 ms
```

**Plan Yorumu:** `Bitmap Index Scan on gin_etiket` — index artık `Index Cond`'da, yani gerçekten kullanılıyor. İki farklı operatör (`@>` ve `&&`) **aynı** index tarafından karşılanıyor; GIN'in posting list'leri hem kesişim hem birleşim için kullanılabiliyor. Index tarafı çok az buffer okuyor (15–33), maliyet heap tarafında.

#### Örnek 3: Doğru tip yetmez — GIN'in kaybettiği durum

[M10a](M10a_btree_secim_stratejisi.md) §3.2'nin bu modüldeki karşılığı, ve modülün en çok atlanan dersi. Aynı GIN index'i, üç farklı seçicilik. Adil karşılaştırma için `enable_bitmapscan` ile GIN bastırılıp aynı sorgu tekrar koşuldu:

| Sorgu | Eşleşen | Seçicilik | GIN ile | GIN bastırılmış | Sonuç |
|---|---|---|---|---|---|
| `@> ['sinirli_uretim']` | 40 | **%0.02** | **0.066 ms** / 4 buf | 13.837 ms / 6593 buf | **GIN 210×** |
| `@> ['mutfak']` | 28 571 | %14.3 | **7.523 ms** | 14.528 ms | GIN 1.9× |
| `@> ['indirimli']` | 85 715 | %42.9 | 18.068 ms | **15.473 ms** | **GIN YAVAŞ** |

**Kazanan uç — seyrek etiket (%0.02):**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE etiketler @> ARRAY['sinirli_uretim'];
```
```
 Aggregate  (cost=256.84..256.85 rows=1 width=8) (actual time=0.026..0.027 rows=1 loops=1)
   Buffers: shared hit=4
   ->  Bitmap Heap Scan on urun  (cost=33.59..256.69 rows=60 width=0) (actual time=0.016..0.023 rows=40 loops=1)
         Recheck Cond: (etiketler @> '{sinirli_uretim}'::text[])
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on gin_etiket  (cost=0.00..33.57 rows=60 width=0) (actual time=0.009..0.009 rows=40 loops=1)
               Buffers: shared hit=2
 Execution Time: 0.066 ms
```
`Heap Blocks: exact=2` — yalnız **2 sayfa**. 6593 buffer yerine 4.

**Kaybeden uç — yaygın etiket (%42.9):**
```
 Bitmap Heap Scan on urun  (cost=8156.24 ...) (actual time=4.390..15.406 rows=85715 loops=1)
   Heap Blocks: exact=6244
 Execution Time: 18.068 ms          ← GIN

 Parallel Seq Scan on urun  ... Rows Removed by Filter: 38095
 Execution Time: 15.473 ms          ← Seq Scan (DAHA HIZLI)
```

**Plan Yorumu:** Her üç GIN sorgusunda da `Heap Blocks: exact=6244` — yani %14 ve %43 seçicilikte **tüm sayfalara** dokunuluyor. Sebep: etiketler `id % 7` ile dağıtıldığı için her etiket her sayfada var; veri GIN açısından tamamen kümelenmemiş. %43 durumunda planner GIN'i seçti ve **yanlış seçti** (18.07 vs 15.47 ms).

**Sonuç:** GIN, B-tree'nin **yapamadığı** erişimi mümkün kılar; ama mümkün kılmak hızlandırmak değildir. Karar kuralı değişmedi: index'in kazancı dokunulan sayfa sayısını azaltmasından gelir. Yaygın etiket için doğru çözüm index değil, sorgu tasarımını değiştirmektir (ek filtre, materialized view).

#### Örnek 4: `jsonb` — iki opclass, iki farklı sözleşme

```sql
CREATE INDEX gin_json      ON urun USING gin (ozellikler);                  -- jsonb_ops
CREATE INDEX gin_json_path ON urun USING gin (ozellikler jsonb_path_ops);
```
```
 indexrelname  |  boyut
---------------+---------
 gin_json      | 3216 kB
 gin_json_path | 1664 kB     ← ~2× küçük
```

**İkisi de `@>` destekler** — iç içe yol dahil:
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE ozellikler @> '{"stok":{"depo":3}}';
```
```
 Bitmap Heap Scan on urun  (cost=136.32..6616.50 rows=18814 width=0) (actual time=1.412..7.804 rows=20000 loops=1)
   Recheck Cond: (ozellikler @> '{"stok": {"depo": 3}}'::jsonb)
   Heap Blocks: exact=6244
   ->  Bitmap Index Scan on gin_json_path  (cost=0.00..131.62 rows=18814 width=0) (actual time=0.920..0.921 rows=20000 loops=1)
 Execution Time: 8.412 ms
```

**Ama `?` (anahtar var mı) operatöründe ayrışıyorlar.** Seyrek bir anahtar eklendi (40 satırda `garanti_ay`), sonra iki senaryo:

```sql
-- (A) varsayılan jsonb_ops mevcut:
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE ozellikler ? 'garanti_ay';
```
```
 Aggregate  (cost=93.93..93.94 rows=1 width=8) (actual time=0.020..0.020 rows=1 loops=1)
   Buffers: shared hit=7
   ->  Bitmap Heap Scan on urun  (cost=17.02..93.88 rows=20 width=0) (actual time=0.011..0.017 rows=40 loops=1)
         Recheck Cond: (ozellikler ? 'garanti_ay'::text)
         Heap Blocks: exact=4
         ->  Bitmap Index Scan on gin_json  (cost=0.00..17.02 rows=20 width=0) (actual time=0.006..0.006 rows=40 loops=1)
 Execution Time: 0.030 ms
```
```sql
-- (B) yalnız jsonb_path_ops mevcut:
```
```
 Finalize Aggregate  (cost=8288.90..8288.91 rows=1 width=8) (actual time=9.062..10.883 rows=1 loops=1)
   Buffers: shared hit=6247
   ->  Parallel Seq Scan on urun  (cost=0.00..7288.69 rows=8 width=0) (actual time=7.327..7.330 rows=13 loops=3)
         Filter: (ozellikler ? 'garanti_ay'::text)
 Execution Time: 10.905 ms
```
```sql
-- (C) jsonb_path_ops + @> ile aynı veri:
```
```
 Bitmap Heap Scan on urun  (cost=12.90..89.76 rows=20 width=0) (actual time=0.014..0.022 rows=40 loops=1)
   Recheck Cond: (ozellikler @> '{"garanti_ay": 24}'::jsonb)
   Heap Blocks: exact=4
   ->  Bitmap Index Scan on gin_json_path  (cost=0.00..12.90 rows=20 width=0) (actual time=0.009..0.009 rows=40 loops=1)
 Execution Time: 0.037 ms
```

**Plan Yorumu — opclass bir performans ayarı değil, yetenek sözleşmesi:**

| | `jsonb_ops` (varsayılan) | `jsonb_path_ops` |
|---|---|---|
| Boyut | 3216 kB | **1664 kB** |
| `@>` | ✅ | ✅ |
| `?`, `?|`, `?&` (anahtar varlığı) | ✅ 0.030 ms | ❌ **Seq Scan, 10.905 ms** |
| Nasıl çalışır | her anahtar ve her değer ayrı girdi | yalnız **yol hash'i** |

**Karar:** Sorgularınız yalnız `@>` kullanıyorsa `jsonb_path_ops` seçin — yarı boyut, aynı hız. `?` ile anahtar varlığı kontrol ediyorsanız varsayılanı kullanın. İkisini birlikte kurmak da geçerli bir strateji (farklı sorgular farklı index kullanır) ama yazma maliyeti iki katına çıkar.

#### Örnek 5: GiST — [M09](M09_veri_butunlugu.md)'un `EXCLUDE`'unun altındaki index

[M09](M09_veri_butunlugu.md) §5 Örnek 8'de `EXCLUDE USING gist (oda_id WITH =, aralik WITH &&)` yazmış, "gist"i açıklamadan geçmiştik. Borç ödeniyor.

100 000 satırlık rezervasyon tablosu, `tsrange` sütunu. **Index'siz:**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM rezervasyon
 WHERE zaman && tsrange('2026-03-01 10:00','2026-03-01 12:00');
```
```
 Seq Scan on rezervasyon  (cost=0.00..2018.00 rows=51 width=0) (actual time=0.136..8.919 rows=36 loops=1)
   Filter: (zaman && '["2026-03-01 10:00:00","2026-03-01 12:00:00")'::tsrange)
   Rows Removed by Filter: 99964
   Buffers: shared hit=768
 Execution Time: 8.944 ms
```

**B-tree denemesi** (range tipine B-tree kurulabilir):
```
 Seq Scan on rezervasyon  (cost=0.00..2018.00 rows=48 width=0) (actual time=0.126..8.665 rows=36 loops=1)
   Filter: (zaman && '["2026-03-01 10:00:00","2026-03-01 12:00:00")'::tsrange)
   Buffers: shared hit=768
 Execution Time: 8.689 ms
```
Örnek 1'in tekrarı: kuruldu, kullanılmadı — `&&` btree opclass'ında yok.

**GiST:**
```sql
CREATE INDEX gist_zaman ON rezervasyon USING gist (zaman);
```
```
 Aggregate  (cost=158.49..158.50 rows=1 width=8) (actual time=0.061..0.061 rows=1 loops=1)
   Buffers: shared hit=15
   ->  Bitmap Heap Scan on rezervasyon  (cost=4.65..158.37 rows=48 width=0) (actual time=0.046..0.058 rows=36 loops=1)
         Recheck Cond: (zaman && '["2026-03-01 10:00:00","2026-03-01 12:00:00")'::tsrange)
         Heap Blocks: exact=12
         ->  Bitmap Index Scan on gist_zaman  (cost=0.00..4.64 rows=48 width=0) (actual time=0.041..0.041 rows=36 loops=1)
               Buffers: shared hit=3
 Execution Time: 0.075 ms
```

**768 buffer → 15, 8.944 ms → 0.075 ms (~51× buffer, ~119× süre).**

**Ve [M09](M09_veri_butunlugu.md) halkası kapanıyor** — `EXCLUDE` constraint'inin arkasında ne var:
```sql
CREATE TABLE rez_excl (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, oda_id int NOT NULL,
                       zaman tsrange NOT NULL, EXCLUDE USING gist (oda_id WITH =, zaman WITH &&));
```
```
        indexrelname        | index_tipi |   boyut
----------------------------+------------+------------
 rez_excl_oda_id_zaman_excl | gist       | 8192 bytes    ← EXCLUDE = GiST index
 rez_excl_pkey              | btree      | 8192 bytes
 gist_zaman                 | gist       | 5544 kB
```

[M09](M09_veri_butunlugu.md)'daki çakışma kontrolünü mümkün kılan şey buydu: `EXCLUDE` bir GiST index'i kurar ve her `INSERT`'te "bu aralıkla çakışan var mı?" sorusunu o index üzerinden sorar. `btree_gist` extension'ı da bu yüzden gerekiyordu — `oda_id` gibi skaler bir sütunu GiST index'ine sokmak için.

#### Örnek 6: BRIN — 24 kB'ın 21 MB'ı yenmesi, ve rollerin takas olması

Modülün merkez deneyi. Tezgahın correlation değerleri:
```
  attname   | n_distinct | correlation
------------+------------+-------------
 id         |         -1 |      1.0000     ← fiziksel olarak SIRALI
 tarih      |        730 |      0.0025     ← neredeyse rastgele
```

**Boyut karşılaştırması (1M satır):**
```sql
CREATE INDEX brin_id    ON siparis USING brin (id);
CREATE INDEX brin_tarih ON siparis USING brin (tarih);
CREATE INDEX btree_id   ON siparis (id);
```
```
 indexrelname | boyut | sayfa
--------------+-------+-------
 btree_id     | 21 MB |  2745
 brin_id      | 24 kB |     3      ← 900× küçük
 brin_tarih   | 24 kB |     3
```

**A) BRIN, `correlation = 1.0` olan sütunda:**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM siparis WHERE id BETWEEN 500000 AND 510000;
```
```
 Aggregate  (cost=6738.89..6738.90 rows=1 width=8) (actual time=4.766..4.767 rows=1 loops=1)
   Buffers: shared hit=8 read=256
   ->  Bitmap Heap Scan on siparis  (cost=14.47..6714.47 rows=9765 width=0) (actual time=1.905..4.387 rows=10001 loops=1)
         Recheck Cond: ((id >= 500000) AND (id <= 510000))
         Rows Removed by Index Recheck: 30191
         Heap Blocks: lossy=256
         ->  Bitmap Index Scan on brin_id  (cost=0.00..12.03 rows=20000 width=0) (actual time=0.023..0.023 rows=2560 loops=1)
               Buffers: shared hit=8
 Execution Time: 4.789 ms
```

**B) BRIN, `correlation = 0.0025` olan sütunda — aynı index tipi, aynı sorgu şekli:**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM siparis WHERE tarih BETWEEN '2024-06-01' AND '2024-06-07';
```
```
 Finalize Aggregate  (cost=13660.39..13660.40 rows=1 width=8) (actual time=20.550..22.920 rows=1 loops=1)
   Buffers: shared hit=3200 read=3200
   ->  Parallel Seq Scan on siparis  (cost=0.00..12650.00 rows=4068 width=0) (actual time=0.030..17.983 rows=3197 loops=3)
         Filter: ((tarih >= '2024-06-01'::date) AND (tarih <= '2024-06-07'::date))
         Rows Removed by Filter: 330137
 Execution Time: 22.951 ms
```
**BRIN hiç kullanılmadı.** Planner doğru karar verdi: correlation ≈ 0 olduğu için her blok aralığının min/max'ı tüm tarih aralığını kapsıyor, elenecek blok yok.

**Şimdi tabloyu `tarih`'e göre fiziksel olarak sıralıyorum — index'lere ve sorgulara dokunmuyorum:**
```sql
CREATE INDEX btree_tarih ON siparis (tarih);
CLUSTER siparis USING btree_tarih;
ANALYZE siparis;
```
```
 attname | correlation_yeni
---------+------------------
 id      |           0.0008     ← 1.0000'den düştü
 tarih   |           1.0000     ← 0.0025'ten yükseldi
```

**Aynı iki sorgu, aynı iki BRIN index'i:**
```
--- tarih sorgusu (önce Seq Scan idi):
 Aggregate  (cost=6708.35..6708.36 rows=1 width=8) (actual time=1.748..1.748 rows=1 loops=1)
   Buffers: shared hit=8 read=128
   ->  Bitmap Heap Scan on siparis  (actual time=0.511..1.440 rows=9590 loops=1)
         Heap Blocks: lossy=128
         ->  Bitmap Index Scan on brin_tarih  (actual time=0.028..0.028 rows=1280 loops=1)
 Execution Time: 1.767 ms                                     ← 22.951 → 1.767 ms

--- id sorgusu (önce BRIN kullanıyordu):
 Finalize Aggregate  (cost=13630.31..13630.32 rows=1 width=8) (actual time=13.606..15.436 rows=1 loops=1)
   ->  Parallel Seq Scan on siparis  (actual time=0.086..11.654 rows=3334 loops=3)
         Filter: ((id >= 500000) AND (id <= 510000))
 Execution Time: 15.450 ms                                    ← 4.789 → 15.450 ms
```

**Plan Yorumu — modülün en önemli tablosu:**

| | `CLUSTER` öncesi | `CLUSTER BY tarih` sonrası |
|---|---|---|
| `id` correlation | **1.0000** | 0.0008 |
| `tarih` correlation | 0.0025 | **1.0000** |
| `id` sorgusu | BRIN, 264 buf, **4.789 ms** | Seq Scan, 6370 buf, 15.450 ms |
| `tarih` sorgusu | Seq Scan, 6400 buf, 22.951 ms | BRIN, 136 buf, **1.767 ms** |

Hiçbir index değişmedi, hiçbir sorgu değişmedi — yalnız **fiziksel sıra** değişti ve roller **tamamen takas oldu**. BRIN'in değeri index'in kendisinde değil, tablonun düzeninde.

**Bundan çıkan üç mühendislik sonucu:**
1. **Bir tablo yalnız BİR sütuna göre `CLUSTER` edilebilir** — ama BRIN'in istediği şey kümeleme komutu değil, **fiziksel sıra ile değer sırası arasındaki korelasyondur** (`pg_stats.correlation` ≈ ±1). Birbiriyle korele birden çok sütun (ör. artan `id` ve `INSERT` anındaki `olusturma` zaman damgası) **aynı anda** iyi BRIN olabilir. Korelasyonu olmayan bir sütunu iyi BRIN yapmak içinse tabloyu ona göre yeniden sıralamak gerekir; bu da öteki sütunların korelasyonunu bozar. Yani seçim "hangi sütun" değil, "hangi **fiziksel sıra**" sorusudur.
2. **Doğal olarak sıralı sütunlar BRIN'in ideal hedefidir:** `INSERT` sırasıyla artan zaman damgaları (log, telemetri, olay tablosu), `id`. Bu tablolarda `CLUSTER`'a bile gerek yok — veri zaten sıralı gelir.
3. **`Heap Blocks: lossy=` BRIN'in imzasıdır.** `exact=` görüyorsan BRIN değil başka bir index çalışıyor. `Rows Removed by Index Recheck: 30191` satırı da BRIN'in kayıplı doğasını gösterir: 10 001 satır için 40 192 satır okundu ve elendi.

#### Örnek 7: `pg_trgm` — "LIKE '%...%' index kullanamaz" folkloru

[M05](M05_aggregate_group_by.md)'in "HAVING yavaştır", [M07](M07_cte.md)'nin "CTE optimizer fence'tir", [M09](M09_veri_butunlugu.md)'un "CHECK yavaşlatır" serisinin dördüncü halkası.

**Önce B-tree ile içerik araması:**
```sql
CREATE INDEX btree_ad ON urun (ad);
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE ad LIKE '%1234%';
```
```
 Finalize Aggregate  (cost=6279.37..6279.38 rows=1 width=8) (actual time=6.317..7.832 rows=1 loops=1)
   Buffers: shared hit=839
   ->  Parallel Index Only Scan using btree_ad on urun  (cost=0.42..5279.14 rows=8 width=0) (actual time=0.226..4.824 rows=47 loops=3)
         Filter: (ad ~~ '%1234%'::text)
         Rows Removed by Filter: 66620
         Heap Fetches: 1229
 Execution Time: 7.850 ms
```

**Dikkat:** index *kullanılıyor* ama `Filter:` satırında — yani tüm index taranıp satır satır eleniyor (`Index Cond` yok). Bu, "index'in işe yaraması" değildir; tablodan küçük olduğu için index'i taramak yine de daha hızlı çıkmış.

**`pg_trgm` GIN kurulunca:**
```sql
CREATE INDEX gin_trgm_ad ON urun USING gin (ad gin_trgm_ops);
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM urun WHERE ad LIKE '%1234%';
```
```
 Aggregate  (cost=98.50..98.51 rows=1 width=8) (actual time=0.120..0.121 rows=1 loops=1)
   Buffers: shared hit=32
   ->  Bitmap Heap Scan on urun  (cost=21.59..98.45 rows=20 width=0) (actual time=0.072..0.113 rows=140 loops=1)
         Recheck Cond: (ad ~~ '%1234%'::text)
         Rows Removed by Index Recheck: 1
         Heap Blocks: exact=27
         ->  Bitmap Index Scan on gin_trgm_ad  (cost=0.00..21.59 rows=20 width=0) (actual time=0.057..0.058 rows=141 loops=1)
               Index Cond: (ad ~~ '%1234%'::text)
               Buffers: shared hit=5
 Execution Time: 0.139 ms
```

**839 buffer → 32, 7.850 ms → 0.139 ms (~26× buffer, ~56× süre).** Ve kritik fark: `Index Cond: (ad ~~ '%1234%')` — predicate artık index'in **içinde**.

**Nasıl çalışır:** `pg_trgm` metni üç harflik parçalara böler. `'%1234%'` → `{123, 234}` trigramları. GIN bu trigramları içeren satırları posting list'lerden bulur, sonra `Recheck` ile gerçek `LIKE` kontrolünü yapar (`Rows Removed by Index Recheck: 1` — bir yanlış pozitif elendi).

**Önek aramasında `text_pattern_ops`:** `LIKE 'onek%'` için ayrı bir araç var. İzole ölçüm (yalnız B-tree, DB collation `C.UTF-8`):
```
--- varsayılan opclass:
 ->  Parallel Index Only Scan using btree_ad on urun (actual time=4.251..6.358 rows=37 loops=3)
       Filter: (ad ~~ 'urun_1234%'::text)
       Buffers: shared hit=70 read=769
 Execution Time: 10.442 ms

--- text_pattern_ops:
 ->  Parallel Index Only Scan using btree_ad_pat on urun (actual time=3.679..5.723 rows=37 loops=3)
       Index Cond: ((ad ~>=~ 'urun'::text) AND (ad ~<~ 'uruo'::text))     ← ARALIK oldu
       Filter: (ad ~~ 'urun_1234%'::text)
       Buffers: shared hit=69 read=769
 Execution Time: 9.615 ms
```

**Dürüst yorum:** `text_pattern_ops` predicate'i bir index aralık koşuluna çevirdi (`~>=~`/`~<~` operatörleri `Index Cond`'da göründü) — **mekanizma kanıtlandı**. Ama buffer sayısı neredeyse değişmedi (839 → 838), çünkü bu tezgahta **her satırın `ad` değeri `urun_` ile başlıyor**; aralık tüm index'i kapsıyor. Yani kazanç bu veriyle **ölçülemedi**. Gerçek kazanç, önekin gerçekten seçici olduğu veride görülür. Bu, test verisi tasarımının ölçümü nasıl geçersizleştirebileceğine dair bir örnek — mekanizmayı raporluyorum, uydurma bir hızlanma sayısı raporlamıyorum.

#### Örnek 8: GIN mi GiST mi — benzerlik ve KNN sıralaması

`pg_trgm` iki opclass sunar. Aralarındaki fark GIN ile GiST'in temel farkıdır (§3.2).

**Benzerlik operatörü `%` — GIN ile:**
```sql
-- yalnız gin_trgm_ad mevcut
EXPLAIN (ANALYZE, BUFFERS) SELECT ad FROM urun WHERE ad % 'urun_12345';
```
```
 Seq Scan on urun  (cost=0.00..8747.00 rows=133333 width=11) (actual time=0.009..178.420 rows=121594 loops=1)
   Filter: (ad % 'urun_12345'::text)
   Rows Removed by Filter: 78406
   Buffers: shared hit=6247
 Execution Time: 181.237 ms
```
Index kullanılmadı — ama sebep yetenek değil **seçicilik**: `%` operatörünün varsayılan eşiği (`pg_trgm.similarity_threshold = 0.3`) 121 594 satırı (%61) eşleştirdi. Planner haklı.

**KNN sıralaması `<->` — GIN ile:**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT ad FROM urun ORDER BY ad <-> 'urun_12345' LIMIT 5;
```
```
 Limit  (cost=9672.82..9673.40 rows=5 width=15) (actual time=74.288..76.310 rows=5 loops=1)
   Buffers: shared hit=6365
   ->  Gather Merge  ...
         ->  Sort  (cost=8672.80..8881.13 rows=83333 width=15) (actual time=71.758..71.759 rows=4 loops=3)
               Sort Key: ((ad <-> 'urun_12345'::text))
               Sort Method: top-N heapsort  Memory: 25kB
               ->  Parallel Seq Scan on urun  (actual time=0.015..64.694 rows=66667 loops=3)
 Execution Time: 76.345 ms
```
GIN mesafeye göre sıralayamaz (§3.2: posting list'ler satır kimliğine göre sıralı) → tüm tablo okunup sıralanıyor.

**Aynı sorgu, GiST trgm ile:**
```sql
CREATE INDEX gist_trgm_ad ON urun USING gist (ad gist_trgm_ops);
EXPLAIN (ANALYZE, BUFFERS) SELECT ad FROM urun ORDER BY ad <-> 'urun_12345' LIMIT 5;
```
```
 Limit  (cost=0.28..1.20 rows=5 width=15) (actual time=0.593..12.684 rows=5 loops=1)
   Buffers: shared hit=1351
   ->  Index Scan using gist_trgm_ad on urun  (cost=0.28..36820.28 rows=200000 width=15) (actual time=0.592..12.681 rows=5 loops=1)
         Order By: (ad <-> 'urun_12345'::text)
         Buffers: shared hit=1351
 Execution Time: 12.965 ms
```
```sql
SELECT ad, round((ad <-> 'urun_12345')::numeric,4) AS uzaklik FROM urun ORDER BY ad <-> 'urun_12345' LIMIT 5;
-- Not: dort komsu AYNI uzaklikta (0.2308); esitler arasindaki sira tanimsizdir ve
-- calistirmadan calistirmaya degisebilir. Deterministik sonuc icin: ORDER BY ad <-> 'urun_12345', ad
```
```
     ad      | uzaklik
-------------+---------
 urun_12345  |  0.0000
 urun_123451 |  0.2308
 urun_122345 |  0.2308
 urun_123453 |  0.2308
 urun_123455 |  0.2308
```

**Plan Yorumu:** `Order By: (ad <-> ...)` — sıralama **index'in içinde** yapılıyor, `Sort` düğümü yok. 76.345 ms → 12.965 ms (~5.9×), ve `Sort` tamamen ortadan kalktı. Bu, GiST'in GIN'de olmayan yeteneğidir: **mesafe sıralı tarama (KNN search)**.

**Karar tablosu — `pg_trgm` için hangi opclass:**

| İhtiyaç | Opclass | Kanıt |
|---|---|---|
| `LIKE '%..%'`, `~` regex | `gin_trgm_ops` | Örnek 7: 56× |
| "Şunu mu demek istediniz?" (`<->` ile sıralı ilk N) | `gist_trgm_ops` | Örnek 8: 5.9×, `Sort` kalktı |
| Her ikisi | ikisini birlikte kur | yazma maliyeti iki kat |

#### Örnek 9: Hash index — neden neredeyse hiç doğru cevap değil

```sql
DROP INDEX IF EXISTS btree_ad, btree_ad_pat, gin_trgm_ad, gist_trgm_ad;   -- önceki örneklerin index'leri
CREATE INDEX hash_ad  ON urun USING hash (ad);
CREATE INDEX btree_ad ON urun (ad);
```
```
 indexrelname |  boyut
--------------+---------
 btree_ad     | 6184 kB
 hash_ad      | 6576 kB      ← hash DAHA BÜYÜK
```

**Eşitlikte hash kazanıyor** (ikisi de mevcutken planner hash'i seçti):
```
 ->  Index Scan using hash_ad on urun  (cost=0.00..8.02 rows=1 width=0) (actual time=0.010..0.010 rows=1 loops=1)
       Index Cond: (ad = 'urun_12345'::text)
       Buffers: shared hit=3
 Execution Time: 0.020 ms
```
(B-tree'nin aynı sorgudaki maliyeti `0.42..8.44`; hash `0.00..8.02` — marjinal fark, hash'in ağaç yüksekliği olmadığı için başlangıç maliyeti sıfır.)

**Ama aralık ve sıralamada tamamen çaresiz:**
```sql
-- (c) aralık:
EXPLAIN (ANALYZE) SELECT count(*) FROM urun WHERE ad > 'urun_12345' AND ad < 'urun_12400';
```
```
 ->  Parallel Seq Scan on urun  (cost=0.00..7497.00 rows=399 width=0) (actual time=1.609..5.208 rows=204 loops=3)
       Filter: ((ad > 'urun_12345'::text) AND (ad < 'urun_12400'::text))
 Execution Time: 8.297 ms
```
```sql
-- (d) sıralama:
EXPLAIN (ANALYZE) SELECT ad FROM urun ORDER BY ad LIMIT 5;
```
```
 ->  Sort  (cost=8464.46..8672.80 rows=83333 width=11) (actual time=7.178..7.182 rows=5 loops=3)
       Sort Key: ad
       ->  Parallel Seq Scan on urun  (cost=0.00..7080.33 rows=83333 width=11)
 Execution Time: 10.115 ms
```

**Yorum:** Hash index eşitlikte B-tree'ye marjinal üstün, ama **daha büyük** ve aralık/sıralama yapamıyor. B-tree ikisini de yapıyor. Dolayısıyla hash'in savunulabilir tek senaryosu: sütun **çok uzun** (B-tree'nin 2704 baytlık anahtar sınırını aşan metinler) ve sorgu **yalnızca** eşitlik. Bu, gerçek şemalarda nadirdir. **PostgreSQL 10 öncesinde hash index WAL'a yazılmıyordu** (crash'te bozulurdu) — bu tarihsel kusur giderilmiş olsa da "hash kullanma" refleksi haklı sebeple yerleşmiştir.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

§3.1'in tamamı tek bir katalog sorgusunda görülebilir. **Aynı opclass adı, aynı veri tipi, farklı operatör kümesi:**

```bash
psql -d sql_egitim -c "
SELECT am.amname AS erisim_metodu, opc.opcname AS opclass,
       string_agg(DISTINCT o.oprname, ' ' ORDER BY o.oprname) AS destekledigi_operatorler
FROM pg_opclass opc
JOIN pg_am am      ON am.oid  = opc.opcmethod
JOIN pg_opfamily f ON f.oid   = opc.opcfamily
JOIN pg_amop amop  ON amop.amopfamily = f.oid
JOIN pg_operator o ON o.oid   = amop.amopopr
WHERE opc.opcname = 'array_ops'
GROUP BY am.amname, opc.opcname ORDER BY am.amname;"
```

**Gerçek çıktı:**
```
 erisim_metodu |  opclass  | destekledigi_operatorler
---------------+-----------+--------------------------
 btree         | array_ops | < <= = > >=
 gin           | array_ops | && <@ = @>
 hash          | array_ops | =
```

**Gözlemle:** Üç erişim metodunun da `array_ops` adında bir opclass'ı var ve üçü de aynı tipe (`anyarray`) uygulanıyor — **bu yüzden `CREATE INDEX ON urun (etiketler)` hata vermez** (§5 Örnek 1). Ama operatör kümeleri farklı: `@>` **yalnız `gin`** satırında. İşte o index'in kurulup da çalışmamasının tek cümlelik açıklaması.

**İkinci sorgu — envanterine bak:**
```bash
psql -d sql_egitim -c "
SELECT am.amname, count(DISTINCT opc.opcname) AS opclass_sayisi
FROM pg_am am JOIN pg_opclass opc ON opc.opcmethod = am.oid
WHERE am.amtype='i' GROUP BY am.amname ORDER BY 2 DESC;"
```
[PostgreSQL] Ölçümde çıkan sıra şaşırtıcıdır (sayılar **kurulu eklentilere bağlıdır** — `btree_gist`, `pg_trgm`, `bloom` gibi eklentiler kendi opclass'larını ekler; çekirdek PG'de `bloom` satırı hiç yoktur): `brin` **72**, `btree` 44, `hash` 41, `gist` 36, `gin` 34, `spgist` 7, `bloom` 2. BRIN'in en çok opclass'a sahip olması, min/max özetinin hemen her sıralanabilir tipe uygulanabilmesindendir — ama §5 Örnek 6'da göreceğin gibi *uygulanabilir olmak* ile *işe yaramak* farklı şeylerdir.

#### SV2 — Modifiye Et & Hipotez Kur

`test_m10b` tezgahını kur (§5'in kurulum SQL'i), sonra **yazmadan tahmin et**: aşağıdaki dört sorgudan hangileri `gin_etiket` index'ini kullanır?

```sql
DROP INDEX IF EXISTS gin_etiket;   -- §5'te kurduysan
CREATE INDEX gin_etiket ON urun USING gin (etiketler);
ANALYZE urun;

SELECT count(*) FROM urun WHERE etiketler @> ARRAY['mutfak'];               -- (1)
SELECT count(*) FROM urun WHERE 'mutfak' = ANY(etiketler);                  -- (2)
SELECT count(*) FROM urun WHERE array_length(etiketler,1) = 3;              -- (3)
SELECT count(*) FROM urun WHERE etiketler[1] = 'mutfak';                    -- (4)
```

Sonra koştur. **(2) beklediğin gibi mi davrandı?** `= ANY(...)` mantıksal olarak `@>` ile eşdeğer bir soru soruyor ama operatör farklı — opclass sözleşmesi (§3.1) açısından ne anlama geliyor?

**İkinci deney:** (3) ve (4) için index kurulabilir mi? Kurulabiliyorsa hangi tip ve nasıl (ipucu: [M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 8).

Temizlik: kurduğun ek index'leri düşür.

#### SV3 — Sıfırdan Yaz

**Gereksinim:** `test_m10b.siparis` (1M satır) üzerinde `tarih` sütununa **BRIN kurup işe yaratmak.** Başlangıç durumunda `tarih` correlation'ı ≈ 0 olduğu için BRIN kullanılmayacak (§5 Örnek 6-B).

**Kısıtlar:**
1. Sorguyu değiştirme: `SELECT count(*) FROM siparis WHERE tarih BETWEEN '2024-06-01' AND '2024-06-07';`
2. B-tree kurmak **yasak** — çözüm BRIN olmalı.
3. En az iki farklı `pages_per_range` değeri dene (`WITH (pages_per_range = 32)` ve varsayılan `128`).

**Ölçmen gerekenler:** her yapılandırma için index boyutu, `Heap Blocks: lossy=` değeri, `Rows Removed by Index Recheck`, `Execution Time`.

**Doğrulama ölçütü:** `pages_per_range` küçültmek index'i büyütür ama `lossy` blok sayısını azaltır. İkisi arasındaki takası kendi sayılarınla tablo hâlinde göster ve hangi değeri neden seçtiğini yaz. `Bitmap Index Scan on brin_...` satırını göremiyorsan BRIN çalışmıyor — nedenini `pg_stats.correlation` ile açıkla.

#### SV4 — Üretim Senaryosu (ZORUNLU)

Bu modülün geçme koşulu. §11'deki mini projeyi **kendin tasarla** (§11'i okumadan başla), sonra karşılaştır.

**Senaryo:** Ürün arama altyapısı. 200 000 satırlık `urun` tablosu; sütunlar: `id`, `ad text`, `etiketler text[]`, `ozellikler jsonb`, `aciklama text`, `eklenme_tarihi date` (tablo bu sütuna göre fiziksel sıralı), `satici_id int`. Beş arama gereksinimi:

```sql
-- A1: etikete göre filtre (seyrek etiket: 'sinirli_uretim', 40 satır)
SELECT count(*) FROM urun WHERE etiketler @> ARRAY['sinirli_uretim'];

-- A2: jsonb özelliğe göre filtre (seyrek anahtar: 40 satır)
SELECT count(*) FROM urun WHERE ozellikler @> '{"garanti_ay": 24}';

-- A3: açıklama içinde metin arama (yaygın ifade: ~50 000 satır)
SELECT count(*) FROM urun WHERE aciklama LIKE '%su gecirmez%';

-- A4: tarih aralığı raporu (~8 000 satır)
SELECT count(*) FROM urun WHERE eklenme_tarihi BETWEEN '2024-06-01' AND '2024-06-30';

-- A5: satıcı bazlı nokta arama (~200 satır)
SELECT count(*) FROM urun WHERE satici_id = 500;
```

**Teslim:**
1. **Öncesi ölçüm:** beş sorgunun index'siz planı, `Buffers` + `Execution Time`.
2. **Tasarım:** her sorgu için **index tipi + gerekçe** (hangi operatör, hangi opclass, neden bu tip).
3. **Sonrası ölçüm:** aynı beş sorgu, aynı metrikler.
4. **Boyut tablosu:** her index'in tipi ve boyutu; `pg_indexes_size` / `pg_relation_size` oranı.
5. **Zorunlu savunma:** Beş index'ten **en az biri kazanmayacak.** Hangisi, neden, ve o index'i tutar mısın atar mısın? Kararını [M10a](M10a_btree_secim_stratejisi.md) §3.2 ve §5 Örnek 3'e dayandır.
6. **En iyi bayt/kazanç oranı** hangi index'te? Sayıyla göster.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — Yanlış tip index kurup "index var" sanmak

```sql
CREATE INDEX ON urun (etiketler);              -- ✗ btree; @> için işe yaramaz
CREATE INDEX ON rezervasyon (zaman);           -- ✗ btree; && için işe yaramaz
```
**Kanıt:** §5 Örnek 1 ve 5 — ikisinde de `CREATE INDEX` başarılı, plan `Seq Scan`, 15 MB boşa. **Doğrulama:** index adı `EXPLAIN`'de **`Index Cond`** satırında görünmeli. `Filter:` satırında görünmesi yetmez (§5 Örnek 7).

#### T2 — Doğru tipin kazanmayı garantilediğini sanmak

**Kanıt:** §5 Örnek 3 — GIN, %43 seçicilikte Seq Scan'den **yavaş** (18.07 vs 15.47 ms). §11 A3 — GIN trgm, %25 seçicilikte 2.5× yavaş (27.6 vs 11.1 ms) ve 10 MB.
**Kural:** [M10a](M10a_btree_secim_stratejisi.md) §3.2 bu modülde de geçerli. Tip doğruluğu ön koşul, seçicilik yeterlilik koşulu.

#### T3 — BRIN'i correlation'a bakmadan kurmak

**Kanıt:** §5 Örnek 6 — aynı BRIN, correlation 1.0'da 4.789 ms, 0.0025'te **hiç kullanılmadı** (22.951 ms Seq Scan).
**Kontrol:** `SELECT attname, correlation FROM pg_stats WHERE tablename='...'`. 0.9'un altındaysa BRIN'i kurma ya da önce `CLUSTER` yap. Ve unutma: bir tablo yalnız **bir** sütuna göre kümelenebilir.

#### T4 — `jsonb_path_ops` seçip `?` operatörü kullanmak

**Kanıt:** §5 Örnek 4 — `?` sorgusu `jsonb_path_ops` ile `Seq Scan` (10.905 ms), `jsonb_ops` ile 0.030 ms (**363×**).
**Kural:** Opclass bir performans ayarı değil **yetenek sözleşmesi**. Yarı boyut istiyorsan `?`'den vazgeçmeye hazır ol.

#### T5 — KNN sıralaması için GIN kurmak

**Kanıt:** §5 Örnek 8 — `ORDER BY ad <-> '...' LIMIT 5`: GIN ile 76.345 ms (`Sort` + Seq Scan), GiST ile 12.965 ms (`Order By` index içinde).
**Kural:** Mesafe (KNN) sıralaması **GiST** (ve PG 12+'da `point` gibi tiplerde **SP-GiST**) ile yapılır. GIN sıralama yapmaz.

#### T6 — MySQL'de `USING HASH` yazıp hash aldığını sanmak [MySQL]

**Kanıt:** §4.4 — InnoDB'de `Index_type: BTREE` döndü, hata yok.
**Sınıf:** [M09](M09_veri_butunlugu.md) §4.4b'deki `ON DELETE SET DEFAULT` ile aynı — sözdizimi kabulü ≠ semantik uygulaması. **Doğrula:** `SHOW INDEX FROM t`.

#### T7 — SQLite'ta önek `LIKE` için index bekleyip alamamak [SQLite]

**Kanıt:** §4.3 — index var, plan `SCAN`. `COLLATE NOCASE` index ya da `GLOB` ile `SEARCH ... (aciklama>? AND aciklama<?)` oldu.
**Sebep:** SQLite `LIKE` varsayılan harf duyarsız, index `BINARY` collation'da.

#### T8 — Hash index'i "daha hızlı" diye kurmak

**Kanıt:** §5 Örnek 9 — hash 6576 kB, btree 6184 kB (hash **büyük**); aralık ve `ORDER BY` için hash çaresiz.
**Kural:** B-tree eşitliği de yapar. Hash yalnız çok uzun anahtar + sadece eşitlik senaryosunda.

#### T9 — GIN'in yazma maliyetini yok saymak

Bir satır 5 etiket taşıyorsa GIN'de **5 girdi** güncellenir. [M10a](M10a_btree_secim_stratejisi.md) §9.4'te 6 B-tree index'in `INSERT`'i 15-20× yavaşlattığını ölçtük; GIN çok-değerli olduğu için satır başına maliyeti daha yüksektir. Yazma-ağır tablolarda `fastupdate` (varsayılan açık) girdileri bir bekleme listesinde toplar — bu yazmayı hızlandırır ama **okumayı yavaşlatır** ve `VACUUM`'a iş bırakır.

#### T10 — Test verisinin ölçümü geçersizleştirdiğini fark etmemek

**Kanıt:** §5 Örnek 7 — `text_pattern_ops` `Index Cond` üretti ama buffer 839→838; çünkü tezgahtaki **her** `ad` değeri `urun_` önekiyle başlıyor, aralık tüm index'i kapsıyor. Mekanizma doğru, kazanç ölçülemedi.
**Ders:** Bir ölçüm "kazanç yok" gösteriyorsa iki olasılık var: mekanizma çalışmıyor **ya da** test verisi mekanizmayı sınamıyor. İkisini ayırmadan sonuç yazma.

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 Tam metin ve trigram index'leri veriyi **açık metin** olarak saklar [PostgreSQL]

`gin_trgm_ops` bir metnin tüm üç harflik parçalarını index'e yazar. `tsvector` GIN'i tüm kökleri yazar. Yani:

```
aciklama = 'Hasta TC 12345678901, tanı: ...'
    ↓ gin_trgm_ops
index içeriği: {'Has','ast','sta',' TC','TC ',' 12','123','234','345',...}
```

Bir saldırgan tablo satırlarını okuyamasa bile **index sayfalarına** erişebilirse (dosya sistemi, yedek, WAL) içeriği yeniden kurabilir. Bu, [M10a](M10a_btree_secim_stratejisi.md) §8.1'in özel index tiplerindeki keskinleşmiş hâli: GIN trigram index'i pratikte metnin **parçalanmış bir kopyasıdır** ve şifreleme/maskeleme stratejilerini baypas eder. Hassas sütunlarda tam metin araması gerekiyorsa index ayrı bir güvenlik sınırı olarak değerlendirilmelidir.

#### 8.2 `similarity_threshold` bir bilgi sızdırma ayarıdır [PostgreSQL]

```sql
SELECT ad FROM urun WHERE ad % 'aranan_deger';
```

`pg_trgm.similarity_threshold` (varsayılan 0.3) düşürüldüğünde sorgu **benzeyen** kayıtları döndürür. Kullanıcıya açık bir arama kutusunda bu, "tam eşleşme bulunamadı ama şunlar var" davranışıdır — ve hassas veri kümesinde bir **numaralandırma (enumeration) kanalıdır**: saldırgan tam değeri bilmeden benzerlerini keşfedebilir. §5 Örnek 8'de `urun_12345` aramasının `urun_123451`, `urun_122345`, `urun_123453` döndürdüğünü gördün. Aynı davranış hasta adı, e-posta veya hesap numarası üzerinde çalışırsa kısmi bilgi tam bilgiye dönüşür.

**Savunma:** Kullanıcıya açık benzerlik aramasını yalnız hassas olmayan alanlarda kullan; eşiği yüksek tut; sonuç sayısını sınırla ve **oran limiti** uygula ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da rol/yetki modeliyle tamamlanacak).

#### 8.3 `EXCLUDE` bir güvenlik kontrolüdür — ve GiST index'e bağımlıdır

[M09](M09_veri_butunlugu.md) §5 Örnek 8'deki çakışan rezervasyon yasağı bir **iş kuralı güvenliği**dir (çift rezervasyon = gelir kaybı / hizmet ihlali). §5 Örnek 5'te bu kuralın bir **GiST index'i** tarafından uygulandığını gördük. Sonuç: o index'i düşürmek constraint'i düşürmekle **eşdeğerdir** — `DROP INDEX` denendiğinde PostgreSQL constraint'e bağlı olduğu için reddeder, ama `ALTER TABLE ... DROP CONSTRAINT` her ikisini birden kaldırır. [M09](M09_veri_butunlugu.md) §8.3'teki "constraint'i kim düşürebilir" ilkesi burada index katmanına iniyor.

#### 8.4 BRIN kayıplıdır — ama bu bir güvenlik açığı **değildir** [PostgreSQL]

`Heap Blocks: lossy=` ve `Rows Removed by Index Recheck: 30191` satırlarını görünce "index yanlış satır döndürüyor" endişesi doğabilir. Doğru değil: BRIN **aday blokları** verir, `Recheck Cond` her satırı gerçek predicate ile yeniden sınar. Yanlış pozitifler eleniyor, yanlış negatif **olamaz** (min/max özeti bir bloğu ancak kesinlikle eşleşme içermiyorsa eler). Yani sonuç kümesi her zaman doğrudur — kayıplılık performans boyutunda, doğruluk boyutunda değil. Bu ayrım önemlidir çünkü "yaklaşık index" duyan ekipler BRIN'i finansal sorgularda kullanmaktan gereksizce kaçınır.

---

### 9. PERFORMANS BOYUTU

**Tezgah uyarısı (proje kuralı):** Tüm ölçümler `SET jit = off` ile alındı; tezgah shared buffer'a sığıyor (`shared_buffers = 128 MB`). [M10a](M10a_btree_secim_stratejisi.md) §9'daki gerekçeyle index kazançları **alt sınırdır** ve yapısal göstergeler (`Index Cond` varlığı, `Heap Blocks`, `Buffers`) süreden güvenilirdir.

#### 9.1 Boyut: aynı 1M satır, altı index tipi

| Index | Tip | Boyut | Sayfa | Tabloya oran |
|---|---|---|---|---|
| `btree_id` | btree | 21 MB | 2745 | %42.9 |
| `brin_id` | brin | **24 kB** | **3** | **%0.05** |
| `gist_zaman` | gist | 5544 kB | — | — |
| `gin_trgm_acik` | gin (trgm) | 10 MB | — | — |
| `gin_json` | gin (jsonb_ops) | 3216 kB | — | — |
| `gin_json_path` | gin (jsonb_path_ops) | 1664 kB | — | — |
| `gin_etiket` | gin (dizi) | 712 kB | — | — |
| `btree_etiket` | btree (dizi — işe yaramaz) | 15 MB | — | — |
| `hash_ad` | hash | 6576 kB | — | — |
| `btree_ad` | btree | 6184 kB | — | — |

**Okunacak üç satır:**
1. **BRIN 900× küçük** (24 kB vs 21 MB) — ama yalnız correlation ≈ 1 iken çalışır.
2. **`btree_etiket` 15 MB ve hiçbir işe yaramıyor** (§5 Örnek 1) — yanlış tip, en pahalı hata.
3. **`gin_etiket` 712 kB ile aynı sütunun işini yapıyor** — doğru tip, 21× küçük.

#### 9.2 Kazanç özeti — hangi tip ne getirdi

| Erişim | Öncesi | Sonrası | Kazanç | Kaynak |
|---|---|---|---|---|
| Dizi kapsama, seyrek etiket (%0.02) | 13.837 ms / 6593 buf | **0.066 ms / 4 buf** | **~210×** | §5 Ör. 3 |
| `jsonb` `?`, doğru opclass | 10.905 ms / 6247 buf | **0.030 ms / 7 buf** | **~363×** | §5 Ör. 4 |
| Aralık çakışması (`&&`) | 8.944 ms / 768 buf | **0.075 ms / 15 buf** | **~119×** | §5 Ör. 5 |
| BRIN, correlation = 1 | 22.951 ms / 6400 buf | **1.767 ms / 136 buf** | **~13×** | §5 Ör. 6 |
| `LIKE '%..%'` (trgm) | 7.850 ms / 839 buf | **0.139 ms / 32 buf** | **~56×** | §5 Ör. 7 |
| KNN `<->` sıralaması | 76.345 ms / 6365 buf | **12.965 ms / 1351 buf** | **~5.9×** | §5 Ör. 8 |
| Dizi kapsama, yaygın etiket (%43) | 15.473 ms | 18.068 ms | **−%17 (kayıp)** | §5 Ör. 3 |
| Metin arama, yaygın ifade (%25) | 11.137 ms | 27.649 ms | **−2.5× (kayıp)** | §11 A3 |

Son iki satır tablonun en öğretici kısmıdır: **doğru tip, yanlış seçicilik = kayıp.**

#### 9.3 BRIN'in `pages_per_range` takası

BRIN'in tek ayarı, kaç sayfayı bir özet altında toplayacağıdır (varsayılan 128). §5 Örnek 6'daki ölçümlerden çıkan yapısal ilişki:

```
pages_per_range ↓  →  index boyutu ↑  ·  lossy blok sayısı ↓  ·  recheck eleme ↓
pages_per_range ↑  →  index boyutu ↓  ·  lossy blok sayısı ↑  ·  recheck eleme ↑
```

Varsayılan 128 ile ölçülen: `Heap Blocks: lossy=128` ve `Rows Removed by Index Recheck: 10506` (9590 satır için 20 096 satır okundu — yani okunanın **%52'si** boşa). Bu oran `pages_per_range` küçültülerek düşürülür, bedeli index boyutu. SV3 bu takası kendi sayılarınla ölçtürüyor.

**Dikkat:** `Rows Removed by Index Recheck` yüksek olması bir arıza değil, BRIN'in tanımı (§8.4). Ama %52 boşa okuma, sorgu çok sıksa `pages_per_range` düşürmek için gerekçedir.

#### 9.4 GIN yazma tarafı: `fastupdate` [PostgreSQL]

GIN'in okuma kazançları (§9.2: 210×, 363×) yazma tarafında bedelli. Bir satır *n* öğe taşıyorsa *n* posting list güncellenir. PostgreSQL bunu `fastupdate` (varsayılan **açık**) ile hafifletir: yeni girdiler sıralı bir **bekleme listesine** (pending list) yazılır, sonra toplu hâlde ana yapıya taşınır.

Bunun üç sonucu var ve üçü de üretimde görülür:
1. **Yazma hızlanır** — girdiler tek tek ağaca sokulmaz.
2. **Okuma yavaşlar** — her sorgu bekleme listesini de taramak zorundadır. Liste büyükse (`gin_pending_list_limit`, varsayılan 4 MB) sorgu süresi dalgalanır.
3. **`VACUUM` kritik hâle gelir** — bekleme listesini boşaltan mekanizma odur. `autovacuum` yetişemezse GIN sorguları giderek yavaşlar.

Yazma-ağır ve okuma-gecikmesine duyarlı bir iş yükünde `ALTER INDEX ... SET (fastupdate = off)` değerlendirilir: yazma yavaşlar, okuma süresi öngörülebilir olur. Bu bir takas, bir düzeltme değil.

#### 9.5 Karar matrisi — veri tipi × operatör → index tipi

Modülün pratik özeti. Sol kolondan sütununu bul, üst satırdan operatörünü bul:

| Veri / Sorgu | `=` | Aralık, `ORDER BY` | `@>` `&&` (çok değerli) | `<->` (mesafe) | `LIKE '%..%'` |
|---|---|---|---|---|---|
| `int`, `numeric`, `date` | btree | **btree** (veya sıralıysa **brin**) | — | — | — |
| `text` (kısa) | btree | btree | — | **gist_trgm** | **gin_trgm** |
| `text` (tam metin) | — | — | **gin** + `tsvector` | — | gin_trgm |
| `text[]` (dizi) | — | — | **gin** | — | — |
| `jsonb` | — | — | **gin** (`jsonb_path_ops` yalnız `@>`) | — | — |
| `tsrange`, `daterange` | btree | btree | **gist** | — (aralık tiplerinde `<->` operatörü yok) | — |
| geometri | — | — | **gist** / spgist | gist / spgist (`point`, PG 12+) | — |
| çok sütun, rastgele kombinasyon | **bloom** | — | — | — | — |

**Ve matrisin üstünde duran kural:** Bu tablo hangi index'in **mümkün** olduğunu söyler, hangisinin **kazanacağını** söylemez. Kazanç kararı her zaman seçicilik + `Heap Blocks` ölçümüyle verilir (§9.2'nin son iki satırı).

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Index tipi denetimi — hangi tipler kullanılıyor, hangileri boşa?

[M10a](M10a_btree_secim_stratejisi.md) §10.1'in tip boyutuyla genişletilmiş hâli:

```sql
SELECT i.schemaname, i.relname AS tablo, i.indexrelname AS index_adi,
       am.amname AS tip,
       pg_size_pretty(pg_relation_size(i.indexrelid)) AS boyut,
       i.idx_scan AS kullanim
FROM pg_stat_user_indexes i
JOIN pg_class c ON c.oid = i.indexrelid
JOIN pg_am am ON am.oid = c.relam
WHERE i.schemaname NOT IN ('pg_catalog','information_schema')
ORDER BY am.amname, pg_relation_size(i.indexrelid) DESC;
```

**Aranacak üç kırmızı bayrak:**
1. **`btree` + dizi/`jsonb` sütunu** → §5 Örnek 1'in hatası. Şu sorgu bunları avlar:
```sql
SELECT c.relname AS tablo, i.indexrelid::regclass AS index_adi, t.typname AS sutun_tipi
FROM pg_index i
JOIN pg_class ic ON ic.oid = i.indexrelid
JOIN pg_am am ON am.oid = ic.relam
JOIN pg_class c ON c.oid = i.indrelid
JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = (i.indkey::int2[])[0]
JOIN pg_type t ON t.oid = a.atttypid
WHERE am.amname = 'btree' AND (t.typname LIKE '\_%' OR t.typname IN ('jsonb','json','tsvector'));
```
2. **`brin` + düşük correlation** → §5 Örnek 6-B'nin durumu. `pg_stats.correlation` ile çapraz kontrol et.
3. **Aynı sütunda `gin` ve `gist`** → biri gereksiz olabilir; hangi operatörlerin kullanıldığına bak (§5 Örnek 8'in karar tablosu).

#### 10.2 Etiket / faceted arama deseni

E-ticaret filtreleme (marka + kategori + özellik) klasik GIN kullanımıdır, ama iki tuzağı var:

```sql
-- Tek GIN index'i tüm etiket kombinasyonlarına hizmet eder:
CREATE INDEX ON urun USING gin (etiketler);

SELECT * FROM urun WHERE etiketler @> ARRAY['elektronik','indirimli'];   -- AND
SELECT * FROM urun WHERE etiketler && ARRAY['mutfak','oyuncak'];         -- OR
```

**Tuzak 1 — yaygın etiketler:** §5 Örnek 3'te "indirimli" (%43) için GIN Seq Scan'den yavaştı. Üretimde bunun çözümü genellikle **ek bir seçici filtre** eklemek ve GIN'i bileşik hâle getirmektir:
```sql
CREATE EXTENSION btree_gin;
CREATE INDEX ON urun USING gin (kategori_id, etiketler);   -- btree_gin ile skaleri GIN'e sok
```
Böylece `WHERE kategori_id = 5 AND etiketler @> ARRAY['indirimli']` sorgusu tek index'te hem seçici hem çok-değerli kısmı karşılar.

**Tuzak 2 — sıralama:** Faceted arama neredeyse her zaman `ORDER BY fiyat` veya `ORDER BY populerlik` ister. GIN sıralama yapamaz (§3.2), dolayısıyla plan mutlaka bir `Sort` içerir. Çok büyük sonuç kümelerinde bu, GIN'in kazancını yer. Çözüm: sonuç kümesini önce daralt (seçici filtre), ya da sıralamayı `LIMIT` ile birlikte materialized bir yapıya taşı ([M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md)).

#### 10.3 Zaman serisi deseni — BRIN'in doğal yaşam alanı [PostgreSQL]

Log, telemetri, olay tablosu: satırlar **her zaman** artan zaman damgasıyla gelir, güncellenmez, aralık sorgularıyla okunur. Bu, BRIN'in tasarlandığı durumdur ve `CLUSTER` gerektirmez — veri zaten sıralı.

```sql
CREATE TABLE olay (
  id bigint GENERATED ALWAYS AS IDENTITY,
  ts timestamptz NOT NULL DEFAULT now(),
  tip text NOT NULL,
  govde jsonb
);
CREATE INDEX ON olay USING brin (ts);              -- 24 kB mertebesi
CREATE INDEX ON olay USING gin (govde jsonb_path_ops);
```

**Neden B-tree değil:** 1 milyar satırlık bir olay tablosunda `ts` üzerine B-tree ~20 GB olur; BRIN ~24 MB. Aralık sorgusu (`son 1 saat`) her ikisinde de çalışır, ama BRIN'in bakım maliyeti ve bellek baskısı üç mertebe düşüktür.

**Ne zaman B-tree gerekir:** Tek satır arama (`WHERE ts = ...`), `ORDER BY ts LIMIT 20` (BRIN sıralama yapamaz), veya `ts` üzerinde `UNIQUE`. Yaygın çözüm ikisini birlikte kullanmaktır: BRIN geniş aralık raporları için, B-tree (veya PK) nokta erişim için.

**Dikkat — `CLUSTER` kalıcı değildir:** §5 Örnek 6'da `CLUSTER` ile correlation'ı 1.0'a çıkardık. Ama sonraki `INSERT`/`UPDATE`'ler bu düzeni bozar; `CLUSTER` tekrar çalıştırılmadıkça correlation düşer (ve `CLUSTER` tabloyu `ACCESS EXCLUSIVE` kilitler — [M10a](M10a_btree_secim_stratejisi.md) §5 Örnek 10'un kilit dersi). Doğal olarak sıralı gelen veride bu sorun yoktur; sonradan sıralanan tablolarda BRIN bir bakım borcu yaratır.

#### 10.4 "Şunu mu demek istediniz?" deseni

Yazım hatasına dayanıklı arama, `pg_trgm` + GiST ile üretimde şöyle kurulur:

```sql
CREATE INDEX ON urun USING gist (ad gist_trgm_ops);

-- ilk N en benzer sonuç, index'te sıralı tarama (§5 Örnek 8: Sort düğümü YOK)
SELECT ad, ad <-> $1 AS uzaklik
FROM urun
ORDER BY ad <-> $1
LIMIT 5;
```

`<->` mesafesi `1 - similarity()` olarak tanımlıdır; 0 = birebir aynı. §5 Örnek 8'in çıktısı bu deseni doğrudan gösteriyor: `urun_12345` → 0.0000, komşular → 0.2308.

**Üretim notu:** Bu sorguya `WHERE ad % $1` eklemek cazip görünür ama genellikle **zarar** verir — `%` operatörü eşik tabanlıdır ve §5 Örnek 8'de %61 satırı eşleştirip planner'ı Seq Scan'e itti. `ORDER BY ... LIMIT` deseni tek başına yeterlidir ve GiST'in KNN yeteneğini doğrudan kullanır. Ayrıca güvenlik boyutunu hatırla (§8.2): benzerlik araması bir numaralandırma kanalı olabilir.

---

### 11. MİNİ PROJE

**Görev:** SV4'ün beş arama gereksinimini karşıla. Aşağıdaki çözüm gerçek koşumla doğrulanmıştır.

**Tezgah:** `test_m10b_proje.urun` — 200 000 satır, `eklenme_tarihi`'ne göre `CLUSTER` edilmiş:
```
    attname     |  corr
----------------+--------
 eklenme_tarihi | 1.0000     ← BRIN'in ön koşulu sağlandı
 id             | 0.0042
 satici_id      | 0.0026
```

#### Adım 1 — Öncesi ölçüm (index yok)

Beş sorgunun tamamı `Parallel Seq Scan`, her biri ~6387 buffer:

| Sorgu | Eşleşen | Plan | Süre |
|---|---|---|---|
| A1 dizi (seyrek) | 40 | `Parallel Seq Scan` | 13.501 ms |
| A2 jsonb (seyrek) | 40 | `Parallel Seq Scan` | 11.106 ms |
| A3 metin (%25) | 50 000 | `Parallel Seq Scan` | 11.137 ms |
| A4 tarih aralığı | 8 220 | `Parallel Seq Scan` | 7.253 ms |
| A5 nokta arama | 201 | `Parallel Seq Scan` | 7.074 ms |

#### Adım 2 — Tasarım: her sorguya kendi index tipi

```sql
CREATE INDEX ix_a1 ON urun USING gin  (etiketler);                  -- dizi kapsama @>
CREATE INDEX ix_a2 ON urun USING gin  (ozellikler jsonb_path_ops);  -- jsonb yol @>
CREATE INDEX ix_a3 ON urun USING gin  (aciklama gin_trgm_ops);      -- LIKE '%..%'
CREATE INDEX ix_a4 ON urun USING brin (eklenme_tarihi);             -- sıralı tarih aralığı
CREATE INDEX ix_a5 ON urun            (satici_id);                  -- btree nokta arama
```

| Index | Tip | Gerekçe |
|---|---|---|
| `ix_a1` | gin | `@>` operatörü btree opclass'ında yok (§5 Ör. 1). Dizi = satırda çok öğe → ters index |
| `ix_a2` | gin `jsonb_path_ops` | Yalnız `@>` kullanılıyor, `?` gerekmiyor → yarı boyut (§5 Ör. 4) |
| `ix_a3` | gin `gin_trgm_ops` | İçerik araması; btree önek dışına hizmet etmez (§5 Ör. 7) |
| `ix_a4` | **brin** | `correlation = 1.0000` → BRIN'in ön koşulu sağlanmış; B-tree 21 MB yerine 24 kB (§5 Ör. 6) |
| `ix_a5` | btree | Skaler eşitlik — B-tree'nin klasik alanı, özel tip gereksiz |

#### Adım 3 — Sonrası ölçüm

| Sorgu | Plan düğümü | Süre | Kazanç |
|---|---|---|---|
| A1 | `Bitmap Index Scan on ix_a1`, `Heap Blocks: exact=40` | **0.269 ms** | **50×** |
| A2 | `Bitmap Index Scan on ix_a2`, `Heap Blocks: exact=40` | **0.052 ms** | **214×** |
| A3 | `Bitmap Index Scan on ix_a3`, `Heap Blocks: exact=3576` | **27.649 ms** | **−2.5× (KAYIP)** |
| A4 | `Bitmap Index Scan on ix_a4`, `Heap Blocks: lossy=384` | **1.668 ms** | **4.3×** |
| A5 | `Index Only Scan using ix_a5` | **0.047 ms** | **150×** |

Gerçek plan satırları:
```
### A2
   ->  Bitmap Heap Scan on urun  (cost=12.90..86.03 rows=19 width=0) (actual time=0.016..0.041 rows=40 loops=1)
         Heap Blocks: exact=40
         ->  Bitmap Index Scan on ix_a2  (cost=0.00..12.89 rows=19 width=0) (actual time=0.008..0.008 rows=40 loops=1)
 Execution Time: 0.052 ms

### A4  (BRIN imzası: lossy)
   ->  Bitmap Heap Scan on urun  (cost=14.04..6859.55 rows=7913 width=0) (actual time=0.193..1.405 rows=8220 loops=1)
         Heap Blocks: lossy=384
         ->  Bitmap Index Scan on ix_a4  (cost=0.00..12.06 rows=8000 width=0) (actual time=0.029..0.029 rows=3840 loops=1)
 Execution Time: 1.668 ms

### A3  (kaybeden index)
   ->  Bitmap Heap Scan on urun  (cost=766.38..7773.72 rows=49627 width=0) (actual time=8.684..25.748 rows=50000 loops=1)
         Heap Blocks: exact=3576
         ->  Bitmap Index Scan on ix_a3  (cost=0.00..753.97 rows=49627 width=0) (actual time=8.424..8.424 rows=50000 loops=1)
 Execution Time: 27.649 ms
```

#### Adım 4 — Boyut tablosu

```
 indexrelname |  tip  |  boyut
--------------+-------+---------
 ix_a3        | gin   | 10 MB       ← en büyük, tek kaybeden
 ix_a2        | gin   | 1528 kB
 ix_a5        | btree | 1352 kB
 ix_a1        | gin   | 712 kB
 ix_a4        | brin  | 24 kB       ← en küçük
```
```
 tablo | indexler
-------+----------
 50 MB | 14 MB
```

#### Adım 5 — Zorunlu savunma

**Kaybeden index: `ix_a3` (GIN trgm).** Sorgu 11.137 ms'den **27.649 ms'ye çıktı** (2.5× yavaşlama) ve 10 MB yer aldı — beş index'in toplamının %71'i.

**Neden:** Tip seçimi **doğruydu** — `LIKE '%su gecirmez%'` için `gin_trgm_ops` tek seçenek. Sorun seçicilik: ifade 50 000 satırla (%25) eşleşiyor ve bu satırlar tabloya dağılmış → `Heap Blocks: exact=3576`. Index okunuyor (8.4 ms), sonra 3576 sayfa yine okunuyor. [M10a](M10a_btree_secim_stratejisi.md) §3.2 ve §5 Örnek 3'ün aynı kuralı: **doğru tip, yanlış seçicilik = kayıp.**

**Karar: atarım.** Bu sorgu için index'in getirisi negatif ve maliyeti en yüksek. Ama şartlı: eğer üretimde aranan ifadeler **seyrek** olacaksa (kullanıcılar nadir kelimeler arıyorsa) index kazanır — §5 Örnek 3'te aynı GIN, %0.02 seçicilikte 210× kazandırdı. Doğru karar `pg_stat_statements` ile **gerçek arama terimlerinin seçicilik dağılımına** bakmaktır. Ölçüm olmadan bu index bir kumar; ölçümle bir mühendislik kararı.

**En iyi bayt/kazanç oranı: `ix_a4` (BRIN).** 24 kB ile 4.3× kazanç → kilobayt başına en yüksek getiri. `ix_a2` daha büyük kazanç verdi (214×) ama 1528 kB ile, yani 64 kat daha fazla yer kaplayarak. BRIN'in bu oranı, `eklenme_tarihi`'nin `correlation = 1.0000` olmasının doğrudan sonucu; tablo `CLUSTER` edilmemiş olsaydı bu index hiç kullanılmayacaktı (§5 Örnek 6-B).

**Yan not — A1 ve A2 aynı 40 satırı buluyor ama süreleri 5× farklı** (0.269 vs 0.052 ms). İkisi de `Heap Blocks: exact=40`. Fark index tarafında: `ix_a1` (dizi GIN) `cost=33.47`, `ix_a2` (jsonb_path_ops) `cost=12.89` — `jsonb_path_ops`'un yol hash'i, dizi GIN'inin posting list taramasından daha az iş yapıyor.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M10b](../cevaplar/M10b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1 — Index var, kullanılmıyor.** Bir ekip `etiketler text[]` sütununa index kurmuş, sorgu hâlâ `Seq Scan`. Index'i `\d tablo` ile gösterip "ama index var" diyorlar. Planın hangi satırına bakıp ne söylersin? Düzeltme nedir?

**S2 — BRIN çalışmıyor.** `ts timestamptz` sütununa BRIN kurdun, 500M satırlık tabloda aralık sorgusu hâlâ `Seq Scan`. Tabloya sürekli `INSERT` geliyor ve bir de gece toplu `UPDATE` işi var. Teşhis için hangi sorguyu koşturursun, sonuca göre iki farklı çözüm yolu yaz.

**S3 — Opclass seçimi.** `jsonb` sütununda şu iki sorgu var:
```sql
SELECT * FROM t WHERE j @> '{"durum":"aktif"}';
SELECT * FROM t WHERE j ? 'iptal_sebebi';
```
Tek index kuracaksan hangi opclass? İki index kurmanın maliyeti ne? Kararını §5 Örnek 4'ün sayılarıyla gerekçelendir.

**S4 — GIN mi GiST mi.** Kullanıcı arama kutusu iki davranış istiyor: (a) yazdığı kelimeyi içeren ürünleri bul, (b) yazım hatası yaptıysa en yakın 5 ürünü öner. Hangi index(ler)i kurarsın? Tek index yeter mi? Planlarda hangi satırı görmeyi beklersin?

**S5 — Yanlış kazanç.** Bir index kurdun, sorgu **yavaşladı**. Plan doğru index'i kullanıyor ve `Index Cond` satırı var. Üç farklı olası nedeni ve her biri için teşhis sorgusunu yaz.

**S6 — Motor taşıma [PostgreSQL] → [MySQL].** PostgreSQL'de şu üç index var: `USING gin (etiketler)`, `USING gin (aciklama gin_trgm_ops)`, `USING brin (ts)`. Uygulama MySQL 8.4'e taşınacak. Her biri için MySQL'de ne yaparsın (varsa karşılığı, yoksa hangi tasarım değişikliği)? Hangi işlevsellik **tamamen** kaybedilir?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Opclass'ın ne olduğunu ve neden index tipini operatörün belirlediğini açıklayabiliyorum | ☐ Evet ☐ Hayır | |
| Yanlış tip index'i plandan teşhis edebiliyorum (`Index Cond` vs `Filter`) | ☐ Evet ☐ Hayır | |
| GIN'in ters index yapısını ve neden sıralama yapamadığını anlatabiliyorum | ☐ Evet ☐ Hayır | |
| `jsonb_ops` ile `jsonb_path_ops` arasında ölçümle seçim yapabiliyorum | ☐ Evet ☐ Hayır | |
| GiST'in KNN (`<->`) yeteneğini GIN'den ayırt edebiliyorum | ☐ Evet ☐ Hayır | |
| BRIN'in correlation bağımlılığını ölçüp `CLUSTER` ile etkinleştirebiliyorum | ☐ Evet ☐ Hayır | |
| `Heap Blocks: lossy=` ile `exact=` farkını okuyabiliyorum | ☐ Evet ☐ Hayır | |
| `LIKE '%..%'` sorgusunu indeksleyebiliyorum ve folkloru çürütebiliyorum | ☐ Evet ☐ Hayır | |
| Hash index'in neden neredeyse hiç doğru cevap olmadığını savunabiliyorum | ☐ Evet ☐ Hayır | |
| Doğru tipin kazancı garantilemediğini bir ölçümle gösterebiliyorum | ☐ Evet ☐ Hayır | |
| Karar matrisini (§9.5) kendi şemama uygulayabiliyorum | ☐ Evet ☐ Hayır | |
| Üç motorun özel index yeteneklerini ve MySQL'in sessiz `USING HASH` tuzağını biliyorum | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım: 5 sorgu, 5 tip, öncesi/sonrası, kaybeden index'in savunması | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M10b — ÖZEL İNDEX TİPLERİ: HASH / GIN / GiST / BRIN / pg_trgm
──────────────────────────────────────────────────────────────
Temel Kavram     : Index tipi sütunun TİPİNDEN değil sorgunun
                   OPERATÖRÜNDEN çıkar. Opclass bir performans ayarı
                   değil, YETENEK SÖZLEŞMESİDİR.

Anahtar Sözdizimi:
  USING gin  (etiketler)                   -- dizi @> &&
  USING gin  (j jsonb_path_ops)            -- jsonb @> (yarı boyut, ? YOK)
  USING gin  (metin gin_trgm_ops)          -- LIKE '%..%'
  USING gist (metin gist_trgm_ops)         -- KNN: ORDER BY x <-> 'q'
  USING gist (zaman)                       -- aralık && (EXCLUDE'un altındaki)
  USING brin (ts)                          -- SIRALI sütun, 24 kB
  CLUSTER t USING ix;                      -- BRIN'i etkinleştirir (kalıcı DEĞİL)

Plan imzaları    : Index Cond = index gerçekten çalışıyor
                   Filter     = index taranıyor ama hizmet etmiyor
                   lossy=     = BRIN
                   exact=     = diğer bitmap index'ler
                   Order By:  = GiST KNN (Sort düğümü YOK)

Altın Kural      : Doğru tip ön koşul, seçicilik yeterlilik koşulu.
                   Tip doğru olsa bile index KAYBEDEBİLİR.

Tuzak            : btree'yi dizi/jsonb'ye kurmak (kurulur, çalışmaz, 15 MB).
                   BRIN'i correlation'a bakmadan kurmak.
                   jsonb_path_ops seçip ? operatörü kullanmak (363× kayıp).

Ölçüm            : BRIN 24 kB vs btree 21 MB (900×) — ama corr≈1 şart
                   CLUSTER deneyi: aynı index, aynı sorgu, roller TAKAS
                   jsonb doğru opclass 363× · dizi seyrek 210×
                   && GiST 119× · LIKE '%..%' trgm 56× · KNN GiST 5.9×
                   KAYIPLAR: dizi %43 → −%17 · metin %25 → −2.5×

Motor            : PG: altı erişim metodu + opclass seçimi
                   SQLite: TEK tip (B-tree) + FTS5 sanal tablosu
                   MySQL: GIN/GiST/BRIN YOK; FULLTEXT + SPATIAL var;
                          USING HASH sessizce BTREE olur; jsonb için
                          generated column + B-tree (yol başına)
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL — Index Types:** https://www.postgresql.org/docs/17/indexes-types.html *(altı erişim metodunun resmi karşılaştırması)*
- **PostgreSQL — Operator Classes and Families:** https://www.postgresql.org/docs/17/indexes-opclass.html *(§3.1'in kaynağı)*
- **PostgreSQL — GIN Indexes:** https://www.postgresql.org/docs/17/gin.html *(§65; `fastupdate`, `gin_pending_list_limit` — §9.4'ün kaynağı)*
- **PostgreSQL — GiST Indexes:** https://www.postgresql.org/docs/17/gist.html *(§64; KNN / ordering operators)*
- **PostgreSQL — BRIN Indexes:** https://www.postgresql.org/docs/17/brin.html *(§67; `pages_per_range`, correlation — §9.3'ün kaynağı)*
- **PostgreSQL — `pg_trgm`:** https://www.postgresql.org/docs/17/pgtrgm.html *(trigram, `similarity_threshold`, `gin_trgm_ops` vs `gist_trgm_ops`)*
- **PostgreSQL — `btree_gin` / `btree_gist`:** https://www.postgresql.org/docs/17/btree-gin.html · https://www.postgresql.org/docs/17/btree-gist.html
- **PostgreSQL — `bloom`:** https://www.postgresql.org/docs/17/bloom.html
- **PostgreSQL — JSON Indexing:** https://www.postgresql.org/docs/17/datatype-json.html#JSON-INDEXING *(`jsonb_ops` vs `jsonb_path_ops` — §5 Örnek 4'ün kaynağı)*
- **PostgreSQL — `CLUSTER`:** https://www.postgresql.org/docs/17/sql-cluster.html *(kilit seviyesi ve kalıcı olmaması — §10.3)*
- **MySQL — Full-Text Search Functions:** https://dev.mysql.com/doc/refman/8.4/en/fulltext-search.html
- **MySQL — Spatial Indexes:** https://dev.mysql.com/doc/refman/8.4/en/spatial-index-optimization.html
- **MySQL — Indexing a Generated Column to Provide a JSON Column Index:** https://dev.mysql.com/doc/refman/8.4/en/create-table-secondary-indexes.html *(§4.4'teki `ERROR 3152`'nin belgelenmiş çözümü)*
- **SQLite — FTS5:** https://www.sqlite.org/fts5.html
- **SQLite — The LIKE Optimization:** https://www.sqlite.org/optoverview.html#the_like_optimization *(§4.3'teki `COLLATE NOCASE` koşulunun kaynağı)*

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M10a](M10a_btree_secim_stratejisi.md) ve [M10b](M10b_ozel_index_tipleri.md) boyunca `EXPLAIN`'i bir **araç** olarak kullandın: plan düğümüne bakıp index'in çalışıp çalışmadığını anladın, `Buffers` ile kazancı ölçtün, `Heap Blocks: lossy=` ile BRIN'i teşhis ettin. Ama hep aynı soruyu sordun: *"planner ne yaptı?"*

Bu iki modülde planner'ın **yanıldığı** iki durumla karşılaştın ve ikisini de not düşüp geçtik:

**Birincisi §5 Örnek 3.** GIN, %43 seçicilikteki sorguda seçildi ve Seq Scan'den yavaş çıktı (18.07 vs 15.47 ms). Planner "GIN daha ucuz" dedi, ölçüm tersini gösterdi. Neden? Tahmini `rows=86313`, gerçek `rows=85715` — tahmin neredeyse **kusursuzdu**. Yani hata satır tahmininde değil, **maliyet modelinde**.

**İkincisi §11 A3.** GIN trgm için planner `rows=49627` tahmin etti, gerçek `rows=50000` — yine kusursuz. Ve yine yavaşladı.

**Üçüncüsü [M10a](M10a_btree_secim_stratejisi.md) §9.2.** `random_page_cost`'u 1.0'dan 8.0'a çekerek tarama eşiğini %70'ten %30'a kaydırdın. Aynı veri, aynı sorgu, aynı index — farklı karar. Yani planner'ın kararı bir gerçek değil, bir **hesap**; ve hesabın girdileri değiştirilebilir.

**[M11](M11_query_planner_explain.md) — Query Planner + EXPLAIN ANALYZE** bu üç gözlemi konu hâline getiriyor: maliyet nasıl hesaplanır (`seq_page_cost`, `random_page_cost`, `cpu_tuple_cost` formülleri), satır tahminleri nereden gelir (`pg_statistic`, histogram, MCV listesi, `n_distinct`), tahmin ile gerçek neden ayrışır (korelasyonlu predicate'ler, `default_statistics_target`, genişletilmiş istatistikler `CREATE STATISTICS`), ve ayrıştığında ne yapılır. `EXPLAIN`'in bu modüllerde okumadığın kısımlarını da öğreneceksin: `cost=` çiftinin ilk sayısının anlamı, `loops=`, `rows` tahmininin plan ağacında nasıl yukarı doğru çarpıldığı, ve `BUFFERS` dışındaki seçenekler (`SETTINGS`, `WAL`, `VERBOSE`).

Ondan sonra sıra **[M12](M12_window_functions.md) (Window Functions)**'a geliyor — [M07](M07_cte.md)'de CTE ile, M10'da index'le kurduğun altyapının üzerine analitik sorgu katmanı. Ve §9.5'teki karar matrisi [M17](M17_performans_tuning.md)'de (Performans Tuning) tekrar karşına gelecek: orada index seçimi tek başına değil, denormalizasyon ve plan yönlendirmeyle birlikte bir bütün olarak ele alınacak.

Sıradaki: **[M11](M11_query_planner_explain.md) — Query Planner + EXPLAIN ANALYZE (Gerçek Plan Okuma)**. Ön koşulu M10'dur.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)

### ➡️ Sıradaki Modüller
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- [GIN](../kavramlar/GIN_Index.md)
- [GiST](../kavramlar/GiST_Index.md)
- [BRIN](../kavramlar/BRIN_Index.md)
- `Hash Index`
- `pg_trgm`
- `opclass`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
