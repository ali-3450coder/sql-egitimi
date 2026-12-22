---
id: M07
title: "CTE — Common Table Expressions"
subtitle: "WITH, RECURSIVE, Writable CTE, Çevrim Tespiti"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - cte
  - with
  - recursive
  - ağaç-gezme
  - writable-cte
  - materialized
  - çevrim-tespiti
prereqs: ["[[M06b_set_lateral|M06b]]", "[[M06a_subquery_exists|M06a]]", "[[M05_aggregate_group_by|M05]]", "[[M03_join_turleri|M03]]"]
next: ["[[M08_normalizasyon|M08]]"]
kavramlar: ["WITH", "CTE", "RECURSIVE", "anchor", "recursive-terim", "sabit-nokta", "CYCLE", "CTE Scan"]
ozet: "CTE optimizer fence folkloru kırıldı: PG 12+'da tek referanslı CTE varsayılan inline, çok referanslı CTE materialize. RECURSIVE ile ağaç gezme, çevrim koruması."
type: modül
---

# MODÜL [M07](M07_cte.md): CTE — COMMON TABLE EXPRESSIONS (WITH + RECURSIVE)
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 · MySQL 8.4.10 LTS | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M06b](M06b_set_lateral.md) (SET operatörleri, `LATERAL`, `WITH aktif AS (...)` ön tadımı), [M06a](M06a_subquery_exists.md) (korelasyon), [M05](M05_aggregate_group_by.md) (agrega + `GROUP BY`), [M03](M03_join_turleri.md) (JOIN, `LEFT JOIN`)
- **Sonraki:** [M08](M08_normalizasyon.md) — Şema Tasarımı + Normalizasyon (1NF → BCNF)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m07.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** CTE, `WITH`, adlandırılmış alt sorgu, çoklu CTE zinciri, materialization / inline, optimizer fence, `CTE Scan`, `WITH RECURSIVE`, anchor + recursive terim, sabit-nokta (fixpoint) iterasyonu, `Recursive Union`, `WorkTable Scan`, ağaç gezme (aşağı/yukarı), alt-ağaç rollup, çevrim (cycle) tespiti, `CYCLE` cümlesi, `cte_max_recursion_depth`, writable CTE (DML in `WITH`)

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** `WITH ad AS (...)` sözdizimini; recursive CTE'nin iki teriminin (anchor + recursive) `UNION [ALL]` ile birleştiğini; `WITH RECURSIVE` anahtar kelimesinin zorunlu olduğunu.
- **Anlar:** CTE'nin bir "adlandırılmış ara sonuç" olduğunu; PG 12+'da tek-referanslı non-recursive CTE'nin **inline** edildiğini (eski "CTE her zaman optimizer fence'tir" folklorunun artık yanlış olduğunu); recursive CTE'nin imperatif döngü değil **sabit-nokta iterasyonu** olduğunu — working table boşalınca durur.
- **Uygular:** İç içe alt sorguyu okunur CTE zincirine açar; `WITH RECURSIVE` ile kategori ağacını aşağı (alt-ağaç) ve yukarı (ata zinciri) gezer; alt-ağaç üzerinden rollup agrega yazar.
- **Analiz eder:** Bir planda `CTE Scan` (materialized) ile inline edilmiş `Subquery Scan`'i ayırt eder; `Recursive Union` + `WorkTable Scan` + `loops=N` yapısını okuyup N'nin ağaç derinliği olduğunu görür.
- **Değerlendirir:** CTE mi türetilmiş tablo mu view mi; `MATERIALIZED` gerekli mi; recursive'de `UNION` mı `UNION ALL` mı (çevrim güvenliği) kararını gerekçesiyle verir.
- **Yeni durumda üretir:** Recursive rollup + CTE zincirini birleştiren "Kategori Ciro Panosu" kurar; çevrimli grafta sonsuz döngüyü üç farklı motor stratejisiyle (PG `CYCLE`, MySQL derinlik limiti, elle `path` dizisi) durdurur.

---

### 2. NEDEN BU MODÜL VAR?

Bir e-ticaret paneli "her ana kategorinin toplam cirosu" istiyor — ama ciro **alt kategorilerdeki** ürünlerden geliyor. "Elektronik" cirosu = Laptop + Masaüstü + iPhone + Android + ... hepsinin toplamı, kategori ağacı kaç seviye derinse o kadar. Düz `GROUP BY` bunu yapamaz: kaç seviye olduğunu önceden bilmiyorsun, ve JOIN sayısını sabitleyemiyorsun. Geliştirici uygulama katmanında özyinelemeli bir döngü yazıyor: her kategori için alt kategorileri çek, onlar için tekrar çek... N+1 sorgu, yüzlerce gidiş-geliş, yavaş.

`WITH RECURSIVE` bunu **tek sorguda** çözer — ağacın kaç seviye olduğunu bilmene gerek yok, motor sabit-noktaya kadar iterasyon yapar. Ve mekanizmayı bilmeyen bunu ya hiç yazamaz ya da çevrimli veride (yanlışlıkla kendi kendinin atası olan bir kategori) sorguyu **sonsuza** sokar — SQLite'ta sunucu asılır, MySQL'de gizemli bir "recursion aborted" hatası gelir.

