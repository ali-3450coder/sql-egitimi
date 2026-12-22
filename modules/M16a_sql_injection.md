---
id: M16a
title: "Güvenlik I — SQL Injection"
subtitle: "Veri/Kod Kanal Karışımı, 5 Vektör, Savunma"
phase: "Faz-3 Uzmanlık"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - sql-injection
  - güvenlik
  - parametreli-sorgu
  - blind-injection
  - second-order
  - kanal-ayrımı
prereqs: ["[[M15b_trigger_plpgsql|M15b]]"]
next: ["[[M16b_yetkilendirme_rls|M16b]]"]
kavramlar: ["SQL injection", "parametreli-sorgu", "PREPARE", "EXECUTE USING", "tautology", "UNION-injection", "blind-injection", "zaman-tabanlı-blind"]
ozet: "5 vektör canlı: tautology / UNION / hata-tabanlı / boolean-blind / zaman-tabanlı. EXPLAIN bile bilgi sızdırır."
type: modül
---

# MODÜL [M16a](M16a_sql_injection.md): Güvenlik I — SQL Injection: Veri/Kod Kanal Karışımı ve Savunması
## Faz: Uzmanlık | Motor: PG/SQLite/MySQL | Süre: ~4 saat

---

### META
- **Bağımlılık:** [M15b](M15b_trigger_plpgsql.md) (Trigger + PL/pgSQL — `EXECUTE`, `format()`, dinamik SQL zemini)
- **Sonraki:** [M16b](M16b_yetkilendirme_rls.md) (Yetkilendirme + Row-Level Security)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m16a.sql` (tekrar çalıştırılabilir; başlığındaki notları oku).
- **Anahtar kavramlar:** veri/kod kanal karışımı, parametreli sorgu (`PREPARE`/`EXECUTE`/`USING`), tautology, UNION-tabanlı sızdırma, hata-tabanlı sızdırma, boolean-blind, zaman-tabanlı blind, second-order injection, yığılmış sorgu (stacked query), parametrelenemeyen yerler (tanımlayıcı/`ORDER BY`), beyaz liste, `format()` `%I`/`%L`/`%s`, `quote_literal`/`quote_nullable`, `LIKE` joker kaçışı, yan kanallar (hata mesajı, `EXPLAIN`, zamanlama), ORM yanılsaması, uygulama kodunda yer tutucular (psycopg 3 `%s` + `sql.Identifier`, `sqlite3` `?`/`:ad`)

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)
Bu modülü tamamlayan öğrenci:
- **Hatırlar:** SQL injection'ın kök nedeni verinin ve kodun aynı metin kanalında taşınmasıdır; parametreli sorgu bu iki kanalı ayırır.
- **Anlar:** Parametreli sorguda `$1`'in neden asla sözdizimine dönüşemediğini — parametrenin bir **değer yuvası** olduğunu, sorgunun bir kez ayrıştırıldığını.
- **Uygular:** Tautology, UNION, hata-tabanlı, boolean/zaman-tabanlı ve second-order vektörlerini izole test şemasında üretir; her birine parametreli sorgu / `format %L` / `USING` / beyaz liste savunmasını **paralel** yazar.
- **Analiz eder:** Parametrelenemeyen yerleri (tanımlayıcı, `ORDER BY`, `IN` listesi) tespit eder; neden `$1` çözüm olmadığını, beyaz listenin neden tek doğru savunma olduğunu gösterir.
- **Değerlendirir:** Bir kod parçasında injection yüzeyini bulur; "sayısal alan tırnaksız güvenli" ve "ORM kullanıyorum güvendeyim" mitlerini gerçek çıktıyla çürütür.
- **Yeni durumda üretir:** DB-içi dinamik SQL'i (`EXECUTE format(...%I/%L)`) güvenli yazar; yan kanalları (hata mesajı, `EXPLAIN`, zamanlama) kapatan katmanlı bir savunma tasarlar.

---

### 2. NEDEN BU MODÜL VAR?
2023'te bir e-ticaret sitesinin arama kutusuna biri `' UNION SELECT eposta, parola_hash FROM kullanicilar --` yazdı. Site aramayı `"SELECT ad, fiyat FROM urunler WHERE ad = '" + girdi + "'"` diye kuruyordu. Tek satır kod — string birleştirme — ve saldırgan bütün kullanıcı tablosunu ürün listesi gibi ekrana döktü. Parolalar hashli miydi? Evet. Ama e-posta + hash, offline kırma için yeterliydi ve API anahtarları düz metindi.

