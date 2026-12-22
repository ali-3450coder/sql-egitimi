---
id: M06b
title: "Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL"
subtitle: "Multiset aritmetiği, LATERAL, grup başına top-N"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - union
  - intersect
  - except
  - lateral
  - set-operatörleri
  - top-n
  - multiset
prereqs: ["[[M06a_subquery_exists|M06a]]", "[[M05_aggregate_group_by|M05]]", "[[M03_join_turleri|M03]]", "[[M02_select_temelleri|M02]]"]
next: ["[[M07_cte|M07]]"]
kavramlar: ["UNION", "UNION ALL", "INTERSECT", "INTERSECT ALL", "EXCEPT", "EXCEPT ALL", "LATERAL", "HashSetOp"]
ozet: "UNION gizli DISTINCT tuzağı, LATERAL vs ROW_NUMBER dağılıma bağlı: az grup + index→LATERAL çok daha hızlı, çok grup→ROW_NUMBER kazanır."
type: modül
---

# MODÜL [M06b](M06b_set_lateral.md): KÜME OPERATÖRLERİ (UNION / INTERSECT / EXCEPT) + LATERAL
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 · MySQL 8.4.10 LTS | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M06a](M06a_subquery_exists.md) (alt sorgu, `EXISTS`/`NOT EXISTS`, `NOT IN` NULL tuzağı), [M05](M05_aggregate_group_by.md) (agrega + `count(DISTINCT)`), [M03](M03_join_turleri.md) (JOIN türleri, `FULL OUTER JOIN`), [M02](M02_select_temelleri.md) (üç değerli mantık)
- **Sonraki:** [M07](M07_cte.md) — CTE (Common Table Expressions, `WITH` + recursive)
- **Tezgâh / önce çalıştır:** `seed/perf_harness.sql` + `psql -d sql_egitim -f seed/tezgah/m06b.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** küme operatörü (set operator), `UNION` / `UNION ALL`, `INTERSECT` / `INTERSECT ALL`, `EXCEPT` / `EXCEPT ALL`, çokluk (multiset) semantiği, operatör önceliği, tip çözümlemesi (type resolution), `HashSetOp` / `HashAggregate` / `Unique`, `LATERAL`, `CROSS JOIN LATERAL`, `LEFT JOIN LATERAL ... ON TRUE`, grup başına top-N, `LATERAL` ↔ window function ↔ korelasyonlu alt sorgu üçlüsü, UNION tabanlı injection

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Üç küme operatörünü (`UNION`/`INTERSECT`/`EXCEPT`) ve her birinin `ALL` çeşidini; `LATERAL`'ın "dış satırı görebilen `FROM` alt sorgusu" olduğunu; operatör önceliğini (`INTERSECT` en yüksek).
- **Anlar:** `UNION`'ın tekilleştirme yaptığını ve bunun **maliyetli** olduğunu ([M05](M05_aggregate_group_by.md)'in `count(DISTINCT)` dersi); küme operatörlerinin NULL'u **eşit** saydığını — ki bu `NOT IN`'in tam tersi güvenli davranış; `LATERAL`'ın korelasyonlu alt sorguyu `FROM` konumuna taşıdığını.
- **Uygular:** `INTERSECT` ile "hem X hem Y", `EXCEPT` ile "X var Y yok" segmenti yazar; `LATERAL` ile "grup başına en pahalı 3 kayıt" ([M06a](M06a_subquery_exists.md)'nın çözemediği problem) yazar; MySQL'de `FULL OUTER JOIN`'i `UNION` ile taklit eder.
- **Analiz eder:** Bir planda `HashSetOp` / `Unique` / `Append` düğümlerini ayırt eder; `LATERAL`'ın `Nested Loop` + `loops=N` yapısını okur; `LATERAL` ile `ROW_NUMBER()`'ın hangi koşulda **binlerce kat** ayrıştığını index üzerinden açıklar.
- **Değerlendirir:** `UNION` mı `UNION ALL` mı, `EXCEPT` mı `NOT EXISTS` mi, `LATERAL` mı window function mı — her birinde doğru kararı gerekçesiyle verir.
- **Yeni durumda üretir:** SET + `LATERAL`'ı tek sorguda birleştiren bir "Müşteri 360" raporu kurar; UNION tabanlı bir injection'ı kurup sütun-tip uyumu + parametreli sorgu ile kapatır.

---

### 2. NEDEN BU MODÜL VAR?

Bir finans ekibi ay sonu **bütçe-fiili mutabakatı** istiyor: bütçedeki her kalem ile gerçekleşen her kalem yan yana, hiçbiri düşmeden. Doğal araç `FULL OUTER JOIN`. Geliştirici PostgreSQL'de yazıyor, çalışıyor. Sonra aynı raporu MySQL'de kurması gerekiyor — ve `FULL OUTER JOIN` **sözdizimi hatası** veriyor. MySQL'de bu operatör yok. Çözüm: iki tek-yönlü outer join'i `UNION` ile birleştirmek. Ama `UNION ALL` yazarsa ortak satırlar iki kez gelir (mutabakat şişer); `UNION` yazması gerekir. "Hangisi?" sorusunun cevabı 80.000 TL'lik bir sapma hatasını önler ya da üretir.

İkinci senaryo: "her müşterinin **en pahalı 3 siparişi**" isteniyor. [M06a](M06a_subquery_exists.md)'daki skaler alt sorgu tek değer döndürür — grup başına 3 satır döndüremez. `LATERAL` tam da bunu yapar. Ve büyük veride, doğru index ile `LATERAL` aynı işi yapan window function'dan **binlerce kat** hızlı olabilir (§9.2'deki veri ve ayarlarla: 0.1 ms vs 258 ms) — ya da veri dağılımı değişince tersi (§9.3). Mekanizmayı bilmeyen mühendis ikisini rastgele seçer.

Bu modül iki soruyu kapatıyor: **iki sorgu sonucunu nasıl birleştiririm** (küme cebiri) ve **dış satır başına bir tablo nasıl üretirim** (`LATERAL`). İkisi de "artık alt sorgu `WHERE`'de değil, sonuç kümesinin kendisinde".

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Küme operatörü = satır kümeleri üzerinde cebir

[M01](M01_iliskisel_model.md)'de ilişkinin bir **küme** olduğunu kurduk. Küme operatörleri o teoriyi doğrudan SQL'e getirir. İki `SELECT`'in sonucu iki kümedir; operatör ikisini tek kümeye indirger:

```
A UNION B      = A ∪ B   (birleşim)   — A veya B'de olan
A INTERSECT B  = A ∩ B   (kesişim)    — hem A hem B'de olan
A EXCEPT B     = A \ B   (fark)       — A'da olup B'de OLMAYAN
```

JOIN ile karıştırma. JOIN **yatay** birleştirir (satırları yan yana ekler, sütun sayısı artar). Küme operatörü **dikey** birleştirir (satır kümelerini üst üste koyar, sütun sayısı **aynı kalır**). JOIN'in eşleşme koşulu vardır; küme operatörünün yoktur — satırın **tümü** (tüm sütunları) karşılaştırılır.

#### 3.2 `ALL` = çokluk (multiset) — tekilleştirmeyi kapat

Matematiksel küme kopya barındırmaz. Ama tablolar barındırır. Bu yüzden her operatörün iki modu var:

```
UNION        → sonucu TEKİLLEŞTİRİR (DISTINCT uygular)  — maliyetli
UNION ALL    → tekilleştirmez, ham birleştirir           — ucuz
```

`ALL` bir performans süsü değil, **semantik seçim**. "Her satış kaleminin cirosu" toplanırken iki kalemin tutarı tesadüfen eşitse, `UNION` onları tek satıra indirir ve para kaybolur (§7 Tuzak 1'de 313.300 → 275.300 TL ölçtük). Varsayılan `UNION`'dır ve varsayılan **yanlış** olabilir.

**Anahtar sezgi:** `UNION`'ın gizli bir `DISTINCT`'i vardır. Tekilleştirmeye ihtiyacın yoksa `UNION ALL` yaz — hem daha hızlı hem semantik olarak dürüst.

#### 3.3 SET operatörleri NULL'u **eşit** sayar — [M06a](M06a_subquery_exists.md)'nın tersi

[M06a](M06a_subquery_exists.md)'nın dramı: `NOT IN` bir NULL görünce her şeyi `UNKNOWN`'a çevirip **hiçbir satır** döndürmüyordu. Küme operatörleri bunun **tam tersini** yapar: NULL'u sıradan, kendisiyle eşit bir değer sayar (`NULL EXCEPT NULL` = 0 satır; NULL'lar eşleşip birbirini götürdü). Bu yüzden "X'te olup Y'de olmayan"ı yazmanın **NULL-güvenli** yolu `NOT IN` değil, `EXCEPT`'tir (§5 Örnek 5, §7'de üç motorda kanıtlandı).

#### 3.4 `LATERAL`: `FROM`'daki alt sorgunun görme duvarını yıkmak

Normalde `FROM a, (SELECT ... ) b` yazımında `b`, `a`'nın sütunlarını **göremez** — `FROM` öğeleri birbirinden bağımsız hesaplanır. `LATERAL` bu duvarı kaldırır: `LATERAL` işaretli alt sorgu, **solundaki** tabloların sütunlarına erişebilir ve **her dış satır için yeniden** çalışır.

```
korelasyonlu skaler alt sorgu:   dış satır başına tek DEĞER döndürür  (M06a)
LATERAL:                         dış satır başına bir TABLO döndürür  (0..N satır)
```

Bu, [M06a](M06a_subquery_exists.md)'nın §16'da bıraktığı sınırı tam olarak kapatır: "grup başına en pahalı **3**" artık yazılabilir, çünkü `LATERAL` alt sorgusu `ORDER BY ... LIMIT 3` ile üç satır döndürebilir.

**Anahtar sezgi:** `LATERAL` = "her dış satır için şu alt sorguyu çalıştır ve dönen satırları yanına ekle". Korelasyonlu alt sorgunun `FROM`'a taşınmış, tablo döndürebilen hâlidir.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

Sözdizimi ve kurallar:

```sql
<sorgu1> UNION [ALL] <sorgu2>
<sorgu1> INTERSECT [ALL] <sorgu2>
<sorgu1> EXCEPT [ALL] <sorgu2>
```

Değişmez kurallar:
1. **Sütun sayısı** iki tarafta eşit olmalı (yoksa hata — §5 Örnek 6).
2. **Sütun tipleri** karşılaştırılabilir olmalı; sonucun sütun adları **ilk** sorgudan gelir.
3. **`ORDER BY` / `LIMIT`** yalnızca en dıştaki bileşik sorguya uygulanır; tek bir kola uygulamak için o kolu **parantezle** (§5 Örnek 3).
4. **Öncelik (standart, PostgreSQL ve MySQL 8.0.31+):** `INTERSECT` > `UNION` = `EXCEPT` (soldan). **SQLite'ta üçü eşit önceliklidir** ve soldan sağa bağlanır. Parantezsiz zincir motorlar arasında farklı sonuç verir (§7 Tuzak 2).

`ALL` çeşitlerinin çokluk kuralı (multiset aritmetiği): eleman `x` solda `m`, sağda `n` kez geçiyorsa:

```
INTERSECT ALL → min(m, n) kopya
EXCEPT ALL    → max(m - n, 0) kopya
UNION ALL     → m + n kopya
```

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

Üç operatör ve altı çeşit **tam desteklenir**. Planda üç ayrı düğüm görürsün (§5 Örnek 8):

```
UNION ALL   → Append              (sadece uç uca ekler)
UNION       → HashAggregate / Unique üstünde Append   (tekilleştirme katmanı)
INTERSECT   → HashSetOp Intersect
EXCEPT      → HashSetOp Except
```

**Tip çözümlemesi katıdır.** `SELECT 1 UNION SELECT 'abc'` PostgreSQL'de **reddedilir**: tipsiz `'abc'` sabiti karşı taraftaki `integer`'a çevrilmeye çalışılır ve `invalid input syntax for type integer` verir. Sütun gerçekten `text` ise hata `UNION types integer and text cannot be matched` olur — PG, `integer` ile `text` arasında örtük dönüşüm yapmaz (§5 Örnek 7). Uyumlu tiplerde ise "en genel" tipe yükseltir: `int UNION numeric` → `numeric`. Bu, SQLite/MySQL'in sessiz metne-çevirmesinden ayrılan en önemli farktır.

`LATERAL` **tam desteklenir**: `CROSS JOIN LATERAL`, `LEFT JOIN LATERAL ... ON TRUE`, ve virgül sözdizimi (`FROM a, LATERAL (...)`). Bir `set-returning function` (ör. `generate_series`) `FROM`'da doğrudan çağrıldığında `LATERAL` **örtük**tir.

`CORRESPONDING` (standartta var, sütunları ada göre eşler) PostgreSQL'de **yoktur** — sözdizimi hatası verir.

#### 4.3 SQLite Davranışı [SQLite]

`UNION` / `UNION ALL` / `INTERSECT` / `EXCEPT` **var**. Ama:

- **`INTERSECT ALL` / `EXCEPT ALL` YOK.** `Parse error near "ALL"` (§5 Örnek 4 SQLite kanıtı). SQLite'ın `INTERSECT`/`EXCEPT`'i her zaman tekilleştirir.
- **`LATERAL` YOK.** `syntax error`. Grup başına top-N için **window function** (`row_number()`, 3.25+ ) kullanılır — SQLite 3.52 destekler (§5 Örnek 11 SQLite alternatifi).
- Tip sistemi zaten dinamik olduğundan `1 UNION 'abc'` sessizce çalışır (`1`, `abc`).

Kural: SQLite hedefliyorsan `LATERAL` yerine window function veya korelasyonlu skaler alt sorgu; `INTERSECT ALL` yerine `GROUP BY ... HAVING count(*)` ile çokluk elle sayılır.

#### 4.4 MySQL Davranışı [MySQL]

MySQL 8.4 LTS bu modülde PostgreSQL'e en yakın motordur — ama bir kritik boşlukla:

- `UNION` / `UNION ALL`: çok eski sürümlerden (4.0) beri var.
- `INTERSECT` / `EXCEPT` **ve** `INTERSECT ALL` / `EXCEPT ALL`: 8.0.31+ ile **var** (SQLite'ın aksine — §5 Örnek 4 MySQL'de çalıştı).
- `LATERAL` **var** (8.0.14+) — `JOIN LATERAL (...)` (§5 Örnek 10 MySQL çıktısı).
- **`FULL OUTER JOIN` YOK.** `ERROR 1064` (§5 Örnek 9). Bu yüzden mutabakat raporu MySQL'de `LEFT JOIN` `UNION` `RIGHT JOIN` ile taklit **edilmek zorunda** — ders kitabı egzersizi değil, gerçek zorunluluk.
- Tip çözümlemesi PG'den gevşek: `1 UNION 'abc'` sessizce çalışır.

→ EXPLAIN planı farkları [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'te derinleşecek.

#### 4.5 `EXCEPT` vs `NOT EXISTS` vs `NOT IN` — üçlü

Aynı "X'te var, Y'de yok" sorusunun üç yazımı ve NULL karşısındaki davranışları:

| Yazım | NULL güvenli? | Kopya davranışı | Not |
|---|---|---|---|
| `NOT EXISTS (korelasyonlu)` | ✅ Evet | Kopya korunur | [M06a](M06a_subquery_exists.md)'nın önerdiği; en esnek |
| `A EXCEPT B` | ✅ Evet | **Tekilleştirir** | En okunaklı; küme farkı |
| `A NOT IN (B)` | ❌ **Hayır** | — | B'de tek NULL → 0 satır ([M06a](M06a_subquery_exists.md) tuzağı) |

`EXCEPT`'in gizli tekilleştirmesi `NOT EXISTS`'ten ayrıştığı yer: A'da kopya satır varsa `EXCEPT` teke indirir, `NOT EXISTS` hepsini korur. Doğru seçim "sonuçta kopya istiyor muyum?" sorusuna bağlı.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

#### Örnek 1 — `UNION` vs `UNION ALL`: gizli `DISTINCT`

"Sipariş veren veya yorum yapan tüm kullanıcı id'leri":

```sql
-- (a) UNION ALL — ham birleştirme, kopyalar kalır
SELECT kullanici_id FROM siparisler
UNION ALL
SELECT kullanici_id FROM yorumlar;
-- (b) UNION — tekilleştirir
```

**Sayılar yan yana:**
```
 union_all | union_distinct