İkinci acı: geliştiriciler CTE'yi "her zaman yavaşlatır, optimizer bariyeridir" diye duymuş ve performans için elle iç içe alt sorguya çevirmeye çalışıyor — oysa PG 12'den beri bu **yanlış**; tek-referanslı CTE zaten inline ediliyor. Bu modül hem aracı hem de onunla ilgili yaygın yanlış inanışı ölçümle kırıyor ([M05](M05_aggregate_group_by.md)'in "HAVING yavaştır" dersinin kardeşi).

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 CTE = ifadeye isim vermek

[M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)'da alt sorgunun "ifade konumunda bir sorgu" olduğunu kurduk. CTE yeni bir yetenek değil — o alt sorguya **isim verip sorgunun başına almaktır**:

```
alt sorgu (M06):   SELECT ... FROM (SELECT ... ) t WHERE ...
CTE (M07):         WITH t AS (SELECT ...) SELECT ... FROM t WHERE ...
```

Kazanç mekanik değil, **bilişsel**: sorguyu yukarıdan aşağı okunan, adlandırılmış adımlara böler. `WITH a AS (...), b AS (SELECT ... FROM a)` — `b`, `a`'ya isimle referans verir; iç içe parantez yığını düz bir zincire dönüşür.

#### 3.2 Materialization: CTE bariyer mi, değil mi?

Tarihsel olarak (PG < 12) her CTE **materialized** idi: ara sonuç bir kez hesaplanıp geçici tabloya yazılır, dış sorgu onu okur. Bu bir "optimizasyon bariyeri"ydi — planner CTE'nin içine predicate itemezdi. "CTE yavaştır" folkloru buradan gelir.

**PG 12+ bunu değiştirdi:** tek-referanslı, yan-etkisiz, non-recursive CTE artık **inline** edilir — düz alt sorgu gibi optimize edilir. **Birden fazla kez referans verilen** CTE ise varsayılan olarak hâlâ **materialize** edilir (bir kez hesaplanır, `CTE Scan` ile okunur); `RECURSIVE` ve veri değiştiren (`INSERT/UPDATE/DELETE`) CTE'ler de her zaman ayrı çalışır. Bariyer istiyorsan `AS MATERIALIZED`, istemiyorsan `AS NOT MATERIALIZED` ile açıkça seçersin (§5 Örnek 2'de plan farkı ölçüldü).

**Anahtar sezgi:** Modern PostgreSQL'de "okunabilirlik için CTE" ile "performans için alt sorgu" **artık bir ikilem değil** — çoğu durumda ikisi aynı plana derlenir.

#### 3.3 Recursive CTE = sabit-nokta iterasyonu, döngü değil

[M01](M01_iliskisel_model.md)'den beri "SQL'i döngü sanma" diyoruz. Recursive CTE bunu **ihlal etmez** — bir `for` döngüsü değil, küme-temelli bir **sabit-nokta (fixpoint)** hesabıdır. Mekanik:

```
1. ANCHOR terimini çalıştır  → sonuçları "working table"a ve nihai sonuca koy
2. RECURSIVE terimini working table'a karşı çalıştır → yeni satırlar üret
3. Yeni satırları nihai sonuca ekle, working table'ı bunlarla DEĞİŞTİR
4. Working table boşalana kadar 2-3'ü tekrarla  ← durma koşulu
```

`UNION ALL` her yeni satırı ekler; `UNION` ise nihai sonuçta zaten olan satırları eler — bu, çevrimli grafta doğal bir durdurucu olabilir (§7 Tuzak 2). Ağaç için `UNION ALL` yeterli (ağaçta çevrim yok); graf için çevrim koruması **şart**.

**Anahtar sezgi:** Recursive CTE "kendine referans veren küme tanımı"dır. Durma koşulu recursive terimin `WHERE`'inde ya da working table'ın boşalmasında gizlidir — sonsuz döngü, bu koşulu unutmaktır.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

```sql
-- Non-recursive
WITH ad1 AS (SELECT ...), ad2 AS (SELECT ... FROM ad1)
SELECT ... FROM ad2;

-- Recursive
WITH RECURSIVE cte AS (
    <anchor: recursive olmayan SELECT>
  UNION [ALL]
    <recursive: cte'ye referans veren SELECT>
)
SELECT ... FROM cte;
```

Kurallar:
1. CTE'ler `WITH` içinde sırayla tanımlanır; sonraki öncekine referans verebilir (ileri referans yalnız `RECURSIVE` ile).
2. Recursive terim CTE'ye **tam bir kez** referans vermeli (standart); anchor CTE'ye referans **veremez**.
3. Anchor ve recursive terimin sütun sayısı/tipleri uyumlu olmalı ([M06b](M06b_set_lateral.md) SET kuralı burada da geçerli).
4. Sütun adları CTE tanımından gelir: `WITH cte(a,b) AS (...)` veya ilk `SELECT`'ten çıkarılır.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

