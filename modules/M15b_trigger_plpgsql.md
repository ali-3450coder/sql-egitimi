---
id: M15b
title: "Trigger + PL/pgSQL"
subtitle: "BEFORE/AFTER/INSTEAD OF, PL/pgSQL, SECURITY DEFINER"
phase: "Faz-3 Uzmanlık"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - trigger
  - plpgsql
  - before
  - after
  - instead-of
  - security-definer
  - audit
  - procedure
prereqs: ["[[M15a_view_materialized_view|M15a]]", "[[M13a_transaction_acid_izolasyon|M13a]]", "[[M14_kilitler_deadlock|M14]]", "[[M09_veri_butunlugu|M09]]"]
next: ["[[M16a_sql_injection|M16a]]", "[[M16b_yetkilendirme_rls|M16b]]"]
kavramlar: ["TRIGGER", "BEFORE", "AFTER", "INSTEAD OF", "FOR EACH ROW", "FOR EACH STATEMENT", "NEW", "OLD"]
ozet: "SECURITY DEFINER + sabitlenmemiş search_path = ayrıcalık yükseltme canlı gösterildi. Fonksiyon-içi retry para kaybettirir."
type: modül
---

# MODÜL [M15b](M15b_trigger_plpgsql.md): Trigger + PL/pgSQL — Mantığı Veritabanının İçine Taşımak
## Faz: Uzmanlık | Motor: PostgreSQL 17 · SQLite 3.52 · MySQL 8.4 | Süre: ~5-6 saat

---

### META
- **Bağımlılık:** [M15a](M15a_view_materialized_view.md) (View + MatView) · [M13a](M13a_transaction_acid_izolasyon.md) (Transaction/İzolasyon) · [M14](M14_kilitler_deadlock.md) (Kilitler) · [M09](M09_veri_butunlugu.md) (Constraint)
- **Sonraki:** [M16a](M16a_sql_injection.md) (SQL Injection) → [M16b](M16b_yetkilendirme_rls.md) (Yetkilendirme + RLS)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m15b.sql` (tekrar çalıştırılabilir; başlığındaki notları oku). Gerekenler: rol oluşturma yetkisi (CREATEROLE ya da superuser).
- **Anahtar kavramlar:** trigger, `BEFORE`/`AFTER`/`INSTEAD OF`, `FOR EACH ROW` vs `FOR EACH STATEMENT`, `NEW`/`OLD`, `RETURN NULL` ile iptal, `WHEN` koşulu, trigger sırası, PL/pgSQL (`DECLARE`/`IF`/`LOOP`/`RAISE`/`FOUND`), `EXCEPTION WHEN`, DB-içi retry, `SECURITY DEFINER` + `search_path`, `pg_trigger_depth()`, `TRUNCATE` trigger

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** `CREATE TRIGGER ... BEFORE/AFTER/INSTEAD OF ... FOR EACH ROW/STATEMENT EXECUTE FUNCTION f()` iskeletini; PostgreSQL'de trigger'ın bir **fonksiyon** çağırdığını; `NEW`/`OLD`/`TG_OP` değişkenlerini.
- **Anlar:** `BEFORE`'un satırı **yazılmadan önce** çalıştığı için `NEW`'i değiştirebildiğini, `AFTER`'ın değiştiremediğini; `FOR EACH ROW`'un satır başına, `FOR EACH STATEMENT`'ın ifade başına ateşlediğini.
- **Uygular:** Bir `INSTEAD OF` trigger ile [M15a](M15a_view_materialized_view.md)'da yazılamayan join view'i yazılabilir yapar; `WITH CHECK OPTION`'ın ifade edemediği çapraz-tablo kuralını trigger ile kurar.
- **Analiz eder:** `INSERT 0 0` gibi sessiz bir sonucun bir `BEFORE ... RETURN NULL`'dan mı geldiğini teşhis eder; bir trigger'ın performans maliyetini `EXPLAIN`'in `Trigger for ...` satırından okur.
- **Değerlendirir:** Bir iş kuralının constraint ([M09](M09_veri_butunlugu.md)) ile mi, trigger ile mi, yoksa uygulama katmanında mı yaşaması gerektiğine karar verir; trigger'ın **atomikliğini** ve **görünmezliğini** tartar.
- **Yeni durumda üretir:** Bir denetim (audit) sistemi tasarlar; DB-içi bir serileştirme-hatası retry mekanizması kurar ve `SECURITY DEFINER` fonksiyonu `search_path` enjeksiyonuna karşı sağlamlaştırır.

---

### 2. NEDEN BU MODÜL VAR?

[M15a](M15a_view_materialized_view.md) bildirimsel yarıyı bitirdi ve üç duvara çarptı: SQLite'ta view'e yazılamıyordu, `WITH CHECK OPTION` başka tabloya bakamıyordu, matview elle tazeleniyordu. Üçünün de cevabı aynı: **mantığı veritabanının içine taşımak.**

Somut acı: bir e-ticaret sisteminde "sipariş toplamı hiçbir zaman negatif olmasın" kuralı uygulama katmanında yaşıyor. Üç farklı servis siparişe yazıyor — biri Python, biri bir cron betiği, biri de gece çalışan bir düzeltme scripti. İkisi kuralı uyguluyor, üçüncüsü unutmuş. Veri yavaş yavaş bozuluyor ve kimse fark etmiyor çünkü bozan kod ile okuyan kod aynı yerde değil. Trigger bu kuralı **verinin yanına**, her yazım yolunun zorunlu geçtiği tek noktaya koyar. Ama aynı güç ters de teper: görünmez bir trigger, `INSERT`'ini sessizce yutabilir, sonsuz döngüye girebilir, ya da `SECURITY DEFINER` ile yazıldıysa bir ayrıcalık yükseltme (privilege escalation) vektörüne dönüşebilir.

Bu modül trigger'ın hem kalkan hem silah olduğunu ölçerek gösterir.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 Trigger nedir: veriye iliştirilmiş bir olay dinleyicisi

[M15a](M15a_view_materialized_view.md)'da view **bildirimseldi** — "ne istediğimi" söyledik. Trigger **prosedüreldir** — "ne olduğunda ne yapılacağını" söyler. Bir olay (`INSERT`/`UPDATE`/`DELETE`/`TRUNCATE`) belirli bir tabloda gerçekleştiğinde, motor senin kodunu **otomatik ve zorunlu** olarak çalıştırır. Uygulama bunu atlayamaz, unutamaz, çevresinden dolaşamaz.

```
NORMAL YAZIM:       uygulama --INSERT--> tablo
TRIGGER'LI YAZIM:   uygulama --INSERT--> [BEFORE trigger] --> tablo --> [AFTER trigger]
```

#### 3.2 PostgreSQL'in ayrımı: trigger ≠ fonksiyon

Kritik bir mimari karar: PostgreSQL'de `CREATE TRIGGER` **kod içermez.** Trigger yalnızca bir *bağlamadır* — "bu olayda şu fonksiyonu çağır" der. Asıl mantık `RETURNS trigger` tipinde bir **fonksiyonda** yaşar ve o fonksiyonun dili genellikle **PL/pgSQL**'dir.

Bu yüzden bu modül ikisini ayırmaz: PostgreSQL'de trigger'ı fonksiyonsuz, fonksiyonun gövdesini PL/pgSQL'siz yazamazsın. M15 planlanırken "dört bağımsız araç" oldukları için bölünmüştü; ama **[M15b](M15b_trigger_plpgsql.md)'nin içinde** trigger ile PL/pgSQL tek bir nedensel zincirdir — bu yüzden PL/pgSQL'i ayrı bir dil kataloğu olarak değil, trigger örneklerinin gövdesinde öğreteceğiz.

> MySQL ve SQLite'ta kod doğrudan `CREATE TRIGGER ... BEGIN ... END` içine gömülüdür — ayrı fonksiyon yoktur. Bu, §4'teki en görünür motor farkıdır.

#### 3.3 İki eksen: NE ZAMAN ve KAÇ KEZ

Her trigger iki bağımsız seçim üzerine kuruludur:

**Zamanlama ekseni — NE ZAMAN:**
- `BEFORE`: satır tabloya yazılmadan **önce**. `NEW`'i değiştirebilir (`NEW.x := ...`), `RETURN NULL` ile işlemi **iptal** edebilir. Doğrulama ve normalleştirme buraya.
- `AFTER`: satır yazıldıktan **sonra**. `NEW`'i değiştiremez (artık geç). Denetim, türetilmiş tablo güncelleme, bildirim buraya.
- `INSTEAD OF`: yalnız **view'ler** için. Motorun yapamayacağı yazımı senin koduna devreder.

**Granülerlik ekseni — KAÇ KEZ:**
- `FOR EACH ROW`: etkilenen **her satır** için bir kez. `NEW`/`OLD` doludur.
- `FOR EACH STATEMENT`: `INSERT`/`UPDATE`/`DELETE` **ifadesi** başına bir kez — kaç satır etkilendiğinden bağımsız, hatta **sıfır** satır etkilense bile. `NEW`/`OLD` yoktur.

**Anahtar sezgi:** Trigger, verinin değişimini bir *olaya* çevirir; `BEFORE`/`AFTER` o olaya **ne zaman**, `FOR EACH ROW`/`STATEMENT` **kaç kez** müdahale edeceğini belirler. İki eksen dört köşe üretir ve doğru köşeyi seçmek trigger tasarımının tamamıdır.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL

SQL standardı trigger'ları (`BEFORE`/`AFTER`, `FOR EACH ROW`/`STATEMENT`, `REFERENCING ... OLD/NEW`) tanımlar. `INSTEAD OF` view trigger'ları da standarttadır. Ancak trigger gövdesinin **dili** standart dışıdır — her motor kendi prosedürel dilini kullanır (PostgreSQL: PL/pgSQL; MySQL: kendi saklı yordam dili; SQLite: sınırlı bir SQL alt kümesi).

#### 4.2 PostgreSQL Davranışı [PostgreSQL]

- Trigger bir **fonksiyon** çağırır (`EXECUTE FUNCTION f()`); fonksiyon `RETURNS trigger`.
- `BEFORE ... FOR EACH ROW` fonksiyonunun dönüşü **anlamlıdır**: `RETURN NEW` (belki değiştirilmiş) devam, `RETURN NULL` işlemi **iptal** eder.
- `AFTER` ve `STATEMENT` trigger'larında dönüş değeri **yok sayılır** (geleneksel olarak `RETURN NULL`).
- Bir olayda birden çok trigger varsa sıra **ada göre alfabetiktir** (§5 Örnek 4).
- `WHEN (koşul)` ile fonksiyon çağrısı bile atlanabilir (§5 Örnek 5).
- `pg_trigger_depth()` özyineleme derinliğini verir; `TG_OP`/`TG_TABLE_NAME`/`TG_WHEN`/`TG_NAME` bağlam sağlar.
- `TRUNCATE` yalnız `FOR EACH STATEMENT` trigger'ıyla yakalanır; `DELETE` trigger'ı `TRUNCATE`'i **görmez**.
- `CREATE TRIGGER` **`SHARE ROW EXCLUSIVE`** kilidi alır (§5 Örnek 12 — [M14](M14_kilitler_deadlock.md) borcu).

#### 4.3 SQLite Davranışı [SQLite]

- Kod doğrudan `CREATE TRIGGER ... BEGIN ... END` içinde; ayrı fonksiyon yok, değişken/döngü yok — yalnız SQL ifadeleri.
- `FOR EACH STATEMENT` **yok** (syntax error); **her trigger** satır düzeyidir.
- `INSTEAD OF` **var** — view'e yazmanın tek yolu ([M15a](M15a_view_materialized_view.md)'da view'ler salt okunurdu).
- `BEFORE` trigger'ında `NEW`'e **atama yapılamaz** (satır henüz yok); yalnız `RAISE(ABORT,...)` ile reddedebilirsin.
- `RAISE(ABORT|FAIL|IGNORE|ROLLBACK, 'msg')` — hata fırlatma mekanizması.
- `recursive_triggers` PRAGMA'sı varsayılan **kapalı** (ölçüldü: `0`).

#### 4.4 MySQL Davranışı [MySQL]

- Kod `CREATE TRIGGER ... FOR EACH ROW BEGIN ... END` içinde; ayrı fonksiyon yok.
- **`mysql -e` ile trigger yaratılamaz** — gövdedeki `;` ifadeyi böler. `DELIMITER //` ile **dosyadan** beslemek zorunlu. *(Bu ortam tuzağı bu modülde keşfedildi.)*
- `BEFORE ... FOR EACH ROW`'da `SET NEW.x = ...` ile `NEW` değiştirilebilir (PG gibi, SQLite'ın aksine).
- `SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '...'` ile hata fırlatılır (→ `ERROR 1644`).
- **`FOR EACH STATEMENT` YOK** (`ERROR 1064`) — her trigger satır düzeyi.
- **`INSTEAD OF` YOK** (`ERROR 1064`) — view'e yazma yalnız otomatik-güncellenebilir view ile.
- Bir olayda birden çok trigger'ın sırası **`FOLLOWS`/`PRECEDES`** ile açıkça belirtilir (PG'nin alfabetik sırasının aksine).

