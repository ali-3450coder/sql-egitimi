---
id: M09b
title: "UPSERT, MERGE ve JSON"
subtitle: "Varsa Güncelle, Yoksa Ekle — ve Yapısı Değişen Veri"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - upsert
  - merge
  - json
  - jsonb
  - dml
prereqs: ["[[M09_veri_butunlugu|M09]]", "[[M00b_veri_tipleri_ddl_dml|M00b]]", "[[M06b_set_lateral|M06b]]", "[[M10b_ozel_index_tipleri|M10b]]"]
next: ["[[M10a_btree_secim_stratejisi|M10a]]"]
kavramlar: ["ON CONFLICT", "EXCLUDED", "MERGE", "merge_action", "jsonb", "@>", "JSON_TABLE", "GIN jsonb_path_ops"]
ozet: "ON CONFLICT DO NOTHING/UPDATE (EXCLUDED, koşullu güncelleme, aynı satıra iki kez dokunma hatası); PG17 MERGE + RETURNING merge_action() + NOT MATCHED BY SOURCE; jsonb okuma, sorgulama, güncelleme, JSON_TABLE; GIN ile 200K satırda Seq Scan → Bitmap Index Scan; SQLite UPSERT ve JSON fonksiyonları."
type: modül
---

# MODÜL [M09b](M09b_upsert_merge_json.md): UPSERT, MERGE VE JSON
## Faz: Çekirdek | Motor: PostgreSQL 17 · SQLite 3.46+ · MySQL 8.4 LTS | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M09](M09_veri_butunlugu.md) (`UNIQUE`/PK — UPSERT'in dayandığı kısıt), [M00b](M00b_veri_tipleri_ddl_dml.md) (`RETURNING`), [M06b](M06b_set_lateral.md) (`LATERAL` — JSON dizilerini açmak). GIN'in iç yapısı [M10b](M10b_ozel_index_tipleri.md)'de.
- **Sonraki:** [M10a](M10a_btree_secim_stratejisi.md) (B-tree index seçimi)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m09b.sql` — `stok`, `gelen`, `tam_liste` ve 200 000 satırlık `olay` (jsonb). Örnekler **sırayla** çalıştırılmalı: `stok` tablosunun durumu bir örnekten diğerine taşınır.
- **Anahtar kavramlar:** UPSERT, `ON CONFLICT ... DO NOTHING / DO UPDATE`, `EXCLUDED`, çakışma hedefi (arbiter index), `MERGE`, `WHEN MATCHED / NOT MATCHED [BY SOURCE]`, `merge_action()`, `json` vs `jsonb`, `->`, `->>`, `#>>`, `@>`, `?`, `jsonb_set`, `||`, `-`, `jsonb_array_elements_text`, SQL/JSON path, `JSON_TABLE`, GIN `jsonb_path_ops`

> **Doğrulama durumu:** PostgreSQL çıktıları PGlite 0.3 (PostgreSQL 17.5), SQLite çıktıları `sqlite3` 3.53 ile üretildi. MySQL blokları MySQL 8.4 dokümantasyonuna dayanır; bu modül için çalıştırılmadı.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** `ON CONFLICT`'in bir `UNIQUE`/PK kısıtına dayandığını; `EXCLUDED`'ın eklenmek istenen satır olduğunu; `->` (json) ile `->>` (metin) farkını.
- **Anlar:** "Önce `SELECT`, yoksa `INSERT`" deseninin eşzamanlı yükte neden yarıştığını ve `ON CONFLICT`'in bunu nasıl atomik yaptığını.
- **Uygular:** Koşullu UPSERT, üç dallı `MERGE` ve tam senkronizasyon (`NOT MATCHED BY SOURCE`) yazar; jsonb belgelerini sorgular, açar ve günceller.
- **Analiz eder:** "cannot affect row a second time" hatasının kaynağını (kaynakta tekrarlanan anahtar) bulur; jsonb sorgusunun neden index kullanmadığını plandan okur.
- **Değerlendirir:** Bir özniteliğin jsonb'de mi sütunda mı tutulması gerektiğine karar verir.
- **Yeni durumda üretir:** Dış sistemden gelen bir listeyi idempotent biçimde tabloya senkronlayan ve sonucu raporlayan bir iş yazar.

---

### 2. NEDEN BU MODÜL VAR?

Gerçek sistemlerde veri çoğu zaman **tekrar gelir**: ödeme sağlayıcısı aynı bildirimi iki kez gönderir, gece işi yarıda kesilip yeniden başlar, bir CSV dünkü kayıtları da içerir. "Bu kayıt var mı?" diye bakıp sonra ekleyen kod, iki eşzamanlı istekte ikisinin de "yok" görmesiyle ya `duplicate key` hatası verir ya da (kısıt yoksa) çift kayıt üretir. UPSERT ve MERGE bu sorunun veritabanı tarafındaki cevabıdır.

JSON ise farklı bir soruya cevaptır: yapısı önceden bilinmeyen ya da kayıttan kayda değişen öznitelikler (ürün özellikleri, olay yükleri, harici API yanıtları). jsonb doğru yerde şemayı sadeleştirir; yanlış yerde [M08](M08_normalizasyon.md)'in çözdüğü tüm sorunları (tip yok, kısıt yok, tekrar) geri getirir. Bu modül ikisini de ölçer.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Neden "önce bak, sonra yaz" yetmez

```
Oturum A: SELECT ... WHERE sku='Z9'  → yok
Oturum B: SELECT ... WHERE sku='Z9'  → yok
Oturum A: INSERT ('Z9', ...)          → başarılı
Oturum B: INSERT ('Z9', ...)          → duplicate key (ya da kısıt yoksa ÇİFT KAYIT)
```

İki adım arasında başka bir işlem araya girebilir ([M13a](M13a_transaction_acid_izolasyon.md)). `INSERT ... ON CONFLICT` kontrolü ve yazmayı **unique index üzerinde tek adımda** yapar: çakışma varsa diğer işlemin commit'ini bekler ve sonra güncelleme dalına geçer. Bu garanti yalnız çakışma hedefi bir `UNIQUE`/PK kısıtıysa vardır — kısıt yoksa UPSERT de yoktur (Örnek 6).

#### 3.2 UPSERT ile MERGE farkı