- Non-recursive, yan etkisiz, **tek referanslı** CTE **inline** edilir (PG 12+). **Çok referanslı** CTE varsayılan olarak materialize edilir. Her iki varsayılan `MATERIALIZED` / `NOT MATERIALIZED` ile değiştirilir (§5 Örnek 2).
- Recursive plan: `Recursive Union` → anchor (bir kez) + recursive terim (`WorkTable Scan` üzerinden, `loops`=iterasyon sayısı) (§5 Örnek 5, §9).
- **`CYCLE` cümlesi** (PG 14+, standart SQL): `... CYCLE id SET donguvar USING yolcol` çevrimi otomatik tespit eder ve durur (§5 Örnek 8b).
- **Writable CTE** (PG'ye özel güç): `WITH x AS (INSERT/UPDATE/DELETE ... RETURNING ...)` — tek ifadede çok tablo değişimi, atomik (§5 Örnek 7).
- `SEARCH BREADTH/DEPTH FIRST` cümlesiyle gezinme sırası kontrol edilebilir.

#### 4.3 SQLite Davranışı [SQLite]

- `WITH` / `WITH RECURSIVE` **var** (3.8.3+); recursive ağaç PG ile birebir aynı sonuç (§5 Örnek 3 SQLite).
- `MATERIALIZED` / `NOT MATERIALIZED` **var** (3.35+) — PG ile aynı (§5 Örnek 2 SQLite).
- **`CYCLE` cümlesi YOK**, `cte_max_recursion_depth` gibi bir emniyet **YOK**. Çevrimli veride sorgu **sonsuza kadar** çalışır (§5 Örnek 10: `LIMIT 100000` koymasak sunucu asılırdı). Çevrim koruması **tamamen elle** — `path` dizisi + kontrol.
- **Writable CTE YOK**: `WITH s AS (DELETE ... RETURNING)` → `Parse error near "DELETE"`.

#### 4.4 MySQL Davranışı [MySQL]

- `WITH` / `WITH RECURSIVE` **var** (8.0+); recursive ağaç PG ile aynı (§5 Örnek 3 MySQL). `CAST(... AS CHAR)` ile yol tipini genişletmek gerekebilir (recursive'de tip anchor'dan sabitlenir).
- **`MATERIALIZED` ipucu YOK**: `ERROR 1064` (§5 Örnek 2). Materialization kararı tamamen optimizer'da.
- **Emniyet sübabı: `cte_max_recursion_depth` (varsayılan 1000)**. Çevrim ya da derin özyineleme limiti aşınca `ERROR 3636` ile **temiz durur** (§5 Örnek 10) — SQLite'ın sonsuz döngüsünün aksine güvenli varsayılan.
- **Writable CTE YOK**: `ERROR 1064`.

→ EXPLAIN planı farkları [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'te derinleşecek.

#### 4.5 CTE vs türetilmiş tablo vs view

| Araç | Kapsam | Yeniden kullanım | Ne zaman |
|---|---|---|---|
| **Türetilmiş tablo** `(SELECT..) t` | Tek `FROM` | Hayır | Tek kullanımlık, kısa |
| **CTE** `WITH t AS` | Tek sorgu | Aynı sorguda çok kez | Okunabilirlik, zincir, recursive |
| **View** `CREATE VIEW` | Kalıcı (şema nesnesi) | Sorgular arası | Tekrar eden mantık, soyutlama ([M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md)) |

CTE = "bu sorguya özel, isimli bir adım". View = "kalıcı, paylaşılan bir soyutlama". Recursive iş yalnız CTE ile (view içinde recursive CTE de olabilir — [M15a](M15a_view_materialized_view.md)/[M15b](M15b_trigger_plpgsql.md)).

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

#### Örnek 1 — Non-recursive CTE: bir kez tanımla, iki kez kullan

"Ortalama cironun üstündeki müşteriler" — müşteri-ciro ara sonucu iki yerde gerekiyor:

```sql
WITH musteri_ciro AS (
    SELECT kullanici_id, sum(toplam_tutar) AS ciro
    FROM siparisler GROUP BY kullanici_id
)
SELECT k.isim, mc.ciro
FROM musteri_ciro mc
JOIN kullanicilar k ON k.id = mc.kullanici_id
WHERE mc.ciro > (SELECT avg(ciro) FROM musteri_ciro)   -- aynı CTE tekrar
ORDER BY mc.ciro DESC;
```
```
  isim  |   ciro
--------+-----------
 Mehmet | 125300.00
 Fatma  |  80000.00
 Can    |  73000.00
(3 rows)
```

CTE'siz yazılırsa `musteri_ciro` alt sorgusu **iki kez** kopyalanır (bir `FROM`'da, bir `avg` içinde) — aynı sonuç ama okunması ve bakımı zor. İsim, tekrarı ortadan kaldırdı.

#### Örnek 2 — Inline mi materialized mi? (PG 12+ folklor kırma)

```sql
-- Varsayılan: tek referans → INLINE
EXPLAIN (COSTS OFF)
WITH mc AS (SELECT kullanici_id, sum(toplam_tutar) c FROM siparisler GROUP BY kullanici_id)
SELECT k.isim FROM mc JOIN kullanicilar k ON k.id=mc.kullanici_id WHERE mc.c>50000;
```
```
 Hash Join
   ->  Seq Scan on kullanicilar k
   ->  Hash
         ->  Subquery Scan on mc          ← CTE düğümü YOK; alt sorgu gibi eritildi
               ->  HashAggregate
                     Filter: (sum(...) > '50000')   ← filtre içeri itildi!
```

```sql
-- MATERIALIZED zorla → bariyer geri gelir
EXPLAIN (COSTS OFF)
WITH mc AS MATERIALIZED (SELECT kullanici_id, sum(toplam_tutar) c FROM siparisler GROUP BY kullanici_id)
SELECT k.isim FROM mc JOIN kullanicilar k ON k.id=mc.kullanici_id WHERE mc.c>50000;
```
```
 Hash Join
   CTE mc                                  ← ayrı CTE düğümü
     ->  HashAggregate
   ->  CTE Scan on mc                       ← materialized okuma
         Filter: (c > '50000')
```

Varsayılan planda `HashAggregate`'in içine `Filter` itildi (inline'ın kanıtı); `MATERIALIZED`'da `CTE Scan` belirdi ve filtre dışarıda kaldı. **"CTE her zaman fence"** artık yanlış — ama "CTE hiçbir zaman fence değil" de yanlış. Aynı CTE'ye iki kez referans verince varsayılan değişir:

```sql
EXPLAIN (COSTS OFF)
WITH mc AS (SELECT kullanici_id, sum(toplam_tutar) c FROM siparisler GROUP BY kullanici_id)
SELECT count(*) FROM mc a JOIN mc b ON a.kullanici_id = b.kullanici_id;
```
```
 Aggregate
   CTE mc                                  ← iki referans: varsayılan MATERIALIZED
     ->  HashAggregate
   ->  Hash Join
         ->  CTE Scan on mc a
         ->  Hash
               ->  CTE Scan on mc b
```

Çok referanslı CTE'yi inline etmek istersen `AS NOT MATERIALIZED` yaz (hesap her referansta tekrarlanır). **[SQLite]** de `MATERIALIZED` destekler; **[MySQL]** desteklemez (`ERROR 1064`).

#### Örnek 3 — `WITH RECURSIVE`: kategori ağacını aşağı gezme

