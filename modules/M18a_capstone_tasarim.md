---
id: M18a
title: "Capstone I — Domain Tasarımı"
subtitle: "Helpdesk/Issue Tracker — 933K Satır, Bileşik FK"
phase: "Faz-3 Proje"
difficulty: uzman
motors: [postgresql]
tags:
  - capstone
  - domain-tasarımı
  - helpdesk
  - çok-kiracılı
  - bileşik-fk
  - 933k-satır
prereqs: ["[[M08_normalizasyon|M08]]", "[[M08b_er_tasarim_migration|M08b]]", "[[M09_veri_butunlugu|M09]]", "[[M19_operasyon|M19]]"]
next: ["[[M18b_capstone_analitik_tuning|M18b]]"]
kavramlar: ["domain-modelleme", "M:N junction", "self-ref hiyerarşi", "bileşik-FK", "CREATE DOMAIN", "ölçek-verisi", "kiracı-bütünlüğü", "bilinen-pozitif"]
ozet: "10 tablo BCNF, 933K satır gerçekçi veri. Kiracı bütünlüğü açığı: tekil FK çapraz-kiracıya izin verdi, bileşik FK reddetti."
type: modül
---

# MODÜL [M18a](M18a_capstone_tasarim.md): Capstone I — Domain Tasarımı + Normalizasyon + Bütünlük + Veri
## Faz: Uzmanlık (Capstone) | Motor: PG | Süre: ~5 saat

---

> [!NOTE]
> 📘 **Bu bir çözümlü vaka çalışmasıdır (worked example).** Yazar bir helpdesk sistemini tasarlar, ölçer ve kararlarını anlatır. Adımları izleyip yeniden üret. Kendi bağımsız bitirme projen aynı alanda, yeni gereksinimlerle: **[CAPSTONE — Helpdesk SaaS v2](../CAPSTONE/README.md)** (gereksinimler, kabul testleri, rubrik).

### META
- **Bağımlılık:** Tüm modüller (özellikle [M08](M08_normalizasyon.md) normalizasyon, [M08b](M08b_er_tasarim_migration.md) ER/göç, [M09](M09_veri_butunlugu.md) bütünlük, [M19](M19_operasyon.md) operasyon). Bağımsız proje: [CAPSTONE/](../CAPSTONE/README.md)
- **Sonraki:** [M18b](M18b_capstone_analitik_tuning.md) (Analitik Suite + Tuning + Güvenlik + Optimizasyon Raporu)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m18.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Domain:** Çok kiracılı Helpdesk / Issue Tracker
- **Anahtar kavramlar:** domain modelleme, ilişkisel tasarım, normalizasyon (1NF→BCNF), `CREATE DOMAIN`, tekil/bileşik `UNIQUE`, `CHECK`, **bileşik foreign key ile kiracı bütünlüğü**, ölçekte veri üretimi, korelasyonlu rastgelelik tuzağı, bütünlük denetimi + bilinen-pozitif doğrulama

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)
Bu modülü tamamlayan öğrenci:
- **Hatırlar:** Bir uygulama veritabanının tablo/ilişki/kısıt katmanlarını; kiracı bütünlüğünün uygulama mantığıyla değil şemayla zorlanması gerektiğini.
- **Anlar:** Neden M:N ilişkisinin junction tablosuyla, hiyerarşinin self-reference ile, kiracı izolasyonunun bileşik FK ile modellendiğini.
- **Uygular:** Sıfırdan normalize (BCNF) bir şema tasarlar, `DOMAIN`/`CHECK`/`FK` ile bütünlüğü kurar, ölçekte (150K+) gerçekçi veri üretir.
- **Analiz eder:** Bir şemadaki bütünlük açığını (uygulama mantığıyla korunan ama şemayla zorlanmayan invaryant) tespit eder ve bileşik FK ile kapatır.
- **Değerlendirir:** Ürettiği verinin bütünlüğünü denetler; sıfır dönen denetimleri bilinen-pozitifle sınar ([M09](M09_veri_butunlugu.md) dersi).
- **Yeni durumda üretir:** Kendi domain'i için bütünlüğü şema düzeyinde garanti eden bir tasarım kurar (SV4).

---

### 2. NEDEN BU MODÜL VAR?
Capstone, müfredatın kanıtıdır: öğrenci artık **sıfırdan** gerçek bir uygulama veritabanı tasarlayıp kurabilmelidir. Seed `egitim` şeması hazır verilmişti; burada hiçbir şey verilmiyor — domain'i modelle, normalize et, bütünlüğü kur, ölçekte doldur. Gerçek acı şudur: çoğu proje "kiracı_id'yi her tabloya koyduk, uygulama hep filtreliyor" der ve bir gün bir kod yolu filtreyi unutur ya da bir bileşik FK eksikliği yüzünden bir ticket başka kiracının projesine bağlanır — ve iki müşterinin verisi karışır. Bu modül, bütünlüğü **uygulamaya değil şemaya** gömmenin nasıl yapıldığını uçtan uca gösterir. [M18b](M18b_capstone_analitik_tuning.md) bu veritabanını kullanıp analitik + tuning + güvenlik katmanını ekleyecek; ama önce sağlam bir temel gerekir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

**Domain → ilişkisel model.** Helpdesk domain'inin varlıkları: kiracılar (tenant), kullanıcılar, projeler, ticket'lar, yorumlar, etiketler, atamalar, durum geçmişi, denetim günlüğü. İlişkiler:

```
  kiraci 1──< kullanici          kiraci 1──< proje          kiraci 1──< etiket ──┐ (self-ref)
     │                              │                           ▲                │
     └──────< ticket >──────────────┘         etiket <──────────┘  ust_etiket_id
                │  │  │
       acan_id ─┘  │  └─ proje_id
                   ├──< yorum          ticket >──< ticket_etiket >──< etiket  (M:N)
                   ├──< atama >── ajan (kullanici)
                   └──< durum_gecmisi
```

