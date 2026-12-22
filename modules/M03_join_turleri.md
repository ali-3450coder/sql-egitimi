---
id: M03
title: "Çoklu Tablo — JOIN Türleri ve Sözdizimi"
subtitle: "INNER, LEFT, RIGHT, FULL, CROSS JOIN"
phase: "Faz-2 Çekirdek"
difficulty: orta
motors: [postgresql, sqlite, mysql]
tags:
  - join
  - çok-tablo
  - anti-join
  - fan-out
  - self-join
  - natural-join
prereqs: ["[[M02_select_temelleri|M02]]"]
next: ["[[M05_aggregate_group_by|M05]]", "[[M04a_join_mekanigi|M04a]]", "[[M08_normalizasyon|M08]]"]
kavramlar: ["INNER JOIN", "LEFT JOIN", "RIGHT JOIN", "FULL JOIN", "CROSS JOIN", "ON", "USING", "NATURAL JOIN"]
ozet: "JOIN merdiveni, fan-out tehlikesi, anti-join deseni, LEFT JOIN + WHERE tuzağı."
type: modül
---

# MODÜL [M03](M03_join_turleri.md): ÇOKLU TABLO — JOIN TÜRLERİ VE SÖZDİZİMİ
## Faz: Çekirdek | Motor: PostgreSQL 17.10 · SQLite 3.52.0 | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M02](M02_select_temelleri.md) (SELECT Temelleri — Filtre, Sıralama, NULL Semantiği)
- **Sonraki:** [M05](M05_aggregate_group_by.md) (Aggregate + GROUP BY — önerilen yürüyüş). Paralel kollar: [M04a](M04a_join_mekanigi.md) (JOIN mekaniği, M05'ten sonra) · [M08](M08_normalizasyon.md) (şema tasarımı)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m03.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** `INNER`/`LEFT`/`RIGHT`/`FULL`/`CROSS JOIN`, `ON` vs `WHERE` ayrımı, fan-out (satır çoğalması), anti-join deseni, self-join, çok tablolu zincir, `USING`, `NATURAL JOIN` riski, JOIN'de tip uyumu

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

- **Hatırlar:** Beş JOIN türünü ve her birinin hangi tarafı koruduğunu.
- **Anlar:** `LEFT JOIN`'in ürettiği NULL'ların "veri yok" değil "eşleşme yok" anlamına geldiğini.
- **Uygular:** Dört tabloyu zincirleyerek analitik sorgu yazar; anti-join desenini kurar.
- **Analiz eder:** `ON`'daki koşulla `WHERE`'deki koşulun neden farklı sonuç verdiğini, **planner'ın join tipini fiziksel olarak değiştirdiğini** `EXPLAIN` ile gösterir.
- **Değerlendirir:** Fan-out'un aggregate sonuçlarını nasıl şişirdiğini ölçer; `NATURAL JOIN`'in üretimde neden yasaklandığını savunur.
- **Yeni durumda üretir:** Verilen bir raporlama gereksinimini doğru JOIN türünü seçerek, satır çoğalmasına düşmeden yazar.

---

### 2. NEDEN BU MODÜL VAR?

Bir ekip "her adres için sipariş sayısı" raporu yazdı. Rapor doğru görünüyordu ta ki finans ekibi ciroyu sorgulayana kadar: rapordaki toplam gerçek cironun neredeyse iki katıydı. Sorgu şuydu — `siparisler` tablosu `siparis_kalemleri` ile join'lenmiş, sonra `sum(siparisler.toplam_tutar)` alınmıştı. İki kalemi olan her sipariş **iki kez** toplanmıştı.

Aynı ekipte ikinci olay: "adresi olan ama teslim edilmiş siparişi olmayan müşteriler" listesi hep boş geliyordu. Sorgu `LEFT JOIN ... WHERE s.durum = 'teslim_edildi'` şeklindeydi. `WHERE`, `LEFT JOIN`'i sessizce `INNER JOIN`'e çevirmişti — korunması istenen satırlar tam da elenen satırlardı.

İki hata da sözdizimsel olarak kusursuz sorgulardan çıktı. Hiçbir motor uyarı vermedi. Bu modül, JOIN'in *ne döndürdüğünü* saymayı ve *neden* o kadar döndürdüğünü açıklamayı öğretir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 JOIN yeni bir şey değil — σ(×)'in kısaltması

[M01](M01_iliskisel_model.md)'de kartezyen çarpımı gördük: `|R × S| = |R| · |S|`. JOIN, o çarpımın **süzülmüş** halidir:

```
R ⋈_koşul S  ≡  σ_koşul(R × S)
```

Yani `INNER JOIN` cebirsel olarak yeni bir operatör değil, iki eski operatörün bileşimidir. Bunu bilmek iki şeyi açıklar:

1. **Neden `ON` unutulunca kartezyen çıkar** — süzgeç yoksa geriye çarpımın kendisi kalır (§5 Örnek 11).
2. **Neden planner JOIN sırasını değiştirebilir** — bileşim birleşmelidir (associative), [M01](M01_iliskisel_model.md) Örnek 10'da kanıtlandı.

`OUTER JOIN`'ler ise gerçekten yeni bir şey ekler: eşleşme bulunamayan satırları **NULL ile doldurarak** koruma. Bu, ilişkisel cebirin klasik operatörlerinde yoktur; SQL'in pratik bir eklentisidir.

#### 3.2 Beş tür, tek soru: hangi taraf korunur?

| Tür | Eşleşenler | Sol taraf eşleşmezse | Sağ taraf eşleşmezse |
|-----|-----------|---------------------|---------------------|
| `INNER` | ✅ | ❌ atılır | ❌ atılır |
| `LEFT` | ✅ | ✅ NULL ile korunur | ❌ atılır |
| `RIGHT` | ✅ | ❌ atılır | ✅ NULL ile korunur |
| `FULL` | ✅ | ✅ korunur | ✅ korunur |
| `CROSS` | — koşul yok, hepsi × hepsi — | | |

Bütün mesele budur. Geri kalan her şey bu tablodan türer.

#### 3.3 `ON` ile `WHERE` aynı şey değildir

Bu, modülün en kritik ayrımıdır ve mantıksal değerlendirme sırasından ([M02](M02_select_temelleri.md) §3.1) doğar:

```
1. FROM/JOIN  →  ON koşulu burada uygulanır, sonra NULL doldurma yapılır
2. WHERE      →  doldurma BİTTİKTEN sonra, sonuç kümesini süzer
```

`LEFT JOIN`'de eşleşmeyen satır NULL'larla doldurulur. Sonra `WHERE s.durum = 'teslim_edildi'` çalışır. O satırda `s.durum` NULL'dur, `NULL = 'teslim_edildi'` ise **UNKNOWN**'dır ve [M02](M02_select_temelleri.md)'de öğrendiğimiz gibi `WHERE` UNKNOWN'ı eler.

Sonuç: **`LEFT JOIN`, korumak için doldurduğu satırları `WHERE` ile geri kaybeder** — yani `INNER JOIN`'e dönüşür. Bu [M02](M02_select_temelleri.md)'nin üç değerli mantık dersinin doğrudan bir sonucudur; yeni bir kural değil.

Kural: *Korunan tarafa uygulanacak koşul `ON`'a, sonuç kümesine uygulanacak koşul `WHERE`'e yazılır.*

#### 3.4 Fan-out: JOIN satır sayısını korumaz

Programcı sezgisi JOIN'i "tabloya sütun eklemek" sanır. Yanlıştır. JOIN **satır çoğaltır.**

Sol tablodaki bir satır, sağ tabloda `n` satırla eşleşiyorsa çıktıda `n` kez görünür. `siparisler`'de 10 satır var, `siparis_kalemleri` ile join'lenince 12 satır çıkıyor — çünkü iki siparişin ikişer kalemi var (§5 Örnek 9).

Bu bir hata değil, JOIN'in tanımıdır. Hata, çoğalmış satırlar üzerinde toplama yapmaktır: `sum(siparisler.toplam_tutar)` artık aynı tutarı iki kez sayar (§5 Örnek 10 — 43.300 yerine 86.600).

> **Anahtar sezgi:** JOIN sütun eklemez, satır çoğaltır. Bir JOIN yazdığında sorman gereken ilk soru "hangi tablo korunuyor?", ikincisi "kaç satır olacak?"dır.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

`INNER`/`LEFT`/`RIGHT`/`FULL OUTER JOIN` ve `CROSS JOIN` ISO/IEC 9075'te tanımlıdır; `OUTER` anahtar kelimesi opsiyoneldir (`LEFT JOIN` ≡ `LEFT OUTER JOIN`). `ON` ile `WHERE` ayrımı da standarttır ve §5'te **iki motorda da birebir aynı** çıkmıştır.

`USING(sütun)` ortak adlı sütunlar için kısaltmadır ve sütunu çıktıda **bir kez** gösterir. `NATURAL JOIN` ise birleşme koşulunu *aynı adlı tüm sütunlardan* otomatik türetir — standart olmasına rağmen üretimde tehlikelidir (§5 Örnek 13).

#### 4.2 PostgreSQL Davranışı `[PostgreSQL]`

- Beş JOIN türünü de tam destekler.
- Planner `LEFT JOIN`'i `Hash Right Join` olarak gerçekleştirebilir (tarafları takas eder, semantiği korur) — §5 Örnek 14.
- **`WHERE` ile `LEFT JOIN`'in `INNER`'a dönüşmesi planda görünür**: `Hash Right Join` → `Hash Join` (§5 Örnek 14). Bu, tuzağın kanıtıdır.
- JOIN koşulunda **tip uyumu zorunludur**: `TEXT = INTEGER` karşılaştırması hata verir (§5 Örnek 15). [M01](M01_iliskisel_model.md)'deki domain zorlamasının JOIN'deki karşılığı.

#### 4.3 SQLite Davranışı `[SQLite]`

- `RIGHT` ve `FULL OUTER JOIN` **3.39 (2022)'den beri desteklenir.** Bu ortamdaki 3.52.0 sürümünde beş türün tamamı PostgreSQL ile **birebir aynı sonucu** verir (§5 Örnek 4). Eski SQLite bilgisiyle "RIGHT JOIN yok" demek artık yanlıştır.
- `ON`/`WHERE` ayrımı, fan-out ve anti-join deseni PostgreSQL ile **aynıdır** — bunlar standart davranıştır.
- Plan çıktısında `LEFT-JOIN` işareti bulunur; `WHERE` eklenince bu işaret **kaybolur** — SQLite planner'ı da aynı dönüşümü yapar (§5 Örnek 14).
- **JOIN koşulunda tip zorlaması yoktur**: `TEXT '1'` ile `INTEGER 1` sessizce eşleşir (§5 Örnek 15). [M01](M01_iliskisel_model.md)'deki tip afinitesi konusunun JOIN'e uzanan sonucu ve bu modülün en tehlikeli motor farkı.

#### 4.4 MySQL Davranışı `[MySQL]`

✅ **DOĞRULANDI** — MySQL 8.4.10 LTS üzerinde gerçek motorda çalıştırıldı.

**Bu modülün çekirdeği MySQL'de de aynı.** JOIN merdiveni, `ON`/`WHERE` tuzağı ve fan-out birebir tutuyor:

```
INNER 7 · LEFT 8 · RIGHT 10 · CROSS 40      ← PostgreSQL ile aynı
ON vs WHERE: 4 vs 6                          ← aynı tuzak
fan-out: 12 satır · 43300.00 → 86600.00      ← aynı şişme
NATURAL JOIN: 1 satır (ON id ile 2)          ← aynı tehlike
```

**Tek ama önemli fark — ⚠️ `FULL OUTER JOIN` DESTEKLENMİYOR:**

```sql
SELECT count(*) FROM adresler a FULL JOIN siparisler s ON s.adres_id=a.id;
-- ERROR 1064 (42000): You have an error in your SQL syntax ...
--                     near 'FULL JOIN siparisler s ON s.adres_id=a.id'
```

Örnek 6'daki `FULL JOIN` (11 satır) ve §10 Desen 2'deki mutabakat sorgusu MySQL'de **çalışmaz.** Taşınabilir karşılığı `LEFT` ve `RIGHT`'ın birleşimidir:

```sql
SELECT a.id AS adres, s.id AS siparis
  FROM adresler a LEFT JOIN siparisler s ON s.adres_id = a.id
UNION
SELECT a.id, s.id
  FROM adresler a RIGHT JOIN siparisler s ON s.adres_id = a.id;
```

`UNION` (küme, `ALL` değil) ortak satırların tekrarını siler — [M01](M01_iliskisel_model.md)'de öğrendiğimiz `R ∪ S` tam olarak burada işe yarıyor. Sonuç PostgreSQL'in `FULL JOIN`'iyle aynı 11 satırı verir.

**Motor karşılaştırması — beş JOIN türü:**

| Tür | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| `INNER` | ✅ 7 | ✅ 7 | ✅ 7 |
| `LEFT` | ✅ 8 | ✅ 8 | ✅ 8 |
| `RIGHT` | ✅ 10 | ✅ 10 | ✅ 10 |
| `FULL` | ✅ 11 | ✅ 11 | **❌ yok** |
| `CROSS` | ✅ 40 | ✅ 40 | ✅ 40 |

İlginç sonuç: **`FULL JOIN` konusunda SQLite, MySQL'den ileride.** SQLite 3.39'da (2022) ekledi; MySQL 8.4'ta hâlâ yok.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

> **Ön bilgi — bu bölümde henüz öğretilmemiş araçlar geçiyor.** Örneklerin bazıları kavramı *göstermek* için ileride öğretilecek araçları kullanır. Şimdilik yalnız şu kadarını bil, ayrıntısı kendi modülünde:
> - `count`, `sum`, `GROUP BY`, `FILTER` — fan-out'u **ölçmek** için kullanılıyor → [M05](M05_aggregate_group_by.md)
> - `NOT EXISTS` — Örnek 1 ve 8'deki anti-join'in alternatif yazımı → [M06a](M06a_subquery_exists.md)
> - `EXPLAIN (ANALYZE)` — planda join düğümünü görmek için → [M04a](M04a_join_mekanigi.md) (101)
> Bu araçları **anlamadan** örneklerin sonucunu okuyabilirsin; yazmaları beklenmiyor.

> Tüm çıktılar `sql_egitim` (PostgreSQL 17.10) ve `seed/egitim.db` (SQLite 3.52.0) üzerinde **gerçekten çalıştırılmıştır.**

#### Örnek 1 — Taban veri: neyi join'liyoruz?

```sql
SELECT (SELECT count(*) FROM adresler) AS adres_sayisi,
       (SELECT count(*) FROM siparisler) AS siparis_sayisi,
       (SELECT count(*) FROM siparisler WHERE adres_id IS NULL) AS adressiz_siparis,
       (SELECT count(*) FROM adresler a WHERE NOT EXISTS
          (SELECT 1 FROM siparisler s WHERE s.adres_id=a.id)) AS kullanilmamis_adres;
```

```
 adres_sayisi | siparis_sayisi | adressiz_siparis | kullanilmamis_adres
--------------+----------------+------------------+---------------------
            4 |             10 |                3 |                   1
```

Bu dört sayıyı aklında tut — sonraki her JOIN sonucunu bunlardan **türeteceksin.**

#### Örnek 2 — JOIN merdiveni ★

```sql
SELECT (SELECT count(*) FROM adresler a INNER JOIN siparisler s ON s.adres_id=a.id) AS inner_join,
       (SELECT count(*) FROM adresler a LEFT  JOIN siparisler s ON s.adres_id=a.id) AS left_join,
       (SELECT count(*) FROM adresler a RIGHT JOIN siparisler s ON s.adres_id=a.id) AS right_join,
       (SELECT count(*) FROM adresler a FULL  JOIN siparisler s ON s.adres_id=a.id) AS full_join,
       (SELECT count(*) FROM adresler CROSS JOIN siparisler)                        AS cross_join;
```

```
 inner_join | left_join | right_join | full_join | cross_join
------------+-----------+------------+-----------+------------
          7 |         8 |         10 |        11 |         40
```

**Yorum — her basamağı Örnek 1'den türet:**

| Tür | Satır | Nereden geliyor? |
|-----|-------|------------------|
| `INNER` | **7** | Yalnızca eşleşenler |
| `LEFT` | **8** | 7 + **1** kullanılmamış adres |
| `RIGHT` | **10** | 7 + **3** adressiz sipariş |
| `FULL` | **11** | 7 + 1 + 3 |
| `CROSS` | **40** | 4 × 10 ([M01](M01_iliskisel_model.md)'deki çarpım kuralı) |

Bu merdiven tesadüf değil: her JOIN türü, `INNER`'ın üstüne **korumak istediği tarafın eşleşmeyenlerini** ekler. Sayıyı ezberleme, türetmeyi öğren.

#### Örnek 3 — `INNER JOIN`: yalnızca eşleşenler

```sql
SELECT a.id AS adres_id, a.baslik, s.id AS siparis_id, s.durum
FROM adresler a INNER JOIN siparisler s ON s.adres_id=a.id
ORDER BY a.id, s.id;
```

```
 adres_id | baslik | siparis_id |     durum
----------+--------+------------+---------------
        1 | Ev     |          1 | teslim_edildi
        1 | Ev     |          2 | teslim_edildi
        1 | Ev     |          8 | teslim_edildi
        2 | Ev     |          3 | kargolandi
        2 | Ev     |          9 | hazirlaniyor
        3 | Is     |          4 | odendi
        3 | Is     |         10 | teslim_edildi
(7 rows)
```

**Dikkat:** Adres 1 **üç kez** görünüyor. Bu fan-out'un ilk işareti — 4 adres var ama 7 satır çıktı. Adres 4 hiç yok.

#### Örnek 4 — `LEFT JOIN`: eşleşmeyen sol satır NULL ile korunur

```sql
SELECT a.id AS adres_id, a.baslik, s.id AS siparis_id, s.durum
FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id
ORDER BY a.id, s.id;
```

```
 adres_id | baslik | siparis_id |     durum
----------+--------+------------+---------------
        1 | Ev     |          1 | teslim_edildi
        1 | Ev     |          2 | teslim_edildi
        1 | Ev     |          8 | teslim_edildi
        2 | Ev     |          3 | kargolandi
        2 | Ev     |          9 | hazirlaniyor
        3 | Is     |          4 | odendi
        3 | Is     |         10 | teslim_edildi
        4 | Is     |            |                ← NULL ile dolduruldu
(8 rows)
```

**Yorum:** Son satır `INNER`'da yoktu. Adres 4'ün hiç siparişi yok, ama `LEFT JOIN` onu koruyup sağ taraftaki sütunları NULL ile doldurdu.

**Bu NULL'lar önemli:** tabloda saklanan bir NULL değil, **JOIN'in ürettiği** bir NULL. Anlamı "değer bilinmiyor" değil, **"eşleşme yok"**. Ama [M02](M02_select_temelleri.md)'nin tüm NULL kuralları bunlara da aynen uygulanır — Örnek 7'deki tuzak tam olarak buradan doğar.

#### Örnek 5 — `RIGHT JOIN`: sağ taraf korunur

```sql
SELECT a.id AS adres_id, s.id AS siparis_id, s.durum
FROM adresler a RIGHT JOIN siparisler s ON s.adres_id=a.id
WHERE a.id IS NULL
ORDER BY s.id;
```

```
 adres_id | siparis_id |     durum
----------+------------+---------------
          |          5 | beklemede
          |          6 | iptal
          |          7 | teslim_edildi
(3 rows)
```

**Yorum:** `adres_id`'si NULL olan 3 sipariş (Örnek 1'deki `adressiz_siparis`). `RIGHT JOIN` bunları korudu; `INNER` atardı.

`RIGHT JOIN` ≡ tarafları takas edilmiş `LEFT JOIN`. Çoğu ekip okunabilirlik için yalnızca `LEFT JOIN` kullanır ve tablo sırasını ona göre yazar — makul bir konvansiyondur.

#### Örnek 6 — `FULL JOIN`: iki taraf da korunur

```sql
SELECT count(*) FILTER (WHERE a.id IS NULL) AS sol_bos,
       count(*) FILTER (WHERE s.id IS NULL) AS sag_bos,
       count(*) FILTER (WHERE a.id IS NOT NULL AND s.id IS NOT NULL) AS eslesen,
       count(*) AS toplam
FROM adresler a FULL JOIN siparisler s ON s.adres_id=a.id;
```

```
 sol_bos | sag_bos | eslesen | toplam
---------+---------+---------+--------
       3 |       1 |       7 |     11
```

**Yorum:** 7 eşleşen + 3 sahipsiz sipariş + 1 kullanılmamış adres = 11. Örnek 2'deki merdivenin aritmetiği burada açıkça görünüyor. `FULL JOIN` en çok **veri mutabakatında** işe yarar: "iki tarafta da eşleşmeyen ne var?" sorusunu tek sorguda cevaplar.

#### Örnek 7 — `ON` vs `WHERE` ★★

Bu modülün en pahalı hatası.

```sql
SELECT (SELECT count(*) FROM adresler a LEFT JOIN siparisler s
          ON s.adres_id=a.id WHERE s.durum='teslim_edildi') AS where_ile,
       (SELECT count(*) FROM adresler a LEFT JOIN siparisler s
          ON s.adres_id=a.id AND s.durum='teslim_edildi')   AS on_ile;
```

```
 where_ile | on_ile
-----------+--------
         4 |      6
```

Aynı koşul, aynı JOIN, **farklı sonuç.** Satırlara bakalım:

```sql
-- ON ile: her adres korunuyor
SELECT a.id, a.baslik, s.id AS siparis_id, s.durum
FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id AND s.durum='teslim_edildi'
ORDER BY a.id, s.id;
```

```
 id | baslik | siparis_id |     durum
----+--------+------------+---------------
  1 | Ev     |          1 | teslim_edildi
  1 | Ev     |          2 | teslim_edildi
  1 | Ev     |          8 | teslim_edildi
  2 | Ev     |            |                 ← korundu, eşleşmesi yok
  3 | Is     |         10 | teslim_edildi
  4 | Is     |            |                 ← korundu, siparişi yok
(6 rows)
```

```sql
-- WHERE ile: adres 2 ve 4 KAYBOLDU
SELECT a.id, a.baslik, s.id AS siparis_id, s.durum
FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id
WHERE s.durum='teslim_edildi'
ORDER BY a.id, s.id;
```

```
 id | baslik | siparis_id |     durum
----+--------+------------+---------------
  1 | Ev     |          1 | teslim_edildi
  1 | Ev     |          2 | teslim_edildi
  1 | Ev     |          8 | teslim_edildi
  3 | Is     |         10 | teslim_edildi
(4 rows)
```

**Mekanizma — [M02](M02_select_temelleri.md)'nin doğrudan sonucu:**

`LEFT JOIN` önce adres 2 ve 4 için NULL dolu satırlar üretti. Sonra `WHERE s.durum = 'teslim_edildi'` çalıştı. O satırlarda `s.durum` NULL:

```
NULL = 'teslim_edildi'  →  UNKNOWN  →  WHERE eler
```

`LEFT JOIN` korudu, `WHERE` geri aldı. **Sorgu fiilen `INNER JOIN` oldu.**

**Hangisi doğru?** Soruya bağlı:
- *"Her adres için teslim edilmiş siparişleri göster, siparişi olmayan adresleri de listele"* → **`ON`**
- *"Yalnızca teslim edilmiş siparişleri göster"* → **`WHERE`** (ama o zaman `LEFT JOIN` yazmanın anlamı yok, `INNER JOIN` yaz — niyetin okunur olsun)

**Kural:** `LEFT JOIN` yazdıysan ve korunan tarafın *sağındaki* bir sütuna `WHERE` koşulu koyuyorsan, neredeyse kesinlikle hata yapıyorsun. Ya koşul `ON`'a taşınmalı, ya `IS NULL` ile birleştirilmeli (Örnek 8), ya da JOIN zaten `INNER` olmalı.

#### Örnek 8 — Anti-join deseni: `LEFT JOIN` + `IS NULL`

Örnek 7'nin kuralının meşru istisnası:

```sql
SELECT a.id, a.baslik, a.sehir
FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id
WHERE s.id IS NULL;
```

```
 id | baslik |  sehir
----+--------+----------
  4 | Is     | Istanbul
(1 row)
```

**Yorum:** Burada `WHERE` bilerek NULL'ları yakalıyor — yani "eşleşme bulunamayanları" seçiyor. Bu **anti-join** desenidir ve [M02](M02_select_temelleri.md) Örnek 6'daki `NOT EXISTS` ile aynı soruyu cevaplar, aynı cevabı verir (adres 4).

Üç yazım da aynı sonucu verir:

```sql
LEFT JOIN ... WHERE s.id IS NULL     -- anti-join deseni
WHERE NOT EXISTS (SELECT 1 ...)      -- M02'de öğrendik
WHERE id NOT IN (SELECT ...)         -- ❌ NULL varsa BOZUK (M02 Örnek 6)
```

İlk ikisi doğru; üçüncüsü [M02](M02_select_temelleri.md)'de kanıtlandığı gibi 0 satır döndürür. `NOT EXISTS` genelde en okunabilir olanıdır.

#### Örnek 9 — Fan-out: satır çoğalması ★

```sql
SELECT (SELECT count(*) FROM siparisler) AS siparis_satiri,
       (SELECT count(*) FROM siparis_kalemleri) AS kalem_satiri,
       (SELECT count(*) FROM siparisler s JOIN siparis_kalemleri k ON k.siparis_id=s.id) AS join_satiri;
```

```
 siparis_satiri | kalem_satiri | join_satiri
----------------+--------------+-------------
             10 |           12 |          12
```

10 sipariş join'den **12 satır** olarak çıktı. Görünür hali:

```sql
SELECT s.id AS siparis_id, s.toplam_tutar, k.urun_id, k.miktar
FROM siparisler s JOIN siparis_kalemleri k ON k.siparis_id=s.id
WHERE s.id IN (8,10) ORDER BY s.id, k.urun_id;
```

```
 siparis_id | toplam_tutar | urun_id | miktar
------------+--------------+---------+--------
          8 |      5300.00 |       7 |      2
          8 |      5300.00 |       8 |      1     ← sipariş 8 iki kez
         10 |     38000.00 |       5 |      1
         10 |     38000.00 |       7 |      2     ← sipariş 10 iki kez
```

`toplam_tutar` **tekrar ediyor.** Sipariş başına bir kez saklanan değer, join'den sonra kalem sayısı kadar kopyalandı.

#### Örnek 10 — Fan-out tuzağı: şişen toplam ★★

```sql
SELECT (SELECT sum(toplam_tutar) FROM siparisler WHERE id IN (8,10)) AS gercek_toplam,
       (SELECT sum(s.toplam_tutar) FROM siparisler s
          JOIN siparis_kalemleri k ON k.siparis_id=s.id
         WHERE s.id IN (8,10)) AS join_sonrasi_sisen;
```

```
 gercek_toplam | join_sonrasi_sisen
---------------+--------------------
      43300.00 |           86600.00
```

**Tam iki katı.** §2'deki finans hatası buydu.

**Neden:** Her siparişin 2 kalemi var → her `toplam_tutar` 2 kez toplandı. Kalem sayısı değişkense çarpan da değişir; hata sabit bir oran bile olmaz, veriyle birlikte kayar. Bu yüzden gözle yakalanması çok zordur.

**Savunma — üç yol:**
1. Toplamı **join'den önce** al (subquery/CTE ile — [M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)/[M07](M07_cte.md)).
2. `sum(DISTINCT ...)` — ⚠️ yalnızca değerler benzersizse doğru; iki sipariş aynı tutara sahipse bu da yanlış sayar. Güvenilmez.
3. Doğru **granülerlik** seç: kalem düzeyinde toplama yapacaksan `sum(k.miktar * k.birim_fiyat)` kullan — o zaten kalem başına bir kez var.

**Genel kural:** Bir JOIN'den sonra aggregate alıyorsan, "bu sütun bu granülerlikte tekrar ediyor mu?" diye sor. Tekrar ediyorsa toplama yanlıştır. [M05](M05_aggregate_group_by.md)'te bu konuyu `GROUP BY` ile derinleştireceğiz.

#### Örnek 11 — `ON` unutulursa: sessiz kartezyen

```sql
SELECT count(*) AS virgul_on_unutuldu FROM adresler, siparisler;
```

```
 virgul_on_unutuldu
--------------------
                 40
```

**Yorum:** Eski virgül sözdiziminde birleşme koşulu `WHERE`'e yazılır. Yazılmazsa kartezyen çıkar — **hata yok, uyarı yok**, sadece 4 × 10 = 40 satır ([M01](M01_iliskisel_model.md)'in çarpım kuralı).