-----------+----------------
        18 |              6
```

18 ham satır (10 sipariş + 8 yorum), 6 farklı kullanıcı. `UNION` sessizce 12 satırı eledi. İstediğin "kaç kişi" ise `UNION` doğru; istediğin "kaç etkileşim" ise `UNION ALL` doğru — ve varsayılan yanlış cevabı verir.

#### Örnek 2 — `INTERSECT` ve `EXCEPT`: segment cebiri

```sql
-- INTERSECT: hem sipariş vermiş HEM onaylı yorum yapmış
SELECT kullanici_id FROM siparisler
INTERSECT
SELECT kullanici_id FROM yorumlar WHERE onaylandi
ORDER BY 1;
```
```
 kullanici_id
--------------
            4
            5
            6
            8
            9
(5 rows)
```

```sql
-- EXCEPT: sipariş vermiş AMA onaylı yorum yapmamış
SELECT kullanici_id FROM siparisler
EXCEPT
SELECT kullanici_id FROM yorumlar WHERE onaylandi
ORDER BY 1;
```
```
 kullanici_id
--------------
            7
(1 row)
```

Kullanıcı 7 sipariş verdi ama onaylı yorumu yok (yorumu var ama `onaylandi=false`). `EXISTS` zinciriyle de yazılabilirdi; küme cebiri bunun **doğal dilidir**.

#### Örnek 3 — `ORDER BY` / `LIMIT` konumu

```sql
-- (a) ORDER BY yalnızca en dışta — tüm sonucu sıralar
SELECT ad, fiyat FROM urunler WHERE kategori_id=4
UNION ALL
SELECT ad, fiyat FROM urunler WHERE kategori_id=6
ORDER BY fiyat DESC;
```
```
         ad         |  fiyat