**Üç tasarım kararı, üç first-principle:**
1. **M:N → junction tablo.** Bir ticket'ın çok etiketi, bir etiketin çok ticket'ı olabilir. İlişkisel model M:N'i doğrudan tutamaz (1NF ihlali olur); `ticket_etiket(ticket_id, etiket_id)` junction tablosu çözer ([M03](M03_join_turleri.md)/[M08](M08_normalizasyon.md)).
2. **Hiyerarşi → self-reference.** Etiketler ağaç oluşturur (Kategori → Hata → Hata-1). `etiket.ust_etiket_id → etiket.id` self-reference ile modellenir; [M18b](M18b_capstone_analitik_tuning.md) bunu recursive CTE ([M07](M07_cte.md)) ile sorgular.
3. **Kiracı izolasyonu → bileşik FK.** Bir ticket'ın kiracısı, projesinin ve açanının kiracısıyla **aynı** olmalı. Bunu tekil FK'ler garanti **etmez** — `ticket(kiraci_id, proje_id) → proje(kiraci_id, id)` bileşik FK'si zorlar (§5 Örnek 5).

**Normalizasyon ([M08](M08_normalizasyon.md) uygulaması):** Şema BCNF'tedir — her tablo tek bir varlığı temsil eder, geçişli bağımlılık yoktur (ör. ticket'ta `sehir` gibi kullanıcıya bağlı bir alan tutulmaz), tekrar eden grup yoktur (etiketler ayrı tabloda). E-posta kiracı **içinde** tekildir (`UNIQUE(kiraci_id, eposta)`) — global değil, çünkü iki kiracının aynı e-postalı kullanıcısı olabilir.