```sql
WITH RECURSIVE agac AS (
  SELECT id, ad, ust_id, 1 AS derinlik, ad::text AS yol       -- ANCHOR: kökler
  FROM kategoriler WHERE ust_id IS NULL
  UNION ALL
  SELECT k.id, k.ad, k.ust_id, a.derinlik+1, a.yol||' > '||k.ad  -- RECURSIVE
  FROM kategoriler k JOIN agac a ON k.ust_id = a.id
)
SELECT derinlik, repeat('  ', derinlik-1)||ad AS agac_gorunum FROM agac ORDER BY yol;
```
```
 derinlik | agac_gorunum
----------+--------------
        1 | Elektronik
        2 |   Bilgisayar
        3 |     Laptop
        3 |     Masaüstü
        2 |   Telefon
        3 |     Android
        3 |     iPhone
        1 | Giyim
        2 |   Erkek
        2 |   Kadin
(10 rows)
```

Anchor kökleri (`ust_id IS NULL`) verir; recursive terim her adımda bir seviye aşağı iner, `derinlik` sayacını ve `yol` breadcrumb'ını taşır. **[SQLite]** ve **[MySQL]** birebir aynı 10 satırı üretti (MySQL'de `CAST(ad AS CHAR(200))` gerekti — recursive'de sütun tipi anchor'dan sabitlenir, `CONCAT` genişletemez).

#### Örnek 4 — Yukarı gezme: yapraktan köke ata zinciri

```sql
WITH RECURSIVE atalar AS (
  SELECT id, ad, ust_id FROM kategoriler WHERE ad='iPhone'    -- ANCHOR: yaprak
  UNION ALL
  SELECT k.id, k.ad, k.ust_id FROM kategoriler k JOIN atalar a ON k.id = a.ust_id  -- yukarı
)
SELECT id, ad FROM atalar;
```
```
 id |    ad
----+------------
  6 | iPhone
  3 | Telefon
  1 | Elektronik
```

Aynı yapı, tek fark join yönü: aşağıda `k.ust_id = a.id`, yukarıda `k.id = a.ust_id`. "Bu ürünün breadcrumb'ı" tam olarak budur.

#### Örnek 5 — Portatif sayı üreteci + recursive plan

```sql
WITH RECURSIVE sayilar(n) AS (
  SELECT 1 UNION ALL SELECT n+1 FROM sayilar WHERE n < 10   -- WHERE = durma koşulu
)
SELECT array_agg(n) FROM sayilar;
```
```
 {1,2,3,4,5,6,7,8,9,10}
```

`generate_series` olmayan motorlarda (eski MySQL) tarih/sayı serisi böyle üretilir. Plan:
```sql
EXPLAIN (COSTS OFF) WITH RECURSIVE agac AS (... kategori ağacı ...) SELECT * FROM agac;
```
```
 CTE Scan on agac
   CTE agac
     ->  Recursive Union
           ->  Seq Scan on kategoriler              ← ANCHOR (bir kez)
                 Filter: (ust_id IS NULL)
           ->  Hash Join                             ← RECURSIVE terim (her iterasyon)
                 ->  WorkTable Scan on agac a         ← önceki adımın çıktısı
                 ->  Seq Scan on kategoriler k
```

`Recursive Union` = motorun özyineleme motoru; `WorkTable Scan` = "bir önceki iterasyonun ürettiği satırlar". Bu iki düğüm recursive CTE'nin imzasıdır.

#### Örnek 6 — Alt-ağaç rollup: her ana kategorinin TÜM ürün sayısı

Düz `GROUP BY`'ın yapamadığı — çünkü ürünler alt kategorilerde:

```sql
WITH RECURSIVE alt_agac AS (
  SELECT id AS kok, id AS alt FROM kategoriler         -- her kategori kendisiyle başlar
  UNION ALL
  SELECT aa.kok, k.id FROM kategoriler k JOIN alt_agac aa ON k.ust_id = aa.alt  -- torunları topla
)
SELECT kat.ad AS kategori, count(DISTINCT u.id) AS urun_sayisi
FROM kategoriler kat
JOIN alt_agac aa ON aa.kok = kat.id
LEFT JOIN urunler u ON u.kategori_id = aa.alt
WHERE kat.ust_id IS NULL
GROUP BY kat.id, kat.ad ORDER BY urun_sayisi DESC;
```
```
  kategori  | urun_sayisi
------------+-------------
 Elektronik |           8      ← Laptop+Masaüstü+iPhone+Android+Bilgisayar altındaki hepsi
 Giyim      |           2
```

`alt_agac` her kök için tüm alt-ağacını (kendisi + torunlar) düzleştirdi; sonra o düzleştirilmiş listeye JOIN. Ağaç kaç seviye olursa olsun çalışır.

#### Örnek 7 — Writable CTE: atomik "sil ve arşivle" [PostgreSQL]

```sql
-- test_m07 izole şema
WITH silinen AS (
  DELETE FROM test_m07.aktif WHERE id <= 2 RETURNING id, ad
)
INSERT INTO test_m07.arsiv SELECT * FROM silinen;
```
```
 tablo | count
-------+-------
 aktif |     1      ← 3 satırdan 2'si silindi
 arsiv |     2      ← silinenler arşive taşındı
```

Tek ifadede iki tablo değişti, atomik. `RETURNING` silinen satırları yukarı akıttı, `INSERT` onları yakaladı. **[SQLite]** `Parse error near "DELETE"`, **[MySQL]** `ERROR 1064` — ikisi de writable CTE'yi desteklemez. Bu, PostgreSQL'in çok-ifadeli işleri tek sorguya sıkıştıran güçlü ve taşınamayan bir özelliğidir.

#### Örnek 8 — Çevrim tehlikesi ve üç çözüm

Çevrimli veri (`1→3→2→1`):
```sql
INSERT INTO test_m07.dugum VALUES (1,3),(2,1),(3,2);
```

