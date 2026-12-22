---
id: M16b
title: "Güvenlik II — Yetkilendirme + Row-Level Security"
subtitle: "Rol/GRANT, RLS Politikaları, Havuz Sızması, LEAKPROOF"
phase: "Faz-3 Uzmanlık"
difficulty: uzman
motors: [postgresql, mysql, sqlite]
tags:
  - rls
  - yetkilendirme
  - grant
  - revoke
  - row-level-security
  - çok-kiracılı
  - leakproof
prereqs: ["[[M16a_sql_injection|M16a]]"]
next: ["[[M17_performans_tuning|M17]]"]
kavramlar: ["GRANT", "REVOKE", "ROLE", "LOGIN", "INHERIT", "RLS", "POLICY", "USING"]
ozet: "Superuser tuzağı: aynı sorgu m16_kiraci_a ile 3 satır, superuser ile 5 satır. HAVUZ SIZMASI: SET → SET LOCAL."
type: modül
---

# MODÜL [M16b](M16b_yetkilendirme_rls.md): Güvenlik II — Yetkilendirme (Rol/GRANT) + Row-Level Security
## Faz: Uzmanlık | Motor: PG/SQLite/MySQL | Süre: ~4.5 saat

---

### META
- **Bağımlılık:** [M16a](M16a_sql_injection.md) (SQL Injection — saldırıyı kurdu; [M16b](M16b_yetkilendirme_rls.md) hasarı sınırlar)
- **Sonraki:** [M17](M17_performans_tuning.md) (Performans Tuning) · CMP serisi
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m16b.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: superuser.
- **Anahtar kavramlar:** rol modeli (`LOGIN`/grup, `INHERIT`, `SET ROLE`), `GRANT`/`REVOKE`, sütun bazlı yetki, şema `USAGE`, `PUBLIC` tuzağı, `DEFAULT PRIVILEGES`, sahiplik ayrımı, en az yetki (least privilege), Row-Level Security (`ENABLE` vs `FORCE`), superuser/sahip bypass, `POLICY` (`USING` vs `WITH CHECK`, `PERMISSIVE` vs `RESTRICTIVE`), çok kiracılı desen (`current_setting` + `SET LOCAL`, havuz sızması), `security_invoker` view + RLS, matview RLS almaz, `SECURITY DEFINER` + `search_path`, `LEAKPROOF`, `pageinspect` bypass, katman haritası

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)
Bu modülü tamamlayan öğrenci:
- **Hatırlar:** Yetkinin uygulamada değil veritabanında verildiğini; RLS'in `WHERE`'i satır düzeyinde kaçınılmaz kıldığını; superuser'ın RLS'i sessizce atladığını.
- **Anlar:** `GRANT` katmanlarını (USAGE → tablo → sütun), `USING` (okuma) ile `WITH CHECK` (yazma) ayrımını, `PERMISSIVE` (OR) ile `RESTRICTIVE` (AND) birleşimini, bypass hiyerarşisini (superuser > BYPASSRLS > sahip-FORCE'suz).
- **Uygular:** Superuser olmayan rollerle RLS politikası kurar; çok kiracılı izolasyonu `current_setting` + `SET LOCAL` ile yazar; sütun maskeleme ve sahiplik ayrımı uygular.
- **Analiz eder:** Bir view/matview/fonksiyonun RLS'i atlatıp atlatmadığını belirler; `security_invoker` gereğini, `SECURITY DEFINER`'ın kendi yetkilendirmesini uygulaması gerektiğini gösterir.
- **Değerlendirir:** "Hangi katman neyi koruyabilir" haritasını çıkarır; en az yetkinin [M16a](M16a_sql_injection.md) injection hasarını nasıl sınırladığını ölçerek gösterir; havuz sızması riskini teşhis eder.
- **Yeni durumda üretir:** Rol hiyerarşisi + RLS + `SECURITY DEFINER` view/fonksiyonlarından oluşan bütün bir yetkilendirme mimarisi tasarlar ve superuser olmayan rolle doğrular.

---

### 2. NEDEN BU MODÜL VAR?
Bir SaaS uygulaması binlerce şirketin verisini tek veritabanında tutuyor. Her sorgu `WHERE sirket_id = ?` ile yazıldı — uygulama katmanında. Bir gün bir geliştirici rapor ucunda `WHERE`'i unuttu; başka bir şirketin faturaları müşteriye gösterildi. Sonra [M16a](M16a_sql_injection.md)'daki injection açığı çıktı: saldırgan `WHERE`'i tautology ile atlattı ve bütün kiracıların verisini döktü. İki farklı hata, aynı kök sebep: **yetki kararı uygulamada verildi ve uygulama atlatıldı.**

Row-Level Security bu kararı veritabanına taşır: politika tabloya gömülür ve uygulama ne yazarsa yazsın — hatta `SELECT *` bile — satır filtresi çalışır. `WHERE` unutulamaz, injection'la atlatılamaz (çünkü injection uygulama sorgusunu değiştirir, tablo politikasını değil). [M16a](M16a_sql_injection.md) saldırıyı kurdu; [M16b](M16b_yetkilendirme_rls.md) hasarı sınırlar ve savunmayı veritabanına yerleştirir. Bu, "defense in depth"in (savunma derinliği) en somut halidir: bir katman düştüğünde ayakta kalan bir sonraki katman.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

**İki soru, iki sınır.** [M16a](M16a_sql_injection.md) "dışarıdan gelen girdi koda dönüşebilir mi?" sorusunu sordu (uygulama sınırı). [M16b](M16b_yetkilendirme_rls.md) "içeride kim neyi görebilir?" sorusunu sorar (veritabanı sınırı). Bunlar farklı tehdit modelleridir ve farklı araçlarla çözülür.

**Yetki nerede yaşamalı?** İmperatif alışkanlık yetkiyi uygulama koduna koyar: `if (kullanici.rol == 'admin') { ... }`. Sorun: bu kontrol yalnız o kod yolunda çalışır. Başka bir uç, bir rapor, bir migration script, bir injection — hepsi kontrolü atlar. Veritabanı ise **her erişimde** çalışan tek ortak noktadır. Yetki oraya konursa, hangi kod yolundan gelinirse gelinsin uygulanır.

**Erişim kontrolünün üç katmanı (kaba → ince):**
```
  1. NESNE YETKISI (GRANT/REVOKE)  — "bu role bu tabloya erişebilir mi?"  (tablo/sütun düzeyi)
  2. SATIR GÜVENLİĞİ (RLS)         — "bu tablonun HANGİ satırlarını?"     (satır düzeyi)
  3. FONKSİYON SINIRI (DEFINER)    — "kontrollü bir kapıdan mı?"          (yordam düzeyi)
```

**RLS'in çekirdek fikri:** Tabloya bir `WHERE` politikası eklersin; motor her sorguya bu `WHERE`'i **otomatik ve zorunlu** ekler. `USING` okumada hangi satırların görüneceğini, `WITH CHECK` yazmada hangi satırların kabul edileceğini belirler.

**En kritik tuzak (bu modülün belkemiği):** RLS **superuser'ı ve (FORCE olmadan) tablo sahibini atlar.** Bir RLS deneyini superuser ile koşarsan bütün satırları görürsün ve "RLS çalışmıyor" dersin — oysa RLS çalışıyor, sen onun kapsamı dışındasın. [M13a](M13a_transaction_acid_izolasyon.md)'nın "önce deneyin kendisini sorgula" dersinin buradaki karşılığı: **RLS her zaman superuser olmayan bir rolle test edilir.**

**Anahtar sezgi:** Yetkiyi uygulamaya yazarsan bir kez yazıp her yerde hatırlaman gerekir; veritabanına yazarsan bir kez yazarsın ve hiçbir yerde unutamazsın.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
Standart `GRANT`/`REVOKE` ile ayrıcalık yönetimini, rolleri (SQL:1999+) ve sütun düzeyi yetkiyi tanımlar. Row-Level Security **standart dışıdır** — her motorun kendi (veya hiç) uygulaması vardır.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- **Rol = kullanıcı = grup** (tek kavram). `LOGIN` özniteliği bir rolü "kullanıcı" yapar; `NOLOGIN` grup rolü olur. `GRANT grup TO uye` üyelik kurar; `INHERIT` (varsayılan) üyenin grubun yetkilerini otomatik almasını sağlar, `NOINHERIT` ise `SET ROLE` gerektirir.
- **GRANT katmanları:** şema `USAGE` (şemayı görmek) → tablo `SELECT/INSERT/UPDATE/DELETE` → sütun `SELECT(col)`. Sequence için `USAGE`, fonksiyon için `EXECUTE`.
- **`PUBLIC`** sözde-rolü herkesi kapsar. Yeni tabloda `PUBLIC`'e otomatik `SELECT` **yoktur** (güvenli varsayılan); ama `GRANT ... TO PUBLIC` gelecekteki rolleri de kapsar. PG15'ten beri `public` şemasında `CREATE` yetkisi `PUBLIC`'ten kaldırıldı.
- **`ALTER DEFAULT PRIVILEGES`** sonradan yaratılacak nesnelere otomatik yetki verir (dikkat: yeni tablo sessizce erişilebilir olabilir).
- **RLS:** `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` + `CREATE POLICY`. `ENABLE` sahibi ve superuser'ı atlar; `FORCE ROW LEVEL SECURITY` sahibi de kapsar (superuser hâlâ atlar). `BYPASSRLS` rol özniteliği RLS'i atlatır. `USING`/`WITH CHECK`, `PERMISSIVE`(OR)/`RESTRICTIVE`(AND), komut bazlı (`FOR SELECT/INSERT/...`), rol bazlı (`TO rol`).
- **`SECURITY DEFINER`** fonksiyon sahibin bağlamında koşar (RLS'i atlar) → kendi yetkilendirmesini uygulamalı; `SET search_path` ile sabitlenmeli ([M15b](M15b_trigger_plpgsql.md)).
- **`LEAKPROOF`** işareti (yalnız superuser koyar): fonksiyonun hata/yan kanalla veri sızdırmadığı sözü; PG leakproof olmayan qual'ı RLS filtresinin **önüne itmez**.

#### 4.3 SQLite Davranışı [SQLite]
- **Yetkilendirme katmanı YOKTUR.** `GRANT`, `REVOKE`, `CREATE ROLE`, RLS — hepsi **Parse error**. Tek kullanıcılı gömülü bir motor; koruma **dosya sistemi izinleri** ve **uygulama katmanı** ile sağlanır.
- Uygulama düzeyinde `sqlite3_set_authorizer()` C API'si vardır (SQL değil); satır düzeyi filtre yalnız view/uygulama sorgusuyla taklit edilir (zorlanamaz).

#### 4.4 MySQL Davranışı [MySQL]
- **Rol sistemi VAR** (8.0+): `CREATE ROLE`, `GRANT rol TO user`, `SET ROLE`, sütun bazlı `GRANT SELECT (col)`.
- **RLS YOKTUR:** `ENABLE ROW LEVEL SECURITY` → ERROR 1064 (dürüst red). Satır filtresi **`DEFINER`'lı view + `CURRENT_USER()`** ya da saklı yordamla taklit edilir — ama bu **öğütleyicidir**: doğrudan tablo erişimi olan kullanıcı atlar (PG RLS ise tabloda zorlanır). View session değişkeni içeremez (ERROR 1351); eşleme tablosu + `CURRENT_USER()` gerekir.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

> Tüm örnekler izole `test_security` şemasında koştu ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)). **Kritik:** RLS deneyleri superuser olmayan `m16_*` rolleriyle `SET ROLE` üzerinden koşturuldu. Tablolar: `belgeler(id, kiraci, sahip, baslik, icerik)`, `kullanicilar`, `gizli_anahtarlar`, `p_test`. Kurulum (superuser): `psql -d sql_egitim -f seed/tezgah/m16b.sql`, sonra `SET search_path = test_security, public;`. Tezgâh beş `m16_*` rolünü **yetkisiz** kurar; her örnek gereken yetkiyi kendisi verir. Örnekler **sırayla** koşturulur; her yeni politika örneği öncekinin politikasını düşürür (politikalar birikirse `PERMISSIVE` olanlar OR ile birleşir ve sonuçlar değişir — Örnek 14).