**Anahtar sezgi:** İyi bir şema, geçersiz durumu **temsil edilemez** kılar. Kiracı sızıntısı bir uygulama hatası olmamalı; şema onu bir `FOREIGN KEY` ihlaline dönüştürmeli.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
`CREATE TABLE`, `PRIMARY KEY`, `FOREIGN KEY` (bileşik dahil), `UNIQUE`, `CHECK`, `DEFAULT`, `GENERATED ... AS IDENTITY` (SQL:2003). `CREATE DOMAIN` standart bir tip kısıtı mekanizmasıdır.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- `GENERATED ALWAYS AS IDENTITY` (serial'in modern standardı); `bigint` IDENTITY büyük tablo (ticket) için.
- `CREATE DOMAIN eposta_t AS text CHECK (...)` — yeniden kullanılabilir kısıt ([M01](M01_iliskisel_model.md)/[M09](M09_veri_butunlugu.md)).
- **Bileşik FK** referans sütunlarında `UNIQUE`/`PK` ister: `ticket(kiraci_id,proje_id) → proje(kiraci_id,id)` için `proje`'de `UNIQUE(kiraci_id, id)` gerekir.
- `timestamptz` (zaman dilimli), `now()` default; `CHECK (cozulme >= acilis)` zaman bütünlüğü.
- `TRUNCATE ... CASCADE`, `generate_series`, `LATERAL` ile ölçekte veri üretimi.

#### 4.3 SQLite Davranışı [SQLite]
- `CREATE DOMAIN` **yok**; kısıtlar tablo düzeyinde `CHECK`. FK varsayılan kapalı (`PRAGMA foreign_keys=ON`, wrapper açar — [M09](M09_veri_butunlugu.md)). `AUTOINCREMENT` IDENTITY'nin karşılığı. Bileşik FK destekli.

#### 4.4 MySQL Davranışı [MySQL]
- `CREATE DOMAIN` **yok** (8.4); `CHECK` 8.0.16+ zorlanır. `AUTO_INCREMENT`. InnoDB bileşik FK destekler. `timestamptz` yok — `TIMESTAMP`/`DATETIME`.
- Not: Capstone referans uygulaması PG'de kuruldu; taşınabilirlik notları yukarıdadır. Motor karşılaştırması CMP serisinin konusu.

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

> Tüm DDL/DML izole `test_m18` şemasında koştu. Tam DDL ve veri üretimi bu bölümdedir — örnekleri **sırayla** koşturursan şemayı sıfırdan kurarsın (Örnek 1 şemayı sıfırlar). Bitmiş hâli (M18b'nin devraldığı, bileşik FK'li şema + 150K ticket) tek komutla da kurabilirsin: `psql -d sql_egitim -f seed/tezgah/m18.sql` (~1 dk; rastgelelik `setseed` ile sabit, sayılar buradakilerden birkaç birim oynayabilir).

#### Örnek 1 — Çekirdek tablolar: domain, tekil/bileşik UNIQUE, CHECK

```sql
DROP SCHEMA IF EXISTS test_m18 CASCADE;
CREATE SCHEMA test_m18;
SET search_path = test_m18, public;

CREATE DOMAIN eposta_t AS text CHECK (VALUE ~ '^[^@]+@[^@]+\.[^@]+$');

CREATE TABLE kiraci (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ad text NOT NULL UNIQUE,
  plan text NOT NULL DEFAULT 'free' CHECK (plan IN ('free','pro','enterprise')),
  olusturma timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE kullanici (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  eposta eposta_t NOT NULL,
  ad text NOT NULL,
  rol text NOT NULL DEFAULT 'uye' CHECK (rol IN ('uye','ajan','yonetici')),
  aktif boolean NOT NULL DEFAULT true,
  UNIQUE (kiraci_id, eposta)          -- eposta kiraci İÇİNDE tekil
);
CREATE TABLE proje (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  ad text NOT NULL,
  UNIQUE (kiraci_id, ad)
);
CREATE TABLE etiket (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  ad text NOT NULL,
  ust_etiket_id int REFERENCES etiket(id),          -- self-ref agac (M07)
  UNIQUE (kiraci_id, ad),
  CHECK (ust_etiket_id IS DISTINCT FROM id)
);
SELECT 'cekirdek tablolar tamam' AS durum;
```

**Çıktı:**
```
CREATE DOMAIN
CREATE TABLE
CREATE TABLE
...
 durum
-------------------------
 cekirdek tablolar tamam
```

**Yorum:** `eposta_t` domain'i e-posta kısıtını tek yerde toplar ([M01](M01_iliskisel_model.md)/[M09](M09_veri_butunlugu.md) — DRY kısıt). `UNIQUE(kiraci_id, eposta)` bileşik tekilliği kurar: aynı e-posta iki farklı kiracıda geçerli, aynı kiracıda tekrar edemez. `CHECK ... IN (...)` durum/plan/rol için sonlu değer kümesini zorlar (enum yerine — taşınabilir ve değiştirmesi kolay).

#### Örnek 2 — Ticket ve bağlı tablolar: zaman bütünlüğü CHECK

```sql
CREATE TABLE ticket (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  proje_id int NOT NULL REFERENCES proje(id),
  acan_id int NOT NULL REFERENCES kullanici(id),
  baslik text NOT NULL,
  oncelik text NOT NULL DEFAULT 'orta' CHECK (oncelik IN ('dusuk','orta','yuksek','kritik')),
  durum text NOT NULL DEFAULT 'acik' CHECK (durum IN ('acik','islemde','beklemede','cozuldu','kapandi')),
  acilis timestamptz NOT NULL DEFAULT now(),
  cozulme timestamptz,
  CHECK (cozulme IS NULL OR cozulme >= acilis)     -- zaman bütünlüğü
);
CREATE TABLE ticket_etiket (                        -- M:N
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  etiket_id int NOT NULL REFERENCES etiket(id),
  PRIMARY KEY (ticket_id, etiket_id)
);
CREATE TABLE atama (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  ajan_id int NOT NULL REFERENCES kullanici(id),
  atanma timestamptz NOT NULL DEFAULT now(),
  aktif boolean NOT NULL DEFAULT true
);
CREATE TABLE durum_gecmisi (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  eski text,
  yeni text NOT NULL CHECK (yeni IN ('acik','islemde','beklemede','cozuldu','kapandi')),
  an timestamptz NOT NULL DEFAULT now(),
  degistiren int REFERENCES kullanici(id)
);
CREATE TABLE yorum (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  yazan_id int NOT NULL REFERENCES kullanici(id),
  an timestamptz NOT NULL DEFAULT now(),
  metin text NOT NULL
);
CREATE TABLE denetim_log (                           -- M18b Ornek 23 doldurur
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tablo text NOT NULL, islem text NOT NULL, kayit_id text, aktor text NOT NULL,
  an timestamptz NOT NULL DEFAULT now()
);
SELECT count(*) AS tablo_sayisi FROM pg_tables WHERE schemaname = 'test_m18';
```

**Çıktı:**
```
CREATE TABLE (×6)
 tablo_sayisi
--------------
           10
```

**Yorum:** `CHECK (cozulme IS NULL OR cozulme >= acilis)` bir satır-içi invaryant kurar: bir ticket açılışından önce çözülemez. `cozulme` nullable — açık ticket'lar için NULL ([M02](M02_select_temelleri.md) NULL semantiği). `bigint` IDENTITY, ticket'ın büyüyecek tek tablo olduğunu öngörür (150K+). Her bağlı tablo (`yorum`, `atama`, ...) ticket'a FK ile bağlı — referans bütünlüğü ([M09](M09_veri_butunlugu.md)).

#### Örnek 2b — Çekirdek veri: 4 kiracı, 200 kullanıcı, 12 proje, 40 etiket

```sql
SELECT setseed(0.18);                                -- tekrarlanabilir rastgelelik
INSERT INTO kiraci (ad, plan) VALUES ('Acme','enterprise'), ('Globex','pro'), ('Initech','pro'), ('Umbrella','free');
-- kiraci basina 50 kullanici: 1 yonetici, 10 ajan, 39 uye
INSERT INTO kullanici (kiraci_id, eposta, ad, rol)
SELECT k.id, 'k' || k.id || '_u' || g || '@' || lower(k.ad) || '.test', k.ad || ' Kisi ' || g,
       CASE WHEN g = 1 THEN 'yonetici' WHEN g <= 11 THEN 'ajan' ELSE 'uye' END
FROM kiraci k CROSS JOIN generate_series(1, 50) g ORDER BY k.id, g;
INSERT INTO proje (kiraci_id, ad)
SELECT k.id, p FROM kiraci k CROSS JOIN unnest(ARRAY['Web','Mobil','Altyapi']) p ORDER BY k.id;
-- kiraci basina 10 etiket: 3 kok, 5 cocuk, 2 torun
INSERT INTO etiket (kiraci_id, ad) SELECT k.id, e FROM kiraci k CROSS JOIN unnest(ARRAY['Hata','Talep','Soru']) e ORDER BY k.id;
INSERT INTO etiket (kiraci_id, ad, ust_etiket_id)
SELECT e.kiraci_id, c.ad, e.id FROM etiket e
JOIN (VALUES ('Hata','Arayuz'),('Hata','Performans'),('Hata','Guvenlik'),('Talep','Ozellik'),('Soru','Faturalama')) c(ust, ad) ON c.ust = e.ad;
INSERT INTO etiket (kiraci_id, ad, ust_etiket_id)
SELECT e.kiraci_id, c.ad, e.id FROM etiket e
JOIN (VALUES ('Performans','Yavas Sorgu'),('Guvenlik','Yetki')) c(ust, ad) ON c.ust = e.ad;
SELECT (SELECT count(*) FROM kiraci) AS kiraci, (SELECT count(*) FROM kullanici) AS kullanici,
       (SELECT count(*) FROM proje) AS proje, (SELECT count(*) FROM etiket) AS etiket;
```
```
 kiraci | kullanici | proje | etiket
--------+-----------+-------+--------
      4 |       200 |    12 |     40
```

#### Örnek 3 — Ölçekte veri üretimi + korelasyonlu rastgelelik tuzağı ★

150K ticket, kiracıya göre ağırlıklı (Acme 60K … Umbrella 15K), kiracı bütünlüğü korunarak:

```sql
INSERT INTO ticket (kiraci_id, proje_id, acan_id, baslik, oncelik, durum, acilis, cozulme)
SELECT k.id,
       pa.arr[1+floor(rr.r1*array_length(pa.arr,1))::int],
       ua.arr[1+floor(rr.r2*array_length(ua.arr,1))::int],
       'Ticket #'||g, (ARRAY['dusuk','orta','orta','yuksek','kritik'])[1+floor(rr.r4*5)::int],
       (ARRAY['acik','islemde','beklemede','cozuldu','kapandi','kapandi','cozuldu'])[1+floor(rr.r5*7)::int],
       timestamptz '2024-01-01' + (rr.r6*730)*interval '1 day', NULL
FROM kiraci k
JOIN (VALUES (1,60000),(2,45000),(3,30000),(4,15000)) cnt(kid,n) ON cnt.kid=k.id
CROSS JOIN LATERAL (SELECT array_agg(id) arr FROM proje WHERE kiraci_id=k.id) pa
CROSS JOIN LATERAL (SELECT array_agg(id) arr FROM kullanici WHERE kiraci_id=k.id) ua
CROSS JOIN LATERAL generate_series(1,cnt.n) g
CROSS JOIN LATERAL (SELECT random() r1, random() r2, random() r4, random() r5,
                           random() r6 WHERE g IS NOT NULL) rr;   -- g'ye KORELE
```

**Çıktı:**
```
-- İLK (HATALI) deneme — korelasyonsuz LATERAL:
INSERT 0 150000    ticket | min | max: 150000 | 2024-03-16 | 2024-03-16   <- HEPSİ AYNI GÜN!
-- DÜZELTİLMİŞ — rr LATERAL'i g'ye korele (WHERE g IS NOT NULL):
INSERT 0 150000    ticket | min | max: 150000 | 2024-01-01 | 2025-12-30   <- doğru dağılım
```

**Yorum:** İlk denemede rastgele değerleri korelasyonsuz bir LATERAL'de ürettim; PostgreSQL onu **bir kez** değerlendirip 150K satırın hepsine aynı tarihi verdi (`min=max=2024-03-16`). Düzeltme: LATERAL'i `WHERE g IS NOT NULL` ile `g`'ye **korele** yapmak — böylece satır başına yeniden değerlendirilir. [M13a](M13a_transaction_acid_izolasyon.md) "önce deneyin kendisini sorgula" dersinin veri üretimindeki karşılığı: ölçekte veri üretirken `min/max/count`'u **daima** doğrula, üretim mantığının çalıştığını varsayma. (`generate_series(1, floor(random()*4))` üst sınırındaki random da aynı şekilde katlanır — §7 T2.)

#### Örnek 4 — Bağlı tablolar: kiracı-doğru ajan/yazan

```sql
-- ATAMA: her ticket kendi kiracisinin bir ajanina
INSERT INTO atama (ticket_id, ajan_id, atanma, aktif)
SELECT t.id, aa.arr[1+floor(random()*array_length(aa.arr,1))::int],
       t.acilis + (random()*2)*interval '1 hour', true
FROM ticket t
CROSS JOIN LATERAL (SELECT array_agg(id) arr FROM kullanici
                    WHERE kiraci_id=t.kiraci_id AND rol='ajan') aa;
-- COZULME: cozulen/kapanan ticket'larin cozulme ani (oncelik yuksekse daha hizli)
UPDATE ticket SET cozulme = acilis + (random() * CASE oncelik WHEN 'kritik' THEN 48 WHEN 'yuksek' THEN 120
                                                  WHEN 'orta' THEN 300 ELSE 600 END) * interval '1 hour'
WHERE durum IN ('cozuldu','kapandi');
-- DURUM_GECMISI: her ticket icin acilis kaydi + kapananlar icin son durum kaydi (an = cozulme)
INSERT INTO durum_gecmisi (ticket_id, eski, yeni, an) SELECT id, NULL, 'acik', acilis FROM ticket;
INSERT INTO durum_gecmisi (ticket_id, eski, yeni, an)
SELECT id, 'acik', durum, cozulme FROM ticket WHERE cozulme IS NOT NULL;
-- YORUM: 3 slot x %55 olasilik, yazan ticket'in kiracisindan
INSERT INTO yorum (ticket_id, yazan_id, an, metin)
SELECT t.id, ka.arr[1+floor(random()*array_length(ka.arr,1))::int],
       t.acilis + (s * random() * 24)*interval '1 hour', 'yorum ' || s
FROM ticket t
CROSS JOIN LATERAL (SELECT array_agg(id) arr FROM kullanici WHERE kiraci_id=t.kiraci_id) ka
CROSS JOIN generate_series(1, 3) s
WHERE random() < 0.55;
-- TICKET_ETIKET: her ticket'a kendi kiracisinin bir etiketi
INSERT INTO ticket_etiket (ticket_id, etiket_id)
SELECT t.id, ea.arr[1+floor(random()*array_length(ea.arr,1))::int]
FROM ticket t
CROSS JOIN LATERAL (SELECT array_agg(id) arr FROM etiket WHERE kiraci_id=t.kiraci_id) ea;
```

**Çıktı:**
```
atama: 150000   durum_gecmisi: 235616 (150000 acilis + 85616 cozulme)
yorum: 247506 (~1.65/ticket)   ticket_etiket: 150000
```

**Yorum:** Bağlı tablolarda ajan/yazan **daima ticket'ın kiracısından** seçildi (kiracı bütünlüğü). Yorum sayısını `generate_series(1,3) ... WHERE random()<0.55` ile satır-başına değişkenledim (Örnek 3'teki katlanma tuzağından kaçınmak için üst sınıra random koymak yerine `WHERE` ile filtreledim) → ticket başına 0-3 yorum, ortalama ~1.65.