**(a) Elle `path` ile koruma (her motorda mümkün; dizi sözdizimi PostgreSQL'e özgü):** Aşağıdaki `ARRAY[...]` ve `= ANY(...)` yalnız PostgreSQL'de çalışır. SQLite ve MySQL'de aynı fikir metin yol ile kurulur: anchor'da `',' || id || ','` (MySQL: `CONCAT(',', id, ',')`, `CAST(... AS CHAR(1000))` ile genişletilmiş), recursive terimde `yol NOT LIKE '%,' || d.id || ',%'` koşulu.
```sql
WITH RECURSIVE gez AS (
  SELECT id, ust_id, ARRAY[id] AS yol, false AS cevrim FROM test_m07.dugum WHERE id=1
  UNION ALL
  SELECT d.id, d.ust_id, g.yol||d.id, d.id = ANY(g.yol)
  FROM test_m07.dugum d JOIN gez g ON d.id = g.ust_id AND NOT g.cevrim   -- çevrimde dur
)
SELECT id, yol, cevrim FROM gez;
```
```
 id |    yol    | cevrim
----+-----------+--------
  1 | {1}       | f
  3 | {1,3}     | f
  2 | {1,3,2}   | f
  1 | {1,3,2,1} | t       ← çevrim tespit edildi, ilerleme durdu
```

**(b) `CYCLE` cümlesi (SQL standardı, PostgreSQL 14+; temiz):**
```sql
WITH RECURSIVE gez AS (
  SELECT id, ust_id FROM test_m07.dugum WHERE id=1
  UNION ALL
  SELECT d.id, d.ust_id FROM test_m07.dugum d JOIN gez g ON d.id = g.ust_id
) CYCLE id SET donguvar USING yolcol
SELECT id, donguvar, yolcol FROM gez;
```
```
 id | donguvar |      yolcol
----+----------+-------------------
  1 | f        | {(1)}
  3 | f        | {(1),(3)}
  2 | f        | {(1),(3),(2)}
  1 | t        | {(1),(3),(2),(1)}    ← donguvar=t, otomatik durdu
```
`CYCLE id SET donguvar USING yolcol` = "id sütununda çevrim olursa `donguvar`'ı true yap, izi `yolcol`'da tut". Elle dizi yönetmeden aynı koruma.

#### Örnek 9 — Recursive `UNION` vs `UNION ALL` çevrimde (kritik fark)

```sql
-- UNION ALL: çevrimde ASLA durmaz — MySQL emniyet limitine çarpar
SET @@cte_max_recursion_depth=20;
WITH RECURSIVE g AS (SELECT id,ust_id FROM dugum WHERE id=1
  UNION ALL SELECT dd.id,dd.ust_id FROM dugum dd JOIN g ON dd.id=g.ust_id)
SELECT count(*) FROM g;
-- ERROR 3636: Recursive query aborted after 21 iterations.

-- UNION (dedup): tekrar eden satır elenince fixpoint'e ulaşır, KENDİLİĞİNDEN durur
WITH RECURSIVE g AS (SELECT id,ust_id FROM dugum WHERE id=1
  UNION     SELECT dd.id,dd.ust_id FROM dugum dd JOIN g ON dd.id=g.ust_id)
SELECT count(*) FROM g;
-- count = 3
```

PostgreSQL'de de `UNION` sürümü aynı çevrimde **3** döndürüp durdu. Ders: basit çevrimlerde `UNION` (dedup) ucuz bir doğal durdurucu — çünkü working table'a zaten görülmüş satır eklenmez, boşalır, iterasyon biter. Ama `UNION` kopyaları da eler; kopya anlamlıysa `UNION ALL` + açık çevrim koruması gerekir.

#### Örnek 10 — Motor emniyet farkı: sonsuz döngü karşısında

Aynı çevrim, `UNION ALL`, üç motor:
```
[MySQL]   ERROR 3636: Recursive query aborted after 21 iterations   ← güvenli varsayılan (1000)
[SQLite]  (koruma YOK — LIMIT 100000 koyduk, 100000 satır döndü;
           LIMIT olmasa sunucu SONSUZA kadar çalışırdı)
[PostgreSQL] (koruma YOK — ama CYCLE cümlesi veya path dizisi ile durdurulur)
```

**Uyarı:** SQLite'ta recursive CTE'yi güvenilmeyen veride çalıştırıyorsan çevrim korumasını **kendin** koymak zorundasın — motor seni kurtarmaz. MySQL'in `cte_max_recursion_depth`'i bir güvenlik ağı; PostgreSQL 17'nin `CYCLE`'ı doğru araç.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle:**
Örnek 3'ü (kategori ağacı) çalıştır. 10 satır, derinlik 1–3 çıkmalı. Sonra Örnek 5'in `EXPLAIN`'ini al: `Recursive Union`, `WorkTable Scan` düğümlerini bul. Soru: `WorkTable Scan` neyi temsil ediyor, anchor kaç kez çalışıyor?

**SV2 — Modifiye Et & Hipotez Kur:**
Örnek 6'daki rollup'ı `count(DISTINCT u.id)` yerine `sum(u.fiyat)` yapmadan **tahmin et**: Elektronik için sonuç ne olur, neden `DISTINCT` önemliydi? Sonra çalıştır. (İpucu: bir ürün birden çok alt-ağaç yolundan sayılabilir mi? Bu ağaçta hayır — ama graf olsaydı?)

**SV3 — Sıfırdan Yaz:**
Gereksinim: recursive CTE ile "son 7 günün tarih serisi"ni üret (dış tabloya dokunmadan), sonra bunu `siparisler` ile `LEFT JOIN`'leyip günlük sipariş sayısı üret — sipariş olmayan günler 0 görünsün.
Referans (serinin kendisi):
```sql
WITH RECURSIVE gunler AS (
  SELECT CURRENT_DATE AS gun
  UNION ALL
  SELECT gun - 1 FROM gunler WHERE gun > CURRENT_DATE - 6
)
SELECT count(*) AS gun_sayisi, min(gun), max(gun) FROM gunler;
-- 7 | <bugün − 6> | <bugün>     (tarihler çalıştırdığın güne göre değişir)
```
Şimdi bu seriyi `LEFT JOIN egitim.siparisler ON olusturma::date = gun` ile birleştirip `GROUP BY gun` uygula. Boş günlerin `count`'unun 0 olduğunu doğrula.

**SV4 — Üretim Senaryosu (ZORUNLU):**
İzole `test_m07` şemasında bilerek **çevrimli** bir graf kur (`1→3→2→1`). Önce `UNION ALL` ile korumasız recursive CTE'nin durmadığını gör (SQLite'ta `LIMIT` emniyetiyle, MySQL'de `cte_max_recursion_depth`'e çarparak). Sonra çevrimi **üç yolla** durdur ve her birini doğrula: (a) elle `path` dizisi + `NOT ... = ANY(path)`, (b) `CYCLE` cümlesi (PG 14+), (c) MySQL derinlik limiti. Şemayı sonunda `DROP SCHEMA test_m07 CASCADE` (ve MySQL `DROP DATABASE`) ile temizle.
SV4 tamamlanmadan modül bitmez — çevrim korumasını elinle kurmadan, recursive CTE'yi üretimde güvenle yazamazsın; "sonsuz döngü" soyut bir uyarı olarak kalır.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**Tuzak 1 — `RECURSIVE` anahtar kelimesini unutmak.**
```sql
WITH agac AS (
  SELECT ... WHERE ust_id IS NULL
  UNION ALL
  SELECT ... FROM kategoriler k JOIN agac a ON ...   -- agac'a referans
) ...
```
```
ERROR:  relation "agac" does not exist
DETAIL:  There is a WITH item named "agac", but it cannot be referenced from this part of the query.
HINT:  Use WITH RECURSIVE, or re-order the WITH items to remove forward references.
```
**Neden:** `RECURSIVE` olmadan CTE kendine referans veremez. **Doğrusu:** `WITH RECURSIVE`. PostgreSQL hatayı ve çözümü doğrudan söylüyor.