#### 4.5 Karar özeti

| Özellik | PostgreSQL 17 | SQLite 3.52 | MySQL 8.4 |
|---|---|---|---|
| Ayrı fonksiyon | ✅ (zorunlu) | ❌ (gömülü) | ❌ (gömülü) |
| Prosedürel dil (değişken/döngü) | ✅ PL/pgSQL | ❌ | ✅ |
| `FOR EACH STATEMENT` | ✅ | ❌ | ❌ |
| `INSTEAD OF` (view) | ✅ | ✅ | ❌ |
| `BEFORE`'da `NEW` değiştir | ✅ | ❌ | ✅ |
| Çoklu trigger sırası | ada göre (belgeli) | **tanımsız** (belgelenmemiş — güvenme) | `FOLLOWS`/`PRECEDES` |
| `TRUNCATE` trigger | ✅ | ❌ | ❌ |
| Hata fırlatma | `RAISE` | `RAISE()` | `SIGNAL` |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

İzole `test_m15b` şeması. Temel tablo: `urun (id, ad, fiyat, stok, guncelleme, kategori_id)`. Kurulum: `psql -d sql_egitim -f seed/tezgah/m15b.sql`, sonra oturumda `SET search_path = test_m15b, egitim, public;`. Tezgâh `kategori`, boş `urun`, `iz` + `iz_birak()`, `hesap`, `log_deneme`, `m15b_saldirgan`/`m15b_yabanci` rollerini ve `saldirgan_alani` şemasını kurar; örnekler sırayla koşturulur (her örnek öncekinin bıraktığı veriyi kullanır).

---

#### Örnek 1: İlk trigger — `BEFORE` ile otomatik damga

```sql
CREATE FUNCTION damga() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.guncelleme := now();
  RETURN NEW;
END $$;

CREATE TRIGGER tg_damga BEFORE INSERT OR UPDATE ON urun
  FOR EACH ROW EXECUTE FUNCTION damga();

INSERT INTO urun (ad, fiyat, stok) VALUES ('Klavye', 500, 10), ('Mouse', 300, 25);
SELECT id, ad, fiyat, guncelleme IS NOT NULL AS damga_kondu FROM urun ORDER BY id;
```
```
 id |   ad   | fiyat  | damga_kondu 
----+--------+--------+-------------
  1 | Klavye | 500.00 | t
  2 | Mouse  | 300.00 | t
```

**Yorum:** `INSERT` `guncelleme` sütunundan hiç söz etmedi ama iki satırda da damga kondu. `BEFORE` trigger'ı satır diske yazılmadan önce `NEW`'i yakaladı ve alanı doldurdu. Bu, "her yazımda `updated_at` güncelle" kuralının uygulama katmanına **hiç bırakılmadan** verinin yanında yaşamasıdır — hangi servis yazarsa yazsın, damga garantidir.

---

#### Örnek 2: `AFTER`'da `NEW`'i değiştirmek sessizce yok sayılır

```sql
CREATE FUNCTION after_degistir() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.fiyat := 99999;
  RETURN NEW;
END $$;
CREATE TRIGGER tg_after AFTER INSERT ON urun FOR EACH ROW EXECUTE FUNCTION after_degistir();

INSERT INTO urun (ad,fiyat) VALUES ('Webcam', 800);
SELECT ad, fiyat FROM urun WHERE ad='Webcam';
```
```
   ad   | fiyat  
--------+--------
 Webcam | 800.00
```

**Yorum:** `AFTER` trigger'ı `NEW.fiyat`'ı 99999 yaptı ama tabloya **800.00** yazıldı — hata yok, uyarı yok, sadece etkisiz. Sebep zamanlamadır: `AFTER` çalıştığında satır **zaten diskte**; `NEW` artık geçmişin bir kopyasıdır, ona yazmak hiçbir yere gitmez. Bu, "trigger'ım çalışıyor ama değeri değiştirmiyor" ticket'ının en sık kök nedenidir. **`NEW`'i değiştireceksen `BEFORE` kullan.**

---

#### Örnek 3: EN PAHALI TUZAK — `BEFORE ... RETURN NULL` sessizce iptal eder

```sql
CREATE FUNCTION stok_suz() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.stok = 0 THEN
    RETURN NULL;          -- niyet: stoksuz urunu "atla"
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER tg_suz BEFORE INSERT ON urun FOR EACH ROW EXECUTE FUNCTION stok_suz();

INSERT INTO urun (ad,fiyat,stok) VALUES ('Hayalet', 100, 0);
```
```
INSERT 0 0
```

`RETURNING` bile boş döner:
```sql
INSERT INTO urun (ad,fiyat,stok) VALUES ('Hayalet2', 100, 0) RETURNING id, ad;
```
```
 id | ad 
----+----
(0 rows)
INSERT 0 0
SELECT count(*) FROM urun WHERE ad LIKE 'Hayalet%';  -->  0
```

**Yorum:** `INSERT 0 0` — **hata yok, satır yok.** Bu, [M15a](M15a_view_materialized_view.md)'nın "kaybolan satır" tuzağının (view'e `WITH CHECK OPTION`'sız yazma) trigger'daki birebir kardeşidir. Fark daha da sinsi: burada satır sayısı doğru raporlanıyor (`0`), ama uygulama çoğu zaman dönüş kodunu kontrol etmez ve "kaydettim" varsayar.

`BEFORE ... FOR EACH ROW`'da `RETURN NULL` bir **iptal komutudur** ve tamamen sessizdir. Bir satırı gerçekten reddetmek istiyorsan `RAISE EXCEPTION` kullan — o gürültü çıkarır, iz bırakır, uygulamaya ulaşır. `RETURN NULL`'ı yalnız "bu satırı bilinçli ve sessizce atla" gerçekten istediğinde kullan.

---

#### Örnek 4: `FOR EACH ROW` vs `FOR EACH STATEMENT` — sayarak

```sql
CREATE TABLE sayac (tur text PRIMARY KEY, n int NOT NULL DEFAULT 0);
INSERT INTO sayac VALUES ('satir',0), ('ifade',0);

CREATE FUNCTION say_satir() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN UPDATE sayac SET n = n + 1 WHERE tur='satir'; RETURN NULL; END $$;
CREATE FUNCTION say_ifade() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN UPDATE sayac SET n = n + 1 WHERE tur='ifade'; RETURN NULL; END $$;

CREATE TRIGGER tg_satir AFTER UPDATE ON urun FOR EACH ROW       EXECUTE FUNCTION say_satir();
CREATE TRIGGER tg_ifade AFTER UPDATE ON urun FOR EACH STATEMENT EXECUTE FUNCTION say_ifade();
```

**Tek ifade, 3 satır günceller:**
```sql
UPDATE urun SET stok = stok + 1;    -- 3 satir etkiler
SELECT * FROM sayac ORDER BY tur;
```
```
  tur  | n 
-------+---
 ifade | 1
 satir | 3
```

**Hiç satır eşlemeyen ifade:**
```sql
UPDATE sayac SET n=0;
UPDATE urun SET stok=stok+1 WHERE ad='YOK';   -- 0 satir etkiler
SELECT * FROM sayac ORDER BY tur;
```
```
  tur  | n 
-------+---
 ifade | 1
 satir | 0
```

**Yorum:** İki ayrı olgu tek deneyde. (1) 3 satırlık `UPDATE` → satır trigger'ı **3×**, ifade trigger'ı **1×**. (2) **Hiç satır eşlemeyen** `UPDATE` → satır trigger'ı **0×** ama ifade trigger'ı **yine 1×**. Bu ikinci sonuç kritiktir: `FOR EACH STATEMENT` "bir şey oldu mu" değil, "**ifade çalıştı mı**" sorusuna ateşlenir. Bir tabloya yapılan her `DELETE` girişimini (sonuçsuz olsa bile) loglamak istiyorsan `STATEMENT` doğru araçtır; toplu güncellemede satır başına maliyet ödememek de öyle.

---

#### Örnek 5: `WHEN` koşulu — fonksiyon çağrısını bile atlar

```sql
CREATE TABLE cagri (n int NOT NULL);  INSERT INTO cagri VALUES (0);   -- cagri sayaci
CREATE FUNCTION pahali_is() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN UPDATE cagri SET n = n + 1; RETURN NULL; END $$;

-- WHEN OLMADAN
CREATE TRIGGER tg_hepsi AFTER UPDATE ON urun FOR EACH ROW EXECUTE FUNCTION pahali_is();
UPDATE urun SET ad = ad;         -- 4 satir, fiyat DEGISMIYOR
SELECT n FROM cagri;   -->  4
```

```sql
-- WHEN ILE: yalniz fiyat GERCEKTEN degistiyse
DROP TRIGGER tg_hepsi ON urun;  UPDATE cagri SET n = 0;
CREATE TRIGGER tg_kosullu AFTER UPDATE ON urun FOR EACH ROW
  WHEN (OLD.fiyat IS DISTINCT FROM NEW.fiyat) EXECUTE FUNCTION pahali_is();

UPDATE urun SET ad = ad;          -- fiyat degismiyor
SELECT n FROM cagri;   -->  0
UPDATE urun SET fiyat = fiyat+1;  -- fiyat GERCEKTEN degisiyor
SELECT n FROM cagri;   -->  4
```

**Yorum:** `WHEN` koşulsuz trigger 4 kez çalıştı; `IS DISTINCT FROM` koşuluyla, fiyat değişmeyen aynı `UPDATE`'te **0** kez. Koşul fonksiyonun **içine** `IF` olarak da yazılabilirdi ama o zaman fonksiyon yine de **çağrılır** (PL/pgSQL bağlamı kurulur, sonra çıkılır). `WHEN` çağrının kendisini eler — sıcak yolda çalışan bir trigger için ölçülebilir bir tasarruf. `IS DISTINCT FROM`'un burada olması da önemli ([M02](M02_select_temelleri.md) dersi): `OLD.fiyat = NULL` ile `NEW.fiyat = NULL` karşılaştırması `=` ile `UNKNOWN` verir; `WHEN (OLD.fiyat <> NEW.fiyat)` yazılsaydı NULL'dan değere (ya da değerden NULL'a) geçiş `UNKNOWN` → trigger **ateşlenmez**, değişiklik sessizce kaçırılırdı.