#### Örnek 5 — Kiracı bütünlüğü açığı + bileşik FK ile kapatma ★ ([M09](M09_veri_butunlugu.md) sentezi)

Kiracı bütünlüğü şimdiye dek yalnız **veri üretim mantığıyla** sağlandı. Şema bunu zorluyor mu?

```sql
-- BİLİNEN-POZİTİF: capraz-kiraci ticket (kiraci=1 ama proje/acan kiraci 2'den)
INSERT INTO ticket (kiraci_id, proje_id, acan_id, baslik)
SELECT 1, (SELECT id FROM proje WHERE kiraci_id=2 LIMIT 1),
          (SELECT id FROM kullanici WHERE kiraci_id=2 LIMIT 1), 'CAPRAZ-KIRACI SIZINTI';
```
**Çıktı:** `INSERT 0 1` → **açık var, şema izin verdi!**

Yapısal çözüm — bileşik FK. Ama önce bilinen-pozitif satırı **sil**: tabloda ihlal eden bir satır dururken `ADD FOREIGN KEY` mevcut veriyi doğrular ve **reddedilir** (`violates foreign key constraint`). Canlı sistemde temizlik mümkün değilse [M09](M09_veri_butunlugu.md)'un `NOT VALID` + sonradan `VALIDATE CONSTRAINT` deseni kullanılır.
```sql
DELETE FROM ticket WHERE baslik = 'CAPRAZ-KIRACI SIZINTI';   -- mevcut ihlali temizle
ALTER TABLE proje     ADD CONSTRAINT proje_kiraci_id_uq     UNIQUE (kiraci_id, id);
ALTER TABLE kullanici ADD CONSTRAINT kullanici_kiraci_id_uq UNIQUE (kiraci_id, id);
ALTER TABLE ticket ADD CONSTRAINT ticket_proje_kiraci_fk
  FOREIGN KEY (kiraci_id, proje_id) REFERENCES proje (kiraci_id, id);
ALTER TABLE ticket ADD CONSTRAINT ticket_acan_kiraci_fk
  FOREIGN KEY (kiraci_id, acan_id) REFERENCES kullanici (kiraci_id, id);
-- AYNI capraz-kiraci INSERT tekrar:
INSERT INTO ticket (kiraci_id, proje_id, acan_id, baslik)
SELECT 1, (SELECT id FROM proje WHERE kiraci_id=2 LIMIT 1),
          (SELECT id FROM kullanici WHERE kiraci_id=2 LIMIT 1), 'CAPRAZ-KIRACI SIZINTI';
```
**Çıktı:**
```
ERROR:  insert or update on table "ticket" violates foreign key constraint "ticket_proje_kiraci_fk"
DETAIL:  Key (kiraci_id, proje_id)=(1, 2) is not present in table "proje".
```