Bu, yazılım tarihinin en eski ve hâlâ en yaygın açığıdır (OWASP Top 10'da onlarca yıldır ilk sıralarda). Sebebi teknik değil kavramsaldır: geliştirici SQL'i bir **metin** olarak düşünür ve kullanıcı girdisini o metne yapıştırır. Oysa girdi **veri**dir, sorgu **kod**dur; ikisi aynı kanalda birleşince veri koda terfi eder. Bu modül o kanalı nasıl ayıracağını — ve ayırmanın neden çalıştığını — mekanik olarak gösterir. [M00](M00_ilk_adim.md) §sonunda atılan tohum (elle sorgu vs uygulamanın sorgu üretmesi) burada hasat ediliyor.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

Bir SQL sorgusunun hayatı iki aşamalıdır:

```
   METİN  ──[PARSE]──▶  SÖZDİZİM AĞACI (plan)  ──[EXECUTE]──▶  SONUÇ
           ▲
           └── injection TAM BURADA olur: girdi metne karışırsa
               PARSE onu sözdizimi (kod) olarak okur
```

**İmperatif tuzağı:** Programcı `sorgu = "... WHERE ad = '" + girdi + "'"` yazdığında zihninde `girdi` bir *değer*dir. Ama `PARSE` aşaması bu ayrımı bilmez — önüne gelen **tek bir metni** görür ve baştan sona sözdizimi kurallarıyla okur. Girdinin içindeki `'` karakteri, geliştiricinin "değer" sandığı yeri erkenden kapatır ve arkasından gelen her şey **kod** olur. Veri, koda terfi etti.

**Parametreli sorgunun çözdüğü şey:** Sorgu metni ile değerler **iki ayrı kanaldan** gönderilir.

```
  Kanal 1 (KOD):  SELECT ad FROM urunler WHERE ad = $1   ──[PARSE bir kez]──▶ plan sabit
  Kanal 2 (VERİ): $1 = "' OR '1'='1"                     ──▶ plana DEĞER olarak yerleşir
```

`PARSE` yalnız 1. kanalı okur; `$1` orada bir **yuva**dır, ağaçtaki yeri sabittir. 2. kanaldaki değer ne olursa olsun ağacın **şeklini değiştiremez** — çünkü ağaç zaten kurulmuştur. Değer içinde `'`, `;`, `UNION`, `--` olması hiçbir şey ifade etmez; hepsi o tek yuvaya sığan bir bayt dizisidir.

**Anahtar sezgi:** Injection bir *string temizleme* (sanitization) sorunu değildir; bir **kanal ayrımı** sorunudur. Kaçış karakterleriyle temizlemeye çalışmak, iki kanalı tek kanalda tutup elle güvenli kılmaya çalışmaktır — daima bir kaçış kaçırılır. Parametreli sorgu kanalı yapısal olarak ayırır: veri hiçbir zaman parse edilmez.

---

### 4. TEKNİK DERİNLİK

#### 4.1 Standart SQL
Standart, hazırlanmış ifadeleri (`PREPARE name AS ...`, `EXECUTE name(...)`) tanımlar. Parametre yer tutucusu **değer** bağlamlarında geçerlidir (WHERE karşılaştırması, INSERT değeri, LIMIT). Tanımlayıcı bağlamları (tablo/sütun adı, anahtar kelime, `ORDER BY` yönü) parametrelenemez — bunlar sözdizimidir, değer değil.

#### 4.2 PostgreSQL Davranışı [PostgreSQL]
- `$1, $2, ...` konumsal yer tutucular. `PREPARE ad (tip) AS ...` / `EXECUTE ad(deger)`.
- DB-içi dinamik SQL: `EXECUTE '... $1' USING deger` (en güvenli) veya `EXECUTE format('... %L', deger)`.
- `format()`: `%I` = tanımlayıcı (çift tırnak + kaçış), `%L` = literal (tek tırnak + kaçış + NULL→`NULL`), `%s` = ham (kaçış YOK — tehlikeli).
- `quote_ident()`, `quote_literal()`, `quote_nullable()` düşük seviye yardımcılar.
- **Yığılmış sorgu:** `libpq`'nun *basit sorgu* protokolü (ör. `PQexec`, `psql -c`) bir metinde çok ifadeyi tek işlemde koşturur. *Genişletilmiş* protokol (parametreli yol) tek ifadeyle sınırlıdır — bu, parametreli sorgunun ikinci bir savunma katmanıdır.

#### 4.3 SQLite Davranışı [SQLite]
- Yer tutucular: `?`, `?N`, `:ad`, `@ad`, `$ad`. Uygulama katmanında `bind` ile bağlanır.
- **`sqlite3_exec()` çok ifade koşturur** (yığılmış sorgu mümkün); **`sqlite3_prepare_v2()` tek ifadeyle sınırlıdır** — sürücüler parametreli yolda prepare kullandığından stacked query kapanır.
- Yetki/rol sistemi **yoktur** (§8'e bkz.); savunma tamamen uygulama + dosya izinleri katmanındadır.

#### 4.4 MySQL Davranışı [MySQL]
- Yer tutucu: `?` (sunucu tarafı prepared) veya sürücüde `%s` (istemci tarafı — sürücüye bağlı).
- SQL içi: `PREPARE s FROM '... ?'; EXECUTE s USING @p;`.
- Hata fırlatma / tanımlayıcı tırnağı: ters tırnak (`` `ad` ``).
- **Yığılmış sorgu sürücü bayrağına bağlıdır:** `CLIENT_MULTI_STATEMENTS` çoğu sürücüde **varsayılan kapalıdır**. `mysql` CLI ise `;` üzerinden ifadeleri **yerelde bölüp** teker teker gönderir — bu yüzden CLI'nin çok-ifade davranışı, uygulama sürücüsünün protokol davranışını **yansıtmaz** (§5 Örnek 9'da ölçüldü).

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK EXPLAIN PLANLARI

> Tüm örnekler izole `test_security` şemasında koştu ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)). Kurulum: `psql -d sql_egitim -f seed/tezgah/m16a.sql`, sonra `SET search_path = test_security, public;`. Tablodaki anahtar ve hash değerleri **sahtedir** (`DUMMY`). Hedef tablolar: `kullanicilar(id, eposta, parola_hash, rol, bakiye)`, `gizli_anahtarlar(servis, anahtar)`, `urunler(id, ad, fiyat)`. Her saldırının **hemen yanında** savunması verilir.

#### Örnek 1 — Tautology: dürüst girdi vs `' OR '1'='1`

Uygulama `SELECT id, eposta, rol FROM kullanicilar WHERE eposta = '<girdi>'` kuruyor.

```sql
-- DÜRÜST: girdi = ali@ornek.com
SELECT id, eposta, rol FROM kullanicilar WHERE eposta = 'ali@ornek.com';
-- SALDIRI: girdi = ' OR '1'='1   -> kurulan metin: WHERE eposta = '' OR '1'='1'
SELECT id, eposta, rol FROM kullanicilar WHERE eposta = '' OR '1'='1';
```

**Çıktı:**
```
 id |    eposta     | rol
----+---------------+-----
  1 | ali@ornek.com | uye
(1 row)

 id |     eposta      |  rol
----+-----------------+-------
  1 | ali@ornek.com   | uye
  2 | veli@ornek.com  | uye
  3 | admin@ornek.com | admin
(3 rows)
```

**Plan Yorumu:** Dürüst girdi 1 satır; enjekte edilen `OR '1'='1'` WHERE'i her satırda doğru kıldı ve tabloyu döktü. Girdinin içindeki `'` "değer" yerini erken kapattı, arkası **kod** oldu. Bir giriş formunda bu tautology parola kontrolünü atlatır (login bypass).

#### Örnek 2 — Aynı yük, parametreli sorguda ETKİSİZ (kök çözüm)

```sql
PREPARE giris2 (text) AS
  SELECT id, eposta, rol FROM kullanicilar WHERE eposta = $1;
SELECT $$' OR '1'='1$$ AS "parametreye_giden_tam_metin";
EXPLAIN EXECUTE giris2($$' OR '1'='1$$);
EXECUTE giris2($$' OR '1'='1$$);
```

**Çıktı + EXPLAIN:**
```
 parametreye_giden_tam_metin
-----------------------------
 ' OR '1'='1
(1 row)

                          QUERY PLAN