Modern `JOIN ... ON` sözdiziminin en büyük pratik faydası budur: `ON` yazmayı unutursan **sözdizimi hatası alırsın**, sessiz kartezyen değil. Kasıtlı kartezyen için `CROSS JOIN` yazılır — niyet okunur olur.

**Kural:** Virgül sözdizimini kullanma. Yalnızca eski kod okurken tanı.

#### Örnek 12 — Self-join: tablo kendisiyle

```sql
SELECT c.id, c.ad AS kategori, p.ad AS ust_kategori
FROM kategoriler c LEFT JOIN kategoriler p ON c.ust_id=p.id
ORDER BY c.id;
```

```
 id |  kategori  | ust_kategori
----+------------+--------------
  1 | Elektronik |
  2 | Bilgisayar | Elektronik
  3 | Telefon    | Elektronik
  4 | Laptop     | Bilgisayar
  5 | Masaüstü   | Bilgisayar
  6 | iPhone     | Telefon
  7 | Android    | Telefon
  8 | Giyim      |
  9 | Kadin      | Giyim
 10 | Erkek      | Giyim
(10 rows)
```

**Yorum:** Aynı tablo iki farklı takma adla (`c` ve `p`) iki ayrı tabloymuş gibi kullanıldı. Takma ad **zorunludur** — `ON kategoriler.ust_id = kategoriler.id` anlamsızdır.