**Yorum:** Bu Capstone'un en önemli tasarım dersidir ve [M09](M09_veri_butunlugu.md)'un ("constraint son savunma hattıdır") doğrudan sentezi. Tekil FK'ler `ticket.proje_id`'nin **bir** projeye işaret ettiğini garanti eder ama o projenin **doğru kiracıda** olduğunu garanti etmez. Bileşik FK `(kiraci_id, proje_id) → proje(kiraci_id, id)` bunu zorlar: kiracı sızıntısı artık bir uygulama hatası değil, bir `FOREIGN KEY` ihlalidir — temsil edilemez. (Referans sütunlarına önce `UNIQUE(kiraci_id, id)` gerekti.)

#### Örnek 6 — Bütünlük denetimi + bilinen-pozitif ([M09](M09_veri_butunlugu.md) dersi)

```sql
SELECT 'ticket-proje kiraci uyumsuz', count(*) FROM ticket t
  JOIN proje p ON p.id=t.proje_id WHERE p.kiraci_id <> t.kiraci_id
UNION ALL SELECT 'atama-ajan kiraci uyumsuz', count(*) FROM atama a
  JOIN ticket t ON t.id=a.ticket_id JOIN kullanici u ON u.id=a.ajan_id WHERE u.kiraci_id<>t.kiraci_id
UNION ALL SELECT 'ticket-acan kiraci uyumsuz', count(*) FROM ticket t
  JOIN kullanici u ON u.id=t.acan_id WHERE u.kiraci_id <> t.kiraci_id
UNION ALL SELECT 'yorum-yazan kiraci uyumsuz', count(*) FROM yorum y
  JOIN ticket t ON t.id=y.ticket_id JOIN kullanici u ON u.id=y.yazan_id WHERE u.kiraci_id <> t.kiraci_id
UNION ALL SELECT 'ticket_etiket kiraci uyumsuz', count(*) FROM ticket_etiket te
  JOIN ticket t ON t.id=te.ticket_id JOIN etiket e ON e.id=te.etiket_id WHERE e.kiraci_id <> t.kiraci_id
UNION ALL SELECT 'cozulme < acilis (CHECK)', count(*) FROM ticket WHERE cozulme < acilis
ORDER BY 1;
```

**Çıktı:**
```
 cozulme < acilis (CHECK)     |     0
 ticket-acan kiraci uyumsuz   |     0
 ticket-proje kiraci uyumsuz  |     0
 ticket_etiket kiraci uyumsuz |     0
 yorum-yazan kiraci uyumsuz   |     0
 atama-ajan kiraci uyumsuz    |     0
```