#### Örnek 1 — GRANT katmanları: USAGE → tablo → red

```sql
SET ROLE m16_okuyucu;
SELECT eposta FROM kullanicilar LIMIT 1;                 -- (1) USAGE yok
RESET ROLE;
GRANT USAGE ON SCHEMA test_security TO m16_okuyucu;
SET ROLE m16_okuyucu;
SELECT eposta FROM kullanicilar LIMIT 1;                 -- (2) USAGE var, SELECT yok
RESET ROLE;
```

**Çıktı:**
```
-- (1):
ERROR:  relation "kullanicilar" does not exist
-- (2):
ERROR:  permission denied for table kullanicilar
```

**Plan Yorumu:** İki farklı red, iki farklı katman. `USAGE` olmadan rol şemanın **içine erişemez** — niteliksiz ad `search_path`'te çözülemez ve tablo sanki yokmuş gibi görünür ("relation does not exist"). `USAGE` verilince tablo erişilebilir ama içeriği yetkisiz ("permission denied for table"). En az yetki bu iki katmanı ayrı ayrı kurar.

**Ama `USAGE` yokluğu varlığı GİZLEMEZ.** Sistem katalogları herkese okunabilir:
```sql
REVOKE USAGE ON SCHEMA test_security FROM m16_okuyucu;   -- deney icin USAGE'i geri al
SET ROLE m16_okuyucu;
SELECT n.nspname, c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relname = 'kullanicilar';          -- katalog: tablo adlari, sutunlar (pg_attribute) gorunur
SELECT * FROM test_security.kullanicilar;  -- nitelikli ad
RESET ROLE;
GRANT USAGE ON SCHEMA test_security TO m16_okuyucu;      -- sonraki ornekler icin geri ver
```
```
    nspname    |   relname
---------------+--------------
 egitim        | kullanicilar
 test_security | kullanicilar
ERROR:  permission denied for schema test_security
```
Nitelikli ad da şemanın varlığını hata mesajıyla doğrular. `USAGE` bir **erişim** sınırıdır, gizlilik sınırı değil: tablo ve sütun adları katalogdan okunur ([M16a](M16a_sql_injection.md) Örnek 4'ün keşif adımı). Gizli olan **veri**dir; şema yapısını sır sayan bir tasarım güvenli değildir.

#### Örnek 2 — Sütun bazlı GRANT: `parola_hash` hariç

```sql
GRANT SELECT (id, eposta, rol) ON kullanicilar TO m16_okuyucu;
SET ROLE m16_okuyucu;
SELECT id, eposta, rol FROM kullanicilar;      -- izinli sütunlar
SELECT parola_hash FROM kullanicilar;          -- izinsiz sütun
RESET ROLE;
```

**Çıktı:**
```
 id |     eposta      |  rol
----+-----------------+-------
  1 | ali@ornek.com   | uye
  2 | veli@ornek.com  | uye
  3 | admin@ornek.com | admin
(3 rows)

ERROR:  permission denied for table kullanicilar
```

**Plan Yorumu:** Sütun düzeyi yetki hassas sütunları (`parola_hash`, TC kimlik, maaş) sorgudan tamamen çıkarır — [M04b](M04b_planner_secimi.md) §8'in "hassas sütun ayrı korunmalı" borcuna kısmi cevap. Not: `SELECT *` bu tabloda artık "permission denied" verir, çünkü `*` izinsiz sütunu da ister. Uygulama açık sütun listesi yazmalı.

#### Örnek 3 — PUBLIC tuzağı + DEFAULT PRIVILEGES

```sql
CREATE TABLE herkes_gorur (id int, veri text);  INSERT INTO herkes_gorur VALUES (1, 'a');
GRANT USAGE ON SCHEMA test_security TO m16_saldirgan;
SET ROLE m16_saldirgan; SELECT * FROM herkes_gorur; RESET ROLE;   -- (a) yetki yok
GRANT SELECT ON herkes_gorur TO PUBLIC;
SET ROLE m16_saldirgan; SELECT * FROM herkes_gorur; RESET ROLE;   -- (b) PUBLIC açtı
-- DEFAULT PRIVILEGES: sonradan yaratılan tablo otomatik yetki alır
ALTER DEFAULT PRIVILEGES IN SCHEMA test_security GRANT SELECT ON TABLES TO m16_okuyucu;
CREATE TABLE sonradan (id int, x text);  INSERT INTO sonradan VALUES (7, 'gizli-degil');
SET ROLE m16_okuyucu; SELECT * FROM sonradan; RESET ROLE;         -- (c) otomatik
```

**Çıktı:**
```
-- (a): ERROR:  permission denied for table herkes_gorur
-- (b):  id | veri
        ----+------
          1 | a
-- (c):  id |      x
        ----+-------------
          7 | gizli-degil
```

**Plan Yorumu:** İki sessiz genişleme kaynağı. `TO PUBLIC` bir tabloyu **gelecekteki roller dahil** herkese açar — geri almayı unutmak kolaydır. `DEFAULT PRIVILEGES` sonradan yaratılan her tabloya otomatik yetki basar; migration'la yeni tablo eklendiğinde beklenmedik erişim doğar. Denetim: `\ddp` (default privileges) ve `\dp` (tablo yetkileri) düzenli incelenmeli.

#### Örnek 4 — Sahiplik ayrımı: uygulama yazar, şemayı değiştiremez ([M09](M09_veri_butunlugu.md) borcu)

```sql
GRANT USAGE ON SCHEMA test_security TO m16_uygulama;   -- sema kapisi (Ornek 1)
GRANT SELECT, INSERT, UPDATE, DELETE ON kullanicilar TO m16_uygulama;
GRANT USAGE ON SEQUENCE kullanicilar_id_seq TO m16_uygulama;
SET ROLE m16_uygulama;
INSERT INTO kullanicilar (eposta,parola_hash) VALUES ('yeni@ornek.com','h') RETURNING id;
ALTER TABLE kullanicilar DROP CONSTRAINT kullanicilar_pkey;   -- şema değişikliği
DROP TABLE kullanicilar;
RESET ROLE;
```

**Çıktı:**
```
 id
----
  4
INSERT 0 1
ERROR:  must be owner of table kullanicilar
ERROR:  must be owner of table kullanicilar
```

**Plan Yorumu:** Uygulama rolü veri yazar (id=4) ama `ALTER`/`DROP` "must be owner of table" ile reddedilir. Bu [M09](M09_veri_butunlugu.md) §9.3'ün açık borcunu kapatır: ele geçirilmiş bir uygulama tek `ALTER TABLE` ile constraint'leri silememelidir. Kural: **uygulama rolü tabloların sahibi olmamalı.** Sahip ayrı bir migration/DBA rolü olur; uygulama yalnız DML yetkisi alır.

#### Örnek 5 — RLS ve SUPERUSER TUZAĞI (bu modülün belkemiği) ★

```sql
GRANT USAGE ON SCHEMA test_security TO m16_kiraci_a, m16_kiraci_b;
GRANT SELECT, INSERT, UPDATE, DELETE ON belgeler TO m16_kiraci_a, m16_kiraci_b;
GRANT USAGE ON SEQUENCE belgeler_id_seq TO m16_kiraci_a, m16_kiraci_b;   -- Ornek 7'nin INSERT'i icin
ALTER TABLE belgeler ENABLE ROW LEVEL SECURITY;
CREATE POLICY kendi_belgen ON belgeler USING (sahip = current_user);
-- (1) superuser OLMAYAN rol:
SET ROLE m16_kiraci_a;
SELECT current_user AS ben, id, kiraci, baslik FROM belgeler ORDER BY id;
RESET ROLE;
-- (2) AYNI sorgu superuser 'postgres' ile:
SELECT current_user AS ben, id, kiraci, baslik FROM belgeler ORDER BY id;
```

**Çıktı:**
```
-- (1) m16_kiraci_a:                    -- (2) superuser postgres:
     ben      | id | kiraci |  baslik         ben    | id | kiraci |  baslik
--------------+----+--------+---------    ----------+----+--------+---------
 m16_kiraci_a |  1 | a      | A-gizli-1    postgres |  1 | a      | A-gizli-1
 m16_kiraci_a |  2 | a      | A-gizli-2    postgres |  2 | a      | A-gizli-2
 m16_kiraci_a |  5 | a      | A-gizli-3    postgres |  3 | b      | B-gizli-1
(3 rows)                                   postgres |  4 | b      | B-gizli-2
                                           postgres |  5 | a      | A-gizli-3
                                          (5 rows)
```

**Plan Yorumu:** `m16_kiraci_a` **3 satır** (yalnız kendi), superuser `postgres` **5 satır** (hepsi — RLS sessizce atlandı). Bu deneyi superuser ile koşsaydım "RLS filtrelemedi, çalışmıyor" derdim — oysa RLS çalışıyor, superuser kapsam dışı. Bu, [M13a](M13a_transaction_acid_izolasyon.md) "önce deneyin kendisini sorgula" + [M10b](M10b_ozel_index_tipleri.md) "test mekanizmayı sınamıyor" dersinin güvenlik karşılığı ve modülün ölçüm disiplininin temeli.

#### Örnek 6 — `FORCE`: sahip de filtrelenir, superuser hâlâ atlar

```sql
CREATE TABLE belgeler2 (id serial PRIMARY KEY, sahip text NOT NULL, baslik text);
INSERT INTO belgeler2 (sahip,baslik) VALUES
 ('m16_uygulama','U-1'),('m16_kiraci_a','A-1'),('m16_uygulama','U-2');
ALTER TABLE belgeler2 OWNER TO m16_uygulama;          -- sahip: superuser DEĞİL
ALTER TABLE belgeler2 ENABLE ROW LEVEL SECURITY;
CREATE POLICY p2 ON belgeler2 USING (sahip = current_user);
SET ROLE m16_uygulama; SELECT count(*) FROM belgeler2; RESET ROLE;   -- ENABLE: sahip atlar
ALTER TABLE belgeler2 FORCE ROW LEVEL SECURITY;
SET ROLE m16_uygulama; SELECT count(*) FROM belgeler2; RESET ROLE;   -- FORCE: sahip filtreli
SELECT count(*) FROM belgeler2;                                      -- superuser: hâlâ hepsi
```

**Çıktı:**
```
-- ENABLE, sahip m16_uygulama:  3    (hepsi — sahip atlar)
-- FORCE, sahip m16_uygulama:   2    (yalnız kendi — filtreli)
-- superuser postgres:             3    (FORCE'u bile atlar)
```

**Plan Yorumu:** Tam bypass hiyerarşisi: **superuser > sahip(FORCE'suz) > (FORCE ile) herkes**. `ENABLE` yeterli değil çünkü sahip atlar — uygulama rolü sahne arkasında tablonun sahibiyse RLS boşa çıkar (Örnek 4'ün sahiplik ayrımı bu yüzden RLS'in de ön şartı). `FORCE` sahibi kapsar; superuser'ı hiçbir şey durdurmaz (onu `NOSUPERUSER` + ayrı DBA rolüyle sınırlarsın).

#### Örnek 7 — `USING` (okuma) vs `WITH CHECK` (yazma) — ve bir düzeltme

İlk deneyimde "USING yalnız okumayı kısıtlar, A başkasının adına yazabilir mi?" diye test ettim; **yazma da reddedildi.** Sebep: PG'de `WITH CHECK` yokken `USING` ifadesi yazmada da çift görevli çalışır. Doğru ayrım okuma ve yazma kapsamı **farklı** olduğunda görünür:

```sql
DROP POLICY kendi_belgen ON belgeler;              -- Ornek 5'in politikasi: birikmesin
INSERT INTO belgeler (kiraci,sahip,baslik,icerik)  -- ayni kiracida BASKA sahipli bir satir
  VALUES ('a','m16_kiraci_x','baskasi','...');
CREATE POLICY kiraci_oku_kendi_yaz ON belgeler
  USING (kiraci = right(current_user::text, 1))   -- GENİŞ okuma: kiracının tüm satırları
  WITH CHECK (sahip = current_user);              -- DAR yazma: yalnız kendi adına
SET ROLE m16_kiraci_a;
SELECT id, sahip, baslik FROM belgeler ORDER BY id;                                   -- okuma
INSERT INTO belgeler (kiraci,sahip,baslik,icerik) VALUES ('a','m16_kiraci_b','x','y'); -- red
INSERT INTO belgeler (kiraci,sahip,baslik,icerik) VALUES ('a','m16_kiraci_a','ok','z')
  RETURNING id, sahip;                                                                 -- geçer
RESET ROLE;
```

**Çıktı:**
```
-- OKUMA (kiraci=a, sahibi başkası olsa bile):
 id |    sahip     |  baslik
----+--------------+-----------
  1 | m16_kiraci_a | A-gizli-1
  2 | m16_kiraci_a | A-gizli-2
  5 | m16_kiraci_a | A-gizli-3
  6 | m16_kiraci_x | baskasi        <- farklı sahip, aynı kiracı: OKUNUR
(4 rows)
-- YAZMA başkası adına:  ERROR:  new row violates row-level security policy for table "belgeler"
-- YAZMA kendi adına:    id | sahip
                          8 | m16_kiraci_a   (INSERT 0 1; id=7'yi reddedilen INSERT tüketti)
```

**Plan Yorumu:** `USING` okuma kapsamını (kiracının tüm satırları, sahibi kim olursa olsun) belirledi; `WITH CHECK` yazma kapsamını (yalnız kendi adına) daralttı. **Düzeltme ([M13a](M13a_transaction_acid_izolasyon.md) dersi):** `WITH CHECK` belirtilmezse `USING` ifadesi hem okumayı hem yazmayı yönetir — "USING sadece okuma" yanlış bir beklentidir. Farklı okuma/yazma kuralı istiyorsan **ikisini de açıkça yaz.**

#### Örnek 8 — Çok kiracılı üretim deseni: `current_setting`

```sql
DROP POLICY kiraci_oku_kendi_yaz ON belgeler;      -- Ornek 7'nin politikasi: birikmesin
GRANT SELECT ON belgeler TO m16_uygulama;          -- tek uygulama rolu, tum kiracilar
CREATE POLICY kiraci_izolasyon ON belgeler
  USING (kiraci = current_setting('app.kiraci', true));   -- kimlik oturum değişkeninden
SET ROLE m16_uygulama;
SELECT set_config('app.kiraci','a',false); SELECT count(*) FROM belgeler;   -- kiraci a
SELECT set_config('app.kiraci','b',false); SELECT count(*) FROM belgeler;   -- kiraci b
RESET ROLE;
```

**Çıktı:**
```
 a_gordu       b_gordu
---------      ---------
       5             2
```

**Plan Yorumu:** Kiracı kimliği **rolden değil oturum değişkeninden** gelir — uygulama her istekte `SET app.kiraci` yapar, tek bir DB rolü tüm kiracılara hizmet eder. `current_setting(..., true)` ikinci argümanı (`missing_ok`) kritik: değişken atanmamışsa hata değil `NULL` döner ve `kiraci = NULL` asla doğru olmaz → **kimlik yoksa satır yok** (fail-closed). Bu güvenli varsayılan Örnek 9'da doğrulanıyor.

#### Örnek 9 — Havuz sızması: `SET` (oturum) vs `SET LOCAL` (işlem) ★

> **Ön adım:** Örnek 8 `app.kiraci`'yi oturum düzeyinde `'b'` bıraktı. Temiz bir bağlantıyı taklit etmek için önce sıfırla; aksi halde aşağıdaki "doğru" kısım da eski değeri görür ve deney yanlış sonuç verir.

```sql
RESET app.kiraci;                                    -- temiz bağlantı taklidi
-- SIZMA: oturum-düzeyi set_config(...,false) bağlantıda KALIR
SET ROLE m16_uygulama;
SELECT set_config('app.kiraci','a',false);          -- istek 1
-- ... uygulama sıfırlamadı; istek 2 AYNI havuz bağlantısında:
SELECT current_setting('app.kiraci',true) AS gorulen, count(*) FROM belgeler;
RESET ROLE;
RESET app.kiraci;                                    -- yeni, temiz bir bağlantı daha
-- DOĞRU: SET LOCAL işlem sonunda düşer
SET ROLE m16_uygulama;
BEGIN;
  SELECT set_config('app.kiraci','a',true);         -- yalnız bu işlemde
  SELECT count(*) FROM belgeler;
COMMIT;
SELECT current_setting('app.kiraci',true) AS gorulen, count(*) FROM belgeler;  -- işlem sonrası
RESET ROLE;
```

**Çıktı:**
```
-- SIZMA (istek 2, sıfırlanmadı):   gorulen | count
                                    --------+-------
                                    a       |     5      <- önceki kiracının verisi SIZDI
-- SET LOCAL, işlem içi:            count = 5
-- SET LOCAL, işlem sonrası:        gorulen | count
                                    --------+-------
                                    ''      |     0      <- düştü, fail-closed
```

**Plan Yorumu:** Oturum-düzeyi `SET` bağlantı havuzunda **çapraz kiracı sızıntısı** yaratır: bağlantı bir sonraki isteğe geri döndüğünde önceki kiracının kimliği hâlâ aktiftir. `SET LOCAL` (veya `set_config(...,true)`) kimliği işleme bağlar; `COMMIT`'te **işlem başındaki değere** döner. İşlem başında değer boştuysa sonuç 0 satırdır (fail-closed). Bu yüzden ön adımdaki `RESET` deneyin parçasıdır: işlemden önce oturumda bir kiracı kalmışsa `SET LOCAL` onu geri getirir.

**İnce nokta — NULL değil boş metin:** Değişken bu oturumda hiç tanımlanmadıysa `current_setting('app.kiraci', true)` NULL döner. Bir kez tanımlanıp sıfırlandıysa `''` (boş metin) döner. İki durumda da `kiraci = ...` eşleşmez, ama politikayı `kiraci = nullif(current_setting('app.kiraci', true), '')` diye yazmak niyeti açık eder. Havuzcu (ör. PgBouncer transaction mode) bağlantıyı başka istemciye verirken oturum ayarlarını sıfırlamayabilir. Kural aynı: kimliği yalnız işlem içinde ata. Bu, [M14](M14_kilitler_deadlock.md) advisory lock'un havuzda sızması dersinin (`pg_advisory_xact_lock`) birebir kardeşidir. **Kural: RLS kimliğini daima `SET LOCAL` ile, işlem içinde ata.**

#### Örnek 10 — En az yetki [M16a](M16a_sql_injection.md) injection'ını sınırlar ([M16a](M16a_sql_injection.md) borcu) ★

[M16a](M16a_sql_injection.md) Örnek 3'te UNION saldırısı `gizli_anahtarlar`'ı sızdırmıştı — çünkü rol o tabloyu görüyordu. Uygulama rolü o tabloya hiç yetki almazsa:

```sql
GRANT SELECT ON urunler TO m16_uygulama;   -- gizli_anahtarlar'a yetki YOK
SET ROLE m16_uygulama;
SELECT ad, fiyat FROM urunler WHERE ad=''
UNION SELECT servis || ': ' || anahtar, NULL FROM gizli_anahtarlar;   -- M16a Ornek 3'un yuku
RESET ROLE;
```

**Çıktı:**
```
ERROR:  permission denied for table gizli_anahtarlar
```

**Plan Yorumu:** [M16a](M16a_sql_injection.md)'da başarılı olan **aynı** injection artık "permission denied" ile çöküyor. [M16a](M16a_sql_injection.md)'da bu "iddia edildi ama ölçülmedi" idi; burada ölçüldü. **Defense in depth kanıtı:** injection uygulama sınırını ([M16a](M16a_sql_injection.md)) aşsa bile, en az yetki hasarı sınırlar — rol göremediği tabloyu injection'la da çıkaramaz. Katmanlar bağımsız çalışır.

#### Örnek 11 — View + RLS: normal view atlar, `security_invoker` uyar ([M15a](M15a_view_materialized_view.md) borcu) ★

```sql
CREATE VIEW belge_view AS SELECT id, kiraci, sahip, baslik FROM belgeler;  -- sahip: postgres (superuser)
GRANT SELECT ON belge_view TO m16_kiraci_a;
SET ROLE m16_kiraci_a; SELECT set_config('app.kiraci','a',false);
SELECT count(*) FROM belge_view;                          -- normal view
RESET ROLE;
ALTER VIEW belge_view SET (security_invoker = true);
SET ROLE m16_kiraci_a; SELECT set_config('app.kiraci','a',false);
SELECT count(*) FROM belge_view;                          -- security_invoker
RESET ROLE;
```

**Çıktı:**
```
-- normal view (sahip=postgres superuser):   7    (RLS postgres bağlamında -> ATLANDI)
-- security_invoker=true:                  5    (RLS kiraci_a bağlamında -> uygulandı)
```

**Plan Yorumu:** Normal view sahibinin (superuser postgres) bağlamında RLS'i değerlendirir → **7 satırın hepsi, RLS atlandı** — view bir güvenlik deliği! `security_invoker=true` (PG15+) RLS'i **sorgulayanın** bağlamında değerlendirir → 5 satır (kiracı a). [M15a](M15a_view_materialized_view.md) "view bir yetki köprüsüdür" dersinin RLS'teki en tehlikeli hali: RLS'li tablonun üstündeki her normal view potansiyel bir bypass. Denetim: `reloptions`'ta `security_invoker=true` olmayan her view, RLS'li tablo üstünde bir kaçak.

#### Örnek 12 — Matview RLS ALMAZ ([M15a](M15a_view_materialized_view.md) borcu) ★

```sql
CREATE MATERIALIZED VIEW belge_mv AS SELECT id, kiraci, sahip, baslik FROM belgeler;
GRANT SELECT ON belge_mv TO m16_kiraci_a;
ALTER MATERIALIZED VIEW belge_mv ENABLE ROW LEVEL SECURITY;      -- ?
ALTER MATERIALIZED VIEW belge_mv SET (security_invoker = true);  -- ?
SET ROLE m16_kiraci_a; SELECT set_config('app.kiraci','a',false);
SELECT count(*) AS mv, string_agg(DISTINCT kiraci,',') FROM belge_mv;
RESET ROLE;
```

**Çıktı:**
```
ERROR:  ALTER action ENABLE ROW SECURITY cannot be performed on relation "belge_mv"
DETAIL:  This operation is not supported for materialized views.
ERROR:  unrecognized parameter "security_invoker"
 mv | string_agg
----+-----------
  7 | a,b
```

**Plan Yorumu:** Matview'e RLS de `security_invoker` de **kurulamaz** (ikisi de reddedildi); kiracı a matview'de **7 satırın hepsini** görür, her iki kiracı (a,b) dahil. Yenileme sorgusu sahibin (superuser) bağlamında koşup RLS'i atlar ve her şeyi fiziksel kopyalar. **Her matview, RLS'li tablonun kapatılamaz bir köprüsü + fiziksel kopyasıdır.** Koruma yenileme sorgusunun `WHERE`'ine yazılmak zorunda; kimlik taşıyan sütun kopyaya hiç sokulmamalı ([M15a](M15a_view_materialized_view.md): agregasyon burada anonimleştirme aracı). [M13b](M13b_mvcc_icten_disa.md) "veriyi kopyalamak erişim kontrolünü kopyalamaz" ile aynı aile.

#### Örnek 13 — `SECURITY DEFINER` + `search_path` + RLS: kontrollü kapı ([M15b](M15b_trigger_plpgsql.md) borcu)

```sql
RESET app.kiraci;                                  -- Ornek 11-12'den kalan oturum kimligini temizle
CREATE FUNCTION kiraci_belge_sayisi(p_kiraci text)
  RETURNS bigint LANGUAGE sql
  SECURITY DEFINER
  SET search_path = test_security, pg_temp          -- M15b: search_path SABİTLE
AS $$ SELECT count(*) FROM belgeler WHERE kiraci = p_kiraci $$;
REVOKE EXECUTE ON FUNCTION kiraci_belge_sayisi(text) FROM PUBLIC;   -- M15b Ornek 16b: varsayilan herkese acik
GRANT  EXECUTE ON FUNCTION kiraci_belge_sayisi(text) TO m16_kiraci_a;
SET ROLE m16_kiraci_a;
SELECT kiraci_belge_sayisi('a') AS a, kiraci_belge_sayisi('b') AS b;  -- fonksiyonla
SELECT count(*) FROM belgeler;                                        -- doğrudan
RESET ROLE;
SELECT proname, prosecdef, proconfig FROM pg_proc WHERE proname='kiraci_belge_sayisi';
```

**Çıktı:**
```
 a | b            count            proname       | prosecdef |         proconfig
---+---     -->   -------   +      --------------+-----------+----------------------------
 5 | 2             0               kiraci_belge_sayisi | t   | {"search_path=test_security, pg_temp"}
```

**Plan Yorumu:** `SECURITY DEFINER` fonksiyon sahibin bağlamında koşar (RLS'i atlar) ama **kendi filtresini** uygular → kontrollü kapı: kiracı a fonksiyonla sayı alır (a=5, b=2), doğrudan tabloya eremez (0). **Fonksiyon RLS'i atladığı için yetkilendirmeden tamamen kendisi sorumludur** — burada yazar bilinçli olarak kiracılar arası sayı açmış; kiracı izolasyonu isteseydi `p_kiraci` yerine çağıranın kimliğiyle filtrelerdi. `search_path` sabitlenmiş ([M15b](M15b_trigger_plpgsql.md) saldırısı kapalı); `proconfig` ile denetlenir. `REVOKE ... FROM PUBLIC` olmasaydı `GRANT` almamış **her** rol (ör. `m16_kiraci_b`, `m16_saldirgan`) de bu kapıdan geçebilirdi — fonksiyonların `EXECUTE` yetkisi varsayılan olarak `PUBLIC`'tedir ([M15b](M15b_trigger_plpgsql.md) Örnek 16b). `SET search_path` olmadan bu fonksiyon [M15b](M15b_trigger_plpgsql.md)'deki ayrıcalık yükseltmeye açık olurdu.

#### Örnek 14 — `PERMISSIVE` (OR) vs `RESTRICTIVE` (AND)

```sql
CREATE TABLE p_test (id int, kiraci text, gizli boolean);
INSERT INTO p_test VALUES (1,'a',false),(2,'a',true),(3,'b',false);
ALTER TABLE p_test ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON p_test TO m16_kiraci_a;
CREATE POLICY perm_kiraci ON p_test AS PERMISSIVE USING (kiraci = 'a');
CREATE POLICY perm_acik   ON p_test AS PERMISSIVE USING (gizli = false);
SET ROLE m16_kiraci_a; SELECT id FROM p_test ORDER BY id; RESET ROLE;   -- iki PERMISSIVE
CREATE POLICY rest_gizli ON p_test AS RESTRICTIVE USING (gizli = false);
SET ROLE m16_kiraci_a; SELECT id FROM p_test ORDER BY id; RESET ROLE;   -- + RESTRICTIVE
```

**Çıktı:**
```
-- iki PERMISSIVE (kiraci=a OR gizli=false):        1, 2, 3   (hepsi)
-- + RESTRICTIVE ((...) AND gizli=false):           1, 3      (id=2 gizli=true düştü)
```

**Plan Yorumu:** `PERMISSIVE` politikalar **OR** ile birleşir (biri bile izin verirse satır görünür) — yetkiyi **genişletir**. `RESTRICTIVE` politika sonuca **AND** ile eklenir (hepsi sağlanmalı) — yetkiyi **daraltır**. Kural: temel erişimi PERMISSIVE ile kur, aşılmaması gereken sınırı (ör. "gizli satırları asla") RESTRICTIVE ile ekle. Yalnız RESTRICTIVE yazarsan (PERMISSIVE yoksa) hiçbir satır görünmez — en az bir PERMISSIVE gerekir.

#### Örnek 15 — `LEAKPROOF`: PG, RLS qual'ını sızdırıcı fonksiyonun önünde tutar

```sql
CREATE FUNCTION sizdir(t text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN RAISE NOTICE 'FONKSIYON GORDU: %', t; RETURN true; END $$;   -- leakproof DEĞİL
UPDATE p_test SET kiraci='GIZLI_ISARET' WHERE id=2;                -- gizli (gizli=true) satıra işaret
SET ROLE m16_kiraci_a;
SELECT id FROM p_test WHERE sizdir(kiraci) ORDER BY id;
EXPLAIN (COSTS OFF) SELECT id FROM p_test WHERE sizdir(kiraci);
RESET ROLE;
```

**Çıktı:**
```
NOTICE:  FONKSIYON GORDU: a
NOTICE:  FONKSIYON GORDU: b          <- 'GIZLI_ISARET' YOK: sızmadı
 id
----
  1
  3
-- EXPLAIN:
 Seq Scan on p_test
   Filter: ((NOT gizli) AND ((kiraci = 'a'::text) OR (NOT gizli)) AND sizdir(kiraci))
```

**Plan Yorumu:** Gizli satırın işareti (`GIZLI_ISARET`) fonksiyona **hiç görünmedi** — leakproof olmayan `sizdir()` yalnız RLS'in izin verdiği satırların değerlerini (a, b) gördü. EXPLAIN sırası bunu kanıtlıyor: RLS qualleri (`(NOT gizli) AND (...)`) **önce**, kullanıcı fonksiyonu **sonra**. PG leakproof olmayan qual'ı RLS filtresinin altına itmez. **Uyarı:** bir fonksiyonu `LEAKPROOF` işaretlersen (yalnız superuser koyar) PG onu aşağı itebilir ve o zaman sızabilir — `LEAKPROOF` fonksiyonun hata/yan kanalla sızdırmadığı **sözüdür**, hafife alınmamalı.

#### Örnek 16 — `pageinspect` her katmanı atlar ([M13b](M13b_mvcc_icten_disa.md) borcu) + bir incelik

```sql
CREATE EXTENSION IF NOT EXISTS pageinspect SCHEMA test_security;
SELECT count(*) AS ham_tuple FROM heap_page_items(get_raw_page('p_test', 0));  -- ham sayfa
-- normal role açmayı dene:
GRANT EXECUTE ON FUNCTION heap_page_items(bytea) TO m16_saldirgan;
SET ROLE m16_saldirgan;
SELECT count(*) FROM heap_page_items(get_raw_page('p_test',0));
RESET ROLE;
```

**Çıktı:**
```
 ham_tuple
-----------
         4            <- RLS'in gizlediği id=2 + UPDATE'in ölü versiyonu dahil (superuser)
-- m16_saldirgan:
ERROR:  must be superuser to use raw page functions
```

**Plan Yorumu:** `pageinspect` ham sayfayı okur — RLS'i, sütun iznini, view'i **hepsini atlar** (4 ham tuple, RLS'nin gizlediği satır dahil). **İncelik ([M13b](M13b_mvcc_icten_disa.md)'yi inceltir):** `get_raw_page` kendi içinde superuser kontrolü yapar ("must be superuser"), yani düz `GRANT EXECUTE` bunu açmaz — asıl sınır superuser'dır. Ama superuser'a ait bir `SECURITY DEFINER` fonksiyon bunu sarmalarsa köprü yine kurulur. **Kural: superuser erişimi RLS'in üstündedir; hassas veride superuser sayısını sınırla, `pageinspect`'i üretimde kalıcı kurma, `public`'e asla.**

#### Örnek 17 — Motor: MySQL RLS yok → DEFINER view taklidi; SQLite yetki yok

```sql
-- MySQL: RLS reddedilir
ALTER TABLE belgeler ENABLE ROW LEVEL SECURITY;    -- ERROR 1064
-- MySQL RLS taklidi: DEFINER view + CURRENT_USER() eşlemesi
CREATE TABLE kullanici_kiraci (kullanici VARCHAR(80) PRIMARY KEY, kiraci CHAR(1));
INSERT INTO kullanici_kiraci VALUES (CURRENT_USER(),'a');
CREATE OR REPLACE VIEW belge_kiraci AS SELECT b.* FROM belgeler b
  WHERE b.kiraci = (SELECT kiraci FROM kullanici_kiraci WHERE kullanici=CURRENT_USER());
SELECT * FROM belge_kiraci;
```

**Çıktı:**
```
-- ENABLE ROW LEVEL SECURITY:  ERROR 1064 (RLS YOK, dürüst red)
-- (session değişkeni view'de:  ERROR 1351 -> eşleme tablosu gerekti)
-- belge_kiraci (CURRENT_USER eşlemesi a):
+----+--------+-------+--------+
| id | kiraci | sahip | baslik |
+----+--------+-------+--------+
|  1 | a      | ali   | A1     |
|  2 | a      | ali   | A2     |
+----+--------+-------+--------+
-- security_type: DEFINER
-- SQLite:  GRANT / ENABLE ROW LEVEL SECURITY -> Parse error (yetki katmanı HİÇ YOK)
```

**Plan Yorumu:** MySQL'de RLS yok (ERROR 1064) ama rol + sütun yetkisi + view var; satır filtresi `DEFINER` view + `CURRENT_USER()` eşlemesiyle taklit edilir (session değişkeni view'de yasak — ERROR 1351). **Fark kritik:** MySQL taklidi **öğütleyicidir** — doğrudan tablo erişimi olan kullanıcı view'i atlar; PG RLS ise **tabloda** zorlanır, atlanamaz (superuser hariç). SQLite'ta yetki katmanı hiç yoktur (GRANT/RLS Parse error); koruma dosya izinleri + uygulama katmanındadır. Taşınabilir satır güvenliği yalnız PG'de gerçek anlamda mümkündür.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle:** Örnek 5'i koştur. Önce `m16_kiraci_a` ile 3 satır al, sonra superuser ile 5 satır al. `\d belgeler` ile politikayı gör. Superuser tuzağını kendi gözünle doğrula: aynı sorgu, iki rol, iki sonuç.

**SV2 — Modifiye Et & Hipotez Kur:** Örnek 8'deki `current_setting` politikasını al. Hipotez: `set_config('app.kiraci', 'c', ...)` (var olmayan kiracı) kaç satır döndürür? `app.kiraci` hiç atanmazsa? Önce tahmin et, sonra koştur. `current_setting(..., true)` ile `current_setting(..., false)` arasındaki farkı (ikincisi atanmamışta **hata** verir) gözlemle — hangisi fail-closed?

**SV3 — Sıfırdan Yaz:** `p_test` benzeri bir `siparisler` tablosu kur (`kiraci`, `tutar`, `iptal boolean`). İki politika yaz: (1) PERMISSIVE — kullanıcı kendi kiracısının siparişlerini görür; (2) RESTRICTIVE — iptal edilmiş siparişler (`iptal=true`) hiç kimseye görünmez. `m16_kiraci_a` ile doğrula: kendi kiracısının iptal edilmemiş siparişleri görünür, iptal edilenler görünmez, başka kiracının hiçbiri görünmez. Çıktıyı kaydet.

**SV4 — Üretim Senaryosu (ZORUNLU — bu tamamlanmadan [M17](M17_performans_tuning.md)'ye geçme):** Bütün bir yetkilendirme mimarisi kur: (a) `app_dba` (tablo sahibi, migration) ve `app_web` (yalnız DML) rollerini ayır — sahiplik ayrımı (Örnek 4); (b) `belgeler` üstünde `FORCE` RLS + `current_setting('app.kiraci')` politikası (Örnek 6, 8); (c) uygulama rolüne `gizli_anahtarlar`'a **hiç** yetki verme (Örnek 10); (d) kontrollü bir rapor için `SECURITY DEFINER` + sabitlenmiş `search_path` fonksiyon (Örnek 13); (e) hassas sütunu (`icerik`) `security_invoker=true` view'le maskele (Örnek 11). Sonra dört saldırıyı dene ve hepsinin savuşturulduğunu göster: (1) `app_web` ile başka kiracının verisini oku (RLS), (2) `app_web` ile `DROP TABLE` (sahiplik), (3) `app_web` ile [M16a](M16a_sql_injection.md) UNION injection'ıyla `gizli_anahtarlar` (en az yetki), (4) `app_web` ile `SET LOCAL` sızması (işlem sonrası fail-closed). Her savunmanın hangi katmanı temsil ettiğini bir cümleyle yaz.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

| # | Anti-pattern | Neden yanlış | Doğrusu | Kanıt |
|---|---|---|---|---|
| T1 | RLS'i superuser ile test etmek | Superuser RLS'i atlar → "çalışmıyor" yanılsaması | Daima `m16_*` (superuser olmayan) rol | Örnek 5 |
| T2 | `ENABLE` yeter sanmak | Sahip (uygulama tabloyu sahipse) atlar | `FORCE` + sahiplik ayrımı | Örnek 4, 6 |
| T3 | "USING sadece okuma" | `WITH CHECK` yoksa USING yazmada da çalışır | İkisini de açıkça yaz | Örnek 7 |
| T4 | Kiracı kimliğini `SET` (oturum) ile atamak | Havuzda çapraz kiracı sızar | `SET LOCAL` / `set_config(...,true)` | Örnek 9 |
| T5 | RLS'li tablo üstünde normal view | View sahibin (belki superuser) bağlamında RLS'i atlar | `security_invoker=true` | Örnek 11 |
| T6 | RLS'li tabloyu matview'e almak | Matview RLS almaz, her şeyi kopyalar | Koruma REFRESH `WHERE`'inde | Örnek 12 |
| T7 | `SECURITY DEFINER` fonksiyona güvenip filtresiz bırakmak | RLS atlanır, fonksiyon tek sorumlu | Fonksiyon kendi yetkisini uygular + `SET search_path` | Örnek 13 |
| T8 | Uygulama rolüne geniş `GRANT` | Injection hasarı büyür | En az yetki (hassas tabloya hiç yetki yok) | Örnek 10 |
| T9 | `GRANT ... TO PUBLIC` | Gelecekteki roller dahil herkes | Belirli role GRANT + `\dp` denetimi | Örnek 3 |

**En sinsi:** T1 (superuser tuzağı) — çünkü RLS'i "kurdum ama çalışmıyor" diye tamamen terk etmeye yol açar. §16'da önden uyarıldı, modül boyunca disiplinle uygulandı.

---

### 8. GÜVENLİK GÖZÜYLE — HANGİ KATMAN NEYİ KORUYABİLİR (harita)

Bu modülün tamamı güvenliktir; devralınan borçları tek bir katman haritasında birleştiriyoruz:

| Katman | Korur | Atlanır / sınırı |
|---|---|---|
| Nesne yetkisi (`GRANT`) | Rol-tablo-sütun erişimi | Sahip/superuser; injection tabloyu görebilen rolde işler |
| RLS `ENABLE` | Satır düzeyi okuma/yazma | **Superuser, sahip (FORCE'suz), BYPASSRLS** |
| RLS `FORCE` | Sahibi de kapsar | Superuser hâlâ atlar |
| `security_invoker` view | View'in RLS'i sorgulayan bağlamında değerlendirmesi | Varsayılan (invoker'sız) view RLS'i atlar |
| Matview | **RLS ALMAZ** (fiziksel kopya) | Koruma yalnız REFRESH `WHERE`'inde |
| `SECURITY DEFINER` + `search_path` | Kontrollü kapı | Fonksiyon kendi yetkilendirmesini yapmazsa açık |
| `LEAKPROOF` disiplini | Yan-kanal sızıntısı (RLS qual önce) | Yanlış `LEAKPROOF` işareti sızdırır |
| `pageinspect` / superuser | — (koruma değil, **delik**) | Superuser her katmanı atlar; üretimde kurma |

**Merkez ilke — defense in depth:** [M16a](M16a_sql_injection.md) injection'ı uygulama sınırında kapatır; [M16b](M16b_yetkilendirme_rls.md) hasarı veritabanı sınırında sınırlar. Örnek 10 bunu ölçtü: injection app katmanını aşsa bile en az yetki `gizli_anahtarlar`'ı korur. Hiçbir katman tek başına yeterli değildir; her katman bir öncekinin düştüğü durumu yakalar.

> **Etik çerçeve ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)):** Tüm deneyler izole `test_security` şemasında, superuser olmayan `m16_*` rolleriyle koştu. [M16a](M16a_sql_injection.md) saldırıları burada yalnız **savunmanın sınırını ölçmek** için tekrar edildi (Örnek 10), savunma deseniyle paralel.

---

### 9. PERFORMANS BOYUTU

- **RLS bir `WHERE` ekler → plan maliyeti o predicate'in seçiciliğine bağlıdır.** Örnek 15 EXPLAIN'inde politika qualleri `Filter`'a eklendi. Politika sütunu indexliyse ([M10a](M10a_btree_secim_stratejisi.md)) filtre index'e itilir; değilse Seq Scan üstünde filtre kalır. Kural: RLS politika sütununu (`kiraci`, `sahip`) **indexle** — özellikle çok kiracılı büyük tabloda.
- **`current_setting` çağrısı `STABLE`'dır**, satır başına yeniden hesaplanmaz; ama politika içinde ağır bir alt sorgu kullanırsan (ör. `sahip IN (SELECT ...)`) bu her sorguya eklenir. Politikayı olabildiğince basit tut.
- **`SECURITY DEFINER` fonksiyon** plan önbelleğini paylaşır ama RLS'i atladığı için tablo taramasında politika maliyeti yoktur — bu bir performans avantajı değil, sorumluluk devridir.
- **Ölçüm notu:** Bu modülün ölçümleri davranışsaldır (satır sayıları, red mesajları, `proconfig`, EXPLAIN qual sırası). RLS'in seçicilik/index etkileşimi [M17](M17_performans_tuning.md)'nin (Performans Tuning) konusudur; burada yalnız "politika sütununu indexle" kuralı belirtildi.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Çok kiracılı SaaS (tek DB, paylaşımlı tablo):** Her tabloda `kiraci_id`; `FORCE` RLS + `current_setting('app.kiraci')` politikası; uygulama her istekte `SET LOCAL app.kiraci`. Tek uygulama rolü tüm kiracılara hizmet eder, izolasyon veritabanında zorlanır. Kritik: kiracı sütununu indexle, kimliği `SET LOCAL` ile ata (havuz sızması — Örnek 9), yeni tabloları eklerken RLS'i açmayı unutma (denetim: `pg_tables` ↔ `pg_policies` farkı).

**Desen 2 — Rol hiyerarşisi + sahiplik ayrımı:** `app_dba` (sahip, DDL/migration) → `app_web` (DML) → `app_readonly` (yalnız SELECT). Uygulama `app_web` ile bağlanır; `app_dba` yalnız migration'da. Ele geçirilmiş uygulama şemayı bozamaz (Örnek 4). Grup rolleri (`NOLOGIN`) + `GRANT grup TO kullanici` ile yetki kümelerini merkezi yönet; bireysel role tek tek GRANT verme.

**Desen 3 — Kontrollü açığa çıkarma (controlled exposure):** Kullanıcının doğrudan göremeyeceği bir veriyi (ör. agregat istatistik, komşu kiracı sayısı) `SECURITY DEFINER` + sabitlenmiş `search_path` fonksiyonla, **fonksiyonun kendi filtresiyle** aç (Örnek 13). Fonksiyon RLS'i atladığı için yetkilendirme tamamen onun içinde; giriş parametrelerini beyaz listele ([M16a](M16a_sql_injection.md)), `SET search_path` ile hijack'i kapat ([M15b](M15b_trigger_plpgsql.md)). Hassas sütun maskeleme için `security_invoker=true` view (Örnek 11) — gizli sütun view'in ad uzayında hiç bulunmaz.

---

### 11. MİNİ PROJE

**Görev:** `test_security` şemasında iki kiracılı bir "belge yönetimi" güvenlik mimarisi kur.

Gereksinimler:
1. Roller: `mp_dba` (sahip), `mp_web` (DML), iki kiracı kavramı `SET LOCAL app.kiraci` ile.
2. `belgeler(id, kiraci, sahip, baslik, icerik, gizli boolean)` — sahibi `mp_dba`, DML'i `mp_web`.
3. `FORCE` RLS + iki politika: PERMISSIVE (kendi kiracın) + RESTRICTIVE (`gizli=true` hiç görünmez).
4. `WITH CHECK`: kullanıcı yalnız kendi kiracısına ve kendi adına yazabilir.
5. `security_invoker=true` view `belge_ozet` — `icerik` sütununu **çıkar** (maskeleme).
6. `SECURITY DEFINER` fonksiyon `kiraci_belge_sayisi()` — sabitlenmiş `search_path`, çağıranın kiracısıyla filtreli (kiracılar arası sızıntı YOK).

**Kanıt:** `mp_web` + `SET LOCAL app.kiraci='a'` ile: (a) yalnız a'nın gizli olmayan belgeleri görünür; (b) b'ye yazma reddedilir; (c) `gizli=true` satır hiç görünmez; (d) view'de `icerik` yok; (e) fonksiyon yalnız a'nın sayısını verir; (f) `COMMIT` sonrası (app.kiraci düşünce) 0 satır. Her maddeyi çıktıyla göster. **Ayrıca superuser ile tekrarla ve RLS'in atlandığını (bütün satırlar) göstererek T1 tuzağını belgeleyerek kapat.**

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M16b](../cevaplar/M16b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Neden RLS deneyi superuser ile koşturulamaz?** Örnek 5'te iki rol iki farklı satır sayısı verdi — sebebi nedir, hangi ders ([M13a](M13a_transaction_acid_izolasyon.md)/[M10b](M10b_ozel_index_tipleri.md)) buna denk düşer?
2. **`ENABLE ROW LEVEL SECURITY` kurdun ama uygulama rolü hâlâ tüm satırları görüyor.** İki olası sebep nedir? (İpucu: rol tablonun sahibi mi? `FORCE` var mı? — Örnek 6.)
3. **RLS'li bir tablonun üstüne view koydun ve kullanıcı tüm satırları görüyor.** Neden, nasıl düzeltirsin? (Örnek 11.)
4. **Bir raporu hızlandırmak için RLS'li tabloyu matview'e aldın.** Hangi güvenlik açığını yarattın, koruma nereye yazılmalı? (Örnek 12.)
5. **[M16a](M16a_sql_injection.md)'daki UNION injection'ı bir kez daha düşün:** en az yetki bu saldırıyı nasıl etkisiz kılar? Bu neden "defense in depth"tir? (Örnek 10.)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| GRANT katmanlarını (USAGE/tablo/sütun) ayrı ayrı kurarım | ☐ Evet ☐ Hayır | Örnek 1-2 |
| RLS'i superuser olmayan rolle test eder, superuser tuzağını bilirim | ☐ Evet ☐ Hayır | Örnek 5 |
| `ENABLE`/`FORCE` ve bypass hiyerarşisini açıklarım | ☐ Evet ☐ Hayır | Örnek 6 |
| `USING`/`WITH CHECK` ve `PERMISSIVE`/`RESTRICTIVE` ayrımını uygularım | ☐ Evet ☐ Hayır | Örnek 7, 14 |
| Çok kiracılı izolasyonu `SET LOCAL` ile sızmasız kurarım | ☐ Evet ☐ Hayır | Örnek 8-9 |
| View/matview/DEFINER'ın RLS ile etkileşimini bilirim | ☐ Evet ☐ Hayır | Örnek 11-13 |
| En az yetkinin injection'ı sınırladığını gösteririm | ☐ Evet ☐ Hayır | Örnek 10 |
| Katman haritasını çıkarır, sahiplik ayrımı kurarım | ☐ Evet ☐ Hayır | Örnek 4, §8 |

---

### 14. ÖZET KART
```
M16b — YETKİLENDİRME + ROW-LEVEL SECURITY
─────────────────────────────────────────────
Temel Kavram     : Yetki uygulamada değil VERİTABANINDA verilir. RLS WHERE'i
                   satır düzeyinde kaçınılmaz kılar — unutulamaz, injection'la atlatılamaz.
Anahtar Sözdizimi:
  GRANT USAGE ON SCHEMA s TO r;  GRANT SELECT (col) ON t TO r;
  ALTER TABLE t ENABLE ROW LEVEL SECURITY;  ALTER TABLE t FORCE ROW LEVEL SECURITY;
  CREATE POLICY p ON t USING (okuma) WITH CHECK (yazma);
  ... AS PERMISSIVE (OR) / AS RESTRICTIVE (AND)
  current_setting('app.kiraci', true)  +  SET LOCAL (havuz sızması!)
  CREATE VIEW v ... ; ALTER VIEW v SET (security_invoker = true);
  ... SECURITY DEFINER SET search_path = s, pg_temp
Altın Kural      : RLS'i DAİMA superuser olmayan rolle test et. Uygulama rolü
                   tablo sahibi olmasın. Kimliği SET LOCAL ile ata.
Tuzak            : Superuser RLS'i atlar (T1); matview RLS almaz; normal view atlar.
─────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA
- PostgreSQL — Row Security Policies: https://www.postgresql.org/docs/17/ddl-rowsecurity.html
- PostgreSQL — `GRANT`: https://www.postgresql.org/docs/17/sql-grant.html · `CREATE POLICY`: https://www.postgresql.org/docs/17/sql-createpolicy.html
- PostgreSQL — Roller ve üyelik: https://www.postgresql.org/docs/17/user-manag.html
- PostgreSQL — `CREATE FUNCTION` (`SECURITY DEFINER`, `LEAKPROOF`): https://www.postgresql.org/docs/17/sql-createfunction.html
- MySQL — `GRANT` ve roller: https://dev.mysql.com/doc/refman/8.4/en/grant.html · view `DEFINER`/`SQL SECURITY`: https://dev.mysql.com/doc/refman/8.4/en/create-view.html
- SQLite — `sqlite3_set_authorizer()` (SQL değil, C API): https://www.sqlite.org/c3ref/set_authorizer.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

M16 ikilisi tamamlandı: **[M16a](M16a_sql_injection.md) girdiyi koda dönüşmekten** (uygulama sınırı), **[M16b](M16b_yetkilendirme_rls.md) kimin neyi göreceğini** (veritabanı sınırı) korur. Güvenlik faz temeli kuruldu; devralınan tüm borçlar kapandı:

- ✅ [M15a](M15a_view_materialized_view.md): `security_invoker` view + RLS (Örnek 11) · matview RLS almaz (Örnek 12)
- ✅ [M15b](M15b_trigger_plpgsql.md): `SECURITY DEFINER` + `search_path` + RLS (Örnek 13)
- ✅ [M13b](M13b_mvcc_icten_disa.md): `pageinspect` her katmanı atlar (Örnek 16, incelik eklenerek)
- ✅ [M09](M09_veri_butunlugu.md) §9.3: sahiplik ayrımı (Örnek 4)
- ✅ [M16a](M16a_sql_injection.md): en az yetki injection hasarını sınırlar (Örnek 10)

**[M17](M17_performans_tuning.md) (Performans Tuning)** şimdi bu güvenlik katmanlarının **maliyetini** ölçecek:
- RLS politikası bir `WHERE` ekler → politika sütununun indexlenmesi ([M10a](M10a_btree_secim_stratejisi.md)) plan üstünde ölçülür; kötü politika büyük tabloda Seq Scan'e mahkûm eder.
- `SECURITY DEFINER` fonksiyon ve view fence'lerinin ([M15a](M15a_view_materialized_view.md)) plan etkisi.
- Sütun maskeleme view'lerinin ve çok kiracılı filtrelerin seçicilikle etkileşimi.
- Denormalizasyon trade-off'u ([M15b](M15b_trigger_plpgsql.md) trigger mekanizması + [M08](M08_normalizasyon.md) ölçümü) tuning bağlamında.

[M17](M17_performans_tuning.md) ön koşulu [M11](M11_query_planner_explain.md) (plan okuma) + [M14](M14_kilitler_deadlock.md) (concurrency) + artık M16 (güvenlik katmanlarının maliyeti). Güvenlik ile performans [M16a](M16a_sql_injection.md)'da aynı yöne çekmişti (parametreli sorgu + plan önbelleği); [M17](M17_performans_tuning.md) RLS'te bunların **gerilebileceği** yeri gösterecek: her satıra eklenen bir politika predicate'i, indexlenmezse ölçülebilir bir maliyettir.

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)

### ➡️ Sıradaki Modüller
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- `GRANT`
- `REVOKE`
- `ROLE`
- `LOGIN`
- `INHERIT`
- [RLS](../kavramlar/RLS.md)

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