`LEFT JOIN` seçildi çünkü kök kategorilerin (`Elektronik`, `Giyim`) üstü yok; `INNER` olsaydı ikisi de kaybolurdu.

**Sınır:** Bu sorgu yalnızca **bir seviye** yukarı çıkar. "Laptop'un tüm ataları" (Laptop → Bilgisayar → Elektronik) için her seviyeye bir JOIN daha gerekir ve derinlik önceden bilinmiyorsa bu yöntem çöker. Çözüm **recursive CTE**'dir — [M07](M07_cte.md)'nin konusu. Bu tablo oraya hazırlık olarak tasarlandı.

#### Örnek 13 — Çok tablolu zincir ve `NATURAL JOIN` riski

Dört tablo zinciri:

```sql
SELECT k.isim, s.id AS siparis, u.ad AS urun, sk.miktar, sk.birim_fiyat
FROM kullanicilar k
JOIN siparisler s         ON s.kullanici_id=k.id
JOIN siparis_kalemleri sk ON sk.siparis_id=s.id
JOIN urunler u            ON u.id=sk.urun_id
WHERE k.id=4 ORDER BY s.id, u.ad;
```

```
  isim  | siparis |         urun          | miktar | birim_fiyat
--------+---------+-----------------------+--------+-------------
 Mehmet |       1 | Dell XPS 15 Laptop    |      1 |    45000.00
 Mehmet |       2 | MacBook Pro 14 inc    |      1 |    75000.00
 Mehmet |       8 | Mekanik Klavye Cherry |      1 |     2300.00
 Mehmet |       8 | USB-C Hub 10 Port     |      2 |     1500.00
(4 rows)
```