--------------------+----------
 MacBook Pro 14 inc | 75000.00
 iPhone 15 Pro      | 55000.00
 Dell XPS 15 Laptop | 45000.00
(3 rows)
```

```sql
-- (b) İlk kola ORDER BY yazmaya çalış → HATA
SELECT ad FROM urunler ORDER BY fiyat DESC UNION ALL SELECT ad FROM urunler;
```
```
ERROR:  syntax error at or near "UNION"
```

```sql
-- (c) Her kola ayrı LIMIT → PARANTEZLE
(SELECT ad, fiyat FROM urunler WHERE kategori_id=4 ORDER BY fiyat DESC LIMIT 1)
UNION ALL
(SELECT ad, fiyat FROM urunler WHERE kategori_id=7 ORDER BY fiyat DESC LIMIT 1);
```
```
         ad         |  fiyat
--------------------+----------
 MacBook Pro 14 inc | 75000.00
 Samsung Galaxy S24 | 35000.00
(2 rows)
```

Kural: `ORDER BY`/`LIMIT` bir koldaysa o kol parantez içinde olmalı; parantezsiz `ORDER BY` yalnızca en sonda, tüm bileşiğe uygulanır.

#### Örnek 4 — `ALL` çeşitleri: çokluk aritmetiği (izole `test_m06b`)

```sql
-- a = {1×3, 2×2, 3×1},  b = {1×2, 2×1, 4×1}   (tezgâh: seed/tezgah/m06b.sql)
SELECT x FROM test_m06b.a INTERSECT     SELECT x FROM test_m06b.b;   -- tekil: {1, 2}
SELECT x FROM test_m06b.a INTERSECT ALL SELECT x FROM test_m06b.b;   -- çoklu: min → {1×2, 2×1}
SELECT x FROM test_m06b.a EXCEPT        SELECT x FROM test_m06b.b;   -- tekil: {3}
SELECT x FROM test_m06b.a EXCEPT ALL    SELECT x FROM test_m06b.b;   -- çoklu: m-n → {1×1, 2×1, 3×1}
```

**Gerçek çıktı (x, kopya sayısı):**
```
        op         | x | count
-------------------+---+-------
 a EXCEPT ALL b    | 1 |     1     ← 3-2=1
 a EXCEPT ALL b    | 2 |     1     ← 2-1=1
 a EXCEPT ALL b    | 3 |     1     ← 1-0=1
 a EXCEPT b        | 3 |     1     ← tekil: yalnız 3
 a INTERSECT ALL b | 1 |     2     ← min(3,2)=2
 a INTERSECT ALL b | 2 |     1     ← min(2,1)=1
 a INTERSECT b     | 1 |     1     ← tekil
 a INTERSECT b     | 2 |     1
```

**[SQLite]** aynı `ALL` denemesi:
```
Parse error near line 1: near "ALL": syntax error
  SELECT x FROM (VALUES (1),(1)) INTERSECT ALL SELECT 1;
```
SQLite'ta `INTERSECT ALL`/`EXCEPT ALL` yoktur. **[MySQL]** ise çalışır (§4.4).

#### Örnek 5 — SET operatörleri NULL'u eşit sayar (üç motor)

```sql
SELECT count(*) FROM (SELECT NULL EXCEPT SELECT NULL) a;      -- 0: NULL'lar eşleşip gitti
SELECT count(*) FROM (SELECT 1    EXCEPT SELECT NULL) b;      -- 1: 1 ≠ NULL
SELECT count(*) FROM (SELECT NULL INTERSECT SELECT NULL) c;   -- 1: NULL = NULL
SELECT count(*) FROM (SELECT NULL UNION SELECT NULL) d;       -- 1: tekilleşti
```

**Üç motorda birebir aynı** çıktı:
```
 null_except_null | bir_except_null | null_int_null | null_union_null
------------------+-----------------+---------------+-----------------
                0 |               1 |             1 |               1
```

Şimdi aynı "X'te var Y'de yok"u `NOT IN` ile karşılaştır:
```sql
SELECT (SELECT count(*) FROM (SELECT 1 AS x) t WHERE x NOT IN (SELECT NULL::int)) AS not_in_satir,
       (SELECT count(*) FROM (SELECT 1 EXCEPT SELECT NULL::int) e)                  AS except_satir;