| | `INSERT ... ON CONFLICT` | `MERGE` (SQL:2003, PG 15+) |
|---|---|---|
| Eşleştirme | Unique index üzerinden | Herhangi bir `ON` koşulu |
| Dallar | Ekle ya da güncelle/hiçbir şey | Ekle, güncelle, sil, hiçbir şey; koşullu çok dal |
| Kaynakta olmayan hedef satırlar | Göremez | `WHEN NOT MATCHED BY SOURCE` (PG 17+) |
| Eşzamanlı ekleme yarışı | Güvenli (index'te bekler) | Güvenli **değil**: iki oturum aynı anda "eşleşmedi" görüp ikisi de eklemeye çalışabilir → unique ihlali |
| Tipik kullanım | Tek satır/küçük toplu idempotent yazma | Toplu senkronizasyon, ETL |

#### 3.3 `json` vs `jsonb`

`json` metni **olduğu gibi** saklar (boşluk, anahtar sırası, tekrarlı anahtarlar). `jsonb` ayrıştırılmış ikili biçimdir: anahtarlar tekilleşir (son değer kazanır) ve sıralanır, karşılaştırma ve index mümkündür (Örnek 15). Neredeyse her zaman `jsonb`.

---

### 4. TEKNİK DERİNLİK

#### 4.1 `ON CONFLICT` sözdizimi

```
INSERT INTO t (...) VALUES (...)
ON CONFLICT (sütunlar) | ON CONSTRAINT ad
  DO NOTHING
| DO UPDATE SET s = EXCLUDED.s, ... [WHERE koşul]
[RETURNING ...]
```
`EXCLUDED` eklenmek istenen satırdır; tablo adı (`t.s`) mevcut satırdır. `DO UPDATE ... WHERE` yanlışsa satır **olduğu gibi kalır** ve `RETURNING` onu döndürmez.

#### 4.2 jsonb operatörleri

| Operatör / fonksiyon | Anlam | Örnek |
|---|---|---|
| `->` | Anahtar/indeks → jsonb | `veri->'ozellik'` |
| `->>` | Anahtar/indeks → metin | `veri->>'ad'` |
| `#>>` | Yol → metin | `veri#>>'{ozellik,ram}'` |
| `@>` | İçerir (index'lenebilir) | `veri @> '{"etiketler":["indirim"]}'` |
| `?` | Üst düzey anahtar var mı | `veri ? 'fiyat'` |
| `\|\|` | Birleştir (sağdaki kazanır) | `veri \|\| '{"stokta":true}'` |
| `-` | Anahtarı sil | `veri - 'etiketler'` |
| `jsonb_set` | Yoldaki değeri değiştir | `jsonb_set(veri, '{fiyat}', '3500')` |
| `jsonb_array_elements_text` | Diziyi satırlara aç | `LATERAL` ile |
| `jsonb_path_query_first`, `jsonb_path_exists` | SQL/JSON path | `'$.fiyat ? (@ > 3000)'` |
| `JSON_TABLE` (PG 17+) | Belgeyi satır/sütuna çevir | Örnek 13 |

#### 4.3 Motor farkları

| Konu | PostgreSQL 17 | SQLite 3.46+ | MySQL 8.4 |
|---|---|---|---|
| UPSERT | `ON CONFLICT (...) DO UPDATE`, `EXCLUDED` | `ON CONFLICT (...) DO UPDATE`, `excluded` (3.24+) | `INSERT ... ON DUPLICATE KEY UPDATE`; yeni değer için satır takma adı (`AS yeni ... yeni.adet`), eski `VALUES()` kullanımdan kalkıyor |
| Çakışma hedefi | Açık (sütun/kısıt) | Açık | **Herhangi bir** unique index — birden çok varsa hangisinin tetiklediği belirsiz |
| `REPLACE` | Yok | `INSERT OR REPLACE` = **sil + ekle** | `REPLACE INTO` = **sil + ekle** |
| `MERGE` | ✅ (15+), `RETURNING` + `merge_action()` ve `BY SOURCE` (17+) | ❌ | ❌ |
| JSON tipi | `json`, `jsonb` | Metin + JSON fonksiyonları; ikili `jsonb` (3.45+) BLOB | `JSON` (ikili) |
| Erişim | `->`, `->>`, `@>`, path | `->`, `->>` (3.38+), `json_extract`, `json_each` | `->`, `->>`, `JSON_EXTRACT`, `JSON_TABLE`, `MEMBER OF` |
| Index | GIN (`jsonb_ops`, `jsonb_path_ops`), ifade index'i | İfade index'i | Fonksiyonel index, çok değerli index ([M10b](M10b_ozel_index_tipleri.md)) |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

Başlangıç durumu (tezgâh): `stok` = A1 Kalem 10 · B2 Defter 5 · C3 Silgi 0.

#### A. UPSERT

##### Örnek 1 — Çakışma ve `DO NOTHING`

```sql
INSERT INTO stok (sku, ad, adet) VALUES ('A1','Kalem',3);     -- kasıtlı hata
```
```
ERROR:  duplicate key value violates unique constraint "stok_pkey"
```
```sql
INSERT INTO stok (sku, ad, adet) VALUES ('A1','Kalem',3), ('E5','Pergel',4)
ON CONFLICT (sku) DO NOTHING
RETURNING sku, adet;
```
```
 sku | adet
-----+------
 E5  |    4
```

**Yorum:** Düz `INSERT` tüm ifadeyi iptal eder. `DO NOTHING` çakışan satırı atlar, diğerlerini ekler; `RETURNING` yalnız **eklenenleri** gösterir. İdempotent bir "en az bir kez" teslimatı (aynı olay iki kez gelir) için en basit araç.

##### Örnek 2 — `DO UPDATE` ve `EXCLUDED`

```sql
INSERT INTO stok (sku, ad, adet, guncellendi)
VALUES ('A1','Kalem',3,'2026-02-01'), ('F6','Boya',8,'2026-02-01')
ON CONFLICT (sku) DO UPDATE
  SET adet = stok.adet + EXCLUDED.adet,
      guncellendi = EXCLUDED.guncellendi
RETURNING sku, adet, guncellendi::date, (xmax <> 0) AS guncellendi_mi;
```
```
 sku | adet | guncellendi | guncellendi_mi
-----+------+-------------+----------------
 A1  |   13 | 2026-02-01  | t
 F6  |    8 | 2026-02-01  | f
```

**Yorum:** `stok.adet` mevcut değer (10), `EXCLUDED.adet` gelen değer (3) → 13. `(xmax <> 0)` PostgreSQL'e özgü bir hiledir: güncellenen satırın yeni sürümünde `xmax` doludur ([M13b](M13b_mvcc_icten_disa.md)), yeni eklenen satırda 0 — "eklendi mi güncellendi mi?" sorusunu tek ifadede cevaplar. Belgelenmiş bir arayüz değildir; PG 17'de `MERGE ... RETURNING merge_action()` bunun resmi yoludur (Örnek 7).

##### Örnek 3 — Aynı satıra iki kez dokunmak (kasıtlı hata)

```sql
INSERT INTO stok (sku, ad, adet) VALUES ('A1','Kalem',1), ('A1','Kalem',2)
ON CONFLICT (sku) DO UPDATE SET adet = stok.adet + EXCLUDED.adet;
```
```
ERROR:  ON CONFLICT DO UPDATE command cannot affect row a second time
HINT:  Ensure that no rows proposed for insertion within the same command have duplicate constrained values.
```

**Yorum:** Tek ifade aynı hedef satırı iki kez güncelleyemez; sonuç sıraya bağlı olurdu. Dış kaynaktan gelen toplu listede aynı anahtar iki kez geçiyorsa önce **kaynakta tekilleştir**: `SELECT sku, sum(adet) ... GROUP BY sku` ya da `DISTINCT ON (sku) ... ORDER BY sku, zaman DESC` ([M06a](M06a_subquery_exists.md)).

##### Örnek 4 — Koşullu güncelleme: eski veri yenisini ezmesin

```sql
INSERT INTO stok (sku, ad, adet, guncellendi) VALUES ('A1','Kalem eski',99,'2025-12-01')
ON CONFLICT (sku) DO UPDATE
  SET ad = EXCLUDED.ad, adet = EXCLUDED.adet, guncellendi = EXCLUDED.guncellendi
  WHERE stok.guncellendi < EXCLUDED.guncellendi
RETURNING sku;
```
```
 sku
-----
(0 rows)
```
```sql
SELECT sku, ad, adet, guncellendi::date FROM stok ORDER BY sku;
```
```
 sku |   ad   | adet | guncellendi
-----+--------+------+-------------
 A1  | Kalem  |   13 | 2026-02-01
 B2  | Defter |    5 | 2026-01-01
 C3  | Silgi  |    0 | 2026-01-01
 E5  | Pergel |    4 | 2026-01-01
 F6  | Boya   |    8 | 2026-02-01
```

**Yorum:** Gelen kayıt (Aralık 2025) mevcut kayıttan (Şubat 2026) eski → `WHERE` yanlış → satır değişmedi, `RETURNING` boş. Mesajların sırasız geldiği sistemlerde (kuyruk, webhook yeniden denemesi) "son yazan kazanır" yerine "**en yeni** kazanır" kuralı bu `WHERE` ile yazılır.

##### Örnek 5 — `ON CONFLICT` bir kısıt ister (kasıtlı hata)

```sql
INSERT INTO stok (sku, ad, adet) VALUES ('A1','Kalem',1) ON CONFLICT (ad) DO NOTHING;
```
```
ERROR:  there is no unique or exclusion constraint matching the ON CONFLICT specification
```

**Yorum:** `ad` üzerinde unique index yok → PostgreSQL çakışmayı **tespit edecek bir yapı** bulamaz. UPSERT'in doğruluğu tamamen unique index'e dayanır. Kısmi unique index (`WHERE aktif`) hedeflenecekse koşul da yazılır: `ON CONFLICT (ad) WHERE aktif DO ...`.

#### B. MERGE

##### Örnek 6 — Üç dallı MERGE ve `merge_action()`

`gelen`: A1 → 7 adet · B2 → sil · D4 → yeni (Cetvel 12).

```sql
MERGE INTO stok s
USING gelen g ON s.sku = g.sku
WHEN MATCHED AND g.sil THEN DELETE
WHEN MATCHED THEN UPDATE SET adet = g.adet, guncellendi = '2026-03-01'
WHEN NOT MATCHED THEN INSERT (sku, ad, adet, guncellendi) VALUES (g.sku, g.ad, g.adet, '2026-03-01')
RETURNING merge_action() AS islem, s.sku, s.adet;
```
```
 islem  | sku | adet
--------+-----+------
 UPDATE | A1  |    7
 DELETE | B2  |    5
 INSERT | D4  |   12
```

**Yorum:** `WHEN` dalları yazılış sırasıyla denenir; ilk sağlanan dal uygulanır — `sil` dalı genel `MATCHED` dalından **önce** yazılmalı. `DELETE` satırı için `RETURNING` silinen satırın son değerini (5) gösterir. `RETURNING` ve `merge_action()` PostgreSQL 17 ile geldi.

##### Örnek 7 — Tam senkronizasyon: `NOT MATCHED BY SOURCE`

`tam_liste` tedarikçinin **güncel tam kataloğu**: A1 → 9 · D4 → 12 · G7 → yeni. Listede olmayan ürünlerin stoku 0'lanmalı.

```sql
MERGE INTO stok s
USING tam_liste t ON s.sku = t.sku
WHEN MATCHED AND s.adet IS DISTINCT FROM t.adet THEN UPDATE SET adet = t.adet
WHEN NOT MATCHED BY TARGET THEN INSERT (sku, ad, adet) VALUES (t.sku, t.ad, t.adet)
WHEN NOT MATCHED BY SOURCE THEN UPDATE SET adet = 0
RETURNING merge_action() AS islem, s.sku, s.adet;
```
```
 islem  | sku | adet
--------+-----+------
 UPDATE | A1  |    9
 INSERT | G7  |    3
 UPDATE | E5  |    0
 UPDATE | F6  |    0
 UPDATE | C3  |    0
```

**Yorum:** D4 aynı değerde olduğu için hiçbir dala girmedi (gereksiz yazma yok — `IS DISTINCT FROM` NULL'a da dayanıklı). E5, F6, C3 kaynakta yok → `BY SOURCE` dalı (C3 zaten 0'dı; dal yine de uygulandı — koşul eklemek istersen `WHEN NOT MATCHED BY SOURCE AND s.adet <> 0`). PG 17 öncesinde bu, ayrı bir `UPDATE ... WHERE NOT EXISTS (...)` gerektiriyordu. **Dikkat:** kaynak boş gelirse (`tam_liste` yüklenemedi) `BY SOURCE` dalı **tüm** stoku sıfırlar — tam senkronizasyondan önce kaynağın satır sayısını denetle (Desen 3). Satırların döndürülme sırası garanti değildir; sıra gerekiyorsa `RETURNING`'i bir CTE'ye alıp `ORDER BY` ile oku.

##### Örnek 8 — MERGE'de de "iki kez" hatası (kasıtlı hata)

```sql
CREATE TABLE gelen2 (sku text, adet integer);
INSERT INTO gelen2 VALUES ('A1',1), ('A1',2);
MERGE INTO stok s USING gelen2 g ON s.sku = g.sku
WHEN MATCHED THEN UPDATE SET adet = s.adet + g.adet;
```
```
ERROR:  MERGE command cannot affect row a second time
HINT:  Ensure that not more than one source row matches any one target row.
```

**Yorum:** Örnek 3'ün aynısı: kaynakta bir hedef satıra birden çok kaynak satırı eşleşiyor. Çözüm aynı: kaynağı `USING (SELECT sku, sum(adet) AS adet FROM gelen2 GROUP BY sku) g` ile tekilleştir.

##### Örnek 9 — SQLite UPSERT ve `REPLACE` tuzağı

```sql
-- [SQLite]
CREATE TABLE stok (sku TEXT PRIMARY KEY, ad TEXT NOT NULL, adet INTEGER NOT NULL);
INSERT INTO stok VALUES ('A1','Kalem',10), ('B2','Defter',5);
INSERT INTO stok (sku, ad, adet) VALUES ('A1','Kalem',3), ('E5','Pergel',4)
ON CONFLICT (sku) DO UPDATE SET adet = stok.adet + excluded.adet
RETURNING sku, adet;
INSERT OR REPLACE INTO stok (sku, ad) VALUES ('B2', 'Defter yeni');
INSERT OR REPLACE INTO stok (sku, ad, adet) VALUES ('B2', 'Defter yeni', 1);
SELECT * FROM stok ORDER BY sku;
```
```
sku|adet
A1|13
E5|4
Error near line 9: NOT NULL constraint failed: stok.adet
sku|ad|adet
A1|Kalem|13
B2|Defter yeni|1
E5|Pergel|4
```

**Yorum:** SQLite'ın `ON CONFLICT ... DO UPDATE` sözdizimi PostgreSQL ile neredeyse aynıdır. `INSERT OR REPLACE` ise güncelleme **değildir**: eski satırı siler, yenisini ekler. Verilmeyen sütunlar mevcut değeri korumaz, varsayılana döner (burada `adet` için varsayılan yok → hata). Silme, `ON DELETE CASCADE` FK'larını ve `DELETE` trigger'larını da tetikler. MySQL'in `REPLACE INTO`'su aynı şekilde çalışır.

##### Örnek 10 — MySQL karşılığı (çalıştırılmadı)

```sql
-- [MySQL] 8.4 — doküman tabanlı; bu modül için çalıştırılmadı
INSERT INTO stok (sku, ad, adet) VALUES ('A1','Kalem',3) AS yeni
ON DUPLICATE KEY UPDATE adet = stok.adet + yeni.adet;
```

**Yorum:** Çakışma hedefi yazılmaz: tablodaki **herhangi bir** unique index tetikleyebilir. Tabloda iki unique index varsa (PK ve e-posta) hangi çakışmanın güncellemeye yol açtığını sorgudan anlayamazsın. `MERGE` yok.

#### C. JSON

Belgeler (modül içinde kurulur):

```sql
CREATE TABLE urun_doc (id integer PRIMARY KEY, veri jsonb NOT NULL);
INSERT INTO urun_doc VALUES
 (1, '{"ad":"Laptop","fiyat":45000,"etiketler":["elektronik","indirim"],"ozellik":{"ram":16,"renk":"gri"}}'),
 (2, '{"ad":"Mont","fiyat":2800,"etiketler":["giyim"],"ozellik":{"beden":"M","renk":"siyah"}}'),
 (3, '{"ad":"Klavye","fiyat":"3500","etiketler":[],"ozellik":{"renk":"siyah","kablosuz":true}}'),
 (4, '{"ad":"Kalem","etiketler":["kirtasiye","indirim"]}');
```

##### Örnek 11 — Okuma: `->`, `->>`, yol

```sql
SELECT id, veri->'ad' AS json_ad, veri->>'ad' AS metin_ad,
       veri->'ozellik'->>'renk' AS renk, veri#>>'{ozellik,ram}' AS ram
FROM urun_doc ORDER BY id;
```
```
 id | json_ad  | metin_ad | renk  | ram
----+----------+----------+-------+-----
  1 | "Laptop" | Laptop   | gri   | 16
  2 | "Mont"   | Mont     | siyah |
  3 | "Klavye" | Klavye   | siyah |
  4 | "Kalem"  | Kalem    |       |
```

**Yorum:** `->` jsonb döndürür (tırnaklı `"Laptop"`), `->>` metin. Karşılaştırma ve birleştirmede neredeyse her zaman `->>` istenir. Olmayan anahtar hata değil **NULL**'dır — yazım hatası (`'renkk'`) sessizce NULL döner.

##### Örnek 12 — Tip kayması: belge şemasızdır

```sql
SELECT id, veri->>'fiyat' AS fiyat_metin, jsonb_typeof(veri->'fiyat') AS tip FROM urun_doc ORDER BY id;
```
```
 id | fiyat_metin |  tip
----+-------------+--------
  1 | 45000       | number
  2 | 2800        | number
  3 | 3500        | string
  4 |             |
```

**Yorum:** Klavye'nin fiyatı `"3500"` (metin), Kalem'in fiyatı hiç yok. `sum((veri->>'fiyat')::numeric)` bu veride çalışır (51300) çünkü `"3500"` sayıya çevrilebiliyor — ama `"3.500 TL"` gelseydi tüm sorgu düşerdi; jsonb'de hiçbir kısıt bunu önlemiyor. Sütun olsaydı tip bunu `INSERT` anında reddederdi ([M00b](M00b_veri_tipleri_ddl_dml.md)). Önlem: `CHECK` kısıtları (Örnek 18) ya da sık kullanılan alanları sütuna taşımak.

##### Örnek 13 — Sorgulama: `@>`, `?`, diziyi açmak, path, `JSON_TABLE`

```sql
SELECT id, veri->>'ad' AS ad FROM urun_doc WHERE veri @> '{"etiketler":["indirim"]}' ORDER BY id;
```
```
 id |  ad
----+--------
  1 | Laptop
  4 | Kalem
```
```sql
SELECT id, veri->>'ad' AS ad FROM urun_doc WHERE veri @> '{"ozellik":{"renk":"siyah"}}' ORDER BY id;
```
```
 id |   ad
----+--------
  2 | Mont
  3 | Klavye
```
```sql
SELECT id, veri->>'ad' AS ad FROM urun_doc WHERE veri ? 'fiyat' ORDER BY id;
```
```
 id |   ad
----+--------
  1 | Laptop
  2 | Mont
  3 | Klavye
```

Diziyi satırlara açıp saymak (`LEFT JOIN LATERAL ... ON true` boş dizili ürünü kaybetmemek için):
```sql
SELECT e.etiket, count(*)
FROM urun_doc u
LEFT JOIN LATERAL jsonb_array_elements_text(u.veri->'etiketler') AS e(etiket) ON true
GROUP BY e.etiket ORDER BY 2 DESC, 1;
```
```
   etiket   | count
------------+-------
 indirim    |     2
 elektronik |     1
 giyim      |     1
 kirtasiye  |     1
            |     1
```

SQL/JSON path ve `JSON_TABLE` (PG 17):
```sql
SELECT id, jsonb_path_query_first(veri, '$.ozellik.renk') AS renk,
       jsonb_path_exists(veri, '$.fiyat ? (@ > 3000)') AS pahali
FROM urun_doc ORDER BY id;
```
```
 id |  renk   | pahali
----+---------+--------
  1 | "gri"   | t
  2 | "siyah" | f
  3 | "siyah" | f
  4 |         | f
```
```sql
SELECT j.* FROM urun_doc,
  JSON_TABLE(veri, '$' COLUMNS (
    ad    text    PATH '$.ad',
    fiyat numeric PATH '$.fiyat',
    renk  text    PATH '$.ozellik.renk' DEFAULT 'yok' ON EMPTY)) AS j
ORDER BY 1;
```
```
   ad   | fiyat | renk
--------+-------+-------
 Kalem  |       | yok
 Klavye |  3500 | siyah
 Laptop | 45000 | gri
 Mont   |  2800 | siyah
```

**Yorum:** `@>` "içerir" demektir ve iç içe yapılarda da çalışır; GIN index'i kullanabilen operatör budur (Örnek 16). Boş dizili Klavye `LEFT JOIN LATERAL` ile NULL etiketli bir satır olarak kaldı (`CROSS JOIN LATERAL` onu düşürürdü). Path ifadesinde Klavye'nin `"3500"` metni `@ > 3000` karşılaştırmasında **eşleşmedi** (metin ≠ sayı; Örnek 12'nin tip kayması yine). `JSON_TABLE` belgeyi ilişkisel bir satıra çevirir ve tipleri uygular: `fiyat numeric PATH` metin `"3500"`'ü sayıya çevirdi.

##### Örnek 14 — Güncelleme ve üretme

```sql
UPDATE urun_doc SET veri = jsonb_set(veri, '{fiyat}', to_jsonb(3500))
WHERE id = 3 RETURNING veri->'fiyat', jsonb_typeof(veri->'fiyat');
```
```
 ?column? | jsonb_typeof
----------+--------------
 3500     | number
```
```sql
UPDATE urun_doc SET veri = veri || '{"stokta":true}' - 'etiketler' WHERE id = 4;   -- kasıtlı hata
```
```
ERROR:  operator is not unique: unknown - unknown
```
```sql
UPDATE urun_doc SET veri = (veri || '{"stokta":true}'::jsonb) - 'etiketler'
WHERE id = 4 RETURNING veri;
```
```
              veri
---------------------------------
 {"ad": "Kalem", "stokta": true}
```

**Yorum:** `||` ve `-` aynı öncelikte değildir: `-` önce bağlanır ve iki tipsiz literal arasında hangi `-` operatörünün kastedildiğini bilemez. Parantez ve açık `::jsonb` ile çözülür. jsonb belgesinin bir alanını güncellemek **tüm belgeyi** yeniden yazar (yeni satır sürümü, [M13b](M13b_mvcc_icten_disa.md)); büyük belgede sık değişen alan sütunda olmalı.

İlişkisel veriden JSON üretmek (API yanıtı):
```sql
SELECT jsonb_agg(jsonb_build_object('ad', ad, 'fiyat', fiyat) ORDER BY fiyat DESC) AS liste
FROM egitim.urunler WHERE fiyat > 50000;
```
```
                                         liste
----------------------------------------------------------------------------------------
 [{"ad": "MacBook Pro 14 inc", "fiyat": 75000.00}, {"ad": "iPhone 15 Pro", "fiyat": 55000.00}]
```

##### Örnek 15 — `json` vs `jsonb` ve eşitlik

```sql
SELECT '{"a":1, "a":2}'::json AS json_, '{"a":1, "a":2}'::jsonb AS jsonb_, '{"b":1,"a":2}'::jsonb AS sirali;
```
```
     json_      |  jsonb_  |      sirali
----------------+----------+------------------
 {"a":1, "a":2} | {"a": 2} | {"a": 2, "b": 1}
```
```sql
SELECT '{"fiyat": 1.0}'::jsonb = '{"fiyat": 1}'::jsonb AS sayi_esit,
       '{"fiyat": "1"}'::jsonb = '{"fiyat": 1}'::jsonb AS metin_sayi;
```
```
 sayi_esit | metin_sayi
-----------+------------
 t         | f
```

**Yorum:** `json` girdiyi aynen saklar (tekrarlı anahtar dahil); `jsonb` son değeri tutar ve anahtarları sıralar. jsonb'de `1.0 = 1` (sayısal karşılaştırma) ama `"1" ≠ 1` — tip kayması `@>` aramalarını da sessizce ıskalatır.

##### Örnek 16 — GIN index: 200 000 olayda plan değişimi

```sql
EXPLAIN (COSTS OFF) SELECT count(*) FROM olay WHERE veri @> '{"musteri": 42}';
```
```
                     QUERY PLAN
----------------------------------------------------
 Aggregate
   ->  Seq Scan on olay
         Filter: (veri @> '{"musteri": 42}'::jsonb)
```
```sql
CREATE INDEX ix_olay_gin ON olay USING gin (veri jsonb_path_ops);
ANALYZE olay;
EXPLAIN (COSTS OFF) SELECT count(*) FROM olay WHERE veri @> '{"musteri": 42}';
```
```
                          QUERY PLAN
--------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on olay
         Recheck Cond: (veri @> '{"musteri": 42}'::jsonb)
         ->  Bitmap Index Scan on ix_olay_gin
               Index Cond: (veri @> '{"musteri": 42}'::jsonb)
```
```sql
EXPLAIN (COSTS OFF) SELECT count(*) FROM olay WHERE (veri->>'musteri')::int = 42;
```
```
                         QUERY PLAN
------------------------------------------------------------
 Aggregate
   ->  Seq Scan on olay
         Filter: (((veri ->> 'musteri'::text))::integer = 42)
```
```sql
SELECT count(*) FROM olay WHERE veri @> '{"musteri": 42}';
SELECT pg_size_pretty(pg_relation_size('olay')) AS tablo, pg_size_pretty(pg_relation_size('ix_olay_gin')) AS gin;
```
```
 count
-------
    40

 tablo | gin
-------+---------
 20 MB | 2760 kB
```

**Yorum:** GIN, `@>` için kullanıldı; **aynı anlamdaki** `(veri->>'musteri')::int = 42` için kullanılmadı — GIN içerme operatörlerini index'ler, ifade eşitliğini değil. O sorgu için ifade index'i gerekir: `CREATE INDEX ON olay (((veri->>'musteri')::int));` (B-tree). `jsonb_path_ops` yalnız `@>`'yi destekler ama varsayılan `jsonb_ops`'tan küçüktür; `?` operatörü gerekiyorsa `jsonb_ops`. Süre karşılaştırması için [M10b](M10b_ozel_index_tipleri.md)'nin ölçüm protokolünü uygula.

##### Örnek 17 — SQLite JSON

```sql
-- [SQLite]
CREATE TABLE urun_doc (id INTEGER PRIMARY KEY, veri TEXT NOT NULL CHECK (json_valid(veri)));
INSERT INTO urun_doc VALUES
 (1, '{"ad":"Laptop","fiyat":45000,"etiketler":["elektronik","indirim"],"ozellik":{"ram":16,"renk":"gri"}}'),
 (2, '{"ad":"Mont","fiyat":2800,"etiketler":["giyim"],"ozellik":{"beden":"M","renk":"siyah"}}');
INSERT INTO urun_doc VALUES (3, '{bozuk json');
SELECT id, veri -> '$.ad' AS json_ad, veri ->> '$.ad' AS metin_ad, json_extract(veri, '$.ozellik.renk') AS renk FROM urun_doc;
SELECT u.id, e.value AS etiket FROM urun_doc u, json_each(u.veri, '$.etiketler') e ORDER BY 1, 2;
SELECT json_set(veri, '$.fiyat', 3000) AS yeni FROM urun_doc WHERE id = 2;
SELECT typeof(jsonb('{"a":1}')) AS jsonb_tip, json(jsonb('{"a":1}')) AS geri;
```
```
Error near line 15: CHECK constraint failed: json_valid(veri)
id|json_ad|metin_ad|renk
1|"Laptop"|Laptop|gri
2|"Mont"|Mont|siyah
id|etiket
1|elektronik
1|indirim
2|giyim
yeni
{"ad":"Mont","fiyat":3000,"etiketler":["giyim"],"ozellik":{"beden":"M","renk":"siyah"}}
jsonb_tip|geri
blob|{"a":1}
```

**Yorum:** SQLite'ta JSON bir metin sütunudur; geçerliliği `CHECK (json_valid(veri))` ile sen zorlarsın. `->`/`->>` PostgreSQL ile aynı anlamdadır (yol `'$.ad'` ya da düz `'ad'`). Diziyi açmak `json_each` tablo fonksiyonuyla. SQLite'ın `jsonb()` sonucu ikili bir BLOB'dur — PostgreSQL'in `jsonb` **tipi** ile aynı şey değildir; `@>` operatörü ve GIN yoktur.

##### Örnek 18 — jsonb'ye minimum şema: `CHECK`

```sql
ALTER TABLE urun_doc ADD CONSTRAINT veri_ad_var
  CHECK (veri ? 'ad' AND jsonb_typeof(veri->'ad') = 'string');
INSERT INTO urun_doc VALUES (5, '{"fiyat":10}');    -- kasıtlı hata
```
```
ERROR:  new row for relation "urun_doc" violates check constraint "veri_ad_var"
```

**Yorum:** jsonb şemasız değil, **şeması sende**dir. Zorunlu alanlar ve tipleri `CHECK` ile zorlanabilir; bu noktaya geldiysen o alanın sütun olması gerekip gerekmediğini yeniden sor (Desen 4).

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle
Örnek 1–8'i tezgâhı yeniden kurarak sırayla çalıştır. Her ifadeden önce `stok`'un son durumunu ve `RETURNING`'in döndüreceği satırları yaz.

#### SV2 — Modifiye Et & Hipotez Kur
**(a)** Örnek 6'da `sil` dalını genel `MATCHED` dalının altına taşı. B2'ye ne olur?
**(b)** Örnek 7'de `tam_liste`'yi boşalt (`TRUNCATE tam_liste`) ve MERGE'i tekrar çalıştır. Sonucu önceden yaz.
**(c)** Örnek 16'daki ifade sorgusu için B-tree ifade index'i kur; planı ve `count`'u karşılaştır.

#### SV3 — Sıfırdan Yaz
`odeme_bildirimi (saglayici_id text, durum text, tutar numeric, zaman timestamptz)` tablosu için:
1. Aynı `saglayici_id` ikinci kez gelirse hata vermeyen, ama **yalnız daha yeni** `zaman`'lı bildirim gelirse `durum`'u güncelleyen tek bir `INSERT ... ON CONFLICT` yaz.
2. Aynı partide aynı `saglayici_id` iki kez geliyorsa en yenisini seçen kaynak sorgusunu ekle.
3. Sırasız gelen 6 bildirimlik bir test setiyle son durumun doğru olduğunu `EXCEPT` ile kanıtla.

#### SV4 — Üretim Senaryosu
Bir pazaryeri ürün özelliklerini `ozellikler jsonb`'de tutuyor; en sık 5 sorgu `ozellikler->>'marka'` ve `(ozellikler->>'fiyat')::numeric` üzerinde. 200 000 satırlık `test_m09b.olay` benzeri bir tabloda (a) yalnız GIN, (b) iki ifade index'i, (c) `marka` ve `fiyat`'ı **üretilmiş sütuna** (`GENERATED ALWAYS AS (...) STORED`) taşıyıp B-tree ile, üç tasarımı karşılaştır: plan, süre (üçer koşum), index boyutu, yazma maliyeti. Hangisini seçersin?

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**T1 — "Önce SELECT, yoksa INSERT".** Eşzamanlı yükte yarış (§3.1). *Doğrusu:* `ON CONFLICT`.

**T2 — Unique kısıt olmadan UPSERT beklemek.** Örnek 5. *Doğrusu:* Önce kısıt; UPSERT onun üzerine kurulur.

**T3 — `REPLACE`/`INSERT OR REPLACE`'i güncelleme sanmak.** Örnek 9: sil + ekle; verilmeyen sütunlar kaybolur, cascade ve trigger'lar tetiklenir.

**T4 — Kaynağı tekilleştirmemek.** Örnek 3, 8.

**T5 — Boş kaynakla tam senkronizasyon.** Örnek 7: `BY SOURCE` her şeyi siler/sıfırlar. *Doğrusu:* Kaynak satır sayısı eşiği ve işlem içinde `RETURNING` sayımı.

**T6 — Eşzamanlı MERGE'i UPSERT kadar güvenli sanmak.** §3.2. *Doğrusu:* Eşzamanlı tekil eklemelerde `ON CONFLICT`; MERGE için unique ihlalinde yeniden deneme.

**T7 — Her şeyi jsonb'ye koymak.** Örnek 12, 14, 16: tip yok, kısıt yok, FK yok, istatistik zayıf, güncelleme tüm belgeyi yazar. *Doğrusu:* Sorgulanan, birleştirilen, sık güncellenen alanlar sütunda; gerçekten değişken öznitelikler jsonb'de.

**T8 — `->` ile karşılaştırmak.** `veri->'ad' = 'Laptop'` jsonb ile metni karşılaştırmaya çalışır. *Doğrusu:* `veri->>'ad' = 'Laptop'` ya da `veri @> '{"ad":"Laptop"}'`.

**T9 — GIN'in her jsonb sorgusunu hızlandırdığını sanmak.** Örnek 16. *Doğrusu:* Planı oku; ifade eşitliği için B-tree ifade index'i.

---

### 8. GÜVENLİK GÖZÜYLE

- JSON yolunu ya da anahtarını kullanıcı girdisinden **birleştirerek** kurma; değeri parametre olarak ver: `veri @> $1::jsonb`, `veri->>$1` ([M16a](M16a_sql_injection.md)).
- Harici API yanıtını olduğu gibi jsonb'ye yazmak kişisel veriyi (e-posta, telefon, adres) fark edilmeden saklamak demektir; sütun düzeyi yetki ve maskeleme jsonb içindeki alanlara uygulanamaz.
- `ON CONFLICT DO UPDATE` hedef tabloda `UPDATE` yetkisi de ister; yalnız `INSERT` yetkili bir rol `DO NOTHING` kullanabilir. RLS altında UPSERT hem `INSERT` hem `UPDATE` politikalarını sınar ([M16b](M16b_yetkilendirme_rls.md)).

---

### 9. PERFORMANS BOYUTU

- `ON CONFLICT DO UPDATE` çakışmada yeni bir satır sürümü yazar; `DO UPDATE ... WHERE` değeri gerçekten değişmeyen satırları atlayarak gereksiz yazmayı ve WAL'ı önler (Örnek 7'deki `IS DISTINCT FROM` aynı fikir).
- Büyük toplu senkronizasyonda: veriyi önce `COPY` ile geçici tabloya yükle, tekilleştir, sonra tek bir `MERGE`/`INSERT ... SELECT ... ON CONFLICT`.
- jsonb belgesi ~2 KB'ı aşınca TOAST'a taşınır; tek alanı okumak bile tüm belgeyi açmayı gerektirir. Sık okunan küçük alanları sütuna (ya da üretilmiş sütuna) al.
- GIN index yazmaları pahalıdır (her anahtar/değer bir girdi); `fastupdate` bekleyen listesi okumaları yavaşlatabilir ([M10b](M10b_ozel_index_tipleri.md)).

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — İdempotent olay alımı.** `olay_id` üzerinde PK + `ON CONFLICT DO NOTHING`. Aynı olay N kez gelse de bir kez işlenir.

**Desen 2 — Sırasız mesajlar.** `ON CONFLICT ... DO UPDATE ... WHERE hedef.surum < EXCLUDED.surum` (Örnek 4).

**Desen 3 — Güvenli tam senkronizasyon.**
```sql
BEGIN;
-- kaynak beklenen büyüklükte değilse dur
SELECT count(*) FROM tam_liste;      -- beklenen ≥ eşik; değilse ROLLBACK
-- MERGE ... RETURNING merge_action()  → işlem sayılarını kaydet
COMMIT;
```

**Desen 4 — Hibrit şema.** Kimlik, FK, sık sorgulanan ve kısıt gereken alanlar sütunda; geri kalan öznitelikler `ozellikler jsonb`; sık kullanılan bir jsonb alanı → `GENERATED ALWAYS AS ((ozellikler->>'marka')) STORED` sütun + B-tree.

**Desen 5 — API yanıtı üretmek.** `jsonb_agg(jsonb_build_object(...))` ile tek sorguda iç içe JSON; uygulamada satır satır birleştirmek yerine.

---

### 11. MİNİ PROJE — "Tedarikçi Katalog Senkronu"

1. `urun (sku PK, ad, fiyat numeric, stok int, ozellikler jsonb, guncellendi timestamptz)`.
2. Tedarikçi dosyası (geçici tablo): sku, ad, fiyat (metin, bazıları `"1.250,00"` biçiminde), stok, ozellikler (JSON metni, bazıları bozuk).
3. Temizlik: dönüştürülemeyen fiyatları ve geçersiz JSON'u ayrı bir `hata` tablosuna yaz ([M00b](M00b_veri_tipleri_ddl_dml.md) SV4 yöntemi; JSON için `pg_input_is_valid(metin, 'jsonb')`).
4. Tek `MERGE`: yeni → ekle, değişen → güncelle (yalnız gerçekten değişen sütunlar), listede olmayan → `stok = 0`. `RETURNING merge_action()` ile işlem sayılarını raporla.
5. İki kez çalıştır: ikinci çalıştırma **hiçbir** satırı değiştirmemeli (idempotentlik kanıtı).

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M09b](../cevaplar/M09b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Bir servis "kullanıcı yoksa oluştur" işini `SELECT` + `INSERT` ile yapıyor ve günde birkaç kez `duplicate key` hatası alıyor. Neden ara sıra? Tek ifadelik düzeltmeyi yaz.

**S2.** `INSERT ... ON CONFLICT (sku) DO UPDATE SET adet = EXCLUDED.adet WHERE stok.adet <> EXCLUDED.adet RETURNING sku;` ifadesi 3 satır gönderildiğinde 1 satır döndürüyor. Diğer iki satıra ne oldu?

**S3.** Tam senkronizasyon `MERGE`'ü bir gece tüm ürünlerin stokunu 0 yaptı. En olası neden nedir ve hangi iki önlemi alırsın?

**S4.** `WHERE (veri->>'musteri')::int = 42` sorgusu GIN index'e rağmen tüm tabloyu tarıyor. Neden? İki farklı düzeltme yaz.

**S5.** `SELECT sum((veri->>'tutar')::numeric) FROM odeme_doc;` dün çalışıyordu, bugün `invalid input syntax for type numeric` veriyor. Ne olmuş olabilir? Hatalı belgeleri bulan sorguyu yaz.

**S6.** Bir ekip MySQL'den PostgreSQL'e taşınırken `REPLACE INTO ayar (anahtar, deger) VALUES (...)` ifadelerini nasıl çevirmeli? Birebir çeviri neden `INSERT OR REPLACE` / "sil + ekle" olmamalı?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| `ON CONFLICT DO NOTHING/UPDATE` ve `EXCLUDED`'ı doğru kullanıyorum | ☐ Evet ☐ Hayır | |
| Koşullu UPSERT ile sırasız mesajları doğru işliyorum | ☐ Evet ☐ Hayır | |
| Üç dallı MERGE ve `NOT MATCHED BY SOURCE` yazıyorum | ☐ Evet ☐ Hayır | |
| "cannot affect row a second time" hatasını teşhis edip düzeltiyorum | ☐ Evet ☐ Hayır | |
| jsonb'yi okuyor, açıyor, sorguluyor ve güncelliyorum | ☐ Evet ☐ Hayır | |
| jsonb sorgusunun index kullanıp kullanmadığını plandan okuyorum | ☐ Evet ☐ Hayır | |
| Bir alanın sütun mu jsonb mi olacağını gerekçelendiriyorum | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M09b — UPSERT, MERGE, JSON
──────────────────────────────────────────────────────────
UPSERT            : INSERT ... ON CONFLICT (anahtar) DO NOTHING | DO UPDATE SET x = EXCLUDED.x
Şart              : çakışma hedefi = UNIQUE/PK kısıtı (yoksa hata)
Koşullu           : DO UPDATE ... WHERE hedef.zaman < EXCLUDED.zaman
Aynı satır 2 kez  : hata → kaynağı GROUP BY / DISTINCT ON ile tekilleştir
MERGE (PG15+)     : WHEN MATCHED [AND ...] THEN UPDATE|DELETE / NOT MATCHED THEN INSERT
PG17              : RETURNING merge_action(), WHEN NOT MATCHED BY SOURCE
Boş kaynak        : BY SOURCE her şeyi siler/sıfırlar → önce kaynağı say
REPLACE           : sil + ekle (SQLite/MySQL) — güncelleme DEĞİL
MySQL             : ON DUPLICATE KEY UPDATE (hedef belirsiz), MERGE yok
jsonb             : -> jsonb, ->> metin, @> içerir, ? anahtar, || birleştir, - sil
Diziyi aç         : LEFT JOIN LATERAL jsonb_array_elements_text(...) ON true
JSON_TABLE (PG17) : belge → satır/sütun, tip uygular
Index             : GIN (jsonb_path_ops) → @> ; ifade eşitliği → B-tree ifade index'i
Tasarım           : sorgulanan/kısıtlı/sık güncellenen alan → sütun
```

---

### 15. İLERİ OKUMA

- PostgreSQL 17 Docs — *INSERT* (ON CONFLICT Clause), *MERGE*, *JSON Types* (8.14), *JSON Functions and Operators* (9.16, `JSON_TABLE`), *GIN Indexes* (jsonb operator classes).
- SQLite — *UPSERT*, *JSON Functions And Operators*, *The ON CONFLICT Clause* (`REPLACE` davranışı).
- MySQL 8.4 Reference Manual — *INSERT ... ON DUPLICATE KEY UPDATE*, *REPLACE*, *The JSON Data Type*, *JSON_TABLE*.

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde iki kez index'e değdin: UPSERT bir **unique** index'e dayanıyor, jsonb sorgusu GIN'i yalnız belirli bir operatörle kullandı ve ifade eşitliği için B-tree gerekti. "Hangi sorgu hangi index'i neden kullanır?" sorusunun sistematik cevabı [M10a](M10a_btree_secim_stratejisi.md)'dadır: B-tree'nin yapısı, sütun sırası, seçicilik ve planner'ın index'i reddetme nedenleri.

---

## 🔗 Bağlantılar

### ➡️ Sıradaki Modüller
- [M10a — B-tree Seçim Stratejisi](M10a_btree_secim_stratejisi.md)

### ⬅️ Önceki
- [M08b — ER Tasarımı, 4NF/5NF ve Şema Göçü](M08b_er_tasarim_migration.md)

### 💡 Temel Kavramlar
- `ON CONFLICT` · `EXCLUDED` · `MERGE` · `merge_action()`
- `jsonb` · `@>` · `JSON_TABLE` · GIN
- Kartlar: [UPSERT ve MERGE](../kavramlar/UPSERT_MERGE.md) · [GIN Index](../kavramlar/GIN_Index.md)

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