---

#### Örnek 6: Birden çok trigger — sıra **ada göre**, oluşturmaya göre değil

```sql
-- KASITLI olarak ters alfabetik sirayla olusturuluyor
CREATE TRIGGER z_ucuncu  BEFORE INSERT ON urun FOR EACH ROW EXECUTE FUNCTION iz_birak();
CREATE TRIGGER m_ikinci  BEFORE INSERT ON urun FOR EACH ROW EXECUTE FUNCTION iz_birak();
CREATE TRIGGER a_birinci BEFORE INSERT ON urun FOR EACH ROW EXECUTE FUNCTION iz_birak();

INSERT INTO urun (ad,fiyat,stok) VALUES ('SiraTesti',10,1);
SELECT sira, etiket FROM iz ORDER BY sira;
```
```
 sira |           etiket            
------+-----------------------------
    1 | a_birinci / BEFORE / INSERT
    2 | m_ikinci / BEFORE / INSERT
    3 | z_ucuncu / BEFORE / INSERT
```

**Yorum:** Oluşturma sırası z→m→a; ateşleme sırası **a→m→z**. PostgreSQL aynı olayın trigger'larını **ada göre alfabetik** çalıştırır, oluşturma sırasına göre değil. Bu bir kapris değil, bir **kontrol aracıdır**: iki trigger'ın deterministik sırada çalışması gerekiyorsa (önce doğrula, sonra logla) adlarını `10_dogrula`, `20_logla` gibi verirsin. MySQL bunu `FOLLOWS`/`PRECEDES` ile açıkça yapar (§4.4); SQLite'ta sıra tanımsızdır ve güvenilmemelidir.

---

#### Örnek 7: `INSTEAD OF` — [M15a](M15a_view_materialized_view.md)'nın 1. borcu kapanıyor

[M15a](M15a_view_materialized_view.md)'da iki tabloyu birleştiren view otomatik-güncellenebilir **değildi**:

```sql
CREATE VIEW v_urun_detay AS
  SELECT u.id, u.ad, u.fiyat, u.stok, k.ad AS kategori_ad
  FROM urun u JOIN kategori k ON k.id = u.kategori_id;

INSERT INTO v_urun_detay (ad,fiyat,stok,kategori_ad) VALUES ('Monitor', 4000, 3, 'Ekran');
```
```
ERROR:  cannot insert into view "v_urun_detay"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger ...
```

Hata mesajı çözümü söylüyor. `INSTEAD OF` trigger'ı kategori **adını** id'ye çevirir:

```sql
CREATE FUNCTION v_urun_detay_ins() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE k_id int;
BEGIN
  SELECT id INTO k_id FROM kategori WHERE ad = NEW.kategori_ad;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'bilinmeyen kategori: %', NEW.kategori_ad
      USING ERRCODE = 'foreign_key_violation', HINT = 'once kategori tablosuna ekle';
  END IF;
  INSERT INTO urun (ad, fiyat, stok, kategori_id)
    VALUES (NEW.ad, NEW.fiyat, NEW.stok, k_id)
    RETURNING id INTO NEW.id;
  RETURN NEW;
END $$;
CREATE TRIGGER tg_detay_ins INSTEAD OF INSERT ON v_urun_detay
  FOR EACH ROW EXECUTE FUNCTION v_urun_detay_ins();

INSERT INTO v_urun_detay (ad,fiyat,stok,kategori_ad) VALUES ('Monitor', 4000, 3, 'Ekran') RETURNING id, ad, kategori_ad;
```
```
 id |   ad    | kategori_ad 
----+---------+-------------
  7 | Monitor | Ekran
INSERT 0 1
```

`RAISE` de çalışıyor:
```sql
INSERT INTO v_urun_detay (ad,fiyat,stok,kategori_ad) VALUES ('X', 1, 1, 'Uzay Araci');
```
```
ERROR:  bilinmeyen kategori: Uzay Araci
HINT:  once kategori tablosuna ekle
```

**Yorum:** `INSTEAD OF`, motorun "yapamam" dediği yazımı senin koduna devreder. `FOUND` değişkeni (bir önceki SQL komutunun satır bulup bulmadığı) ve `RETURNING ... INTO NEW.id` (üretilen id'yi geri view'e verme) PL/pgSQL'in trigger içindeki iki temel aracıdır.

**[M15a](M15a_view_materialized_view.md) dersinin devamı — katalog iki çift sütun tutar:**
```sql
SELECT table_name, is_updatable, is_trigger_insertable_into
FROM information_schema.views WHERE table_schema='test_m15b';
```
```
  table_name  | is_updatable | is_trigger_insertable_into 
--------------+--------------+----------------------------
 v_urun_detay | NO           | YES
```
`is_updatable = NO` (otomatik değil) **ama** `is_trigger_insertable_into = YES` (trigger var). [M15a](M15a_view_materialized_view.md)'da yalnız ilk çifti okumuştuk; view'e yazılabilirliği denetlerken **her iki çifti** okumak gerekir.

---

#### Örnek 8: Çapraz-tablo kuralı — [M15a](M15a_view_materialized_view.md)'nın 2. borcu, `WITH CHECK OPTION`'ın yapamadığı

"Ürün fiyatı, kategorisinin tavan fiyatını geçmesin." Bu kural **başka bir tabloya** bakar. Önce `CHECK` ile deneyelim:

```sql
ALTER TABLE urun ADD CONSTRAINT c_tavan
  CHECK (fiyat <= (SELECT tavan_fiyat FROM kategori WHERE id = kategori_id));
```
```
ERROR:  cannot use subquery in check constraint
```

`CHECK` ([M09](M09_veri_butunlugu.md)) ve `WITH CHECK OPTION` ([M15a](M15a_view_materialized_view.md)) yalnız **aynı satırın** sütunlarını görebilir. Kural trigger ister:

```sql
CREATE FUNCTION tavan_kontrol() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE tavan numeric;
BEGIN
  SELECT tavan_fiyat INTO tavan FROM kategori WHERE id = NEW.kategori_id;
  IF tavan IS NOT NULL AND NEW.fiyat > tavan THEN
    RAISE EXCEPTION 'fiyat % kategori tavanini (%) asiyor', NEW.fiyat, tavan
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER tg_tavan BEFORE INSERT OR UPDATE ON urun FOR EACH ROW EXECUTE FUNCTION tavan_kontrol();
```
```sql
INSERT INTO urun (ad,fiyat,stok,kategori_id) VALUES ('Lux Klavye', 2500, 1, 1);   -- tavan 1000
```
```
ERROR:  fiyat 2500.00 kategori tavanini (1000.00) asiyor
```
```sql
INSERT INTO urun (ad,fiyat,stok,kategori_id) VALUES ('Normal Klavye', 700, 1, 1) RETURNING ad, fiyat;
```
```
      ad       | fiyat  
---------------+--------
 Normal Klavye | 700.00
```

**Ama trigger constraint DEĞİLDİR — deliği ölçelim:** Trigger yalnız `urun`'e yazımı denetliyor. Kategorinin tavanını düşürürsek:

```sql
UPDATE kategori SET tavan_fiyat = 400 WHERE id=1;   -- urune HIC dokunmadan
SELECT u.ad, u.fiyat, k.tavan_fiyat, (u.fiyat > k.tavan_fiyat) AS ihlal
FROM urun u JOIN kategori k ON k.id=u.kategori_id WHERE u.kategori_id=1;
```
```
      ad       | fiyat  | tavan_fiyat | ihlal 
---------------+--------+-------------+-------
 Klavye        | 501.00 |      400.00 | t
 Mouse         | 301.00 |      400.00 | f
 Webcam        | 801.00 |      400.00 | t
 SiraTesti     |  11.00 |      400.00 | f
 Normal Klavye | 700.00 |      400.00 | t
```

**Yorum:** **3 satır artık kuralı çiğniyor** ve hiçbir trigger devreye girmedi — çünkü değişiklik `urun`'e değil `kategori`'ye yapıldı. Bu [M09](M09_veri_butunlugu.md)'un dersinin trigger'daki karşılığıdır: gerçek bir invariant iki taraftan da korunmalı. Doğru çözüm `kategori` üzerine de bir `UPDATE` trigger'ı koyup tavan düşünce çiğneyen ürünleri kontrol etmektir. **Bir trigger, gördüğü olayı korur; görmediği olayı değil.** Deklaratif constraint'in (mümkün olduğunda) trigger'a üstünlüğü buradan gelir — motor tüm yolları kapatır, sen bir yolu unutabilirsin.

---

#### Örnek 9: Matview'i trigger ile tazele — [M15a](M15a_view_materialized_view.md)'nın 3. borcu

```sql
CREATE MATERIALIZED VIEW mv_kat_ozet AS
  SELECT k.id, k.ad, count(u.id) AS urun_sayisi, coalesce(sum(u.stok),0) AS toplam_stok
  FROM kategori k LEFT JOIN urun u ON u.kategori_id = k.id GROUP BY k.id, k.ad;
CREATE UNIQUE INDEX ON mv_kat_ozet (id);      -- CONCURRENTLY icin (M15a)

CREATE FUNCTION mv_tazele() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY mv_kat_ozet;
  RETURN NULL;
END $$;
CREATE TRIGGER tg_mv AFTER INSERT OR UPDATE OR DELETE ON urun
  FOR EACH STATEMENT EXECUTE FUNCTION mv_tazele();
```
```sql
SELECT ad, urun_sayisi FROM mv_kat_ozet ORDER BY id;   -- Cevre Birimi: 5
INSERT INTO urun (ad,fiyat,stok,kategori_id) VALUES ('Yeni Urun', 50, 5, 1);
SELECT ad, urun_sayisi FROM mv_kat_ozet ORDER BY id;   -- Cevre Birimi: 6
```
```
      ad      | urun_sayisi        (INSERT sonrasi)
--------------+-------------
 Cevre Birimi |           6
 Ekran        |           1
```

**Yorum:** [M15a](M15a_view_materialized_view.md)'da matview elle tazeleniyordu; şimdi taban veri değişince **kendiliğinden** güncelleniyor. `FOR EACH STATEMENT` seçimi bilinçli: bir toplu `INSERT` 500 satır eklese bile matview **bir kez** tazelenir, 500 kez değil. Ama bu deseni Örnek 11'de ölçeceğimiz gibi **dikkatli** kullanmak gerekir — her ifade tam bir `REFRESH` tetikler.

---

#### Örnek 10: Trigger hatası tüm ifadeyi geri alır — atomiklik

```sql
INSERT INTO urun (ad,fiyat,stok,kategori_id) VALUES
  ('ok1',100,1,1),('ok2',100,1,1),('PATLA',9999,1,1),('ok3',100,1,1);
```
```
ERROR:  fiyat 9999.00 kategori tavanini (1000.00) asiyor
```
```sql
SELECT count(*) FROM urun WHERE ad IN ('ok1','ok2','ok3');
```
```
 count 
-------
     0
```

**Yorum:** 3. satırda trigger fırlattı ve **ok1/ok2 dahil hiçbiri girmedi** — tek ifade tek atomik birimdir ([M13a](M13a_transaction_acid_izolasyon.md)). Trigger'ın fırlattığı `RAISE EXCEPTION`, ifadeyi çağıran transaction'ı işaretler; ifadenin o ana kadar yaptığı her şey geri alınır. Bu, trigger tabanlı doğrulamanın **güvenilir** olmasının sebebidir: "yarısı geçti" diye bir durum yok. Uygulama katmanı doğrulaması bu garantiyi kendi başına veremez.

---

#### Örnek 11: Trigger'ın maliyeti — satır başına değil, ifade başına (izole 3'lü ölçüm)

