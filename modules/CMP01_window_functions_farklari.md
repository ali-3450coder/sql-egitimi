---
id: CMP-01
title: "CMP-01: Window Functions Farkları"
subtitle: "PostgreSQL vs MySQL — GROUPS, EXCLUDE, NULL Sıralaması"
phase: "CMP Karşılaştırma"
difficulty: uzman
motors: [postgresql, mysql, sqlite]
tags:
  - karşılaştırma
  - postgresql
  - mysql
  - window-functions
  - motor-farkı
  - null-sıralaması
prereqs: ["[[M12_window_functions|M12]]", "[[M11_query_planner_explain|M11]]", "[[M10a_btree_secim_stratejisi|M10a]]"]
next: ["[[CMP03a_plan_dili_fiziksel_yerlesim|CMP-03a]]", "[[CMP03b_indexin_ikinci_yuzu|CMP-03b]]"]
kavramlar: ["GROUPS telafisi", "EXCLUDE telafisi", "NULL-sıralaması", "pencere-paylaşımı", "Run Condition", "Materialize", "tersinir-agrega"]
ozet: "SESSİZ FARK: aynı SQL, aynı veri → PG Ayşe(NULL!) / MySQL Ali(90) → en iyi 3'te üç farklı isim. Pencere paylaşımı ~2.05×."
type: modül
---

# MODÜL [CMP-01](CMP01_window_functions_farklari.md): WINDOW FUNCTIONS FARKLARI — PostgreSQL vs MySQL
## Faz: Uzmanlık (Karşılaştırma) | Motor: PostgreSQL 17 · MySQL 8.4 · SQLite 3.52 (kontrast) | Süre: ~3.5 saat

---

### META
- **Bağımlılık:** [M12](M12_window_functions.md) (Window Functions), [M11](M11_query_planner_explain.md) (plan okuma), [M10a](M10a_btree_secim_stratejisi.md) (index seçimi)
- **Sonraki:** [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md) (EXPLAIN planı farkları) — ikisi birbirinden bağımsız
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/cmp01.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** `GROUPS` frame, `EXCLUDE`, `FILTER`, `null_treatment`, NULL sıralaması, pencere paylaşımı, `Run Condition`, ara maddeleştirme (materialization), tersinir agrega

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** MySQL 8.4'te bulunmayan window özelliklerini (`GROUPS`, `EXCLUDE`, `FILTER`, `NULLS FIRST/LAST`) ve iki motorun varsayılan NULL sıralamasını.
- **Anlar:** Eksik bir özelliğin neden bazen *cebirsel olarak* telafi edilebildiğini, bazen edilemediğini — tersinir agrega ile tersinir olmayan agrega arasındaki farkı.
- **Uygular:** `GROUPS`, `EXCLUDE` ve `FILTER` kullanan bir PG sorgusunu MySQL'de çalışan ve **birebir aynı sonucu veren** bir sorguya çevirir.
- **Analiz eder:** Bir window sorgusunun iki motorda farklı sonuç vermesinin kökünü ayırır: eksik özellik mi (hata verir), yoksa farklı varsayılan mı (sessizce yanlışlar).
- **Değerlendirir:** Bir telafinin bedelini ölçer ve kabul edilebilir olup olmadığına karar verir.
- **Yeni durumda üretir:** İki motorda da aynı sonucu veren, taşınabilir bir analitik rapor yazar.

---

### 2. NEDEN BU MODÜL VAR?

[M12](M12_window_functions.md) window fonksiyonlarını öğretti ve §4.5'te bir karşılaştırma tablosu bıraktı: `GROUPS` ve `EXCLUDE` MySQL'de yok. Tablo farkı **ilan etti**, ama tek cümleyle geçti: *"MySQL'de karşılığını elle yazmak gerekir."* Nasıl yazılacağı yazılmadı. Bu modül o cümlenin borcunu ödüyor.

Somut acı iki katmanlı. Birinci katman **gürültülü**: PG'de yazılmış rapor MySQL'e taşınır, `ERROR 1235` alır, ekip özelliği elle yazar. Can sıkıcı ama güvenli — motor bağırdı.

İkinci katman **sessiz** ve tehlikeli olan bu. Aynı raporun içinde `ORDER BY skor DESC` var. Hiçbir hata yok. Rapor çalışıyor. Ama "en iyi 3 satıcı" listesi iki motorda **farklı üç kişi** döndürüyor, çünkü NULL'ların nereye düştüğü farklı. Kimse fark etmiyor; çünkü fark etmek için iki motoru yan yana koşturmak gerekiyor — ki bu modülün tam olarak yaptığı şey.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

Bir window fonksiyonu üç şeyle tanımlanır: **bölümleme** (hangi satırlar birlikte), **sıralama** (hangi sırayla) ve **frame** (o sıra içinde hangi komşular). İki motor da bu üçlüyü uygular — ama üç farklı yerde ayrışırlar:

**(a) Frame kelime dağarcığı farklı.** `ROWS` ve `RANGE` ikisinde de var; `GROUPS` ve `EXCLUDE` yalnız PG'de. Bu bir *ifade gücü* farkı: MySQL'de söylenemeyen bir şey var.

**(b) Eksik ifade gücü bazen geri kazanılabilir.** `sum` gibi **tersinir** (invertible) bir agregada "şunu hariç tut" demek, çıkarmakla aynı şeydir: `EXCLUDE CURRENT ROW` ≡ `toplam − kendi_değerim`. Ama `max` tersinir değildir — maksimumu çıkaramazsın, çünkü çıkardıktan sonra maksimumun ne olduğunu bilmiyorsun. Burada telafi cebirden çıkar ve **algoritma değiştirmek** zorunda kalırsın; bedeli de o zaman ortaya çıkar.

**(c) Sıralamanın *varsayılanı* farklı.** İkisi de `ORDER BY` uygular ama NULL'ları farklı yere koyar. Bu ifade gücü farkı değil, **sessiz semantik** farkıdır: hata vermez, sonucu değiştirir.

