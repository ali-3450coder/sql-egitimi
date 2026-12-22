---
id: M18b
title: "Capstone II — Analitik + Tuning + Güvenlik"
subtitle: "6 Kazanç × 4 Bedel Optimizasyon Raporu"
phase: "Faz-3 Proje"
difficulty: uzman
motors: [postgresql]
tags:
  - capstone
  - analitik
  - optimizasyon
  - concurrency
  - rls
  - tuning
  - müfredat-sonu
prereqs: ["[[M18a_capstone_tasarim|M18a]]", "[[M03_join_turleri|M03]]", "[[M05_aggregate_group_by|M05]]", "[[M06b_set_lateral|M06b]]", "[[M07_cte|M07]]", "[[M12_window_functions|M12]]", "[[M09_veri_butunlugu|M09]]", "[[M10a_btree_secim_stratejisi|M10a]]", "[[M10b_ozel_index_tipleri|M10b]]", "[[M11_query_planner_explain|M11]]", "[[M17_performans_tuning|M17]]", "[[M13a_transaction_acid_izolasyon|M13a]]", "[[M13b_mvcc_icten_disa|M13b]]", "[[M14_kilitler_deadlock|M14]]", "[[M15b_trigger_plpgsql|M15b]]", "[[M16a_sql_injection|M16a]]", "[[M16b_yetkilendirme_rls|M16b]]"]
next: ["[[CMP01_window_functions_farklari|CMP-01]]", "[[CMP02_izolasyon_mvcc_farklari|CMP-02]]", "[[CMP03a_plan_dili_fiziksel_yerlesim|CMP-03a]]", "[[CMP03b_indexin_ikinci_yuzu|CMP-03b]]"]
kavramlar: ["analitik-sorgu", "optimizasyon-raporu", "SKIP LOCKED", "writable-CTE", "denormalizasyon-trigger", "RLS-politika", "savunma-derinliği"]
ozet: "ticket detay ~150×, cascade DELETE ~29×, RLS sayım ~16×. 3 index yazmayı ~2.5× yavaşlattı."
type: modül
---

# MODÜL [M18b](M18b_capstone_analitik_tuning.md): CAPSTONE II — ANALİTİK SUITE, TUNING, CONCURRENCY, GÜVENLİK
## Faz: Uzmanlık | Motor: PostgreSQL 17 | Süre: ~7 saat

---

> [!NOTE]
> 📘 **Bu bir çözümlü vaka çalışmasıdır (worked example).** Yazar bir helpdesk sistemini tasarlar, ölçer ve kararlarını anlatır. Adımları izleyip yeniden üret. Kendi bağımsız bitirme projen aynı alanda, yeni gereksinimlerle: **[CAPSTONE — Helpdesk SaaS v2](../CAPSTONE/README.md)** (gereksinimler, kabul testleri, rubrik).

### META
- **Bağımlılık:** [M18a](M18a_capstone_tasarim.md) (şema + veri), ve fiilen tüm müfredat: [M03](M03_join_turleri.md)/[M05](M05_aggregate_group_by.md)/[M06b](M06b_set_lateral.md)/[M07](M07_cte.md)/[M12](M12_window_functions.md) (analitik), [M09](M09_veri_butunlugu.md)/[M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md)/[M11](M11_query_planner_explain.md)/[M17](M17_performans_tuning.md) (tuning), [M13a](M13a_transaction_acid_izolasyon.md)/[M13b](M13b_mvcc_icten_disa.md)/[M14](M14_kilitler_deadlock.md) (concurrency), [M15b](M15b_trigger_plpgsql.md)/[M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) (güvenlik)
- **Sonraki:** Bağımsız bitirme projesi: [CAPSTONE](../CAPSTONE/README.md) · karşılaştırma: [CMP-01](CMP01_window_functions_farklari.md) / [CMP-02](CMP02_izolasyon_mvcc_farklari.md) / [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md) → [CMP-03b](CMP03b_indexin_ikinci_yuzu.md)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m18.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** grain (tanecik) ve fan-out, ordered-set agrega, recursive closure, ölç–teşhis–müdahale–yeniden ölç döngüsü, kısmi ve covering index, kompozit index sırası, index'siz FK maliyeti, yazma cezası, `SKIP LOCKED` kuyruğu, çok kiracılı RLS, injection-safe dinamik arama, denetim trigger'ı, optimizasyon raporu

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** `percentile_cont` sözdizimini, `WINDOW w AS (...)` paylaşımını, `WITH RECURSIVE` iskeletini, `FOR UPDATE SKIP LOCKED`'ı, `CREATE POLICY ... USING/WITH CHECK`'i.
- **Anlar:** Bir analitik sorgunun neden yanlış sayı ürettiğini (grain uyuşmazlığı), bir index'in neden *bu* sorguyu hızlandırıp *şu* sorguyu hızlandırmadığını, RLS'in neden uygulama filtresinden farklı bir garanti olduğunu.
- **Uygular:** 933 bin satırlık gerçek ölçekli bir şemada analitik suite yazar; [M17](M17_performans_tuning.md) döngüsünü uygulayarak her yavaş sorguyu ölçer, teşhis eder, müdahale eder ve yeniden ölçer.
- **Analiz eder:** `EXPLAIN (ANALYZE, BUFFERS)` çıktısından darboğazın *index'lenebilir olup olmadığını* ayırt eder; `Trigger for constraint` satırını okur; plan ağacında görünmeyen maliyeti bulur.
- **Değerlendirir:** Bir index'in okuma kazancı ile yazma cezasını aynı terazide tartar; iki aday index arasında sorgu şekline göre karar verir; "index ekle" ile "sorguyu yeniden yaz" arasında seçim yapar.
- **Yeni durumda üretir:** Çok kiracılı bir sistemde erişim kontrolünü veritabanı katmanına indirir, denetim günlüğü kurar ve bulgularını ölçüm bantlarıyla belgelenmiş bir **optimizasyon raporu** hâline getirir.

---

### 2. NEDEN BU MODÜL VAR?

[M18a](M18a_capstone_tasarim.md) bir veritabanı **kurdu**: 10 tablo, BCNF, bileşik FK'lerle kiracı bütünlüğü, 933.378 satır gerçekçi veri. Ve kasıtlı olarak **tek bir ikincil index bile koymadı**.

Bu modül o veritabanının **kullanıldığı gün** başlıyor. Ürün ekibi bir pano istiyor: kiracı başına ticket metrikleri, SLA percentile'ları, kategori kırılımı. Destek ekibi ticket detay sayfasının "bazen takıldığını" söylüyor. Aynı hafta iki ajan aynı ticket'ı üstlenip birbirinin işini eziyor. Ve güvenlik denetimi tek bir soru soruyor: *"Uygulama kodunda `WHERE kiraci_id = ?` yazmayı unutan bir geliştirici başka bir şirketin ticket'larını görebilir mi?"*

Bu dört sorunun ortak yanı şu: hiçbiri yeni bir SQL sözdizimi gerektirmiyor. Hepsi, önceki 24 modülün araçlarını **doğru sırayla ve doğru gerekçeyle** kullanmayı gerektiriyor. [M18b](M18b_capstone_analitik_tuning.md)'nin öğrettiği şey sözdizimi değil, **yargı**.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

Capstone'un ikinci yarısı üç ayrı disiplini tek bir karar zincirinde birleştirir. Üçünün de ortak kökü aynı sorudur: **bu ifadenin gerçekte ne kadar işi var?**

**(a) Analitikte kök soru: satırın tanecik boyutu (grain) nedir?**
Bir agrega sorgusu yanlış sayı üretiyorsa sebep neredeyse hiçbir zaman agrega fonksiyonu değildir; `FROM`/`JOIN` aşamasında üretilen ara kümenin tanecik boyutudur. `ticket`'a hem `atama` hem `yorum` bağlarsan artık satırın anlamı "bir ticket" değil, "bir (ticket × yorum × atama) kombinasyonu"dur. `count(*)` doğru çalışır — yanlış olan senin ona ne saydırdığındır.

**(b) Tuning'de kök soru: darboğaz index'lenebilir mi?**
[M17](M17_performans_tuning.md)'nin döngüsü (ölç → darboğaz → tek değişiklik → yeniden ölç) burada bir adım daha kazanır. Bir `Seq Scan` gördüğünde üç olasılık vardır ve **üçünün müdahalesi farklıdır**:
1. Filtre seçici ama index yok → **index ekle**.
2. Filtre seçici değil (satırların çoğu gerekiyor) → **index yanlış müdahale**; iş azaltılamaz.
3. İşin kendisi gereksiz → **sorguyu yeniden yaz**. En büyük kazanç burada saklıdır ve `EXPLAIN` onu asla söylemez, çünkü `EXPLAIN` sana yazdığın sorgunun planını verir, yazman gereken sorgunun değil.

**(c) Güvenlikte kök soru: kural nerede yaşıyor?**
Uygulamada yaşayan bir kural **unutulabilir**. Veritabanında yaşayan bir kural unutulamaz. [M18a](M18a_capstone_tasarim.md) bunu yazma tarafında yaptı: kiracı bütünlüğü artık bir kod disiplini değil, bir bileşik FK. [M18b](M18b_capstone_analitik_tuning.md) aynı şeyi okuma tarafında yapar: kiracı izolasyonu bir `WHERE` alışkanlığı değil, bir `POLICY`.

**Anahtar sezgi:** Analitikte önce taneciği, tuning'de önce gereksiz işi, güvenlikte önce kuralın yerini sor — üçünde de ikinci soru ancak birincisi cevaplanınca anlamlıdır.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
`percentile_cont`/`percentile_disc` (ordered-set aggregate, SQL:2003), `WITH RECURSIVE` (SQL:1999), window fonksiyonları ve `WINDOW` cümlesi (SQL:2003), `FILTER` cümlesi (SQL:2003) standarttır. `FOR UPDATE` standarttır; `SKIP LOCKED` standart **değildir** (PG ve MySQL 8.0+ eklentisidir). Satır düzeyi güvenlik (RLS) standart SQL'de **yoktur**.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
Bu modülün ölçümlerinin tamamı PostgreSQL 17 üzerindedir. PG'ye özgü ve modülün belkemiğini oluşturan yetenekler:
- **Kısmi index** (`WHERE` cümleli) ve **covering index** (`INCLUDE`) → yalnız ilgilenilen alt kümeyi indeksleme.
- **`Trigger for constraint`** satırı — FK doğrulamasının maliyetini `EXPLAIN ANALYZE` çıktısında ayrı gösterir (plan ağacında görünmez).
- **RLS** (`ENABLE`/`FORCE ROW LEVEL SECURITY`, `POLICY ... USING/WITH CHECK`) — tabloda zorlanır, uygulama atlayamaz.
- **`SKIP LOCKED`** — kilitli satırı beklemek yerine atlar; kuyruk deseninin temeli.