**Yorum:** Mehmet'in 3 siparişi var ama 4 satır çıktı — sipariş 8'in iki kalemi olduğu için (fan-out). Zincirde her JOIN bir öncekinin sonucuna uygulanır; kardinalite her adımda değişebilir.

Şimdi `NATURAL JOIN` tehlikesi — izole şemada:

```sql
CREATE TABLE test_m03.a (id INT, ad TEXT, olusturma DATE);
CREATE TABLE test_m03.b (id INT, ad TEXT, deger INT);
INSERT INTO test_m03.a VALUES (1,'x','2026-01-01'),(2,'y','2026-01-02');
INSERT INTO test_m03.b VALUES (1,'x',100),(2,'FARKLI',200);

SELECT * FROM test_m03.a NATURAL JOIN test_m03.b;
```

```
 id | ad | olusturma  | deger
----+----+------------+-------
  1 | x  | 2026-01-01 |   100
(1 row)
```

```sql
SELECT a.id, a.ad, b.ad, b.deger FROM test_m03.a a JOIN test_m03.b b ON a.id=b.id;
```

```
 id | ad |   ad   | deger
----+----+--------+-------
  1 | x  | x      |   100
  2 | y  | FARKLI |   200
(2 rows)
```

**Yorum:** `NATURAL JOIN` **1 satır**, açık `ON id` **2 satır** döndürdü. Çünkü `NATURAL` aynı adlı *tüm* sütunlardan birleşti: `id` **ve** `ad`. Satır 2'de `ad` değerleri farklı olduğu için düştü.

Tehlike sadece bu değil: bugün doğru çalışan bir `NATURAL JOIN`, yarın birine `ALTER TABLE ... ADD COLUMN guncelleme` eklendiğinde **sessizce** birleşme koşulunu değiştirir. Sorguya dokunulmamıştır ama sonuç değişmiştir.

**Kural: `NATURAL JOIN`'i üretimde kullanma.** `USING(id)` güvenli bir orta yoldur — sütunu açıkça belirtir ve çıktıda bir kez gösterir.

#### Örnek 14 — Planlar: `LEFT JOIN`'in `INNER`'a dönüşmesi ★★

```sql
EXPLAIN (COSTS OFF) SELECT a.baslik, s.durum
FROM adresler a JOIN siparisler s ON s.adres_id=a.id;
```

```
 Hash Join
   Hash Cond: (s.adres_id = a.id)
   ->  Seq Scan on siparisler s
   ->  Hash
         ->  Seq Scan on adresler a
```

```sql
EXPLAIN (COSTS OFF) SELECT a.baslik, s.durum
FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id;
```

```
 Hash Right Join                    ← LEFT semantiği korunuyor
   Hash Cond: (s.adres_id = a.id)
   ->  Seq Scan on siparisler s
   ->  Hash
         ->  Seq Scan on adresler a
```

```sql
EXPLAIN (COSTS OFF) SELECT a.baslik, s.durum
FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id
WHERE s.durum='teslim_edildi';
```