**Anahtar sezgi:** Eksik özellik seni **durdurur** ve öğretir; farklı varsayılan seni **geçirir** ve yanıltır. Taşımada asıl tehlike, motorun reddettiği şey değil — kabul ettiği şeydir.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
SQL:2003 window fonksiyonlarını, SQL:2011 `GROUPS` frame'ini ve `EXCLUDE` cümlesini tanımlar. `FILTER` SQL:2003'te agrega için tanımlıdır. `NULLS FIRST/LAST` SQL:2003'te `ORDER BY` için standarttır. `null_treatment` (`RESPECT`/`IGNORE NULLS`) ve `FROM FIRST`/`FROM LAST` de standarttadır. **Hiçbir motor standardın tamamını uygulamıyor** — ama farklı parçalarını eksik bırakıyorlar.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- `ROWS`/`RANGE`/`GROUPS` **üçü de** var; `EXCLUDE`'un dört çeşidi de var; `FILTER` window agregalarıyla çalışır.
- `ORDER BY` varsayılanı: **`ASC` → `NULLS LAST`, `DESC` → `NULLS FIRST`** (NULL'lar "en büyük" sayılır). `NULLS FIRST/LAST` açıkça yazılabilir.
- `IGNORE NULLS` / `FROM LAST` **gramerde yok** → `syntax error`.
- `count(DISTINCT …) OVER ()` gramerce kabul edilir, planlayıcı reddeder.
- Uyumlu pencereleri **birleştirir** (tek `WindowAgg`); `Run Condition` (15+) ile `row_number() <= N` filtresini window düğümünün içine iter.
- `dense_rank()` **`bigint`** (işaretli) döndürür.

#### 4.3 MySQL Davranışı [MySQL]
- `ROWS`/`RANGE` var, **`GROUPS` yok**; **`EXCLUDE` yok**; **`FILTER` yok**.
- `ORDER BY` varsayılanı: **NULL'lar "en küçük"** → `ASC`'de başta, `DESC`'te sonda. **`NULLS FIRST/LAST` sözdizimi yok** (`ERROR 1064`).
- `RESPECT NULLS` **kabul edilir ve çalışır**; `IGNORE NULLS` ve `FROM LAST` gramerde tanınır ama **uygulanmaz** (`ERROR 1235`).
- Pencereleri **birleştirmez** — birebir aynı `OVER` bile iki ayrı adımda hesaplanır, araya geçici tablo girer.
- Türetilmiş tabloyu **maddeleştirir** (`Materialize`); window çıktısı üzerindeki filtre ancak maddeleştirmeden **sonra** uygulanır.
- `dense_rank()` **`bigint unsigned`** döndürür — çıkarma içeren telafilerde taşma riski (§7 T3).

#### 4.4 SQLite Davranışı [SQLite] — kontrast
SQLite bu karşılaştırmada **üçüncü taraf** olarak duruyor ve ilginç bir yerde: **MySQL'in varsayılanına, PostgreSQL'in sözdizimine** sahip.
- `GROUPS` ✅ · `EXCLUDE` ✅ ([M12](M12_window_functions.md)'de PG ile birebir ölçüldü) · `FILTER` ✅ · `NULLS FIRST/LAST` ✅
- Varsayılan NULL sırası: MySQL gibi (NULL en küçük).
- `IGNORE NULLS` ❌ · `count(DISTINCT) OVER` ❌

[M12](M12_window_functions.md)'nin "SQLite bu konuda MySQL'i geçiyor" bulgusu bu modülde **iki yeni kanıtla** genişledi (`FILTER`, `NULLS LAST`). "Küçük motor daha az yetenekli" varsayımı window fonksiyonlarında yanlıştır.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

**Semantik tezgahı** — [M12](M12_window_functions.md)'nin 10 satırlık, **elle doğrulanabilir** tablosu iki motorda simetrik kuruldu (`test_cmp01.satis` / `test_cmp01.satis`). Öğrenci bu sayıları [M12](M12_window_functions.md)'de kâğıt üzerinde doğruladı; burada aynı tezgahı kullanmak karşılaştırmayı ücretsiz kılıyor.

```
 id | bolge | satici | ay | tutar     Kuzey toplamı  : 850.00
----+-------+--------+----+--------   Guney toplamı  : 1700.00
  1 | Kuzey | Ali    |  1 | 100.00    Genel          : 2550.00
  2 | Kuzey | Ali    |  2 | 150.00
  3 | Kuzey | Ayse   |  1 | 100.00    Ay=1 Kuzey     : 400.00
  4 | Kuzey | Ayse   |  2 | 300.00    Ay=1 Guney     : 850.00
  5 | Kuzey | Mehmet |  1 | 200.00
  6 | Guney | Fatma  |  1 | 400.00
  7 | Guney | Fatma  |  2 | 250.00
  8 | Guney | Zeynep |  1 | 400.00
  9 | Guney | Emre   |  1 |  50.00
 10 | Guney | Emre   |  2 | 600.00
```

**Ölçek tezgahı** (§5 Bölüm E): `olay`, **1 000 000 satır / 200 000 grup**, iki motorda simetrik. Tüm PG ölçümleri `SET jit = off` ile.

**NULL tezgahı** (Bölüm D): `olcum` — 5 satır, ikisi `NULL`.

**PostgreSQL kurulumu:** `psql -d sql_egitim -f seed/tezgah/cmp01.sql`, sonra `SET search_path = test_cmp01, egitim, public;`. MySQL tarafı aynı tabloları aynı formülle kurar (betikteki `INSERT ... SELECT` ifadeleri MySQL 8.4'te `WITH RECURSIVE` sayı üreteciyle yazılmalıdır).

---

#### BÖLÜM A — ORTAK ZEMİN: FARKIN NEREDE **BAŞLAMADIĞI**

Farkları görmeden önce aynılığın sınırını çizmek gerekir. Temel `OVER`, `PARTITION BY`, sıralama fonksiyonları, `WINDOW` cümlesi ve **varsayılan frame** iki motorda aynıdır.

```sql
-- [Örnek 1]: Aynı sorgu, iki motor — WINDOW cümlesi + 6 fonksiyon
SELECT satici, tutar,
       row_number() OVER w AS rn, rank() OVER w AS rk, dense_rank() OVER w AS dr,
       sum(tutar)   OVER w AS kum,
       lag(tutar)   OVER w AS onceki,
       first_value(tutar) OVER w AS ilk
FROM satis WHERE bolge='Kuzey'
WINDOW w AS (ORDER BY tutar)
ORDER BY tutar, satici;
```

**Çıktı — PostgreSQL 17.10:**
```
 satici | tutar  | rn | rk | dr |  kum   | onceki |  ilk   
--------+--------+----+----+----+--------+--------+--------
 Ali    | 100.00 |  1 |  1 |  1 | 200.00 |        | 100.00
 Ayse   | 100.00 |  2 |  1 |  1 | 200.00 | 100.00 | 100.00
 Ali    | 150.00 |  3 |  3 |  2 | 350.00 | 100.00 | 100.00
 Mehmet | 200.00 |  4 |  4 |  3 | 550.00 | 150.00 | 100.00
 Ayse   | 300.00 |  5 |  5 |  4 | 850.00 | 200.00 | 100.00
(5 rows)
```

**Çıktı — MySQL 8.4.10:**
```
+--------+--------+----+----+----+--------+--------+--------+
| satici | tutar  | rn | rk | dr | kum    | onceki | ilk    |
+--------+--------+----+----+----+--------+--------+--------+
| Ali    | 100.00 |  1 |  1 |  1 | 200.00 |   NULL | 100.00 |
| Ayse   | 100.00 |  2 |  1 |  1 | 200.00 | 100.00 | 100.00 |
| Ali    | 150.00 |  3 |  3 |  2 | 350.00 | 100.00 | 100.00 |
| Mehmet | 200.00 |  4 |  4 |  3 | 550.00 | 150.00 | 100.00 |
| Ayse   | 300.00 |  5 |  5 |  4 | 850.00 | 200.00 | 100.00 |
+--------+--------+----+----+----+--------+--------+--------+
```

**Yorum:** Hücreler birebir aynı. Tek görünür fark `onceki` sütununun ilk satırı — psql `NULL`'u boş basar, mysql `NULL` yazar; bu **istemci biçimlendirmesi**, semantik değil.

Kritik olan `kum` sütunu: iki eşit satır (100.00) için **ikisi de 200.00** dedi. Bu, `ORDER BY` varsa varsayılan frame'in `RANGE UNBOUNDED PRECEDING AND CURRENT ROW` olduğunun ve **eşit satırların (peer) birlikte** frame'e girdiğinin kanıtıdır — [M12](M12_window_functions.md)'nin en pahalı tuzağı iki motorda da **aynı** davranıyor. İyi haber: [M12](M12_window_functions.md)'de öğrenilen frame refleksi taşınabilir.

**Adlandırılmış pencere türetme** de ikisinde çalışır (`w2 AS (w ORDER BY …)` → ikisinde de `1500.00`).

---

#### BÖLÜM B — MySQL'DE OLMAYAN VE TELAFİSİ

##### B.1 `GROUPS` frame

`ROWS` fiziksel satır sayar, `RANGE` değer uzaklığına bakar, `GROUPS` ise **eşit değer gruplarını** sayar. MySQL'de yok:

```
MySQL> SELECT sum(tutar) OVER (ORDER BY tutar GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW) x FROM satis;
ERROR 1235 (42000): This version of MySQL doesn't yet support 'GROUPS'
```

**Telafi fikri:** `GROUPS` "grup mesafesi" demektir. `dense_rank()` zaten satırlara **grup numarası** verir — ardışık ve eşitleri aynı numarada toplayan bir sayaç. O hâlde `tutar` üzerinde `GROUPS N PRECEDING`, `dense_rank` üzerinde `RANGE N PRECEDING`'e eşittir.

```sql
-- [Örnek 2]: PG'de yerleşik GROUPS ile telafiyi YAN YANA koy — fark sütunu kanıttır
WITH g AS (SELECT tutar, dense_rank() OVER (ORDER BY tutar) AS grp
           FROM satis WHERE bolge='Kuzey')
SELECT tutar, grp,
  sum(tutar) OVER (ORDER BY tutar GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW) AS groups_yerlesik,
  sum(tutar) OVER (ORDER BY grp   RANGE  BETWEEN 1 PRECEDING AND CURRENT ROW) AS telafi,
  sum(tutar) OVER (ORDER BY tutar GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW)
  - sum(tutar) OVER (ORDER BY grp RANGE BETWEEN 1 PRECEDING AND CURRENT ROW)  AS fark
FROM g ORDER BY tutar;
```

**Çıktı — PostgreSQL 17.10:**
```
 tutar  | grp | groups_yerlesik | telafi | fark 
--------+-----+-----------------+--------+------
 100.00 |   1 |          200.00 | 200.00 | 0.00
 100.00 |   1 |          200.00 | 200.00 | 0.00
 150.00 |   2 |          350.00 | 350.00 | 0.00
 200.00 |   3 |          350.00 | 350.00 | 0.00
 300.00 |   4 |          500.00 | 500.00 | 0.00
(5 rows)
```

**Plan Yorumu / Doğrulama:** `fark` sütunu her satırda `0.00`. Eşdeğerlik **iddia edilmedi, ölçüldü** — ve aynı motorda ölçüldü, yani fark motordan değil formülasyondan gelemez.

Aynı telafi MySQL'de — **`CAST` ile** (nedeni §7 T3'te, SV2'de canlı yakalandı):

```sql
WITH g AS (SELECT tutar, CAST(dense_rank() OVER (ORDER BY tutar) AS SIGNED) AS grp
           FROM satis WHERE bolge='Kuzey')
SELECT tutar, grp, sum(tutar) OVER (ORDER BY grp RANGE BETWEEN 1 PRECEDING AND CURRENT ROW) AS telafi
FROM g ORDER BY tutar;
```

**Çıktı — MySQL 8.4.10:**
```
+--------+-----+--------+
| tutar  | grp | telafi |
+--------+-----+--------+
| 100.00 |   1 | 200.00 |
| 100.00 |   1 | 200.00 |
| 150.00 |   2 | 350.00 |
| 200.00 |   3 | 350.00 |
| 300.00 |   4 | 500.00 |
+--------+-----+--------+
```

PG'nin **yerleşik** `GROUPS` sütunuyla MySQL'in **telafi** sütunu birebir: `200/200/350/350/500`.

##### B.2 `EXCLUDE` — dört çeşit

```sql
-- [Örnek 3]: PG'de dört EXCLUDE çeşidi (frame = tüm bölüm)
SELECT tutar,
  sum(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE NO OTHERS)   AS e_no,
  sum(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE CURRENT ROW) AS e_cur,
  sum(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE GROUP)       AS e_grp,
  sum(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE TIES)        AS e_ties
FROM satis WHERE bolge='Kuzey' ORDER BY tutar;
```

**Çıktı — PostgreSQL 17.10:**
```
 tutar  |  e_no  | e_cur  | e_grp  | e_ties 
--------+--------+--------+--------+--------
 100.00 | 850.00 | 750.00 | 650.00 | 750.00
 100.00 | 850.00 | 750.00 | 650.00 | 750.00
 150.00 | 850.00 | 700.00 | 700.00 | 850.00
 200.00 | 850.00 | 650.00 | 650.00 | 850.00
 300.00 | 850.00 | 550.00 | 550.00 | 850.00
(5 rows)
```

([M12](M12_window_functions.md)'nin `750/650/750` üçlüsü aynen tekrarlandı — tezgah aynı olduğu için sayılar da aynı.)

**Telafi cebiri.** İki yardımcı büyüklük yeter: `t` = frame toplamı, `akran` = **eşit değer grubunun** toplamı. `akran`'ı window ile ifade etmenin temiz yolu `RANGE BETWEEN CURRENT ROW AND CURRENT ROW`'dur — bu tam olarak peer grubudur.

| PG cümlesi | Telafi |
|---|---|
| `EXCLUDE NO OTHERS` | `t` |
| `EXCLUDE CURRENT ROW` | `t - tutar` |
| `EXCLUDE GROUP` | `t - akran` |
| `EXCLUDE TIES` | `t - akran + tutar` |

```sql
-- [Örnek 4]: MySQL — dört çeşidin tamamı window + aritmetikle
SELECT tutar, t AS e_no_telafi, t - tutar AS e_cur_telafi,
       t - akran AS e_grp_telafi, t - akran + tutar AS e_ties_telafi
FROM (SELECT tutar,
        sum(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS t,
        sum(tutar) OVER (ORDER BY tutar RANGE BETWEEN CURRENT ROW AND CURRENT ROW) AS akran
      FROM satis WHERE bolge='Kuzey') s
ORDER BY tutar;
```

**Çıktı — MySQL 8.4.10:**
```
+--------+-------------+--------------+--------------+---------------+
| tutar  | e_no_telafi | e_cur_telafi | e_grp_telafi | e_ties_telafi |
+--------+-------------+--------------+--------------+---------------+
| 100.00 |      850.00 |       750.00 |       650.00 |        750.00 |
| 100.00 |      850.00 |       750.00 |       650.00 |        750.00 |
| 150.00 |      850.00 |       700.00 |       700.00 |        850.00 |
| 200.00 |      850.00 |       650.00 |       650.00 |        850.00 |
| 300.00 |      850.00 |       550.00 |       550.00 |        850.00 |
+--------+-------------+--------------+--------------+---------------+
```

**20 hücrenin 20'si de PG'nin yerleşik çıktısıyla aynı.**

##### B.3 ★ TELAFİNİN SINIRI — tersinir olmayan agrega

Yukarıdaki tablonun tamamı **tek bir varsayıma** dayanıyor: `sum` tersinirdir, yani "çıkar" diyebilirsin. `max` için bu varsayım çöker.

```sql
-- [Örnek 5]: PG — max ile EXCLUDE CURRENT ROW
SELECT tutar,
  max(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)                     AS max_tam,
  max(tutar) OVER (ORDER BY tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE CURRENT ROW) AS max_haric
FROM satis WHERE bolge='Kuzey' ORDER BY tutar;
```

**Çıktı — PostgreSQL 17.10:**
```
 tutar  | max_tam | max_haric 
--------+---------+-----------
 100.00 |  300.00 |    300.00
 100.00 |  300.00 |    300.00
 150.00 |  300.00 |    300.00
 200.00 |  300.00 |    300.00
 300.00 |  300.00 |    200.00
(5 rows)
```

Son satıra bak: `max_tam` 300 iken `max_haric` **200**. Bu 200 sayısı `max_tam`'dan hiçbir aritmetikle üretilemez — veride *ikinci büyük* değerdir ve onu bilmek için **veriye tekrar bakmak** gerekir. Telafi burada cebirden çıkıp **algoritmaya** dönüşür:

```sql
-- [Örnek 6]: MySQL — korelasyonlu alt sorgu (tek seçenek)
SELECT s.tutar,
  max(s.tutar) OVER (ORDER BY s.tutar ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS max_tam,
  (SELECT max(s2.tutar) FROM satis s2 WHERE s2.bolge=s.bolge AND s2.id<>s.id)                   AS max_haric_telafi
FROM satis s WHERE s.bolge='Kuzey' ORDER BY s.tutar;
```

**Çıktı — MySQL 8.4.10:**
```
+--------+---------+------------------+
| tutar  | max_tam | max_haric_telafi |
+--------+---------+------------------+
| 100.00 |  300.00 |           300.00 |
| 100.00 |  300.00 |           300.00 |
| 150.00 |  300.00 |           300.00 |
| 200.00 |  300.00 |           300.00 |
| 300.00 |  300.00 |           200.00 |
+--------+---------+------------------+
```

Doğru — ama artık **satır başına bir alt sorgu** koşuyoruz. Bedeli §5 Bölüm E.5'te ölçüldü ve küçük değil.

> **Kural:** `EXCLUDE` telafisi yazmadan önce agreganın tersinir olup olmadığını sor. `sum`/`count`/`avg` tersinir (çıkarılabilir). `max`/`min`/`string_agg` **değil** — onlarda telafi bir *algoritma değişikliğidir*, bir *aritmetik hile* değil.

##### B.4 `FILTER`

```
MySQL> SELECT sum(tutar) FILTER (WHERE ay=1) OVER () x FROM satis;
ERROR 1064 (42000): You have an error in your SQL syntax; ... near '(WHERE ay=1) OVER () x FROM satis'
```

`GROUPS`'un `ERROR 1235`'inden farklı: MySQL `FILTER`'ı **gramerde hiç tanımıyor**. Telafi klasik ve iki motorda da çalışır — `CASE`:

```sql
-- [Örnek 7]: PG'de FILTER ile CASE'i yan yana koy
SELECT bolge, satici, ay, tutar,
  sum(tutar) FILTER (WHERE ay=1) OVER (PARTITION BY bolge)      AS filter_yerlesik,
  sum(CASE WHEN ay=1 THEN tutar END) OVER (PARTITION BY bolge)  AS case_telafi
FROM satis ORDER BY bolge, id;
```

**Çıktı — PostgreSQL 17.10 (ilk 5 satır):**
```
 bolge | satici | ay | tutar  | filter_yerlesik | case_telafi 
-------+--------+----+--------+-----------------+-------------
 Guney | Fatma  |  1 | 400.00 |          850.00 |      850.00
 Guney | Fatma  |  2 | 250.00 |          850.00 |      850.00
 Guney | Zeynep |  1 | 400.00 |          850.00 |      850.00
 Guney | Emre   |  1 |  50.00 |          850.00 |      850.00
 Guney | Emre   |  2 | 600.00 |          850.00 |      850.00
 Kuzey | Ali    |  1 | 100.00 |          400.00 |      400.00
 ...
```

MySQL'de aynı `CASE` sorgusu birebir aynı 10 satırı verdi (Guney 850.00, Kuzey 400.00) — tezgahın elle hesabıyla uyuşuyor (400+400+50 ve 100+100+200).

##### B.5 ★ `FILTER` telafisinde `count` tuzağı

`sum` için `ELSE 0` yazmak zararsızdır. `count` için **felakettir**:

```sql
-- [Örnek 8]: Aynı niyet, üç yazım — biri sessizce yanlış
SELECT bolge,
  count(*) FILTER (WHERE ay=1)            OVER (PARTITION BY bolge) AS filter_dogru,
  count(CASE WHEN ay=1 THEN 1 END)        OVER (PARTITION BY bolge) AS case_dogru,
  count(CASE WHEN ay=1 THEN 1 ELSE 0 END) OVER (PARTITION BY bolge) AS case_YANLIS
FROM satis ORDER BY bolge LIMIT 2;
```

**Çıktı — PostgreSQL 17.10:**
```
 bolge | filter_dogru | case_dogru | case_yanlis 
-------+--------------+------------+-------------
 Guney |            3 |          3 |           5
 Guney |            3 |          3 |           5
(2 rows)
```

**Yorum:** `count()` **NULL olmayanları** sayar. `ELSE 0` yazınca eşleşmeyen satırlar da `0` değeri alır — ve `0` NULL değildir. Sonuç 3 yerine 5, yani **bölümün tamamı**. `ELSE` yazma; `CASE` `ELSE`'siz `NULL` döndürür ve `count` onu doğru şekilde atlar.

##### B.6 ★ TELAFİNİN İKİNCİ SINIRI — boşalan frame (B.3'ün kardeşi)

B.3 telafinin bir sınırını gösterdi: agrega tersinir değilse aritmetik hile çöker. İkinci ve daha sinsi bir sınır daha var — agrega tersinir **olsa bile** telafi yerleşikten farklı **bozulabilir**.

`avg` tersinirdir: `avg EXCLUDE CURRENT ROW` = `(t - x) / (n - 1)`. 5 satırlık Kuzey bölümünde bu birebir çalışır (fark her satırda `0.000000`). Ama bölüm **tek satırlık** olduğunda:

```sql
-- [Örnek 8b]: EXCLUDE CURRENT ROW, tek satırlık bölümde ne döndürür?
SELECT satici, tutar,
  avg(tutar)   OVER w_ex AS yerlesik,
  count(*)     OVER w_ex AS frame_satir
FROM satis WHERE satici='Zeynep'
WINDOW w_ex AS (PARTITION BY satici ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE CURRENT ROW);
```
```
 satici | tutar  | yerlesik | frame_satir 
--------+--------+----------+-------------
 Zeynep | 400.00 |          |           0
(1 row)
```

Frame **boşaldı** (`frame_satir = 0`) ve `avg` doğal olarak `NULL` döndürdü. Aynı satırda naif telafi:

```
ERROR:  division by zero
```

**Yerleşik `NULL` verir, telafi SORGUYU ÖLDÜRÜR.** Ve bu hata yalnız veride tek satırlık bir bölüm bulunduğunda ortaya çıkar — geliştirme verisinde yok, üretimde var.

**Sağlam telafi** `nullif` ile paydayı korur:

```sql
-- [Örnek 8c]: Tüm tabloda (her satıcı ayrı bölüm — Mehmet ve Zeynep tek satırlık)
SELECT satici, tutar,
  avg(tutar) OVER w_ex AS yerlesik,
  (sum(tutar) OVER w - tutar) / nullif(count(*) OVER w - 1, 0) AS telafi_saglam,
  (avg(tutar) OVER w_ex IS NOT DISTINCT FROM
   (sum(tutar) OVER w - tutar)/nullif(count(*) OVER w - 1,0)) AS esit_mi
FROM satis
WINDOW w    AS (PARTITION BY satici ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING),
       w_ex AS (PARTITION BY satici ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE CURRENT ROW)
ORDER BY satici, tutar;
```

**Çıktı — PostgreSQL 17.10:**
```
 satici | tutar  |       yerlesik       |    telafi_saglam     | esit_mi 
--------+--------+----------------------+----------------------+---------
 Ali    | 100.00 | 150.0000000000000000 | 150.0000000000000000 | t
 Ali    | 150.00 | 100.0000000000000000 | 100.0000000000000000 | t
 Ayse   | 100.00 | 300.0000000000000000 | 300.0000000000000000 | t
 Ayse   | 300.00 | 100.0000000000000000 | 100.0000000000000000 | t
 Emre   |  50.00 | 600.0000000000000000 | 600.0000000000000000 | t
 Emre   | 600.00 |  50.0000000000000000 |  50.0000000000000000 | t
 Fatma  | 250.00 | 400.0000000000000000 | 400.0000000000000000 | t
 Fatma  | 400.00 | 250.0000000000000000 | 250.0000000000000000 | t
 Mehmet | 200.00 |                      |                      | t
 Zeynep | 400.00 |                      |                      | t
(10 rows)
```

`esit_mi` **10/10 satırda `t`** — `NULL` döndüren iki satır dahil. Karşılaştırma `IS NOT DISTINCT FROM` ile yapıldı çünkü `=` iki `NULL`'u eşit saymaz ([M02](M02_select_temelleri.md)'nin üç değerli mantığı); eşitlik iddiasını `=` ile kursaydım son iki satır `NULL` döner ve "eşit değil" gibi görünürdü.

> **Kural:** Bir telafi yalnız *değerleri* değil, **kenar durumlardaki davranışı** da eşlemelidir. `EXCLUDE`/dar frame telafilerinde payda `nullif(..., 0)` ile korunur; eşitlik `IS NOT DISTINCT FROM` ile sınanır. "Bölümde her zaman ≥2 satır vardır" bir varsayımdır — veriye sorulmadan yazılmaz.

---

#### BÖLÜM C — GRAMER KABULÜ vs MOTOR UYGULAMASI

[M09](M09_veri_butunlugu.md)'un kuralı vardı: *sözdizimi kabulü ≠ semantik uygulaması.* Window fonksiyonlarında bu üç ayrı red biçimine ayrışıyor. Aynı altı ifade iki motorda koşturuldu:

```sql
-- [Örnek 9]: Red biçimleri matrisi
SELECT nth_value(tutar,2) FROM LAST OVER (ORDER BY tutar) FROM satis;
SELECT lag(tutar) IGNORE NULLS  OVER (ORDER BY tutar) FROM satis;
SELECT lag(tutar) RESPECT NULLS OVER (ORDER BY tutar) FROM satis;
SELECT count(DISTINCT tutar) OVER () FROM satis;
SELECT sum(tutar) OVER (ORDER BY tutar GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW) FROM satis;
SELECT sum(tutar) FILTER (WHERE ay=1) OVER () FROM satis;
```

**Çıktı — PostgreSQL 17.10:**
```
ERROR:  syntax error at or near "ORDER"        -- FROM LAST
ERROR:  syntax error at or near "NULLS"        -- IGNORE NULLS
ERROR:  syntax error at or near "NULLS"        -- RESPECT NULLS
ERROR:  DISTINCT is not implemented for window functions
   sum   
---------
   50.00                                        -- GROUPS: CALISTI
   sum   
---------
 1250.00                                        -- FILTER: CALISTI
```

**Çıktı — MySQL 8.4.10:**
```
ERROR 1235 (42000): This version of MySQL doesn't yet support 'FROM LAST'
ERROR 1235 (42000): This version of MySQL doesn't yet support 'IGNORE NULLS'
+--------+
| x      |                                      -- RESPECT NULLS: CALISTI
+--------+
ERROR 1235 (42000): This version of MySQL doesn't yet support '<window function>(DISTINCT ..)'
ERROR 1235 (42000): This version of MySQL doesn't yet support 'GROUPS'
ERROR 1064 (42000): You have an error in your SQL syntax; ... near '(WHERE ay=1) OVER ()'
```

**Üç red biçimi ve anlamları:**

| Biçim | Anlamı | Örnek |
|---|---|---|
| `syntax error` / `ERROR 1064` | **Gramer bu cümleyi hiç tanımıyor** | PG: `IGNORE NULLS` · MySQL: `FILTER` |
| `ERROR 1235 "doesn't yet support"` | Gramer tanıyor, **motor uygulamıyor** | MySQL: `GROUPS`, `FROM LAST` |
| Anlamsal hata (`DISTINCT is not implemented`) | Ayrıştırma geçti, **planlayıcı reddetti** | PG: `count(DISTINCT) OVER` |

**★ Ters yönlü taşıma tuzağı.** `RESPECT NULLS` **yalnız MySQL'de kabul edilir**. Yani MySQL→PG yönünde taşınan bir sorgu, hiçbir davranış değiştirmeyen ama PG'nin tanımadığı bu cümle yüzünden `syntax error` alır. `RESPECT NULLS` zaten varsayılan davranıştır — **sil, hiçbir şey kaybetmezsin.**

**İki motorun ortak eksiği:** `count(DISTINCT …) OVER ()` ikisinde de yok (SQLite'ta da yok). Telafi: `DISTINCT` işini ayrı bir `GROUP BY` katmanına al, window'u onun üstünde çalıştır.

---

#### BÖLÜM D — ★ SESSİZ FARK: NULL SIRALAMASI

Buraya kadarki her fark **bağırdı** — motor hata verdi, sen düzelttin. Bu bölüm bağırmıyor.

```sql
-- [Örnek 10]: Tek satır SQL farkı YOK. Sonuç TAMAMEN farklı.
SELECT ad, skor,
  row_number() OVER (ORDER BY skor DESC) AS rn_desc,
  lag(ad)      OVER (ORDER BY skor DESC) AS onceki_desc,
  row_number() OVER (ORDER BY skor)      AS rn_asc
FROM olcum ORDER BY rn_desc;
```

**Çıktı — PostgreSQL 17.10:**
```
   ad   | skor | rn_desc | onceki_desc | rn_asc 
--------+------+---------+-------------+--------
 Ayse   |      |       1 |             |      4
 Fatma  |      |       2 | Ayse        |      5
 Ali    |   90 |       3 | Fatma       |      3
 Emre   |   85 |       4 | Ali         |      2
 Mehmet |   70 |       5 | Emre        |      1
(5 rows)
```

**Çıktı — MySQL 8.4.10:**
```
+--------+------+---------+-------------+--------+
| ad     | skor | rn_desc | onceki_desc | rn_asc |
+--------+------+---------+-------------+--------+
| Ali    |   90 |       1 | NULL        |      5 |
| Emre   |   85 |       2 | Ali         |      4 |
| Mehmet |   70 |       3 | Emre        |      3 |
| Ayse   | NULL |       4 | Mehmet      |      1 |
| Fatma  | NULL |       5 | Ayse        |      2 |
+--------+------+---------+-------------+--------+
```

**Yorum — bu tablonun okunması:**

1. **"En iyi performans kim?"** (`rn_desc = 1`) → PG **Ayşe** der (skoru `NULL`!), MySQL **Ali** der (90). Aynı sorgu, aynı veri, farklı isim. Hiçbir hata yok.
2. **"En iyi 3"** → PG `Ayse, Fatma, Ali`; MySQL `Ali, Emre, Mehmet`. **Üç ismin üçü de farklı.**
3. `lag()` de kayıyor: Ali'nin öncekisi PG'de `Fatma`, MySQL'de `NULL`.
4. `rn_asc` sütunu farkın **iki yönlü** olduğunu gösteriyor: PG `ASC`'de NULL'ları sona (4,5), MySQL başa (1,2) koyuyor.

Kök sebep tek cümle: **PG NULL'u "en büyük" sayar, MySQL "en küçük".** Bu `ORDER BY`'ın her kullanımını etkiler, ama window'da özellikle zehirlidir — çünkü sıralama yalnız *çıktı düzenini* değil, `row_number`/`lag`/`lead`/frame'in **hesabını** belirler. Sonuç sütunlarının **değerleri** değişir; sıralamayı sonradan düzeltmek kurtarmaz.

##### D.1 İki yönlü telafi

```sql
-- [Örnek 11a]: PG'de MySQL davranışını taklit — ve PG'nin kendi varsayılanını AÇIKÇA yaz
SELECT ad, skor,
  row_number() OVER (ORDER BY skor DESC NULLS LAST)  AS pg_mysql_taklidi,
  row_number() OVER (ORDER BY skor DESC NULLS FIRST) AS pg_varsayilan
FROM olcum ORDER BY pg_mysql_taklidi;
```
```
   ad   | skor | pg_mysql_taklidi | pg_varsayilan 
--------+------+------------------+---------------
 Ali    |   90 |                1 |             3
 Emre   |   85 |                2 |             4
 Mehmet |   70 |                3 |             5
 Ayse   |      |                4 |             1
 Fatma  |      |                5 |             2
(5 rows)
```

```sql
-- [Örnek 11b]: MySQL'de PG davranışını taklit — NULLS FIRST/LAST yok, ifadeyle kur
SELECT ad, skor,
  row_number() OVER (ORDER BY skor DESC)                      AS mysql_varsayilan,
  row_number() OVER (ORDER BY (skor IS NULL) DESC, skor DESC) AS pg_taklidi_nulls_first
FROM olcum ORDER BY mysql_varsayilan;
```
**Çıktı — MySQL 8.4.10:**
```
+--------+------+------------------+------------------------+
| ad     | skor | mysql_varsayilan | pg_taklidi_nulls_first |
+--------+------+------------------+------------------------+
| Ali    |   90 |                1 |                      3 |
| Emre   |   85 |                2 |                      4 |
| Mehmet |   70 |                3 |                      5 |
| Ayse   | NULL |                4 |                      1 |
| Fatma  | NULL |                5 |                      2 |
+--------+------+------------------+------------------------+
```

**Doğrulama:** İki tablo artık **hücre hücre aynı** — PG'nin `pg_mysql_taklidi` sütunu (1,2,3,4,5) MySQL'in `mysql_varsayilan`'ıyla; PG'nin `pg_varsayilan`'ı (3,4,5,1,2) MySQL'in `pg_taklidi_nulls_first`'üyle. Telafi **iki yönde de** ölçüldü.

MySQL'in hilesi: `skor IS NULL` `0`/`1` döndürür. `ASC` sıralarsan NULL olmayanlar (0) öne geçer → `NULLS LAST`. `DESC` sıralarsan NULL'lar (1) öne geçer → `NULLS FIRST`.

##### D.2 SQLite nerede duruyor?

```sql
SELECT column1 AS skor,
       row_number() OVER (ORDER BY column1 DESC) AS rn_desc,
       row_number() OVER (ORDER BY column1)      AS rn_asc
FROM (VALUES (90),(NULL),(70),(NULL),(85)) ORDER BY rn_desc;
```
**Çıktı — SQLite 3.52.0:**
```
90|1|5
85|2|4
70|3|3
|4|1
|5|2
```
Varsayılan **MySQL gibi** (NULL en küçük). Ama `NULLS LAST` sözdizimi **PG gibi** destekleniyor:
```
sqlite> SELECT column1, row_number() OVER (ORDER BY column1 DESC NULLS LAST) FROM (VALUES (90),(NULL),(70));
90|1
70|2
|3
```
Ve `FILTER` de çalışıyor:
```
sqlite> SELECT column1, sum(column1) FILTER (WHERE column1 > 80) OVER () FROM (VALUES (90),(70),(85));
90|175
70|175
85|175
```

**Sonuç:** SQLite bu iki hücrede de MySQL'i geçiyor — [M12](M12_window_functions.md)'nin `GROUPS`/`EXCLUDE` bulgusuna eklenen **üçüncü ve dördüncü** kanıt.

---

#### BÖLÜM E — PLAN VE PERFORMANS

Ölçek tezgahı: 1 000 000 satır, 200 000 grup, iki motorda simetrik. PG'de `SET jit = off`. Her süre iddiası **üçer koşum** ([M12](M12_window_functions.md) denetiminin kuralı).

**Yapılandırma (çapraz-motor sayılar bu bağlamda okunmalı):**
```
PG    : shared_buffers 128MB · work_mem 4MB · temp_buffers 8MB · max_parallel_workers_per_gather 2
MySQL : innodb_buffer_pool_size 128MB · tmp_table_size 16MB · internal_tmp_mem_storage_engine TempTable · sort_buffer_size 256KB
```

##### E.1 Temel plan iskeleti

```sql
SELECT max(rn) FROM (
  SELECT row_number() OVER (PARTITION BY grup_id ORDER BY skor) AS rn FROM olay) t;
```

**EXPLAIN (ANALYZE, BUFFERS) — PostgreSQL 17.10 (index yok):**
```
 Aggregate  (cost=161272.34..161272.35 rows=1 width=8) (actual time=357.751..357.753 rows=1 loops=1)
   Buffers: shared hit=2435 read=3008, temp read=2213 written=2225
   ->  WindowAgg  (cost=128772.36..148772.34 rows=1000000 width=16) (actual time=124.847..328.699 rows=1000000 loops=1)
         ->  Sort  (cost=128772.34..131272.34 rows=1000000 width=8) (actual time=124.841..199.286 rows=1000000 loops=1)
               Sort Key: olay.grup_id, olay.skor
               Sort Method: external merge  Disk: 17704kB
               ->  Seq Scan on olay  (cost=0.00..15440.00 rows=1000000 width=8) (actual time=0.041..44.296 rows=1000000 loops=1)
 Execution Time: 359.196 ms
```

**EXPLAIN ANALYZE — MySQL 8.4.10 (index yok):**
```
-> Aggregate: max(t.rn)  (cost=178513..178513 rows=1) (actual time=687..687 rows=1 loops=1)
    -> Table scan on t  (cost=84005..94508 rows=840049) (actual time=535..653 rows=1e+6 loops=1)
        -> Materialize  (cost=84005..84005 rows=840049) (actual time=535..535 rows=1e+6 loops=1)
            -> Window aggregate: row_number() OVER (PARTITION BY olay.grup_id ORDER BY olay.skor )   (cost=0 rows=840049) (actual time=261..357 rows=1e+6 loops=1)
                -> Sort: olay.grup_id, olay.skor  (cost=85647 rows=840049) (actual time=261..286 rows=1e+6 loops=1)
                    -> Table scan on olay  (cost=85647 rows=840049) (actual time=0.611..95.3 rows=1e+6 loops=1)
```

**Plan Yorumu:** İskelet aynı görünüyor (tarama → sırala → window) ama **bir düğüm fazlası var**: MySQL türetilmiş tabloyu `Materialize` ediyor — 1 000 000 satırı geçici bir tabloya yazıp sonra okuyor. PG'de `WindowAgg` çıktısını doğrudan `Aggregate`'e **akıtıyor**; ara depolama yok. Bu tek düğüm, E.4'te göreceğimiz filtreleme farkının da kökü.

Düğüm adları: PG `WindowAgg` · MySQL `Window aggregate` (frame tamponlaması gerekiyorsa `Window aggregate with buffering`) · SQLite `CO-ROUTINE` ([M12](M12_window_functions.md)).

##### E.2 ★ Index `Sort`'u kaldırıyor mu?

`(grup_id, skor)` index'i iki motora da kuruldu — window'un istediği sıra tam olarak bu.

```sql
CREATE INDEX ix_olay ON olay (grup_id, skor);   -- MySQL'de de aynı ifade
VACUUM ANALYZE olay;                              -- PG: Index Only Scan için visibility map (ayrı ifade olarak çalıştır)
```

**PostgreSQL 17.10 — index sonrası:**
```
 Aggregate  (cost=55980.43..55980.44 rows=1 width=8) (actual time=225.274..225.275 rows=1 loops=1)
   ->  WindowAgg  (cost=0.47..43480.43 rows=1000000 width=16) (actual time=0.041..197.713 rows=1000000 loops=1)
         ->  Index Only Scan using ix_olay on olay  (cost=0.42..25980.42 rows=1000000 width=8) (actual time=0.037..61.890 rows=1000000 loops=1)
               Heap Fetches: 0
 Execution Time: 225.330 ms
```
**`Sort` düğümü plandan tamamen kalktı.**

**MySQL 8.4.10 — index sonrası:**
```
-> Aggregate: max(t.rn)  (cost=171133..171133 rows=1) (actual time=769..769 rows=1 loops=1)
    -> Table scan on t  (cost=80532..90601 rows=805322) (actual time=639..736 rows=1e+6 loops=1)
        -> Materialize  (cost=80532..80532 rows=805322) (actual time=639..639 rows=1e+6 loops=1)
            -> Window aggregate: row_number() OVER (PARTITION BY olay.grup_id ORDER BY olay.skor )   (cost=0 rows=805322) (actual time=362..461 rows=1e+6 loops=1)
                -> Sort: olay.grup_id, olay.skor  (cost=83381 rows=805322) (actual time=362..388 rows=1e+6 loops=1)
                    -> Covering index scan on olay using ix_olay  (cost=83381 rows=805322) (actual time=3.35..219 rows=1e+6 loops=1)
```
Index **okundu** (`Covering index scan`) ama **`Sort` düğümü yerinde kaldı.** MySQL index'in hazır sırasını window fonksiyonu için kullanmadı.

**Süre bantları (üçer koşum, MySQL'de ısınma sonrası beşer):**

| | index YOK | index VAR | Sonuç |
|---|---|---|---|
| **PostgreSQL** | 356.9 – 364.2 ms | **229.6 – 234.0 ms** | bantlar **ayrık** → ~1.55× kazanç |
| **MySQL** | 675 – 790 ms | 636 – 680 ms | bantlar **örtüşüyor** → güvenilir kazanç **yok** |

**Yorum:** Yapısal kanıt (Sort var/yok) süre kanıtını **açıklıyor**. PG'de index sıralama işini tamamen ortadan kaldırdığı için kazanç net ve bantlar ayrık. MySQL'de sıralama hâlâ yapıldığı için kazanç yalnız daha az veri okumaktan gelebilir ve o da gürültünün altında kalıyor.

> **[M09](M09_veri_butunlugu.md) kuralının uygulaması:** MySQL'in indexsiz bandı ilk ölçümde 687–1004 ms gibi çok saçılmış çıktı. Bir ısınma koşumu eklenip beşer kez tekrarlanınca 675–790'a oturdu — ama indexli bantla (636–680) hâlâ **örtüşüyor**. "MySQL'de de ~1.1× hızlandı" yazmak sayıya sadık ama gürültüye kör olurdu. Doğru ifade: **ölçülemedi.**

##### E.3 ★★ PENCERE PAYLAŞIMI: EN BÜYÜK MİMARİ FARK

[M12](M12_window_functions.md) PG'nin uyumlu pencereleri birleştirdiğini ölçmüştü. Soru: MySQL de birleştiriyor mu?

**A — iki fonksiyon, BİREBİR AYNI pencere:**
```sql
SELECT max(a),max(b) FROM (
 SELECT row_number() OVER (PARTITION BY grup_id ORDER BY skor) AS a,
        sum(skor)    OVER (PARTITION BY grup_id ORDER BY skor) AS b FROM olay) t;
```

**EXPLAIN (ANALYZE) — PostgreSQL 17.10:**
```
 Aggregate  (cost=61114.18..61114.19 rows=1 width=16) (actual time=338.548..338.549 rows=1 loops=1)
   ->  WindowAgg  (cost=0.47..46114.18 rows=1000000 width=24) (actual time=0.068..309.131 rows=1000000 loops=1)
         ->  Index Only Scan using ix_olay on olay  (cost=0.42..26114.18 rows=1000000 width=8) (actual time=0.061..72.556 rows=1000000 loops=1)
               Heap Fetches: 0
 Planning Time: 0.227 ms
 Execution Time: 338.621 ms
(6 rows)
```
**TEK `WindowAgg`, `Sort` yok.** İki fonksiyon tek geçişte hesaplandı.

**MySQL 8.4.10:**
```
-> Aggregate: max(t.a), max(t.b)  (actual time=4775..4775 rows=1 loops=1)
    -> Table scan on t  (actual time=4588..4712 rows=1e+6 loops=1)
        -> Materialize  (actual time=4588..4588 rows=1e+6 loops=1)
            -> Window aggregate with buffering: sum(olay.skor) OVER (PARTITION BY olay.grup_id ORDER BY olay.skor )   (actual time=608..4333 rows=1e+6 loops=1)
                -> Table scan on <temporary>  (actual time=608..831 rows=1e+6 loops=1)
                    -> Temporary table  (actual time=608..608 rows=1e+6 loops=1)
                        -> Window aggregate: row_number() OVER (PARTITION BY olay.grup_id ORDER BY olay.skor )   (actual time=228..358 rows=1e+6 loops=1)
                            -> Sort: olay.grup_id, olay.skor  (actual time=228..254 rows=1e+6 loops=1)
                                -> Covering index scan on olay using ix_olay  (actual time=0.598..88.8 rows=1e+6 loops=1)
```

**Yorum:** MySQL **iki ayrı window adımı** kurdu ve aralarına bir **`Temporary table`** koydu — pencere tanımları **birebir aynı olmasına rağmen.** 1 000 000 satır geçici tabloya yazıldı, geri okundu, ikinci window hesaplandı, sonra bir daha `Materialize` edildi. MySQL uyumlu pencereleri birleştirmiyor.

**B — iki fonksiyon, FARKLI pencere** (`PARTITION BY skor ORDER BY grup_id`):

**EXPLAIN (ANALYZE) — PostgreSQL 17.10:**
```
 Aggregate  (cost=195362.52..195362.53 rows=1 width=16) (actual time=641.750..641.752 rows=1 loops=1)
   ->  WindowAgg  (cost=160362.54..180362.52 rows=1000000 width=24) (actual time=377.679..613.618 rows=1000000 loops=1)
         ->  Sort  (cost=160362.52..162862.52 rows=1000000 width=16) (actual time=377.673..432.002 rows=1000000 loops=1)
               Sort Key: olay.skor, olay.grup_id
               Sort Method: external merge  Disk: 25456kB
               ->  WindowAgg  (cost=0.47..43614.18 rows=1000000 width=16) (actual time=0.023..190.510 rows=1000000 loops=1)
                     ->  Index Only Scan using ix_olay on olay  (cost=0.42..26114.18 rows=1000000 width=8) (actual time=0.019..55.563 rows=1000000 loops=1)
                           Heap Fetches: 0
 Planning Time: 0.194 ms
 Execution Time: 643.818 ms
(10 rows)
```
İki `WindowAgg` ve aralarında bir `Sort` — ikinci pencere farklı sıra istediği için 1 000 000 satır **yeniden sıralandı** (`external merge Disk: 25456kB`).

**Süre bantları (üçer koşum):**

| | Aynı pencere | Farklı pencere | Uyumluluğun değeri |
|---|---|---|---|
| **PostgreSQL** (1. tezgah) | 331.6 – 340.7 ms | 676.7 – 689.7 ms | **~2.05×** |
| **PostgreSQL** (2. tezgah, bağımsız kurulum) | 317.0 – 320.1 ms | 643.8 – 659.3 ms | **~2.04×** |
| **MySQL** | 3529 – 3632 ms | 3652 – 3858 ms | bantlar neredeyse bitişik → **yok** |

> **Neden iki PG satırı var?** Yukarıdaki tam planlar, tezgah düşürüldükten sonra **sıfırdan yeniden kurulan** bir örnekten alındı (ilk turda plan çıktısı `grep` ile süzülmüştü — süzülmüş çıktıyı ham çıktı gibi sunmamak için tekrarlandı). Yeni tezgahın rastgele verisi farklı olduğu için **mutlak** süreler ~%4 aşağı kaydı, ama **oran** (~2.05× → ~2.04×) ve yapısal kanıtın tamamı (1 vs 2 `WindowAgg`, `Sort` yokluğu, `Disk: 25456kB` **birebir**) tekrarlandı. İki bağımsız kurulum aynı sonucu verdiği için iddia tek koşuma dayanmıyor.

**İki ders:**

1. **PG'de pencereleri hizalamak bir optimizasyon aracıdır** (~2×). `WINDOW w AS (…)` ile paylaş, `PARTITION BY`/`ORDER BY`'ları aynı etrafında topla. **MySQL'de bu çabanın karşılığı yok** — zaten birleştirmiyor, o yüzden uyumlu/uyumsuz farkı da yok.
2. Mutlak farkın büyüklüğü (aynı pencerede ~10×) bu tezgaha ve yapılandırmaya özgüdür. **Taşınabilir olan sayı değil, yapıdır:** MySQL'de her ek window adımı bir geçici tablo demektir.

> **⚠️ Bu farkın açıklaması [CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'de sınanır.** Akla ilk gelen açıklama *"16 MB `tmp_table_size` ile ara tablo diske taşıyor"* olur; bu modülde ölçülmediği için **çıkarım** olarak bırakıldı. [CMP-03b](CMP03b_indexin_ikinci_yuzu.md) §5 C'de sınanır ve **açıklama olarak çürütülür**: `tmp_table_size` MySQL 8.4'te `TempTable` tablolarını da sınırlar (aşılınca tablo InnoDB disk tablosuna çevrilir), yani mekanizma mümkündür; ama sınır zorla düşürülüp ara tablo diske gerçekten dökülünce (`Created_tmp_disk_tables` deltası 1) **süre bantları örtüştü**. Diske taşma olsa bile farkı açıklamıyor. Farkın doğru açıklaması diske dökülme değil, **maddeleştirmenin kendisidir** — 200 000 satırı belleğe bile olsa yazıp geri okumak. Ayrıntı ve ölçümler: **[CMP-03b](CMP03b_indexin_ikinci_yuzu.md) §5 C**.

##### E.4 Grup-başına top-N: `Run Condition`

```sql
SELECT count(*) FROM (
 SELECT grup_id, skor, row_number() OVER (PARTITION BY grup_id ORDER BY skor) AS rn FROM olay) t
WHERE rn <= 3;
```

**PostgreSQL 17.10:**
```
 Aggregate  (cost=55980.43..55980.44 rows=1 width=8) (actual time=185.106..185.107 rows=1 loops=1)
   ->  WindowAgg  (cost=0.47..43480.43 rows=1000000 width=16) (actual time=0.054..170.533 rows=600000 loops=1)
         Run Condition: (row_number() OVER (?) <= 3)
         ->  Index Only Scan using ix_olay on olay  (cost=0.42..25980.42 rows=1000000 width=8) (actual time=0.049..52.292 rows=1000000 loops=1)
               Heap Fetches: 0
 Execution Time: 185.156 ms
```

**MySQL 8.4.10:**
```
-> Aggregate: count(0)  (cost=106561..106561 rows=1) (actual time=819..819 rows=1 loops=1)
    -> Filter: (t.rn <= 3)  (cost=73070..82206 rows=243543) (actual time=644..805 rows=600000 loops=1)
        -> Table scan on t  (cost=73070..82206 rows=730702) (actual time=644..766 rows=1e+6 loops=1)
            -> Materialize  (cost=73070..73070 rows=730702) (actual time=644..644 rows=1e+6 loops=1)
                -> Window aggregate: row_number() OVER (PARTITION BY olay.grup_id ORDER BY olay.skor )   (cost=0 rows=730702) (actual time=330..428 rows=1e+6 loops=1)
                    -> Sort: olay.grup_id, olay.skor  (cost=79638 rows=730702) (actual time=330..355 rows=1e+6 loops=1)
                        -> Covering index scan on olay using ix_olay  (cost=79638 rows=730702) (actual time=4.45..199 rows=1e+6 loops=1)
```

**Plan Yorumu:** PG `Run Condition` ile filtreyi **window düğümünün içine** itiyor — `WindowAgg` yalnız `rows=600000` yayıyor, her bölümde 3. satırdan sonra üretmeyi bırakıyor. MySQL 1 000 000 satırın **tamamını** geçici tabloya yazıyor, sonra `Filter` uyguluyor. Filtre `Materialize`'in **üstünde** duruyor — maddeleştirme masrafı ödendikten sonra.

[M12](M12_window_functions.md)'nin kuralı burada da geçerli: `Run Condition` **çıktıyı** budar, **girdiyi** budamaz — `Index Only Scan` hâlâ `rows=1000000`.

**Süre bantları:** PG **186.7 – 192.8 ms** · MySQL **719 – 747 ms** (~3.8×).

##### E.5 ★ `EXCLUDE` telafisinin bedeli (B.3'ün devamı)

`max` için telafi bir algoritma değişikliğiydi. Ne kadara mal oluyor? Ölçüm **aynı motorda** (PG) yapıldı ki fark motordan değil **formülasyondan** gelsin.

Önce doğruluk — 1000 grup / 5000 satır üzerinde:
```sql
SELECT count(*) AS satir, count(*) FILTER (WHERE yerlesik IS DISTINCT FROM telafi) AS uyusmaz
FROM ( SELECT o.id,
    max(o.skor) OVER (PARTITION BY o.grup_id ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE CURRENT ROW) AS yerlesik,
    (SELECT max(o2.skor) FROM olay o2 WHERE o2.grup_id=o.grup_id AND o2.id<>o.id) AS telafi
  FROM olay o WHERE o.grup_id < 1000 ) s;
```
```
 satir | uyusmaz 
-------+---------
  5000 |       0
```
Telafi **doğru**. Şimdi bedeli (üçer koşum, `(grup_id, skor)` index'i mevcut):

| Ölçek | PG yerleşik `EXCLUDE` | PG korelasyonlu telafi | MySQL korelasyonlu (tek seçeneği) |
|---|---|---|---|
| 5 000 satır | **1.92 – 2.06 ms** | 5.59 – 5.84 ms (**~2.8×**) | 12.6 – 13.3 ms |
| 50 000 satır | **19.2 – 20.0 ms** | 58.0 – 61.0 ms (**~3.0×**) | 129 – 133 ms |

**Yorum:** Oran ölçekle **sabit kaldı** (2.8× → 3.0×), yani bu bir karmaşıklık patlaması değil, sabit çarpanlı bir ceza. Ama bu **tamamen index'e bağlı**. Index'i düşürüp aynı korelasyonlu sorguyu 5 000 satırda koşturunca:

```
 Aggregate  (cost=111531087.46..111531087.47 rows=1 width=4) (actual time=140274.969..140275.031 rows=1 loops=1)
   ->  Gather  ...  (actual time=0.787..6.938 rows=5000 loops=1)
     ->  Aggregate  (cost=20406.01..20406.02 rows=1 width=4) (actual time=28.048..28.048 rows=1 loops=5000)
```

**140 275 ms** — index'li hâlin (5.6 ms) yaklaşık **25 000 katı.** `loops=5000` satırı sebebi tek başına anlatıyor: 5 000 kez 1 000 000 satırlık tabloyu baştan taradı.

> **Kural:** Tersinir olmayan bir agregada `EXCLUDE` telafisi yazıyorsan, korelasyonlu alt sorgunun aradığı sütunlarda **index olmak zorundadır.** Index'li hâlde ~3× ceza kabul edilebilir; index'siz hâlde sorgu üretimde asla dönmez.

##### E.6 Aynı olan bir hücre: `RANGE` + `INTERVAL`

```sql
SELECT g, adet, sum(adet) OVER (ORDER BY g
  RANGE BETWEEN INTERVAL '1 day' PRECEDING AND CURRENT ROW) AS pencere_1gun   -- MySQL: INTERVAL 1 DAY
FROM gunluk ORDER BY g;
```
**Çıktı — PostgreSQL 17.10:**
```
     g      | adet | pencere_1gun 
------------+------+--------------
 2026-01-01 |   10 |           10
 2026-01-02 |   20 |           30
 2026-01-05 |   30 |           30
 2026-01-06 |   40 |           70
(4 rows)
```

**Çıktı — MySQL 8.4.10:**
```
+------------+------+--------------+
| g          | adet | pencere_1gun |
+------------+------+--------------+
| 2026-01-01 |   10 |           10 |
| 2026-01-02 |   20 |           30 |
| 2026-01-05 |   30 |           30 |
| 2026-01-06 |   40 |           70 |
+------------+------+--------------+
```
Tarih aralıklı `RANGE` iki motorda **birebir** — boşluğa duyarlı semantik dahil (5 Ocak yalnız 30 alıyor, çünkü 4 Ocak tabloda yok; `ROWS 1 PRECEDING` olsaydı 50 alırdı). Tek fark sözdizimi: PG `INTERVAL '1 day'`, MySQL `INTERVAL 1 DAY`.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle.**
Bölüm D'nin Örnek 10'unu iki motorda da koştur. Çıktıları yan yana koy ve şu soruyu **yazılı** cevapla: "Bu raporu üretimde MySQL'den PG'ye taşısaydım, hangi iş kararı değişirdi?" (İpucu: `rn_desc = 1` kim?)

**SV2 — Modifiye Et & Hipotez Kur.**
Örnek 2'deki `GROUPS` telafisini `1 PRECEDING`'den **`2 PRECEDING`**'e çevir.
(a) PG'de yerleşik ve telafi sütunlarının hâlâ eşit çıkacağını **tahmin et**, sonra koştur.
(b) Aynı telafiyi MySQL'de `CAST` **olmadan** koştur. Ne olacağını tahmin et.
(c) Neden `1 PRECEDING` çalışıp `2 PRECEDING` çalışmıyor? Cevabı `SHOW COLUMNS` ile **kanıtla**.

<details>
<summary>Referans çıktı (üretimde koşturuldu)</summary>

PG yerleşik `GROUPS 2 PRECEDING` ve telafi: `200 / 200 / 350 / 550 / 650` — ikisi de aynı.
MySQL `CAST`'siz:
```
ERROR 1690 (22003): BIGINT UNSIGNED value is out of range in '(<cache>(`g`.`grp`) - 2)'
```
```
mysql> SHOW COLUMNS FROM tip;   -- dense_rank() OVER (...) ile kurulmus tablo
+-------+-----------------+------+-----+---------+-------+
| Field | Type            | Null | Key | Default | Extra |
+-------+-----------------+------+-----+---------+-------+
| grp   | bigint unsigned | NO   |     | 0       | NULL  |
+-------+-----------------+------+-----+---------+-------+
```
`CAST(... AS SIGNED)` ile: `200 / 200 / 350 / 550 / 650` — PG'nin yerleşiğiyle birebir.
</details>

**SV3 — Sıfırdan Yaz.**
`avg()` için `EXCLUDE CURRENT ROW` telafisi yaz — hem PG'de (yerleşikle karşılaştırarak) hem MySQL'de.
*Gereksinim:* Tek geçişte, korelasyonlu alt sorgu **kullanmadan**.
*İpucu:* `avg` tersinirdir ama **iki bileşeni** vardır.
*Doğrulama ölçütü — iki aşamalı:*
1. `WHERE bolge='Kuzey'` ile (5 satırlık tek bölüm): yerleşik ile telafinin farkı her satırda `0.000000`.
2. **Sonra `WHERE`'i kaldır ve `PARTITION BY satici` ile tekrar koştur.** Bu veride Mehmet ve Zeynep'in tek satırı var. Ne olacağını **önce tahmin et**, sonra koştur. Telafin çöküyorsa §5 Örnek 8b/8c'ye bak — ve düzelttikten sonra eşitliği neden `=` ile sınayamayacağını açıkla.

*Bu ikinci aşama SV3'ün asıl dersidir:* bir telafi, yerleşiğin **değerlerini** eşlediğinde değil, **kenar durumdaki davranışını** da eşlediğinde doğrudur.

**SV4 — Üretim Senaryosu (ZORUNLU — bu tamamlanmadan modül bitmiş sayılmaz).**
Elinde PG'de çalışan bir satış raporu var; içinde `FILTER`, `NULLS LAST` ve `GROUPS 1 PRECEDING` kullanılıyor. Ekip MySQL 8.4'e taşınma kararı aldı.

Görevin:
1. Raporu **iki motorda da birebir aynı sonucu veren tek bir SQL metnine** çevir (motor başına ayrı sürüm yazma — taşınabilir tek metin).
2. Her dönüşüm için **gerekçe** yaz: hangi özellik yok, telafi ne, telafinin bedeli var mı?
3. `NULL` içeren bir sütun üzerinde sıralama yap ve iki motorda **aynı satırın** 1. sırada çıktığını **kanıtla**.
4. Taşınabilir metnin PG'de yerleşik sürüme göre ne kaybettiğini söyle (okunabilirlik? performans? ikisi de mi?).

Çıktı: çalışan SQL + iki motorun çıktısı + gerekçe metni.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**T1 — "Hata almadıysam taşıma başarılı."**
Yanlış. Bölüm D'nin tamamı hatasız çalışır ve yanlış sonuç verir. `ORDER BY` içeren her window fonksiyonu, sıralanan sütun `NULL` alabiliyorsa, iki motorda **farklı hesap** yapar.
*Doğrusu:* Taşınabilir kodda `NULLS FIRST/LAST` asla varsayılana bırakılmaz. PG'de açıkça yaz; MySQL'de `(col IS NULL)` ifadesiyle kur.
*Kanıt:* §5 Örnek 10 — "en iyi 3" listesi iki motorda üç farklı isim.

**T2 — `count(CASE WHEN … THEN 1 ELSE 0 END)` ile `FILTER` telafisi.**
`ELSE 0` `count`'u bozar: `0` NULL değildir, sayılır.
*Doğrusu:* `count(CASE WHEN p THEN 1 END)` — `ELSE` yazma. `sum` için `ELSE 0` zararsızdır; **fark agrega fonksiyonundadır.**
*Kanıt:* §5 Örnek 8 — 3 yerine 5.

**T3 — ★ `dense_rank()` MySQL'de işaretsizdir; `GROUPS` telafisi taşabilir.**
`RANGE N PRECEDING`, `grp - N` hesaplar. MySQL'de `dense_rank()` `bigint unsigned` döndürdüğü için ilk grupta `1 - 2` **taşar**.
```
ERROR 1690 (22003): BIGINT UNSIGNED value is out of range in '(<cache>(`g`.`grp`) - 2)'
```
*Doğrusu:* `CAST(dense_rank() OVER (…) AS SIGNED)`.
*★ Süreç dersi:* Bu tuzağı ilk turda **kaçırdım**, çünkü telafiyi yalnız `1 PRECEDING` ile sınadım — orada `1 - 1 = 0` hâlâ geçerli bir işaretsiz değer. Telafi "çalıştı" ve doğru sanıldı. SV2 yazılırken `2 PRECEDING` denenince patladı. **Bir telafinin tek girdiyle çalışması, çalıştığının kanıtı değildir** — sınır değerini (ilk grup, `N`'nin farklı değerleri) ayrıca sına. [M18b](M18b_capstone_analitik_tuning.md)'nin "başarısız bir saldırı savunmanın kanıtı değildir" kuralının ters yüzü.

**T4 — `EXCLUDE` telafisini tersinir olmayan agregaya uygulamak.**
`max(x) OVER w - x` **anlamsızdır**. Cebirsel telafi yalnız `sum`/`count`/`avg` ailesinde geçerli.
*Doğrusu:* `max`/`min` için korelasyonlu alt sorgu — ve **index zorunlu** (§5 E.5: indexsiz 140 saniye).

**T4b — ★ Telafiyi yalnız değerlerde doğrulamak, kenar durumda doğrulamamak.**
`avg` tersinirdir ve `(t - x)/(n - 1)` telafisi 5 satırlık bölümde birebir çalışır. **Tek satırlık** bölümde yerleşik `EXCLUDE CURRENT ROW` frame'i boşaltıp `NULL` döndürür (`count(*) OVER w_ex = 0`), telafi ise `ERROR: division by zero` ile **sorguyu öldürür.**
*Doğrusu:* Paydayı koru — `nullif(count(*) OVER w - 1, 0)`. Eşitliği `=` ile değil **`IS NOT DISTINCT FROM`** ile sına (iki `NULL`'u `=` eşit saymaz — [M02](M02_select_temelleri.md)).
*Kanıt:* §5 Örnek 8b/8c — `esit_mi` 10/10 satırda `t`, `NULL` dönen iki satır dahil.
*Neden tehlikeli:* Tek satırlık bölüm geliştirme verisinde yoktur, üretimde vardır.

**T5 — PG'de `OVER (w EXCLUDE …)` yazmak.**
```
ERROR:  syntax error at or near "EXCLUDE"
```
`EXCLUDE` tek başına bir frame cümlesi değil, frame'in **parçasıdır**; adlandırılmış pencereye sonradan eklenemez.
*Doğrusu:* Frame'i `OVER` içinde tam yaz (`ROWS BETWEEN … EXCLUDE CURRENT ROW`), ya da `EXCLUDE`'u pencere tanımının kendisine koy.

**T6 — MySQL'de pencereleri hizalayarak optimizasyon beklemek.**
PG'de uyumlu pencereleri paylaşmak ~2× kazandırır. MySQL'de **hiçbir şey** kazandırmaz; birebir aynı `OVER` bile iki adımda hesaplanır.
*Doğrusu:* MySQL'de optimizasyon yolu window sayısını **azaltmaktır** (gerçekten gerekmeyeni sil), hizalamak değil.
*Kanıt:* §5 E.3 — MySQL planında `Temporary table` + iki `Window aggregate`.

**T7 — MySQL'de "index koydum, `Sort` kalkar" beklemek.**
Kalkmıyor. `Covering index scan` geliyor ama `Sort` düğümü duruyor.
*Doğrusu:* MySQL'de window sıralamasının maliyetini index ile silemezsin; PG'de silebilirsin (`Index Only Scan`, `Heap Fetches: 0`).

**T8 — `RESPECT NULLS`'ı taşınabilir sanmak.**
MySQL kabul eder, PG `syntax error` verir. Ve zaten varsayılan davranıştır.
*Doğrusu:* Sil.

**T9 — Ölçüm koşumunun gerçekten ölçtüğünü doğrulamamak.**
*★ Bu modülde yaşandı:* `EXCLUDE` telafisinin maliyetini `SELECT count(*) FROM (… alt sorgu …)` ile ölçtüm ve 0.4 ms gibi imkânsız bir sayı çıktı. Plana bakınca sebep göründü: `count(*)` alt sorgunun değerine ihtiyaç duymadığı için planlayıcı **korelasyonlu alt sorguyu tamamen sildi**:
```
 Aggregate  (actual time=0.395..0.395 rows=1 loops=1)
   ->  Index Only Scan using ix_olay on olay o  (actual time=0.013..0.266 rows=5000 loops=1)
```
Ölçüm hiçbir şey ölçmüyordu. `max(v)` ile değerin kullanılması zorlanınca gerçek sayılar geldi (1.92 vs 5.59 ms).
*Doğrusu:* Bir ifadenin maliyetini ölçüyorsan, sonucun **tüketildiğinden** emin ol ve **planı oku**. [M10b](M10b_ozel_index_tipleri.md)'nin "test mekanizmayı sınamıyor" kuralının ölçüm tarafı.

**T10 — `psql -c` içine `VACUUM` koymak.**
Bu modülde de tekrarlandı: `CREATE TABLE … ; ALTER TABLE … ; VACUUM ANALYZE …` tek `-c` içinde → `VACUUM cannot run inside a transaction block` ve **tüm blok** geri alındı; tablo hiç oluşmadı.
*Doğrusu:* `VACUUM`'u ayrı çağrıya al. ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)'de belgelenmişti; kural yazılı olduğu için hata dakikalar içinde teşhis edildi.)

---

### 8. GÜVENLİK GÖZÜYLE

Window fonksiyonları doğrudan bir injection yüzeyi açmaz — `OVER` içine kullanıcı girdisi konmaz. Ama bu modülün iki bulgusu güvenlik sonucu doğurur:

**8.1 Sıralama farkı bir yetki/görünürlük farkına dönüşebilir.**
"En yüksek riskli 10 işlem", "en çok başarısız girişim yapan 5 kullanıcı" gibi sorgular window sıralamasına dayanır. Sıralanan sütun `NULL` alabiliyorsa (ör. `son_giris`, `risk_skoru` henüz hesaplanmamış), PG bu satırları **listenin başına**, MySQL **sonuna** koyar. Bir güvenlik panosu motor değiştirdiğinde inceleme kuyruğunun içeriği sessizce değişir. **Savunma:** güvenlik raporlarında `NULLS FIRST/LAST` her zaman açık yazılır; `NULL` skorlu satırlar tercihen `WHERE` ile ayrı bir "eksik veri" kovasına alınır — sıralamaya karışmasınlar.

**8.2 `ORDER BY` sütunu parametrelenemez — window'da da.**
[M16a](M16a_sql_injection.md)'nın kuralı burada aynen geçerlidir: `OVER (ORDER BY $1)` sütun adı **olmaz**, sabit metin olur. Dinamik sıralamalı bir analitik ekran yazıyorsan tek doğru savunma **beyaz liste + `format %I`**'dir. Bu modülün eklediği incelik: beyaz listeye `NULLS FIRST/LAST` yönünü de dahil et — yoksa taşınabilirlik için eklediğin cümle, birleştirmeyle kurulan yeni bir kapı olur.

**8.3 Telafi sorguları yetki yüzeyini genişletebilir.**
`max`/`min` için yazılan korelasyonlu alt sorgu (§5 Örnek 6) **aynı tabloya ikinci bir erişim** yapar. RLS'li bir tabloda bu ikinci erişim de politikadan geçer (doğru davranış) ama planı ve maliyeti değiştirir — [M18b](M18b_capstone_analitik_tuning.md)'de ölçülen "politika predicate'i itilebiliyor mu" sorusu telafi sorgusu için **ayrıca** sorulmalıdır. Yerleşik `EXCLUDE` tek geçişte kalırken telafi iki erişim üretir.

---

### 9. PERFORMANS BOYUTU

§5 Bölüm E'nin ölçümlerinin karar tablosu hâline getirilmiş özeti (1M satır / 200K grup, üçer koşum):

| Ölçüm | PostgreSQL | MySQL | Fark nereden geliyor? |
|---|---|---|---|
| Temel window, index yok | 356.9 – 364.2 ms | 675 – 790 ms | MySQL ek `Materialize` düğümü |
| Temel window, index var | **229.6 – 234.0 ms** | 636 – 680 ms | PG'de `Sort` **kalkıyor**, MySQL'de kalmıyor |
| İki fonksiyon, aynı pencere | **331.6 – 340.7 ms** | 3529 – 3632 ms | PG tek `WindowAgg`; MySQL 2 adım + `Temporary table` |
| İki fonksiyon, farklı pencere | 676.7 – 689.7 ms | 3652 – 3858 ms | PG'de +1 `Sort`; MySQL'de zaten ayrıydı |
| Grup-başına top-3 | **186.7 – 192.8 ms** | 719 – 747 ms | PG `Run Condition`; MySQL maddeleştirip sonra filtreliyor |
| `EXCLUDE` (5K satır) | **1.92 – 2.06 ms** yerleşik | 12.6 – 13.3 ms telafi | Tek geçiş vs satır-başına alt sorgu |

**Üç eyleme dönüşen sonuç:**

1. **PG'de pencere hizalaması bir tuning aracıdır** (~2.05×), MySQL'de değildir. `WINDOW w AS (…)` PG'de performans, MySQL'de yalnız okunabilirlik verir.
2. **PG'de window için index kurmak `Sort`'u siler** (~1.55×, `Heap Fetches: 0`); MySQL'de aynı index `Sort`'u silmez ve kazanç gürültünün altında kalır. MySQL'de window sorgusunu hızlandırmanın yolu index değil, **window sayısını ve ara satır sayısını azaltmaktır**.
3. **Grup-başına top-N** deseni PG'de `Run Condition` sayesinde ucuz; MySQL'de tüm ara sonuç maddeleşiyor. MySQL'de bu deseni yazacaksan bölüm sayısını ve satır genişliğini küçült — ya da [M06b](M06b_set_lateral.md)'nin ölçtüğü gibi **`LATERAL`** alternatifini değerlendir (MySQL 8.0.14+ `LATERAL` destekler).

> **Ölçüm çerçevesi (dürüstlük notu):** Bu sayılar tek makinede, §5 E'de listelenen yapılandırmayla alındı. Çapraz-motor **mutlak** oranlar yapılandırmaya duyarlıdır (ör. bellek sınırları, tampon boyutları; diske taşmanın bu farkı açıklamadığı [CMP-03b](CMP03b_indexin_ikinci_yuzu.md) §5 C'de gösterilir). Taşınabilir olan **yapısal** bulgulardır: `Sort`'un kalkıp kalkmaması, pencerelerin birleşip birleşmemesi, filtrenin maddeleştirmeden önce mi sonra mı uygulandığı. Bunlar planlarda görünür ve yapılandırmadan bağımsızdır.

---

### 10. GERÇEK DÜNYA DESENLERİ + KARAR MATRİSİ + TAŞIMA NOTLARI

#### 10.1 Desen — "Taşınabilir analitik çekirdek"
Çok motorlu ürünlerde (aynı ürünün PG ve MySQL kurulumları) analitik sorguları **iki kümeye** ayır:
- **Taşınabilir çekirdek:** `OVER`/`PARTITION BY`/`ROWS`/`RANGE`/11 fonksiyon/`WINDOW` cümlesi + açık `NULL` sıralaması + `CASE` (FILTER yerine). Tek metin, iki motorda aynı sonuç. §11'in mini projesi bunun şablonu.
- **Motor-özel hızlandırma:** PG kurulumunda `FILTER`, `GROUPS`, `EXCLUDE`, hizalanmış pencereler ve `Run Condition`'dan yararlanan sürümler.

Çekirdek **doğruluğu**, hızlandırma **performansı** sağlar. İkisini karıştırırsan MySQL kurulumunda sessiz yanlış, PG kurulumunda gereksiz yavaşlık alırsın.

#### 10.2 Desen — "Geçiş öncesi fark denetimi"
Motor değiştirmeden önce her analitik sorguyu iki motorda koştur ve **çıktıları satır satır karşılaştır** ([M08](M08_normalizasyon.md)'in iki yönlü `EXCEPT` disiplini). Özellikle: sıralama sütunu `NULL` alabilen her sorgu. Bu modülde 5 satırlık bir tabloda fark yakalandı; üretimde 5 milyon satırda **fark edilmez**.

#### 10.3 Karar matrisi

| Durum | Karar |
|---|---|
| Yalnız PG, taşıma planı yok | `FILTER`/`GROUPS`/`EXCLUDE` kullan — okunabilir ve daha hızlı |
| Yalnız MySQL | Telafileri kullan; `CAST(… AS SIGNED)` unutma; window sayısını minimize et |
| İki motor destekleniyor | Taşınabilir çekirdek yaz; `NULLS` sıralamasını **daima** açık yaz |
| PG → MySQL taşıma | Önce `GROUPS`/`EXCLUDE`/`FILTER` **hataları** düzelt (kolay kısım), sonra `NULL` sıralamasını **denetle** (zor ve sessiz kısım) |
| MySQL → PG taşıma | `RESPECT NULLS` sil; `NULL` sıralaması **ters döner** — açık yaz; pencereleri hizalayarak ~2× bedava kazanç al |
| `max`/`min` + `EXCLUDE` gerekiyor, motor MySQL | Korelasyonlu alt sorgu + **zorunlu index**; maliyeti ölç (~3×), indexsiz asla |
| Grup-başına top-N, motor MySQL | Ara sonucu küçült; `LATERAL` alternatifini ölç ([M06b](M06b_set_lateral.md)) |

#### 10.4 Taşıma kontrol listesi

**PG → MySQL:**
- [ ] `GROUPS` → `dense_rank()` + `RANGE`, **`CAST(… AS SIGNED)` ile**
- [ ] `EXCLUDE` → tersinirse aritmetik, değilse korelasyonlu alt sorgu + index
- [ ] `FILTER` → `CASE` (`count` için `ELSE` **yazma**)
- [ ] `NULLS FIRST/LAST` → `(col IS NULL)` ifadesi
- [ ] `count(DISTINCT) OVER` → ayrı `GROUP BY` katmanı
- [ ] Pencere hizalamasına dayalı performans varsayımlarını **iptal et**
- [ ] Window sorgularının index'ten `Sort` kazancı bekleyen tuning notlarını **iptal et**

**MySQL → PG:**
- [ ] `RESPECT NULLS` sil
- [ ] `NULL` sıralaması **ters döner** — her window `ORDER BY`'ını açık yaz
- [ ] `dense_rank()` artık işaretli; `CAST` zararsız ama gereksiz
- [ ] Pencereleri hizala (~2.05× bedava)
- [ ] Window'un istediği sırada index kur (`Sort` kalkar, ~1.55×)
- [ ] Grup-başına top-N'de `Run Condition`'ı planda **doğrula**

---

### 11. MİNİ PROJE

**Görev:** Bölge bazlı satış raporu — **tek SQL metni, iki motorda birebir aynı çıktı.** Yasaklı: `FILTER`, `GROUPS`, `EXCLUDE`, `NULLS FIRST/LAST`, `count(DISTINCT) OVER`.

```sql
SELECT bolge, satici, ay, tutar,
  rank() OVER (PARTITION BY bolge ORDER BY tutar DESC, id) AS sira,
  sum(tutar) OVER (PARTITION BY bolge ORDER BY id
                   ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS kumulatif,
  sum(tutar) OVER (PARTITION BY bolge) AS bolge_toplam,
  round(100.0 * tutar / sum(tutar) OVER (PARTITION BY bolge), 1) AS pay_yuzde,
  sum(CASE WHEN ay=1 THEN tutar ELSE 0 END) OVER (PARTITION BY bolge) AS ay1_toplam
FROM satis
ORDER BY bolge, id;
```

**Çıktı — PostgreSQL 17.10:**
```
 bolge | satici | ay | tutar  | sira | kumulatif | bolge_toplam | pay_yuzde | ay1_toplam 
-------+--------+----+--------+------+-----------+--------------+-----------+------------
 Guney | Fatma  |  1 | 400.00 |    2 |    400.00 |      1700.00 |      23.5 |     850.00
 Guney | Fatma  |  2 | 250.00 |    4 |    650.00 |      1700.00 |      14.7 |     850.00
 Guney | Zeynep |  1 | 400.00 |    3 |   1050.00 |      1700.00 |      23.5 |     850.00
 Guney | Emre   |  1 |  50.00 |    5 |   1100.00 |      1700.00 |       2.9 |     850.00
 Guney | Emre   |  2 | 600.00 |    1 |   1700.00 |      1700.00 |      35.3 |     850.00
 Kuzey | Ali    |  1 | 100.00 |    4 |    100.00 |       850.00 |      11.8 |     400.00
 Kuzey | Ali    |  2 | 150.00 |    3 |    250.00 |       850.00 |      17.6 |     400.00
 Kuzey | Ayse   |  1 | 100.00 |    5 |    350.00 |       850.00 |      11.8 |     400.00
 Kuzey | Ayse   |  2 | 300.00 |    1 |    650.00 |       850.00 |      35.3 |     400.00
 Kuzey | Mehmet |  1 | 200.00 |    2 |    850.00 |       850.00 |      23.5 |     400.00
(10 rows)
```

**Çıktı — MySQL 8.4.10:**
```
+-------+--------+----+--------+------+-----------+--------------+-----------+------------+
| bolge | satici | ay | tutar  | sira | kumulatif | bolge_toplam | pay_yuzde | ay1_toplam |
+-------+--------+----+--------+------+-----------+--------------+-----------+------------+
| Guney | Fatma  |  1 | 400.00 |    2 |    400.00 |      1700.00 |      23.5 |     850.00 |
| Guney | Fatma  |  2 | 250.00 |    4 |    650.00 |      1700.00 |      14.7 |     850.00 |
| Guney | Zeynep |  1 | 400.00 |    3 |   1050.00 |      1700.00 |      23.5 |     850.00 |
| Guney | Emre   |  1 |  50.00 |    5 |   1100.00 |      1700.00 |       2.9 |     850.00 |
| Guney | Emre   |  2 | 600.00 |    1 |   1700.00 |      1700.00 |      35.3 |     850.00 |
| Kuzey | Ali    |  1 | 100.00 |    4 |    100.00 |       850.00 |      11.8 |     400.00 |
| Kuzey | Ali    |  2 | 150.00 |    3 |    250.00 |       850.00 |      17.6 |     400.00 |
| Kuzey | Ayse   |  1 | 100.00 |    5 |    350.00 |       850.00 |      11.8 |     400.00 |
| Kuzey | Ayse   |  2 | 300.00 |    1 |    650.00 |       850.00 |      35.3 |     400.00 |
| Kuzey | Mehmet |  1 | 200.00 |    2 |    850.00 |       850.00 |      23.5 |     400.00 |
+-------+--------+----+--------+------+-----------+--------------+-----------+------------+
```

**Elle doğrulama (10 satırlık tezgahın seçilme sebebi):**

| Hücre | Kâğıtta | Çıktı |
|---|---|---|
| Kuzey `bolge_toplam` | 100+150+100+300+200 | 850.00 ✅ |
| Guney `bolge_toplam` | 400+250+400+50+600 | 1700.00 ✅ |
| Kuzey `ay1_toplam` | 100+100+200 | 400.00 ✅ |
| Guney `ay1_toplam` | 400+400+50 | 850.00 ✅ |
| Emre 600 `pay_yuzde` | 600/1700 = %35.29 | 35.3 ✅ |
| Kuzey `kumulatif` son satır | bölge toplamına eşit olmalı | 850.00 ✅ |
| Guney `sira`=1 | en yüksek tutar (600) | Emre ✅ |

**Tasarım gerekçeleri (SV4'ün istediği türden):**
- `rank()`'e **`, id`** eklendi: eşit tutarlar (Fatma 400 / Zeynep 400) olmasa sıra belirlenimsiz kalırdı ve iki motor farklı sonuç verebilirdi. Taşınabilirlik **deterministik sıralama** ister.
- `FILTER` yerine `CASE` — `sum` olduğu için `ELSE 0` güvenli. `count` olsaydı `ELSE` **yazılmayacaktı** (§7 T2).
- `100.0 *` çarpanı: tamsayı bölmesini engeller ve `round()`'a `numeric` verir ([M12](M12_window_functions.md) §7 T11'in `::numeric` dersinin kardeşi).
- Rapor `NULL` içermiyor; içerseydi her `ORDER BY`'a açık NULL yönü gerekirdi (§7 T1).

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/CMP01](../cevaplar/CMP01_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **`GROUPS 1 PRECEDING` telafisi MySQL'de çalıştı, `2 PRECEDING` `ERROR 1690` verdi. Sebebi nedir ve neden ilk test bunu yakalayamadı?** (Cevabı `SHOW COLUMNS` çıktısıyla kanıtla.)

2. **Aşağıdaki iki sorgu PG'de aynı sonucu verir. MySQL'e taşınırken hangisi sessizce yanlışlar, hangisi hata verir?**
   ```sql
   -- A
   SELECT ad, row_number() OVER (ORDER BY skor DESC NULLS LAST) FROM olcum;
   -- B
   SELECT ad, count(*) FILTER (WHERE skor > 80) OVER () FROM olcum;
   ```
   İkisini de MySQL'de koştur ve cevabını çıktıyla destekle.

3. **Bir ekip "MySQL'de window sorgumuz yavaş, `(grup_id, skor)` index'i ekleyelim, PG'de `Sort`'u kaldırmıştı" diyor. Bu bekleyiş neden karşılanmayacak?** Planın hangi satırı cevabı veriyor?

4. **`max(x) OVER (… EXCLUDE CURRENT ROW)`'u MySQL'de yazman gerekiyor. `sum` için işe yarayan `t - x` hilesini neden kullanamazsın?** §5 Örnek 5'in son satırındaki `200.00` sayısını kullanarak açıkla.

5. **Bu sorgu 0.4 ms sürdü ve ölçüm yanlıştı. Neden?**
   ```sql
   SELECT count(*) FROM (SELECT (SELECT max(o2.skor) FROM olay o2
                                 WHERE o2.grup_id=o.grup_id AND o2.id<>o.id) AS v
                         FROM olay o WHERE o.grup_id < 1000) s;
   ```
   `EXPLAIN (ANALYZE)` koştur, plandaki eksik düğümü bul, sonra ölçümü düzelt.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| MySQL'de olmayan 4 window özelliğini sayabiliyorum | ☐ Evet ☐ Hayır | |
| `GROUPS`'u `dense_rank()` + `RANGE` ile telafi edip **eşitliği kanıtlıyorum** | ☐ Evet ☐ Hayır | |
| Telafide `CAST(… AS SIGNED)` gerekliliğini açıklıyorum | ☐ Evet ☐ Hayır | |
| `EXCLUDE`'un 4 çeşidini `t` ve `akran` ile yazabiliyorum | ☐ Evet ☐ Hayır | |
| Tersinir / tersinir olmayan agregayı ayırıyorum | ☐ Evet ☐ Hayır | |
| `FILTER` → `CASE` çevirisinde `count` tuzağını biliyorum | ☐ Evet ☐ Hayır | |
| İki motorun varsayılan NULL sırasını **ezbersiz** söyleyebiliyorum | ☐ Evet ☐ Hayır | |
| NULL sıralamasını iki yönde de telafi ediyorum | ☐ Evet ☐ Hayır | |
| Üç red biçimini (`1064` / `1235` / anlamsal) ayırt ediyorum | ☐ Evet ☐ Hayır | |
| Planda `Materialize` / `Temporary table` / `Run Condition` okuyorum | ☐ Evet ☐ Hayır | |
| PG'de pencere hizalamasının değerini, MySQL'de değersizliğini biliyorum | ☐ Evet ☐ Hayır | |
| Taşınabilir bir analitik rapor yazıp iki motorda doğruluyorum (SV4) | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
CMP-01 — WINDOW FUNCTIONS FARKLARI (PG vs MySQL)
────────────────────────────────────────────────
Temel Kavram : Eksik ozellik BAGIRIR ve ogretir;
               farkli varsayilan GECIRIR ve yaniltir.

MySQL'de YOK : GROUPS · EXCLUDE · FILTER · NULLS FIRST/LAST
PG'de YOK    : IGNORE NULLS · FROM LAST · RESPECT NULLS
Ikisinde YOK : count(DISTINCT ...) OVER ()
SQLite'ta VAR: GROUPS · EXCLUDE · FILTER · NULLS LAST  (MySQL'i geciyor)

Telafiler:
  GROUPS N PRECEDING
    -> ORDER BY CAST(dense_rank() OVER (...) AS SIGNED)
       RANGE BETWEEN N PRECEDING AND CURRENT ROW
  EXCLUDE CURRENT ROW -> t - x      | EXCLUDE GROUP -> t - akran
  EXCLUDE TIES        -> t - akran + x
       (akran = sum(x) OVER (... RANGE BETWEEN CURRENT ROW AND CURRENT ROW))
  avg EXCLUDE CURRENT ROW -> (t - x) / nullif(n - 1, 0)   [PAYDAYI KORU]
       yerlesik bos frame'de NULL doner, naif telafi DIVISION BY ZERO atar
  FILTER (WHERE p)    -> sum(CASE WHEN p THEN x END)     [count'ta ELSE YAZMA]
  NULLS LAST  (MySQL) -> ORDER BY (col IS NULL), col
  NULLS FIRST (MySQL) -> ORDER BY (col IS NULL) DESC, col DESC

VARSAYILAN NULL SIRASI:
  PG    : NULL en BUYUK  -> ASC'de sonda,  DESC'te BASTA
  MySQL : NULL en KUCUK  -> ASC'de BASTA,  DESC'te sonda   (SQLite = MySQL)

PLAN:
  WindowAgg (PG) | Window aggregate [with buffering] (MySQL) | CO-ROUTINE (SQLite)
  PG  : uyumlu pencereleri BIRLESTIRIR · index Sort'u KALDIRIR · Run Condition budar
  MySQL: birlestirmez (Temporary table) · Sort KALMAZ degil KALIR · once Materialize sonra Filter

Altin Kural  : Tasinabilir kodda NULL siralamasini ASLA varsayilana birakma.
Tuzak        : Telafiyi tek girdiyle sinamak (1 PRECEDING calisti, 2 PRECEDING tasti).
────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

**PostgreSQL 17 (birincil kaynak):**
- Window Function Calls — `EXCLUDE`, `GROUPS`, frame semantiği: https://www.postgresql.org/docs/17/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
- `SELECT` — `WINDOW` cümlesi ve `ORDER BY … NULLS FIRST/LAST`: https://www.postgresql.org/docs/17/sql-select.html
- Aggregate Expressions — `FILTER`: https://www.postgresql.org/docs/17/sql-expressions.html#SYNTAX-AGGREGATES
- Window Functions (fonksiyon kataloğu): https://www.postgresql.org/docs/17/functions-window.html

**MySQL 8.4 (birincil kaynak):**
- Window Function Concepts and Syntax: https://dev.mysql.com/doc/refman/8.4/en/window-functions-usage.html
- Window Function Frame Specification (`GROUPS` ve `EXCLUDE`'un yokluğu): https://dev.mysql.com/doc/refman/8.4/en/window-functions-frames.html
- Window Function Restrictions: https://dev.mysql.com/doc/refman/8.4/en/window-functions-restrictions.html
- `ORDER BY` Optimization ve NULL sıralaması: https://dev.mysql.com/doc/refman/8.4/en/order-by-optimization.html
- Numeric Type Attributes (`UNSIGNED` taşması): https://dev.mysql.com/doc/refman/8.4/en/numeric-type-attributes.html

**SQLite 3.52 (birincil kaynak):**
- Window Functions (`GROUPS`, `EXCLUDE`, `FILTER` desteği): https://www.sqlite.org/windowfunctions.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M12](M12_window_functions.md) window fonksiyonlarını **tek motorda** öğretti ve §4.5'te bir tablo bırakarak "derin karşılaştırma [CMP-01](CMP01_window_functions_farklari.md)'e aittir" dedi. O borç bu modülde kapandı — ve tablo, bir tablodan fazlasına dönüştü: her eksik özelliğin **telafisi yazıldı, eşitliği ölçüldü, bedeli tartıldı**, ve tablonun hiç bahsetmediği **sessiz** fark (NULL sıralaması) ortaya çıktı.

Bu modülün açık bıraktığı ve **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'e devrettiği** borçlar:

- **`Materialize` düğümünün genel maliyeti.** MySQL'in türetilmiş tabloyu maddeleştirmesi burada window bağlamında ölçüldü. Bunun window'a özgü mü, yoksa MySQL'in türetilmiş tablo işleyişinin geneli mi olduğu **ölçülmedi** — [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'ün `EXPLAIN` karşılaştırmasına ait.
- **`tmp_table_size`'ın etkisi.** MySQL'in ara tablosunun 16 MB sınırını aşıp diske taştığı **çıkarımdır**, doğrudan ölçülmedi (ayar değiştirilip tekrarlanmadı). [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'te ölçülebilir.
- **`LATERAL` alternatifi.** §9'da grup-başına top-N için `LATERAL` önerildi ([M06b](M06b_set_lateral.md)'nin PG ölçümüne dayanarak) ama **MySQL'de koşturulmadı**. Öneri olarak yazıldı, ölçüm [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'e devredildi.
- **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin devrettiği ve hâlâ açık olan borç:** index varlığının InnoDB'de **kilit hacmini** değiştirmesi. Bu modül index'in *plan*'a etkisini ölçtü, *kilit*'e etkisini değil — [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)'ün konusu.

**Sıradaki: [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md) — EXPLAIN Planı Farkları + Index Davranışı (PG vs MySQL).** Ön koşulu [M11](M11_query_planner_explain.md)'dir (tamam). Bu modülün plan okumaları (`Materialize`, `Temporary table`, `Covering index scan`, `Run Condition`) orada sistematik bir plan-okuma karşılaştırmasına dönüşecek; ayrıca [M10a](M10a_btree_secim_stratejisi.md)'nın "secondary index'ten PK istemek MySQL'de bedava, PG'de 109×" bulgusu ve [M18b](M18b_capstone_analitik_tuning.md)'nin index'siz FK ölçümlerinin MySQL'de **hiç oluşmaması** orada işlenecek.

**[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md) müfredatın son modülüdür.**

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M12 — Window Functions](M12_window_functions.md)

### 🗂️ Aynı Faz: CMP Karşılaştırma
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](CMP02_izolasyon_mvcc_farklari.md)
- [CMP-03a — CMP-03a: Planın Dili ve Fiziksel Yerleşim](CMP03a_plan_dili_fiziksel_yerlesim.md)
- [CMP-03b — CMP-03b: Index'in İkinci Yüzü ⭐ MÜFREDAT SONU](CMP03b_indexin_ikinci_yuzu.md)

### 💡 Temel Kavramlar
- `GROUPS telafisi`
- `EXCLUDE telafisi`
- `NULL-sıralaması`
- `pencere-paylaşımı`
- `Run Condition`
- `Materialize`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