```
```
 not_in_satir | except_satir
--------------+--------------
            0 |            1     ← NOT IN NULL yüzünden boş; EXCEPT doğru: 1 satır
```

**Bu, [M06a](M06a_subquery_exists.md) tuzağının panzehiri.** `NOT IN`'in NULL'da patladığı yerde `EXCEPT` doğru çalışır çünkü NULL'u kaçınılması gereken bir "bilinmeyen" değil, eşleştirilebilir bir değer sayar. (§7'de gerçek `adresler` tablosunda tekrarlanıyor.)

#### Örnek 6 — Sütun sayısı uyumsuzluğu (üç motor, üç mesaj)

```sql
SELECT id, isim FROM kullanicilar UNION SELECT id FROM urunler;
```
```
[PostgreSQL] ERROR:  each UNION query must have the same number of columns
[SQLite]     Parse error: SELECTs to the left and right of UNION do not have the same number of result columns
[MySQL]      ERROR 1222 (21000): The used SELECT statements have a different number of columns
```

Üçü de reddediyor — bu iyi. Sessizce yanlış hizalama olsaydı çok daha tehlikeli olurdu.

#### Örnek 7 — Tip çözümlemesi: PG katı, diğerleri gevşek

```sql
SELECT 1 UNION SELECT 'abc';
```
```
[PostgreSQL] ERROR:  invalid input syntax for type integer: "abc"   ← reddeder
[SQLite]     1 / abc                                                 ← metne çevirir
[MySQL]      1 / abc                                                 ← metne çevirir
```

PostgreSQL'de uyumlu tipler ise en genele yükseltilir:
```sql
SELECT pg_typeof(x) AS tip, x FROM (SELECT 1 AS x UNION SELECT 2.5) t ORDER BY x;
```
```
   tip   |  x
---------+-----
 numeric |   1     ← int, numeric'e yükseltildi
 numeric | 2.5
```

Taşıma notu: SQLite/MySQL'de çalışan `int UNION text` PostgreSQL'e taşındığında **patlar**. Sütunları bilinçli `::text` cast'le hizala.

#### Örnek 8 — SET operatörlerinin planları [PostgreSQL]

```sql
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF)
SELECT kullanici_id FROM siparisler UNION ALL SELECT kullanici_id FROM yorumlar;
```
```
 Append (actual rows=18 loops=1)
   ->  Seq Scan on siparisler (actual rows=10 loops=1)
   ->  Seq Scan on yorumlar (actual rows=8 loops=1)