**Yorum:** Altı denetim de 0 ihlal. Ama [M09](M09_veri_butunlugu.md) kuralı: **sıfır dönen denetimi bilinen-pozitifle sına** — "0 ihlal" ile "sorgu bozuk" ayrılmalı. Örnek 5'teki çapraz-kiracı INSERT'i (bileşik FK'den önce) tam da bu denetimin yakalayacağı satırı üretmişti; bileşik FK eklendikten sonra o satır artık **hiç oluşamıyor**, dolayısıyla denetim yapısal olarak da güvence altında. Denetim + constraint birlikte: constraint önler, denetim geçmiş veriyi/bug'ı yakalar.

#### Örnek 7 — CHECK/DOMAIN bilinen-pozitifleri

```sql
DO $$
DECLARE v_proje int := (SELECT min(id) FROM proje WHERE kiraci_id = 1);
        v_kul   int := (SELECT min(id) FROM kullanici WHERE kiraci_id = 1);
BEGIN
  BEGIN INSERT INTO ticket (kiraci_id, proje_id, acan_id, baslik, durum) VALUES (1, v_proje, v_kul, 'T', 'GECERSIZ');
    RAISE NOTICE 'durum CHECK: GECMEDI';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'durum CHECK: reddetti (dogru)'; END;
  BEGIN INSERT INTO kullanici (kiraci_id, eposta, ad) VALUES (1, 'gecersiz-eposta', 'Test');
    RAISE NOTICE 'eposta DOMAIN: GECMEDI';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'eposta DOMAIN: reddetti (dogru)'; END;
  BEGIN INSERT INTO kiraci (ad, plan) VALUES ('X', 'ultra');
    RAISE NOTICE 'plan CHECK: GECMEDI';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'plan CHECK: reddetti (dogru)'; END;
END $$;
-- gecerli insert: kisitlar dogru degeri engellemiyor mu?
INSERT INTO ticket (kiraci_id, proje_id, acan_id, baslik)
VALUES (1, (SELECT min(id) FROM proje WHERE kiraci_id=1), (SELECT min(id) FROM kullanici WHERE kiraci_id=1), 'GECERLI TEST')
RETURNING id;
```

**Çıktı:**
```
NOTICE:  durum CHECK: reddetti (dogru)
NOTICE:  eposta DOMAIN: reddetti (dogru)
NOTICE:  plan CHECK: reddetti (dogru)
-- geçerli insert:  id = 150004   (INSERT 0 1)
```

**Yorum:** Her CHECK/DOMAIN kısıtı geçersiz değeri reddetti, geçerli insert çalıştı. `DO`/`EXCEPTION` bloğu kısıtların **aktif** olduğunu kanıtlar ([M15b](M15b_trigger_plpgsql.md) PL/pgSQL). Not: 150.000 ticket'tan sonra id **150004** geldi: 150001 Örnek 5'in silinen sızıntı satırı, 150002 FK'nin reddettiği tekrar denemesi, 150003 `durum` CHECK'inin reddettiği satır. Başarısız INSERT de IDENTITY değerini tüketir — bu normal (sequence geri sarılmaz), tasarım hatası değil.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle:** Şemayı kur (Örnek 1-2) ve `\d test_m18.ticket` ile kısıtları incele. Kaç FK, kaç CHECK var? `cozulme` neden nullable?

**SV2 — Modifiye Et & Hipotez Kur:** Örnek 5'teki çapraz-kiracı INSERT'i **bileşik FK eklemeden önce** ve **ekledikten sonra** dene. Hipotez: hangi hata mesajı gelir, hangisi geçer? `atama` tablosu için de aynı açık var mı — bir ajanı başka kiracının ticket'ına atayabilir misin? (İpucu: `atama`'da bileşik FK var mı?) Açığı bul ve kapat.

**SV3 — Sıfırdan Yaz:** `test_m18`'e bir `sla_kural(kiraci_id, oncelik, hedef_saat)` tablosu ekle: her kiracı, her öncelik için bir çözüm hedefi (saat) tanımlar. Bütünlük: `(kiraci_id, oncelik)` tekil olmalı, `hedef_saat > 0` olmalı, `oncelik` ticket'takiyle aynı değer kümesinden olmalı. Kısıtları kur, bilinen-pozitiflerle sına, çıktıyı kaydet.

**SV4 — Üretim Senaryosu (ZORUNLU — bu tamamlanmadan [M18b](M18b_capstone_analitik_tuning.md)'ye geçme):** Kendi domain'inde (helpdesk değil — ör. kütüphane, rezervasyon, envanter) **çok kiracılı** bir çekirdek şema tasarla: en az 5 tablo, bir M:N ilişkisi (junction), bir self-reference hiyerarşi, ve **bileşik FK ile kiracı bütünlüğü**. Sonra: (a) her tabloya uygun CHECK/DOMAIN/UNIQUE koy; (b) her kiracıya ölçekte veri üret (en az bir tabloda 50K+ satır, kiracı bütünlüğü korunarak); (c) bir bütünlük denetim paketi yaz (en az 4 denetim) ve **her birini bilinen-pozitifle sına**; (d) bir kiracı-sızıntı INSERT'inin bileşik FK tarafından reddedildiğini göster. Tüm DDL + çıktıları kaydet ve her tasarım kararını (neden junction, neden bileşik FK, neden bu CHECK) bir cümleyle gerekçelendir.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

| # | Anti-pattern | Neden yanlış | Doğrusu | Kanıt |
|---|---|---|---|---|
| T1 | Kiracı bütünlüğünü yalnız uygulama mantığıyla korumak | Bir kod yolu/bug filtreyi atlar → sızıntı | Bileşik FK ile şemada zorla | Örnek 5 |
| T2 | `generate_series(1, random()*N)` ile satır-başına sayı | Üst sınır random'ı bir kez katlanır | `generate_series(1,N) WHERE random()<p` | Örnek 3-4 |
| T3 | Korelasyonsuz LATERAL'de rastgele değer | Bir kez değerlenir, tüm satırlara aynı | LATERAL'i satıra korele et (`WHERE g IS NOT NULL`) | Örnek 3 |
| T4 | Ölçek verisini `min/max/count` doğrulamadan kabul | Bozuk dağılım fark edilmez | Üretimden sonra dağılımı ölç | Örnek 3 |
| T5 | Sıfır dönen denetimi bilinen-pozitifsiz raporlamak | "0 ihlal" mi "sorgu bozuk" mu belirsiz | Denetimi bilinen-kötü satırla sına | Örnek 6 |
| T6 | M:N'i virgüllü sütunla tutmak (`etiketler text`) | 1NF ihlali, sorgulanamaz | Junction tablo | §3, Örnek 2 |
| T7 | Global `UNIQUE(eposta)` (çok kiracıda) | İki kiracı aynı e-postayı kullanamaz | `UNIQUE(kiraci_id, eposta)` | Örnek 1 |

**En sinsi:** T1 — çünkü test ortamında (veri üretimi doğruysa) hiç görünmez; ancak üretimde bir bug ya da bileşik FK eksikliği kiracı sızıntısına yol açar. Örnek 5 bu açığı ölçtü ve kapattı.

---

### 8. GÜVENLİK GÖZÜYLE

- **Kiracı izolasyonu güvenliğin temelidir.** Bileşik FK (Örnek 5) veri **bütünlüğünü** kurar; [M18b](M18b_capstone_analitik_tuning.md) bunun üstüne **erişim** kontrolünü (RLS, [M16b](M16b_yetkilendirme_rls.md)) ekleyecek. İkisi farklı katman: FK "ticket doğru kiracıya bağlı" der, RLS "kullanıcı yalnız kendi kiracısının ticket'larını görür" der.
- **`denetim_log` tablosu** [M18b](M18b_capstone_analitik_tuning.md)'de bir güvenlik olay günlüğüne dönüşecek ([M15b](M15b_trigger_plpgsql.md) denetim trigger'ı → [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) güvenlik günlüğü). [M18a](M18a_capstone_tasarim.md) onu kurar (şema), [M18b](M18b_capstone_analitik_tuning.md) doldurur ve korur.
- **Sahiplik ayrımı ([M09](M09_veri_butunlugu.md)/[M16b](M16b_yetkilendirme_rls.md)):** Bu şemayı kuran rol (DBA/migration) ile uygulamanın kullanacağı rol [M18b](M18b_capstone_analitik_tuning.md)'de ayrılacak; uygulama rolü tabloların sahibi olmayacak.