#### 4.3 SQLite Davranışı [SQLite]
Capstone **tek motorlu bir referans uygulamadır** (bu karar [M18a](M18a_capstone_tasarim.md)'da alındı ve ilan edildi). Bu modülde SQLite üzerinde yeni bir ölçüm yapılmamıştır ve SQLite hakkında **yeni bir iddia ileri sürülmemiştir**. Önceki modüllerde ölçülmüş ve buraya doğrudan uygulanan sınırlar:
- `FOR UPDATE` yok (Parse error), tek yazıcı olduğu için deadlock oluşamaz — **[M14](M14_kilitler_deadlock.md)**'te ölçüldü.
- `GRANT`/RLS katmanı hiç yok — **[M16b](M16b_yetkilendirme_rls.md)**'de ölçüldü.
- Tek index tipi B-tree; kısmi index vardır, `INCLUDE` yoktur — **[M10b](M10b_ozel_index_tipleri.md)**'de ölçüldü.

#### 4.4 MySQL Davranışı [MySQL]
Aynı gerekçeyle bu modülde MySQL ölçümü yapılmamıştır. Uygulanan, önceden ölçülmüş sınırlar:
- RLS yok (ERROR 1064) — **[M16b](M16b_yetkilendirme_rls.md)**.
- `SKIP LOCKED` MySQL 8.0+'da **vardır**; ancak InnoDB REPEATABLE READ'de gap lock aldığı için aynı kuyruk kodu farklı davranır — **[M14](M14_kilitler_deadlock.md)**'te ölçüldü.
- Kısmi index ve `INCLUDE` yok; FK child sütununa index **otomatik yaratılır** (PG yaratmaz) — **[M09](M09_veri_butunlugu.md)**/**[M10a](M10a_btree_secim_stratejisi.md)**.

Derin karşılaştırmalar **[CMP-01](CMP01_window_functions_farklari.md)/02/03**'ün konusudur.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

Tüm ölçümler `test_m18` şeması üzerinde, `SET jit=off` ile, süre iddiaları **üçer koşum bant** olarak alınmıştır. Tezgâh: [M18a](M18a_capstone_tasarim.md)'yı sırayla koşturduysan şema hazırdır; değilse `psql -d sql_egitim -f seed/tezgah/m18.sql` aynı bitmiş hâli kurar (kiracı 1'in açık işlerinden `kuyruk` tablosu dahil), sonra `SET search_path = test_m18, public;`. Rastgele üretim nedeniyle sayılar buradakilerden birkaç birim farklı çıkabilir; plan şekilleri ve oranlar aynı kalır.

Tezgahın devralınan hâli:

```
ticket 150.000 · yorum 247.506 · durum_gecmisi 235.616 · atama 150.000
ticket_etiket 150.000 · kullanici 200 · etiket 40 · proje 12 · kiraci 4
kiracı dağılımı (ticket): 1→60000  2→45000  3→30000  4→15000
İKİNCİL INDEX: YOK (yalnız 16 kısıt-kaynaklı index)
```

---

#### BÖLÜM A — ANALİTİK SUITE

```sql
-- [Örnek 1]: Kiracı panosu — FILTER ile tek geçişte çoklu metrik
SELECT k.ad AS kiraci, k.plan,
       count(*)                                                    AS ticket,
       count(DISTINCT t.proje_id)                                  AS proje,
       count(*) FILTER (WHERE t.durum = 'acik')                    AS acik,
       count(*) FILTER (WHERE t.durum IN ('cozuldu','kapandi'))    AS kapanan,
       round(100.0 * count(*) FILTER (WHERE t.durum IN ('cozuldu','kapandi')) / count(*), 1) AS kapanma_yuzde
FROM ticket t
JOIN kiraci k ON k.id = t.kiraci_id
GROUP BY k.ad, k.plan
ORDER BY ticket DESC;
```

**Çıktı:**
```
  kiraci  |    plan    | ticket | proje | acik | kapanan | kapanma_yuzde 
----------+------------+--------+-------+------+---------+---------------
 Acme     | enterprise |  60000 |     3 | 8736 |   34202 |          57.0
 Globex   | pro        |  45000 |     3 | 6409 |   25675 |          57.1
 Initech  | pro        |  30000 |     3 | 4274 |   17176 |          57.3
 Umbrella | free       |  15000 |     3 | 2065 |    8563 |          57.1
(4 rows)
```

**Yorum:** `FILTER`, aynı taramada birbirinden bağımsız alt kümeleri saymanın doğru yoludur ([M05](M05_aggregate_group_by.md)). Alternatifi — her metrik için ayrı alt sorgu — tabloyu dört kez tarardı. Kapanma yüzdesi dört kiracıda da %57 civarında: bu bir tesadüf değil, [M18a](M18a_capstone_tasarim.md)'nın veri üretiminin kiracıdan bağımsız olduğunun ilk işareti. Bu ipucunu Örnek 4'te takip edeceğiz.

---

```sql
-- [Örnek 2]: Fan-out tuzağı — iki çocuk tabloyu aynı JOIN'e koymak
SELECT p.ad AS proje, count(*) AS ticket_sanilan, count(DISTINCT t.id) AS ticket_gercek,
       count(y.id) AS yorum_sanilan, count(DISTINCT y.id) AS yorum_gercek
FROM ticket t
JOIN proje p ON p.kiraci_id = t.kiraci_id AND p.id = t.proje_id
LEFT JOIN atama a ON a.ticket_id = t.id
LEFT JOIN yorum y ON y.ticket_id = t.id
WHERE t.kiraci_id = 4
GROUP BY p.ad ORDER BY p.ad;
```

**Çıktı:**
```
  proje  | ticket_sanilan | ticket_gercek | yorum_sanilan | yorum_gercek 
---------+----------------+---------------+---------------+--------------
 Proje 1 |           8709 |          4980 |          8232 |         8232
 Proje 2 |           8647 |          4976 |          8200 |         8200
 Proje 3 |           8771 |          5044 |          8324 |         8324
(3 rows)
```

**Yorum:** `ticket_sanilan` gerçeğin ~1.75 katı. Şişmenin kaynağı ölçülerek belirlendi: `atama` tam 1:1 (150.000 satır / 150.000 farklı ticket), `yorum` ise ticket başına 0–3 satır. Yani çarpan tamamen `yorum`'dan geliyor. `count(DISTINCT)` yamayla doğru sayıyı verir ama bu bir çözüm değil, bir semptom bastırmadır: metrik sayısı arttıkça `DISTINCT`'ler çoğalır ve ilk unutulanda sessizce yanlış rapor üretilir.

Doğrusu, her tabloyu **kendi taneciğinde** toplayıp sonra birleştirmektir:

```sql
-- [Örnek 2b]: Doğru grain — 5 tablo, her biri kendi taneciğinde
WITH t_metrik AS (
  SELECT t.kiraci_id, t.proje_id, count(*) AS ticket,
         count(*) FILTER (WHERE t.durum = 'acik') AS acik
  FROM ticket t GROUP BY 1,2
), y_metrik AS (
  SELECT t.kiraci_id, t.proje_id, count(*) AS yorum
  FROM yorum y JOIN ticket t ON t.id = y.ticket_id GROUP BY 1,2
), a_metrik AS (
  SELECT t.kiraci_id, t.proje_id, count(DISTINCT a.ajan_id) AS ajan
  FROM atama a JOIN ticket t ON t.id = a.ticket_id WHERE a.aktif GROUP BY 1,2
)
SELECT k.ad AS kiraci, p.ad AS proje, m.ticket, m.acik, y.yorum, a.ajan
FROM t_metrik m
JOIN kiraci k ON k.id = m.kiraci_id
JOIN proje p ON p.kiraci_id = m.kiraci_id AND p.id = m.proje_id
LEFT JOIN y_metrik y ON (y.kiraci_id, y.proje_id) = (m.kiraci_id, m.proje_id)
LEFT JOIN a_metrik a ON (a.kiraci_id, a.proje_id) = (m.kiraci_id, m.proje_id)
ORDER BY k.ad, p.ad;
```

**Çıktı:**
```
  kiraci  |  proje  | ticket | acik | yorum | ajan 
----------+---------+--------+------+-------+------
 Acme     | Proje 1 |  20057 | 2925 | 33104 |   14
 Acme     | Proje 2 |  19899 | 2897 | 32892 |   14
 Acme     | Proje 3 |  20044 | 2914 | 32970 |   14
 Globex   | Proje 1 |  15090 | 2137 | 24884 |   14
 Globex   | Proje 2 |  14922 | 2083 | 24630 |   14
 Globex   | Proje 3 |  14988 | 2189 | 24639 |   14
 Initech  | Proje 1 |   9946 | 1420 | 16612 |   14
 Initech  | Proje 2 |  10066 | 1464 | 16579 |   14
 Initech  | Proje 3 |   9988 | 1390 | 16440 |   14
 Umbrella | Proje 1 |   4980 |  689 |  8232 |   14
 Umbrella | Proje 2 |   4976 |  704 |  8200 |   14
 Umbrella | Proje 3 |   5044 |  672 |  8324 |   14
(12 rows)
```

**Yorum:** Sonuç kendini doğruluyor — Umbrella/Proje 1 satırı `4980` ticket ve `8232` yorum diyor; Örnek 2'nin `_gercek` sütunları birebir aynı sayıları vermişti. İki farklı yoldan aynı sayıya varmak, bir analitik sorgunun en ucuz doğrulama biçimidir ([M08](M08_normalizasyon.md)'in `EXCEPT` disiplininin gündelik hâli). `count(DISTINCT a.ajan_id)` burada meşrudur: `a_metrik` içinde tanecik zaten (kiracı, proje) düzeyine indirilmiştir, `DISTINCT` bir yamayı değil gerçek bir iş kuralını ("kaç farklı ajan") ifade eder.

---

```sql
-- [Örnek 3]: SLA percentile — ordered-set agrega
SELECT k.ad AS kiraci, t.oncelik, count(*) AS cozulen,
       round((percentile_cont(0.50) WITHIN GROUP (ORDER BY extract(epoch FROM g.an - t.acilis)/3600))::numeric,1) AS p50_saat,
       round((percentile_cont(0.90) WITHIN GROUP (ORDER BY extract(epoch FROM g.an - t.acilis)/3600))::numeric,1) AS p90_saat,
       round((percentile_cont(0.95) WITHIN GROUP (ORDER BY extract(epoch FROM g.an - t.acilis)/3600))::numeric,1) AS p95_saat
FROM ticket t
JOIN durum_gecmisi g ON g.ticket_id = t.id AND g.yeni = 'cozuldu'
JOIN kiraci k ON k.id = t.kiraci_id
GROUP BY 1,2 ORDER BY 1, 2;
```

**Çıktı:**
```
  kiraci  | oncelik | cozulen | p50_saat | p90_saat | p95_saat 
----------+---------+---------+----------+----------+----------
 Acme     | dusuk   |    3389 |    242.8 |    439.7 |    460.8
 Acme     | kritik  |    3372 |    244.8 |    435.2 |    458.7
 Acme     | orta    |    6821 |    235.8 |    431.1 |    457.6
 Acme     | yuksek  |    3403 |    235.3 |    432.8 |    456.7
 Globex   | dusuk   |    2587 |    244.1 |    433.3 |    457.7
 Globex   | kritik  |    2618 |    243.7 |    432.1 |    458.3
 Globex   | orta    |    5153 |    245.6 |    435.2 |    456.6
 Globex   | yuksek  |    2596 |    249.7 |    431.9 |    455.4
 Initech  | dusuk   |    1715 |    243.1 |    441.7 |    459.2
 Initech  | kritik  |    1723 |    239.3 |    435.2 |    459.3
 Initech  | orta    |    3514 |    240.1 |    435.1 |    457.5
 Initech  | yuksek  |    1725 |    240.6 |    436.3 |    459.1
 Umbrella | dusuk   |     866 |    240.8 |    443.8 |    458.6
 Umbrella | kritik  |     819 |    234.1 |    437.4 |    461.4
 Umbrella | orta    |    1742 |    243.2 |    426.2 |    457.1
 Umbrella | yuksek  |     848 |    242.4 |    433.6 |    457.8
(16 rows)
```

**Yorum:** `percentile_cont` bir **ordered-set aggregate**'tir: `WITHIN GROUP (ORDER BY ...)` agreganın kendi iç sıralamasını belirler, sorgunun `ORDER BY`'ı ile ilgisi yoktur. `avg` yerine percentile kullanmanın sebebi, SLA'nın ortalamayla değil kuyrukla ilgili olmasıdır — "müşterilerin %90'ı ne kadar bekledi" sorusunun cevabı p90'dır, ortalama değil.

Ama asıl bulgu tabloda: **p50 on altı satırın hepsinde ~235–250 saat.** `kritik` ticket'lar `dusuk` ticket'lar kadar yavaş çözülüyor. Bu bir sorgu hatası değil; sorgu doğru çalışıyor ve gerçeği söylüyor. Takibi Örnek 4'te.

---

```sql
-- [Örnek 4]: SLA ihlal oranı — eşik başına hedef
WITH cozum AS (
  SELECT t.id, t.kiraci_id, t.oncelik,
         extract(epoch FROM g.an - t.acilis)/3600 AS saat
  FROM ticket t
  JOIN durum_gecmisi g ON g.ticket_id = t.id AND g.yeni = 'cozuldu'
), hedefli AS (
  SELECT c.*, CASE c.oncelik WHEN 'kritik' THEN 24 WHEN 'yuksek' THEN 72
                             WHEN 'orta'   THEN 168 ELSE 336 END AS sla_saat
  FROM cozum c
)
SELECT h.oncelik, h.sla_saat, count(*) AS cozulen,
       round(avg(h.saat)::numeric,1) AS ort_saat,
       count(*) FILTER (WHERE h.saat > h.sla_saat) AS ihlal,
       round(100.0 * count(*) FILTER (WHERE h.saat > h.sla_saat) / count(*), 1) AS ihlal_yuzde
FROM hedefli h
GROUP BY 1,2 ORDER BY h.sla_saat;
```

**Çıktı:**
```
 oncelik | sla_saat | cozulen | ort_saat | ihlal | ihlal_yuzde 
---------+----------+---------+----------+-------+-------------
 kritik  |       24 |    8532 |    242.0 |  8102 |        95.0
 yuksek  |       72 |    8572 |    241.2 |  7319 |        85.4
 orta    |      168 |   17230 |    240.4 | 11208 |        65.0
 dusuk   |      336 |    8557 |    243.4 |  2677 |        31.3
(4 rows)
```

**Yorum — bu modülün ilk gerçek bulgusu:** İhlal oranı %95'ten %31'e düşüyor ve bu düşüş çekici görünüyor. Ama `ort_saat` sütununa bak: **242.0 / 241.2 / 240.4 / 243.4**. Dört önceliğin fiili çözülme süresi aynı. İhlal oranındaki fark tamamen **eşikten** geliyor, davranıştan değil. Yani bu sistemde `oncelik` alanı raporu etkiliyor ama süreci etkilemiyor — dekoratif bir alan.

Bu, bir üretim sisteminde raporun **bir numaralı bulgusu** olurdu ("önceliklendirme uygulanmıyor"). Burada ise sebebini kesin biliyoruz: [M18a](M18a_capstone_tasarim.md)'nın veri üreticisi çözülme süresini önceliğe **korele etmedi**. [M10b](M10b_ozel_index_tipleri.md)'nin kuralı burada birebir geçerli: *bir ölçüm düz çıkıyorsa iki olasılık vardır — gerçek düzdür, ya da test verisi mekanizmayı sınamamaktadır.* İkisini ayırmadan rapor yazılmaz. Bu modülde ayırabiliyoruz, çünkü veriyi kimin nasıl ürettiğini biliyoruz; ayıramasaydık raporun doğru cümlesi "önceliklendirmenin etkisi bu veriyle ölçülemedi" olurdu.

---

```sql
-- [Örnek 5]: Aylık hacim trendi — pencere paylaşımı (M12)
WITH aylik AS (
  SELECT date_trunc('month', t.acilis)::date AS ay, count(*) AS acilan
  FROM ticket t WHERE t.kiraci_id = 1 GROUP BY 1
)
SELECT ay, acilan,
       sum(acilan)  OVER w                                   AS kumulatif,
       lag(acilan)  OVER w                                   AS onceki_ay,
       acilan - lag(acilan) OVER w                           AS fark,
       round(avg(acilan) OVER (ORDER BY ay ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 1) AS hareketli_ort3
FROM aylik
WINDOW w AS (ORDER BY ay)
ORDER BY ay
LIMIT 8;
```

**Çıktı:**
```
     ay     | acilan | kumulatif | onceki_ay | fark | hareketli_ort3 
------------+--------+-----------+-----------+------+----------------
 2024-01-01 |   2547 |      2547 |           |      |         2547.0
 2024-02-01 |   2312 |      4859 |      2547 | -235 |         2429.5
 2024-03-01 |   2589 |      7448 |      2312 |  277 |         2482.7
 2024-04-01 |   2468 |      9916 |      2589 | -121 |         2456.3
 2024-05-01 |   2492 |     12408 |      2468 |   24 |         2516.3
 2024-06-01 |   2485 |     14893 |      2492 |   -7 |         2481.7
 2024-07-01 |   2620 |     17513 |      2485 |  135 |         2532.3
 2024-08-01 |   2486 |     19999 |      2620 | -134 |         2530.3
(8 rows)
```

**Yorum:** Üç fonksiyon (`sum`, iki `lag`) `WINDOW w` ile tek pencereyi paylaşıyor — [M12](M12_window_functions.md)'nin ölçtüğü kural: aynı sıralamayı paylaşan fonksiyonlar tek `WindowAgg` düğümünde hesaplanır. `hareketli_ort3` kasıtlı olarak ayrı pencerede, çünkü **frame'i farklı**: varsayılan frame `RANGE UNBOUNDED PRECEDING AND CURRENT ROW`'dur ve kümülatif toplam için doğrudur; hareketli ortalama için `ROWS BETWEEN 2 PRECEDING AND CURRENT ROW` açıkça yazılmak zorundadır. [M12](M12_window_functions.md)'nin en pahalı tuzağı tam burada: frame'i yazmayı unutan bir hareketli ortalama, sessizce kümülatif ortalama üretir.

---

```sql
-- [Örnek 6]: Etiket ağacı — recursive CTE ile yol ve derinlik (M07 · M18a'nın self-ref tasarımı)
WITH RECURSIVE agac AS (
  SELECT id, ad, ust_etiket_id, 1 AS derinlik, ad::text AS yol
  FROM etiket WHERE kiraci_id = 1 AND ust_etiket_id IS NULL
  UNION ALL
  SELECT e.id, e.ad, e.ust_etiket_id, a.derinlik + 1, a.yol || ' > ' || e.ad
  FROM etiket e JOIN agac a ON e.ust_etiket_id = a.id
)
SELECT repeat('  ', derinlik - 1) || ad AS agac, derinlik, yol FROM agac ORDER BY yol;
```

**Çıktı:**
```
    agac     | derinlik |            yol             
-------------+----------+----------------------------
 Kategori    |        1 | Kategori
   Hata      |        2 | Kategori > Hata
     Hata-1  |        3 | Kategori > Hata > Hata-1
     Hata-2  |        3 | Kategori > Hata > Hata-2
   Istek     |        2 | Kategori > Istek
     Istek-1 |        3 | Kategori > Istek > Istek-1
     Istek-2 |        3 | Kategori > Istek > Istek-2
   Soru      |        2 | Kategori > Soru
     Soru-1  |        3 | Kategori > Soru > Soru-1
     Soru-2  |        3 | Kategori > Soru > Soru-2
(10 rows)
```

**Yorum:** `ORDER BY yol` ağacı doğru sırada düzleştirir — recursive CTE'nin çıktısı sırasızdır, ağaç görünümü sıralamadan gelir. Burada `UNION ALL` güvenlidir çünkü [M18a](M18a_capstone_tasarim.md) `etiket`'i **ağaç** olarak tasarladı (çevrim yok). Çevrimli bir grafta aynı sorgu sonsuza kadar dönerdi; [M07](M07_cte.md)'nin kuralı: PG'de `CYCLE` cümlesi ya da elle `path` dizisi, SQLite'ta hiçbir koruma yok.

---

```sql
-- [Örnek 7]: Kategori rollup — soy (ancestor-descendant) closure'ı
WITH RECURSIVE soy AS (
  SELECT id AS kok_id, id AS torun_id FROM etiket WHERE kiraci_id = 1
  UNION ALL
  SELECT s.kok_id, e.id FROM soy s JOIN etiket e ON e.ust_etiket_id = s.torun_id
)
SELECT k.ad AS etiket,
       count(te.ticket_id) FILTER (WHERE s.kok_id = s.torun_id) AS dogrudan,
       count(te.ticket_id)                                      AS alt_dahil
FROM soy s
JOIN etiket k ON k.id = s.kok_id
LEFT JOIN ticket_etiket te ON te.etiket_id = s.torun_id
GROUP BY k.id, k.ad ORDER BY alt_dahil DESC;
```

**Çıktı:**
```
  etiket  | dogrudan | alt_dahil 
----------+----------+-----------
 Kategori |        0 |     60000
 Istek    |        0 |     20089
 Hata     |        0 |     19996
 Soru     |        0 |     19915
 Istek-1  |    10088 |     10088
 Soru-1   |    10075 |     10075
 Hata-1   |    10036 |     10036
 Istek-2  |    10001 |     10001
 Hata-2   |     9960 |      9960
 Soru-2   |     9840 |      9840
(10 rows)
```

**Yorum:** Recursive CTE burada bir ağaç *yürüyüşü* için değil, bir **closure** (her düğüm → tüm torunları) üretmek için kullanılıyor; `kok_id = torun_id` satırı düğümün kendisidir, bu yüzden yaprakta `dogrudan = alt_dahil`. `Kategori`'nin `alt_dahil` değeri **60000** — Örnek 1'deki Acme'nin toplam ticket sayısıyla birebir. İkinci kez bağımsız yoldan doğrulama.

Ara düğümlerin `dogrudan` değeri 0: bu şemada ticket'lar yalnız yapraklara etiketleniyor. Rollup olmadan `Hata` kategorisi raporda **sıfır** görünürdü — hiyerarşik veride rollup bir süsleme değil, doğru sayının kendisidir.

> **Tuzak (bu örnekte yaşandı):** İlk yazımda `count(*) FILTER (WHERE s.kok_id = s.torun_id)` kullandım ve `Kategori` için `dogrudan = 1` çıktı. Sebep: `LEFT JOIN` eşleşme bulamayınca bir NULL satır üretir ve `count(*)` onu da sayar. Doğrusu `count(te.ticket_id)` — `count(sütun)` NULL'ları saymaz. `LEFT JOIN` + `count(*)` kombinasyonu sessizce "0 yerine 1" üretir.

---

#### BÖLÜM B — TUNING TURU ([M17](M17_performans_tuning.md) döngüsü)

[M18a](M18a_capstone_tasarim.md) bilinçli olarak hiç ikincil index koymadı. Şimdi ölçüp koyacağız — ama **önce ölçüp sonra karar vererek**.

```sql
-- [Örnek 8]: ADIM 1 — ÖLÇ. SLA sorgusunun temel hâli
EXPLAIN (ANALYZE, BUFFERS) SELECT t.oncelik, count(*),
       round((percentile_cont(0.9) WITHIN GROUP (ORDER BY extract(epoch FROM g.an - t.acilis)/3600))::numeric,1)
FROM ticket t JOIN durum_gecmisi g ON g.ticket_id=t.id AND g.yeni='cozuldu'
GROUP BY 1;
```

**EXPLAIN ANALYZE:**
```
 GroupAggregate  (cost=14635.83..15495.12 rows=4 width=45) (actual time=82.106..104.121 rows=4 loops=1)
   Group Key: t.oncelik
   Buffers: shared hit=5179
   ->  Sort  (cost=14635.83..14743.23 rows=42961 width=21) (actual time=77.125..79.238 rows=42891 loops=1)
         Sort Key: t.oncelik
         Sort Method: quicksort  Memory: 3212kB
         Buffers: shared hit=5171
         ->  Hash Join  (cost=5533.21..11329.82 rows=42961 width=21) (actual time=45.121..70.026 rows=42891 loops=1)
               Hash Cond: (t.id = g.ticket_id)
               Buffers: shared hit=5168
               ->  Seq Scan on ticket t  (cost=0.00..4617.00 rows=150000 width=21) (actual time=0.006..12.363 rows=150000 loops=1)
                     Buffers: shared hit=3117
               ->  Hash  (cost=4996.20..4996.20 rows=42961 width=16) (actual time=25.847..25.848 rows=42891 loops=1)
                     Buckets: 65536  Batches: 1  Memory Usage: 2523kB
                     Buffers: shared hit=2051
                     ->  Seq Scan on durum_gecmisi g  (cost=0.00..4996.20 rows=42961 width=16) (actual time=9.170..18.959 rows=42891 loops=1)
                           Filter: (yeni = 'cozuldu'::text)
                           Rows Removed by Filter: 192725
                           Buffers: shared hit=2051
 Planning Time: 0.694 ms
 Execution Time: 104.413 ms
```

**Süre bandı (3 koşum):** `120.836 / 119.207 / 117.388 ms`

**Plan Yorumu:** İki `Seq Scan`, bir `Hash Join`, bir `Sort`, toplam **5179 buffer**. Refleks cevap "join sütunlarına index ekle" olurdu. [M17](M17_performans_tuning.md) döngüsü önce teşhis ister:
- `ticket` üzerindeki tarama: filtre **yok**, 150.000 satırın hepsi gerekiyor. Index buraya **dokunamaz**.
- `durum_gecmisi` üzerindeki tarama: `Rows Removed by Filter: 192725` — 235.616 satırdan yalnız 42.891'i işe yarıyor (%18). Burası index'lenebilir.

Yani index en iyi ihtimalle işin yarısına dokunur. Müdahaleyi seçmeden önce **üçüncü olasılığı** (§3-b) soralım: bu işin tamamı gerekli mi?

---

```sql
-- [Örnek 9]: ADIM 2 — TEŞHİS. Join gerekli mi? Şema zaten değeri taşıyor mu?
SELECT count(*) AS cozuldu_durumlu,
       count(t.cozulme) AS cozulme_dolu,
       count(*) FILTER (WHERE t.cozulme = g.an) AS an_esit,
       count(*) FILTER (WHERE t.cozulme IS DISTINCT FROM g.an) AS an_farkli
FROM ticket t JOIN durum_gecmisi g ON g.ticket_id = t.id AND g.yeni = 'cozuldu';
```

**Çıktı:**
```
 cozuldu_durumlu | cozulme_dolu | an_esit | an_farkli 
-----------------+--------------+---------+-----------
           42891 |        42891 |   42891 |         0
(1 row)
```

`ticket.cozulme`, `durum_gecmisi.an` ile **42891 satırda birebir aynı, 0 fark**. Join gereksiz. Yeniden yazıp eşdeğerliği [M08](M08_normalizasyon.md)'in yöntemiyle — **iki yönlü `EXCEPT`** — kanıtlıyoruz:

```sql
WITH birlesimli AS (
  SELECT t.oncelik, count(*) AS n,
         round((percentile_cont(0.9) WITHIN GROUP (ORDER BY extract(epoch FROM g.an - t.acilis)/3600))::numeric,1) AS p90
  FROM ticket t JOIN durum_gecmisi g ON g.ticket_id=t.id AND g.yeni='cozuldu' GROUP BY 1
), tek_tablo AS (
  SELECT t.oncelik, count(*) AS n,
         round((percentile_cont(0.9) WITHIN GROUP (ORDER BY extract(epoch FROM t.cozulme - t.acilis)/3600))::numeric,1) AS p90
  FROM ticket t WHERE t.durum='cozuldu' GROUP BY 1
)
SELECT (SELECT count(*) FROM (SELECT * FROM birlesimli EXCEPT SELECT * FROM tek_tablo) a) AS join_fazlasi,
       (SELECT count(*) FROM (SELECT * FROM tek_tablo EXCEPT SELECT * FROM birlesimli) b) AS tek_fazlasi;
```

**Çıktı:**
```
 join_fazlasi | tek_fazlasi 
--------------+-------------
            0 |           0
(1 row)
```

**EXPLAIN ANALYZE (yeniden yazılmış sorgu):**
```
 GroupAggregate  (cost=8289.93..9147.30 rows=4 width=45) (actual time=29.598..54.591 rows=4 loops=1)
   Group Key: oncelik
   Buffers: shared hit=3128
   ->  Sort  (cost=8289.93..8397.09 rows=42865 width=21) (actual time=23.931..26.487 rows=42891 loops=1)
         Sort Key: oncelik
         Sort Method: quicksort  Memory: 3212kB
         Buffers: shared hit=3120
         ->  Seq Scan on ticket t  (cost=0.00..4992.00 rows=42865 width=21) (actual time=6.987..16.808 rows=42891 loops=1)
               Filter: (durum = 'cozuldu'::text)
               Rows Removed by Filter: 107109
               Buffers: shared hit=3117
 Planning Time: 0.380 ms
 Execution Time: 54.786 ms
```

**Süre bandı (3 koşum):** `52.411 / 60.172 / 55.525 ms`

**Yorum:** ~117–121 ms → ~52–60 ms, **tek satır index yazmadan**. `Hash Join` ve `durum_gecmisi` taraması tamamen kayboldu; buffer 5179 → 3128. Bu kazancı hiçbir `EXPLAIN` sana söyleyemezdi, çünkü `EXPLAIN` yazdığın sorgunun planını verir — yazman gereken sorgunun değil.

> **Dikkat — bu yeniden yazma bedava değil:** `ticket.cozulme` ile `durum_gecmisi` arasında artık **kontrollü bir fazlalık** var ([M17](M17_performans_tuning.md)'nin denormalizasyon dersi). İki kopyanın tutarlılığı bir yerde zorlanmalı; ölçüm anında 0 fark var ama bunu garanti eden bir mekanizma yok. Örnek 17b'de bu boşluğu bir trigger ile kapatacağız. Fazlalık yaratmak serbesttir; **fazlalığı denetimsiz bırakmak** değildir.

---

```sql
-- [Örnek 10]: ADIM 3 — MÜDAHALE. Kısmi + covering index
CREATE INDEX ticket_cozuldu_idx ON ticket (oncelik) INCLUDE (acilis, cozulme) WHERE durum = 'cozuldu';
ANALYZE ticket;
```

**Çıktı (boyut):**
```
 kismi_index | tablo 
-------------+-------
 1728 kB     | 24 MB
```

**EXPLAIN ANALYZE:**
```
 GroupAggregate  (cost=0.41..2249.01 rows=4 width=46) (actual time=5.366..30.702 rows=4 loops=1)
   Group Key: oncelik
   Buffers: shared hit=223
   ->  Index Only Scan using ticket_cozuldu_idx on ticket t  (cost=0.41..1509.56 rows=42250 width=22) (actual time=0.026..4.827 rows=42891 loops=1)
         Heap Fetches: 0
         Buffers: shared hit=215
 Planning Time: 0.429 ms
 Execution Time: 30.759 ms
```

**Süre bandı:** ilk koşum `53.073 ms` (soğuk index), sonraki beş koşum `33.002 / 30.956 / 31.767 / 35.950 / 30.939 ms`

**Plan Yorumu:** Üç şey aynı anda oldu:
1. **`Seq Scan` → `Index Only Scan`**, `Heap Fetches: 0` — `INCLUDE (acilis, cozulme)` sayesinde heap'e hiç gidilmedi ([M10a](M10a_btree_secim_stratejisi.md)'nın covering index dersi).
2. **`Sort` düğümü yok oldu** — index zaten `oncelik` sırasında.
3. **Buffer 3128 → 223** (~14x).

Ve index yalnız **1728 kB** — tablonun %7'si. Sebep kısmi olması: 150.000 satırın 42.891'ini indeksliyor. Kısmi index'in asıl değeri hız değil, **maliyetin kendisidir**; tam index aynı işi ~3-4 katı yerle yapardı ve `durum` değişen her satırda güncellenirdi.

**Zincirin tamamı:** `117–121 ms` (join'li) → `52–60 ms` (join silindi) → `31–36 ms` (kısmi covering index). Buffer: `5179 → 3128 → 223` (**~23x**). Kazancın büyük kısmı ilk adımdan, yani **hiç yazılmayan index'ten** geldi.

---

```sql
-- [Örnek 11]: Kompozit index sırası — "eşitlik önce" kuralının sınırı
-- Sorgu A (pano: son ticket'lar, zayıf filtre + LIMIT)
EXPLAIN (ANALYZE, BUFFERS) SELECT id, baslik, oncelik, acilis FROM ticket
WHERE kiraci_id=4 AND durum IN ('acik','islemde') ORDER BY acilis DESC LIMIT 20;
```

**Temel hâl (index yok) — süre bandı:** `13.797 / 13.016 / 12.754 ms`
```
 Limit  (cost=5102.66..5104.99 rows=20 width=49) (actual time=12.500..15.314 rows=20 loops=1)
   Buffers: shared hit=3193
   ->  Gather Merge  (cost=5102.66..5524.79 rows=3618 width=49) (actual time=12.499..15.309 rows=20 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Sort  (cost=4102.64..4107.16 rows=1809 width=49) (actual time=8.884..8.887 rows=15 loops=3)
               Sort Key: acilis DESC
               Sort Method: top-N heapsort  Memory: 28kB
               Buffers: shared hit=3193
```

**Aday A — `(kiraci_id, durum, acilis DESC)`** ([M10a](M10a_btree_secim_stratejisi.md)'nın "eşitlikler önce" kuralı):
```
 Limit  (cost=3603.99..3604.04 rows=20 width=48) (actual time=1.683..1.687 rows=20 loops=1)
   Buffers: shared hit=229
   ->  Sort  (cost=3603.99..3615.08 rows=4439 width=48) (actual time=1.682..1.683 rows=20 loops=1)
         Sort Key: acilis DESC
         Sort Method: top-N heapsort  Memory: 28kB
         ->  Bitmap Heap Scan on ticket  (cost=142.35..3485.87 rows=4439 width=48) (actual time=0.339..1.001 rows=4300 loops=1)
               Recheck Cond: ((kiraci_id = 4) AND (durum = ANY ('{acik,islemde}'::text[])))
               Heap Blocks: exact=199
               ->  Bitmap Index Scan on t_a_idx  (cost=0.00..141.24 rows=4439 width=0) (actual time=0.306..0.307 rows=4300 loops=1)
```
**Süre bandı:** `3.101 / 1.622 / 1.535 ms`

**Aday B — `(kiraci_id, acilis DESC)`** (`durum` index'te yok, filtre olarak kalıyor):
```
 Limit  (cost=0.42..45.27 rows=20 width=48) (actual time=0.023..0.163 rows=20 loops=1)
   Buffers: shared hit=68
   ->  Index Scan using t_b_idx on ticket  (cost=0.42..9637.37 rows=4297 width=48) (actual time=0.022..0.161 rows=20 loops=1)
         Index Cond: (kiraci_id = 4)
         Filter: (durum = ANY ('{acik,islemde}'::text[]))
         Rows Removed by Filter: 45
         Buffers: shared hit=68
```
**Süre bandı:** `0.214 / 0.194 / 0.186 ms`

**Plan Yorumu — ders kitabı kuralı burada kaybetti.** "Eşitlik sütunları önce" kuralıyla tasarlanan A, daha *az* sütun içeren B'den ~8-10x yavaş. Sebep planlarda açıkça yazıyor:
- A'da `durum IN (...)` bir **ScalarArrayOp**'tur, eşitlik değil. İki ayrı aralığı taramak gerektiği için index'in `acilis` sırası **korunmaz** → `Bitmap Heap Scan` + eşleşen **4300 satırın hepsi** okunur + `Sort`.
- B'de `kiraci_id` eşitliği index'in ilk sütunu olduğu için geri kalan girdiler `acilis DESC` sırasındadır. `LIMIT 20` taramayı **65 satırda durdurur** (20 alındı + 45 filtreye takıldı). `Sort` düğümü **yok**.

Kural, kuralın kendisinden daha incedir: *bir kompozit index `(a, b, c)` ancak `a` ve `b` **eşitlikle** kısıtlandığında `c` üzerinden sıra garantisi verir.* `IN` listesi bu garantiyi bozar.

**Peki A hiç mi işe yaramaz?** Filtre güçlü olduğunda tablo tersine döner. Aynı iki index, seçici bir sorguyla:

```sql
SELECT id, baslik, acilis FROM ticket
WHERE kiraci_id=1 AND durum='beklemede' AND oncelik='kritik' ORDER BY acilis DESC LIMIT 20;
-- (kiraci 1'de bu kombinasyon 1690 satır)
```

| Index | Süre bandı (3 koşum) | Buffer | `Rows Removed by Filter` |
|---|---|---|---|
| A `(kiraci_id, durum, acilis DESC)` | `0.339 / 0.354 / 0.506 ms` | 111 (+3 read) | 91 |
| B `(kiraci_id, acilis DESC)` tek başına | `1.219 / 1.144 / 1.265 ms` | 678 | **655** |

Burada `durum` **eşitlik** olduğu için A hem filtreyi hem sırayı verir (`Sort` yok, `Index Cond`'da iki sütun). B ise 20 satır bulmak için 655 uygunsuz satırı atmak zorunda kalır — 6x daha fazla buffer.

**İki index de tabloda dururken planner'ın seçimi ölçüldü:** zayıf filtreli sorgu için `t_b_idx` (0.195 ms), seçici sorgu için `t_a_idx` (0.487 ms). Yani cost model her iki durumda da doğru index'i seçti ([M04b](M04b_planner_secimi.md)). Karar "hangisi daha iyi" değil, **"iş yükünde hangi sorgu şekli baskın"**dır.

---

```sql
-- [Örnek 12]: Index'siz FK — M09'un kuralı 933K ölçeğinde
-- Ticket detay sayfası: bir ticket'ın yorumlarını çek
EXPLAIN (ANALYZE, BUFFERS) SELECT y.id, y.an FROM yorum y WHERE y.ticket_id = 150000 ORDER BY y.an;   -- uretilen son ticket
```

**Temel hâl — süre bandı:** `11.126 / 13.483 / 11.844 ms`
```
 Gather Merge  (cost=4882.92..4883.03 rows=1 width=16) (actual time=9.812..11.925 rows=3 loops=1)
   Buffers: shared hit=2101
         ->  Parallel Seq Scan on yorum y  (cost=0.00..3882.90 rows=1 width=16) (actual time=5.823..8.052 rows=2 loops=2)
               Rows Removed by Filter: 123752
               Buffers: shared hit=2063
 Execution Time: 11.979 ms
```

**Müdahale:**
```sql
CREATE INDEX yorum_ticket_idx ON yorum (ticket_id, an);
```

**Sonuç — süre bandı:** `0.095 / 0.070 / 0.080 ms`
```
 Index Scan using yorum_ticket_idx on yorum y  (cost=0.42..11.87 rows=2 width=16) (actual time=0.036..0.037 rows=3 loops=1)
   Buffers: shared hit=7
 Execution Time: 0.074 ms
```

**Plan Yorumu — modülün en büyük tek kazancı: ~150x** (11.1–13.5 ms → 0.070–0.095 ms), buffer **2101 → 7** (~300x). Üç satır yorum getirmek için 247.506 satır taranıyordu.

Sebep [M09](M09_veri_butunlugu.md)'da ölçülmüştü: **PostgreSQL, FK'nin child sütununa index yaratmaz** (MySQL yaratır). [M18a](M18a_capstone_tasarim.md) şemayı doğru kurdu, FK'leri doğru tanımladı — ve tam da bu yüzden şemaya bakan biri eksiği fark etmez: FK *vardır*, index yoktur.

Bunu tek tek aramak yerine sistematik denetleyelim:

```sql
-- [Örnek 12b]: Index'i olmayan FK denetimi
SELECT c.conrelid::regclass AS tablo, c.conname AS fk,
       (SELECT string_agg(a.attname, ',' ORDER BY k.ord)
        FROM unnest(c.conkey) WITH ORDINALITY k(att, ord)
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.att) AS sutunlar
FROM pg_constraint c
WHERE c.contype = 'f'
  AND c.connamespace = 'test_m18'::regnamespace
  AND NOT EXISTS (
    SELECT 1 FROM pg_index i
    WHERE i.indrelid = c.conrelid
      AND (i.indkey::smallint[])[0:cardinality(c.conkey)-1] @> c.conkey
      AND (i.indkey::smallint[])[0:cardinality(c.conkey)-1] <@ c.conkey
  )
ORDER BY 1, 2;
```

**Çıktı:**
```
         tablo          |              fk               |      sutunlar      
------------------------+-------------------------------+--------------------
 test_m18.etiket        | etiket_ust_etiket_id_fkey     | ust_etiket_id
 test_m18.ticket        | ticket_acan_id_fkey           | acan_id
 test_m18.ticket        | ticket_acan_kiraci_fk         | kiraci_id,acan_id
 test_m18.ticket        | ticket_proje_id_fkey          | proje_id
 test_m18.ticket        | ticket_proje_kiraci_fk        | kiraci_id,proje_id
 test_m18.ticket_etiket | ticket_etiket_etiket_id_fkey  | etiket_id
 test_m18.atama         | atama_ajan_id_fkey            | ajan_id
 test_m18.atama         | atama_ticket_id_fkey          | ticket_id
 test_m18.durum_gecmisi | durum_gecmisi_degistiren_fkey | degistiren
 test_m18.durum_gecmisi | durum_gecmisi_ticket_id_fkey  | ticket_id
 test_m18.yorum         | yorum_yazan_id_fkey           | yazan_id
(11 rows)
```

**Yorum:** 11 FK desteksiz. Ve denetim sorgusunun kendisi **bilinen-pozitifle doğrulandı** ([M09](M09_veri_butunlugu.md) kuralı): `yorum_ticket_id_fkey` listede **yok**, çünkü onu bir önceki adımda indeksledik. Sıfır/eksik dönen bir denetim sorgusuna, doğru cevabı bildiğimiz bir vaka göstermeden güvenilmez.

---

```sql
-- [Örnek 13]: Index'siz FK'nin GÖRÜNMEYEN yüzü — ebeveyn silme
BEGIN;
  DELETE FROM yorum WHERE ticket_id=150000;
  DELETE FROM durum_gecmisi WHERE ticket_id=150000;
  DELETE FROM atama WHERE ticket_id=150000;
  DELETE FROM ticket_etiket WHERE ticket_id=150000;
  EXPLAIN (ANALYZE) DELETE FROM ticket WHERE id=150000;
ROLLBACK;
```

**Çıktı — `yorum` indeksli, `atama`/`durum_gecmisi` indeksiz iken:**
```
 Delete on ticket  (cost=0.42..8.44 rows=0 width=0) (actual time=0.199..0.200 rows=0 loops=1)
   ->  Index Scan using ticket_pkey on ticket  (cost=0.42..8.44 rows=1 width=6) (actual time=0.021..0.022 rows=1 loops=1)
 Trigger for constraint ticket_etiket_ticket_id_fkey: time=0.428 calls=1
 Trigger for constraint atama_ticket_id_fkey: time=6.054 calls=1
 Trigger for constraint durum_gecmisi_ticket_id_fkey: time=9.888 calls=1
 Trigger for constraint yorum_ticket_id_fkey: time=0.293 calls=1
 Execution Time: 16.891 ms
```

**Plan Yorumu — bu çıktı [M09](M09_veri_butunlugu.md)'un kuralının en temiz kanıtı.** Plan ağacı `Index Scan ... actual time=0.021..0.022` diyor; sorgu sanki 0.02 ms sürmüş gibi görünüyor. Gerçek süre **16.891 ms** ve farkın tamamı plan ağacının **dışındaki** `Trigger for constraint` satırlarında.

Dahası, bu tek ifade **kontrollü bir A/B deneyidir**: `yorum` ve `durum_gecmisi` aynı şekilde bağlı iki çocuk tablodur, tek fark index'tir.

| FK | Index | Süre |
|---|---|---|
| `yorum_ticket_id_fkey` | **var** (Örnek 12'de eklendi) | 0.293 ms |
| `durum_gecmisi_ticket_id_fkey` | yok | 9.888 ms |
| `atama_ticket_id_fkey` | yok | 6.054 ms |

Eksik index'leri tamamlayıp aynı ifadeyi tekrarlayalım:

```sql
CREATE INDEX durum_gecmisi_ticket_idx ON durum_gecmisi (ticket_id, an);
CREATE INDEX atama_ticket_idx ON atama (ticket_id);
```

**Çıktı (aynı işlem, aynı ticket):**
```
 Delete on ticket  (cost=0.42..8.44 rows=0 width=0) (actual time=0.093..0.094 rows=0 loops=1)
   ->  Index Scan using ticket_pkey on ticket  (cost=0.42..8.44 rows=1 width=6) (actual time=0.020..0.021 rows=1 loops=1)
 Trigger for constraint ticket_etiket_ticket_id_fkey: time=0.249 calls=1
 Trigger for constraint atama_ticket_id_fkey: time=0.084 calls=1
 Trigger for constraint durum_gecmisi_ticket_id_fkey: time=0.073 calls=1
 Trigger for constraint yorum_ticket_id_fkey: time=0.057 calls=1
 Execution Time: 0.580 ms
```

**16.891 ms → 0.580 ms (~29x).** Tek tek: `atama` 6.054 → 0.084 (~72x), `durum_gecmisi` 9.888 → 0.073 (~135x). Bir helpdesk'te ticket silme nadir bir işlemdir; ama aynı maliyet **her** ebeveyn `DELETE`/`UPDATE`'inde ödenir ve hiçbir plan ağacında görünmez. `EXPLAIN ANALYZE` çıktısında plan ağacının altındaki satırları okumayı öğrenmemiş biri bu darboğazı asla bulamaz.

---

```sql
-- [Örnek 14]: Bedeli tart — index'lerin yazma cezası (M17)
-- Ana veriyi bozmamak için aynı yapıda ayrı tezgah
CREATE TABLE ticket_yaz (LIKE ticket INCLUDING ALL);   -- pkey + 3 ikincil index kopyalanır
-- 20.000 satır INSERT, TRUNCATE ile sıfırlanarak tekrarlandı
```

**Çıktı:**

| Kurulum | Koşumlar | Bant |
|---|---|---|
| pkey + **3 ikincil index** | `192.249 / 189.585` (soğuk) · `135.980 / 137.739 / 133.558 / 140.819 / 141.144` | **134–141 ms** (ısınmış) |
| yalnız pkey | `53.765 / 54.257 / 54.783` | **54–55 ms** |

**Yorum:** Üç ikincil index 20.000 satırlık `INSERT`'i **~2.5x** yavaşlattı. Bu bir itiraz değil, bir **fiyat etiketi**: Örnek 10/11/12'de ölçtüğümüz 23x–150x okuma kazançlarının karşılığında ödenen bedel. [M17](M17_performans_tuning.md)'nin kuralı: bir index eklemeden önce iki soruyu da ölç — *kullanılacak mı* ve *değecek mi*.

Bu şemada cevap net biçimde evet: helpdesk okuma-ağırlıklı bir iş yüküdür (her ticket bir kez yazılır, onlarca kez okunur) ve kazançlar iki-üç mertebe, ceza tek mertebedir. Ama aynı hesap bir olay-toplama (event ingestion) tablosunda **ters** sonuç verirdi. İlk iki koşumun (190 ms) sonrakilerden belirgin yüksek olması ayrıca [M09](M09_veri_butunlugu.md)'un uyarısını hatırlatır: tek koşumla çarpan raporlanmaz; bandı gör, sonra yaz.

---

#### BÖLÜM C — CONCURRENCY ([M13a](M13a_transaction_acid_izolasyon.md) · [M14](M14_kilitler_deadlock.md))

Ölçümler `test_m18.kuyruk` üzerinde: `kiraci_id=1`'in `acik` ticket'larından üretilmiş **8736 satırlık izole tezgah**. Ana tablolar bozulmasın diye ayrıldı; Bölüm A ve B'nin sayıları böylece yeniden üretilebilir kalıyor.

```sql
-- [Örnek 15]: İki ajan aynı kuyruktan iş alıyor — SKIP LOCKED'siz
-- Oturum A: ilk sırayı kilitler, 3 sn tutar, sonra COMMIT
WITH s AS (SELECT id FROM kuyruk WHERE durum='acik' ORDER BY acilis LIMIT 1 FOR UPDATE)
UPDATE kuyruk k SET durum='islemde' FROM s WHERE k.id=s.id RETURNING k.id;
SELECT pg_sleep(3);
-- Oturum B: 1 sn sonra aynı sorguyu çalıştırır
```

**Çıktı:**
```
A aldi: 178729
B aldi: 190469
B bekleme suresi: 2042 ms
```

**Yorum:** Doğruluk bozulmadı — B *farklı* bir ticket aldı, aynı işi iki kişi üstlenmedi. PostgreSQL bunu `READ COMMITTED` altında şöyle sağlar: B ilk satırı kilitlemek için bekler, A commit edince satırı **yeniden değerlendirir**, `durum='acik'` koşulu artık tutmadığı için bir sonrakine geçer.

Ama B **2042 ms boyunca hiçbir şey yapmadı**. Dört ajanlı bir sistemde bu, kuyruğun tek şeritli bir yola dönüşmesi demektir — çünkü hepsi `ORDER BY acilis LIMIT 1` ile **aynı** satırı hedefler.

```sql
-- [Örnek 15b]: Aynı senaryo, SKIP LOCKED ile
WITH s AS (SELECT id FROM kuyruk WHERE durum='acik' ORDER BY acilis LIMIT 1 FOR UPDATE SKIP LOCKED)
UPDATE kuyruk k SET durum='islemde' FROM s WHERE k.id=s.id RETURNING k.id;
```

**Çıktı:**
```
A aldi: 178729   (3 sn tutuyor)
B aldi: 190469
B bekleme suresi: 39 ms
```

**Yorum:** `2042 ms → 39 ms`. Sonuç kümesi aynı (B yine ikinci ticket'ı aldı); değişen tek şey B'nin **beklememesi**. `SKIP LOCKED` "kilitliyse atla, sıradakine bak" der — kuyruk deseninde bu bir optimizasyon değil, **desenin kendisidir**.

---

```sql
-- [Örnek 16]: Verim — 4 işçi × 20 iş × 10 ms
-- Her işçi TEK oturumda, her iş sonunda COMMIT (M14 kuralı)
CREATE PROCEDURE test_m18.kuyruk_isci(p_adet int, p_skip boolean)
LANGUAGE plpgsql AS $$
DECLARE v_id bigint; i int;
BEGIN
  FOR i IN 1..p_adet LOOP
    IF p_skip THEN
      WITH s AS (SELECT id FROM test_m18.kuyruk WHERE durum='acik' ORDER BY acilis LIMIT 1 FOR UPDATE SKIP LOCKED)
      UPDATE test_m18.kuyruk k SET durum='islemde' FROM s WHERE k.id=s.id RETURNING k.id INTO v_id;
    ELSE
      WITH s AS (SELECT id FROM test_m18.kuyruk WHERE durum='acik' ORDER BY acilis LIMIT 1 FOR UPDATE)
      UPDATE test_m18.kuyruk k SET durum='islemde' FROM s WHERE k.id=s.id RETURNING k.id INTO v_id;
    END IF;
    PERFORM pg_sleep(0.01);      -- iş simülasyonu
    COMMIT;
  END LOOP;
END $$;
```

**Çıktı:**
```
skip=false  duvar_saati=947 ms  alinan_is=80
skip=false  duvar_saati=945 ms  alinan_is=80
skip=false  duvar_saati=959 ms  alinan_is=80
skip=true   duvar_saati=271 ms  alinan_is=80
skip=true   duvar_saati=283 ms  alinan_is=80
skip=true   duvar_saati=282 ms  alinan_is=80
```

**Yorum:** `945–959 ms → 271–283 ms` (**~3.4x**). Sayılar modeli doğruluyor: `SKIP LOCKED`'siz sürede 80 iş × 10 ms = 800 ms tamamen **seri**; `SKIP LOCKED` ile 20 iş × 10 ms = 200 ms **paralel** (üstüne bağlantı/döngü giderleri). Yani `SKIP LOCKED`'siz kurulumda dört işçi çalıştırmanın tek işçiye göre hiçbir faydası yok.

Ve [M14](M14_kilitler_deadlock.md)'ün kuralı uygulandı: **"kilitlenme yok" tek başına kanıt değildir, işin yapıldığını ayrıca ölç.** Her iki kurulumda da `alinan_is=80` — hızlanma, iş atlayarak elde edilmedi.

> [!info]- Deney günlüğü (açmak için tıkla)
> **ORTAM BULGUSU 1 ([M15b](M15b_trigger_plpgsql.md) dersinin tekrarı):** Prosedürün ilk sürümünde tablo adlarını nitelemedim ve dosyanın başına `SET search_path=test_m18` yazdım. Prosedür `relation "kuyruk" does not exist` ile patladı — çünkü nitelenmemiş adlar **çağrı anında, çağıranın** `search_path`'iyle çözülür; oluşturma anındaki ayar bağlayıcı değildir.
>
> **ORTAM BULGUSU 2 (yeni — iki sertleştirme kuralı çatışıyor):** Doğal düzeltme prosedüre `SET search_path = test_m18, pg_temp` eklemekti ([M16b](M16b_yetkilendirme_rls.md)'nin güvenlik kuralı). Bu sefer `COMMIT` satırı patladı:
> ```
> ERROR:  invalid transaction termination
> CONTEXT:  PL/pgSQL function p_min2() line 2 at COMMIT
> ```
> Minimal örnekle izole edildi: `SET` cümlesi **olmayan** prosedür `COMMIT` edebiliyor, `SET` cümlesi **olan** edemiyor. Sebep, `SET` cümlesinin çağrı başına bir yapılandırma kaydet/geri-yükle bağlamı kurması ve bu bağlamın işlem kontrolüne kapalı olmasıdır. Yani **[M15b](M15b_trigger_plpgsql.md)'nin kuralı (işlem kontrolü için `PROCEDURE`) ile [M16b](M16b_yetkilendirme_rls.md)'nin kuralı (`search_path` sabitle) aynı rutinde bir arada uygulanamaz.** Çözüm `SET` cümlesini bırakıp gövdedeki **tüm adları şema ile nitelemektir** — aynı korumayı sağlar, kısıtı getirmez.

---

```sql
-- [Örnek 17]: Durum geçişi yarışı — denetim izinin bozulması
-- KİLİTSİZ desen: önce oku (uygulamada), sonra yaz
--   E := SELECT durum FROM ticket WHERE id=?      (istemcide)
--   UPDATE ticket SET durum='islemde' WHERE id=?
--   INSERT INTO durum_gecmisi (eski, yeni, ...) VALUES (E, 'islemde', ...)
```

**Çıktı (3 koşum, iki eşzamanlı ajan):**
```
kosum 1: zincir=acik->beklemede | acik->islemde   kopukluk=1
kosum 2: zincir=acik->beklemede | acik->islemde   kopukluk=1
kosum 3: zincir=acik->islemde   | acik->beklemede kopukluk=1
```

**Yorum:** Ticket'ın son durumu geçerli bir değer; hiçbir kısıt ihlal edilmedi; hata mesajı yok. Ama **denetim izi yalan söylüyor**: iki satır da "ben `acik` durumdan aldım" diyor, oysa gerçek sıra `acik → X → Y` idi. Geçmişten durumu yeniden kuran bir rapor yanlış sonuca varır. Bir helpdesk'te bu, uyum denetiminde kaybedilen dosyadır.

Bu [M13a](M13a_transaction_acid_izolasyon.md)'nın (c) şıkkıdır: *yanlış mantık*. İzolasyon seviyesini yükseltmek düzeltmez — çünkü okuma veritabanının **dışına** çıkmıştır.

```sql
-- Doğrusu: kilitli okuma ve yazma TEK ifadede (writable CTE — M07)
WITH kilitli AS (
  SELECT id, durum FROM test_m18.ticket WHERE id = $1 FOR UPDATE
), guncel AS (
  UPDATE test_m18.ticket t SET durum = $2 FROM kilitli k WHERE t.id = k.id
  RETURNING k.durum AS eski
)
INSERT INTO test_m18.durum_gecmisi (ticket_id, eski, yeni, degistiren)
SELECT $1, g.eski, $2, $3 FROM guncel g;
```

**Çıktı (3 koşum):**
```
kosum 1: zincir=acik->islemde   | islemde->beklemede  kopukluk=0
kosum 2: zincir=acik->islemde   | islemde->beklemede  kopukluk=0
kosum 3: zincir=acik->beklemede | beklemede->islemde  kopukluk=0
```

**Yorum:** **3/3 bozuk → 0/3 bozuk.** Eski değer artık istemciden değil, `FOR UPDATE` ile kilitlenmiş satırdan geliyor; ikinci ajan birincinin sonucunu görüyor.

Sıra hâlâ **belirlenimsiz** — 3. koşumda ajanlar ters sırada ilerledi ([M14](M14_kilitler_deadlock.md): kurban/sıra belirlenimsizdir). Garanti edilen sıra değil, **tutarlılık**: hangi sırayla olursa olsun zincir kopmuyor ve son satırın `yeni` değeri ticket'ın gerçek durumuna eşit. Doğru eşzamanlılık iddiası budur; "hep A önce gider" diye bir iddia tek koşumla yazılır ve üç koşumda çürür.

#### Örnek 17b — Örnek 9'un borcu: fazlalığın bekçisi trigger

Örnek 9 `ticket.cozulme` ile `durum_gecmisi.an`'ı **kontrollü fazlalık** yaptı ve tutarlılığın bir mekanizmayla korunması gerektiğini söyledi. Doğruluğun kaynağı geçmiş tablosudur; trigger her kapanış kaydında ticket'ı ona eşitler ([M15b](M15b_trigger_plpgsql.md)):

```sql
CREATE FUNCTION test_m18.cozulme_esitle() RETURNS trigger
LANGUAGE plpgsql SET search_path = test_m18, pg_temp AS $$
BEGIN
  IF NEW.yeni IN ('cozuldu','kapandi') THEN          -- kapanis: cozulme = gecmisteki an
    UPDATE ticket SET cozulme = NEW.an WHERE id = NEW.ticket_id AND cozulme IS DISTINCT FROM NEW.an;
  ELSIF NEW.eski IN ('cozuldu','kapandi') THEN       -- yeniden acilis: cozulme temizlenir
    UPDATE ticket SET cozulme = NULL WHERE id = NEW.ticket_id;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER t20_cozulme_esitle AFTER INSERT ON test_m18.durum_gecmisi
FOR EACH ROW EXECUTE FUNCTION test_m18.cozulme_esitle();

-- Ornek 17'nin dogru deseniyle bir ticket'i kapat (kiraci 4'un ilk acik ticket'i):
WITH hedef AS (SELECT id FROM test_m18.ticket WHERE kiraci_id = 4 AND durum = 'acik' ORDER BY id LIMIT 1),
kilitli AS (SELECT t.id, t.durum FROM test_m18.ticket t JOIN hedef h ON h.id = t.id FOR UPDATE),
guncel  AS (UPDATE test_m18.ticket t SET durum = 'cozuldu' FROM kilitli k WHERE t.id = k.id RETURNING t.id, k.durum AS eski)
INSERT INTO test_m18.durum_gecmisi (ticket_id, eski, yeni) SELECT id, eski, 'cozuldu' FROM guncel;
```

**Denetim sorgusu** (fazlalığın kopup kopmadığını ölçer) ve **bilinen-pozitif** ([M09](M09_veri_butunlugu.md)):
```sql
WITH son AS (
  SELECT DISTINCT ON (ticket_id) ticket_id, yeni, an
  FROM test_m18.durum_gecmisi ORDER BY ticket_id, an DESC, id DESC
)
SELECT count(*) FILTER (WHERE t.durum IN ('cozuldu','kapandi') AND t.cozulme IS DISTINCT FROM s.an) AS cozulme_kopuk
FROM test_m18.ticket t JOIN son s ON s.ticket_id = t.id;
-- bilinen-pozitif: trigger'i atlayan dogrudan bir UPDATE
BEGIN;
UPDATE test_m18.ticket SET cozulme = cozulme + interval '1 minute'
WHERE id = (SELECT min(id) FROM test_m18.ticket WHERE durum = 'cozuldu');
-- ayni denetim burada 1 dondurur
ROLLBACK;
```
```
 cozulme_kopuk
---------------
             0          (bilinen-pozitif UPDATE'ten sonra: 1)
```

**Yorum:** Trigger yalnız **geçmişe yazılan** değişikliği görür ([M15b](M15b_trigger_plpgsql.md) Örnek 8: "trigger gördüğü olayı korur"). `ticket.cozulme`'yi doğrudan güncelleyen bir kod yolu fazlalığı yine bozabilir — bilinen-pozitif tam bunu gösterdi. Bu yüzden ikinci katman denetim sorgusudur (gece işi olarak çalıştır), ve uygulama rolünün `cozulme` sütununa doğrudan yazma yetkisi sütun düzeyinde kaldırılabilir ([M16b](M16b_yetkilendirme_rls.md) Örnek 2). (PG 17.5 üzerinde tezgâhta koşturuldu: denetim 0, bilinen-pozitif sonrası 1.)

---

#### BÖLÜM D — GÜVENLİK KATMANI ([M15b](M15b_trigger_plpgsql.md) · [M16a](M16a_sql_injection.md) · [M16b](M16b_yetkilendirme_rls.md))

```sql
-- [Örnek 18]: Başlangıç durumu — uygulama rolü her şeyi görüyor
CREATE ROLE m18_app   LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE m18_rapor LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
GRANT USAGE ON SCHEMA test_m18 TO m18_app, m18_rapor;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA test_m18 TO m18_app;
GRANT SELECT ON ALL TABLES IN SCHEMA test_m18 TO m18_rapor;

SET ROLE m18_app;
SELECT current_user, count(*) AS gorulen_ticket, count(DISTINCT kiraci_id) AS gorulen_kiraci FROM test_m18.ticket;
```

**Çıktı:**
```
 current_user | gorulen_ticket | gorulen_kiraci 
--------------+----------------+----------------
 m18_app      |         150000 |              4
```

**Yorum:** Dört kiracının tamamı. Bu noktada kiracı izolasyonunun **tek** dayanağı, uygulama kodundaki her sorguya `WHERE kiraci_id = ?` yazmayı unutmamaktır. [M18a](M18a_capstone_tasarim.md) yazma tarafını bileşik FK ile yapısal hâle getirmişti; okuma tarafı hâlâ bir alışkanlığa bağlı.

Rollerin `NOSUPERUSER` ve `NOBYPASSRLS` olması ve tabloların sahibinin `postgres` olması (yani uygulama rolünün **sahip olmaması**) tesadüf değil — [M16b](M16b_yetkilendirme_rls.md)'nin ön koşulu: sahip, `FORCE` olmadan kendi tablosunun RLS'ini atlar.

---

```sql
-- [Örnek 19]: RLS — kuralı uygulamadan veritabanına indir
RESET ROLE;                                       -- Ornek 18'in m18_app oturumundan cik: DDL sahip isidir
ALTER TABLE test_m18.ticket ENABLE ROW LEVEL SECURITY;
CREATE POLICY kiraci_izolasyonu ON test_m18.ticket
  USING      (kiraci_id = nullif(current_setting('app.kiraci', true), '')::int)
  WITH CHECK (kiraci_id = nullif(current_setting('app.kiraci', true), '')::int);
```

**Çıktı — `m18_app`, kiracı 4 bağlamında:**
```
 ticket | kiraci 
--------+--------
  15000 |      1
 yorum  
--------
  24756
```

**Yorum:** `150000 → 15000`, tek kiracı. `yorum` sayısı **24756**; Örnek 2b'de Umbrella'nın üç projesi için ölçülen `8232 + 8200 + 8324 = 24756`. Politika, bağımsız bir yoldan hesaplanmış sayıyı birebir tutturuyor.

`USING` **ve** `WITH CHECK` ikisi de yazıldı. [M16b](M16b_yetkilendirme_rls.md)'nin kuralı: `WITH CHECK` yazılmazsa `USING` yazmada da görev alır; farklı okuma/yazma kapsamı istiyorsan ikisini de açıkça belirtmen gerekir.

---

```sql
-- [Örnek 20]: Üç kritik davranış
-- (1) SUPERUSER TUZAĞI: aynı sorgu, aynı ayar, farklı rol
SELECT set_config('app.kiraci','4',false);
SELECT current_user, count(*) AS ticket, count(DISTINCT kiraci_id) AS kiraci FROM test_m18.ticket;
```

**Çıktı:**
```
 current_user | ticket | kiraci 
--------------+--------+--------
 postgres     | 150000 |      4
```

RLS **sessizce** atlandı. Bu deneyi superuser ile koşan biri "politika çalışmıyor" sonucuna varır ve doğru kurulmuş bir korumayı söker. [M16b](M16b_yetkilendirme_rls.md)'nin bir numaralı kuralı, capstone ölçeğinde tekrarlandı.

```sql
-- (2) FAIL-CLOSED: kimlik hiç atanmamışsa
SET ROLE m18_app;
SELECT current_setting('app.kiraci', true) IS NULL AS ayar_yok;
SELECT count(*) AS gorulen FROM test_m18.ticket;
```
```
 ayar_yok |  gorulen 
----------+---------
 t        |       0
```

`NULL = kiraci_id` hiçbir zaman doğru olmaz → **hiçbir satır**. Yanlış yönde hata vermek yerine hiç veri vermemek doğru varsayılandır. `missing_ok` argümanı (`true`) zorunludur; onsuz:
```
ERROR:  unrecognized configuration parameter "app.kiraci"
```

```sql
-- (3) HAVUZ SIZMASI: tek bağlantı, iki ardışık istek
-- A) oturum düzeyi:      set_config('app.kiraci','1',false)
-- B) işlem düzeyi:       set_config('app.kiraci','1',true)
```

**Çıktı — A (oturum düzeyi):**
```
 istek1 | 60000 | kiraci=1
 istek2 | 60000 | kiraci=1      <-- kimlik ATANMADI ama önceki kiracının verisi geldi
```

**Çıktı — B (işlem düzeyi, `nullif` ile):**
```
 istek1                   | 60000 | kiraci=1
 istek2 (kimlik atanmadi) |     0 | kiraci=0
 istek3 (kiraci 3)        | 30000 | kiraci=1
```

**Yorum:** A, bağlantı havuzunda **çapraz kiracı sızıntısıdır** — [M14](M14_kilitler_deadlock.md)'ün `pg_advisory_lock` sızıntısının birebir kardeşi. Kimlik daima `SET LOCAL` / `set_config(..., true)` ile atanmalı.

> [!info]- Deney günlüğü (açmak için tıkla)
> **★ [M16b](M16b_yetkilendirme_rls.md)'NİN DESENİ EKSİKMİŞ — ÖLÇÜLDÜ VE DÜZELTİLDİ.** İlk kurulumda politikayı [M16b](M16b_yetkilendirme_rls.md)'nin verdiği biçimde (`current_setting('app.kiraci', true)::int`) yazdım. B senaryosunun 2. isteği **hata verdi**:
> ```
> ERROR:  invalid input syntax for type integer: ""
> ```
> Sebep ayrı bir sorguyla saptandı: işlem-yerel `set_config` bittiğinde parametre **NULL'a değil BOŞ DİZGEYE** döner —
> ```
>  deger | null_mu | uzunluk 
> -------+---------+---------
>        | f       |       0
> ```
> Yani `current_setting(...)::int` deseni **taze bir bağlantıda** fail-closed (NULL → 0 satır), ama **yeniden kullanılan bir bağlantıda** cast hatası verir. İkisi de veri sızdırmaz, fakat ikincisi uygulamayı beklenmedik biçimde kırar. Sağlam biçim `nullif(current_setting('app.kiraci', true), '')::int`'tir; yukarıdaki B çıktısı bu düzeltmeyle alınmıştır.

---

```sql
-- [Örnek 21]: RLS'in PLAN MALİYETİ (M16b'nin M17'ye bıraktığı borç)
-- (a) ticket politikası: predicate doğrudan sütun üzerinde
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM test_m18.ticket;   -- m18_app, kiracı 4
```
```
 Aggregate  (cost=557.43..557.44 rows=1 width=8) (actual time=2.343..2.344 rows=1 loops=1)
   Buffers: shared hit=62
   ->  Index Only Scan using t_b_idx on ticket  (... actual time=0.031..1.662 rows=15000 loops=1)
         Index Cond: (kiraci_id = (NULLIF(current_setting('app.kiraci'::text, true), ''::text))::integer)
         Heap Fetches: 9
 Execution Time: 2.387 ms
```

**Yorum (a):** Politika predicate'i `Index Cond`'a **itildi**. RLS burada sıradan bir `WHERE`'den daha pahalı değil — çünkü `t_b_idx` zaten `kiraci_id` ile başlıyor. [M17](M17_performans_tuning.md)'nin kuralı: çok kiracılı sistemde politika sütununu daima indeksle.

```sql
-- (b) yorum politikası: kiraci_id YOK, ebeveyne EXISTS ile bakılıyor
RESET ROLE;
ALTER TABLE test_m18.yorum ENABLE ROW LEVEL SECURITY;
CREATE POLICY kiraci_izolasyonu ON test_m18.yorum
  USING (EXISTS (SELECT 1 FROM test_m18.ticket t
                 WHERE t.id = yorum.ticket_id
                   AND t.kiraci_id = nullif(current_setting('app.kiraci', true), '')::int));
SET ROLE m18_app;  SELECT set_config('app.kiraci', '4', false);
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM test_m18.yorum;
```
```
 Aggregate  (cost=2096273.14..2096273.15 rows=1 width=8) (actual time=51.298..51.301 rows=1 loops=1)
   Buffers: shared hit=2436
   ->  Seq Scan on yorum  (cost=0.00..2095963.76 rows=123753 width=0) (actual time=25.064..49.966 rows=24756 loops=1)
         Filter: (ANY (ticket_id = (hashed SubPlan 2).col1))
         Rows Removed by Filter: 222750
         SubPlan 2
           ->  Bitmap Heap Scan on ticket t  (... rows=15000 loops=1)
 Execution Time: 51.546 ms
```
**Süre bandı:** `38.693 / 47.388 / 46.277 ms`

**Yorum (b):** Politika **index'e itilemedi**, çünkü `yorum` tablosunda filtrelenecek bir kiracı sütunu yok. PG alt sorguyu hash'ledi ama yine de 247.506 satırın tamamını taradı (`Rows Removed by Filter: 222750`). Çocuk tablolarda ebeveyne bakan RLS politikası **tam tarama** demektir.

**Müdahale — kiracıyı çocuk tabloya denormalize et:**
```sql
RESET ROLE;                                       -- DDL sahip olarak calisir
ALTER TABLE test_m18.ticket ADD CONSTRAINT ticket_kiraci_id_uq UNIQUE (kiraci_id, id);
ALTER TABLE test_m18.yorum  ADD COLUMN kiraci_id int;
UPDATE test_m18.yorum y SET kiraci_id = t.kiraci_id FROM test_m18.ticket t WHERE t.id = y.ticket_id;
ALTER TABLE test_m18.yorum  ALTER COLUMN kiraci_id SET NOT NULL;
ALTER TABLE test_m18.yorum  ADD CONSTRAINT yorum_ticket_kiraci_fk
  FOREIGN KEY (kiraci_id, ticket_id) REFERENCES test_m18.ticket (kiraci_id, id);
CREATE INDEX yorum_kiraci_idx ON test_m18.yorum (kiraci_id);

DROP POLICY kiraci_izolasyonu ON test_m18.yorum;  -- EXISTS'li eski politika: ayni ad iki kez olusturulamaz
CREATE POLICY kiraci_izolasyonu ON test_m18.yorum
  USING (kiraci_id = nullif(current_setting('app.kiraci', true), '')::int);
```

**Sonuç:**
```
 Aggregate  (cost=7693.84..7693.85 rows=1 width=8) (actual time=3.530..3.531 rows=1 loops=1)
   Buffers: shared hit=261
   ->  Bitmap Heap Scan on yorum  (... actual time=0.378..2.508 rows=24756 loops=1)
         Recheck Cond: (kiraci_id = (NULLIF(current_setting('app.kiraci'::text, true), ''::text))::integer)
         ->  Bitmap Index Scan on yorum_kiraci_idx (... rows=24756 loops=1)
 Execution Time: 3.586 ms
```
**Süre bandı:** `4.298 / 3.133 / 3.568 ms` · Buffer `2436 → 261`

**~12x**, ve satır sayısı aynı (24756).

Bu, [M17](M17_performans_tuning.md)'nin denormalizasyon dersinin güvenlik bağlamındaki hâli — ama kritik farkla: **fazlalık burada yapısal olarak güvenli.** `yorum.kiraci_id` serbest bir kopya değil, `(kiraci_id, ticket_id) → ticket(kiraci_id, id)` bileşik FK'siyle bağlı. Yanlış kiracı yazmak imkânsız:

```
NOTICE:  BEKLENEN RED: insert or update on table "yorum" violates foreign key constraint "yorum_ticket_kiraci_fk"
NOTICE:  DOGRU SATIR KABUL EDILDI (kiraci=1)
```
```
 tutarsiz_denorm 
-----------------
               0
```

[M18a](M18a_capstone_tasarim.md)'nın deseni burada ikinci kez işe yaradı: bileşik FK önce **yazma** bütünlüğünü, şimdi de denormalize edilmiş **erişim** sütununun güvenilirliğini sağlıyor. Ve [M18a](M18a_capstone_tasarim.md)'nın kendi kuralı da tekrarlandı — ilk denemem `there is no unique constraint matching given keys for referenced table "ticket"` ile reddedildi; referans hedefine önce `UNIQUE (kiraci_id, id)` gerekiyordu.

---

```sql
-- [Örnek 22]: Injection-safe arama + savunma derinliği (M16a × M16b)
-- GÜVENSİZ: girdi SQL metnine birleştiriliyor
CREATE FUNCTION test_m18.ara_guvensiz(p_terim text, p_sirala text) RETURNS SETOF test_m18.ticket
LANGUAGE plpgsql SET search_path = test_m18, pg_temp AS $$
BEGIN
  RETURN QUERY EXECUTE
    format('SELECT * FROM test_m18.ticket WHERE baslik ILIKE ''%%%s%%'' ORDER BY %s LIMIT 5', p_terim, p_sirala);
END $$;

-- GÜVENLİ: değer USING ile, tanımlayıcı beyaz liste + %I ile
CREATE FUNCTION test_m18.ara_guvenli(p_terim text, p_sirala text) RETURNS SETOF test_m18.ticket
LANGUAGE plpgsql SET search_path = test_m18, pg_temp AS $$
DECLARE v_sutun text := CASE p_sirala WHEN 'acilis' THEN 'acilis' WHEN 'oncelik' THEN 'oncelik' ELSE 'id' END;
BEGIN
  RETURN QUERY EXECUTE
    format('SELECT * FROM test_m18.ticket WHERE baslik ILIKE $1 ESCAPE ''\'' ORDER BY %I LIMIT 5', v_sutun)
    USING '%' || replace(replace(replace(p_terim, '\', '\\'), '%', '\%'), '_', '\_') || '%';
END $$;
REVOKE EXECUTE ON FUNCTION test_m18.ara_guvensiz(text,text), test_m18.ara_guvenli(text,text) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION test_m18.ara_guvensiz(text,text), test_m18.ara_guvenli(text,text) TO m18_app;

SET ROLE m18_app;  SELECT set_config('app.kiraci', '4', false);
SELECT count(*) AS bulunan FROM test_m18.ara_guvenli('performans', 'id');                          -- 1) durust
SELECT count(*) AS bulunan, count(DISTINCT kiraci_id) AS gorulen_kiraci
FROM test_m18.ara_guvensiz($$x%' OR 1=1 --$$, 'id');                                               -- 2) saldiri
SELECT count(*) AS bulunan FROM test_m18.ara_guvenli($$x%' OR 1=1 --$$, 'id');                    -- 3) ayni yuk
SELECT count(*) FROM test_m18.ara_guvensiz('Ticket', '(SELECT count(*) FROM test_m18.kullanici)');      -- 4) ORDER BY yuvasi
SELECT count(*) FROM test_m18.ara_guvenli('Ticket', '(SELECT count(*) FROM test_m18.kullanici)');
RESET ROLE;
```

**Çıktı — `m18_app`, kiracı 4 bağlamında:**
```
1) DÜRÜST arama ('performans')        -> bulunan = 5
2) SALDIRI  x%' OR 1=1 --  GÜVENSİZ   -> bulunan = 15000 · gorulen_kiraci = 1
3) AYNI YÜK                GÜVENLİ    -> bulunan = 0
4) ORDER BY yuvası: '(SELECT count(*) FROM test_m18.kullanici)'
       GÜVENSİZ -> çalıştı (5 satır)   |   GÜVENLİ -> beyaz liste 'id'e düşürdü (5 satır)
```

**Yorum — iki ayrı ders bir arada:**

**(i) Enjeksiyon gerçekten oldu.** Güvensiz fonksiyonda 5 satır yerine **15000** satır döndü (`--` `LIMIT`'i de yoruma aldı) ve `ORDER BY` yuvasına yazdığım keyfi alt sorgu hatasız çalıştı — yani o yuvada **kod** çalışıyor. Güvenli sürüm aynı yükü düz bir arama metni olarak ele aldı: 0 satır.

**(ii) Ama hasar kiracıyla sınırlı kaldı.** `gorulen_kiraci = 1`. Aynı saldırıyı RLS'in atlandığı bağlamda çalıştırınca:
```
   rol    | bulunan | gorulen_kiraci 
----------+---------+----------------
 postgres |  150000 |              4
```

**Aynı fonksiyon, aynı yük, iki farklı sonuç: 15000/1 kiracı vs 150000/4 kiracı.** [M16a](M16a_sql_injection.md) "en az yetki injection hasarını sınırlar" demiş, [M16b](M16b_yetkilendirme_rls.md) bunu yetki düzeyinde ölçmüştü; burada **kiracı düzeyinde** ölçüldü. Savunma derinliği bir slogan değil, iki sayı arasındaki farktır.

> **Süreç notu:** İlk saldırı yükü (`x' OR '1'='1`) **0 satır** döndürdü ve bir an "güvensiz fonksiyon da güvenliymiş" gibi göründü. Sebep, üretilen metnin `... ILIKE '%x' OR '1'='1%'` olmasıydı: sondaki joker `'1' = '1%'` karşılaştırması yapıp tautolojiyi bozdu. Yükü `x%' OR 1=1 --` ile sonlandırınca saldırı çalıştı. **Başarısız bir saldırı, savunmanın kanıtı değildir** — yükün neden başarısız olduğunu anlamadan "korunuyoruz" yazılmaz.

---

```sql
-- [Örnek 23]: Denetim günlüğü — M18a'nın kurduğu denetim_log tablosu doldu
CREATE OR REPLACE FUNCTION test_m18.denetle() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = test_m18, pg_temp AS $$
DECLARE v_id text;
BEGIN
  IF TG_OP = 'DELETE' THEN v_id := OLD.id::text; ELSE v_id := NEW.id::text; END IF;
  INSERT INTO denetim_log (tablo, islem, kayit_id, aktor)
  VALUES (TG_TABLE_NAME, TG_OP, v_id, session_user || ' as ' || current_user);
  RETURN NULL;
END $$;

CREATE TRIGGER t10_denetim AFTER INSERT OR UPDATE OR DELETE ON test_m18.ticket
FOR EACH ROW EXECUTE FUNCTION test_m18.denetle();

-- Kurcalamaya karşı: yalnız EKLEME yetkisi (append-only)
REVOKE ALL   ON test_m18.denetim_log FROM m18_app;
GRANT  INSERT ON test_m18.denetim_log TO   m18_app;
GRANT  SELECT ON test_m18.denetim_log TO   m18_rapor;
```

**Çıktı:**
```
 tablo  | islem  | kayit_id |        aktor        
--------+--------+----------+---------------------
 ticket | UPDATE | 285001   | postgres as m18_app
```
```
m18_app:  SELECT test_m18.denetim_log  -> ERROR: permission denied for table denetim_log
m18_app:  DELETE test_m18.denetim_log  -> ERROR: permission denied for table denetim_log
m18_app:  UPDATE test_m18.denetim_log  -> ERROR: permission denied for table denetim_log
m18_rapor: SELECT count(*)             -> 1
```

**Yorum:** Uygulama rolü kendi bıraktığı izi **okuyamaz, silemez, değiştiremez**; yalnız ekleyebilir. Denetim günlüğünün değeri, onu üreten rolün onu bozamamasından gelir.

> [!info]- Deney günlüğü (açmak için tıkla)
> **★ İKİNCİ ÇATIŞMA — `SECURITY DEFINER` denetim trigger'ını KÖRLEŞTİRİR.** İlk sürümde fonksiyonu `SECURITY DEFINER` yazdım (günlüğe yazma yetkisini role hiç vermemek için). Kayıt şöyle düştü:
> ```
>  aktor: postgres as postgres
> ```
> Oysa işlemi yapan `m18_app`'ti. Sebep tanımın kendisi: `SECURITY DEFINER` içinde `current_user` **fonksiyonun sahibidir**, çağıran değil. Yani günlük "kim yaptı" sorusuna artık cevap veremiyor. Doğru tasarım `SECURITY INVOKER` + **yalnız `INSERT`** yetkisidir: aktör doğru yazılır ve günlük yine kurcalanamaz. Örnek 16'daki `SET`/`COMMIT` çatışmasının kardeşi — güvenlik mekanizmalarının yan etkileri vardır ve bunlar ancak **çalıştırılarak** görülür.

> **Not — denetim kaydı işlemseldir:** `ROLLBACK` edilen bir `UPDATE`'in denetim satırı da geri alınır (ölçüldü: 0 satır). Veri değişikliğinin izi için doğru davranış budur; **başarısız/geri alınmış denemeleri** loglamak istiyorsan işlem dışı bir kanal gerekir.

**Tetikleyicinin maliyeti ([M15b](M15b_trigger_plpgsql.md) × [M17](M17_performans_tuning.md)):** 2065 satırlık `UPDATE`, üçer koşum:

| Kurulum | `Trigger t10_denetim` | Toplam |
|---|---|---|
| Trigger açık | `18.139 / 21.125 / 17.574 ms` (calls=2065) | `33.578 / 33.425 / 25.520 ms` |
| Trigger kapalı | — | `8.355 / 5.674 / 7.705 ms` |

**~4x.** Satır başına ~8–10 µs. FK tetikleyicileri gibi bu maliyet de plan ağacında **görünmez**, ayrı `Trigger` satırında raporlanır (Örnek 13'ün deseni). Denetim ücretsiz değildir; hangi tabloların denetleneceği bir **karardır**.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle: hangi index'ler gerçekten kullanılıyor?**

```sql
SELECT relname AS tablo, indexrelname AS index, idx_scan AS taramada_kullanildi,
       pg_size_pretty(pg_relation_size(indexrelid)) AS boyut
FROM pg_stat_user_indexes WHERE schemaname='test_m18' AND idx_scan > 0
ORDER BY idx_scan DESC LIMIT 8;
```
```
     tablo     |       index        | taramada_kullanildi |  boyut  
---------------+--------------------+---------------------+---------
 ticket        | ticket_pkey        |              783276 | 6600 kB
 kiraci        | kiraci_pkey        |              300262 | 16 kB
 proje         | proje_pkey         |              300003 | 16 kB
 etiket        | etiket_pkey        |              150036 | 16 kB
 ticket_etiket | ticket_etiket_pkey |              150010 | 4632 kB
 kuyruk        | kuyruk_pkey        |                 547 | 208 kB
 kuyruk        | kuyruk_idx         |                 501 | 288 kB
 ticket        | t_b_idx            |                  25 | 4640 kB
```

Gözlem: en çok kullanılan index'ler **veri üretimi sırasındaki FK doğrulamalarından** gelen PK'lardır (`ticket_pkey` 783.276 tarama). Bizim eklediğimiz `t_b_idx` yalnız 25 — çünkü sadece bu modülün ölçümlerinde kullanıldı. **Bu tablo "kullanılmayan index'i düşür" kararı için tek başına yeterli değildir:** sayaçlar kümülatiftir, iş yükünün tamamını görmeden okunmaz, ve [M10a](M10a_btree_secim_stratejisi.md)'da ölçüldüğü gibi asenkron güncellenir.

**SV2 — Modifiye Et & Hipotez Kur: `LIMIT` planı değiştirir mi?**

Örnek 11'de `LIMIT 20` ile `t_b_idx` (sıralı erken durma) kazanmıştı. **Önce tahmin et:** `LIMIT 5000` olsaydı planner hangi index'i seçerdi? Sonra çalıştır:

```sql
SELECT id, baslik, oncelik, acilis FROM ticket
WHERE kiraci_id=4 AND durum IN ('acik','islemde') ORDER BY acilis DESC LIMIT 20;      -- sonra ayni sorguyu LIMIT 5000 ile tekrar calistir
```
```
--- LIMIT 20 ---
  ->  Index Scan using t_b_idx on ticket  (... rows=20 loops=1)
Execution Time: 0.411 ms
--- LIMIT 5000 ---
        Sort Method: quicksort  Memory: 677kB
              ->  Bitmap Index Scan on t_a_idx  (... rows=4463 loops=1)
Execution Time: 3.393 ms
```

Planner **kendiliğinden index değiştirdi**. Mantığı: `LIMIT` büyüdükçe "sıralı tara, erken dur" avantajı erir; 4463 satırın hepsi zaten gerekiyorsa filtreyi daraltan index (`t_a_idx`) + `Sort` daha ucuzdur. Aynı sorgu metni, aynı iki index, farklı `LIMIT` → farklı doğru cevap. **Index kararı sorgu şekline bağlıdır, tabloya değil.**

**SV3 — Sıfırdan Yaz: ajan yükü raporu**

Gereksinim: bir kiracı için ajan başına üstlendiği/çözdüğü ticket sayısı, ortalama çözüm süresi ve kiracı içi sıralama. Fan-out'a düşme (Örnek 2!), pencereyi doğru kullan.

```sql
WITH ajan_yuk AS (
  SELECT t.kiraci_id, a.ajan_id,
         count(*)                                  AS ustlendigi,
         count(*) FILTER (WHERE t.durum='cozuldu') AS cozdugu,
         avg(extract(epoch FROM t.cozulme - t.acilis)/3600)
           FILTER (WHERE t.durum='cozuldu')        AS ort_saat
  FROM atama a JOIN ticket t ON t.id = a.ticket_id
  WHERE a.aktif GROUP BY 1,2
)
SELECT k.ad AS kiraci, u.ad AS ajan, y.ustlendigi, y.cozdugu,
       round(y.ort_saat::numeric,1) AS ort_saat,
       rank() OVER (PARTITION BY y.kiraci_id ORDER BY y.cozdugu DESC) AS kiraci_ici_sira
FROM ajan_yuk y
JOIN kullanici u ON u.id = y.ajan_id
JOIN kiraci k    ON k.id = y.kiraci_id
WHERE y.kiraci_id = 4
ORDER BY kiraci_ici_sira LIMIT 6;
```
```
  kiraci  |     ajan     | ustlendigi | cozdugu | ort_saat | kiraci_ici_sira 
----------+--------------+------------+---------+----------+-----------------
 Umbrella | Kullanici 6  |       1125 |     341 |    244.5 |               1
 Umbrella | Kullanici 3  |       1064 |     326 |    231.9 |               2
 Umbrella | Kullanici 9  |       1092 |     323 |    242.3 |               3
 Umbrella | Kullanici 2  |       1142 |     321 |    248.7 |               4
 Umbrella | Kullanici 15 |       1155 |     316 |    245.1 |               5
 Umbrella | Kullanici 4  |       1065 |     309 |    242.8 |               6
```

Kontrol sorusu: `ort_saat` sütunu neden 232–249 aralığında sıkışık? (Cevap Örnek 4'te.) Ve `ustlendigi` sıralaması ile `cozdugu` sıralaması neden aynı değil?

**SV4 — Üretim Senaryosu (ZORUNLU):**

Ürün ekibi yeni bir ekran istiyor: *"Bir kiracının son 30 günde açılan, henüz kapanmamış, `kritik` veya `yuksek` öncelikli ticket'ları; en son yorum tarihine göre sıralı; sayfa başına 25 kayıt."*

Teslim edeceklerin:
1. Sorguyu yaz ve **önce index eklemeden** `EXPLAIN (ANALYZE, BUFFERS)` ile ölç (üçer koşum).
2. Darboğazı adlandır ve **index'lenebilir olup olmadığını** gerekçelendir (§3-b'deki üç olasılık).
3. En az **iki aday index** tasarla, ikisini de ölç, seçimini savun. `LIMIT 25` + sıralama olduğuna dikkat et (Örnek 11 ve SV2).
4. Seçtiğin index'in **yazma cezasını** ölç (Örnek 14 deseni).
5. Sorgunun RLS altında (`m18_app` + `set_config(..., true)`) da doğru çalıştığını **superuser olmayan rolle** doğrula.
6. Bulgularını §9'daki optimizasyon raporu biçiminde tek satır olarak yaz: *sorgu · önce · sonra · kazanç · müdahale · bedel*.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

| # | Tuzak | Neden yanlış | Doğrusu | Kanıt |
|---|---|---|---|---|
| T1 | İki çocuk tabloyu aynı `JOIN`'e koyup `count(*)` almak | Satırın taneciği değişir; sayı şişer | Her tabloyu kendi taneciğinde topla, sonra birleştir | Örnek 2: 8709 vs 4980 |
| T2 | `LEFT JOIN` + `count(*)` | Eşleşme yoksa `LEFT JOIN` bir NULL satır üretir, `count(*)` onu sayar | `count(<sütun>)` kullan | Örnek 7: `Kategori` için 1 yerine 0 |
| T3 | Düz bir metriği "sonuç" sanmak | Ölçüm düzse ya gerçek düzdür ya veri mekanizmayı sınamıyordur | İkisini ayır, ayıramıyorsan "ölçülemedi" yaz | Örnek 4: ort_saat 240–243 |
| T4 | "Yavaş → index ekle" | Darboğaz index'lenebilir olmayabilir; ya da iş tamamen gereksiz olabilir | Önce ölç, sonra üç olasılığı ayır | Örnek 8–9: en büyük kazanç index'siz geldi |
| T5 | "Eşitlik sütunları önce" kuralını mutlak sanmak | `IN` listesi eşitlik değildir; index'in sıra garantisini bozar | `ORDER BY`+küçük `LIMIT` varsa sıralamayı index'ten al | Örnek 11: A 1.5–3.1 ms, B 0.19–0.21 ms |
| T6 | Bir index'i "iyi/kötü" diye etiketlemek | Aynı iki index, sorgu şekline göre rol değiştirir | İş yükündeki baskın sorgu şeklini belirle | Örnek 11 + SV2: `LIMIT` değişince planner index değiştirdi |
| T7 | FK tanımlayıp index'i unutmak | PG child sütuna index yaratmaz; maliyet plan ağacında **görünmez** | `Trigger for constraint` satırlarını oku; FK denetimi çalıştır | Örnek 12–13: 150x ve 29x |
| T8 | Kuyrukta düz `FOR UPDATE` | Tüm işçiler aynı baş satırı hedefler; paralellik çöker | `FOR UPDATE SKIP LOCKED` | Örnek 15–16: 2042→39 ms, ~3.4x verim |
| T9 | Durumu uygulamada okuyup sonra yazmak | Okuma DB dışına çıkar; denetim izi yalan söyler | Kilitli okuma + yazma tek ifadede (writable CTE) | Örnek 17: 3/3 bozuk → 0/3 |
| T10 | RLS'i superuser ile test etmek | Superuser politikayı sessizce atlar | `SET ROLE` ile superuser olmayan rol; sahibi de kapsamak için `FORCE` | Örnek 20: 15000 vs 150000 |
| T11 | Kiracı kimliğini oturum düzeyinde `SET` etmek | Bağlantı havuzunda çapraz kiracı sızar | Daima `SET LOCAL` / `set_config(..., true)` | Örnek 20-A: istek 2 önceki kiracıyı gördü |
| T12 | `current_setting('x', true)::int` desenine güvenmek | İşlem-yerel ayar bitince **boş dizge** kalır, `''::int` hata verir | `nullif(current_setting('x', true), '')::int` | Örnek 20: `uzunluk=0`, `null_mu=f` |
| T13 | Çocuk tabloya ebeveyne bakan RLS politikası yazmak | Predicate index'e itilemez → tam tarama | Kiracı sütununu bileşik FK ile denormalize et | Örnek 21: 38–47 ms → 2.4–2.6 ms |
| T14 | Denetim trigger'ını `SECURITY DEFINER` yapmak | `current_user` fonksiyon sahibi olur; günlük aktörü göremez | `SECURITY INVOKER` + yalnız `INSERT` yetkisi | Örnek 23: `postgres as postgres` |
| T15 | `SET` cümleli prosedürde `COMMIT` beklemek | `SET` cümlesi işlem kontrolünü kapatır | Adları şema ile nitele, `SET` cümlesini kullanma | Örnek 16: `invalid transaction termination` |
| T16 | Başarısız bir saldırıyı savunma kanıtı saymak | Yük teknik bir sebeple bozulmuş olabilir | Yükün neden başarısız olduğunu anla, sonra sonuç yaz | Örnek 22: sondaki joker tautolojiyi bozdu |
| T17 | Toplu backfill `UPDATE`'i bedelsiz sanmak | Her satır yeniden yazılır; tablo ve index şişer, `VACUUM` dosyayı küçültmez | `REINDEX` (+ gerekiyorsa `VACUUM FULL`/`pg_repack`) planla | §9: `yorum` 16→52 MB, index 7640 kB→15 MB |

---

### 8. GÜVENLİK GÖZÜYLE

Bu modülün güvenlik tezi tek cümlede: **kural nerede yaşıyorsa oradaki garantiye sahiptir.**

| Katman | Kuralın yeri | Kim atlayabilir? | Bu modülde ölçülen |
|---|---|---|---|
| Uygulama kodundaki `WHERE kiraci_id=?` | Uygulama | Onu yazmayı unutan her geliştirici; her injection | Örnek 18: 150.000 satır görünür |
| `POLICY` (RLS) | Tablo | superuser · sahip (`FORCE`suz) · `BYPASSRLS` | Örnek 19–20: 15.000 vs 150.000 |
| Bileşik FK (`kiraci_id, ticket_id`) | Şema | Kimse (yazma tarafı) | Örnek 21: çapraz kiracı `INSERT` reddedildi |
| `GRANT`/`REVOKE` | Katalog | superuser | Örnek 23: append-only denetim günlüğü |

**Savunma derinliği bir slogan değil, ölçülen bir fark:** Aynı SQL injection yükü, RLS'li rolde 15.000 satır / 1 kiracı; RLS'in atlandığı bağlamda 150.000 satır / 4 kiracı sızdırdı. Enjeksiyon **her iki durumda da başarılı oldu** — değişen, hasarın yarıçapıydı. Bu yüzden "parametreli sorgu kullanıyoruz" cümlesi RLS'i gereksiz kılmaz; RLS de parametreli sorguyu gereksiz kılmaz.

**Güvenlik mekanizmalarının yan etkileri vardır ve ancak çalıştırılarak görülür.** Bu modülde iki kez, iki farklı sertleştirme kuralı birbirini bozdu:
- `SET search_path` ([M16b](M16b_yetkilendirme_rls.md)) + `COMMIT` ([M15b](M15b_trigger_plpgsql.md)) → `invalid transaction termination`
- `SECURITY DEFINER` ([M15b](M15b_trigger_plpgsql.md)) + doğru aktör kaydı → günlükte `current_user` fonksiyon sahibi çıktı

İkisi de belgeden okunarak öngörülmedi; ikisi de bir hata mesajıyla ortaya çıktı ve çözümleri farklıydı (adları nitele / `SECURITY INVOKER` + `INSERT`-only).

**Denetim günlüğünün sınırı:** İz **işlemseldir** — geri alınan bir değişikliğin izi de geri alınır (ölçüldü: `ROLLBACK` sonrası 0 satır). Veri değişikliği denetimi için doğru; **başarısız yetkilendirme denemelerini** kaydetmek için yetersizdir, o ayrı bir kanal ister.

---

### 9. PERFORMANS BOYUTU — OPTİMİZASYON RAPORU

Bu, capstone'un asıl teslim ürünü. Her satır: **ölç → teşhis → müdahale → yeniden ölç**, süreler üçer koşum bandı, `SET jit=off`.

#### 9.1 Kazanç tablosu

| # | Sorgu | Önce | Sonra | Kazanç | Müdahale |
|---|---|---|---|---|---|
| 1 | SLA percentile (`durum_gecmisi` join'li) | `117–121 ms` · 5179 buf | `31–36 ms` · 223 buf | ~3.5x süre · **~23x buffer** | JOIN'i sil (şema değeri taşıyor) + kısmi covering index |
| 2 | Pano: son ticket'lar (`LIMIT 20`) | `12.8–13.8 ms` · 3193 buf | `0.19–0.21 ms` · 68 buf | **~65x** | `(kiraci_id, acilis DESC)` — sıra index'ten, erken durma |
| 3 | Seçici ticket listesi (3 eşitlik + sıra) | `1.14–1.27 ms` · 678 buf | `0.34–0.51 ms` · 114 buf | ~2.5–3x | `(kiraci_id, durum, acilis DESC)` |
| 4 | Ticket detay: yorumlar | `11.1–13.5 ms` · 2101 buf | `0.070–0.095 ms` · 7 buf | **~150x** | `yorum(ticket_id, an)` — index'siz FK |
| 5 | Ticket silme (4 FK doğrulaması) | `16.891 ms` | `0.580 ms` | ~29x | `durum_gecmisi(ticket_id, an)` + `atama(ticket_id)` |
| 6 | RLS altında yorum sayımı | `38.7–47.4 ms` · 2436 buf | `2.4–2.6 ms` · 260 buf | **~16x** | `kiraci_id`'yi bileşik FK ile denormalize et + indeksle |

> #6 için ara ölçüm: denormalizasyon **backfill sonrası şişmiş tabloda** `3.1–4.3 ms` / 261 buffer ölçüldü; `REINDEX` + `VACUUM FULL` sonrası `2.4–2.6 ms` / 260 buffer. Şişmişken bile ~11x kazandırıyordu; bakım kazancı ~16x'e taşıdı.

#### 9.2 Bedel tablosu — hiçbir kazanç bedelsiz değil

| Bedel | Ölçüm |
|---|---|
| **Yazma cezası** (3 ikincil index, 20.000 satır `INSERT`) | `54–55 ms` → `134–141 ms` (**~2.5x**) |
| **Denetim trigger'ı** (2065 satırlık `UPDATE`) | `5.7–8.4 ms` → `25.5–33.6 ms` (**~4x**); trigger payı `17.6–21.1 ms` |
| **Disk** | Eklenen 8 index toplam **36 MB** (tablo verisi 76 MB → index/veri oranı ~%47) |
| **Göç maliyeti** (`yorum`'a sütun ekleme + backfill) | Tablo `16 MB → 52 MB` (~3.25x şişme); index `7640 kB → 15 MB`. `VACUUM` **küçültmedi** (`n_dead_tup=0` iken bile); `REINDEX` index'i, `VACUUM FULL` tabloyu (`52 → 18 MB`) geri aldı |

#### 9.3 Kararların gerekçesi

- **En büyük iki kazanç index'ten gelmedi ya da "klasik" index'ten gelmedi.** #1'in yarısı bir JOIN'i silmekten geldi; #4 ise şemaya bakınca görünmeyen bir eksikti (FK vardı, index yoktu).
- **#2 ve #3 aynı tabloda birbirine rakip iki index istiyor ve ikisi de haklı.** Karar "hangisi daha iyi" değil; iş yükünde pano sorgusu mu yoksa filtreli arama mı baskın. Her ikisi de tutuldu (toplam 10.6 MB), çünkü ölçüm her ikisinin de gerçek sorgular tarafından seçildiğini gösterdi (SV2).
- **#6 bir güvenlik kararı olarak başladı, bir tuning kararına dönüştü.** RLS'i çocuk tabloya taşımanın maliyeti tam tarama idi; çözüm denormalizasyondu ve bunu **güvenli** kılan şey [M18a](M18a_capstone_tasarim.md)'nın bileşik FK deseniydi. Denormalizasyonun klasik itirazı ("kopya tutarsızlaşır") burada geçerli değil, çünkü tutarlılık uygulamaya değil şemaya bırakıldı (ölçüldü: yanlış kiracı `INSERT`'i reddedildi, tutarsız satır sayısı 0).
- **Yazma cezası kabul edildi**, çünkü helpdesk okuma-ağırlıklıdır: ticket bir kez yazılır, ömrü boyunca onlarca kez okunur. Aynı 2.5x ceza bir olay-toplama tablosunda kararı tersine çevirirdi.
- **Ölçülmedi, dolayısıyla iddia edilmedi:** bu ölçümlerin tamamı shared buffer içinde (`read=0`) koştu; gerçek diskte kazançların **daha büyük** olması beklenir ama bu bir çıkarımdır, ölçüm değildir.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — "Şemayı okuyarak bulunamayan" darboğaz avı.**
Üretimde en sık rastlanan yavaşlık kaynağı eksik index'tir; ama en sinsi olanı FK'nin child sütununda eksik olanıdır, çünkü şemada FK **görünür** ve doğru tanımlanmıştır. Rutin: (1) Örnek 12b'deki katalog sorgusuyla desteksiz FK'leri listele, (2) her biri için hem çocuk-arama hem ebeveyn-silme maliyetini ölç, (3) `Trigger for constraint` satırlarını raporla. Bu denetim yeni bir veritabanı devraldığında yapılacak ilk üç işten biridir.

**Desen 2 — Çok kiracılı SaaS'ta üç katmanlı izolasyon.**
Yazma tarafı bileşik FK (yanlış kiracıya yazmak *imkânsız*), okuma tarafı RLS (yanlış kiracıyı okumak *politika ihlali*), kimlik `SET LOCAL` ile işlem başına (havuzda sızmaz), erişim `nullif(current_setting(...), '')` ile fail-closed. Çocuk tablolara kiracı sütunu bileşik FK ile denormalize edilir — hem politika index'lenebilir olur hem tutarlılık şemayla garanti edilir. Uygulama kodunda tek bir `WHERE kiraci_id` satırı olmadan izolasyon çalışır; kod unutabilir, şema unutamaz.

**Desen 3 — İş kuyruğu.**
`SELECT ... ORDER BY <öncelik> LIMIT 1 FOR UPDATE SKIP LOCKED` + iş + `COMMIT`, işçi başına tek oturum. `SKIP LOCKED` olmadan işçi sayısını artırmak verimi **artırmaz** (ölçüldü: 4 işçi ≈ 1 işçi). Durum geçişi ile denetim kaydı **tek ifadede** yazılır (writable CTE), aksi hâlde geçmiş sessizce tutarsızlaşır.

**Desen 4 — Append-only denetim günlüğü.**
Trigger `SECURITY INVOKER`; yazan role yalnız `INSERT`; okuma ayrı bir rapor rolünde. Aktör olarak `session_user` **ve** `current_user` birlikte saklanır (biri bağlantıyı, diğeri üstlenilen rolü söyler). İzin işlemsel olduğu unutulmaz: başarısız denemeler bu kanala düşmez.

---

### 11. MİNİ PROJE

**"Kiracı sağlık karnesi" — tek sayfalık yönetici raporu ve onun tuning'i.**

Teslim edilecekler:

1. **Rapor sorgusu.** Kiracı başına tek satır: toplam ticket · açık ticket · son 30 günde açılan · çözülenlerin p50/p90 süresi · en yoğun etiket (recursive rollup ile, üst kategori adıyla) · aktif ajan sayısı. En az bir recursive CTE, en az bir window fonksiyonu, en az beş tablo. Fan-out'a düşme.
2. **Doğrulama.** Rapordaki en az iki sayıyı **bağımsız ikinci bir sorguyla** yeniden hesapla ve eşitliği göster (Örnek 2b ve Örnek 7'de yapıldığı gibi; ya da [M08](M08_normalizasyon.md)'in iki yönlü `EXCEPT`'i ile).
3. **Tuning turu.** Raporu ölç, en pahalı düğümü bul, tek bir müdahale yap, yeniden ölç. Müdahalen index olmayabilir — sorguyu yeniden yazmak da geçerli bir cevaptır (Örnek 9).
4. **Güvenlik.** Raporu `m18_rapor` rolüyle, RLS altında çalıştır. Rapor rolü hangi kiracıları görmeli? Tek kiracı mı, hepsi mi? Kararını ver ve **politikayla uygula**, uygulama filtresiyle değil.
5. **Rapor satırı.** §9.1 biçiminde tek satır: sorgu · önce · sonra · kazanç · müdahale · bedel.

Başarı ölçütü: rapordaki her sayının ya doğrudan ölçülmüş ya da bağımsız olarak doğrulanmış olması; ve her performans iddiasının **üçer koşum bandı** taşıması.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M18b](../cevaplar/M18b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Bu sorgu neden yanlış sayı üretiyor?**
   `SELECT p.ad, count(*) FROM ticket t JOIN proje p ON ... LEFT JOIN yorum y ON y.ticket_id=t.id LEFT JOIN atama a ON a.ticket_id=t.id GROUP BY p.ad`
   Sayının kaç katına çıktığını **ölç**, sonra `atama`'yı kaldırdığında sonucun değişip değişmediğini açıkla. (İpucu: iki çocuk tablonun kardinalitesini ayrı ayrı ölç.)

2. **İki index, tek tablo.** `(kiraci_id, durum, acilis DESC)` ve `(kiraci_id, acilis DESC)` mevcut. Aşağıdaki iki sorgudan hangisi hangisini seçer ve **neden**? Tahminini yaz, sonra `EXPLAIN` ile doğrula.
   (a) `WHERE kiraci_id=2 AND durum='kapandi' ORDER BY acilis DESC LIMIT 10`
   (b) `WHERE kiraci_id=2 AND durum IN ('acik','islemde') ORDER BY acilis DESC LIMIT 10`

3. **Bu `EXPLAIN` çıktısında sorgu 0.02 ms sürmüş görünüyor ama gerçek süre 16.9 ms.** Fark nerede ve nasıl bulunur? Aynı durumu kendi kurduğun bir tabloda **yeniden üret**.

4. **Hatayı bul ve düzelt.** Aşağıdaki politika bir bağlantı havuzunda iki farklı biçimde arızalanır. İkisini de üret ve düzelt:
   ```sql
   CREATE POLICY p ON ticket USING (kiraci_id = current_setting('app.kiraci')::int);
   ```
   (İpucu: birincisi kimlik hiç atanmadığında, ikincisi `SET LOCAL` bir işlemden sonra.)

5. **İki ajan aynı ticket'ın durumunu aynı anda değiştiriyor; hiçbir kısıt ihlal edilmiyor, hata yok, son durum geçerli.** Yine de rapor yanlış. Neyin yanlış olduğunu bir sorguyla **kanıtla** ve düzeltilmiş sürümün 3 koşumda da doğru olduğunu göster.

6. **Denetim trigger'ını `SECURITY DEFINER` yapmak neden günlüğü işe yaramaz hâle getirir?** Cevabını çalıştırarak kanıtla; sonra aynı korumayı (`m18_app` günlüğü silemesin) trigger'ı `SECURITY DEFINER` yapmadan sağla.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Fan-out'a düşmeden 5+ tablolu analitik sorgu yazarım | ☐ Evet ☐ Hayır | Örnek 2b · SV3 |
| `percentile_cont`, window ve recursive CTE'yi doğru bağlamda seçerim | ☐ Evet ☐ Hayır | Örnek 3, 5, 7 |
| Bir metriğin düz çıkmasının "veri" mi "gerçek" mi olduğunu ayırırım | ☐ Evet ☐ Hayır | Örnek 4 |
| Darboğazın index'lenebilir olup olmadığına karar veririm | ☐ Evet ☐ Hayır | Örnek 8–9 |
| Gereksiz işi silerek index'ten büyük kazanç elde ederim | ☐ Evet ☐ Hayır | Örnek 9: 117→52 ms |
| Kompozit index sırasını sorgu şekline göre seçerim | ☐ Evet ☐ Hayır | Örnek 11 · SV2 |
| `Trigger for constraint` satırlarını okur, index'siz FK avlarım | ☐ Evet ☐ Hayır | Örnek 12–13 |
| Bir index'in yazma cezasını ölçer, net kazancı tartarım | ☐ Evet ☐ Hayır | Örnek 14 |
| `SKIP LOCKED` ile çalışan bir kuyruk kurar, verimini ölçerim | ☐ Evet ☐ Hayır | Örnek 15–16 |
| Denetim izini bozmayan atomik durum geçişi yazarım | ☐ Evet ☐ Hayır | Örnek 17 |
| Çok kiracılı RLS'i superuser olmayan rolle kurar ve doğrularım | ☐ Evet ☐ Hayır | Örnek 18–20 |
| RLS'in plan maliyetini ölçer, politika sütununu indekslerim | ☐ Evet ☐ Hayır | Örnek 21 |
| Injection-safe dinamik arama yazarım (değer/tanımlayıcı ayrımı) | ☐ Evet ☐ Hayır | Örnek 22 |
| Kurcalanamaz denetim günlüğü kurarım | ☐ Evet ☐ Hayır | Örnek 23 |
| Ölçüm bantlı bir optimizasyon raporu yazarım | ☐ Evet ☐ Hayır | §9 · SV4 |

---

### 14. ÖZET KART

```
M18b — CAPSTONE II: ANALİTİK · TUNING · CONCURRENCY · GÜVENLİK
──────────────────────────────────────────────────────────────
Temel Kavram     : Sözdizimi değil YARGI — hangi aracı hangi
                   gerekçeyle ve hangi sırayla kullanacağın.
Anahtar Sözdizimi:
  percentile_cont(0.9) WITHIN GROUP (ORDER BY x)
  WITH RECURSIVE soy AS (... UNION ALL ...)          -- closure
  CREATE INDEX ... (a) INCLUDE (b,c) WHERE <kosul>   -- kısmi+covering
  ... ORDER BY <sıra> LIMIT 1 FOR UPDATE SKIP LOCKED
  CREATE POLICY p ON t USING (k = nullif(current_setting('app.k',true),'')::int)
  format('... ORDER BY %I', <beyaz liste>) USING <deger>
Altın Kural      : Ölç → darboğazı ADLANDIR → TEK değişiklik →
                   yeniden ölç. Ölçmeden index ekleme; index
                   eklemeden önce yazma cezasını da ölç.
Tuzak            : Plan ağacında görünmeyen maliyet — index'siz
                   FK ve trigger'lar `Trigger ...` satırındadır
                   (16.891 ms'nin 16.66'sı orada gizliydi).
──────────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- PostgreSQL 17 — *Aggregate Functions: Ordered-Set*: https://www.postgresql.org/docs/17/functions-aggregate.html
- PostgreSQL 17 — *WITH Queries (Common Table Expressions)*: https://www.postgresql.org/docs/17/queries-with.html
- PostgreSQL 17 — *Partial Indexes* / *Index-Only Scans and Covering Indexes*: https://www.postgresql.org/docs/17/indexes-partial.html · https://www.postgresql.org/docs/17/indexes-index-only-scans.html
- PostgreSQL 17 — *Using EXPLAIN*: https://www.postgresql.org/docs/17/using-explain.html
- PostgreSQL 17 — *SELECT: The Locking Clause* (`FOR UPDATE`, `SKIP LOCKED`): https://www.postgresql.org/docs/17/sql-select.html#SQL-FOR-UPDATE-SHARE
- PostgreSQL 17 — *Row Security Policies*: https://www.postgresql.org/docs/17/ddl-rowsecurity.html
- PostgreSQL 17 — *CREATE POLICY*: https://www.postgresql.org/docs/17/sql-createpolicy.html
- PostgreSQL 17 — *PL/pgSQL: Transaction Management* (prosedürde `COMMIT` kısıtları): https://www.postgresql.org/docs/17/plpgsql-transactions.html
- PostgreSQL 17 — *Writing a Procedure or Function: Security* (`SECURITY DEFINER`, `search_path`): https://www.postgresql.org/docs/17/sql-createfunction.html
- PostgreSQL 17 — *Routine Vacuuming* (şişme, `VACUUM` vs `VACUUM FULL`): https://www.postgresql.org/docs/17/routine-vacuuming.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Capstone burada bitiyor: [M18a](M18a_capstone_tasarim.md) veritabanını **kurdu**, [M18b](M18b_capstone_analitik_tuning.md) onu **kullandı, ölçtü, hızlandırdı ve korudu**. Müfredatın yedi başarı ölçütünün ([Çalışma Kuralları](../CALISMA_KURALLARI.md#başarı-ölçütleri)) tamamı artık ölçülmüş bir kanıta bağlı.

Geriye üç karşılaştırma sub-modülü kalıyor ve her biri bu modülün **açıkça ölçmediği** bir sınırı devralıyor:

| Devredilen | Kime | Neden burada ölçülmedi |
|---|---|---|
| PG ↔ MySQL window fonksiyonu farkları (`GROUPS`, `EXCLUDE`, çerçeve semantiği) | **[CMP-01](CMP01_window_functions_farklari.md)** | Capstone tek motorlu referans uygulama olarak ilan edildi ([M18a](M18a_capstone_tasarim.md)); [M12](M12_window_functions.md) temel farkı zaten ölçtü |
| PG ↔ MySQL izolasyon/MVCC farkları; InnoDB gap lock'un kuyruk desenine etkisi | **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)** | Örnek 15–16 yalnız PG'de ölçüldü; MySQL'de `SKIP LOCKED` var ama gap lock davranışı farklı ([M14](M14_kilitler_deadlock.md)) |
| PG ↔ MySQL `EXPLAIN` biçimleri ve index davranışı; MySQL'de FK child index'inin otomatik olması | **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)** | Örnek 12–13'ün tezi PG'ye özgüdür; MySQL aynı eksiği hiç üretmez |

Ayrıca bu modülün kendi **kapatılmamış** halkaları CMP'lere değil, gerçek üretim pratiğine bakıyor: `pg_stat_statements` ve `auto_explain` ile darboğaz avının **otomatikleştirilmesi** ([M17](M17_performans_tuning.md)'de desen olarak anıldı, burada da koşturulmadı), ve tüm ölçümlerin shared buffer içinde yapılmış olması — gerçek diskte kazançların büyümesi bir **çıkarımdır**, ölçüm değildir.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M18a — Capstone I — Domain Tasarımı](M18a_capstone_tasarim.md)

### 🗂️ Aynı Faz: Faz-3 Proje
- [M18a — Capstone I — Domain Tasarımı](M18a_capstone_tasarim.md)

### 💡 Temel Kavramlar
- `analitik-sorgu`
- `optimizasyon-raporu`
- `SKIP LOCKED`
- `writable-CTE`
- `denormalizasyon-trigger`
- `RLS-politika`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