```
 Hash Join                          ← INNER'a DÖNÜŞTÜ!
   Hash Cond: (s.adres_id = a.id)
   ->  Seq Scan on siparisler s
         Filter: ((durum)::text = 'teslim_edildi'::text)
   ->  Hash
         ->  Seq Scan on adresler a
```

**Plan yorumu — Örnek 7'nin kanıtı:**

- `LEFT JOIN` planda **`Hash Right Join`** olarak göründü. Planner tabloların yerini takas etti (küçük tabloyu hash'lemek için) ama `LEFT` semantiğini `Right Join` olarak korudu. Bu bir çelişki değil, fiziksel bir optimizasyon.
- `WHERE` eklenince plan **`Hash Join`** oldu — yani düz `INNER`. Planner, `WHERE`'in NULL dolu satırları zaten eleyeceğini anladı ve outer join'i tamamen kaldırdı.
- Ayrıca `Filter` **`Seq Scan`'in içine indi** (predicate pushdown, [M01](M01_iliskisel_model.md)'de de görmüştük): daha az satır hash'lenecek.

**Yani "`WHERE`, `LEFT JOIN`'i `INNER`'a çevirir" bir benzetme değil, planner'ın gerçekten yaptığı fiziksel dönüşümdür.** Tuzağı bir daha unutmamanın en sağlam yolu bu planı görmüş olmaktır.

Anti-join deseninin planı ise farklı:

```sql
EXPLAIN (COSTS OFF) SELECT a.baslik FROM adresler a
LEFT JOIN siparisler s ON s.adres_id=a.id WHERE s.id IS NULL;
```

```
 Hash Right Join                    ← LEFT korundu (dönüşüm YOK)
   Hash Cond: (s.adres_id = a.id)
   Filter: (s.id IS NULL)
   ->  Seq Scan on siparisler s
   ->  Hash
         ->  Seq Scan on adresler a
```

`IS NULL` filtresi NULL dolu satırları **istediği** için planner outer join'i kaldıramadı. Örnek 8'deki desenin neden meşru olduğunun plan düzeyindeki kanıtı.

`[SQLite]` Aynı dönüşüm SQLite'ta da var, kendi notasyonuyla:

```
-- LEFT JOIN
|--SCAN a
|--BLOOM FILTER ON s (adres_id=?)
`--SEARCH s USING AUTOMATIC COVERING INDEX (adres_id=?) LEFT-JOIN

-- LEFT JOIN + WHERE
|--SCAN s
`--SEARCH a USING INTEGER PRIMARY KEY (rowid=?)
```

İlk planda **`LEFT-JOIN`** işareti var, ikincisinde **yok.** SQLite planner'ı da outer join'i kaldırdı. İki bağımsız motorun aynı dönüşümü yapması, bunun bir motor kaprisi değil **mantıksal bir zorunluluk** olduğunu gösterir.

#### Örnek 15 — JOIN'de tip uyumu: motor farkı ★

```sql
-- [PostgreSQL]
CREATE TABLE test_m03.t1 (k TEXT);
CREATE TABLE test_m03.t2 (k INTEGER);
INSERT INTO test_m03.t1 VALUES ('1'),('2');
INSERT INTO test_m03.t2 VALUES (1),(2);
SELECT count(*) AS text_int_join FROM test_m03.t1 a JOIN test_m03.t2 b ON a.k=b.k;
```

```
ERROR:  operator does not exist: text = integer
LINE 1: ...t_int_join FROM test_m03.t1 a JOIN test_m03.t2 b ON a.k=b.k;
                                                                  ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

```sql
-- [SQLite] aynı test
SELECT count(*) AS text_int_join FROM test_m03_t1 a JOIN test_m03_t2 b ON a.k=b.k;
```

```
text_int_join
-------------
            2
```

**Yorum — [M01](M01_iliskisel_model.md)'in domain dersinin JOIN'e uzanması:**

PostgreSQL `TEXT = INTEGER` karşılaştırmasını **reddetti**. SQLite **sessizce eşleştirdi** ve 2 satır döndürdü.

Bu, [M01](M01_iliskisel_model.md) Örnek 8'de gördüğümüz tip afinitesinin en tehlikeli sonucudur. Yanlış tipte tanımlanmış bir foreign key sütunu SQLite'ta **yıllarca fark edilmeden çalışabilir** — ta ki veriler PostgreSQL'e taşınana veya bir kenar durum ortaya çıkana kadar. PostgreSQL aynı hatayı ilk sorguda yakalar.

**Ders:** Motorun katılığı bir engel değil, ücretsiz bir test katmanıdır. SQLite'ın hoşgörüsü geliştirmeyi kolaylaştırır, hatayı gizler.

#### Örnek 16 — SQLite parite doğrulaması

```sql
-- [SQLite] Örnek 2, 7, 9, 10'un tamamı
```

```
##### JOIN merdiveni
inner_join  left_join  right_join  full_join  cross_join
         7          8          10         11          40

##### ON vs WHERE
where_ile  on_ile
        4       6

##### fan-out ve şişen toplam
join_satiri  gercek    sisen
         12  43300.0  86600.0

##### anti-join
id  baslik
 4  Is
```

**Yorum:** Dört testin **tamamı PostgreSQL ile birebir aynı.** Özellikle `RIGHT JOIN` (10) ve `FULL JOIN` (11) — bunlar SQLite 3.39'dan (2022) önce **desteklenmiyordu.** "SQLite'ta RIGHT JOIN yok" bilgisi bu sürümde artık geçersizdir.

Tek fark yine sayısal render'da: `43300.0` (SQLite `real`) vs `43300.00` (PostgreSQL `numeric`) — [M01](M01_iliskisel_model.md) ve [M02](M02_select_temelleri.md)'de gördüğümüz aynı ayrım.

---

### 6. LABORATUVAR — SV1 → SV4

*(Faz profili: Çekirdek → Laboratuvar ★★★★☆)*

#### SV1 — Çalıştır & Gözlemle

```sql
SELECT (SELECT count(*) FROM adresler a INNER JOIN siparisler s ON s.adres_id=a.id) AS inner_join,
       (SELECT count(*) FROM adresler a LEFT  JOIN siparisler s ON s.adres_id=a.id) AS left_join,
       (SELECT count(*) FROM adresler a RIGHT JOIN siparisler s ON s.adres_id=a.id) AS right_join,
       (SELECT count(*) FROM adresler a FULL  JOIN siparisler s ON s.adres_id=a.id) AS full_join;