> **Etik çerçeve ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)):** İzole `test_m18` şeması; hiçbir gerçek veri yok, tüm veri sentetik üretildi.

---

### 9. PERFORMANS BOYUTU

- **[M18a](M18a_capstone_tasarim.md) kasıtlı olarak ikincil index KOYMAZ.** Yalnız PK ve `UNIQUE` kısıtlarının otomatik index'leri var (16 index, hepsi kısıt kaynaklı). Sebep ([M18a](M18a_capstone_tasarim.md)↔[M18b](M18b_capstone_analitik_tuning.md) sınırı): [M18b](M18b_capstone_analitik_tuning.md) önce darboğazı **ölçmeli**, sonra index eklemeli — index'i baştan koymak [M17](M17_performans_tuning.md)'nin "ölç, sonra ekle" metodolojisini bozar.
- **Veri üretimi ölçeği:** 150K ticket + 247K yorum + 235K durum geçmişi = **933.378 satır**, ~97 MB. Bu, [M18b](M18b_capstone_analitik_tuning.md)'nin tuning ölçümlerinin ([M17](M17_performans_tuning.md) metodolojisi) anlamlı olması için yeterli.
- Veri üretim süreleri (ölçüldü): 150K ticket ~1.8 sn, 247K yorum ~2.5 sn — `LATERAL` + `generate_series` ile toplu üretim (satır satır INSERT'ten kat kat hızlı).

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Çok kiracılı SaaS şeması:** Her tabloda `kiraci_id`, kiracı-içi tekillik (`UNIQUE(kiraci_id, ...)`), ve **bileşik FK ile kiracı bütünlüğü**. Bu, "paylaşımlı tablo" (shared-table) çok kiracılılık modelidir — tek şema, satır düzeyi izolasyon ([M18b](M18b_capstone_analitik_tuning.md) RLS). Alternatifler (şema-başına-kiracı, DB-başına-kiracı) izolasyonu artırır ama ölçeklenmeyi zorlaştırır; paylaşımlı tablo en yaygınıdır ve bileşik FK + RLS ile güvenli kurulur.

**Desen 2 — Tarihçe/olay tabloları:** `durum_gecmisi` ve `atama` birer olay/tarihçe tablosudur (append-only). Mevcut durumu `ticket.durum`'da tutmak (denormalizasyon, [M17](M17_performans_tuning.md)) + tam geçmişi `durum_gecmisi`'nde tutmak yaygın bir desendir: hızlı okuma (mevcut durum) + tam denetim izi (geçmiş). [M18b](M18b_capstone_analitik_tuning.md) bu tarihçeyi window fonksiyonlarıyla (çözüm süresi, [M12](M12_window_functions.md)) analiz edecek.

**Desen 3 — Hiyerarşik referans veri:** `etiket.ust_etiket_id` self-reference, kategori ağaçları/organizasyon şemaları/yorum thread'leri için standart desendir. Ağaç sığsa (burada 3 seviye) recursive CTE ([M07](M07_cte.md)/[M18b](M18b_capstone_analitik_tuning.md)) ucuz; derin/geniş ağaçlarda `ltree` veya closure table düşünülür.

---

### 11. MİNİ PROJE

**Görev:** Helpdesk şemasını iki gerçekçi gereksinimle genişlet.

1. **SLA takibi:** `sla_kural(kiraci_id, oncelik, hedef_saat)` tablosu (SV3) + `ticket`'a hesaplanabilir "SLA ihlali" kavramı. Bileşik FK ile `(kiraci_id, oncelik)` bütünlüğü.
2. **Ek dosyalar:** `ek(id, ticket_id, dosya_ad, boyut_kb)` tablosu; `boyut_kb > 0` CHECK; ticket'a FK; kiracı bütünlüğü için bileşik FK (`(kiraci_id, ticket_id) → ticket(kiraci_id, id)` — `ticket`'a `UNIQUE(kiraci_id, id)` ekle).