Örnek 9'daki matview-tazeleme trigger'ının bedelini ölçelim. **Aynı 100 satır**, üç kurulum:

| Kurulum | Koşum 1 | Koşum 2 | Koşum 3 |
|---|---|---|---|
| A) 100 satır / **1 ifade** (trigger 1×) | 0.04 s | 0.05 s | 0.05 s |
| B) 100 satır / **100 ifade** (trigger 100×) | 0.46 s | 0.43 s | 0.44 s |
| C) 100 satır / 100 ifade, **trigger YOK** | 0.05 s | 0.03 s | 0.03 s |

```sql
-- A: tek ifade
INSERT INTO urun (ad,fiyat,stok,kategori_id) SELECT 'x'||g,10,1,1 FROM generate_series(1,100) g;
-- B: 100 ayri ifade (DO dongusu)
DO $$ BEGIN FOR i IN 1..100 LOOP
  INSERT INTO urun (ad,fiyat,stok,kategori_id) VALUES ('y'||i,10,1,1);
END LOOP; END $$;
-- C: ayni dongu, ALTER TABLE ... DISABLE TRIGGER tg_mv ile
```

**Yorum:** Aynı 100 satır, üç bant ayrık: **0.04-0.05 / 0.43-0.46 / 0.03-0.05 s**. A ile C neredeyse eşit — demek ki maliyet satırlardan değil, **B'deki 100 kez tetiklenen REFRESH'ten** geliyor. Ölçülen ders: `FOR EACH STATEMENT` bir matview tazeleme trigger'ında **ifade başına** tam bir `REFRESH` maliyeti ödetir. Tek toplu ifade ile 100 küçük ifade arasında ~10× fark var. Yüksek frekanslı tekil yazımların olduğu bir tabloda bu desen (Örnek 9) sistemi dize getirir — orada ya yazımları toplulaştırmak ya da tazelemeyi zamanlanmış bir işe ([M15a](M15a_view_materialized_view.md)'nın cron'u) taşımak gerekir. *([M17](M17_performans_tuning.md) bu maliyeti tuning bağlamında derinleştirecek.)*

> **Not:** C kurulumunda `ALTER TABLE ... DISABLE TRIGGER` kullanıldı — trigger'ı silmeden geçici olarak susturmanın yolu. Toplu veri yüklemede (`COPY`) trigger'ları devre dışı bırakıp sonra bütünlüğü tek seferde doğrulamak yaygın bir üretim desenidir.

---

#### Örnek 12: `CREATE TRIGGER` = `SHARE ROW EXCLUSIVE` — [M14](M14_kilitler_deadlock.md)'ün son borcu

[M14](M14_kilitler_deadlock.md) §4.2'de `CREATE TRIGGER = SHARE ROW EXCLUSIVE` iddiası **belgeye dayanıyordu ve ölçülmemişti**. [M15a](M15a_view_materialized_view.md)'da REFRESH ayağını ölçtük; şimdi trigger ayağı.

**A oturumu `CREATE TRIGGER` tutarken `pg_locks`:**
```sql
BEGIN;
CREATE TRIGGER tg_kilit BEFORE INSERT ON urun FOR EACH ROW EXECUTE FUNCTION damga();
SELECT pg_sleep(6);  COMMIT;
-- (B oturumundan)
SELECT l.mode, l.granted FROM pg_locks l JOIN pg_class c ON c.oid=l.relation
WHERE c.relname='urun' AND c.relnamespace='test_m15b'::regnamespace;
```
```
         mode          | granted 
-----------------------+---------
 ShareRowExclusiveLock | t
```

**Davranışsal kanıt — [M14](M14_kilitler_deadlock.md) matrisinin öngörüsü:** `SHARE ROW EXCLUSIVE`, `ACCESS SHARE` (SELECT) ile uyumlu ama `ROW EXCLUSIVE` (INSERT) ile uyumsuzdur. Öngörü: SELECT geçmeli, INSERT bloke olmalı.

```sql
-- A CREATE TRIGGER tutarken, B'den:
SET lock_timeout='2s'; SELECT count(*) FROM urun;                          -- ?
SET lock_timeout='2s'; INSERT INTO urun (ad,fiyat,stok,kategori_id) VALUES ('EngelTest',10,1,1);  -- ?
```
```
 count 
-------
     7                                    <- SELECT GECTI

ERROR:  canceling statement due to lock timeout     <- INSERT BLOKE OLDU
```

**Yorum:** İddia **ölçüldü ve doğrulandı**: `CREATE TRIGGER` = `SHARE ROW EXCLUSIVE`. Ve [M14](M14_kilitler_deadlock.md)'ün 64 hücrelik matrisi burada da bir **tahmin aracı** olarak çalıştı — SELECT (`AccessShare`) 7 satır okudu, INSERT (`RowExclusive`) lock timeout yedi, tam matrisin öngördüğü gibi.

**Bununla [M14](M14_kilitler_deadlock.md)'ün defteri tamamen kapandı:**

| Komut | Kilit | Ölçüldüğü yer |
|---|---|---|
| `REFRESH MATERIALIZED VIEW` | `ACCESS EXCLUSIVE` | [M15a](M15a_view_materialized_view.md) Örnek 13 |
| `REFRESH ... CONCURRENTLY` | `EXCLUSIVE` | [M15a](M15a_view_materialized_view.md) Örnek 13 |
| **`CREATE TRIGGER`** | **`SHARE ROW EXCLUSIVE`** | **[M15b](M15b_trigger_plpgsql.md) Örnek 12** |

**Üretim sonucu:** `CREATE TRIGGER` de [M14](M14_kilitler_deadlock.md)'ün DDL kuralına tabidir — canlı tabloda `SET lock_timeout` olmadan çalıştırılmaz, çünkü kuyruğa girer ve arkasındaki yazımları bloke eder.

---

#### Örnek 13: DB-İÇİ RETRY — [M13a](M13a_transaction_acid_izolasyon.md)/[M14](M14_kilitler_deadlock.md)'ün sözde kodu nakde çevriliyor

[M13a](M13a_transaction_acid_izolasyon.md) §10.1 ve [M14](M14_kilitler_deadlock.md) §10.1 serileştirme-hatası retry desenini **sözde kod/bash** olarak vermişti. Şimdi PL/pgSQL ile gerçek. **Önce naif (yanlış) sürüm:**

```sql
CREATE FUNCTION naif_retry(p_id int, p_tutar numeric) RETURNS text LANGUAGE plpgsql AS $$
DECLARE deneme int := 0;
BEGIN
  LOOP
    deneme := deneme + 1;
    BEGIN
      UPDATE hesap SET bakiye = bakiye + p_tutar WHERE id = p_id;
      RETURN 'basarili, deneme=' || deneme;
    EXCEPTION WHEN serialization_failure OR deadlock_detected THEN
      IF deneme >= 3 THEN RETURN 'PES ETTI, deneme=' || deneme; END IF;
      PERFORM pg_sleep(0.1 * deneme);
    END;
  END LOOP;
END $$;
```

İki oturum, `REPEATABLE READ`, aynı satır (A satırı kilitler, B `naif_retry` çağırır):
```
-- B oturumu:
 naif_retry     
--------------------
 PES ETTI, deneme=3
```

Hasar:
```sql
SELECT * FROM hesap ORDER BY id;
```
```
 id | bakiye 
----+--------
  1 |   1001      <- A'nin +1'i var, B'nin +100'u YOK
  2 |   1000
```

**Neden başarısız?** B'nin transaction'ı `REPEATABLE READ` başında bir **snapshot** aldı. Serileştirme hatası bu snapshot'ın artık geçersiz olduğunu söyler. Ama `naif_retry` fonksiyonun **içindeki** `EXCEPTION`, transaction'ı yeniden başlatamaz — bir fonksiyon çağrısı kendi çağıran transaction'ını commit/rollback edemez. Döngü **aynı bayat snapshot'la** tekrar denedi, aynı hatayı 3 kez aldı, pes etti. Ve B oturumu `COMMIT` bastı, "başardım" sandı — ama para hiç hareket etmedi. Bu, [M13a](M13a_transaction_acid_izolasyon.md)'nın "retry, transaction'ı **yeniden değerlendirmek** demektir" kuralının ölçülmüş kanıtıdır.

---

#### Örnek 14: DOĞRU retry — `PROCEDURE` + işlem kontrolü

Çözüm PG 11+'ın **prosedürüdür**: fonksiyonun aksine, `CALL` edilen bir prosedür kendi içinde `COMMIT`/`ROLLBACK` yapabilir — her deneme **yeni bir transaction, yeni bir snapshot**.

İlk denemem `cannot commit while a subtransaction is active` verdi — sebebini izole ettim:

```sql
-- COMMIT tek basina: CALISIR
-- COMMIT bir EXCEPTION blogunun ICINDE: HATA
```
```
ERROR:  cannot commit while a subtransaction is active
CONTEXT:  PL/pgSQL function ... at COMMIT
```

PL/pgSQL'de `BEGIN ... EXCEPTION ... END` bloğu bir **alt-transaction (savepoint)** açar; `COMMIT` onun içinde yasaktır. Doğru yapı `COMMIT`/`ROLLBACK`'i `EXCEPTION` bloğunun **dışına** almaktır:

```sql
CREATE PROCEDURE retry_v2(p_id int, p_tutar numeric, INOUT sonuc text DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE deneme int := 0; oldu boolean;
BEGIN
  LOOP
    deneme := deneme + 1;
    BEGIN                                             -- alt-islem YALNIZ burada
      UPDATE hesap SET bakiye = bakiye + p_tutar WHERE id = p_id;
      oldu := true;
    EXCEPTION WHEN serialization_failure OR deadlock_detected THEN
      oldu := false;
    END;                                              -- alt-islem KAPANDI
    IF oldu THEN
      COMMIT;                                         -- artik alt-islem DISINDA
      sonuc := 'basarili, deneme=' || deneme;  RETURN;
    END IF;
    ROLLBACK;                                         -- bayat snapshot'i AT
    IF deneme >= 5 THEN sonuc := 'PES ETTI, deneme=' || deneme; RETURN; END IF;
    PERFORM pg_sleep(0.05 * deneme + random()*0.05);  -- ustel + JITTER (M13a)
  END LOOP;
END $$;
```