```

**Gözlem sorusu:** 7 → 8 → 10 → 11 merdivenindeki her artışı Örnek 1'deki dört sayıdan türet. `FULL` neden tam olarak `INNER + (LEFT farkı) + (RIGHT farkı)` ediyor?

#### SV2 — Modifiye Et & Hipotez Kur

Her biri için **çalıştırmadan önce** kaç satır geleceğini yaz:

```sql
-- (a)
SELECT count(*) FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id WHERE s.durum='iptal';
-- (b)
SELECT count(*) FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id AND s.durum='iptal';
-- (c)
SELECT count(*) FROM adresler a LEFT JOIN siparisler s ON s.adres_id=a.id WHERE s.durum='iptal' OR s.id IS NULL;
```

**Hipotez kontrolü:** (a) ve (b) neden farklı? (c) neyi kurtarıyor ve bu, Örnek 8'deki anti-join deseninin bir varyantı mı? Not: seed'de iptal edilmiş tek sipariş (id=6) **adressizdir** — bu bilgi tahminini nasıl değiştiriyor?

#### SV3 — Sıfırdan Yaz

1. Hiç sipariş vermemiş kullanıcıları **üç farklı yolla** bul: `LEFT JOIN + IS NULL`, `NOT EXISTS`, `EXCEPT` ([M01](M01_iliskisel_model.md)). Üçü aynı sonucu veriyor mu?
2. Her kullanıcı için sipariş sayısını listele — **sipariş vermemişler 0 ile görünsün.** (İpucu: hangi JOIN türü? `count(*)` mi `count(s.id)` mi? [M02](M02_select_temelleri.md)'deki NULL atlama kuralını hatırla.)
3. Ürün başına toplam satılan miktarı bul. Hiç satılmamış ürünler de listede olsun.
4. Kategorileri üst kategori adıyla birlikte listele; kök kategoriler `'(kök)'` yazsın. (`COALESCE` + self-join)
5. **Fan-out testi:** Kullanıcı 4'ün toplam harcamasını hesapla. Önce `siparisler`'i `siparis_kalemleri` ile join'leyip `sum(s.toplam_tutar)` al, sonra join'siz hesapla. **Farkı gör ve açıkla.**

#### SV4 — Üretim Senaryosu `[ZORUNLU]`

> **Zamanlama:** Bu görev `GROUP BY`, `count`/`sum` ve `FILTER` ister — bunlar [M05](M05_aggregate_group_by.md)'te öğretilir. SV4'ü ve §11 mini projeyi **M05'i bitirdikten sonra** yap; M03'ten M04a'ya geçmek için şart değildir. M05'in sonunda bu görevlere geri dönmen beklenir.

**Gereksinim:** Satış ekibi "adres bazlı performans raporu" istiyor:

- Her adres listelenecek — **hiç siparişi olmayan adresler dahil.**
- Her adres için: toplam sipariş sayısı, teslim edilmiş sipariş sayısı, toplam ciro.
- Ciro **doğru** olmalı (fan-out yok).
- Sonuç ciroya göre azalan, deterministik sıralı.

**Görevler:**
1. Sorguyu yaz ve çalıştır. Adres 4 (`Is`/Istanbul) listede **0 değerleriyle** görünmeli — görünmüyorsa Örnek 7 tuzağına düştün.
2. "Teslim edilmiş sipariş sayısı"nı nasıl hesapladın? `WHERE` kullandıysan neden yanlış? (`FILTER` veya `CASE` kullan.)
3. Ciroyu `siparis_kalemleri` üzerinden hesapla ve `siparisler.toplam_tutar` ile karşılaştır. Tutuyorlar mı? Tutmuyorsa hangisi doğru ve neden?
4. `EXPLAIN (ANALYZE)` al. Kaç JOIN düğümü var, tipleri ne? `LEFT JOIN`'ler `Hash Right Join` olarak mı görünüyor, yoksa biri `Hash Join`'e mi dönüşmüş? **Dönüşmüşse bu bir hatadır — bul ve düzelt.**
5. Aynı sorguyu SQLite'ta çalıştır. Kaç yer değiştirmen gerekti?

> Bu modül **keystone**'dur: [M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md) (join mekaniği), [M05](M05_aggregate_group_by.md) (aggregate + GROUP BY) ve [M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md) (subquery) doğrudan buraya yaslanır. SV1–SV3'ü tamamlamadan ilerleme; SV4'ü M05'ten sonra tamamla.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### Tuzak 1 — `LEFT JOIN` + sağ tablo sütununda `WHERE` ★★

```sql
FROM a LEFT JOIN s ON s.adres_id=a.id WHERE s.durum='teslim_edildi'   -- ❌ INNER oldu
```

**Kanıt:** Örnek 7 (4 vs 6 satır) ve Örnek 14 (`Hash Right Join` → `Hash Join`).

**Doğrusu:** Koşulu `ON`'a taşı, ya da gerçekten `INNER` istiyorsan öyle yaz.

#### Tuzak 2 — Fan-out sonrası aggregate ★★

```sql
SELECT sum(s.toplam_tutar) FROM siparisler s JOIN siparis_kalemleri k ON ...  -- ❌ şişer
```

**Kanıt:** Örnek 10 — 43.300 yerine 86.600.

**Doğrusu:** Toplamı join'den önce al ([M06a](M06a_subquery_exists.md)/[M06b](M06b_set_lateral.md)/[M07](M07_cte.md)), ya da doğru granülerlikte topla (`sum(k.miktar*k.birim_fiyat)`).

#### Tuzak 3 — `NATURAL JOIN`

```sql
FROM a NATURAL JOIN b   -- ❌ hangi sütunlardan birleştiği görünmüyor
```

**Kanıt:** Örnek 13 — `id` ve `ad`'dan birleşti, 2 yerine 1 satır. Yeni sütun eklenince sorgu sessizce değişir.

**Doğrusu:** `JOIN b USING (id)` veya açık `ON`.

#### Tuzak 4 — Virgül sözdizimi + unutulan koşul

```sql
FROM adresler, siparisler   -- ❌ 40 satır, sessiz kartezyen
```

**Kanıt:** Örnek 11.

**Doğrusu:** `JOIN ... ON`. Kasıtlıysa `CROSS JOIN` yaz.

#### Tuzak 5 — `LEFT JOIN` sonrası `count(*)`

```sql
SELECT a.id, count(*) FROM adresler a LEFT JOIN siparisler s ON ... GROUP BY a.id  -- ❌ 0 yerine 1
```

**Neden yanlış:** Eşleşmeyen adres için de bir satır vardır (NULL dolu), `count(*)` onu **1** sayar. Doğru cevap 0'dır.

**Doğrusu:** `count(s.id)` — [M02](M02_select_temelleri.md)'de öğrendiğimiz gibi aggregate NULL'u atlar. Bu iki modülün kesiştiği en pratik nokta; SV3.2 bunu sorguluyor.

#### Tuzak 6 — Zincirde JOIN türünü kaybetmek

```sql
FROM a LEFT JOIN b ON ... JOIN c ON c.x = b.x   -- ❌ INNER, b'nin NULL'ları c'de eşleşmez
```

**Neden yanlış:** `LEFT JOIN` ile korunan satırların `b` sütunları NULL'dur; sonraki `INNER JOIN` onları eler. Koruma zincirin ortasında kaybolur.

**Doğrusu:** Zincirin devamı da `LEFT JOIN` olmalı.

#### Tuzak 7 — JOIN'de tip uyumsuzluğu `[SQLite]`

**Kanıt:** Örnek 15 — SQLite `TEXT`/`INTEGER` join'ini sessizce yaptı, PostgreSQL reddetti.

**Doğrusu:** Foreign key sütunlarını referans verdikleri sütunla **aynı tipte** tanımla; şema tasarımında doğrula ([M08](M08_normalizasyon.md)/[M09](M09_veri_butunlugu.md)).

---

### 8. GÜVENLİK GÖZÜYLE

*(Faz profili: Çekirdek → ★★★☆☆)*

JOIN'in güvenlik boyutu **yetki sızıntısıdır** ve iki farklı biçimde ortaya çıkar.

#### 8.1 JOIN, filtreyi atlatabilir

Çok kiracılı (multi-tenant) bir sistemde her sorguya kiracı filtresi konur:

```sql
-- Görünüşte güvenli
SELECT s.* FROM siparisler s
JOIN adresler a ON a.id = s.adres_id
WHERE a.kullanici_id = $1;
```

Bu sorgu **adressiz siparişleri hiç göstermez** (Örnek 1: 3 adet). Görünürde sorun yok. Ama geliştirici "eksik kayıt var" şikâyeti üzerine `LEFT JOIN`'e çevirirse:

```sql
-- ❌ Artık BAŞKA kullanıcıların adressiz siparişleri de geliyor
SELECT s.* FROM siparisler s
LEFT JOIN adresler a ON a.id = s.adres_id
WHERE a.kullanici_id = $1 OR a.id IS NULL;
```

`OR a.id IS NULL` koşulu, **kiracı filtresini tamamen baypas eder**. `test_m03_sec` izole şemasında kanıtlandı — kullanıcı 100'ün kendi verisi 1 satır, ama sızan sorgu 3 satır döndürüyor:

```sql
-- GÜVENLİ: INNER JOIN + kiracı filtresi   (tezgâh: seed/tezgah/m03.sql)
SELECT s.id, s.gizli FROM test_m03_sec.siparis s JOIN test_m03_sec.adres a ON a.id=s.adres_id WHERE a.kullanici_id=100;
```
```
 id |        gizli
----+----------------------
  1 | kullanici-100-verisi        ← yalnızca kendi verisi
```

```sql
-- ZAFİYETLİ: LEFT JOIN + OR a.id IS NULL
SELECT s.id, s.gizli FROM test_m03_sec.siparis s LEFT JOIN test_m03_sec.adres a ON a.id=s.adres_id
WHERE a.kullanici_id=100 OR a.id IS NULL;
```
```
 id |             gizli
----+-------------------------------
  1 | kullanici-100-verisi
  3 | ADRESSIZ-kullanici-999-verisi   ← BAŞKASININ verisi
  4 | ADRESSIZ-kullanici-777-verisi   ← BAŞKASININ verisi