```
`Append` = sadece uç uca ekle. Tekilleştirme yok, en ucuz düğüm.

```
-- UNION (ALL'sız)
 HashAggregate (actual rows=6 loops=1)
   Group Key: siparisler.kullanici_id
   Batches: 1  Memory Usage: 24kB
   ->  Append (actual rows=18 loops=1)
         ->  Seq Scan on siparisler (actual rows=10 loops=1)
         ->  Seq Scan on yorumlar (actual rows=8 loops=1)
```
`UNION`, `Append`'in üstüne bir `HashAggregate` koydu — işte gizli `DISTINCT`'in bedeli. 18 satır hash'lenip 6'ya indi.

```
-- INTERSECT / EXCEPT
 HashSetOp Intersect (actual rows=6 loops=1)   -- INTERSECT
 HashSetOp Except (actual rows=0 loops=1)       -- EXCEPT: yorum yapan herkes sipariş de vermiş
   ->  Append (...)  →  Subquery Scan ...
```
`HashSetOp` PostgreSQL'in küme kesişim/fark düğümü — her iki tarafı hash'ler, çokluğu sayar.

#### Örnek 9 — `LATERAL`: [M06a](M06a_subquery_exists.md)'nın çözemediği problem (grup başına top-N)

"Her müşterinin en pahalı **2** siparişi" — skaler alt sorgu bunu yapamaz:

```sql
SELECT k.isim, s.id AS siparis_id, s.toplam_tutar
FROM kullanicilar k
CROSS JOIN LATERAL (
    SELECT id, toplam_tutar FROM siparisler
    WHERE kullanici_id = k.id
    ORDER BY toplam_tutar DESC
    LIMIT 2
) s
ORDER BY k.isim, s.toplam_tutar DESC;
```
```
  isim  | siparis_id | toplam_tutar
--------+------------+--------------
 Can    |         10 |     38000.00
 Can    |          4 |     35000.00
 Emre   |          6 |      1500.00
 Fatma  |          3 |     55000.00
 Fatma  |          9 |     25000.00
 Mehmet |          2 |     75000.00
 Mehmet |          1 |     45000.00
 Selin  |          7 |     30000.00
 Zeynep |          5 |      3500.00
(9 rows)
```

`LATERAL`'ı kaldırırsan alt sorgu `k.id`'yi göremez:
```sql
SELECT k.isim, s.id FROM kullanicilar k
CROSS JOIN (SELECT id FROM siparisler WHERE kullanici_id = k.id LIMIT 2) s;
```
```
ERROR:  invalid reference to FROM-clause entry for table "k"
HINT:  To reference that table, you must mark this subquery with LATERAL.
```

PostgreSQL doğrudan çözümü söylüyor: `LATERAL` ekle.

#### Örnek 10 — `CROSS JOIN LATERAL` vs `LEFT JOIN LATERAL ... ON TRUE`

`CROSS JOIN LATERAL`, alt sorgu boş dönerse dış satırı **düşürür** (inner join gibi):
```sql
SELECT count(*) AS satir, count(DISTINCT k.id) AS kullanici
FROM kullanicilar k
CROSS JOIN LATERAL (SELECT id FROM siparisler WHERE kullanici_id=k.id
                    ORDER BY toplam_tutar DESC LIMIT 2) s;
```
```
 satir | kullanici
-------+-----------
     9 |         6      ← 10 kullanıcının yalnız 6'sı; siparişsizler düştü
```

`LEFT JOIN LATERAL ... ON TRUE` **hepsini korur** (siparişsizler NULL'la gelir):
```sql
SELECT k.isim, s.id AS siparis_id, s.toplam_tutar
FROM kullanicilar k
LEFT JOIN LATERAL (SELECT id, toplam_tutar FROM siparisler
                   WHERE kullanici_id=k.id ORDER BY toplam_tutar DESC LIMIT 2) s ON TRUE
ORDER BY k.id, s.toplam_tutar DESC NULLS LAST;
```
```
  isim  | siparis_id | toplam_tutar
--------+------------+--------------
 Sistem |            |                ← admin, siparişsiz ama korundu
 Ali    |            |
 Ayse   |            |
 Mehmet |          2 |     75000.00
 Mehmet |          1 |     45000.00
 ...
 Pasif  |            |                ← pasif kullanıcı da korundu
(13 rows)
```

Kural: "eşleşmeyeni de istiyorum" → `LEFT JOIN LATERAL ... ON TRUE`. `ON TRUE` zorunlu, çünkü `LATERAL` korelasyonu zaten `WHERE`'de kuruyor; `ON` koşulu ayrıca gerekli değil.

**[MySQL]** aynı sorgu (`JOIN LATERAL`) çalışır — iç birleşimli sürüm PG'de 9 satır, `LEFT JOIN LATERAL` sürümü 13 satır; MySQL'de aynı sayıların beklenir (MySQL bu denetimde yeniden çalıştırılmadı) (Can, Emre, Fatma, Mehmet...). **[SQLite]** `LATERAL`'ı desteklemez → window function alternatifi §11.

#### Örnek 11 — Tek `LATERAL` = çok metrik tek geçiş

[M06a](M06a_subquery_exists.md)'da her metrik ayrı korelasyonlu skaler alt sorguydu — tabloyu N kez tarar:

```sql
-- YÖNTEM A: 3 skaler alt sorgu → 3 ayrı tarama
SELECT k.isim,
       (SELECT count(*)          FROM siparisler s WHERE s.kullanici_id=k.id) AS adet,
       (SELECT sum(toplam_tutar) FROM siparisler s WHERE s.kullanici_id=k.id) AS ciro,
       (SELECT max(olusturma)::date FROM siparisler s WHERE s.kullanici_id=k.id) AS son
FROM kullanicilar k WHERE k.rol='musteri' ORDER BY k.id;
```

```sql
-- YÖNTEM B: tek LATERAL → tek tarama, hepsi birlikte
SELECT k.isim, m.adet, m.ciro, m.son
FROM kullanicilar k
LEFT JOIN LATERAL (
    SELECT count(*) AS adet, sum(toplam_tutar) AS ciro, max(olusturma)::date AS son
    FROM siparisler s WHERE s.kullanici_id = k.id
) m ON TRUE
WHERE k.rol='musteri' ORDER BY k.id;
```

**İkisi de aynı sonucu verir:**
```
  isim  | adet |   ciro    |    son
--------+------+-----------+------------
 Mehmet |    3 | 125300.00 | 2026-07-02
 Fatma  |    2 |  80000.00 | 2026-07-19
 Can    |    2 |  73000.00 | 2026-07-20
 ...
 Pasif  |    0 |           |              ← LEFT sayesinde 0'lı satır korundu
```

**Planlar farkı gösteriyor (§9'da süre):**
```
YÖNTEM A:  Seq Scan on kullanicilar
             SubPlan 1 → Aggregate (loops=7)   ← siparisler 3 kez taranır
             SubPlan 2 → Aggregate (loops=7)
             SubPlan 3 → Aggregate (loops=7)
YÖNTEM B:  Nested Loop Left Join
             Aggregate (loops=7)               ← siparisler 1 kez taranır
```

Kural: dış satır başına **birden çok** metrik hesaplıyorsan tek `LATERAL` = tek geçiş. Skaler alt sorgu her metrik için ayrı tarar.

**[SQLite]** — `LATERAL` yok; grup başına top-N için window function:
```sql
SELECT isim, siparis_id, toplam_tutar FROM (
  SELECT k.isim, s.id AS siparis_id, s.toplam_tutar,
         row_number() OVER (PARTITION BY k.id ORDER BY s.toplam_tutar DESC) AS rn
  FROM kullanicilar k JOIN siparisler s ON s.kullanici_id=k.id
) WHERE rn<=2 ORDER BY isim, toplam_tutar DESC;
```
Aynı 9 satırı verir. Bu, [M12](M12_window_functions.md)'ye (window functions) köprü — §9'da ikisini büyük veride ölçüp hangisinin ne zaman kazandığını göstereceğiz.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle:**
Örnek 1'in iki sorgusunu (`UNION` ve `UNION ALL`) çalıştır. `union_all=18`, `union_distinct=6` çıkmalı. Sonra Örnek 8'in `EXPLAIN`'ini al: `UNION`'da `HashAggregate` düğümünü, `UNION ALL`'da yalnız `Append`'i gör. Soru: 12 satırın kaybolduğu düğüm hangisi?

**SV2 — Modifiye Et & Hipotez Kur:**
Örnek 2'deki `INTERSECT`'i `EXCEPT`'e çevir, sonra iki tarafı yer değiştir (`yorumlar EXCEPT siparisler`). Çalıştırmadan **tahmin et**: her biri kaç satır? Sonra çalıştır. `EXCEPT`'in **yön-bağımlı** (A\B ≠ B\A), `INTERSECT`'in **simetrik** olduğunu doğrula.
Referans: `siparisler EXCEPT yorumlar(onaylı)` = `{7}` (1 satır); ters yön farklı küme verir.

**SV3 — Sıfırdan Yaz:**
Gereksinim: "Her **kategori** için en pahalı **1** ürünü, kategori adıyla listele; ürünü olmayan kategori çıkmasın." `LATERAL` ile yaz ve doğrula.
Referans çözüm ve çıktı:
```sql
SELECT kat.ad AS kategori, u.ad AS urun, u.fiyat
FROM kategoriler kat
CROSS JOIN LATERAL (SELECT ad, fiyat FROM urunler WHERE kategori_id=kat.id
                    ORDER BY fiyat DESC LIMIT 1) u
ORDER BY u.fiyat DESC;
```
```
 kategori   | urun                  | fiyat
------------+-----------------------+----------
 Laptop     | MacBook Pro 14 inc    | 75000.00
 iPhone     | iPhone 15 Pro         | 55000.00
 Android    | Samsung Galaxy S24    | 35000.00
 Masaüstü   | PC Gaming Tower       | 25000.00
 Bilgisayar | Mekanik Klavye Cherry |  3500.00
 Kadin      | Kadin Kislik Mont     |  2800.00
 Erkek      | Erkek Spor Ayakkabi   |  1800.00
(7 rows)
```
Not: `CROSS` kullandık, ürünsüz kategoriler (Elektronik, Telefon, Giyim üst kategorileri) düştü — gereksinim bunu istiyordu. "Ürünsüz kategori de görünsün" isteseydin `LEFT JOIN LATERAL ... ON TRUE`.

**SV4 — Üretim Senaryosu (ZORUNLU):**
§8'deki UNION tabanlı injection'ı **kendi elinle** izole `test_security` şemasında kur: bir ürün arama sorgusuna `%' UNION SELECT id,email,0 FROM gizli_kullanici--` enjekte edip e-postaların sızdığını gör. Sonra iki savunmayı da uygula ve **kanıtla**: (1) sütun sayısı/tip uyumsuzluğunun saldırıyı nasıl kırdığı, (2) parametreli sorgunun girdiyi veri olarak bağlayıp injection'ı tamamen etkisizleştirdiği. Şemayı sonunda `DROP SCHEMA test_security CASCADE` ile temizle.
SV4 tamamlanmadan modül bitmiş sayılmaz — UNION injection'ı elinle kurup kapatmadan "SET operatörü güvenlik yüzeyidir" cümlesi ezber kalır.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**Tuzak 1 — `UNION` refleksi para kaybettirir.**
`UNION`'ın gizli `DISTINCT`'i, eşit değerli meşru satırları eler:
```sql
SELECT birim_fiyat*miktar AS t FROM siparis_kalemleri UNION     SELECT 0;  -- yanlış
SELECT birim_fiyat*miktar AS t FROM siparis_kalemleri UNION ALL SELECT 0;  -- doğru
```
```
    op     | count |    sum
-----------+-------+-----------
 UNION     |    11 | 275300.00     ← 2 eşit-tutarlı kalem birleşti, 38.000 TL buhar oldu
 UNION ALL |    13 | 313300.00     ← doğru toplam
```
**Neden yanlış:** iki farklı kalemin cirosu tesadüfen eşitse tek satır sayılır. Toplamda `count(*)` ve `sum` ikisi de bozulur. **Doğrusu:** tekilleştirmeye ihtiyacın yoksa daima `UNION ALL`. **Kanıt:** yukarıdaki 313.300 ([M03](M03_join_turleri.md)'ten beri bilinen seed toplamı) `UNION` ile 275.300'e düşüyor.

**Tuzak 2 — Parantezsiz operatör zinciri.**
`INTERSECT`, `UNION`'dan yüksek öncelikli:
```sql
SELECT 1 UNION SELECT 2 INTERSECT SELECT 2;     -- {1, 2}  (önce 2 INTERSECT 2)
(SELECT 1 UNION SELECT 2) INTERSECT SELECT 2;   -- {2}     (niyetin buysa)
```
```
       ifade            | array_agg
------------------------+-----------
 1 UNION 2 INTERSECT 2  | {1,2}         ← INTERSECT önce bağlanır
 (1 UNION 2) parantezli | {2}
```
**Neden yanlış:** karışık zincir okuyucunun beklediği soldan-sağ sırayla çalışmaz — ve daha kötüsü, **motora göre farklı çalışır.** SQLite'ta küme operatörlerinin hepsi aynı önceliktedir ve soldan sağa bağlanır:
```sql
-- [SQLite]
SELECT 1 UNION SELECT 2 INTERSECT SELECT 2;     -- {2}  (önce 1 UNION 2, sonra INTERSECT 2)
```
Aynı metin PostgreSQL'de `{1, 2}`, SQLite'ta `{2}` döndürür. **Doğrusu:** birden fazla farklı operatör varsa **her zaman parantezle** — niyet açık olsun, sonuç taşınsın. (SQLite bileşik sorgu kollarında parantezi kabul etmez; orada alt sorguya sar: `SELECT * FROM (SELECT 1 UNION SELECT 2) INTERSECT SELECT 2`.)

**Tuzak 3 — `NOT IN` yerine `EXCEPT` (NULL güvenliği).**
Gerçek `adresler`/`siparisler`'de (bazı siparişlerde `adres_id` NULL):
```sql
SELECT count(*) FROM adresler WHERE id NOT IN (SELECT adres_id FROM siparisler);       -- 0  (YANLIŞ)
SELECT count(*) FROM (SELECT id FROM adresler EXCEPT SELECT adres_id FROM siparisler); -- 1  (DOĞRU)
```
Üç motorda da `NOT IN`→0, `EXCEPT`→1. `siparisler`'de 3 NULL `adres_id` var; `NOT IN` bunlardan biri yüzünden tüm sonucu `UNKNOWN`'a çevirip **hiçbir referanssız adresi bulamıyor**. `EXCEPT` NULL'u eşit sayıp doğru cevabı (adres 4 referanssız) veriyor. **Doğrusu:** olumsuz üyelikte `NOT EXISTS` veya `EXCEPT` — asla `NOT IN` ([M06a](M06a_subquery_exists.md) kuralının SET-operatörü uzantısı).

**Tuzak 4 — `LATERAL`'ı `CROSS` yazıp satır kaybetmek.**
Grup başına top-N'de `CROSS JOIN LATERAL` kullanırsan eşleşmesi olmayan dış satırlar sessizce düşer (Örnek 10: 10 kullanıcı → 6). "Tüm müşteriler görünsün, siparişsizler NULL'lı gelsin" istiyorsan `LEFT JOIN LATERAL ... ON TRUE`. Bu, [M03](M03_join_turleri.md)'teki `INNER` vs `LEFT JOIN` kararının `LATERAL`'daki tekrarıdır.

---

### 8. GÜVENLİK GÖZÜYLE — UNION tabanlı veri sızdırma

`UNION` bir saldırı yüzeyidir: filtresi zayıf bir sorguya iliştirilmiş `UNION SELECT`, saldırganın **başka tablolardan** sütun çekmesine izin verir. İzole `test_security` şemasında kanıtlandı.

**Zafiyet — string birleştirmeyle kurulmuş arama:**
```python
# YANLIS — girdi doğrudan SQL metnine giriyor
sql = "SELECT id, ad, fiyat FROM urun WHERE ad LIKE '%" + girdi + "%'"
```

Saldırgan `girdi` yerine şunu verirse:
```
%' UNION SELECT id, email, 0 FROM gizli_kullanici--
```
sorgu şuna dönüşür ve gerçek çıktı:
```
 id |       ad        | fiyat
----+-----------------+-------
  1 | Laptop          | 45000
  2 | Telefon         | 55000
  2 | user1@egitim.io |     0     ← sızıntı: e-posta "ad" sütununda
  1 | admin@egitim.io |     0     ← sızıntı
  3 | Klavye          |  3500
```
E-postalar ürün adı gibi geri döndü. Aynı teknikle `sifre_hash` de çekilebilir.

**Savunma 1 — sütun sayısı/tip uyumu bariyeri (kısmi).**
Saldırganın işe yaraması için sütun sayısını ve tiplerini **bilmesi** gerekir. Yanlış sayı hemen kırar:
```sql
... WHERE ad LIKE '%' UNION SELECT email FROM gizli_kullanici--%';
-- ERROR:  each UNION query must have the same number of columns
```
Bu bir **engel** ama savunma değil — saldırgan sütun sayısını deneme-yanılma ile bulur. Asıl savunma:

**Savunma 2 — parametreli sorgu (tam çözüm):**
```python
# DOGRU — girdi VERI olarak bağlanır, SQL metnine asla karışmaz
cur.execute("SELECT id, ad, fiyat FROM urun WHERE ad LIKE %s", ('%'+girdi+'%',))
```
İzole testte `PREPARE`/`EXECUTE` ile doğrulandı:
```sql
PREPARE ara(text) AS SELECT id, ad, fiyat FROM test_security.urun WHERE ad LIKE '%'||$1||'%';
EXECUTE ara('''  UNION SELECT id,email,0 FROM gizli_kullanici--');
```
```
 id | ad | fiyat
----+----+-------
(0 rows)              ← injection metni sıradan arama terimi oldu; 0 eşleşme
```
Girdi bir **değer**e bağlandığı için `UNION` anahtar kelime değil, aranan metnin parçası. Sızıntı imkânsız. Kural: kullanıcı girdisi hiçbir zaman SQL metnine birleştirilmez — her zaman parametre.

---

### 9. PERFORMANS BOYUTU

#### 9.1 `UNION` vs `UNION ALL` — ölçek (test_perf, 2×500K = 1M satır)

```
UNION ALL :  75 ms    (Append — sadece uç uca ekle)
UNION     : 271 ms    (Unique + Merge Append — 1M satır sıralanıp 200K'ya indi)
```
`UNION` planı:
```
 Unique (actual rows=200000 loops=1)
   ->  Merge Append (actual rows=1000000 loops=1)
         Sort Key: siparis.musteri_id
         ->  Index Scan ... (actual rows=500000)
         ->  Index Scan ... (actual rows=500000)
 Execution Time: 270.718 ms
```
Tekilleştirme 1M satırı sıralayıp 200K benzersize indirdi — **~3.6× yavaşlama**, saf semantik-dışı maliyet. Tekilleştirmeye ihtiyacın yoksa bedava değil, cezalı.

#### 9.2 `LATERAL` vs `ROW_NUMBER()` — index kritik (en çarpıcı ölçüm)

Aynı "grup başına top-3" iki yolla. **5 grup × 200K satır**, `(grup_id, skor DESC)` index'i mevcut (izole `test_m06b.olay`, 1M satır; tezgâh: `seed/tezgah/m06b.sql`):

```sql
-- LATERAL: her grup için index'ten ilk 3
EXPLAIN (ANALYZE, COSTS OFF)
SELECT g.id, o.skor
FROM test_m06b.grup g
CROSS JOIN LATERAL (SELECT skor FROM test_m06b.olay
                    WHERE grup_id = g.id ORDER BY skor DESC LIMIT 3) o;

-- ROW_NUMBER: tüm satırları numarala, ilk 3'ü süz
EXPLAIN (ANALYZE, COSTS OFF)
SELECT grup_id, skor
FROM (SELECT grup_id, skor,
             row_number() OVER (PARTITION BY grup_id ORDER BY skor DESC) AS rn
      FROM test_m06b.olay) t
WHERE rn <= 3;
```

```
LATERAL     :   0.10 ms     (grup başına index'ten ilk 3'ü çek, dur)
ROW_NUMBER  : 258.65 ms     (1M satırın tümünü tara, numarala, filtrele)
```
**Bu veri ve bu ayarlarla ~2500× fark.** Oran grup sayısına ve partisyon boyutuna göre değişir (§9.3'te tersine döner); taşınabilir olan oran değil, planların yapısıdır:
```
LATERAL — KAZANAN:
 Nested Loop (actual rows=15)
   ->  Seq Scan on grup (rows=5)
   ->  Limit (rows=3 loops=5)               ← grup başına yalnız 3 satır
         ->  Index Scan ... olay_grup_skor_idx (rows=3 loops=5)

ROW_NUMBER — KAYBEDEN:
 WindowAgg (actual rows=15)
   Run Condition: (row_number() <= 3)
   ->  Index Scan ... (actual rows=1000000)  ← TÜM 1M satırı okumak zorunda
```
`LATERAL` + `LIMIT` index'ten grup başına yalnız 3 satır çekip durur (`loops=5` × 3 = 15 satır). Window function ise sınıflandırmayı yapmak için **partition'ın tamamını** görmek zorunda — 1M satırı okur.

#### 9.3 Ama her zaman `LATERAL` kazanmaz — "çok grup, az partisyon"

Farklı dağılımda ölçüm tersine döner. **200K grup × 5 satır** (test_perf: her müşteriye 5 sipariş), tüm tabloyu tarayan geniş sorgu:
```
LATERAL     : ~475 ms    (200.000 kez Nested Loop iç tarafı çalışır)
ROW_NUMBER  : ~330 ms    (tek geçiş, tek sıralama)
```
Dar seçimde (1000 grup) ikisi de ~2 ms, window hafif önde. Kural netleşir:

| Durum | Kazanan | Neden |
|---|---|---|
| Az grup, dev partisyon, uygun index | **LATERAL** | index'ten grup başına N, gerisini okumaz (§9.2) |
| Çok grup, küçük partisyon, tam tarama | **ROW_NUMBER** | tek geçiş; LATERAL'ın döngü tekrarı pahalı (§9.3) |

**Uyarı ([ölçüm kuralı](../CALISMA_KURALLARI.md#ölçüm-kuralları)):** `test_perf`/`test_m06b` tamamen shared buffer'da; bu süreler CPU/plan farkını yansıtır, disk I/O'sunu değil. `LATERAL`'ın §9.2'deki zaferi **yapısal** (index'ten erken durma) — süre sadece onu görünür kılıyor.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Bütçe-fiili mutabakatı (`FULL OUTER JOIN` / MySQL'de `UNION` taklidi).**
İki kaynağı, hiçbir kalem düşmeden yan yana koymak. PostgreSQL/SQLite'ta `FULL OUTER JOIN`:
```sql
SELECT coalesce(b.kalem,f.kalem) AS kalem, b.tutar AS butce, f.tutar AS fiili,
       coalesce(f.tutar,0)-coalesce(b.tutar,0) AS sapma
FROM butce b FULL OUTER JOIN fiili f ON f.kalem=b.kalem ORDER BY 1;
```
```
 kalem  | butce  | fiili  | sapma
--------+--------+--------+--------
 kargo  |        |  12000 |  12000     ← yalnız fiilide
 kira   |  50000 |  52000 |   2000
 maas   | 300000 | 300000 |      0
 reklam |  80000 |        | -80000     ← yalnız bütçede
```
**[MySQL]** `FULL OUTER JOIN` yok (`ERROR 1064`) → `LEFT ∪ RIGHT`:
```sql
SELECT ... FROM butce b LEFT  JOIN fiili f ON f.kalem=b.kalem
UNION
SELECT ... FROM butce b RIGHT JOIN fiili f ON f.kalem=b.kalem ORDER BY 1;
```
Aynı 4 satırı üretir (MySQL'de doğrulandı). **`UNION` şart** (`UNION ALL` değil) — çünkü iki join'in **kesişimi** olan eşleşen satırlar (kira, maas) her iki tarafta da çıkar; `UNION` onları tekilleştirir. İşte `UNION`'ın gizli `DISTINCT`'inin **doğru** olduğu meşru durum.

**Desen 2 — "En son N olay" panosu (`LATERAL` top-N).**
Her kullanıcının/cihazın/kategorinin son N kaydını tek sorguda: her dış varlık için `LATERAL (... ORDER BY zaman DESC LIMIT N)`. Az varlık + dev geçmiş + `(varlik_id, zaman DESC)` index'i olan klasik pano senaryosu — §9.2'nin tam olarak kazandığı yer.

---

### 11. MİNİ PROJE — "Müşteri 360" (SET + LATERAL birlikte)

**Görev:** Hem sipariş vermiş **hem** yorum yapmış müşterileri seç (`INTERSECT`); her biri için en pahalı ürünü (`CROSS JOIN LATERAL`) ve yorum sayısını (`LEFT JOIN LATERAL`) tek sorguda getir.

```sql
WITH aktif AS (
    SELECT kullanici_id FROM siparisler
    INTERSECT
    SELECT kullanici_id FROM yorumlar
)
SELECT k.isim, k.soyisim, ust.ad AS en_pahali_urun, ust.birim_fiyat, ym.yorum_sayisi
FROM aktif a
JOIN kullanicilar k ON k.id = a.kullanici_id
CROSS JOIN LATERAL (
    SELECT u.ad, sk.birim_fiyat
    FROM siparisler s
    JOIN siparis_kalemleri sk ON sk.siparis_id = s.id
    JOIN urunler u ON u.id = sk.urun_id
    WHERE s.kullanici_id = k.id
    ORDER BY sk.birim_fiyat DESC, u.id     -- ürün fiyatına göre; u.id eşitlikte belirleyici
    LIMIT 1
) ust
LEFT JOIN LATERAL (
    SELECT count(*) AS yorum_sayisi FROM yorumlar y WHERE y.kullanici_id = k.id
) ym ON TRUE
ORDER BY ust.birim_fiyat DESC, k.isim;
```

**Gerçek çıktı:**
```
  isim  | soyisim |    en_pahali_urun     | birim_fiyat | yorum_sayisi
--------+---------+-----------------------+-------------+--------------
 Mehmet | Demir   | MacBook Pro 14 inc    |    75000.00 |            2
 Fatma  | Celik   | iPhone 15 Pro         |    55000.00 |            2
 Can    | Arslan  | Samsung Galaxy S24    |    35000.00 |            1
 Selin  | Kurt    | Pixel 8 Pro           |    30000.00 |            1
 Zeynep | Sahin   | Mekanik Klavye Cherry |     3500.00 |            1
 Emre   | Koc     | USB-C Hub 10 Port     |     1500.00 |            1
(6 rows)
```

> **Dikkat — sıralama anahtarı soruyla eşleşmeli.** "En pahalı ürün" ürünün **birim fiyatına** göre sıralanır. Sipariş toplamına (`s.toplam_tutar`) göre sıralamak "en pahalı siparişteki rastgele bir ürünü" verir: çok kalemli bir siparişte hangi ürünün döneceği belirsizdir. Can'ın satırında bu fark görünür: sipariş toplamı 38 000, en pahalı ürünü 35 000. Ayrıca `LIMIT 1`'li her sıralamaya benzersiz bir eşitlik bozucu (`u.id`) ekle ([M02](M02_select_temelleri.md) Örnek 12).

Tek sorguda üç kavram: `INTERSECT` (segment), `CROSS JOIN LATERAL` (top-1 ürün — segmentteki herkesin siparişi var, güvenle CROSS), `LEFT JOIN LATERAL` (sayaç). `WITH` [M07](M07_cte.md)'nin habercisi — aynı alt sorguyu okunur kıldı.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M06b](../cevaplar/M06b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Neden boş?** `SELECT durum FROM siparisler EXCEPT SELECT durum FROM siparisler` kaç satır döndürür ve neden? (İpucu: A\A.)
2. **Hatayı bul:** Bir geliştirici "aktif kullanıcı sayısı" için `SELECT count(*) FROM (SELECT kullanici_id FROM siparisler UNION ALL SELECT kullanici_id FROM yorumlar) t` yazdı ve 18 aldı, oysa 6 bekliyordu. Hata nerede, tek kelimeyle nasıl düzelir?
3. **Neden yavaş?** 5 kategorili, kategori başına 2 milyon ürünlü bir tabloda "kategori başına en pahalı 10 ürün" `ROW_NUMBER()` ile 4 saniye sürüyor. `(kategori_id, fiyat DESC)` index'i var. Hangi yeniden yazım bunu milisaniyeye indirir ve neden? (§9.2)
4. **NULL tuzağı:** `x NOT IN (SELECT y FROM t)` bazen boş dönüyor. Aynı mantığı NULL-güvenli yazmanın iki yolu nedir? Hangisi kopyaları korur? (§4.5)
5. **Motor farkı:** `SELECT 1 UNION SELECT 'abc'` neden MySQL'de çalışır da PostgreSQL'de hata verir? Taşırken ne yaparsın? (§5 Örnek 7)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| `UNION`/`UNION ALL` farkını satır sayısıyla açıklarım | ☐ Evet ☐ Hayır | SV1 |
| `INTERSECT`/`EXCEPT` ile segment yazarım; yön-bağımlılığı bilirim | ☐ Evet ☐ Hayır | SV2 |
| `ALL` çeşitlerinin çokluk aritmetiğini hesaplarım | ☐ Evet ☐ Hayır | §5 Örnek 4 |
| SET operatörlerinin NULL'u eşit saydığını, `NOT IN`'in tersini bilirim | ☐ Evet ☐ Hayır | §7 Tuzak 3 |
| `LATERAL` ile grup başına top-N yazarım | ☐ Evet ☐ Hayır | SV3 |
| `CROSS` vs `LEFT JOIN LATERAL` kararını veririm | ☐ Evet ☐ Hayır | §5 Örnek 10 |
| `LATERAL` mı window mı — index'e göre seçerim | ☐ Evet ☐ Hayır | §9.2/9.3 |
| UNION injection'ı kurar ve parametreli sorguyla kaparım | ☐ Evet ☐ Hayır | SV4 |
| MySQL'de `FULL OUTER JOIN`'i `UNION` ile taklit ederim | ☐ Evet ☐ Hayır | §10 Desen 1 |

---

### 14. ÖZET KART
```
M06b — KÜME OPERATÖRLERİ + LATERAL
─────────────────────────────────────────────
Temel Kavram     : SET = satır kümeleri üzerinde dikey cebir;
                   LATERAL = dış satırı gören, tablo döndüren FROM alt sorgusu
Anahtar Sözdizimi:
  A UNION [ALL] B          -- birleşim (ALL: tekilleştirme yok)
  A INTERSECT [ALL] B      -- kesişim
  A EXCEPT [ALL] B         -- fark (yön-bağımlı: A\B ≠ B\A)
  ... CROSS JOIN LATERAL (SELECT ... WHERE x=dis.x ORDER BY ... LIMIT N) t
  ... LEFT  JOIN LATERAL (...) t ON TRUE   -- eşleşmesizi koru
Altın Kural      : Tekilleştirme istemiyorsan UNION ALL. Olumsuz üyelikte
                   NOT IN değil EXCEPT/NOT EXISTS. Farklı operatör zincirini parantezle.
Tuzak            : UNION'ın gizli DISTINCT'i eşit satırları eler → para/sayı kaybı
─────────────────────────────────────────────
Motor farkı: SQLite → LATERAL yok, INTERSECT/EXCEPT ALL yok (window kullan)
             MySQL  → hepsi var AMA FULL OUTER JOIN yok (UNION ile taklit)
             PG     → hepsi var; tip çözümlemesi KATI (int UNION 'abc' reddedilir)
```

---

### 15. İLERİ OKUMA
- PostgreSQL 17 — *Combining Queries (UNION, INTERSECT, EXCEPT)*: postgresql.org/docs/17/queries-union.html
- PostgreSQL 17 — *LATERAL Subqueries*: postgresql.org/docs/17/queries-table-expressions.html#QUERIES-LATERAL
- PostgreSQL 17 — *UNION, CASE, and Related Constructs* (tip çözümlemesi): postgresql.org/docs/17/typeconv-union-case.html
- SQLite — *Compound SELECT Statements*: sqlite.org/lang_select.html#compound
- MySQL 8.4 — *Set Operations (UNION, INTERSECT, EXCEPT)*: dev.mysql.com/doc/refman/8.4/en/set-operations.html
- MySQL 8.4 — *Lateral Derived Tables*: dev.mysql.com/doc/refman/8.4/en/lateral-derived-tables.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde alt sorgunun iki yeni yüzünü kurduk: **SET operatörleri** (iki sorgunun sonucunu küme cebiriyle birleştir/kesiştir/farkla) ve **`LATERAL`** (dış satır başına bir tablo üret — [M06a](M06a_subquery_exists.md)'nın çözemediği grup-başına-top-N). Mini projede üçünü tek sorguda birleştirdik ve o sorgu `WITH aktif AS (...)` ile başladı.

İşte sınır. Sorgular büyüdükçe iç içe alt sorgular, tekrarlanan `LATERAL`'lar ve uzun `FROM` listeleri okunamaz hâle geliyor. Mini projedeki `WITH` bunu daha şimdiden hafifletti — ama yüzeyine dokunduk. **[M07](M07_cte.md) — CTE (Common Table Expressions)** `WITH`'i tam kurar: alt sorguları isimlendirip yukarı taşımak, aynı ara sonucu bir kez tanımlayıp defalarca kullanmak, ve `WITH RECURSIVE` ile kategori hiyerarşisi gibi **kendine referans veren** sorguları yazmak (seed'deki `kategoriler.ust_id` tam bunun için var). [M06b](M06b_set_lateral.md)'nin `LATERAL`'ı ile [M07](M07_cte.md)'nin recursive CTE'si birlikte, imperatif döngüye hiç düşmeden ağaç ve graf gezmeni sağlayacak.

**[M07](M07_cte.md)'ye geçmeden SV4'ü tamamla.** UNION injection'ı kendi elinle kurup parametreli sorguyla kapatmadan, SET operatörlerinin yalnız bir sorgu aracı değil aynı zamanda bir **saldırı yüzeyi** olduğunu içselleştiremezsin.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)

### ➡️ Sıradaki Modüller
- [M07 — CTE — Common Table Expressions](M07_cte.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](M03_join_turleri.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- `UNION`
- `UNION ALL`
- `INTERSECT`
- `INTERSECT ALL`
- `EXCEPT`
- `EXCEPT ALL`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