--------------------------------------------------------------
 Seq Scan on kullanicilar  (cost=0.00..17.00 rows=3 width=68)
   Filter: (eposta = ''' OR ''1''=''1'::text)
(2 rows)

 id | eposta | rol
----+--------+-----
(0 rows)
```

**Plan Yorumu:** İşte kök kanıt. `Filter: (eposta = ''' OR ''1''=''1'::text)` — bütün yük **tek bir tırnaklı literal** olarak `eposta`'ya karşılaştırılıyor. Yük değere dönüştü, sözdizimi olmadı. Motor `' OR '1'='1` metnine *birebir eşit* bir eposta arıyor; öyle satır yok → 0 satır. Parametreli yolda WHERE hep tek eşitliktir, girdi ne olursa olsun plan ağacı değişmez.

#### Örnek 3 — UNION-tabanlı sızdırma: gizli tablonun ele geçirilmesi

Uygulama `SELECT ad, fiyat FROM urunler WHERE ad = '<girdi>'` kuruyor. Saldırgan uygulamanın sorgusunu **değiştiremez**, yalnız girdiyi seçer. İlk deneme: `' UNION SELECT servis, anahtar FROM gizli_anahtarlar --`

```sql
SELECT ad, fiyat FROM urunler WHERE ad=''
UNION SELECT servis, anahtar FROM gizli_anahtarlar; --';
```
```
ERROR:  UNION types numeric and text cannot be matched
```
İkinci sütun `fiyat` sayısal, `anahtar` metin — tipler uyuşmuyor. Saldırgan yükü **sorgunun şekline uydurur**: metni metin sütununa toplar, sayısal sütuna `NULL` koyar. Girdi: `' UNION SELECT servis || ': ' || anahtar, NULL FROM gizli_anahtarlar --`

```sql
SELECT ad, fiyat FROM urunler WHERE ad=''
UNION SELECT servis || ': ' || anahtar, NULL FROM gizli_anahtarlar; --';
```

**Çıktı:**
```
              ad               | fiyat
-------------------------------+-------
 mail_api: mail_test_DUMMY_key |
 odeme_ag: sk_test_DUMMY_odeme |
(2 rows)
```

**Plan Yorumu:** Saldırgan ürün sorgusuna kendi `SELECT`'ini `UNION` ile ekledi ve `gizli_anahtarlar`'daki düz metin API anahtarlarını ürün listesi kılığında dışarı çıkardı. UNION saldırısının ön koşulu: sütun **sayısı** ve **tipleri** uyuşmalı — saldırgan bunu keşifle (Örnek 4) ve ilk denemedeki gibi **hata mesajlarından** öğrenir; `NULL` her tipe uyduğu için en sık kullanılan dolgu odur. (Tip hatasının kendisi de bir bilgi sızıntısıdır: sütun tipini söyledi — Örnek 5'in konusu.) Savunma yine parametreli sorgudur; `ad = $1` olduğunda `UNION` bir literal içi metindir.

#### Örnek 4 — Keşif: `information_schema` ile şema haritası

```sql
SELECT ad, fiyat FROM urunler WHERE ad=''
UNION SELECT table_name::text, 0 FROM information_schema.tables
WHERE table_schema='test_security'; --';
```

**Çıktı:**
```
        ad        | fiyat
------------------+-------
 gizli_anahtarlar |     0
 kullanicilar     |     0
 urunler          |     0
(3 rows)
```

**Plan Yorumu:** `information_schema` her SQL motorunda standarttır ve genelde herkese açıktır. Saldırgan hedef tabloyu/sütunları buradan öğrenir, sonra UNION saldırısını buna göre şekillendirir. Ders: gizlilik güvenlik değildir (security by obscurity) — asıl savunma erişim kontrolü (M16b) ve girdi kanalının kapatılmasıdır, tablo adını saklamak değil.

#### Örnek 5 — Hata-tabanlı sızdırma: veri hata mesajında çıkar

```sql
SELECT ad, fiyat FROM urunler
WHERE ad = '' OR (SELECT anahtar FROM gizli_anahtarlar WHERE servis='odeme_ag')::int = 1; --'
```

**Çıktı:**
```
ERROR:  invalid input syntax for type integer: "sk_test_DUMMY_odeme"
```

**Plan Yorumu:** Saldırgan gizli değeri `::int`'e çevirmeye zorladı; dönüşüm başarısız oldu ve **hata mesajı gizli değeri taşıdı**. Hiç satır dönmese bile veri sızdı. Bu, ayrıntılı hata mesajlarını son kullanıcıya göstermenin neden tehlikeli olduğunu gösterir (M11 §7 borcu: `EXPLAIN`/plan sızıntısı da aynı sınıf). Savunma katmanı: parametreli sorgu **+** üretimde jenerik hata mesajı (ayrıntı yalnız sunucu loglarına).

#### Örnek 6 — Boolean-blind: çıktı yok, yalnız davranış farkı

Uygulama satır **döndürüyor/döndürmüyor** farkını (sayfa var/yok, 200/404) sızıntı kanalı yapar. Saldırgan admin `parola_hash`'inin ilk harfini tahmin eder:

```sql
SELECT count(*) AS "tahmin_9_dogru_mu" FROM kullanicilar
WHERE eposta='admin@ornek.com' AND substr(parola_hash,1,1)='9';
SELECT count(*) AS "tahmin_a" FROM kullanicilar
WHERE eposta='admin@ornek.com' AND substr(parola_hash,1,1)='a';
```

**Çıktı:**
```
 tahmin_9_dogru_mu
-------------------
                 1
(1 row)

 tahmin_a
----------
        0
(1 row)
```

**Plan Yorumu:** Doğru tahmin `1`, yanlış `0`. Saldırgan hiç veri görmeden, yalnız evet/hayır sinyaliyle hash'i karakter karakter kurtarır (ortalama ~8 istek/karakter, ikili arama ile ~4). Bu vektör en sinsisidir çünkü uygulama "veri döndürmüyorum, güvendeyim" sanır — oysa **davranış** bir kanaldır. Savunma: parametreli sorgu **+** tek tip yanıt (var/yok ayrımını gizle) + oran limiti (M06a §8 borcu tamamlandı).

#### Örnek 7 — Zaman-tabanlı blind: sinyal SÜREdedir (3'er koşum)

Çıktı da hata da yoksa, saldırgan koşul doğruyken sunucuyu **beklet**ir:

```sql
SELECT 1 FROM kullanicilar WHERE eposta='admin@ornek.com'
AND CASE WHEN substr(parola_hash,1,1)='9' THEN pg_sleep(1) ELSE pg_sleep(0) END IS NOT NULL;
```

**Çıktı (üçer koşum, duvar saati):**
```
--- KOŞUL DOĞRU (harf=9): ---   --- KOŞUL YANLIŞ (harf=a): ---
1.02 s                          0.01 s
1.02 s                          0.01 s
1.02 s                          0.02 s
```

**Plan Yorumu:** Koşul doğru → **1.02 s** (üç koşum, dar bant); yanlış → **0.01–0.02 s**. Bantlar ayrık (M12 süre kuralı: tek koşumla süre iddiası yazma). Saldırgan yanıt süresini ölçerek evet/hayır sinyalini alır — WAF çıktı sızıntısını engellese bile süre engellenemez. Savunma: parametreli sorgu (yükün `pg_sleep`'i asla koda dönüşemez) + `statement_timeout` (aşırı süreli sorguyu kes) + anomali izleme.

#### Örnek 8 — Second-order injection: yük depolanır, sonra patlar

```sql
-- 1. ADIM: kayıt ekranı PARAMETRELI INSERT kullanıyor -> yük zararsızca DEPOLANIR
INSERT INTO kullanicilar (eposta, parola_hash, rol)
VALUES ($$kotu' UNION SELECT servis, anahtar, 'x' FROM gizli_anahtarlar --$$, 'h', 'uye');
SELECT id, eposta FROM kullanicilar WHERE id=4;
-- 2. ADIM: BAŞKA bir ekran (profil raporu) depolanan epostayı BİRLEŞTİRMEYLE gömer -> patlar
SELECT eposta, rol, parola_hash FROM kullanicilar
WHERE eposta = 'kotu' UNION SELECT servis, anahtar, 'x' FROM gizli_anahtarlar; --';
```

**Çıktı:**
```
INSERT 0 1
 id |                              eposta
----+------------------------------------------------------------------
  4 | kotu' UNION SELECT servis, anahtar, 'x' FROM gizli_anahtarlar --
(1 row)

  eposta  |         rol         | parola_hash
----------+---------------------+-------------
 mail_api | mail_test_DUMMY_key | x
 odeme_ag | sk_test_DUMMY_odeme | x
(2 rows)
```

**Plan Yorumu:** Yük parametreli INSERT ile güvenle saklandı (id=4'te birebir duruyor) — ama **başka** bir ekran birleştirmeyle kullanınca patladı. Kritik ders: **tek** sorguyu parametrelemek yetmez. Veri bir kez "temiz" sayılıp sonra güvenilir muamelesi görürse, sonraki her birleştirme yeni bir injection noktasıdır. Savunma: girdiyi değil, **her sorguyu** parametrele — her katmanda, her seferinde.

#### Örnek 9 — Yığılmış sorgu (stacked query): motor farkı

```bash
# PostgreSQL: psql -c çoklu ifadeyi TEK işlemde koşar (stacked query MÜMKÜN)
psql -d sql_egitim -c "SET search_path=test_security; SELECT count(*) AS urun FROM urunler;
         UPDATE urunler SET fiyat=0 WHERE ad='Mouse'; SELECT ad,fiyat FROM urunler WHERE ad='Mouse';"
```

**Çıktı (PG):**
```
 urun
------
    3
UPDATE 1
  ad   | fiyat
-------+-------
 Mouse |  0.00
```

**MySQL (`mysql` CLI, iki ifade):**
```
+---+        +---+
| a |        | b |
+---+        +---+
| 1 |        | 2 |
+---+        +---+
```

**Plan Yorumu:** PG'de `psql -c` (basit sorgu protokolü) `;`-ayrık ifadeleri tek işlemde koşturur — bir injection noktası `; DROP TABLE ...` ekleyebilir. Ama **parametreli** yol (genişletilmiş protokol) tek ifadeyle sınırlıdır; parametreli sorgu bu vektörü de kapatır. MySQL'de `mysql` CLI `;` üzerinden ifadeleri **yerelde** böler (ilk testte `head -5` ikinci tabloyu kırpmıştı — bir görüntü artefaktı, M10b dersi); asıl mesele sürücüdeki `CLIENT_MULTI_STATEMENTS` bayrağıdır ve çoğu sürücüde **varsayılan kapalıdır**. Yani "stacked query kapalı" güvencesi CLI'ye değil, uygulama sürücüsünün protokol ayarına bakılarak verilir.

#### Örnek 10 — Parametrelenemeyen yer: `ORDER BY` sütunu `$1` OLAMAZ

```sql
PREPARE ord (text) AS SELECT ad FROM urunler ORDER BY $1;
EXECUTE ord('fiyat');
-- Karşılaştırma: gerçek sütuna göre sıralama
SELECT ad, fiyat FROM urunler ORDER BY fiyat;
```

**Çıktı:**
```
   ad          |    ad    |  fiyat
---------       +---------+---------
 Klavye        |  Mouse   |    0.00
 Monitor       |  Klavye  |  450.00
 Mouse         |  Monitor | 3200.00
(EXECUTE ord)     (ORDER BY fiyat)
```

**Plan Yorumu:** `$1='fiyat'` **fiyata göre sıralamadı** — parametre sabit bir metin (`'fiyat'`) oldu, sütun adı olmadı. Gerçek `ORDER BY fiyat` Mouse(220→0)→Klavye(450)→Monitor(3200) verirdi; `EXECUTE` alfabetik-benzeri (sabit anahtar → belirsiz) sıra verdi. Kanıt: tanımlayıcı bir **değer** değildir, `$1` onu çözemez. Bu yüzden `ORDER BY`/tablo/sütun adında parametreli sorgu **yoktur** — savunma beyaz listedir (Örnek 15).

#### Örnek 11 — `format()` yer tutucuları: `%I` / `%L` / `%s`

```sql
SELECT format('%I', 'tablo adi');       -- tanımlayıcı
SELECT format('%L', $$o'brien$$);       -- literal
SELECT format('%s', $$' OR 1=1$$);      -- ham (TEHLİKELİ)
SELECT quote_literal($$o'brien$$), quote_nullable(NULL);
```

**Çıktı:**
```
   format    |    format    |  format  | quote_literal | quote_nullable
-------------+--------------+----------+---------------+----------------
 "tablo adi" |  'o''brien'  | ' OR 1=1 |  'o''brien'   | NULL
```

**Plan Yorumu:** `%I` → çift tırnaklı tanımlayıcı; `%L` → tek tırnaklı literal (`'` ikilendi); `%s` → **ham, kaçış yok** (injection kapısı). `quote_nullable(NULL)` boş string değil `NULL` üretir — `%L`'nin NULL güvenliği budur. DB-içi dinamik SQL yazarken kural: değer için `%L` (veya daha iyisi `USING`), tanımlayıcı için `%I`; `%s`'i asla kullanıcı girdisiyle kullanma.

#### Örnek 12 — Canlı PL/pgSQL: açık `%s` vs güvenli `%L`

```sql
CREATE FUNCTION ara_acik(p_ad text) RETURNS SETOF urunler AS $$
BEGIN RETURN QUERY EXECUTE format('SELECT * FROM urunler WHERE ad = ''%s''', p_ad); END;
$$ LANGUAGE plpgsql;

CREATE FUNCTION ara_guvenli(p_ad text) RETURNS SETOF urunler AS $$
BEGIN RETURN QUERY EXECUTE format('SELECT * FROM urunler WHERE ad = %L', p_ad); END;
$$ LANGUAGE plpgsql;

SELECT count(*) AS "acik_kac_satir" FROM ara_acik($$' OR '1'='1$$);
SELECT count(*) AS "guvenli_kac_satir" FROM ara_guvenli($$' OR '1'='1$$);
```

**Çıktı:**
```
 acik_kac_satir       guvenli_kac_satir
----------------      -------------------
              3                        0
```

**Plan Yorumu:** `%s` fonksiyonu 3 satır (tüm tablo — yük koda döndü); `%L` fonksiyonu 0 satır (yük literal içi kaldı). M15b'de PL/pgSQL dilini öğrendik ama dinamik SQL güvenliğini M16a'ya bırakmıştık — bu örnek o borcu kapatıyor. `SECURITY DEFINER` fonksiyonlarda bu fark ayrıcalık yükseltmeye dönüşür (M16b'de).

#### Örnek 13 — En iyi yol: `EXECUTE ... USING` (değer asla metne girmez)

```sql
CREATE FUNCTION ara_using(p_ad text) RETURNS SETOF urunler AS $$
BEGIN RETURN QUERY EXECUTE 'SELECT * FROM urunler WHERE ad = $1' USING p_ad; END;
$$ LANGUAGE plpgsql;
SELECT count(*) AS "using_ile_saldiri" FROM ara_using($$' OR '1'='1$$);
```

**Çıktı:**
```
 using_ile_saldiri
-------------------
                 0
```

**Plan Yorumu:** `USING` değeri sorgu metnine katmaz; PL/pgSQL onu `$1` parametresine **bağlı değer** olarak verir (istemci sürücülerinin genişletilmiş protokolde yaptığının sunucu-içi karşılığı; ağ protokolü burada devrede değildir) — değer metne hiç girmez, `format %L`'den de güvenlidir (kaçış mantığına güvenmez, kanal ayrımı yapısaldır). Kural: DB-içi dinamik SQL'de **değerler için `USING`, tanımlayıcılar için `%I`+beyaz liste**.

#### Örnek 14 — `LIKE` joker kaçışı

```sql
INSERT INTO urunler(ad,fiyat) VALUES ('50% indirim kupon', 5), ('A_B kodu', 1);
SELECT ad FROM urunler WHERE ad LIKE '%';                          -- joker: her şey
SELECT ad FROM urunler WHERE ad LIKE '%' || '\%' || '%' ESCAPE '\'; -- gerçekten '%' geçen
```

**Çıktı:**
```
 (LIKE '%')              (ESCAPE '\' ile)
-------------------      -------------------
 Klavye                  50% indirim kupon
 Monitor                 (1 row)
 Mouse
 50% indirim kupon
 A_B kodu
(5 rows)
```

**Plan Yorumu:** Parametreli sorgu bile `LIKE` için yetmez: `%` ve `_` **veri içinde** joker olarak kalır. Kullanıcı tam olarak `%` arıyorsa, kaçışsız `LIKE` her şeyi getirir (5 satır). Değeri `ESCAPE` ile kaçırınca yalnız gerçekten `%` içeren satır döner (1). M10b `pg_trgm` LIKE performansını verdi; buradaki tamamlayıcı ders: kullanıcı girdisini `LIKE`'a koymadan önce `%`/`_`/kaçış karakterini escape et.

#### Örnek 15 — Beyaz liste: parametrelenemeyen yerin tek doğru savunması

```sql
CREATE FUNCTION rapor(p_sirala text) RETURNS SETOF urunler AS $$
DECLARE v_sutun text;
BEGIN
  v_sutun := CASE p_sirala
               WHEN 'fiyat' THEN 'fiyat'
               WHEN 'ad'    THEN 'ad'
               ELSE 'id'                    -- geçersiz girdi -> güvenli varsayılan
             END;
  RETURN QUERY EXECUTE format('SELECT * FROM urunler ORDER BY %I', v_sutun);
END; $$ LANGUAGE plpgsql;
SELECT id FROM rapor('fiyat; DROP TABLE urunler --') LIMIT 3;
```

**Çıktı:**
```
 id
----
  1
  2
  3
```

**Plan Yorumu:** Kötücül `ORDER BY` girdisi `CASE`'te hiçbir dala uymadı, güvenli varsayılana (`id`) düştü — sonuç `id`'ye göre sıralı 3 satır, tablo düşmedi. Beyaz listenin özü (M05 §11'in devamı): kullanıcı girdisi bir **anahtar seçer**, SQL metnine dönüşmez. `%I` ikinci savunma katmanı; ama tek başına `%I` bile *geçerli ama yetkisiz* bir sütuna izin verebilir — bu yüzden `CASE` beyaz listesi zorunludur.

#### Örnek 16 — Mit: "sayısal alan tırnaksız, injection olmaz"

```sql
-- Uygulama: SELECT * FROM urunler WHERE id = <girdi>   (tırnak YOK)
SELECT id, ad FROM urunler WHERE id = 0 OR 1=1;                     -- girdi = 0 OR 1=1
SELECT id, ad FROM urunler WHERE id = 999
UNION SELECT NULL, servis || ': ' || anahtar FROM gizli_anahtarlar; -- girdi = 999 UNION SELECT NULL, ...
```

**Çıktı:**
```
 id |        ad             id |              ad
----+------------------    ----+-------------------------------
  1 | Klavye                    | mail_api: mail_test_DUMMY_key
  3 | Monitor                   | odeme_ag: sk_test_DUMMY_odeme
  2 | Mouse               (2 rows)
  4 | 50% indirim kupon
  5 | A_B kodu
(5 rows)
```

**Plan Yorumu:** Sayısal bağlamda tırnak hiç gerekmez — `0 OR 1=1` tüm tabloyu, `999 UNION SELECT...` gizli anahtarları döktü. "Yalnız stringleri kaçırıyorum" yanlış bir güven verir; injection tırnakla ilgili değil, **kanal karışımı**yla ilgilidir. Tek doğru savunma yine parametreli sorgu: `WHERE id = $1`.

#### Örnek 17 — Uygulama kodunda: Python + psycopg 3

SQL konsolundaki her örneğin gerçek karşılığı uygulama kodundadır. Aynı `test_security` tezgâhına Python'dan bağlanan açık ve güvenli iki fonksiyon:

```python
import psycopg
from psycopg import sql

BAGLANTI = "host=127.0.0.1 port=5432 dbname=sql_egitim user=egitim_app"   # parola: PGPASSWORD / .pgpass

def acik_ara(conn, eposta):
    # ❌ AÇIK: girdi sorgu metnine yapıştırılıyor (f-string, %, + — hepsi aynı hata)
    with conn.cursor() as cur:
        cur.execute(f"SELECT id, eposta, rol FROM test_security.kullanicilar WHERE eposta = '{eposta}'")
        return cur.fetchall()

def guvenli_ara(conn, eposta):
    # ✅ GÜVENLİ: %s bir yer tutucudur, Python string biçimlendirmesi DEĞİL; tırnak yazılmaz
    with conn.cursor() as cur:
        cur.execute("SELECT id, eposta, rol FROM test_security.kullanicilar WHERE eposta = %s", (eposta,))
        return cur.fetchall()

with psycopg.connect(BAGLANTI, autocommit=True) as conn:
    print("1 normal  :", guvenli_ara(conn, "ali@ornek.com"))
    print("2 acik    :", acik_ara(conn, "' OR '1'='1"))
    print("3 guvenli :", guvenli_ara(conn, "' OR '1'='1"))
    print("4 union   :", acik_ara(conn, "x' UNION SELECT 0, servis, anahtar FROM test_security.gizli_anahtarlar --"))
    acik_ara(conn, "x'; UPDATE test_security.kullanicilar SET rol = 'admin' WHERE eposta = 'ali@ornek.com'; --")
    print("5 yigilmis:", guvenli_ara(conn, "ali@ornek.com"))
    with conn.cursor() as cur:   # tezgâhı geri al
        cur.execute("UPDATE test_security.kullanicilar SET rol = 'uye' WHERE eposta = 'ali@ornek.com'")
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT 1 WHERE %s = 'a'; SELECT 2", ("a",))
    except psycopg.errors.SyntaxError as e:
        print("6 param+coklu:", type(e).__name__, e)

    def sirala(conn, sutun, yon):
        if sutun not in {"ad", "fiyat"} or yon not in {"ASC", "DESC"}:     # izin listesi
            raise ValueError("gecersiz siralama")
        q = sql.SQL("SELECT ad, fiyat FROM test_security.urunler ORDER BY {} {}").format(
                sql.Identifier(sutun), sql.SQL(yon))
        print("   sorgu:", q.as_string(conn))
        with conn.cursor() as cur:
            cur.execute(q)
            return cur.fetchall()
    print("7 sirala  :", sirala(conn, "fiyat", "DESC"))
    try:
        sirala(conn, "fiyat; DROP TABLE x", "DESC")
    except ValueError as e:
        print("8 izinsiz :", e)
    print("9 Identifier kacisi:", sql.Identifier('fiyat"; DROP TABLE x; --').as_string(conn))
    with conn.cursor() as cur:
        cur.execute("SELECT id, ad FROM test_security.urunler WHERE id = ANY(%s) ORDER BY id", ([1, 3],))
        print("10 ANY liste:", cur.fetchall())
        cur.execute("SELECT %s::text AS deger", ("O'Reilly",))
        print("11 tirnak  :", cur.fetchall())
```

**Çıktı (psycopg 3.3.9, Python 3.11):**
```
1 normal  : [(1, 'ali@ornek.com', 'uye')]
2 acik    : [(1, 'ali@ornek.com', 'uye'), (2, 'veli@ornek.com', 'uye'), (3, 'admin@ornek.com', 'admin')]
3 guvenli : []
4 union   : [(0, 'odeme_ag', 'sk_test_DUMMY_odeme'), (0, 'mail_api', 'mail_test_DUMMY_key')]
5 yigilmis: [(1, 'ali@ornek.com', 'admin')]
6 param+coklu: SyntaxError cannot insert multiple commands into a prepared statement
   sorgu: SELECT ad, fiyat FROM test_security.urunler ORDER BY "fiyat" DESC
7 sirala  : [('Monitor', Decimal('4500.00')), ('Klavye', Decimal('450.00')), ('Mouse', Decimal('300.00'))]
8 izinsiz : gecersiz siralama
9 Identifier kacisi: "fiyat""; DROP TABLE x; --"
10 ANY liste: [(1, 'Klavye'), (3, 'Monitor')]
11 tirnak  : [("O'Reilly",)]
```

> **Doğrulama:** Bu çıktı gerçek `psycopg` 3.3.9 sürücüsüyle, PGlite 0.3 (PostgreSQL 17.5) üzerinde çalışan bir PostgreSQL protokol sunucusuna (`@electric-sql/pglite-socket`) bağlanılarak alındı; sürücü, kendi sunucuna bağlandığında aynı protokolü kullanır.

**Yorum:**
- **Satır 2–4:** Konsoldaki Örnek 1 ve 3'ün birebir aynısı, bu kez uygulama kodundan. `f"...'{eposta}'"` ile `"..." % eposta` ve `"..." + eposta` arasında fark yoktur.
- **Satır 5 — yığılmış ifade:** psycopg 3 **parametresiz** `execute`'ı basit sorgu protokolüyle gönderir; `;` ile ayrılmış ikinci ifade (`UPDATE ... rol = 'admin'`) **çalıştı** — saldırgan kendi rolünü yükseltti. Örnek 9'daki "basit protokol çoklu ifadeye izin verir" bulgusunun uygulamadaki karşılığı budur.
- **Satır 6:** Parametre verilince sürücü genişletilmiş protokolü kullanır; sunucu tek bir ifadeden fazlasını reddeder. Parametreli sorgu bu vektörü de kapatır.
- **Satır 7–9:** Tanımlayıcı (sütun adı) parametre olamaz (Örnek 10). `sql.Identifier` çift tırnakla kaçışlar — `"fiyat""; DROP TABLE x; --"` tek bir (var olmayan) sütun adıdır, SQL değildir. Yine de **izin listesi** asıl savunmadır (Örnek 15): `Identifier` var olan ama gösterilmemesi gereken bir sütuna (`parola_hash`) sıralamayı engellemez.
- **Satır 10:** `IN` listesi için tek parametreyle dizi: `= ANY(%s)` + Python listesi.
- **Satır 11:** Tırnaklı değerler için hiçbir kaçış kodu gerekmez; sürücü değeri ayrı gönderir.

#### Örnek 18 — Python + `sqlite3` (standart kütüphane)

```python
import sqlite3

conn = sqlite3.connect(":memory:")
conn.executescript("""
CREATE TABLE kullanicilar (id INTEGER PRIMARY KEY, eposta TEXT NOT NULL, rol TEXT NOT NULL);
INSERT INTO kullanicilar (eposta, rol) VALUES ('ali@ornek.com','uye'), ('veli@ornek.com','uye'), ('admin@ornek.com','admin');
CREATE TABLE gizli_anahtarlar (servis TEXT PRIMARY KEY, anahtar TEXT NOT NULL);
INSERT INTO gizli_anahtarlar VALUES ('odeme_ag','sk_test_DUMMY_odeme');
""")

def acik_ara(eposta):
    return conn.execute(f"SELECT id, eposta, rol FROM kullanicilar WHERE eposta = '{eposta}'").fetchall()   # ❌

def guvenli_ara(eposta):
    return conn.execute("SELECT id, eposta, rol FROM kullanicilar WHERE eposta = ?", (eposta,)).fetchall()  # ✅

print("1 acik    :", acik_ara("' OR '1'='1"))
print("2 guvenli :", guvenli_ara("' OR '1'='1"))
print("3 union   :", acik_ara("x' UNION SELECT 0, servis, anahtar FROM gizli_anahtarlar --"))
try:
    acik_ara("x'; UPDATE kullanicilar SET rol = 'admin' WHERE id = 1; --")
except Exception as e:
    print("4 yigilmis:", type(e).__name__, e)
print("5 rol     :", guvenli_ara("ali@ornek.com"))
print("6 adli    :", conn.execute("SELECT id FROM kullanicilar WHERE eposta = :e AND rol = :r",
                                  {"e": "veli@ornek.com", "r": "uye"}).fetchall())
ids = [1, 3]
yer = ", ".join("?" for _ in ids)          # yalnız "?" karakterleri üretiliyor, değer DEĞİL
print("7 IN liste:", conn.execute(f"SELECT id, eposta FROM kullanicilar WHERE id IN ({yer}) ORDER BY id", ids).fetchall())
```

**Çıktı (Python 3.11.9, SQLite 3.45.1):**
```
1 acik    : [(1, 'ali@ornek.com', 'uye'), (2, 'veli@ornek.com', 'uye'), (3, 'admin@ornek.com', 'admin')]
2 guvenli : []
3 union   : [(0, 'odeme_ag', 'sk_test_DUMMY_odeme')]
4 yigilmis: ProgrammingError You can only execute one statement at a time.
5 rol     : [(1, 'ali@ornek.com', 'uye')]
6 adli    : [(2,)]
7 IN liste: [(1, 'ali@ornek.com'), (3, 'admin@ornek.com')]
```

**Yorum:** Tautology ve UNION sızıntısı SQLite'ta da aynen çalışır. Yığılmış ifade ise `sqlite3.execute()` tek ifadeyle sınırlı olduğu için **reddedildi** — ama bu sürücünün bir özelliğidir, savunma değildir: aynı kod `executescript()` ile yazılsaydı ikinci ifade çalışırdı; ve tek ifade içinde kalan saldırılar (1, 3) zaten başarılıdır. Yer tutucular: `?` (sıralı) ya da `:ad` (adlı). Değişken uzunluklu `IN` listesinde metne birleştirilen şey yalnız `?` karakterleridir; değerler yine parametre olarak gider.

---

### 6. LABORATUVAR — SV1 → SV4

**SV1 — Çalıştır & Gözlemle:** `test_security` şemasında Örnek 1'i koştur. Önce dürüst girdiyle 1 satır al; sonra `' OR '1'='1` ile 3 satır al. `EXPLAIN`'i her iki durumda çalıştır ve `Filter` satırlarını karşılaştır — birleştirmede filtre `OR`'lu, parametrelide (Örnek 2) tek eşitlik.

**SV2 — Modifiye Et & Hipotez Kur:** Örnek 6'daki boolean-blind'ı ikinci karaktere genişlet: `substr(parola_hash,2,1)`. Doğru harfi bulmadan önce **kaç sorgu** gerektiğini tahmin et (ikili arama ile ~4, doğrusal ile ~8), sonra deneyerek karşılaştır. Hipotez: veri hiç dönmese bile hash tamamen kurtarılabilir mi?

**SV3 — Sıfırdan Yaz:** `kullanicilar` üzerinde bir "e-posta ile ara" fonksiyonu yaz — önce **açık** (birleştirme), sonra **güvenli** (`USING`) sürümünü. Her ikisine `veli@ornek.com' UNION SELECT eposta, parola_hash, rol, 0, 0 FROM kullanicilar --` yükünü ver. Açık sürümün tüm hash'leri döktüğünü, güvenli sürümün 0 satır verdiğini doğrula ve çıktıyı kaydet.

**SV4 — Üretim Senaryosu (ZORUNLU — bu tamamlanmadan M16b'ye geçme):** Bir "gelişmiş arama" ucu tasarla: kullanıcı hem bir **arama metni** (değer), hem bir **sıralama sütunu** (`ad`/`fiyat`/`id` arasından), hem bir **sıralama yönü** (`ASC`/`DESC`) seçebiliyor. Üçünü de güvenli birleştir: metin → `USING`, sütun → `CASE` beyaz listesi + `%I`, yön → `CASE` beyaz listesi. Sonra dört saldırıyı ayrı ayrı dene ve hepsinin savuşturulduğunu göster: (1) metne tautology, (2) sütuna `; DROP`, (3) yöne `; DROP`, (4) metne `LIKE` joker `%`. Çıktını kaydet ve her savunmanın hangi vektörü kapattığını bir cümleyle gerekçelendir.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

| # | Anti-pattern | Neden yanlış | Doğrusu | Kanıt |
|---|---|---|---|---|
| T1 | String birleştirme (`"... '" + girdi + "'"`) | Veri koda terfi eder | Parametreli sorgu | Örnek 1 vs 2 |
| T2 | "Sadece stringleri kaçırıyorum, sayısal güvenli" | Sayısal bağlam tırnaksız injection'a açık | Her değere parametre | Örnek 16 |
| T3 | `format('%s', girdi)` ile dinamik SQL | `%s` kaçış yapmaz | `%L`/`%I`/`USING` | Örnek 11-13 |
| T4 | `ORDER BY $1` sanıp parametrelemek | Tanımlayıcı değer değildir | Beyaz liste + `%I` | Örnek 10, 15 |
| T5 | Girdiyi bir kez temizleyip sonra güvenilir saymak | Second-order patlar | Her sorguda parametrele | Örnek 8 |
| T6 | Ayrıntılı hata mesajını kullanıcıya göstermek | Hata veriyi taşır | Jenerik mesaj + sunucu logu | Örnek 5 |
| T7 | Kullanıcı girdisini kaçışsız `LIKE`'a koymak | `%`/`_` joker kalır | `ESCAPE` ile kaçır | Örnek 14 |
| T8 | "Tablo adını sakladım, güvendeyim" | `information_schema` açık | Erişim kontrolü (M16b) | Örnek 4 |

**En sinsi:** T5 (second-order). Kod incelemesinde INSERT'in parametreli olduğu görülür, "güvenli" denir; oysa açık, veriyi *okuyan* ikinci sorgudadır.

---

### 8. GÜVENLİK GÖZÜYLE

Bu modülün tamamı güvenliktir; burada katmanlı savunmayı (defense in depth) özetliyoruz. Tek bir savunma yetmez:

1. **Parametreli sorgu** (kök çözüm) — veri/kod kanalını yapısal ayırır. Değer bağlamlarının %99'unu kapatır.
2. **Beyaz liste** — parametrelenemeyen yerler (tanımlayıcı, `ORDER BY`, `IN` liste uzunluğu) için tek doğru savunma.
3. **En az yetki (M16b)** — injection başarılı olsa bile hasarı sınırlar: uygulama rolü `gizli_anahtarlar`'ı hiç göremiyorsa UNION saldırısı boş döner. M16a saldırıyı kurar, **M16b hasarı sınırlar** — ikisi bir arada.
4. **Yan kanal kapatma** — jenerik hata mesajı (Örnek 5), `EXPLAIN`'i kullanıcıya gösterme (M11 borcu), tek tip yanıt (Örnek 6), `statement_timeout` (Örnek 7).
5. **RLS (M16b)** — satır düzeyinde `WHERE`'i kaçınılmaz kılar.

**ORM yanılsaması:** ORM kullanmak otomatik güvenlik değildir. ORM'lerin `raw()` / `whereRaw()` / `literal()` / string-fragment API'leri birleştirmeye kapı açar; `LIKE` filtreleri ve sıralama sütunu çoğu ORM'de elle kurulur. Kural: ORM'in parametreli yolunu kullan, `raw` fragment'a kullanıcı girdisi koyma.

> **Etik çerçeve ([Çalışma Kuralları](../CALISMA_KURALLARI.md#etik-çerçeve)):** Tüm saldırı kodu yalnız izole `test_security` şemasında koştu; her saldırının hemen yanında savunması verildi. Gerçek hedef sisteme test yapılmaz.

---

### 9. PERFORMANS BOYUTU

Güvenlik ile performans burada **aynı yöne** çeker — nadir bir durum:

- **Parametreli sorgu plan önbelleğini besler.** `PREPARE` edilen ifade tekrar tekrar `EXECUTE` edildiğinde PG plan'ı yeniden kullanabilir (generic plan). Birleştirilmiş sorguda her girdi yeni bir metin → her seferinde parse+plan. Yani parametreli sorgu hem güvenli hem (yüksek tekrar oranında) hızlıdır.
- **Birleştirmenin planı girdiye göre değişir** (Örnek 16 EXPLAIN'i: `Seq Scan ... rows=1020`), parametrelininki sabit. Dikkat: Örnek 2'deki `EXPLAIN EXECUTE` **custom plan** gösterir — değer plana tek bir literal olarak gömülür (`Filter: (eposta = '''' OR ...'::text)`), `$1` görünmez. `$1`'i görmek için generic planı zorla: `SET plan_cache_mode = force_generic_plan; EXPLAIN EXECUTE giris2('x');` → `Filter: (eposta = $1)` (PG 17.5'te doğrulandı; PG varsayılan olarak ilk 5 çalıştırmadan sonra generic plana geçebilir). Plan kararlılığı hem tahmin edilebilirlik hem önbellek demektir.
- **Uyarı — parametre koklama (parameter sniffing):** Generic plan bazen kötü olabilir (çarpık dağılımda `plan_cache_mode`). Bu bir performans ayarı konusudur (M17); güvenlik gerekçesini değiştirmez.

Ölçüm notu: Bu modülün konusu plan maliyeti değil davranıştır; zaman-tabanlı blind (Örnek 7) tek "süre" iddiasıdır ve M12 kuralınca üçer koşumla, ayrık bantlarla verildi.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — Çok kriterli filtre (dinamik WHERE):** Kullanıcı isteğe bağlı filtreler seçer (fiyat aralığı, kategori, arama metni). Yanlış yol: seçilen filtreleri string ile birleştirmek. Doğru yol: WHERE parçalarını `AND ad = $N` yer tutucularıyla kur, değerleri bir dizide topla, `USING` (veya sürücü parametre listesi) ile bağla. Sütun adları sabit (koddan gelir), değerler parametre.

**Desen 2 — Toplu `IN (...)` sorgusu:** `WHERE id IN (<kullanıcı listesi>)`. Liste **uzunluğu** parametrelenemez (`IN ($1)` tek değerdir). İki doğru yol: (a) `WHERE id = ANY($1)` ile diziyi tek parametre olarak geçir (PG); (b) uzunluğa göre `$1,$2,...,$N` yer tutucularını **kodda** üret (kullanıcı verisiyle değil, sayıyla), değerleri parametre olarak bağla. `ANY(array)` en temizidir çünkü tek yuva, değişken uzunluk.

**Desen 3 — Raporlama/BI ucu (dinamik sütun ve gruplama):** Kullanıcı hangi sütunlara göre gruplayacağını seçer. Sütun adları parametrelenemez → **beyaz liste zorunlu** (izin verilen sütun kümesi koddan gelir, `%I` ile tırnaklanır). Değerler (tarih aralığı vb.) parametre. Bu, en çok injection'a düşen üretim desenidir çünkü "esnek rapor" ihtiyacı geliştiriciyi birleştirmeye iter.

---

### 11. MİNİ PROJE

**Görev:** `test_security` şemasında güvenli bir "kullanıcı arama ve sıralama" API'si yaz (PL/pgSQL fonksiyon).

Gereksinimler:
1. Parametreler: `p_arama text` (e-postada aranan metin), `p_sutun text` (sıralama: `eposta`/`rol`/`bakiye`), `p_yon text` (`ASC`/`DESC`), `p_limit int`.
2. `p_arama` → `LIKE` ile eşleşecek ama `%`/`_` **kaçırılacak** ve değer `USING` ile bağlanacak.
3. `p_sutun` ve `p_yon` → `CASE` beyaz listesi (`%I` ve sabit anahtar), geçersizse güvenli varsayılan.
4. `p_limit` → değer parametresi (`USING`), üst sınır kodda sabitlenecek (ör. `least(p_limit, 100)`).
5. Çıktı: eşleşen kullanıcılar (hash **hariç** — sütun maskeleme).

**Kanıt:** Şu dört yükü ver ve hiçbirinin çalışmadığını göster: (a) `p_arama = ' OR '1'='1`, (b) `p_arama = %` (joker mit), (c) `p_sutun = parola_hash; DROP TABLE kullanicilar --`, (d) `p_yon = ASC; DELETE FROM kullanicilar --`. Her yük için çıktıyı ve neden savuşturulduğunu yaz.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M16a](../cevaplar/M16a_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

1. **Neden parametreli sorguda `$1 = "' OR '1'='1"` hiçbir zaman tautology'ye dönüşemez?** (İpucu: parse aşaması hangi kanalı okur? Örnek 2 EXPLAIN'ini kullan.)
2. **Bu sorgu neden hâlâ açık:** `EXECUTE format('SELECT * FROM t WHERE ad = %L ORDER BY %s', p_ad, p_sutun)`? Hangi yer tutucu hatalı, nasıl düzeltilir?
3. **Second-order injection'ı bir kod incelemesinde yakalamak neden zordur?** INSERT parametreli olduğu halde açık nerede? (Örnek 8.)
4. **Şu iddiayı çürüt:** "Kullanıcı ID'si sayısal, tırnak kullanmıyorum, injection olmaz." (Örnek 16.)
5. **`WHERE id IN (<liste>)`'de kullanıcının verdiği listeyi güvenli hale nasıl getirirsin?** `IN ($1)` neden yanlış? (§10 Desen 2.)

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| Injection'ın kök nedenini (kanal karışımı) açıklarım | ☐ Evet ☐ Hayır | Örnek 1-2 |
| Beş vektörü (tautology/UNION/hata/blind/second-order) izole şemada üretirim | ☐ Evet ☐ Hayır | Örnek 1,3,5,6,8 |
| Her vektöre paralel savunma yazarım | ☐ Evet ☐ Hayır | Örnek 2,12,13,15 |
| Parametrelenemeyen yerleri tanır, beyaz liste kurarım | ☐ Evet ☐ Hayır | Örnek 10,15 |
| DB-içi dinamik SQL'i `%I`/`%L`/`USING` ile güvenli yazarım | ☐ Evet ☐ Hayır | Örnek 11-13 |
| "Sayısal güvenli" ve "ORM güvenli" mitlerini çürütürüm | ☐ Evet ☐ Hayır | Örnek 16, §8 |
| Yan kanalları (hata/EXPLAIN/zaman) kapatırım | ☐ Evet ☐ Hayır | Örnek 5,7, §8 |

---

### 14. ÖZET KART
```
M16a — SQL INJECTION: VERİ/KOD KANAL KARIŞIMI
─────────────────────────────────────────────
Temel Kavram     : Injection string temizleme değil, kanal ayrımı sorunudur.
                   Veri ile kod aynı metinde taşınırsa veri koda terfi eder.
Anahtar Sözdizimi:
  PREPARE s(text) AS SELECT ... WHERE x = $1;  EXECUTE s('yük');
  EXECUTE 'SELECT ... WHERE x = $1' USING deger;   -- DB-içi, en güvenli
  format('%I', sutun)  format('%L', deger)  -- %s ASLA kullanıcı girdisiyle
  ad LIKE p_ad ESCAPE '\'  -- %/_ kaçır
  CASE p_sutun WHEN 'fiyat' THEN 'fiyat' ELSE 'id' END  -- beyaz liste
Altın Kural      : Girdiyi değil, HER sorguyu parametrele. Değer için USING/%L,
                   tanımlayıcı için beyaz liste + %I.
Tuzak            : "Sayısal alan tırnaksız güvenli" ve "bir kez temizledim" (second-order).
─────────────────────────────────────────────
```

---

### 15. İLERİ OKUMA
- PostgreSQL — `PREPARE`: https://www.postgresql.org/docs/17/sql-prepare.html
- PostgreSQL — `format()` ve `quote_*`: https://www.postgresql.org/docs/17/functions-string.html#FUNCTIONS-STRING-FORMAT
- PostgreSQL — PL/pgSQL dinamik SQL (`EXECUTE ... USING`): https://www.postgresql.org/docs/17/plpgsql-statements.html#PLPGSQL-STATEMENTS-EXECUTING-DYN
- SQLite — parametre bağlama: https://www.sqlite.org/lang_expr.html#varparam · `sqlite3_prepare_v2` vs `sqlite3_exec`: https://www.sqlite.org/c3ref/prepare.html
- MySQL — `PREPARE`/`EXECUTE`: https://dev.mysql.com/doc/refman/8.4/en/sql-prepared-statements.html
- OWASP — SQL Injection Prevention Cheat Sheet (kavramsal, birincil savunma referansı): https://cheatsheetseries.owasp.org/cheatsheets/SQL_Injection_Prevention_Cheat_Sheet.html

---

### 16. SONRAKİ MODÜLE KÖPRÜ

M16a **girdinin koda dönüşmesini** engelledi — uygulama sınırındaki savunma. Ama iki soru açık kaldı:

1. **Injection başarılı olursa hasar ne kadar olur?** Örnek 3'te saldırgan `gizli_anahtarlar`'ı okudu — çünkü uygulama rolü o tabloyu görebiliyordu. Eğer rol o tabloya hiç erişemeseydi, aynı UNION boş dönerdi. Bu **en az yetki** ilkesidir ve M16b'nin konusudur: saldırıyı M16a kurar, hasarı M16b sınırlar (defense in depth).

2. **"Kim neyi görebilir" nasıl veritabanında zorlanır?** M16a boyunca `WHERE eposta = current_user` gibi filtreleri *uygulama* koydu — ama uygulama atlatılırsa (tam da injection'la) bu filtre düşer. M16b bunu **satır düzeyinde kaçınılmaz** kılar: Row-Level Security ile `WHERE` politikası veritabanına gömülür ve uygulama ne yazarsa yazsın çalışır.

**M16b (Yetkilendirme + RLS)** şu borçları da kapatır (devir tablosu, §4):
- M15a: `security_invoker` view + RLS · matview koruma **almaz**
- M15b: `SECURITY DEFINER` + `search_path` sabitleme + RLS birleşimi
- M13b: `pageinspect` RLS'i atlar → **hangi katman neyi koruyabilir** haritası
- M09 §9.3: uygulama rolü tablo sahibi olmamalı (sahiplik ayrımı)

Kritik ölçüm uyarısı (M16b için önden): oturum kullanıcısı `postgres` **superuser**'dır ve RLS'i sessizce atlar. M16b'nin tüm RLS deneyleri superuser olmayan `m16_*` rolleriyle koşacak — yoksa "RLS çalışmıyor" yanlış sonucu çıkar (M13a "önce deneyin kendisini sorgula" dersinin M16b'deki karşılığı).

---

## 🔗 Bağlantılar

### ⬅️ Ön Koşul Modüller
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)

### ➡️ Sıradaki Modüller
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)

### 🗂️ Aynı Faz: Faz-3 Uzmanlık
- [M13a — Transaction + ACID + İzolasyon Seviyeleri](M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](M14_kilitler_deadlock.md)
- [M15a — View + Materialized View](M15a_view_materialized_view.md)
- [M15b — Trigger + PL/pgSQL](M15b_trigger_plpgsql.md)
- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](M16b_yetkilendirme_rls.md)
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- [SQL injection](../kavramlar/SQL_Injection.md)
- `parametreli-sorgu`
- `PREPARE`
- `EXECUTE USING`
- `tautology`
- `UNION-injection`

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