```

Kullanıcı 100, hiç yetkisi olmayan 999 ve 777'nin kayıtlarını gördü. Örnek 8'deki masum anti-join deseni, yetki sorgusunda felakete dönüşür.

**Savunma:** Yetki filtresini asla `OR` ile gevşetme. Kiracı kimliğini **her tabloda** taşı ve her tabloya ayrı ayrı uygula; NULL'a bağlı mantık kurma. Kalıcı çözüm **Row-Level Security**'dir ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)).

#### 8.2 Fan-out, veri sızdırmanın ölçüm aracıdır

Örnek 10'da fan-out'un toplamları şişirdiğini gördük. Saldırgan açısından bu bir **oracle**'dır: bir arama sonucundaki satır sayısı, kullanıcının göremediği ilişkili tablodaki kayıt sayısını sızdırır. "Kaç satır döndü?" sorusu, "bu kullanıcının kaç siparişi var?" sorusunun cevabı olabilir — veri içeriği görünmese bile.

**Savunma:** Kullanıcıya dönen sonuç kümesinin granülerliğini bilinçli seç; sayım gerekiyorsa yetki sınırı içinde hesaplanmış bir aggregate döndür, ham join sonucu değil.

#### 8.3 Test disiplini

Bu modülün tüm yıkıcı deneyleri `test_m03` izole şemasında yapılmıştır ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)). `NATURAL JOIN` ve tip uyumsuzluğu testleri seed şemasına dokunmaz.

---

### 9. PERFORMANS BOYUTU

*(Faz profili: Çekirdek → ★★★☆☆)*

#### 9.1 JOIN türü planı belirler

Örnek 14'te doğrulanan üç plan:

| Sorgu | Plan düğümü |
|-------|-------------|
| `INNER JOIN` | `Hash Join` |
| `LEFT JOIN` | `Hash Right Join` |
| `LEFT JOIN` + `WHERE` (sağ sütun) | **`Hash Join`** — outer kaldırıldı |
| `LEFT JOIN` + `WHERE ... IS NULL` | `Hash Right Join` + `Filter` |

**Pratik sonuç:** `LEFT JOIN` yazıp plandaki join düğümünde `Left`/`Right`/`Anti` sözcüğünü göremiyorsan (algoritma `Hash`, `Merge` ya da `Nested Loop` olabilir), planner outer join'i iç join'e çevirmiş demektir. Çoğu zaman sebep `WHERE`'deki sağ tablo koşuludur; bu bilinçli olabilir, ama outer niyetinle **uyuşup uyuşmadığını kontrol et.** Bu, plan okumanın en kolay ve en yüksek getirili teşhislerinden biridir — SV4 sorusu 4 bunu istiyor.

#### 9.2 Kardinalite zincir boyunca çarpılır

[M01](M01_iliskisel_model.md)'de `|R × S| = |R| · |S|` idi. JOIN'de:

```
|R ⋈ S| ≈ |R| · |S| / max(farklı_değer_sayısı)
```

Yani birleşme sütunundaki **seçicilik** sonucu belirler. Örnek 9'da 10 sipariş × 12 kalem, `siparis_id` üzerinden 12 satır verdi — çünkü her kalem tam bir siparişe ait.

**Formül `test_perf` tezgâhında (1M × 200K) doğrulandı:**

| Join | Formül | Planner tahmini | Gerçek |
|---|---|---|---|
| `m.id = s.musteri_id` | 10⁶·2·10⁵ / 200.000 = **1.000.000** | `rows=1000000` | **1.000.000** |
| `m.sehir_id = s.musteri_id` | 10⁶·2·10⁵ / 200.000 = **1.000.000** | `rows=1056133` | **999.000** |

İlk satırda formül, planner ve gerçek **birebir aynı.** İkinci satırda formül 1.000.000 diyor, gerçek 999.000 — %0,1 sapma; planner ise 1.056.133 ile %5,7 yukarıda. Yani basit formül bu veri dağılımında planner'dan bile isabetli çıktı.

⚠️ Bu bir tesadüf değil ama garanti de değil: formül **düzgün dağılım** varsayar. Çarpık dağılımlarda (birkaç değerin çok sık tekrarlaması) sapar ve planner'ın histogram tabanlı tahmini öne geçer. Kardinalite tahmininin gerçek mekaniği [M11](M11_query_planner_explain.md)'in konusudur.

Zincirde bu her adımda tekrar uygulanır. Dört tablolu bir zincirde ortadaki bir JOIN kötü seçiciyse, sonraki adımlar şişmiş bir kümeyle çalışır. Bu yüzden **JOIN sırası** performansta kritiktir — ama sırayı sen değil planner seçer ([M01](M01_iliskisel_model.md) Örnek 10). Planner'ın doğru seçmesi için istatistiklerin güncel olması gerekir (`ANALYZE`); bu ortamda kurulumda çalıştırıldı.

#### 9.3 Bu modülde ölçmediğimiz

`Hash Join` neden seçildi, `Nested Loop` ne zaman kazanır, `Merge Join` ne işe yarar — bunların hiçbiri burada açıklanmadı. **Kasıtlı:** join mekaniği [M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md)'ün tamamıdır. Şu an yalnızca *hangi düğümün hangi sözdiziminden çıktığını* tanıyoruz.

Ayrıca seed 10 satırlıktır; bu ölçekte JOIN algoritmaları arasındaki fark ölçülemez. Gerçek karşılaştırma [M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md) ve [M17](M17_performans_tuning.md)'de büyük tabloyla yapılacaktır.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### Desen 1 — "Sıfırlı rapor": `LEFT JOIN` + `count(sütun)`

Yönetim raporlarının en yaygın gereksinimi: *hiç aktivitesi olmayan kayıtlar da listede görünsün.*

```sql
SELECT a.id, a.baslik, a.sehir,
       count(s.id) AS siparis_sayisi,            -- count(*) DEĞİL
       count(s.id) FILTER (WHERE s.durum='teslim_edildi') AS teslim_edilen
FROM adresler a
LEFT JOIN siparisler s ON s.adres_id = a.id
GROUP BY a.id, a.baslik, a.sehir
ORDER BY siparis_sayisi DESC, a.id;
```

İki kritik ayrıntı: `LEFT JOIN` (adres 4 görünsün) ve `count(s.id)` (0 göstersin, 1 değil — Tuzak 5). `FILTER` ise koşullu sayımı `WHERE`'e dokunmadan yapar; `WHERE` kullansaydık Tuzak 1'e düşerdik. SV4 tam olarak bu deseni istiyor.

#### Desen 2 — Mutabakat: `FULL JOIN` ile iki yönlü fark

[M02](M02_select_temelleri.md)'de `EXCEPT` ile tek yönlü mutabakat yapmıştık. `FULL JOIN` iki yönü **tek sorguda** verir:

```sql
SELECT coalesce(a.id, -1) AS adres, coalesce(s.id, -1) AS siparis,
       CASE WHEN a.id IS NULL THEN 'sahipsiz sipariş'
            WHEN s.id IS NULL THEN 'kullanılmayan adres'
            ELSE 'eşleşti' END AS durum