**Tuzak 2 — Grafı ağaç sanıp çevrim korumasız `UNION ALL`.**
Çevrimli veride `UNION ALL` **sonsuza** gider (§5 Örnek 9-10). SQLite'ta sunucu asılır, MySQL'de `ERROR 3636`, PG'de sonsuz. **Doğrusu:** graf gezerken ya `CYCLE` cümlesi (PG 14+), ya elle `path` (PG'de dizi, SQLite/MySQL'de metin yol), ya da basit durumda `UNION` (dedup doğal durdurucu). Ağaçta (çevrimsiz) `UNION ALL` güvenli.

**Tuzak 3 — Recursive'de sütun tipini anchor'da dar bırakmak [MySQL].**
`yol` sütununu anchor'da `ad` (kısa) olarak verip recursive'de `CONCAT`'le uzatmaya çalışmak — recursive terim tipi **anchor'dan** sabitler, uzun değer kırpılır/hata verir. **Doğrusu:** anchor'da `CAST(ad AS CHAR(200))` ile tipi baştan genişlet.

**Tuzak 4 — "CTE yavaştır" diye elle alt sorguya çevirmek.**
PG 12+'da tek-referanslı CTE zaten inline ediliyor (§5 Örnek 2) — okunabilir CTE'yi bozup iç içe alt sorgu yazmak boşuna. **Doğrusu:** önce `EXPLAIN`'e bak; gerçekten `CTE Scan` (materialized) varsa ve sorunsa `NOT MATERIALIZED` ekle. Folklorla değil planla karar ver.

---

### 8. GÜVENLİK GÖZÜYLE

CTE kendi başına yeni bir injection yüzeyi açmaz — ama iki güvenlik boyutu var:

**1. Recursive CTE = kaynak tüketimi (DoS) vektörü.**
Kullanıcı girdisinin özyineleme derinliğini veya başlangıç kümesini kontrol ettiği bir recursive CTE, kötü niyetli/hatalı girdiyle **sunucuyu tüketebilir**. Çevrimli veri ya da devasa başlangıç kümesi CPU/bellek yakar. Savunma:
- **[MySQL]** `cte_max_recursion_depth` (varsayılan 1000) — açık bırak, düşür.
- **[PostgreSQL]** `statement_timeout` ile sorguyu zamanla sınırla; `CYCLE` ile çevrimi kes.
- **[SQLite]** motor korumasız — uygulama katmanında `LIMIT` ve derinlik sayacı **şart**.

**2. Writable CTE + yetki [PostgreSQL].**
`WITH x AS (DELETE ... RETURNING) INSERT ...` tek ifadede çok tablo değiştirir. Bu güç, yanlış yetkilendirmede tehlikeli: bir view/fonksiyon içinde writable CTE, beklenmedik tablolara yazabilir. Savunma: writable CTE içeren mantığı `SECURITY DEFINER` fonksiyonlarda dikkatle kullan ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)), tablo bazlı `GRANT`'leri daralt.

Not: Bu modülde saldırı kodu yok — recursive CTE'nin DoS boyutu savunma ekseninde, `statement_timeout`/`cte_max_recursion_depth` ile ele alındı. Derin güvenlik [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da.

---

### 9. PERFORMANS BOYUTU

#### 9.1 Recursive maliyeti: 10.000 derinlikte zincir

