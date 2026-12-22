---
id: CMP-03b
title: "CMP-03b: Index'in İkinci Yüzü ⭐ MÜFREDAT SONU"
subtitle: "Kilit Hacmi, Materialize, LATERAL Top-N, Sort+Window"
phase: "CMP Karşılaştırma"
difficulty: uzman
motors: [postgresql, mysql, sqlite]
tags:
  - karşılaştırma
  - postgresql
  - mysql
  - kilit-hacmi
  - materialize
  - lateral
  - müfredat-sonu
prereqs: ["[[CMP03a_plan_dili_fiziksel_yerlesim|CMP-03a]]", "[[CMP02_izolasyon_mvcc_farklari|CMP-02]]", "[[CMP01_window_functions_farklari|CMP-01]]", "[[M14_kilitler_deadlock|M14]]", "[[M06b_set_lateral|M06b]]", "[[M12_window_functions|M12]]"]
next: []
kavramlar: ["index-kilit-hacmi", "gap-lock-index", "Materialize-türetilmiş-tablo", "LATERAL-top-N", "Sort-window", "tmp_table_size", "temptable_max_ram"]
ozet: "⭐ Müfredatın kapanış modülü. 'Diske taşma yavaşlatıyor' çıkarımı kontrol deneyiyle çürütüldü. Yedi başarı ölçütü modüllere haritalandı."
type: modül
---

# MODÜL [CMP-03b](CMP03b_indexin_ikinci_yuzu.md): INDEX'İN İKİNCİ YÜZÜ — PostgreSQL vs MySQL
## Faz: Uzmanlık (Karşılaştırma) | Motor: PostgreSQL 17 · MySQL 8.4 · SQLite 3.52 (kontrast) | Süre: ~3 saat
### ⭐ MÜFREDATIN SON MODÜLÜ

---