FROM adresler a FULL JOIN siparisler s ON s.adres_id = a.id
WHERE a.id IS NULL OR s.id IS NULL;
```

Örnek 6'da bu sorgunun sayısal özetini gördük: 3 sahipsiz + 1 kullanılmayan. Migration doğrulaması ve entegrasyon mutabakatının standart aracıdır.

#### Desen 3 — Köprü tablo üzerinden çok-çoka

`siparisler` ile `urunler` arasında doğrudan ilişki yoktur; `siparis_kalemleri` köprüdür:

```sql
SELECT u.ad, sum(sk.miktar) AS satilan_adet
FROM urunler u
LEFT JOIN siparis_kalemleri sk ON sk.urun_id = u.id
GROUP BY u.id, u.ad
ORDER BY satilan_adet DESC NULLS LAST, u.id;
```

Çok-çoka ilişkilerin tamamı bu şekilde iki JOIN'e açılır. `LEFT JOIN` hiç satılmamış ürünleri korur; `NULLS LAST` ([M02](M02_select_temelleri.md)) onları listenin sonuna atar. Aggregate'i **kalem düzeyinde** (`sk.miktar`) aldığımıza dikkat — Örnek 10'daki fan-out tuzağından böyle kaçınılır.

---

### 11. MİNİ PROJE

**Görev:** `egitim` şeması için **müşteri sipariş özeti** raporu yaz.

Her kullanıcı için tek satır:

| Sütun | Kural |
|-------|-------|
| `isim`, `soyisim` | — |
| `siparis_sayisi` | Sipariş vermemişler **0** görmeli |
| `farkli_urun_sayisi` | Kaç farklı ürün almış (`count(DISTINCT ...)`) |
| `toplam_harcama` | **Fan-out'suz** — kalem düzeyinden hesapla |
| `son_siparis_durumu` | En son siparişinin durumu, yoksa `'(sipariş yok)'` |

**Kurallar:**
- **Tüm 10 kullanıcı** listede olmalı (sipariş vermeyen 4 kişi dahil — [M01](M01_iliskisel_model.md) SV3'te bulmuştuk: id 1, 2, 3, 10).
- `toplam_harcama`'yı **iki yolla** hesapla — `sum(siparisler.toplam_tutar)` ve `sum(kalem.miktar*birim_fiyat)` — ve **tuttuklarını doğrula.** Seed verisi tutarlıdır: doğru yazılmış iki yöntem aynı sonucu vermelidir (genel toplam **313.300,00**). Tutmuyorsa fan-out'a düşmüşsündür; bu senin kendi kendini denetleme testin.
- Sıralama: harcamaya göre azalan, tie-breaker zorunlu ([M02](M02_select_temelleri.md)).
- `EXPLAIN (ANALYZE)` al; JOIN düğümlerinin tiplerini listele ve hiçbir `LEFT JOIN`'in `Hash Join`'e dönüşmediğini doğrula.

**Referans değerler** (doğrulanmış): toplam **10 satır**; Mehmet (id=4) **3 sipariş · 4 farklı ürün · 125.300,00** ile başta; id 1, 2, 3, 10 tamamen sıfırlarla.

**İpucu — çift fan-out tuzağı:** İki `LEFT JOIN` zincirlediğinde (`siparisler` *ve* `siparis_kalemleri`) sipariş sayısı da şişer. `count(s.id)` yerine neden `count(DISTINCT s.id)` gerektiğini düşün — Mehmet için 3 mü 4 mü çıkıyor?

**Teslim:** Çalışan SQL + gerçek çıktı + `EXPLAIN` + iki hesaplama yönteminin farkının açıklaması.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M03](../cevaplar/M03_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. Aşağıdaki sorgu "her adres için teslim edilmiş sipariş sayısı" amaçlıyor ama siparişi olmayan adresler kayboluyor. Hatayı bul, düzelt, **`EXPLAIN` ile** düzeltmenin plan üzerinde de gerçekleştiğini göster:
   ```sql
   SELECT a.id, count(*) FROM adresler a
   LEFT JOIN siparisler s ON s.adres_id=a.id
   WHERE s.durum='teslim_edildi' GROUP BY a.id;
   ```
   *(İpucu: bu sorguda **iki** ayrı hata var — Tuzak 1 ve Tuzak 5.)*

2. `siparisler` 10 satır, `siparis_kalemleri` 12 satır. `JOIN` sonucu neden tam 12 satır? Hangi durumda 12'den az, hangi durumda çok olurdu?

3. Bir meslektaşın `sum(s.toplam_tutar)` ile ciro hesaplıyor ve sonuç gerçek cironun 2 katı çıkıyor. Teşhisi koy ve **iki farklı** düzeltme öner. Hangisini neden tercih edersin?

4. `EXPLAIN` çıktısında `Hash Right Join` görüyorsun ama sorguda `RIGHT JOIN` yazmadın. Bu bir hata mı? Cevabını Örnek 14'e dayandır.

5. `NATURAL JOIN` kullanan bir sorgu bugün doğru çalışıyor. Yarın tablolardan birine `guncelleme TIMESTAMPTZ` sütunu ekleniyor ve diğerinde de aynı adlı bir sütun var. Sorguya hiç dokunulmadı — sonuç değişir mi? Bunu `test_m03` şemasında **kurgula ve kanıtla.**

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Beş JOIN türünü ve hangi tarafı koruduğunu sayarım | ☐ Evet ☐ Hayır | |
| JOIN merdivenindeki (7/8/10/11) her sayıyı türetirim | ☐ Evet ☐ Hayır | |
| `ON` ile `WHERE` farkını mekanizmasıyla açıklarım | ☐ Evet ☐ Hayır | |
| `LEFT JOIN`'in `INNER`'a dönüşmesini **planda** gösteririm | ☐ Evet ☐ Hayır | |
| Anti-join desenini kurar, `NOT EXISTS` ile karşılaştırırım | ☐ Evet ☐ Hayır | |
| Fan-out'u tespit eder, şişen toplamı düzeltirim | ☐ Evet ☐ Hayır | |
| `count(*)` yerine `count(sütun)` gerektiğini bilirim | ☐ Evet ☐ Hayır | |
| Self-join yazar, sınırını (tek seviye) açıklarım | ☐ Evet ☐ Hayır | |
| `NATURAL JOIN`'in neden yasak olduğunu kanıtla savunurum | ☐ Evet ☐ Hayır | |
| JOIN'de tip uyumu farkını iki motorda gösteririm | ☐ Evet ☐ Hayır | |
| SV4'ü tamamladım; hiçbir `LEFT JOIN` `INNER`'a dönüşmedi | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M03 — ÇOKLU TABLO: JOIN TÜRLERİ VE SÖZDİZİMİ
──────────────────────────────────────────────────────────
Temel Kavram     : JOIN sütun eklemez, SATIR ÇOĞALTIR.
                   INNER ⊂ LEFT/RIGHT ⊂ FULL — her tür
                   korumak istediği tarafın eşleşmeyenlerini ekler.
Merdiven (seed)  : INNER 7 · LEFT 8 · RIGHT 10 · FULL 11 · CROSS 40
Anahtar Sözdizimi:
  FROM a JOIN b ON a.id = b.a_id          -- INNER
  FROM a LEFT JOIN b ON a.id = b.a_id     -- a korunur
  FROM a LEFT JOIN b ON ... AND b.x='y'   -- koşul ON'da
  FROM a LEFT JOIN b ON ... WHERE b.id IS NULL   -- anti-join
  count(b.id)  -- count(*) DEĞİL: 0 göstersin
  FROM a JOIN b USING (id)                -- NATURAL JOIN kullanma
Altın Kural      : LEFT JOIN yazıp sağ tablonun sütununa
                   WHERE koyuyorsan, JOIN'in INNER'a döndü.
                   EXPLAIN'de Hash Right Join → Hash Join.
Tuzak            : ON/WHERE karışması · fan-out sonrası sum() ·
                   LEFT JOIN + count(*) · NATURAL JOIN ·
                   virgül sözdizimi · zincirde INNER'a düşmek
Motor Farkı      : RIGHT/FULL JOIN → SQLite 3.39+ destekliyor,
                   bu sürümde PG ile TAM PARİTE (7/8/10/11/40)
                   JOIN'de tip uyumu → PG hata verir,
                   SQLite TEXT='1' ile INTEGER=1'i sessizce eşler
──────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- **PostgreSQL 17 — Table Expressions / Joined Tables:** https://www.postgresql.org/docs/17/queries-table-expressions.html
- **PostgreSQL 17 — `FROM` Clause (JOIN sözdizimi):** https://www.postgresql.org/docs/17/sql-select.html#SQL-FROM
- **PostgreSQL 17 — Explicit JOIN Clauses and Planner:** https://www.postgresql.org/docs/17/explicit-joins.html
- **PostgreSQL 17 — Row Estimation Examples (JOIN kardinalitesi):** https://www.postgresql.org/docs/17/row-estimation-examples.html
- **SQLite — `SELECT` / join sözdizimi:** https://www.sqlite.org/lang_select.html#the_from_clause
- **SQLite — Release 3.39.0 (RIGHT/FULL OUTER JOIN desteği):** https://www.sqlite.org/releaselog/3_39_0.html
- **SQLite — Query Planner:** https://www.sqlite.org/optoverview.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Bu modülde JOIN'in **ne yaptığını** öğrendik: hangi satırları koruduğunu, kaç satır ürettiğini, `ON` ile `WHERE`'in neden farklı olduğunu.

Ama plan çıktılarında sürekli cevaplanmamış bir soru geçti: `Hash Join`, `Hash Right Join`, `Nested Loop`, `Materialize` — bunlar ne? Planner neden birini seçip diğerini seçmedi? Örnek 14'te `Hash Cond` gördük ama hash tablosunun *nasıl* kurulduğunu hiç konuşmadık.

**[M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md) — JOIN Mekaniği: Hash/Nested Loop/Merge Join İçten Dışa** bu boşluğu doldurur. Üç algoritmanın her birini mekanik olarak kurar, hangisinin ne zaman kazandığını gösterir ve planner'ın seçim kriterini (cost model) açar. Bu modüldeki her `EXPLAIN` çıktısı orada yeniden okunabilir hale gelecek.

Ayrıca burada iki tohum attık, ikisi de yakında yeşerecek: **fan-out** (Örnek 10) [M05](M05_aggregate_group_by.md)'te `GROUP BY` ile birlikte asıl tehlikeli halini alacak; **self-join'in tek seviye sınırı** (Örnek 12) [M07](M07_cte.md)'de recursive CTE ile aşılacak.

[M04a](M04a_join_mekanigi.md)/[M04b](M04b_planner_secimi.md)'e geçmeden SV4'ü tamamla — bu modül keystone'dur ve sonraki üç modül doğrudan buraya yaslanır.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M02 — SELECT Temelleri](M02_select_temelleri.md)

### ➡️ Sıradaki Modüller
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)

### 🗂️ Aynı Faz: Faz-2 Çekirdek
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](M04b_planner_secimi.md)
- [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](M05_aggregate_group_by.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](M06b_set_lateral.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)
- [M08 — Şema Tasarımı + Normalizasyon](M08_normalizasyon.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](M10b_ozel_index_tipleri.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](M11_query_planner_explain.md)
- [M12 — Window Functions](M12_window_functions.md)

### 💡 Temel Kavramlar
- `INNER JOIN`
- `LEFT JOIN`
- `RIGHT JOIN`
- `FULL JOIN`
- `CROSS JOIN`
- `ON` (birleştirme koşulu)

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