`test_m07.zincir` (10.000 düğümlü tek zincir, `ust_id` index'li):
```sql
WITH RECURSIVE g AS (
  SELECT id, ust_id, 1 AS d FROM test_m07.zincir WHERE ust_id IS NULL
  UNION ALL
  SELECT z.id, z.ust_id, g.d+1 FROM test_m07.zincir z JOIN g ON z.ust_id=g.id
) SELECT max(d) FROM g;
```
Ölçüm: **~9 ms** (iki koşum: 9.58, 8.96). Plan:
```
 Recursive Union (actual rows=10000 loops=1)
   ->  Index Scan using zincir_ust_idx (actual rows=1)         ← anchor: 1 kök
   ->  Nested Loop (actual rows=1 loops=10000)                  ← 10000 iterasyon
         ->  WorkTable Scan on g (actual rows=1 loops=10000)     ← her adım 1 satır
         ->  Index Scan using zincir_ust_idx on zincir z (actual rows=1 loops=10000)
               Index Cond: (ust_id = g_1.id)
```

`loops=10000` = zincir derinliği. Kritik nokta: recursive terimdeki JOIN **index'li** olduğu için her iterasyon O(log n). Index olmasaydı her adım tam tarama olur, 10.000 × 10.000 = felaket. **Kural: recursive terimin join koşulundaki sütun (burada `ust_id`) mutlaka index'li olmalı.**

#### 9.2 CTE inline'ın performans nötrlüğü

§5 Örnek 2'de gördük: varsayılan CTE inline edilir, filtre `HashAggregate` içine itilir. Yani okunabilir CTE ile elle-açılmış alt sorgu **aynı plana** derlenir. Performans için CTE'den kaçınmak PG 12+'da anlamsız. `MATERIALIZED` yalnızca (a) CTE çok kez referans veriliyorsa ve hesabı pahalıysa bir kez hesaplamak için, ya da (b) optimizer'ın kötü bir inline kararını engellemek için bilinçli kullanılır.

**Uyarı ([ölçüm kuralı](../CALISMA_KURALLARI.md#ölçüm-kuralları)):** `test_m07` shared-buffer içindeydi; 9 ms disk I/O değil CPU+iterasyon maliyetini yansıtır. `loops=10000` **yapısal** ölçü — süre onu görünür kılıyor.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Org şeması / kategori ağacı / yorum thread'i (hiyerarşi gezme).**
Kendine referans veren her tablo (çalışan→yönetici, kategori→üst kategori, yorum→üst yorum) recursive CTE'nin klasik işi. "Bu yöneticinin tüm astları (kaç seviye olursa)", "bu kategorinin breadcrumb'ı", "bu yorumun tüm alt yanıtları" — hepsi §5 Örnek 3-4 kalıbı. Uygulama katmanında N+1 döngü yerine tek sorgu.

**Desen 2 — Alt-ağaç rollup raporu (Kategori Ciro Panosu, §11).**
"Her ana kategorinin, tüm alt kategorileri dahil toplam cirosu/stoğu/ürün sayısı." Düz `GROUP BY`'ın yapamadığı; recursive alt-ağaç düzleştirme + agrega. Finansal raporlama, envanter, org bazlı bütçe hepsi bu desen.

**Desen 3 — Atomik veri taşıma (writable CTE, [PG]).**
"Süresi dolmuş kayıtları aktiften arşive taşı", "silinen siparişleri audit tablosuna yaz" — tek atomik ifadede `DELETE ... RETURNING` + `INSERT` (§5 Örnek 7). Uygulama katmanında iki ayrı sorgu + transaction yerine tek sorgu; yarı-tamamlanma riski yok.

---

### 11. MİNİ PROJE — "Kategori Ciro Panosu" (recursive rollup + CTE zinciri)

**Görev:** Her **ana** kategori için, tüm alt kategorilerindeki ürünlerin sipariş kalemlerinden gelen **toplam ciroyu** hesapla. İki CTE: biri recursive (alt-ağaç düzleştirme), biri normal (ciro agregası); zincirle.

```sql
WITH RECURSIVE
  alt_agac AS (
    SELECT id AS kok, id AS alt FROM kategoriler
    UNION ALL
    SELECT aa.kok, k.id FROM kategoriler k JOIN alt_agac aa ON k.ust_id = aa.alt
  ),
  kategori_ciro AS (
    SELECT aa.kok AS kategori_id, sum(sk.miktar*sk.birim_fiyat) AS ciro
    FROM alt_agac aa
    JOIN urunler u ON u.kategori_id = aa.alt
    JOIN siparis_kalemleri sk ON sk.urun_id = u.id
    GROUP BY aa.kok
  )
SELECT k.ad AS kategori, coalesce(kc.ciro,0) AS toplam_ciro
FROM kategoriler k
LEFT JOIN kategori_ciro kc ON kc.kategori_id = k.id
WHERE k.ust_id IS NULL
ORDER BY toplam_ciro DESC;
```
```
  kategori  | toplam_ciro
------------+-------------
 Elektronik |   313300.00
 Giyim      |           0
(2 rows)
```

**Doğrulama (bağımsız ham hesap):**
```sql
SELECT sum(sk.miktar*sk.birim_fiyat) FROM siparis_kalemleri sk
JOIN urunler u ON u.id=sk.urun_id WHERE u.kategori_id IN (2,3,4,5,6,7);
-- 313300.00  ✓ eşleşti
```

Elektronik'in tüm alt-ağacı (Bilgisayar, Telefon ve onların çocukları) 313.300 TL — seed'in bilinen toplam cirosu. Giyim 0 çünkü Kadın/Erkek ürünleri (9, 10) hiç sipariş edilmemiş. `WITH RECURSIVE` + normal CTE + `LEFT JOIN` tek okunur sorguda.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M07](../cevaplar/M07_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Neden hata?** Bir CTE kendine referans veriyor ama `WITH RECURSIVE` yerine `WITH` yazılmış. Hata mesajı ne, tek kelimeyle düzeltmesi ne? (§7 Tuzak 1)
2. **Durma koşulu:** `WITH RECURSIVE s(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM s)` — bu sorgu neden tehlikeli, tek bir cümle ekleyerek nasıl düzeltirsin?
3. **Plan okuma:** Bir recursive CTE planında `WorkTable Scan on g (loops=5000)` görüyorsun. 5000 sayısı neyi söyler? Recursive terimdeki JOIN sütununda index yoksa süre nasıl değişir? (§9.1)
4. **Folklor:** "CTE optimizer bariyeridir, performans için kaçın" — bu ne zaman doğruydu, PG 12+'da ne değişti, nasıl kanıtlarsın? (§5 Örnek 2)
5. **Motor farkı:** Çevrimli bir grafta `UNION ALL` recursive CTE'yi PostgreSQL, SQLite ve MySQL'de çalıştırırsan her birinde ne olur? Hangisi seni otomatik korur? (§5 Örnek 10)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| İç içe alt sorguyu okunur CTE zincirine açarım | ☐ Evet ☐ Hayır | §5 Örnek 1-2 |
| Inline vs materialized farkını EXPLAIN'de gösteririm | ☐ Evet ☐ Hayır | §5 Örnek 2 |
| `WITH RECURSIVE` ile ağacı aşağı ve yukarı gezerim | ☐ Evet ☐ Hayır | §5 Örnek 3-4 |
| `Recursive Union` + `WorkTable Scan` planını okurum | ☐ Evet ☐ Hayır | §9.1 |
| Alt-ağaç rollup agregası yazarım | ☐ Evet ☐ Hayır | §11 |
| Çevrimi 3 yolla (path/CYCLE/limit) durdururum | ☐ Evet ☐ Hayır | SV4 |
| recursive `UNION` vs `UNION ALL` kararını veririm | ☐ Evet ☐ Hayır | §5 Örnek 9 |
| Writable CTE ile atomik veri taşırım [PG] | ☐ Evet ☐ Hayır | §5 Örnek 7 |
| Recursive CTE'nin DoS boyutunu ve savunmasını bilirim | ☐ Evet ☐ Hayır | §8 |

---

### 14. ÖZET KART
```
M07 — CTE (COMMON TABLE EXPRESSIONS)
─────────────────────────────────────────────
Temel Kavram     : CTE = alt sorguya isim ver, yukarı taşı; RECURSIVE =
                   kendine referans veren küme, sabit-noktaya kadar iterasyon
Anahtar Sözdizimi:
  WITH a AS (...), b AS (SELECT ... FROM a)  SELECT ... FROM b
  WITH RECURSIVE agac AS (
    <anchor>  UNION ALL  <cte'ye referans veren recursive terim>
  ) SELECT ...
  WITH x AS (DELETE ... RETURNING ...) INSERT ...   -- writable [PG]
  ... CYCLE id SET dongu USING yol                   -- çevrim tespiti [PG 14+]
Altın Kural      : Ağaçta UNION ALL güvenli; grafta çevrim koruması ŞART.
                   Recursive terimdeki join sütunu index'li olmalı.
Tuzak            : WITH RECURSIVE yazmayı unutmak; grafı ağaç sanıp sonsuz döngü
─────────────────────────────────────────────
Motor farkı: PG     → inline (12+), MATERIALIZED, CYCLE, writable CTE
             SQLite → recursive var; CYCLE/emniyet YOK (elle koru), writable YOK
             MySQL  → recursive var; cte_max_recursion_depth=1000 güvenlik ağı;
                      MATERIALIZED YOK, writable YOK
Folklor kırma: "CTE her zaman yavaştır/bariyerdir" — PG 12+ ARTIK DEĞİL
```

---

### 15. İLERİ OKUMA
- PostgreSQL 17 — *WITH Queries (Common Table Expressions)*: postgresql.org/docs/17/queries-with.html (recursive, `CYCLE`, `SEARCH`, materialization, writable CTE hepsi burada)
- SQLite — *The WITH Clause / Recursive Common Table Expressions*: sqlite.org/lang_with.html
- MySQL 8.4 — *WITH (Common Table Expressions)* ve *Recursive CTEs*: dev.mysql.com/doc/refman/8.4/en/with.html
- MySQL 8.4 — `cte_max_recursion_depth` sistem değişkeni: dev.mysql.com/doc/refman/8.4/en/server-system-variables.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülle [M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)'nın "tek sorgunun sınırı" yayını kapattık: alt sorgu ([M06a](M06a_subquery_exists.md)) → SET + `LATERAL` ([M06b](M06b_set_lateral.md)) → CTE ([M07](M07_cte.md)). Artık iç içe alt sorguları adlandırıp yukarı taşıyabiliyor, kendine referans veren tabloları (`kategoriler.ust_id`) imperatif döngüye düşmeden gezebiliyorsun. `WITH RECURSIVE`'in çalıştığı seed'deki self-referencing FK, en baştan (schema_pg.sql'de "recursive CTE için" notuyla) bu ders için oradaydı.

Buraya kadar hep **var olan** şemayı sorguladık — [M01](M01_iliskisel_model.md)-[M07](M07_cte.md) tamamen sorgu tarafıydı. Şimdi yön değişiyor. `kategoriler.ust_id`'nin neden `ON DELETE SET NULL` olduğunu, `siparis_kalemleri`'nde neden `UNIQUE(siparis_id, urun_id)` olduğunu, `urunler.fiyat`'ta neden `CHECK (fiyat >= 0)` olduğunu bu modüllerde kullandık ama **sorgulamadık**. **[M08](M08_normalizasyon.md) — Şema Tasarımı + Normalizasyon** bu kararların arkasındaki teoriyi kurar: fonksiyonel bağımlılık, anomali (insertion/update/deletion), ve 1NF → 2NF → 3NF → BCNF yolculuğu. Seed şemasını alıp "neden böyle tasarlandı, nerede normalize, nerede bilinçli denormalize?" diye analiz edeceğiz — ve bir anomalili şemayı BCNF'e taşıyacaksın. Sorgulamayı öğrendin; şimdi sorgulanacak yapıyı **tasarlamayı** öğreneceksin.

**[M08](M08_normalizasyon.md)'e geçmeden SV4'ü tamamla.** Çevrim korumasını üç motorda elinle kurmadan, recursive CTE'yi üretimde güvenle kullanamazsın — ve [M08](M08_normalizasyon.md)'de göreceğin "kötü tasarım anomali üretir" dersinin bir örneğini (çevrimli hiyerarşi) canlı yaşamış olursun.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)

### ➡️ Sıradaki Modüller
- [M12 — Window Functions](M12_window_functions.md)
- [M18a — Capstone I — Domain Tasarımı](M18a_capstone_tasarim.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- `WITH`
- [CTE](../kavramlar/CTE.md)
- `RECURSIVE`
- `anchor`
- `recursive-terim`
- `sabit-nokta`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