### META
- **Bağımlılık:** [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md) (planın dili), [CMP-02](CMP02_izolasyon_mvcc_farklari.md) (kilitler), [CMP-01](CMP01_window_functions_farklari.md) (window), [M14](M14_kilitler_deadlock.md) (kilit modları), [M06b](M06b_set_lateral.md) (`LATERAL`), [M12](M12_window_functions.md) (window)
- **Sonraki:** YOK — müfredat burada kapanıyor (§16'da kapanış haritası)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/cmp03b.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** kilit hacmi, next-key lock kapsamı, birleştirilebilirlik (mergeability), `Materialize`, `TempTable` motoru, `temptable_max_ram`, window sıralaması, `LATERAL` top-N

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** InnoDB'nin **taradığı** satırları kilitlediğini, PG'nin **güncellediği** satırları kilitlediğini; MySQL 8.4'te iki geçici tablo sınırı olduğunu (`tmp_table_size` tek tablo için, `temptable_max_ram` toplam RAM için) ve diske düşmenin `Created_tmp_disk_tables` ile ölçüldüğünü.
- **Anlar:** Bir index'in yalnız hızı değil **eşzamanlılığı** da değiştirdiğini — ve bunun neden yalnız InnoDB'de geçerli olduğunu.
- **Uygular:** Bir üretim yavaşlığının kaynağını "diske dökülme" sanmak yerine **sayaçla** doğrular; `LATERAL` ve `ROW_NUMBER` arasında motor-farkına göre seçim yapar.
- **Analiz eder:** Bir türetilmiş tablonun neden maddeleştiğini (birleştirilebilirlik) ve maddeleşmenin bedelini plandan okur.
- **Değerlendirir:** Bir çıkarımın (ölçülmemiş iddianın) doğru olup olmadığını **kontrol deneyiyle** sınar ve gerekirse önceki bir modülün iddiasını düzeltir.
- **Yeni durumda üretir:** İki motorda da öngörülebilir davranan bir kuyruk/raporlama deseni tasarlar.

---

### 2. NEDEN BU MODÜL VAR?

[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md) index'in **plana** ne yaptığını gösterdi. Bu modül index'in geri kalan iki yüzünü gösteriyor: **kilide** ve **yürütme yapısına** ne yaptığını.

İkisi de "index = hız" indirgemesinin dışında kalır ve ikisi de üretimde pahalıya patlar:

Bir ekip MySQL'de bir toplu güncelleme işi yazıyor — günde bir kez, dört satırı değiştiriyor, milisaniyeler sürüyor. Ama o iş koştuğu anda ilgisiz siparişler `ERROR 1205` almaya başlıyor. Sorgu dört satır güncelliyor; kilitlediği satır sayısı **yirmi bir**. Aradaki fark bir index.

Ve bu modülün ikinci işi daha kişisel: **[CMP-01](CMP01_window_functions_farklari.md)'de yazdığım bir çıkarımın yanlış olduğunu göstermek.** Orada MySQL'in geçici tablosunun 16 MB'lık `tmp_table_size` yüzünden diske taştığını *çıkarım olarak* etiketleyip bu modüle devretmiştim. Devir işe yaradı: diske taşma yavaşlığı açıklamıyor. Yolda bu modül de bir hata yaptı (yanlış sayaçla ölçtü) ve o hata §5 C'de açıkça düzeltildi. Bir eğitimin kendi iddiasını nasıl geri alacağı da öğretilmesi gereken bir şeydir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

**Kilit hacmi, erişim yolunun bir fonksiyonudur — ama yalnız bir motorda.**

Bir `UPDATE ... WHERE kosul` iki iş yapar: eşleşen satırları **bulur** ve onları **değiştirir**. Kilitlemenin hangisine bağlandığı bir tasarım kararıdır:

- **InnoDB** kilidi **bulma** aşamasına bağlar. Tarama sırasında dokunduğu her index kaydını kilitler — eşleşmese bile. Sebep, izolasyon garantisinin **kilit tabanlı** olmasıdır ([CMP-02](CMP02_izolasyon_mvcc_farklari.md)): tarama yolundaki bir satır sonradan değişip predicate'e girerse tutarlılık bozulurdu, o yüzden yol boyunca ne varsa kilitlenir. Sonuç: **index tarama yolunu daraltır, dolayısıyla kilidi de daraltır.**
- **PostgreSQL** kilidi **değiştirme** aşamasına bağlar. Satır kilidi satırın `xmax` alanında yaşar ([M14](M14_kilitler_deadlock.md)) ve yalnız gerçekten güncellenen satıra yazılır. Tarama tüm tabloyu gezse bile kilitlenen satır sayısı değişmez. Sebep: PG tutarlılığı **snapshot** ile sağlar, kilitle değil. Sonuç: **index hızı değiştirir, kilit hacmini değiştirmez.**

**İkinci eksen: bir ara sonucu akıtmak mı, yazmak mı?**

Bir alt sorgu/türetilmiş tablo iki şekilde işlenebilir: dış sorguyla **birleştirilip** (merge/flatten) tek plan hâline getirilir, ya da ayrıca hesaplanıp bir yere **yazılır** (materialize). Birleştirme her zaman mümkün değildir — `GROUP BY`, window, `DISTINCT`, `LIMIT` gibi öğeler alt sorgunun sonucunu "bir bütün olarak" tanımlar ve dışarıdaki koşullarla karıştırılamaz ([M07](M07_cte.md)'nin CTE fence tartışmasının aynısı).

Birleştirilemediğinde iki motor **farklı** davranır: PG ara sonucu **akıtır** (pipeline — üreten düğüm tükettiği anda tüketen düğüme verir), MySQL geçici bir tabloya **yazıp geri okur**. Bu, satır sayısı büyüdükçe ölçülebilir bir bedel üretir.

**Anahtar sezgi:** Index bir hız ayarı değil, bir **erişim yolu** tanımıdır. Erişim yolu neyi belirliyorsa index onu değiştirir — InnoDB'de bu listeye **kilit** de dâhildir, PostgreSQL'de değildir.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
Standart ne kilit granülaritesini, ne geçici tablo stratejisini, ne de alt sorgu birleştirmeyi tanımlar. Standart yalnız **izolasyon seviyelerinin izin verdiği anomalileri** belirtir ([CMP-02](CMP02_izolasyon_mvcc_farklari.md) §4.1); "aynı garantiyi kilitle mi snapshot'la mı sağlayacaksın" motorun kararıdır. Bu modülün ölçtüğü her şey **uygulama detayıdır** — ve tam olarak bu yüzden taşımada kırılır.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- Satır kilidi `xmax`'ta; `pg_locks` yalnız tablo düzeyi kilit gösterir ([M14](M14_kilitler_deadlock.md)).
- `UPDATE` **eşleşen** satırları kilitler; tarama yolu kilit hacmini **etkilemez**.
- Türetilmiş tablo birleştirilemezse **akıtılır** (`Materialize` düğümü yalnız gerektiğinde — ör. `Nested Loop`'ta iç tarafın yeniden kullanımı için).
- Geçici veri `work_mem`'i aşarsa diske döker; plan bunu `Sort Method: external merge  Disk: N kB` ve `Buffers: temp read/written` ile **açıkça** raporlar.
- Index'in verdiği sıralama hem düz `ORDER BY`'da hem **window** `ORDER BY`'ında kullanılır (`Sort` düğümü kalkar).
- `LATERAL` alt sorgusunda `LIMIT`, index taramasının **üstünde** durur → tarama N satırda **durur**.

#### 4.3 MySQL Davranışı [MySQL]
- Satır kilitleri `performance_schema.data_locks`'ta **değeriyle** görünür ([CMP-02](CMP02_izolasyon_mvcc_farklari.md)).
- `UPDATE` **taradığı** her kaydı kilitler; index tarama yolunu daraltır → **kilit hacmi düşer**.
- Birleştirilemeyen türetilmiş tablo **maddeleştirilir** (`Materialize` + `Table scan on <ad>`).
- İç geçici tablo motoru varsayılan **`TempTable`**. İki sınır var: **`tmp_table_size`** her bir bellek içi geçici tablonun azami boyutudur (oturum düzeyinde ayarlanabilir, varsayılan 16 MB). **`temptable_max_ram`** motorun toplam RAM'idir (**GLOBAL**; 8.4'te varsayılan sunucu belleğinin %3'ü, en az 1 GB, en çok 4 GB). Biri aşılınca, `temptable_max_mmap`=0 (varsayılan) olduğu için tablo **InnoDB disk geçici tablosuna** çevrilir ve `Created_tmp_disk_tables` sayacında görünür. `memory/temptable/physical_disk` yalnız mmap taşmasını sayar.
- Index sıralaması düz `ORDER BY`'da kullanılır, **window `ORDER BY`'ında kullanılmaz** (§5 D).
- `LATERAL` (8.0.14+) çalışır ama alt sorgu **dış satır başına maddeleştirilir** ve `LIMIT` index taramasını **durdurmaz**.

#### 4.4 SQLite Davranışı [SQLite] — kontrast
Bu modülün üç ekseninden ikisi SQLite'ta **yoktur**:
```
sqlite> SELECT 1 FROM kullanicilar k, LATERAL (SELECT 1) x;
Parse error near line 1: near "SELECT": syntax error
sqlite> SELECT 1 FROM kullanicilar WHERE id=1 FOR UPDATE;
Parse error near line 1: near "FOR": syntax error
```
`LATERAL` yok ([M06b](M06b_set_lateral.md)), satır kilidi yok — tek yazıcı ([M14](M14_kilitler_deadlock.md)/[CMP-02](CMP02_izolasyon_mvcc_farklari.md)). Ama üçüncü eksende **PG'nin tarafında**:
```
sqlite> EXPLAIN QUERY PLAN SELECT max(s) FROM (SELECT kullanici_id, sum(toplam_tutar) s FROM siparisler GROUP BY kullanici_id) d;
QUERY PLAN
|--CO-ROUTINE d
|  |--SCAN siparisler
|  `--USE TEMP B-TREE FOR GROUP BY
`--SEARCH d
```
`CO-ROUTINE` = ara sonuç **akıtılıyor**, geçici tabloya yazılmıyor. Maddeleştirme bu üçlüde **yalnız MySQL'e özgü**.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

**Tezgahlar — iki motorda simetrik** (`test_cmp03b`), veri **formülle** üretildi ([CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md) kuralı):

```sql
stok    (id PK, urun, depo, adet)              --     20 satir · 5 depo × 4 satir · ELLE DOGRULANABILIR
musteri (id PK, ad, sehir_id)                  -- 200 000 satir
siparis (id PK, musteri_id, tutar, tarih)      -- 1 000 000 satir
gun     (tarih PK)                             --    730 satir  (grup basina ~1369 siparis)
```

**PostgreSQL kurulumu:** `psql -d sql_egitim -f seed/tezgah/cmp03b.sql`, sonra `SET search_path = test_cmp03b, egitim, public;`.

Özdeşlik doğrulaması:
```
PG   : 1000000 | 574435000.00 | 10.00 | 1138.87
MySQL: 1000000 | 574435000.00 | 10.00 | 1138.87
```
```
 depo | count | sum        (iki motorda da ayni)
    1 |     4 | 340
    2 |     4 | 380
    3 |     4 | 420
    4 |     4 | 460
    5 |     4 | 500
```

---

#### BÖLÜM A — ★ INDEX'İN KİLİT HACMİNE ETKİSİ ([CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin son borcu)

**Deney:** Oturum A, `depo = 3` olan **4 satırı** günceller ve işlemi açık tutar. Oturum B, `depo = 3` ile **hiç ilgisi olmayan** bir satırı (`id = 1`, `depo = 1`) günceller. B geçebilmeli mi?

> **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin kuralı uygulandı:** A **8 saniye** tutuyor, B'nin timeout'u **3 saniye**. Tutucu süre timeout'un belirgin üstünde; aksi hâlde sonuç yazı-tura olur ve yanlış negatif üretir.

##### A.1 MySQL — `depo` **indekssiz**

```sql
-- Oturum A
START TRANSACTION; UPDATE stok SET adet=adet+1 WHERE depo=3; SELECT SLEEP(8); COMMIT;
-- Oturum B (2 sn sonra)
SET SESSION innodb_lock_wait_timeout=3;
START TRANSACTION; UPDATE stok SET adet=adet+1 WHERE id=1; COMMIT;
```

**A tutarken `performance_schema.data_locks`:**
```
+-----------+-----------+------+
| lock_type | lock_mode | adet |
+-----------+-----------+------+
| RECORD    | X         |   21 |
| TABLE     | IX        |    1 |
+-----------+-----------+------+
```

**Oturum B:**
```
ERROR 1205 (HY000): Lock wait timeout exceeded; try restarting transaction
```

**Yorum:** 4 satır güncelleyen bir `UPDATE`, **21 kayıt kilidi** aldı — tablodaki 20 satırın tamamı artı `supremum` sözde-kaydı. `depo` indekssiz olduğu için InnoDB birincil anahtar üzerinde tam tarama yaptı ve **dokunduğu her kaydı** kilitledi. Sonuç: `depo=1` olan bir satırı güncellemek isteyen tamamen ilgisiz bir işlem **bloke oldu**.

##### A.2 MySQL — `depo` **indexli**

```sql
CREATE INDEX ix_stok_depo ON stok (depo);
```

**Aynı deney, A tutarken:**
```
+-----------+---------------+------+
| lock_type | lock_mode     | adet |
+-----------+---------------+------+
| RECORD    | X             |    4 |
| RECORD    | X,GAP         |    1 |
| RECORD    | X,REC_NOT_GAP |    4 |
| TABLE     | IX            |    1 |
+-----------+---------------+------+
```
**Oturum B: `B BASARILI`**

**Yorum:** Kayıt kilidi **21 → 9**. Ve asıl önemli olan sayı değil **kapsam**: kilitler artık `ix_stok_depo` üzerinde `depo=3` aralığında yoğunlaşıyor (`X` next-key ×4, `X,GAP` ×1) artı birincil anahtarda gerçekten değişen 4 satır (`X,REC_NOT_GAP` — [CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin okuma anahtarı: `REC_NOT_GAP` = yalnız kayıt, boşluk değil). `depo=1` olan satır kilit kümesinin **dışında** kaldı ve B geçti.

**Aynı SQL. Aynı izolasyon seviyesi. Aynı 4 satır güncellendi. Tek fark bir index — ve o index bir *eşzamanlılık* farkı üretti, bir hız farkı değil.**

##### A.3 PostgreSQL — aynı deney, iki kez

```sql
-- Oturum A
BEGIN; UPDATE stok SET adet=adet+1 WHERE depo=3; SELECT pg_sleep(8); ROLLBACK;
-- Oturum B
SET lock_timeout='3s'; UPDATE stok SET adet=adet+1 WHERE id=1;
```

**A tutarken `pg_locks` (`stok` üzerinde), `depo` indekssiz:**
```
 locktype |       mode       | count 
----------+------------------+-------
 relation | RowExclusiveLock |     1
(1 row)
```
**Oturum B: `UPDATE 1`** — anında geçti.

**İtiraz:** "PG belki de tüm tabloyu taramadı." Planı okuyalım:
```
 Update on stok  (cost=0.00..1.26 rows=0 width=0) (actual time=0.034..0.034 rows=0 loops=1)
   ->  Seq Scan on stok  (cost=0.00..1.26 rows=4 width=10) (actual time=0.010..0.011 rows=4 loops=1)
         Filter: (depo = 3)
         Rows Removed by Filter: 16
 Execution Time: 0.087 ms
```

**`Rows Removed by Filter: 16`** — PG de 20 satırın **hepsini gördü**, 16'sını eledi, 4'ünü güncelledi. Yani tarama yolu InnoDB'ninkiyle **aynıydı**; kilit hacmi farklıydı.

`ix_stok_depo` PG'ye de eklenip deney tekrarlandı: **B yine `UPDATE 1`.** Index PG'de kilit davranışını **değiştirmedi**.

##### A.4 Sonuç tablosu

| | `depo` indekssiz | `depo` indexli |
|---|---|---|
| **MySQL** kayıt kilidi | **21** | **9** |
| **MySQL** ilgisiz satır (B) | ❌ `ERROR 1205` | ✅ geçti |
| **PG** satır kilidi görünürlüğü | `pg_locks`'ta **yok** (xmax'ta, [M14](M14_kilitler_deadlock.md)) | aynı |
| **PG** ilgisiz satır (B) | ✅ `UPDATE 1` | ✅ `UPDATE 1` |

> **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin defteri kapandı.** O modül Bölüm F'de "index kilit hacmini de değiştirir" demiş ama **ölçmemişti**. Ölçüldü: değiştiriyor — ve yalnız InnoDB'de.
>
> **Üretim anlamı:** MySQL'de `WHERE` sütunu indexsiz olan **her** `UPDATE`/`DELETE` bir eşzamanlılık bombasıdır; satır sayısı değil **tablo boyutu** kadar kilit alır. PG'de aynı sorgu yalnız yavaştır. Bu, MySQL'den PG'ye geçen ekiplerin "eşzamanlılık sorunlarımız kayboldu" gözleminin ve ters yöndeki sürprizin kaynağıdır.

---

#### BÖLÜM B — MADDELEŞTİRME: MESELE BİRLEŞTİRİLEBİLİRLİK ([CMP-01](CMP01_window_functions_farklari.md)'in borcu)

[CMP-01](CMP01_window_functions_farklari.md) MySQL'in window sorgusunda türetilmiş tabloyu `Materialize` ettiğini ölçmüş, "bu window'a mı özgü, genel mi?" sorusunu açık bırakmıştı.

##### B.1 Birleştirilebilir türetilmiş tablo (yalnız filtre)

```sql
SELECT max(t) FROM (SELECT tutar AS t FROM siparis WHERE tutar > 1100) d;   -- iki motorda da 1138.87
```

**PostgreSQL:**
```
 Finalize Aggregate  (cost=12615.02..12615.03 rows=1 width=32) (actual time=26.170..28.215 rows=1 loops=1)
   ->  Gather  (cost=12614.80..12615.01 rows=2 width=32) (actual time=26.032..28.209 rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate  (cost=11614.80..11614.81 rows=1 width=32) (actual time=23.121..23.122 rows=1 loops=3)
               ->  Parallel Seq Scan on siparis  (cost=0.00..11578.33 rows=14588 width=6) (actual time=0.076..22.423 rows=11667 loops=3)
                     Filter: (tutar > '1100'::numeric)
                     Rows Removed by Filter: 321667
 Execution Time: 28.259 ms
```

**MySQL:**
```
-> Aggregate: max(siparis.tutar)  (cost=123124 rows=1) (actual time=886..886 rows=1 loops=1)
    -> Filter: (siparis.tutar > 1100.00)  (cost=93601 rows=295237) (actual time=15.5..884 rows=35000 loops=1)
        -> Table scan on siparis  (cost=93601 rows=885800) (actual time=15.4..839 rows=1e+6 loops=1)
```

**İki planda da `d` adı geçmiyor, `Materialize` yok.** İkisi de türetilmiş tabloyu **düzleştirdi**.

##### B.2 Birleştirilemeyen türetilmiş tablo (`GROUP BY`)

```sql
SELECT max(s) FROM (SELECT musteri_id, sum(tutar) s FROM siparis GROUP BY musteri_id) d;   -- iki motorda da 5694.35
```

**PostgreSQL:**
```
 Aggregate  (cost=55318.07..55318.08 rows=1 width=32) (actual time=268.490..268.491 rows=1 loops=1)
   Buffers: shared hit=1000000 read=1421
   ->  GroupAggregate  (cost=0.42..52879.70 rows=195070 width=36) (actual time=1.098..260.105 rows=200000 loops=1)
         Group Key: siparis.musteri_id
         Buffers: shared hit=1000000 read=1421
         ->  Index Scan using ix_siparis_musteri on siparis  (cost=0.42..45441.32 rows=1000000 width=10) (actual time=1.065..159.848 rows=1000000 loops=1)
               Buffers: shared hit=1000000 read=1421
 Execution Time: 268.544 ms
```

**MySQL:**
```
-> Aggregate: max(d.s)  (cost=222659..222659 rows=1) (actual time=1335..1335 rows=1 loops=1)
    -> Table scan on d  (cost=200254..202746 rows=199139) (actual time=1316..1327 rows=200000 loops=1)
        -> Materialize  (cost=200254..200254 rows=199139) (actual time=1316..1316 rows=200000 loops=1)
            -> Group aggregate: sum(siparis.tutar)  (cost=180340 rows=199139) (actual time=15.1..1297 rows=200000 loops=1)
                -> Index scan on siparis using ix_siparis_musteri  (cost=91760 rows=885800) (actual time=15.1..1237 rows=1e+6 loops=1)
```

**Plan Yorumu:** PG'de `GroupAggregate` çıktısı doğrudan üstteki `Aggregate`'e **akıyor** — arada hiçbir depolama düğümü yok. MySQL 200 000 satırı geçici tabloya **yazıp geri okuyor** (`Materialize` → `Table scan on d`).

**Süre bantları (üçer koşum):** PG **225.863 – 228.073 ms** · MySQL **1459 – 1529 ms** (~6.5×).

**Cevap:** `Materialize` **window'a özgü değil.** MySQL'in birleştirilemeyen her türetilmiş tabloya uyguladığı genel davranış. [CMP-01](CMP01_window_functions_farklari.md)'in gözlemi genelleşiyor — ve SQLite bu eksende **PG'nin tarafında** (`CO-ROUTINE`, §4.4).

---

#### BÖLÜM C — ★ [CMP-01](CMP01_window_functions_farklari.md)'İN ÇIKARIMI YANLIŞTI

[CMP-01](CMP01_window_functions_farklari.md) §9'daki farkı açıklamak için akla ilk gelen cümle şuydu:

> *"Mutlak farkın büyüklüğü bu tezgaha ve yapılandırmaya özgüdür — 200 000 bölüm ve 16 MB `tmp_table_size` ile ara tablo diske taşıyor."*

Ve bunu ölçmediğim için açıkça **çıkarım** olarak işaretleyip CMP-03'e bırakmıştım. Şimdi ölçelim.

##### C.1 İlgili ayarlar — ve ilk sürpriz

```
+-----------+----------------+-------------------+----------+
| motor     | tmp_table_size | temptable_max_ram | max_mmap |
+-----------+----------------+-------------------+----------+
| TempTable |       16777216 |        1073741824 |        0 |
+-----------+----------------+-------------------+----------+
```

MySQL 8.4'te iç geçici tablo motorunun varsayılanı **`TempTable`**'dır. Burada **iki ayrı sınır** var ve ikisi de devrededir (MySQL 8.4 Reference Manual, "Internal Temporary Table Use in MySQL"):

- **`tmp_table_size`** (oturum düzeyinde ayarlanabilir, varsayılan 16 MB): `TempTable` ile oluşturulan **her bir** bellek içi geçici tablonun azami boyutu. Aşılınca o tablo **InnoDB disk geçici tablosuna** çevrilir.
- **`temptable_max_ram`** (yalnız GLOBAL; 8.4'te varsayılan sunucu belleğinin %3'ü, en az 1 GB, en çok 4 GB; burada 1 GB): `TempTable` motorunun **tüm tablolar için toplam** RAM sınırı. Aşılınca taşma, `temptable_max_mmap = 0` olduğu için InnoDB disk geçici tablolarına gider.

Yani suçladığım 16 MB **devredeydi**; tek başına bir sorgunun ara tablosu 16 MB'ı geçerse diske çevrilir. Soru, bu sorguda geçip geçmediği ve geçmesinin süreyi etkileyip etkilemediği.

##### C.2 Ölçüm: diske düştü mü?

```sql
SELECT event_name, COUNT_ALLOC, SUM_NUMBER_OF_BYTES_ALLOC, HIGH_NUMBER_OF_BYTES_USED
FROM performance_schema.memory_summary_global_by_event_name WHERE event_name LIKE '%temptable%';
```

**Sorgudan ÖNCE:**
```
| memory/temptable/physical_disk |           0 |                         0 |                         0 |
| memory/temptable/physical_ram  |         348 |                1721772928 |                  50332000 |
```
**200 000 satır maddeleştiren sorgudan SONRA:**
```
| memory/temptable/physical_disk |           0 |                         0 |                         0 |
| memory/temptable/physical_ram  |         352 |                1730161664 |                  50332000 |
```

**`physical_disk` sıfır, RAM tahsisi ~8 MB arttı** (`1730161664 − 1721772928 = 8 388 736`).

> **⚠️ Bu ölçüm soruyu cevaplamıyor — yanlış sayaç.** `memory/temptable/physical_disk` yalnız `TempTable`'ın **bellek eşlemeli (mmap) taşma dosyalarını** sayar. Bu yapılandırmada mmap kapalı (`max_mmap = 0`); taşma ve `tmp_table_size` aşımı **InnoDB disk geçici tablosuna** dönüşüm olarak gerçekleşir ve bu sayaçta **hiçbir zaman** görünmez. Doğru sayaç `Created_tmp_disk_tables`'tır (§5 C.4). Dolayısıyla buradaki sıfır, "diske düşmedi" anlamına gelmez. Bu bölümün ilk sürümü bu hatayı yapmıştı; hatayı bırakıyoruz, çünkü kendisi de bir ders: **ölçtüğün sayacın neyi saydığını önce dokümandan doğrula.**

##### C.3 ★ Kontrol deneyi — `tmp_table_size` küçülünce ne olur?

Bir çıkarımı sınamak için suçlanan ayarı değiştirip **doğru sayacı** ölçmek gerekir ([CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin kuralı: farkın nereden geldiğini kontrol deneyiyle ayır). `tmp_table_size` oturum düzeyinde ayarlanabildiği için deney kolay:

```sql
SHOW SESSION STATUS LIKE 'Created_tmp_disk_tables';   -- önce
SET SESSION tmp_table_size = 65536;   -- 64 KB: sucladigim 16 MB'in 256'da BIRI
SELECT max(s) FROM (SELECT musteri_id, sum(tutar) s FROM siparis GROUP BY musteri_id) d;
SHOW SESSION STATUS LIKE 'Created_tmp_disk_tables';   -- sonra: delta > 0 ise diske çevrildi
SET SESSION tmp_table_size = DEFAULT;
```

**Beklenen (dokümana göre):** 200 000 gruplu ara tablo 64 KB'ı aşar, InnoDB disk geçici tablosuna çevrilir ve `Created_tmp_disk_tables` en az 1 artar. Sorgu sonucu (`5694.35`) değişmez; değişebilecek olan yalnız süredir.

> **Düzeltme notu:** Bu deneyin ilk sürümü `physical_disk` sayacına bakıp "64 KB'la bile diske düşmedi, `tmp_table_size` etkisiz" sonucuna varmıştı. Sayaç yanlış olduğu için o sonuç **geçersizdir** ve geri çekildi. Yukarıdaki deneyi kendi MySQL 8.4 kurulumunda `Created_tmp_disk_tables` deltasıyla çalıştır; asıl soru (diske düşmek süreyi değiştirir mi?) C.4'te cevaplanıyor.

##### C.4 Peki gerçekten diske düşürebilir miyiz?

```
mysql> SET SESSION temptable_max_ram = 1048576;
ERROR 1229 (HY000): Variable 'temptable_max_ram' is a GLOBAL variable and should be set with SET GLOBAL
```

GLOBAL olarak düşürüp ölçtük (**ölçüm sonrası orijinal değere geri alındı**). Doğru sayaç `Created_tmp_disk_tables`'tır — çünkü `temptable_max_mmap = 0` olduğunda taşma `TempTable`'ın kendi mmap dosyasına değil, **InnoDB disk geçici tablosuna** düşer:

| `temptable_max_ram` | `Created_tmp_disk_tables` deltası |
|---|---|
| 1 GB (varsayılan) | **0** |
| 2 MB | **1** |

**Mekanizma doğrulandı** — sınır gerçekten düşürülünce disk geçici tablosu oluşuyor. Peki bu ne kadar yavaşlatıyor?

| | Süre (üçer koşum) |
|---|---|
| `temptable_max_ram` = 2 MB (diske düşüyor) | 1473 – 1503 ms |
| `temptable_max_ram` = 1 GB (bellekte) | 1448 – 1562 ms |

**Bantlar örtüşüyor — ölçülebilir fark yok.**

##### C.5 Düzeltmenin tam metni

[CMP-01](CMP01_window_functions_farklari.md)'in çıkarımı şöyle düzeltilmeli:

1. **Mekanizma mümkündü.** `tmp_table_size` `TempTable` tablolarını da sınırlar; 16 MB'ı aşan bir ara tablo gerçekten InnoDB disk tablosuna çevrilir. CMP-01 koşumlarında bunun olup olmadığı **ölçülmedi** (C.2'deki sayaç yanlıştı). Bu nokta açık kalıyor.
2. **Ama açıklama olarak yanlış.** Diske düşme zorla sağlandığında (C.4, `Created_tmp_disk_tables` deltası 1) süre **ölçülebilir biçimde değişmedi**. Yani diske taşma olsa bile o yavaşlığı açıklamıyor.

Öyleyse MySQL'in o ~6.5× dezavantajı nereden geliyor? **Maddeleştirmenin kendisinden** (§5 B.2): 200 000 satırı yazıp geri okumaktan — diske değil, **belleğe** yazsa bile. Doğru açıklama "diske dökülüyor" değil, "**hiç yazmaması gerekmiyordu**".

> **★ Ders:** Bir yavaşlığı bir ayara bağlamadan önce (a) o ayarın **devrede olduğunu**, (b) sınırın **aşıldığını**, (c) aşmanın **fark yarattığını** ayrı ayrı ölç. Üçü de gerekli. Ve (d) her ölçümde **sayacın neyi saydığını** dokümandan doğrula: bu bölümün ilk sürümü (a) ve (b)'yi yanlış sayaçla "çürüttü"; doğru kalan tek kanıt (c) oldu. [CMP-01](CMP01_window_functions_farklari.md) üçünü de ölçmedi, ama iddiayı **çıkarım olarak etiketleyip devretti** — ve sistem kendi hatasını bir modül sonra yakaladı. Etiketlemeseydim yakalanmazdı.

---

#### BÖLÜM D — INDEX VE SIRALAMA: KAPSAMI DARALTMAK ([CMP-01](CMP01_window_functions_farklari.md)'in borcu)

[CMP-01](CMP01_window_functions_farklari.md) §5 E.2'de MySQL'in `(grup_id, skor)` index'ini okuduğu hâlde `Sort` düğümünü **kaldırmadığını** ölçmüştü. Soru: bu genel bir davranış mı, window'a mı özgü?

##### D.1 Düz `ORDER BY` (indexli sütun)

```sql
SELECT id FROM siparis ORDER BY musteri_id LIMIT 10;
```

**PostgreSQL:**
```
 Limit  (cost=0.42..0.88 rows=10 width=8) (actual time=0.073..0.091 rows=10 loops=1)
   ->  Index Scan using ix_siparis_musteri on siparis  (cost=0.42..45441.32 rows=1000000 width=8) (actual time=0.040..0.058 rows=10 loops=1)
 Execution Time: 0.103 ms
```
**MySQL:**
```
-> Limit: 10 row(s)  (cost=0.0389 rows=10) (actual time=0.618..0.619 rows=10 loops=1)
    -> Covering index scan on siparis using ix_siparis_musteri  (cost=0.0389 rows=10) (actual time=0.617..0.618 rows=10 loops=1)
```

**İkisinde de `Sort` yok.** MySQL index'in sırasını **kullanıyor**.

##### D.2 Window, **aynı** sıralamayla

```sql
SELECT max(rn) FROM (SELECT row_number() OVER (ORDER BY musteri_id) rn FROM siparis) t;
```

**PostgreSQL:**
```
 Aggregate  (cost=48204.43..48204.44 rows=1 width=8) (actual time=162.200..162.201 rows=1 loops=1)
   ->  WindowAgg  (cost=0.46..35704.43 rows=1000000 width=12) (actual time=0.279..137.712 rows=1000000 loops=1)
         ->  Index Only Scan using ix_siparis_musteri on siparis  (cost=0.42..20704.42 rows=1000000 width=4) (actual time=0.027..38.650 rows=1000000 loops=1)
               Heap Fetches: 0
 Execution Time: 162.271 ms
```
**MySQL:**
```
-> Aggregate: max(t.rn)  (cost=188235..188235 rows=1) (actual time=574..574 rows=1 loops=1)
    -> Table scan on t  (cost=88580..99655 rows=885800) (actual time=447..540 rows=1e+6 loops=1)
        -> Materialize  (cost=88580..88580 rows=885800) (actual time=447..447 rows=1e+6 loops=1)
            -> Window aggregate: row_number() OVER (ORDER BY siparis.musteri_id )   (cost=0 rows=885800) (actual time=200..275 rows=1e+6 loops=1)
                -> Sort: siparis.musteri_id  (cost=92023 rows=885800) (actual time=200..222 rows=1e+6 loops=1)
                    -> Covering index scan on siparis using ix_siparis_musteri  (cost=92023 rows=885800) (actual time=3.25..105 rows=1e+6 loops=1)
```

**★ MySQL `ix_siparis_musteri`'yi okuyor — yani veriyi `musteri_id` sırasında alıyor — ve sonra `Sort: siparis.musteri_id` ile onu *yeniden sıralıyor*.** Zaten sıralı veriyi sıralıyor.

##### D.3 Cevap: kapsam daraltıldı

| Sıralama nerede isteniyor? | PostgreSQL | MySQL |
|---|---|---|
| Düz `ORDER BY` | index kullanılır, `Sort` **yok** | index kullanılır, `Sort` **yok** |
| Window `ORDER BY` | index kullanılır, `Sort` **yok** | index okunur, `Sort` **VAR** |

[CMP-01](CMP01_window_functions_farklari.md)'in bulgusu **doğruydu ama kapsamı genişti**: "MySQL index sırasını kullanmaz" değil, **"MySQL index sırasını window fonksiyonunun sıralaması için kullanmaz"**. Düz `ORDER BY`'da kullanıyor.

**Üretim anlamı:** MySQL'de bir window sorgusunu index ile hızlandırmayı planlıyorsan, index yalnız **okumayı** ucuzlatır (`Covering index scan`), sıralamayı **ucuzlatmaz**. PG'de ikisini birden ucuzlatır.

---

#### BÖLÜM E — `LATERAL` TOP-N ([CMP-01](CMP01_window_functions_farklari.md)'in borcu)

[M06b](M06b_set_lateral.md) PG'de `LATERAL`'ın grup-başına top-N'de `ROW_NUMBER`'a göre ~2500× kazandığını ölçmüştü (o veride: az grup + dev bölüm + uygun index). [CMP-01](CMP01_window_functions_farklari.md) aynı deseni MySQL için **önermiş ama koşturmamıştı**.

**Tezgah:** 730 gün, gün başına ~1369 sipariş, index `(tarih, tutar DESC)`. Görev: her günün en yüksek 3 siparişi.

```sql
-- LATERAL
SELECT count(*) FROM gun g, LATERAL
  (SELECT s.id FROM siparis s WHERE s.tarih=g.tarih ORDER BY s.tutar DESC LIMIT 3) x;
-- ROW_NUMBER
SELECT count(*) FROM (SELECT row_number() OVER (PARTITION BY tarih ORDER BY tutar DESC) rn
                      FROM siparis) t WHERE rn<=3;
```
**Dört koşumun dördü de `2190` döndürdü** (2 motor × 2 formülasyon) — karşılaştırma geçerli.

**PostgreSQL — `LATERAL`:**
```
 Aggregate  (cost=447.51..447.52 rows=1 width=8) (actual time=3.968..3.968 rows=1 loops=1)
   ->  Nested Loop  (cost=0.42..442.04 rows=2190 width=0) (actual time=0.029..3.896 rows=2190 loops=1)
         ->  Seq Scan on gun g  (cost=0.00..11.30 rows=730 width=4) (actual time=0.006..0.037 rows=730 loops=1)
         ->  Limit  (cost=0.42..0.53 rows=3 width=10) (actual time=0.005..0.005 rows=3 loops=730)
               ->  Index Only Scan using ix_siparis_tarih_tutar on siparis s  (cost=0.42..48.40 rows=1370 width=10) (actual time=0.005..0.005 rows=3 loops=730)
                     Index Cond: (tarih = g.tarih)
                     Heap Fetches: 0
 Execution Time: 4.007 ms
```
`Limit` doğrudan `Index Only Scan`'in üstünde: her grupta **3 satır okunup durulmuş** (`rows=3 loops=730`).

**MySQL — `LATERAL`:**
```
-> Aggregate: count(0)  (cost=2521 rows=1) (actual time=186..186 rows=1 loops=1)
    -> Nested loop inner join  (cost=2302 rows=2190) (actual time=0.41..186 rows=2190 loops=1)
        -> Invalidate materialized tables (row from g)  (cost=73.8 rows=730) (actual time=0.0552..0.187 rows=730 loops=1)
            -> Covering index scan on g using PRIMARY  (cost=73.8 rows=730) (actual time=0.0549..0.152 rows=730 loops=1)
        -> Table scan on x  (cost=157..159 rows=3) (actual time=0.254..0.254 rows=3 loops=730)
            -> Materialize (invalidate on row from g)  (cost=156..156 rows=3) (actual time=0.254..0.254 rows=3 loops=730)
                -> Limit: 3 row(s)  (cost=156 rows=3) (actual time=0.253..0.253 rows=3 loops=730)
                    -> Sort: s.tutar DESC, limit input to 3 row(s) per chunk  (cost=156 rows=1525) (actual time=0.253..0.253 rows=3 loops=730)
                        -> Covering index lookup on s using ix_siparis_tarih_tutar (tarih=g.tarih)  (cost=156 rows=1525) (actual time=0.0181..0.147 rows=1370 loops=730)
```

**★ En alt satır kritik: `rows=1370 loops=730`.** MySQL her grup için **1370 satırın tamamını** okudu, sonra `Sort` ile 3'e indirdi — index `(tarih, tutar DESC)` sırasını verdiği hâlde. Üstelik sonucu **dış satır başına maddeleştirdi** (`Materialize (invalidate on row from g)`). PG 3 satırda durup çıkarken MySQL 730 × 1370 ≈ 1 milyon satır okudu.

**Süre bantları:**

| | `LATERAL` | `ROW_NUMBER` | `LATERAL`'ın kazancı |
|---|---|---|---|
| **PostgreSQL** | **3.854 – 4.142 ms** | 83.446 – 88.930 ms | **~21×** |
| **MySQL** | 176 – 178 ms | 680 – 735 ms | **~4×** |

**İki sonuç:**
1. **`LATERAL` iki motorda da doğru seçim** — MySQL'de de `ROW_NUMBER`'ı ~4× yeniyor. [CMP-01](CMP01_window_functions_farklari.md)'in önerisi **doğrulandı**.
2. **Ama kazancın büyüklüğü aynı değil** (PG ~21×, MySQL ~4×) ve `LATERAL`'ın kendisi PG'de ~44× hızlı. Sebep tek satırda görünüyor: **`LIMIT` PG'de index taramasını durduruyor, MySQL'de durdurmuyor.**

**Not — [M06b](M06b_set_lateral.md)'nin 2500×'i neden burada 21×?** Dağılım farklı: [M06b](M06b_set_lateral.md) az grup + **dev** bölüm kullanmıştı, burada 730 grup × ~1369 satır. [M06b](M06b_set_lateral.md)'nin kuralı aynen geçerli: *tek "hızlıdır" iddiası yazma, iki dağılımı da ölç.* Bu tezgah orta dağılımı temsil ediyor.

**PG `ROW_NUMBER` planında `Run Condition` var** (`WindowAgg rows=2190`, girdi 1M) — [M12](M12_window_functions.md)/[CMP-01](CMP01_window_functions_farklari.md)'in kuralı yine geçerli: **çıktıyı budar, girdiyi budamaz**, ve `LATERAL`'ın avantajını kapatmaz.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle.**
§5 A'nın deneyini MySQL'de **indekssiz** hâliyle koştur. `data_locks`'tan kilit sayısını al, oturum B'nin hatasını gör. Sonra index'i ekle ve tekrarla. Şu cümleyi kendi ölçümünle doldur: *"4 satır güncelleyen bir `UPDATE`, index olmadan ___ kayıt kilidi aldı; index ile ___ ."*

**SV2 — Modifiye Et & Hipotez Kur.**
`stok` tablosunu 20 satırdan **200 satıra** çıkar (aynı 5 depo, depo başına 40 satır).
(a) MySQL'de indekssiz `UPDATE ... WHERE depo=3` kaç kayıt kilidi alır? **Önce tahmin et**, sonra ölç. (İpucu: sayı güncellenen satıra mı, tablo boyutuna mı bağlı?)
(b) PG'de aynı ölçümü yap. Sayı değişiyor mu?
(c) Bu iki cevabı birleştirip şu soruyu yanıtla: MySQL'de bir tablo büyüdükçe indekssiz `UPDATE`'in **eşzamanlılık** maliyeti nasıl ölçeklenir?

**SV3 — Sıfırdan Yaz.**
MySQL'de bir sorgunun geçici tablosunun diske düşüp düşmediğini **kanıtlayan** bir ölçüm yordamı yaz.
*Gereksinim:* (a) ilgili motorun (`internal_tmp_mem_storage_engine`) ve sınırın hangi değişken olduğunu tespit et; (b) doğru sayacı seç ve **delta** al; (c) bir **kontrol deneyi** kur — ilgisiz sanılan ayarı değiştirip sonucun değişmediğini göster.
*Doğrulama ölçütü:* Yordamın, "bu sorgu diske düşmedi" ile "diske düştü ama fark etmedi" durumlarını **ayırt edebilmeli**.
*Tuzak:* `Created_tmp_disk_tables` kümülatiftir ve `physical_disk` yalnız `TempTable`'ın kendi mmap dosyalarını sayar — hangisinin ne zaman doğru sayaç olduğunu §5 C.4'e bakarak gerekçelendir.

**SV4 — Üretim Senaryosu (ZORUNLU — bu tamamlanmadan modül bitmiş sayılmaz).**
Bir sipariş servisi PostgreSQL'den MySQL'e taşınıyor. Kodda şu üç desen var:

1. Gecelik toplu iş: `UPDATE siparis SET durum='arsiv' WHERE tarih < '2024-06-01'` (`tarih` indexsiz).
2. Rapor: `SELECT ... FROM (SELECT musteri_id, sum(tutar) ... GROUP BY musteri_id) d WHERE ...`
3. Pano: her gün için en yüksek 3 sipariş (`LATERAL` ile yazılmış).

Her biri için:
- **Ne kırılır?** MySQL'de hangi yeni davranış ortaya çıkar? (Kilit hacmi · maddeleştirme · `LIMIT`'in durmaması)
- **Ölç.** Bu modülün tezgahında en az **iki**sini ölçerek göster (üçer koşum, bant olarak).
- **Düzelt.** Her biri için somut bir müdahale yaz ve müdahalenin bedelini söyle (index yazma vergisi — [M17](M17_performans_tuning.md); sorgu yeniden yazımı; desen değişimi).
- **Ters yön:** Aynı üç desen MySQL'den PG'ye giderken hangi varsayımları kaybeder?

Çıktı: üç desen × (kırılan şey + ölçüm + müdahale + bedel) tablosu.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**T1 — ★ MySQL'de indekssiz `WHERE` ile `UPDATE`/`DELETE` yazmak.**
Kilit hacmi güncellenen satır sayısına değil **taranan** satır sayısına bağlıdır. 4 satır güncelleyen bir ifade 21 kayıt kilidi aldı ve ilgisiz bir işlemi `ERROR 1205` ile düşürdü.
*Doğrusu:* Yazma ifadelerinin `WHERE` sütunlarını indexle. MySQL'de bu bir **eşzamanlılık** kararıdır, yalnız performans kararı değil.
*PG'de:* aynı sorgu yalnız yavaştır — `Rows Removed by Filter: 16` gösterir ama kilit hacmi değişmez.

**T2 — PG sezgisiyle MySQL'de kilit tahmin etmek (ve tersi).**
"Bu sorgu 4 satır güncelliyor, 4 satır kilitler" PG'de doğru, InnoDB'de **yanlış**.
*Doğrusu:* MySQL'de kilit kümesini `performance_schema.data_locks` ile **oku**; PG'de satır kilidini `pg_locks`'ta **arama** (orada yok — `xmax`'ta, [M14](M14_kilitler_deadlock.md)).

**T3 — ★ Bir yavaşlığı ölçmeden bir ayara bağlamak.**
[CMP-01](CMP01_window_functions_farklari.md)'de tam olarak bunu yaptım: MySQL yavaştı, `tmp_table_size` küçüktü, "demek diske dökülüyor" dedim.
*Dördü de gerekli:* (a) ayar **devrede mi** (evet — `tmp_table_size` `TempTable` tablolarını da sınırlar), (b) sınır **aşıldı mı** (CMP-01'de ölçülmedi), (c) aşmak **fark yaratıyor mu** (yaratmadı — C.4'te bantlar örtüştü), (d) ölçtüğün sayaç **doğru mu** (`physical_disk` değil, `Created_tmp_disk_tables`).
*Kurtaran şey:* iddiayı **çıkarım olarak etiketlemek** ve bir sonraki modüle devretmek.

**T4 — MySQL 8.4'te geçici tablo sınırlarını ve sayaçlarını karıştırmak.**
İki sınır var: `tmp_table_size` (tek bir bellek içi geçici tablonun azami boyutu, oturum düzeyinde ayarlanabilir) ve `temptable_max_ram` (`TempTable` motorunun toplam RAM'i, yalnız GLOBAL). Hangisi aşılırsa aşılsın, varsayılan yapılandırmada sonuç **InnoDB disk geçici tablosu**dur.
*Doğrusu:* Diske düşmeyi `Created_tmp_disk_tables` deltasıyla ölç. `memory/temptable/physical_disk` yalnız mmap taşma dosyalarını sayar ve varsayılan yapılandırmada hep 0'dır; ona bakıp "diske düşmedi" deme.

**T5 — MySQL'de window sorgusunu index ile hızlandırmayı beklemek.**
Index okumayı ucuzlatır (`Covering index scan`) ama window'un `Sort`'unu **kaldırmaz** — motor zaten sıralı veriyi yeniden sıralar.
*Doğrusu:* MySQL'de window maliyetini düşürmek için **satır sayısını** azalt (önceden filtrele/önceden topla), sıralamayı index'e havale etme. PG'de havale edilebilir.

**T6 — `LATERAL`'ın `LIMIT`'inin her motorda taramayı durduracağını sanmak.**
PG'de `Limit` düğümü index taramasının üstündedir ve N satırda durur (`rows=3 loops=730`). MySQL grubun tamamını okur (`rows=1370 loops=730`), sonra sıralayıp keser.
*Doğrusu:* MySQL'de `LATERAL` hâlâ `ROW_NUMBER`'dan iyi (~4×) ama "index'ten N çekip dururum" varsayımı **taşınmaz**; grup boyutu büyüdükçe MySQL'in maliyeti doğrusal artar.

**T7 — Maddeleştirmeyi "diske yazma" ile eşitlemek.**
MySQL'in `Materialize`'ı bu ölçümlerde tamamen **bellekte** çalıştı ve yine de ~6.5× fark üretti.
*Doğrusu:* Bedel diskte değil, **200 000 satırı yazıp geri okumakta**. "RAM'e sığıyor, o hâlde bedava" yanlış.

**T8 — Eşzamanlılık deneyinde tutucu süreyi timeout'a yakın seçmek.**
[CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin dersi; bu modülde baştan uygulandı (8 sn tutma / 3 sn timeout).
*Doğrusu:* Tutucu süre timeout'un **belirgin** üstünde olmalı, yoksa sonuç yazı-tura olur.

---

### 8. GÜVENLİK GÖZÜYLE

**8.1 ★ Index eksikliği MySQL'de bir DoS vektörüdür.**
[M13b](M13b_mvcc_icten_disa.md) sisme üzerinden bir DoS göstermişti: tek bir `BEGIN; SELECT 1;` tüm veritabanının temizliğini durdurabiliyordu. Burada daha ucuz bir varyant var: **indekssiz bir `WHERE` ile yazma ifadesi.**

Ölçülen: `depo` indekssizken 4 satırlık bir `UPDATE`, tablodaki **her satırı** kilitledi ve ilgisiz bir işlem `ERROR 1205` yedi. Bir saldırganın (ya da dikkatsiz bir raporlama işinin) yapması gereken tek şey, indexlenmemiş bir sütuna göre yazan bir uç noktayı tetiklemek. Tablo büyüdükçe etki büyür — ve **hiçbir yetki gerekmez**, yalnız o uç noktayı çağırma hakkı yeter.

**Savunma katmanları:** (a) yazma yapan her uç noktanın `WHERE` sütunlarını indexle (bu modülün T1'i), (b) `innodb_lock_wait_timeout`'u makul tut (varsayılan 50 sn **çok uzun** — [CMP-02](CMP02_izolasyon_mvcc_farklari.md)), (c) toplu işleri küçük parçalara böl (`LIMIT` + döngü) ki kilit penceresi kısalsın, (d) uygulama rolüne toplu yazma yetkisi verme ([M16b](M16b_yetkilendirme_rls.md): en az yetki).

**PG'de aynı vektör yok**: aynı sorgu yalnız yavaşlar, ilgisiz satırlar kilitlenmez (§5 A.3).

**8.2 Plan ve sayaçlar bilgi sızdırır.**
[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md) §8'in devamı: `performance_schema.data_locks` bir işlemin **hangi satır değerlerini** kilitlediğini gösterir ([CMP-02](CMP02_izolasyon_mvcc_farklari.md)'de `'ali'`, `'ayse'` gibi değerler okunmuştu). `performance_schema` erişimi bir teşhis kolaylığı gibi görünür ama **eşzamanlı işlemlerin veri içeriğini** sızdırır.
*Savunma:* `performance_schema` okuma yetkisini uygulama rolüne verme; ayrı ve yetkilendirilmiş bir izleme rolü kullan ([M16b](M16b_yetkilendirme_rls.md)'nin rol ayrımı).

**8.3 Kilit hacmi bir yan kanaldır.**
Bir işlemin bloke olup olmaması, başka bir işlemin **hangi satırlara dokunduğu** hakkında bilgi taşır. InnoDB'de kilit kümesi taranan aralığa bağlı olduğundan, bir saldırgan bloke olma/olmama gözlemiyle başka bir kiracının hangi aralıkta çalıştığını daraltabilir. Çok kiracılı sistemlerde bu, [M16b](M16b_yetkilendirme_rls.md)'nin RLS izolasyonunun **altından** geçen bir kanaldır — RLS satırları gizler, kilitleri gizlemez.

> **⚠️ 8.2 ve 8.3 mekanizma düzeyinde açıklanmıştır; bu modülde saldırı olarak kurulup ölçülmemiştir.** Ölçülen tek şey 8.1'in kilit davranışıdır (§5 A).

---

### 9. PERFORMANS BOYUTU

Tüm ölçümlerin karar tablosu (1M sipariş / 200K müşteri / 730 gün, üçer koşum, `SET jit=off`):

| Ölçüm | PostgreSQL | MySQL | Fark nereden geliyor? |
|---|---|---|---|
| İndekssiz `UPDATE`, kilit sayısı | satır kilidi `xmax`'ta, ilgisiz satır **serbest** | **21 kayıt kilidi**, ilgisiz satır **bloke** | InnoDB **taradığını** kilitler |
| İndexli `UPDATE`, kilit sayısı | değişmedi | **9** kayıt kilidi, ilgisiz satır serbest | index tarama yolunu daraltır |
| Birleştirilebilir türetilmiş tablo | düzleşti | düzleşti | ikisi de merge eder |
| **Birleştirilemeyen** türetilmiş tablo | **225.9 – 228.1 ms** (akıtır) | 1459 – 1529 ms (`Materialize`) | 200 000 satır yazılıp geri okunuyor |
| Düz `ORDER BY` + index | `Sort` yok | `Sort` yok | ikisi de index sırasını kullanır |
| **Window `ORDER BY`** + index | `Sort` **yok** | `Sort` **VAR** | MySQL zaten sıralı veriyi yeniden sıralar |
| Grup-başına top-3, `LATERAL` | **3.854 – 4.142 ms** | 176 – 178 ms | `LIMIT` PG'de taramayı **durdurur** |
| Grup-başına top-3, `ROW_NUMBER` | 83.446 – 88.930 ms | 680 – 735 ms | PG'de `Run Condition` çıktıyı budar |
| `LATERAL`'ın `ROW_NUMBER`'a üstünlüğü | ~21× | ~4× | ikisinde de `LATERAL` kazanıyor |

**Dört eyleme dönüşen sonuç:**

1. **MySQL'de yazma ifadelerinin `WHERE` sütunlarını indexlemek bir eşzamanlılık zorunluluğudur.** Kazanç hızda değil, **bloke etmediğin işlemlerde**.
2. **MySQL'de birleştirilemeyen türetilmiş tabloyu azalt.** `GROUP BY`'lı alt sorguyu mümkünse `JOIN`'e çevir ya da ara sonucu küçült; PG'de aynı yapı bedavaya akar.
3. **MySQL'de window sıralamasını index'e havale etme** (T5); PG'de havale et — `Sort` gerçekten kalkar.
4. **Grup-başına top-N'de `LATERAL`'ı iki motorda da tercih et**, ama MySQL'de kazancın grup boyutuyla **eridiğini** hesaba kat (`LIMIT` taramayı durdurmuyor).

> **Ölçüm çerçevesi ([CMP-01](CMP01_window_functions_farklari.md)/[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md) kuralı):** Çapraz-motor **mutlak** oranlar yapılandırmaya duyarlıdır. Taşınabilir olan **yapısal** bulgulardır: kilit sayısı ve kapsamı, `Materialize` düğümünün varlığı, `Sort` düğümünün kalıp kalkmaması, `rows=3` vs `rows=1370`. Bunlar planlarda ve kataloglarda görünür.

---

### 10. GERÇEK DÜNYA DESENLERİ

**10.1 Desen — "Yazma yolu index denetimi" (MySQL'e özgü)**
Üretime çıkmadan önce, **yazan** her sorgunun `WHERE` sütunlarını listele ve her biri için index olup olmadığını katalogdan doğrula. Bu, okuma performansı için yapılan index denetiminden **ayrı** bir denetimdir ve MySQL'de daha kritiktir: okuma tarafında index eksikliği yavaşlık, yazma tarafında **kesinti** üretir. Denetimi [CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)'nın 10.1 desenindeki katalog diff'iyle birleştir.

**10.2 Desen — "Toplu işi parçala"**
İndekssiz bir `WHERE` kaçınılmazsa (ör. tek seferlik göç), toplu ifadeyi `LIMIT`'li bir döngüye çevir:
```sql
-- her turda kucuk bir parca, her tur kendi islemi
UPDATE siparis SET durum='arsiv' WHERE tarih < '2024-06-01' AND durum<>'arsiv' LIMIT 1000;
```
Kilit penceresi kısalır, `ERROR 1205` riski düşer. PG'de `LIMIT`'li `UPDATE` yoktur; karşılığı `WHERE id IN (SELECT id ... LIMIT 1000)` ya da `ctid` tabanlı parçalamadır. **İki motorda farklı yazılır** — desen taşınır, sözdizimi taşınmaz.

**10.3 Desen — "Ölçüm yordamını yaz, sezgiyi değil"**
§5 C'nin yordamı genelleştirilebilir: bir kaynağın (bellek/disk/kilit) sınırına dayanıp dayanmadığını iddia etmeden önce (a) **hangi ayarın** geçerli olduğunu tespit et, (b) **doğru sayacın** deltasını al, (c) ayarı **değiştirip** kontrol deneyi kur. Bu üçlü, "sanırım diske dökülüyor" cümlesini bir ölçüme çevirir — ve bu modül o cümlenin bir modül boyunca yanlış kaldığını gösterdi.

---

### 11. MİNİ PROJE

**Görev:** "İki motorda öngörülebilir toplu güncelleme" — bir arşivleme işi tasarla ve iki motorda da **kilit ayak izini** ölçerek savun.

1. `siparis` üzerinde `tarih < X` koşuluyla bir arşivleme `UPDATE`'i yaz (`tarih` başlangıçta indexsiz).
2. **MySQL'de ölç:** iş koşarken `data_locks`'tan kilit sayısını al ve ilgisiz bir satıra `UPDATE` deneyerek bloke olup olmadığını **davranışsal olarak** kanıtla (§5 A'nın yöntemi, [CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin zamanlama kuralıyla).
3. **PG'de ölç:** aynı iki adımı tekrarla.
4. **İki müdahaleyi karşılaştır:** (a) `tarih`'e index ekle, (b) işi `LIMIT 1000`'lik parçalara böl. Her biri için kilit ayak izini yeniden ölç.
5. **Bedeli yaz:** index eklemenin yazma vergisi ([M17](M17_performans_tuning.md)), parçalamanın toplam süre ve işlem sayısı maliyeti.

Rapor şu tabloyla bitmeli:

| Yaklaşım | MySQL kilit sayısı | MySQL ilgisiz satır | PG ilgisiz satır | Bedel |
|---|---|---|---|---|
| İndekssiz, tek ifade | | ❌/✅ | ❌/✅ | — |
| Index eklendi | | | | yazma vergisi |
| `LIMIT`'li parçalar | | | | tur sayısı × ek işlem |

**Savunman gereken karar:** Üç yaklaşımdan hangisini seçerdin ve **motor değişirse** kararın değişir mi? (İpucu: PG'de üç yaklaşımın kilit ayak izi **aynı** — orada karar tamamen performans kararı; MySQL'de eşzamanlılık kararı.)

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/CMP03b](../cevaplar/CMP03b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Bir `UPDATE` 4 satır değiştirdi ama MySQL 21 kayıt kilidi aldı.** Bu sayı neye bağlı, ve tablo 20 satırdan 200 satıra çıkarsa ne olur? Aynı sorgu PG'de kaç satır kilitler ve **neden** cevabın tablo boyutundan bağımsız?

2. **[CMP-01](CMP01_window_functions_farklari.md) "MySQL'in geçici tablosu 16 MB `tmp_table_size` yüzünden diske taşıyor" demişti.** Bu iddiayı sınamak için hangi ayrı şeyleri ölçmek gerekir? Bu modülün ilk sürümü `physical_disk` sayacına bakıp "diske düşmedi" demişti; bu neden geçersiz bir kanıttı, ve iddiayı yine de çürüten ölçüm hangisi?

3. **MySQL bir sorguda `Covering index scan on siparis using ix_siparis_musteri` yaptıktan hemen sonra `Sort: siparis.musteri_id` yapıyor.** Zaten sıralı veriyi neden sıralıyor? Aynı sorgunun düz `ORDER BY` hâlinde bu neden olmuyor?

4. **`LATERAL` top-N PG'de 4 ms, MySQL'de 177 ms sürdü ve ikisi de 2190 döndürdü.** Farkın kaynağını iki planın **tek bir satırındaki** sayı çiftiyle göster. Grup boyutu 1369'dan 13 690'a çıksa hangi motorun süresi nasıl değişir?

5. **Bir ekip "RAM'e sığdı, o hâlde maddeleştirme bedava" diyor.** Bu modülün hangi ölçümü bunu çürütüyor, ve MySQL'in ~6.5× dezavantajının doğru açıklaması nedir?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| InnoDB'nin **taradığını**, PG'nin **değiştirdiğini** kilitlediğini açıklıyorum | ☐ Evet ☐ Hayır | |
| `data_locks`'tan kilit sayısı ve kapsamını okuyorum (`X` / `GAP` / `REC_NOT_GAP`) | ☐ Evet ☐ Hayır | |
| MySQL'de indekssiz yazmanın bir **eşzamanlılık** sorunu olduğunu biliyorum | ☐ Evet ☐ Hayır | |
| Birleştirilebilir/birleştirilemeyen türetilmiş tabloyu ayırıyorum | ☐ Evet ☐ Hayır | |
| `Materialize` düğümünü görüp bedelini tahmin ediyorum | ☐ Evet ☐ Hayır | |
| MySQL 8.4'te `tmp_table_size` ile `temptable_max_ram` farkını ve diske düşmeyi hangi sayaçla ölçeceğimi biliyorum | ☐ Evet ☐ Hayır | |
| Bir ayar iddiasını **kontrol deneyiyle** sınıyorum | ☐ Evet ☐ Hayır | |
| Window sıralamasının MySQL'de index'e havale **edilemediğini** biliyorum | ☐ Evet ☐ Hayır | |
| `LATERAL`'ın `LIMIT`'inin MySQL'de taramayı durdurmadığını biliyorum | ☐ Evet ☐ Hayır | |
| Eşzamanlılık deneyinde tutucu süre / timeout ilişkisini doğru kuruyorum | ☐ Evet ☐ Hayır | |
| İki motorda öngörülebilir bir toplu güncelleme tasarlayıp savunuyorum (SV4) | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
CMP-03b — INDEX'IN IKINCI YUZU (PG vs MySQL)
─────────────────────────────────────────────────────────
Temel Kavram : Index bir HIZ AYARI degil bir ERISIM YOLU tanimidir.
               Erisim yolu neyi belirliyorsa index onu degistirir —
               InnoDB'de bu listeye KILIT de dahildir, PG'de degildir.

KILIT HACMI (4 satir guncelleyen UPDATE, 20 satirlik tablo):
  MySQL indekssiz : 21 kayit kilidi · ILGISIZ satir ERROR 1205
  MySQL indexli   :  9 kayit kilidi · ilgisiz satir GECTI
  PG (her iki hal): pg_locks'ta satir girdisi YOK · ilgisiz satir GECTI
                    (PG de 20 satiri TARADI: "Rows Removed by Filter: 16")

MADDELESTIRME:
  birlestirilebilir  -> ikisi de DUZLESTIRIR
  birlestirilemez    -> PG AKITIR (225.9-228.1 ms)
                        MySQL Materialize (1459-1529 ms, ~6.5x)
                        SQLite CO-ROUTINE (PG tarafinda)
  ★ Bedel DISKTE DEGIL: 200.000 satiri yazip geri okumakta.

GECICI TABLO SINIRLARI (MySQL 8.4, motor = TempTable):
  tmp_table_size    -> TEK tablonun sinir (oturum ayarlanir, 16 MB)
  temptable_max_ram -> TOPLAM RAM sinir (GLOBAL, >=1 GB)
  asilinca -> InnoDB disk gecici tablosu
  OLCUM: Created_tmp_disk_tables (physical_disk yalniz mmap'i sayar!)
  Diske zorla dusurmek sureyi DEGISTIRMEDI (1473-1503 vs 1448-1562 ms)

SIRALAMA:
  duz ORDER BY   -> PG Sort YOK · MySQL Sort YOK
  window ORDER BY-> PG Sort YOK · MySQL Sort VAR (sirali veriyi yeniden siralar)

LATERAL top-N (730 grup x ~1369 satir):
  PG    3.854-4.142 ms   (Limit index taramasini DURDURUR: rows=3 loops=730)
  MySQL 176-178 ms       (grubun TAMAMINI okur: rows=1370 loops=730)
  ROW_NUMBER'a ustunluk: PG ~21x · MySQL ~4x  -> ikisinde de LATERAL sec

Altin Kural  : Bir yavasligi bir AYARA baglamadan once ucunu de olc —
               ayar devrede mi · sinir asildi mi · asmak fark yaratiyor mu.
Tuzak        : MySQL'de indekssiz WHERE ile UPDATE/DELETE = eszamanlilik bombasi.
─────────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

**PostgreSQL 17 (birincil kaynak):**
- Explicit Locking — satır düzeyi kilitler: https://www.postgresql.org/docs/17/explicit-locking.html
- Subquery flattening / planner: https://www.postgresql.org/docs/17/planner-optimizer.html
- `LATERAL` alt sorguları: https://www.postgresql.org/docs/17/queries-table-expressions.html#QUERIES-LATERAL
- Resource Consumption — `work_mem`: https://www.postgresql.org/docs/17/runtime-config-resource.html

**MySQL 8.4 (birincil kaynak):**
- InnoDB Locking (**bu modülün çekirdeği** — record/gap/next-key): https://dev.mysql.com/doc/refman/8.4/en/innodb-locking.html
- InnoDB Locks Set by Different SQL Statements: https://dev.mysql.com/doc/refman/8.4/en/innodb-locks-set.html
- Internal Temporary Table Use (`TempTable`, `temptable_max_ram`): https://dev.mysql.com/doc/refman/8.4/en/internal-temporary-tables.html
- Derived Tables — merge vs materialization: https://dev.mysql.com/doc/refman/8.4/en/derived-tables.html
- `LATERAL` Derived Tables: https://dev.mysql.com/doc/refman/8.4/en/lateral-derived-tables.html
- `performance_schema.data_locks`: https://dev.mysql.com/doc/refman/8.4/en/performance-schema-data-locks-table.html

**SQLite 3.52 (birincil kaynak):**
- The `EXPLAIN QUERY PLAN` Command — `CO-ROUTINE`: https://www.sqlite.org/eqp.html

---

### 16. MÜFREDAT KAPANIŞI

Bu modül CMP-03'ün son beş borcunu kapattı — ve müfredat burada bitiyor. Devredilen borç **kalmadı**.

| Borç | Kaynak | Sonuç |
|---|---|---|
| Index → kilit hacmi | [CMP-02](CMP02_izolasyon_mvcc_farklari.md) | ✅ 21 → 9 kilit; ilgisiz satır bloke → serbest. Yalnız InnoDB'de. |
| `Materialize` genel mi? | [CMP-01](CMP01_window_functions_farklari.md) | ✅ Genel — birleştirilebilirlik meselesi, window'a özgü değil. |
| `tmp_table_size` | [CMP-01](CMP01_window_functions_farklari.md) | ✅ **Açıklama olarak çürütüldü.** Diske zorla düşürülünce süre değişmedi; yavaşlığın kaynağı maddeleştirmenin kendisi. (`tmp_table_size` devrede bir sınırdır; CMP-01 koşumlarında aşılıp aşılmadığı ölçülmedi.) |
| Window'da `Sort` | [CMP-01](CMP01_window_functions_farklari.md) | ✅ Kapsam daraltıldı: düz `ORDER BY`'da MySQL de index sırasını kullanıyor; **yalnız window'da kullanmıyor**. |
| MySQL'de `LATERAL` top-N | [CMP-01](CMP01_window_functions_farklari.md) | ✅ Çalışıyor ve `ROW_NUMBER`'ı ~4× yeniyor; ama `LIMIT` taramayı durdurmuyor. |

#### Başarı ölçütlerinin haritası

[Çalışma Kuralları](../CALISMA_KURALLARI.md#başarı-ölçütleri) yedi başarı ölçütü koyar. Hangi modülün hangi kanıtı verdiği:

| # | Ölçüt | Kanıtın yeri |
|---|---|---|
| 1 | 5+ tablo join'leyen, CTE ve window içeren analitik sorgu | **[M03](M03_join_turleri.md) → [M05](M05_aggregate_group_by.md) → [M07](M07_cte.md) → [M12](M12_window_functions.md)**, sentezi **[M18b](M18b_capstone_analitik_tuning.md)** (SLA percentile, kategori rollup) |
| 2 | Anomalili şemayı BCNF'e normalize edip gerekçelendirmek | **[M08](M08_normalizasyon.md)** (üç anomali canlı, kayıpsızlık iki yönlü `EXCEPT` ile), uygulaması **[M18a](M18a_capstone_tasarim.md)** |
| 3 | `EXPLAIN ANALYZE`'dan darboğaz tespiti + doğru index tipi | **[M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md) → [M11](M11_query_planner_explain.md) → [M17](M17_performans_tuning.md)**, motor farkı **[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)/[CMP-03b](CMP03b_indexin_ikinci_yuzu.md)** |
| 4 | READ COMMITTED vs REPEATABLE READ'i phantom senaryosuyla göstermek | **[M13a](M13a_transaction_acid_izolasyon.md)** (iki oturumlu, 3→4 vs 3→3), motor farkı **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)** |
| 5 | Deadlock üreten iki transaction'ı tespit edip yeniden sıralamak | **[M14](M14_kilitler_deadlock.md)** (3/3 deadlock → `ORDER BY` ile 0/3), motor farkı **[CMP-02](CMP02_izolasyon_mvcc_farklari.md)** |
| 6 | `SECURITY DEFINER` + RLS ile rol bazlı erişim kontrollü view | **[M15a](M15a_view_materialized_view.md) → [M15b](M15b_trigger_plpgsql.md) → [M16b](M16b_yetkilendirme_rls.md)**, sentezi **[M18b](M18b_capstone_analitik_tuning.md)** (çok kiracılı RLS + savunma derinliği) |
| 7 | Capstone: gerçek uygulama DB'si sıfırdan + optimizasyon raporu | **[M18a](M18a_capstone_tasarim.md)** (933K satır, bileşik FK) + **[M18b](M18b_capstone_analitik_tuning.md)** (6 kazanç / 4 bedel, hepsi bantlı) |

**Yedi ölçütün her biri, gerçek motor çıktısıyla belgelenmiş bir modüle bağlıdır.**

#### Bu müfredatın asıl öğrettiği şey

Sözdizimi değil. Sözdizimi belgelerde var. Öğretilen **yargı** ve onu üreten **disiplin**:

- **Ölç, varsayma.** Bu modül, iki modül önce yazdığım bir çıkarımı çürüterek bitti. Hata yakalandı çünkü iddia **çıkarım olarak etiketlenmişti**.
- **Tek koşum bir ölçüm değildir.** [M12](M12_window_functions.md)'de bu kural yazıldı, [M12](M12_window_functions.md)'de ihlal edildi, tekrar ölçülünce yakalandı; ondan sonra her süre iddiası bant olarak verildi.
- **Deneyin kendisini sorgula.** [M13a](M13a_transaction_acid_izolasyon.md)'da kondu, [M10b](M10b_ozel_index_tipleri.md)/[M14](M14_kilitler_deadlock.md)/[M18a](M18a_capstone_tasarim.md)/[CMP-01](CMP01_window_functions_farklari.md)/[CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)'da tekrar tekrar hayat kurtardı — anomali görünmüyorsa önce deneyi, sonra motoru suçla.
- **Başarısız bir saldırı savunmanın kanıtı değildir** ([M18b](M18b_capstone_analitik_tuning.md)) ve **tek girdiyle çalışan bir telafi sınanmış değildir** ([CMP-01](CMP01_window_functions_farklari.md)).
- **Folklora güvenme.** "HAVING yavaştır" ([M05](M05_aggregate_group_by.md)), "CTE bir fence'tir" ([M07](M07_cte.md)), "CHECK yavaşlatır" ([M09](M09_veri_butunlugu.md)), "`LIKE '%..%'` index kullanamaz" ([M10b](M10b_ozel_index_tipleri.md)), "view bir katmandır" ([M15a](M15a_view_materialized_view.md)) — beşi de ölçümle kırıldı.
- **Motor farkı bir dipnot değil, bir semantik farktır.** Aynı SQL iki motorda farklı sonuç verebilir ve **hata vermeyebilir** ([CMP-01](CMP01_window_functions_farklari.md)'in NULL sıralaması, [CMP-02](CMP02_izolasyon_mvcc_farklari.md)'nin varsayılan izolasyonu).

**Buradan sonrası:** Öğrendiğin şey bir motor değil, bir **yöntem**. Yeni bir veritabanı devraldığında yapacakların bu müfredatta yazılı: kataloğu oku ([CMP-03a](CMP03a_plan_dili_fiziksel_yerlesim.md)), desteksiz FK'leri listele ve bilinen-pozitifle doğrula ([M18b](M18b_capstone_analitik_tuning.md)), en pahalı sorguları `EXPLAIN` ile ölç ([M11](M11_query_planner_explain.md)/[M17](M17_performans_tuning.md)), izolasyon seviyesini **davranışsal** olarak test et ([CMP-02](CMP02_izolasyon_mvcc_farklari.md)), ve hiçbir iddiayı ölçmeden yazma.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [CMP-03a — CMP-03a: Planın Dili ve Fiziksel Yerleşim](CMP03a_plan_dili_fiziksel_yerlesim.md)

### 🗂️ Aynı Faz: CMP Karşılaştırma
- [CMP-01 — CMP-01: Window Functions Farkları](CMP01_window_functions_farklari.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](CMP02_izolasyon_mvcc_farklari.md)
- [CMP-03a — CMP-03a: Planın Dili ve Fiziksel Yerleşim](CMP03a_plan_dili_fiziksel_yerlesim.md)

### 💡 Temel Kavramlar
- `index-kilit-hacmi`
- `gap-lock-index`
- `Materialize-türetilmiş-tablo`
- `LATERAL-top-N`
- `Sort-window`
- `tmp_table_size`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