**Kanıt:** Tüm DDL + kısıtların bilinen-pozitif testleri + bir kiracı-sızıntı denemesinin reddi. Şemanın hâlâ BCNF olduğunu (yeni geçişli bağımlılık yok) bir cümleyle gerekçelendir.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M18a](../cevaplar/M18a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Bir ticket neden yanlış kiracının projesine bağlanabilir ve bunu şema düzeyinde nasıl engellersin?** (Örnek 5.)
2. **`generate_series(1, floor(random()*4))` ile ticket başına 0-3 yorum ürettin ama hepsi aynı sayıda çıktı. Neden, nasıl düzeltirsin?** (Örnek 3-4, T2.)
3. **Bir bütünlük denetimi 0 ihlal döndürdü. Bu "veri temiz" mi "sorgu bozuk" mu — nasıl emin olursun?** (Örnek 6.)
4. **Neden `UNIQUE(eposta)` değil `UNIQUE(kiraci_id, eposta)`?** (Örnek 1, T7.)
5. **Bileşik FK için referans tablosunda ne gerekir, neden?** (Örnek 5.)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Bir domain'i BCNF normalize şemaya çeviririm | ☐ Evet ☐ Hayır | §3, Örnek 1-2 |
| M:N/hiyerarşi/kiracı izolasyonunu doğru modellerim | ☐ Evet ☐ Hayır | §3, Örnek 2, 5 |
| Bileşik FK ile kiracı bütünlüğünü şemada zorlarım | ☐ Evet ☐ Hayır | Örnek 5 |
| Ölçekte gerçekçi veri üretir, dağılımı doğrularım | ☐ Evet ☐ Hayır | Örnek 3-4 |
| Korelasyonlu rastgelelik tuzağını tanırım | ☐ Evet ☐ Hayır | Örnek 3, T2-T3 |
| Bütünlük denetimini bilinen-pozitifle sınarım | ☐ Evet ☐ Hayır | Örnek 6-7 |

---

### 14. ÖZET KART
```
M18a — CAPSTONE I: DOMAIN TASARIMI + BÜTÜNLÜK
─────────────────────────────────────────────
Temel Kavram     : İyi şema geçersiz durumu TEMSİL EDİLEMEZ kılar. Kiracı
                   sızıntısı bir uygulama hatası değil, bir FK ihlali olmalı.
Anahtar Sözdizimi:
  CREATE DOMAIN eposta_t AS text CHECK (...);
  UNIQUE (kiraci_id, eposta)         -- kiraci-içi tekillik
  UNIQUE (kiraci_id, id)             -- bileşik FK için referans
  FOREIGN KEY (kiraci_id, proje_id) REFERENCES proje (kiraci_id, id)  -- kiracı bütünlüğü
  generate_series(1,N) CROSS JOIN LATERAL (SELECT random() WHERE g IS NOT NULL)
Altın Kural      : Kiracı bütünlüğünü uygulamaya değil ŞEMAYA (bileşik FK) göm.
                   Ölçek verisini üretince min/max/count ile DOĞRULA.
Tuzak            : Korelasyonsuz LATERAL/generate_series random'ı bir kez katlanır.
─────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA
- PostgreSQL — `CREATE TABLE` (constraints): https://www.postgresql.org/docs/17/sql-createtable.html
- PostgreSQL — Foreign keys (composite): https://www.postgresql.org/docs/17/ddl-constraints.html#DDL-CONSTRAINTS-FK
- PostgreSQL — `CREATE DOMAIN`: https://www.postgresql.org/docs/17/sql-createdomain.html
- PostgreSQL — `GENERATED AS IDENTITY`: https://www.postgresql.org/docs/17/sql-createtable.html#SQL-CREATETABLE-PARMS-GENERATED-IDENTITY
- PostgreSQL — `generate_series` / `LATERAL`: https://www.postgresql.org/docs/17/queries-table-expressions.html#QUERIES-LATERAL

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M18a](M18a_capstone_tasarim.md) sağlam bir temel kurdu: BCNF normalize, kiracı bütünlüğü bileşik FK ile şemaya gömülü, 933K satır gerçekçi veri, bütünlük bilinen-pozitiflerle doğrulanmış. Ama bu veritabanı henüz **sorgulanmadı, optimize edilmedi, korunmadı.**

**[M18b](M18b_capstone_analitik_tuning.md) (Capstone II)** bu temeli kullanır:
- **Analitik suite ([M05](M05_aggregate_group_by.md)/[M07](M07_cte.md)/[M12](M12_window_functions.md)):** SLA/çözüm süresi percentile'ları (window, `durum_gecmisi` üstünde), kategori rollup (recursive CTE, `etiket` ağacı), kiracı bazında ticket metrikleri (JOIN zinciri + agrega).
- **Tuning turu ([M17](M17_performans_tuning.md)):** [M18a](M18a_capstone_tasarim.md) **kasıtlı olarak index koymadı** — [M18b](M18b_capstone_analitik_tuning.md) önce yavaş analitik sorguları ölçecek, darboğazı `EXPLAIN (ANALYZE, BUFFERS)` ile teşhis edecek, doğru index'i ekleyecek, yeniden ölçecek ([M17](M17_performans_tuning.md) metodolojisi).
- **Concurrency (M13/[M14](M14_kilitler_deadlock.md)):** Ticket atama ve durum geçişi yarışları — iki ajan aynı ticket'ı alırsa (`FOR UPDATE`/`SKIP LOCKED`).
- **Güvenlik ([M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)):** Çok kiracılı RLS (`kiraci_id` politikası — [M18a](M18a_capstone_tasarim.md)'nın bileşik FK'sinin erişim tarafı), injection-safe arama, sahiplik ayrımı, denetim trigger'ı → güvenlik günlüğü.
- **Optimizasyon raporu:** Her yavaş sorgu ölçülür, darboğaz teşhis edilir, müdahale + kazanç üçer koşumla belgelenir.

[M18b](M18b_capstone_analitik_tuning.md) bittiğinde Capstone tamamlanır ve müfredatın tüm fazları tek bir gerçek uygulamada birleşmiş olur. Kalan yalnız [CMP-01](CMP01_window_functions_farklari.md)/02/03 (motor karşılaştırmaları).

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M17 — Performans Tuning](M17_performans_tuning.md)
- [M09 — Veri Bütünlüğü](M09_veri_butunlugu.md)
- [M07 — CTE — Common Table Expressions](M07_cte.md)

### ➡️ Sıradaki Modüller
- [M18b — Capstone II — Analitik + Tuning + Güvenlik](M18b_capstone_analitik_tuning.md)

### 🗂️ Aynı Faz: Faz-3 Proje
- [M18b — Capstone II — Analitik + Tuning + Güvenlik](M18b_capstone_analitik_tuning.md)

### 💡 Temel Kavramlar
- `domain-modelleme`
- `M:N junction`
- `self-ref hiyerarşi`
- `bileşik-FK`
- `CREATE DOMAIN`
- `ölçek-verisi`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