Aynı çekişme, `REPEATABLE READ`'de **üç koşum**. B oturumu prosedürü şöyle çağırır — izolasyon seviyesi `BEGIN ISOLATION LEVEL ...` ile **verilemez**, çünkü prosedür açık bir işlem bloğunun içinde `COMMIT` edemez (`invalid transaction termination`). Seviye **oturum varsayılanı** olarak verilir; prosedürün `COMMIT`'ten sonra açtığı her yeni işlem de bu seviyeyi alır:
```sql
SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL REPEATABLE READ;
CALL retry_v2(1, 100);            -- işlem bloğu DIŞINDA
```
(PG 17.5'te doğrulandı: `COMMIT` sonrası prosedür içinde `current_setting('transaction_isolation')` = `repeatable read`.)
```
  kosum 1: basarili, deneme=2  | bakiye=1101 (beklenen 1101)
  kosum 2: basarili, deneme=2  | bakiye=1101 (beklenen 1101)
  kosum 3: basarili, deneme=2  | bakiye=1101 (beklenen 1101)
```

**Yorum:** Naif sürüm pes etti ve parayı kaybetti (1001); doğru sürüm 3/3 `deneme=2` ile başardı ve **her iki katkı da** kaldı (1101 = 1000 + A'nın 1'i + B'nin 100'ü). `ROLLBACK`'ten sonraki döngü turu **yeni bir snapshot** görüyor ve bu kez A commit ettiği için çakışma yok. Bu, [M13a](M13a_transaction_acid_izolasyon.md)/[M14](M14_kilitler_deadlock.md)'ün "retry uygulama tarafında olmalı" derslerinin **DB-içi karşılığıdır**: prosedür, uygulama sunucusu olmadan aynı işi yapabilir — ama fonksiyon **yapamaz**, çünkü işlem sınırını yönetemez.

> **Ortam notu:** `psql -c "CALL ..."` içinde prosedürü çağırırken, aynı `-c`'ye `BEGIN` koyarsan `invalid transaction termination` alırsın — `psql -c` çok ifadeyi tek işlem sarar ([M10a](M10a_btree_secim_stratejisi.md)/[M10b](M10b_ozel_index_tipleri.md) tuzağı). Prosedürü kendi `CALL`'unda, işlem bloğu **dışında** çağır; izolasyon seviyesini yukarıdaki gibi `SET SESSION CHARACTERISTICS` ile ver.

---

#### Örnek 15: `SECURITY DEFINER` + `search_path` — bir ayrıcalık yükseltme vektörü

`SECURITY DEFINER` fonksiyon, çağıranın değil **sahibinin** yetkisiyle çalışır ([M15a](M15a_view_materialized_view.md)'nın view yetki köprüsünün fonksiyon hali). Sahibi superuser'sa ve `search_path` sabitlenmemişse, bu bir açıktır.

Kurulum: sahip (superuser) bir yardımcı fonksiyon yazmış, tablo adını **şema ile nitelememiş**:
```sql
CREATE FUNCTION etiket_getir(p_id int) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE t text;
BEGIN
  SELECT etiket INTO t FROM hesap WHERE id = p_id;   -- NITELENMEMIS 'hesap'
  RETURN t;
END $$;
GRANT EXECUTE ON FUNCTION etiket_getir(int) TO m15b_saldirgan;   -- aslinda GEREKSIZ: bkz. Ornek 16b
```

**Dürüst çağrı:**
```sql
SET ROLE m15b_saldirgan; SET search_path=test_m15b;
SELECT test_m15b.etiket_getir(1);   -->  hesap-1
```

**Saldırı:** Saldırgan kendi şemasında sahte bir `hesap` kurar ve `search_path`'i öne alır:
```sql
SET ROLE m15b_saldirgan;
CREATE TABLE saldirgan_alani.hesap (id int, etiket text);
INSERT INTO saldirgan_alani.hesap VALUES (1, 'SAHTE-ENJEKTE-EDILMIS-DEGER');

SET search_path=saldirgan_alani,test_m15b;
SELECT test_m15b.etiket_getir(1) AS donen_deger;
```
```
         donen_deger         
-----------------------------
 SAHTE-ENJEKTE-EDILMIS-DEGER
```

**Yorum:** Aynı fonksiyon, aynı argüman — dürüst çağrıda `hesap-1`, saldırıda saldırganın enjekte ettiği değer. Fonksiyon `hesap`'ı **çağıranın `search_path`'iyle** çözdü ve superuser bağlamında saldırganın tablosunu okudu. Fonksiyon bir `UPDATE`/`DELETE` yapıyor olsaydı, saldırgan superuser'ı **kendi hedefine** yönlendirebilirdi. Bu, PostgreSQL'de `SECURITY DEFINER` ile ilgili bir numaralı gerçek dünya zafiyetidir.

> **İlginç ara sonuç:** Saldırgan sahte nesneyi bir **view** olarak kurduğunda saldırı **çöktü** (`permission denied for table gizli`) — çünkü view kendi sahibinin (saldırganın) yetkisiyle çözülür ve saldırganın gizli veriye erişimi yoktur. Saldırı ancak sahte bir **tablo** ile işe yaradı. Bu nüans, view ve tablonun güvenlik bağlamının farklı olduğunu gösterir.

---

#### Örnek 16: Savunma — `SET search_path` fonksiyona sabitlenir

```sql
RESET ROLE;  SET search_path = test_m15b, egitim, public;   -- Ornek 15'in saldirgan oturumundan CIK
CREATE FUNCTION etiket_getir_guvenli(p_id int) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = test_m15b, pg_temp AS $$      -- <-- SABITLENDI
DECLARE t text;
BEGIN
  SELECT etiket INTO t FROM hesap WHERE id = p_id;
  RETURN t;
END $$;
```

Aynı saldırı:
```sql
SET ROLE m15b_saldirgan; SET search_path=saldirgan_alani,test_m15b;
SELECT test_m15b.etiket_getir_guvenli(1) AS sonuc;
```
```
  sonuc  
---------
 hesap-1
```

Katalog farkı:
```sql
SELECT proname, prosecdef, proconfig FROM pg_proc WHERE proname LIKE 'etiket_getir%';
```
```
       proname        | prosecdef |             proconfig              
----------------------+-----------+------------------------------------
 etiket_getir         | t         | 
 etiket_getir_guvenli | t         | {"search_path=test_m15b, pg_temp"}
```

**Yorum (Örnek 16):** `SET search_path` cümlesi fonksiyon her çağrıldığında `search_path`'i kendi değerine **zorlar**, çağıranın ayarını yok sayar. Saldırganın tablosu artık aramaya bile girmiyor — `hesap-1` döndü. `pg_temp`'i **sona** koymak da bir güvenlik detayıdır (geçici tablo enjeksiyonunu engeller). `pg_proc.proconfig` bu sabitlemeyi denetlenebilir kılar.

#### Örnek 16b: İkinci kapı — `EXECUTE` varsayılan olarak `PUBLIC`'e açıktır

Örnek 15'teki `GRANT EXECUTE ... TO m15b_saldirgan` aslında **gereksizdi**. PostgreSQL yeni bir fonksiyonda `EXECUTE` yetkisini **`PUBLIC`'e** (tüm rollere) verir. Hiçbir yetki almamış bir rol:
```sql
SET ROLE m15b_yabanci;
SELECT test_m15b.etiket_getir_guvenli(1) AS grantsiz_cagri;
RESET ROLE;
```
```
 grantsiz_cagri
----------------
 hesap-1
```
`search_path` sabitlenmiş olsa bile `SECURITY DEFINER` fonksiyon, **sahibinin yetkisiyle** veriyi herkese okutuyor. Savunma — PostgreSQL belgesinin önerdiği desen:
```sql
REVOKE EXECUTE ON FUNCTION test_m15b.etiket_getir_guvenli(int) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION test_m15b.etiket_getir_guvenli(int) TO m15b_saldirgan;  -- yalniz gereken rol

SET ROLE m15b_yabanci;
SELECT test_m15b.etiket_getir_guvenli(1);
RESET ROLE;
```
```
ERROR:  permission denied for function etiket_getir_guvenli
```
Gelecekte bu şemada oluşturulacak fonksiyonlar için varsayılanı da kapat:
```sql
ALTER DEFAULT PRIVILEGES IN SCHEMA test_m15b REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
```
**Kural:** `SECURITY DEFINER` = iki kapı. (1) `SET search_path` — fonksiyon **ne** çalıştırıyor; (2) `REVOKE EXECUTE ... FROM PUBLIC` — fonksiyonu **kim** çalıştırabilir. Biri eksikse kapı açıktır. İdeal: ikisi de aynı işlemde (`BEGIN; CREATE FUNCTION ...; REVOKE ...; GRANT ...; COMMIT;`), böylece fonksiyon hiçbir an herkese açık kalmaz. (PG 17.5'te koşturuldu.)

> **Devir → [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md):** Bu, [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'nın RLS ve rol modeli bölümünün ön şartıdır. [M15b](M15b_trigger_plpgsql.md) tehlikeyi ve tek fonksiyon-savunmasını gösterdi; [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) bunu bütün bir yetkilendirme mimarisine (RLS + `SECURITY DEFINER` view + rol hiyerarşisi) oturtacak. **Kural: her `SECURITY DEFINER` rutini `SET search_path` ile yazılır — istisnasız.**

---

#### Örnek 17: Özyineleme tuzağı ve `pg_trigger_depth()` kalkanı

```sql
CREATE FUNCTION ozyinele() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO log_deneme (mesaj) VALUES ('trigger-yazdi');   -- AYNI tabloya
  RETURN NULL;
END $$;
CREATE TRIGGER tg_ozyinele AFTER INSERT ON log_deneme FOR EACH ROW EXECUTE FUNCTION ozyinele();

INSERT INTO log_deneme (mesaj) VALUES ('kullanici-yazdi');
```
```
ERROR:  stack depth limit exceeded
HINT:  Increase the configuration parameter "max_stack_depth" ...
```

**Kalkan** — `pg_trigger_depth()`:
```sql
CREATE OR REPLACE FUNCTION ozyinele() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NULL; END IF;   -- kendi tetiklemesini durdur
  INSERT INTO log_deneme (mesaj) VALUES ('trigger-yazdi, derinlik='||pg_trigger_depth());
  RETURN NULL;
END $$;

INSERT INTO log_deneme (mesaj) VALUES ('kullanici');
SELECT id, mesaj FROM log_deneme ORDER BY id;
```
```
 id  |           mesaj           
-----+---------------------------
 741 | kullanici
 742 | trigger-yazdi, derinlik=1
```

**Yorum:** İlk sürüm sonsuz özyinelemeye girdi; PG onu `stack depth limit` ile durdurdu — SQLite'ın korumasız sonsuz döngüsünün ([M07](M07_cte.md) dersi) aksine PG'nin bir güvenlik ağı var, ama o ağ bir **hata**, bir çözüm değil. `pg_trigger_depth()` doğru araçtır: derinlik 1'den büyükse (yani trigger kendi kendini tetiklemişse) sessizce çık. Sonuç: kullanıcının satırı + trigger'ın bir kez yazdığı satır, sonsuz döngü yok.

---

#### Örnek 18: `TRUNCATE` trigger'ı — `DELETE` trigger'ının görmediği kapı

```sql
CREATE FUNCTION trunc_engelle() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'log_deneme TRUNCATE edilemez (denetim tablosu)'; END $$;
CREATE TRIGGER tg_trunc BEFORE TRUNCATE ON log_deneme FOR EACH STATEMENT EXECUTE FUNCTION trunc_engelle();

TRUNCATE log_deneme;
```
```
ERROR:  log_deneme TRUNCATE edilemez (denetim tablosu)
```

```sql
DELETE FROM log_deneme;  SELECT count(*) FROM log_deneme;   -->  0  (DELETE gecti)
```

**Yorum:** Bir denetim tablosunu koruyorsun ve `DELETE`'i trigger'la logluyorsun. Ama `TRUNCATE` **`DELETE` trigger'ını hiç ateşlemez** — satır satır silmez, tabloyu blok olarak boşaltır ([M13b](M13b_mvcc_icten_disa.md)'nin `VACUUM FULL`'üne benzer bir düşük seviye işlem). Bu yüzden `TRUNCATE`'in kendi trigger'ı vardır ve yalnız `FOR EACH STATEMENT` olabilir (silinecek "her satır" kavramı yoktur). Denetim/koruma trigger'ı yazıyorsan `TRUNCATE`'i ayrıca ele almazsan koca bir kapı açık kalır.

---

#### Örnek 19: Motor farkı — SQLite [SQLite]

```sql
-- INSTEAD OF ile view'e yazma (M15a'da imkansizdi)
CREATE TRIGGER tg_detay INSTEAD OF INSERT ON v_detay BEGIN
  INSERT INTO urun (ad, fiyat) VALUES (NEW.ad, NEW.fiyat);
END;
INSERT INTO v_detay (ad,fiyat,kat) VALUES ('B-viewden', 200, 'Ekran');
SELECT id, ad, fiyat, guncelleme IS NOT NULL AS damgali FROM urun ORDER BY id;
```
```
1|A|100|1
2|B-viewden|200|1
```

`FOR EACH STATEMENT` yok:
```sql
CREATE TRIGGER tg_stmt AFTER INSERT ON urun FOR EACH STATEMENT BEGIN SELECT 1; END;
```
```
Parse error near line 1: near "STATEMENT": syntax error
```

`BEFORE`'da `NEW` değiştirilemez — sadece reddedilebilir:
```sql
CREATE TRIGGER tg_before BEFORE INSERT ON urun BEGIN
  SELECT CASE WHEN NEW.fiyat < 0 THEN RAISE(ABORT,'negatif fiyat') END;
END;
INSERT INTO urun (ad,fiyat) VALUES ('C', -5);
```
```
Error near line 5: negatif fiyat
```

**Yorum:** SQLite `INSTEAD OF`'u **destekliyor** (view'e yazmanın tek yolu) ama `FOR EACH STATEMENT` yok ve `BEFORE`'da `NEW`'e atama yapılamıyor — yalnız `RAISE(ABORT)` ile kapı tutulabilir. `recursive_triggers` PRAGMA'sı varsayılan **kapalı** (`0`). Bu, [M15a](M15a_view_materialized_view.md)'da başlayan "SQLite belirli konularda MySQL'i geçiyor" temasının devamı: `INSTEAD OF` SQLite'ta var, MySQL'de yok (Örnek 20).

---

#### Örnek 20: Motor farkı — MySQL [MySQL]

**Kritik ortam tuzağı:** `mysql -e "CREATE TRIGGER ..."` **çalışmaz** — gövdedeki `;` ifadeyi böler. `DELIMITER //` ile dosyadan beslemek zorunlu:

```sql
DELIMITER //
CREATE TRIGGER tg_damga BEFORE INSERT ON urun FOR EACH ROW
BEGIN
  SET NEW.guncelleme = NOW();                      -- BEFORE'da NEW degistirme (PG gibi)
  IF NEW.fiyat < 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'negatif fiyat';
  END IF;
END//
DELIMITER ;
```
```sql
INSERT INTO urun (ad,fiyat) VALUES ('B',-5);
```
```
ERROR 1644 (45000): negatif fiyat
```

`INSTEAD OF` ve `FOR EACH STATEMENT` **yok**:
```sql
CREATE TRIGGER tv INSTEAD OF INSERT ON v FOR EACH ROW SET @x=1;
```
```
ERROR 1064 (42000): ... syntax error ... near 'INSTEAD OF INSERT ON v FOR EACH ROW SET @x=1'
```

Çoklu trigger sırası **açıkça** `FOLLOWS`/`PRECEDES` ile:
```sql
CREATE TRIGGER t_ilk    BEFORE INSERT ON urun FOR EACH ROW BEGIN INSERT INTO iz VALUES ('ilk'); END//
CREATE TRIGGER t_ikinci BEFORE INSERT ON urun FOR EACH ROW FOLLOWS t_ilk BEGIN INSERT INTO iz VALUES ('ikinci-FOLLOWS'); END//
```
```
n	etiket
1	ilk
2	ikinci-FOLLOWS
```

**Yorum:** MySQL `BEFORE`'da `SET NEW.` ile PG gibi davranıyor, `SIGNAL` ile hata fırlatıyor, ama `INSTEAD OF` ve `FOR EACH STATEMENT`'ın **ikisi de yok**. Sıra `FOLLOWS`/`PRECEDES` ile açık — PG'nin alfabetik sırasından (Örnek 6) daha açık ama daha çok yazım gerektiren bir tasarım. Ve `DELIMITER` tuzağı: bu, [M14](M14_kilitler_deadlock.md)'ün `scripts/sq -cmd` tuzağı ve [M09](M09_veri_butunlugu.md)'un `ON DELETE SET DEFAULT` sessiz kabulüyle aynı aile — **motorun aracı, aracın sözdizimini dayatıyor**.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle

```sql
CREATE TABLE lab (id serial PRIMARY KEY, deger int, gunlukce text);
CREATE FUNCTION lab_f() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE NOTICE 'TG_OP=% TG_WHEN=% deger=%', TG_OP, TG_WHEN,
    CASE WHEN TG_OP='DELETE' THEN OLD.deger ELSE NEW.deger END;
  IF TG_WHEN='BEFORE' THEN RETURN COALESCE(NEW, OLD); END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER b BEFORE INSERT OR UPDATE OR DELETE ON lab FOR EACH ROW EXECUTE FUNCTION lab_f();
CREATE TRIGGER a AFTER  INSERT OR UPDATE OR DELETE ON lab FOR EACH ROW EXECUTE FUNCTION lab_f();

INSERT INTO lab (deger) VALUES (5);
UPDATE lab SET deger = 10;
DELETE FROM lab;
```

**Gözlemlenecek:** `RAISE NOTICE` çıktılarının sırası. Her işlem için `BEFORE` ve `AFTER` birer kez, `b` ve `a` ada göre sırayla. `TG_OP`'un nasıl değiştiği; `INSERT`'te `OLD`'un, `DELETE`'te `NEW`'in neden `NULL` olduğu.

**Soru:** `INSERT`'te `RAISE NOTICE` `TG_OP=INSERT` diyecek. `DELETE`'te neden `OLD.deger` okuyoruz, `NEW` değil?

---

#### SV2 — Modifiye Et & Hipotez Kur

Örnek 3'ü (`RETURN NULL`) ve Örnek 2'yi (`AFTER`'da `NEW`) birleştir:

```sql
-- A) BEFORE trigger NEW.fiyat'i 0 yapar
-- B) AYNI mantik AFTER trigger'da
```

**Hipotez kur:** `BEFORE`'da `NEW.fiyat := 0` tabloya yansır mı? `AFTER`'da? `BEFORE`'da `RETURN NULL` yaparsan `AFTER` trigger'ı **hiç çalışır mı**? (İpucu: iptal edilen bir satır için `AFTER` olayı var mıdır?)

**Sonra koştur, `RAISE NOTICE` ile her trigger'ın çalışıp çalışmadığını izle.** Tahminin tuttu mu?

---

#### SV3 — Sıfırdan Yaz

**Gereksinim:** `kategori.urun_sayisi` bir **denormalize sayaç**. Trigger ile şu üç olayda tutarlı kalmalı: (1) ürün eklenince, (2) ürün silinince, (3) ürün başka kategoriye taşınınca.

**Çözüm ve doğrulama:**
```sql
CREATE FUNCTION sayac_guncelle() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE kategori SET urun_sayisi = urun_sayisi + 1 WHERE id = NEW.kategori_id;
  ELSIF TG_OP = 'DELETE' THEN
    UPDATE kategori SET urun_sayisi = urun_sayisi - 1 WHERE id = OLD.kategori_id;
  ELSIF TG_OP = 'UPDATE' AND NEW.kategori_id IS DISTINCT FROM OLD.kategori_id THEN
    UPDATE kategori SET urun_sayisi = urun_sayisi - 1 WHERE id = OLD.kategori_id;
    UPDATE kategori SET urun_sayisi = urun_sayisi + 1 WHERE id = NEW.kategori_id;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER tg_sayac AFTER INSERT OR UPDATE OR DELETE ON urun FOR EACH ROW EXECUTE FUNCTION sayac_guncelle();
```

INSERT + DELETE + kategori taşıma sonrası:
```
      ad      | denorm | gercek | tutarli 
--------------+--------+--------+---------
 Cevre Birimi |      9 |      9 | t
 Ekran        |      3 |      3 | t
```

**Dikkat edilecek:** Üç `TG_OP` dalı, `IS DISTINCT FROM` (kategori değişmediyse boşuna güncelleme yapma — Örnek 5 dersi), ve `AFTER` seçimi (sayaç güncellemesi satır yazıldıktan **sonra** olmalı). Bu [M08](M08_normalizasyon.md)'in denormalizasyon trade-off'unun (JOIN ~172ms vs okuma ~37ms) **mekanizma** tarafıdır — [M08](M08_normalizasyon.md) "denormalize et" dedi, [M15b](M15b_trigger_plpgsql.md) "tutarlı tut" diyor. *([M17](M17_performans_tuning.md) bunu birleştirecek.)*

---

#### SV4 — Üretim Senaryosu **(ZORUNLU — bu tamamlanmadan [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'ya geçme)**

**Gereksinim:** `hesap` tablosuna yapılan **her** değişikliği (INSERT/UPDATE/DELETE) bir denetim (audit) tablosuna yaz. Denetim kaydı şunları içermeli: hangi işlem, hangi satır, **eski ve yeni değerlerin tamamı**, kim, ne zaman. Kural: denetim, değişikliği yapan koddan bağımsız olmalı (uygulama katmanına güvenilemez).

**Çözüm:**
```sql
CREATE TABLE denetim (
  id serial PRIMARY KEY, tablo text, islem text, satir_id int,
  eski jsonb, yeni jsonb, kim text DEFAULT current_user, ne_zaman timestamptz DEFAULT now()
);
CREATE FUNCTION denetim_yaz() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    INSERT INTO denetim (tablo, islem, satir_id, eski, yeni)
      VALUES (TG_TABLE_NAME, TG_OP, OLD.id, to_jsonb(OLD), NULL);
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO denetim (tablo, islem, satir_id, eski, yeni)
      VALUES (TG_TABLE_NAME, TG_OP, NEW.id, to_jsonb(OLD), to_jsonb(NEW));
    RETURN NEW;
  ELSE
    INSERT INTO denetim (tablo, islem, satir_id, eski, yeni)
      VALUES (TG_TABLE_NAME, TG_OP, NEW.id, NULL, to_jsonb(NEW));
    RETURN NEW;
  END IF;
END $$;
CREATE TRIGGER tg_denetim AFTER INSERT OR UPDATE OR DELETE ON hesap
  FOR EACH ROW EXECUTE FUNCTION denetim_yaz();
```

Doğrulama:
```
 islem  | satir_id | eski_bakiye | yeni_bakiye 
--------+----------+-------------+-------------
 UPDATE |        1 | 1101        | 851
 DELETE |        2 | 1000        | 
 INSERT |        3 |             | 500
```

**Savun:** `to_jsonb(OLD)`/`to_jsonb(NEW)` neden `jsonb`? (Şema değişse bile denetim tablosu kırılmaz — sütun eklenince otomatik yakalanır.) Neden `AFTER`? (Denetim, satır kesinleştikten sonra yazılmalı — `BEFORE`'da iptal edilebilecek bir satırı loglamak yanlış olur.) Bu trigger `SECURITY DEFINER` olmalı mı? (Evet — normal kullanıcının denetim tablosunu göremediği ama trigger'ın yazabildiği bir kurulum; ve o zaman `SET search_path` zorunlu — Örnek 16.)

**Ek soru:** `TRUNCATE hesap` bu denetim trigger'ını atlar mı? (Evet — Örnek 18. `TRUNCATE` için ayrı bir trigger gerekir.)

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

#### T1 — `AFTER`'da `NEW`'i değiştirmek
**Yanlış:** `AFTER` trigger'da `NEW.x := ...`. **Neden:** sessizce yok sayılır, satır zaten diskte (Örnek 2). **Doğrusu:** değer değiştirmek `BEFORE` işidir.

#### T2 — `BEFORE ... RETURN NULL` ile sessiz iptal
**Yanlış:** doğrulama başarısızlığında `RETURN NULL`. **Neden:** `INSERT 0 0` — hata yok, uygulama "kaydettim" sanır (Örnek 3, [M15a](M15a_view_materialized_view.md) kaybolan satırının kardeşi). **Doğrusu:** reddetmek için `RAISE EXCEPTION`; `RETURN NULL` yalnız bilinçli sessiz atlama için.

#### T3 — Trigger'ı constraint sanmak
**Yanlış:** çapraz-tablo kuralını yalnız bir tarafa trigger koyarak "garanti" etmek. **Neden:** trigger yalnız gördüğü olayı korur; öbür tablo değişince kural sessizce çiğnenir (Örnek 8: tavan düşünce 3 ihlal). **Doğrusu:** her iki tarafa da trigger, ya da mümkünse deklaratif constraint.

#### T4 — Fonksiyon içinde retry
**Yanlış:** `EXCEPTION WHEN serialization_failure` + döngü, bir **fonksiyonda**. **Neden:** fonksiyon transaction'ı yeniden başlatamaz, aynı bayat snapshot'la döner, pes eder, para kaybolur (Örnek 13). **Doğrusu:** `PROCEDURE` + `COMMIT`/`ROLLBACK` (Örnek 14), ya da retry'ı uygulama katmanına al ([M13a](M13a_transaction_acid_izolasyon.md)/[M14](M14_kilitler_deadlock.md)).

#### T5 — `SECURITY DEFINER` + niteliksiz nesne adı
**Yanlış:** `SECURITY DEFINER` fonksiyonda `search_path` sabitlemeden `FROM hesap`. **Neden:** ayrıcalık yükseltme — saldırgan sahte tablo enjekte eder (Örnek 15). **Doğrusu:** `SET search_path = <şema>, pg_temp` **her** `SECURITY DEFINER` rutininde (Örnek 16).

#### T6 — Özyinelemeli trigger
**Yanlış:** aynı tabloya yazan `AFTER INSERT` trigger'ı koşulsuz. **Neden:** sonsuz özyineleme → `stack depth limit exceeded` (Örnek 17). **Doğrusu:** `pg_trigger_depth() > 1` kalkanı, ya da `WHEN` koşuluyla kendi değişikliğini elemek.

#### T7 — `TRUNCATE`'i unutmak
**Yanlış:** denetim/koruma yalnız `DELETE` trigger'ıyla. **Neden:** `TRUNCATE` `DELETE` trigger'ını hiç ateşlemez (Örnek 18). **Doğrusu:** `BEFORE TRUNCATE ... FOR EACH STATEMENT` ayrıca.

#### T8 — Trigger'a görünmez ağır iş yüklemek
**Yanlış:** yüksek frekanslı tabloda her yazım ifadesinde `REFRESH MATERIALIZED VIEW` (Örnek 9 — `FOR EACH STATEMENT` olsa bile). **Neden:** ifade başına tam REFRESH, ~10× yavaşlama (Örnek 11); `FOR EACH ROW` olsaydı satır başına olurdu, daha da kötü. **Doğrusu:** toplu ifade, ya da tazelemeyi zamanlanmış işe taşı; trigger'ın maliyeti `EXPLAIN`'in `Trigger for ...` satırında ölçülür ([M09](M09_veri_butunlugu.md)).

---

### 8. GÜVENLİK GÖZÜYLE

#### 8.1 Trigger bir güvenlik aracıdır — zorunlu ve atlanamaz

Trigger'ın güvenlik değeri **kaçınılmazlığından** gelir. Bir kural uygulama katmanındayken her yazım yolu onu ayrı ayrı uygulamak zorundadır; trigger'dayken kural **verinin kapısındadır** ve hangi rol/servis/araç yazarsa yazsın geçerlidir. Örnek 8'in tavan kuralı, SV4'ün denetim günlüğü — ikisi de bu ilkeye dayanır.

Denetim (audit) trigger'ı özellikle güçlüdür: silinen/değiştirilen veriyi `to_jsonb(OLD)` ile **değişiklikten önce** yakalar. Bu, [M13b](M13b_mvcc_icten_disa.md)'nin "DELETE bir imha değil işaretlemedir" dersini tamamlar — denetim trigger'ı, VACUUM veriyi geri almadan önce onun bir kopyasını güvenli bir yere yazar.

#### 8.2 Trigger bir SİLAH da olabilir — `SECURITY DEFINER` zafiyeti

Örnek 15-16'nın konusu, PostgreSQL'de en sık istismar edilen ayrıcalık yükseltme vektörüdür. Saldırı zinciri:
1. Bir `SECURITY DEFINER` fonksiyon superuser'a ait ve `search_path` sabitlenmemiş.
2. Saldırganın o fonksiyonu `EXECUTE` yetkisi ve kendi şemasında `CREATE` yetkisi var.
3. Saldırgan fonksiyonun niteliksiz kullandığı bir nesnenin (tablo/fonksiyon/operatör) sahtesini kurar, `search_path`'i öne alır.
4. Fonksiyon superuser bağlamında saldırganın kodunu/verisini işler.

**Savunma katmanları:**
- `SET search_path = <şema>, pg_temp` — **birincil savunma** (Örnek 16), her `SECURITY DEFINER` rutininde istisnasız.
- `REVOKE EXECUTE ... FROM PUBLIC` + yalnız gereken role `GRANT` (Örnek 16b) — fonksiyon varsayılan olarak **herkese** açıktır.
- Tüm nesne adlarını şema ile nitele (`test_m15b.hesap`).
- `SECURITY DEFINER`'ı gerçekten gerektiğinde kullan; çoğu trigger `SECURITY INVOKER` (varsayılan) ile yeterlidir.

**Denetim sorgusu — sabitlenmemiş tanımcılar:**
```sql
SELECT n.nspname, p.proname
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE p.prosecdef                                    -- SECURITY DEFINER
  AND NOT EXISTS (                                   -- ve search_path SABİTLENMEMİŞ
        SELECT 1 FROM unnest(coalesce(p.proconfig, '{}')) AS c
        WHERE c LIKE 'search_path=%')
  AND n.nspname NOT IN ('pg_catalog', 'information_schema');
```
> **Dikkat — bu sorgunun naif hâli ters çalışır.** `NOT (p.proconfig @> ARRAY['search_path='])` yazmak cazip gelir ama yanlıştır: `proconfig` öğeleri `search_path=egitim, pg_temp` gibi tam metindir, `@>` hiçbir zaman eşleşmez. Daha kötüsü, hiç ayarı olmayan (yani **savunmasız**) fonksiyonda `proconfig` NULL'dır; `NOT NULL` → NULL olur ve fonksiyon listeden **elenir**. Sonuç: sorgu tam da aranan fonksiyonları gizler. `coalesce(..., '{}')` + `unnest` + `LIKE` bu iki tuzağı birden kapatır.
>
> [M09](M09_veri_butunlugu.md)/[M15a](M15a_view_materialized_view.md) dersi: bu sorguyu bilinen-pozitifle doğrula:
> ```sql
> CREATE FUNCTION test_m15b.acik()  RETURNS int SECURITY DEFINER LANGUAGE sql AS 'SELECT 1';
> CREATE FUNCTION test_m15b.sabit() RETURNS int SECURITY DEFINER LANGUAGE sql
>   SET search_path = test_m15b, pg_temp AS 'SELECT 1';
> -- Denetim sorgusu: acik listede OLMALI, sabit OLMAMALI.
> DROP FUNCTION test_m15b.acik(), test_m15b.sabit();
> ```

#### 8.3 Etik sınır

Tüm saldırı örnekleri izole `test_m15b` şemasında, özel olarak oluşturulmuş `m15b_saldirgan` rolüyle çalıştırıldı; rol ve şema modül sonunda düşürüldü. Saldırı her zaman **savunma deseniyle paralel** verildi (Örnek 15 → 16). Gerçek hedef sistem yok.

---

### 9. PERFORMANS BOYUTU

#### 9.1 Trigger'ın maliyeti planda değil, ayrı satırda

[M09](M09_veri_butunlugu.md)'un dersi burada da geçerli: trigger'ın maliyeti `EXPLAIN ANALYZE` ağacının içinde **görünmez**, `Trigger for ...` satırında görünür. Bir yazım yavaşladıysa ve plan ağacı temizse, trigger'lara bak.

#### 9.2 Ölçülmüş maliyet — ifade başına, satır başına değil

Örnek 11'in özeti:

| Kurulum (aynı 100 satır) | Süre bandı |
|---|---|
| 1 ifade, trigger 1× tazeler | 0.04–0.05 s |
| 100 ifade, trigger 100× tazeler | 0.43–0.46 s |
| 100 ifade, trigger YOK | 0.03–0.05 s |

**Ders:** Ağır bir `FOR EACH STATEMENT` trigger'ı (matview tazeleme gibi) **ifade sıklığına** duyarlıdır, satır sayısına değil. Aynı veriyi tek toplu ifadeyle yazmak, trigger'ı 100 kez yerine 1 kez tetikler. Yüksek frekanslı tekil yazımlarda bu desen sistemi dize getirir.

#### 9.3 `WHEN` ve `FOR EACH STATEMENT` ile maliyet kısma

- `WHEN` koşulu, fonksiyon **çağrısını** eler (Örnek 5: 4 → 0). Sıcak yolda çalışan `FOR EACH ROW` trigger'ında ölçülebilir.
- `FOR EACH STATEMENT`, satır başına maliyeti tamamen kaldırır — toplu işlemde `ROW` yerine `STATEMENT` seçmek milyon satırlık `UPDATE`'te milyon çağrıyı bir çağrıya indirir (Örnek 4).
- Toplu yükleme: `ALTER TABLE ... DISABLE TRIGGER` ile geçici sustur, yükle, bütünlüğü tek seferde doğrula (Örnek 11 notu).

#### 9.4 Kilit maliyeti

`CREATE TRIGGER` = `SHARE ROW EXCLUSIVE` (Örnek 12). Canlı tabloda trigger eklemek/değiştirmek yazımları bloke eder — [M14](M14_kilitler_deadlock.md) kuralı: `SET lock_timeout` + düşük trafik penceresi.

---

### 10. GERÇEK DÜNYA DESENLERİ

#### 10.1 Denetim/audit sistemi (SV4'ün genişletilmişi)

Tek bir jenerik `denetim_yaz()` fonksiyonu, `TG_TABLE_NAME` ve `to_jsonb(OLD/NEW)` sayesinde **her tabloya** takılabilir. Bir tabloyu denetime almak tek satır:
```sql
CREATE TRIGGER tg_denetim AFTER INSERT OR UPDATE OR DELETE ON <tablo>
  FOR EACH ROW EXECUTE FUNCTION denetim_yaz();
```
Bu, uyumluluk (KVKK/GDPR/SOX) gereksinimlerinin standart çözümüdür: kim, neyi, ne zaman, hangi eski değerden hangi yeni değere değiştirdi — hepsi uygulama koduna dokunmadan.

#### 10.2 Denormalize veriyi tutarlı tutma (SV3 → [M17](M17_performans_tuning.md) köprüsü)

[M08](M08_normalizasyon.md) denormalizasyonun ne zaman kârlı olduğunu ölçtü (JOIN vs okuma). Ama denormalize veri **bayatlar** — `kategori.urun_sayisi` gerçek sayımdan sapabilir. Trigger bu sapmayı kapatır: her ürün değişikliğinde sayacı senkron tutar (SV3). Bu, [M15a](M15a_view_materialized_view.md)'nın matview'inin (tam yeniden hesap) daha ucuz bir alternatifidir — tek bir sayaç için tam `REFRESH` israftır; artımlı trigger güncellemesi doğru araçtır. *([M17](M17_performans_tuning.md) bu ikisini — matview vs trigger-sayaç — tuning kararı olarak karşılaştıracak.)*

#### 10.3 View'e yazma katmanı (INSTEAD OF)

`INSTEAD OF` trigger, karmaşık bir view'i tam bir **yazma API'sine** dönüştürür (Örnek 7). Uygulama basit bir view'e `INSERT` eder; trigger arkada birden çok tabloya dağıtır, kod tablosunu (kategori adı → id) çözer, iş kuralını uygular. Bu, [M15a](M15a_view_materialized_view.md)'nın "view = anti-corruption layer" desenini yazma yönünde tamamlar: okuma view ile, yazma `INSTEAD OF` ile soyutlanır.

---

### 11. MİNİ PROJE

**Görev:** `egitim` benzeri bir sipariş sistemi için trigger tabanlı bir **stok + denetim + tutarlılık** katmanı kur (izole `test_m15b`).

**Gereksinimler:**
1. **Stok düşürme:** `siparis_kalem` eklenince ilgili `urun.stok` otomatik azalsın; stok yetersizse `RAISE EXCEPTION` ile işlemi durdur (Örnek 8 + 10 birleşimi).
2. **Denetim:** `urun.fiyat` her değişince eski ve yeni fiyatı bir `fiyat_gecmisi` tablosuna yaz (`WHEN` ile yalnız fiyat gerçekten değişince — Örnek 5).
3. **Denormalize toplam:** `siparis.toplam` kalemlerden trigger ile hesaplansın ve tutarlı kalsın (SV3 deseni).
4. **Yazma API'si:** Sipariş + kalemleri tek `INSERT`'le kabul eden bir view + `INSTEAD OF` trigger (Örnek 7).
5. **Güvenlik:** Denetim trigger'ı `SECURITY DEFINER` + `SET search_path` (Örnek 16).

**Teslim edilecek:**
- Çalışan DDL + her trigger için tetikleme kanıtı (pozitif + negatif).
- Stok yetersizliğinde tüm siparişin geri alındığının kanıtı (atomiklik, Örnek 10).
- `WHEN` koşulunun fiyat değişmeyen `UPDATE`'te trigger'ı atladığının ölçümü.
- `EXPLAIN ANALYZE`'da `Trigger for ...` satırının okunması ve maliyet yorumu.
- Bir paragraf: **Hangi kural constraint ([M09](M09_veri_butunlugu.md)), hangisi trigger, hangisi uygulama olmalıydı ve neden?**

**Değerlendirme ölçütü:** Herhangi bir `SECURITY DEFINER` rutini `SET search_path` içermiyorsa proje güvenlik açığı taşır — düzelt ve `pg_proc.proconfig` ile doğrula.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M15b](../cevaplar/M15b_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Bu trigger "çalışıyor" ama `guncelleme` sütununu hiç doldurmuyor. Neden? Düzelt.
```sql
CREATE TRIGGER t AFTER INSERT ON urun FOR EACH ROW EXECUTE FUNCTION damga();
-- damga(): NEW.guncelleme := now(); RETURN NEW;
```
*(Beklenen: `AFTER` → `BEFORE`. Örnek 2.)*

**S2.** Bu `INSERT` `INSERT 0 0` döndürüyor, hata yok. Uygulama kaydı bulamıyor. Sebebi bul.
```sql
-- BEFORE INSERT trigger'da bir kosul altinda RETURN NULL var
```
*(Beklenen: `BEFORE ... RETURN NULL` sessiz iptal. Örnek 3. Doğrulama: `RETURN NULL` yolunu bul, gerekiyorsa `RAISE`'e çevir.)*

**S3.** Bir `SECURITY DEFINER` fonksiyon üretim veritabanında var. Onu güvenli hale getirmek için tek satır ekle ve **neden** işe yaradığını Örnek 15'in saldırısıyla açıkla.

**S4.** İki oturum. Birinde `CREATE TRIGGER` uzun sürecek bir tabloda; diğerinde `SELECT` ve `INSERT`. Hangisi bloke olur, hangisi geçer? [M14](M14_kilitler_deadlock.md)'ün kilit çatışma matrisinin hangi hücresi bunu öngörüyordu?

**S5.** `TRUNCATE hesap` çalıştırıldığında SV4'ün denetim tablosuna hiçbir kayıt düşmüyor, oysa `DELETE FROM hesap` düşüyordu. Neden ve nasıl kapatırsın?

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| `BEFORE`/`AFTER`/`INSTEAD OF` doğru seçiyorum | ☐ Evet ☐ Hayır | Örnek 1,2,7 |
| `RETURN NULL`'ın sessiz iptalini teşhis ediyorum | ☐ Evet ☐ Hayır | Örnek 3 |
| `FOR EACH ROW` vs `STATEMENT` sayarak açıklıyorum | ☐ Evet ☐ Hayır | Örnek 4 |
| `WHEN` ile çağrıyı atlıyorum | ☐ Evet ☐ Hayır | Örnek 5 |
| `INSTEAD OF` ile join view'e yazıyorum | ☐ Evet ☐ Hayır | Örnek 7 |
| Trigger'ın constraint olmadığını biliyorum | ☐ Evet ☐ Hayır | Örnek 8 |
| `CREATE TRIGGER` kilidini biliyorum | ☐ Evet ☐ Hayır | Örnek 12 |
| DB-içi retry'ı PROCEDURE ile kuruyorum | ☐ Evet ☐ Hayır | Örnek 13,14 |
| `SECURITY DEFINER`'ı `search_path` ile sağlamlaştırıyorum | ☐ Evet ☐ Hayır | Örnek 15,16 |
| Özyineleme kalkanı kuruyorum | ☐ Evet ☐ Hayır | Örnek 17 |
| Üç motorun trigger farklarını sayıyorum | ☐ Evet ☐ Hayır | §4.5, Örnek 19,20 |

---

### 14. ÖZET KART

```
M15b — TRIGGER + PL/pgSQL
─────────────────────────────────────────────────────
Temel Kavram     : Trigger, verinin degisimini bir OLAYA cevirir ve senin
                   kodunu ZORUNLU calistirir. BEFORE/AFTER = NE ZAMAN,
                   ROW/STATEMENT = KAC KEZ.

Anahtar Sözdizimi:
  CREATE FUNCTION f() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN ...; RETURN NEW; END $$;                 -- PG: ayri fonksiyon
  CREATE TRIGGER t BEFORE INSERT ON tbl
    FOR EACH ROW WHEN (kosul) EXECUTE FUNCTION f();
  CREATE TRIGGER t INSTEAD OF INSERT ON view ...   -- yazilamaz view'i yaz
  ... SECURITY DEFINER SET search_path = sema, pg_temp   -- ZORUNLU savunma

Olculmus Sonuclar:
  BEFORE NEW degisir / AFTER degismez (sessizce yok sayilir)
  BEFORE RETURN NULL -> INSERT 0 0 (hata YOK, satir YOK)
  ROW vs STATEMENT   : 3 satir -> 3x vs 1x; 0 satir -> 0x vs 1x
  WHEN kosulu        : 4 cagri -> 0 cagri
  trigger sirasi     : ADA gore (olusturmaya gore DEGIL)
  CREATE TRIGGER     : SHARE ROW EXCLUSIVE (SELECT gecer, INSERT bloke)
  maliyet            : ifade basina (1 ifade 0.05s vs 100 ifade 0.44s)
  naif retry PES ETTI (para kayboldu) / PROCEDURE retry 3/3 basardi
  SECURITY DEFINER   : search_path'siz -> sahte tablo enjekte edildi
                       search_path'li  -> saldiri coktu

Altın Kural      : Deger degistir -> BEFORE. Reddet -> RAISE (RETURN NULL degil).
                   Retry -> PROCEDURE (fonksiyon DEGIL).
                   SECURITY DEFINER -> DAIMA SET search_path.

Tuzak            : "INSERT 0 0" alan ama satiri bulamayan uygulama
                   -> BEFORE ... RETURN NULL. (M15a kaybolan satirinin kardesi.)
─────────────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA

- PostgreSQL — `CREATE TRIGGER`: https://www.postgresql.org/docs/17/sql-createtrigger.html
- PostgreSQL — Trigger Behavior / Overview: https://www.postgresql.org/docs/17/trigger-definition.html
- PostgreSQL — PL/pgSQL Trigger Functions: https://www.postgresql.org/docs/17/plpgsql-trigger.html
- PostgreSQL — Control Structures (`EXCEPTION`, `LOOP`): https://www.postgresql.org/docs/17/plpgsql-control-structures.html
- PostgreSQL — Transaction Management in Procedures: https://www.postgresql.org/docs/17/plpgsql-transactions.html *(Örnek 14'ün `COMMIT`/`ROLLBACK`'i)*
- PostgreSQL — Writing SECURITY DEFINER Functions Safely: https://www.postgresql.org/docs/17/sql-createfunction.html#SQL-CREATEFUNCTION-SECURITY *(Örnek 15-16)*
- SQLite — `CREATE TRIGGER`: https://sqlite.org/lang_createtrigger.html *(`INSTEAD OF`, `RAISE`)*
- MySQL — `CREATE TRIGGER`: https://dev.mysql.com/doc/refman/8.4/en/create-trigger.html
- MySQL — `SIGNAL` Statement: https://dev.mysql.com/doc/refman/8.4/en/signal.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

[M15b](M15b_trigger_plpgsql.md) prosedürel yarıyı bitirdi ve **M15 ikilisi tamamen kapandı**: bildirimsel araçlar (view, matview) mantığı *isimlendirdi/sakladı*; prosedürel araçlar (trigger, PL/pgSQL) mantığı verinin *içine taşıdı*. Ayrıca **[M14](M14_kilitler_deadlock.md)'ün defteri tamamen kapandı** — `CREATE TRIGGER = SHARE ROW EXCLUSIVE` ölçüldü, iki DDL kilidi de artık okunabilir.

Ama bir kapı açık bıraktık ve bilinçli olarak [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'ya devrettik: **`SECURITY DEFINER` + `search_path`** (Örnek 15-16). [M15b](M15b_trigger_plpgsql.md) tehlikeyi gösterdi ve tek fonksiyon-savunmasını kurdu; ama gerçek bir sistem tek fonksiyonla değil, bir **yetkilendirme mimarisiyle** korunur.

**[M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md) (Güvenlik — SQL Injection + Yetkilendirme + RLS)** şu üç ipin ucunu birleştirir:
1. [M15b](M15b_trigger_plpgsql.md)'nin `SECURITY DEFINER` zafiyeti → güvenli rol modeli ve ayrıcalık ayrımı.
2. [M15a](M15a_view_materialized_view.md)'nın view yetki köprüsü + `security_invoker` → **Row Level Security** ile satır bazında erişim.
3. [M13b](M13b_mvcc_icten_disa.md)'nin `pageinspect`'in RLS'i atlaması + matview'in RLS almaması → hangi katmanın neyi koruyabildiğinin haritası.

Ve [M15b](M15b_trigger_plpgsql.md)'nin trigger'ları [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'da yeniden görünecek: RLS politikaları bir trigger'la nasıl atlatılır (ve nasıl korunur), denetim trigger'ı bir güvenlik olay günlüğüne nasıl dönüşür.

Devir tablosu (§4, [M04b](M04b_planner_secimi.md) dersi) [M15b](M15b_trigger_plpgsql.md)'nin [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md)'ya bıraktığı tek borcu net tutuyor: **`SECURITY DEFINER` fonksiyon üzerinde `search_path` sabitleme + RLS ile birleşimi = [M16a](M16a_sql_injection.md)/[M16b](M16b_yetkilendirme_rls.md).**

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M15a — View + Materialized View](M15a_view_materialized_view.md)

### ➡️ Sıradaki Modüller
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [M16a — Güvenlik I — SQL Injection](M16a_sql_injection.md)
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- [TRIGGER](../kavramlar/Trigger.md)
- `BEFORE`
- `AFTER`
- `INSTEAD OF`
- `FOR EACH ROW`
- `FOR EACH STATEMENT`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
