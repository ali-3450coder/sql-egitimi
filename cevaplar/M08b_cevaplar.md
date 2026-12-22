---
title: "M08b — Cevap Anahtarı"
type: cevap
modul: "[[M08b_er_tasarim_migration|M08b]]"
---

# M08b — Cevap Anahtarı

## Kontrol soruları

**S1.** **4NF**'i ihlal ediyor: `calisan ↠ beceri` ve `calisan ↠ dil` birbirinden bağımsız iki çok değerli bağımlılık, anahtar ise `(calisan, beceri, dil)`'in tamamı (tablo BCNF'tedir). Yeni bir dil için çalışanın **beceri sayısı kadar** satır eklenmeli (5 becerisi varsa 5 satır); biri unutulursa "bu beceriyi bu dilde kullanmıyor" gibi anlamsız bir olgu doğar (Örnek 2). Doğrusu `calisan_beceri` ve `calisan_dil` tabloları.

**S2.** `ted_parca ⋈ parca_proje` tabloyu geri vermez: aynı parçayı satan her tedarikçiyi o parçayı kullanan her projeyle eşler ve sahte satırlar üretir (Örnek 4: "Beta vida Köprü"). Kanıt: `SELECT ... FROM ted_parca JOIN parca_proje USING (parca) EXCEPT SELECT * FROM tedarik;` → 1 satır. Üç projeksiyonun birleşimi (döngüsel kural geçerliyken) 0 satır verir.

**S3.** Neredeyse **anlık** (milisaniyeler; yalnız kısa `ACCESS EXCLUSIVE` kilidi beklemesi): `false` sabit bir değerdir, PostgreSQL 11+ onu katalogda saklar ve mevcut satırları yeniden yazmaz (Örnek 6: `DEFAULT sabit` → yeniden yazım yok). `gen_random_uuid()` **volatile**dir: her satır farklı değer almalı → 400 milyon satırın tamamı yeniden yazılır, süre boyunca `ACCESS EXCLUSIVE` (Örnek 6'daki `random()` satırı). Doğru yol: sütunu default'suz ekle, yeni satırlar için `DEFAULT`'u ayrıca `ALTER COLUMN ... SET DEFAULT` ile ver, eskileri partili backfill et.

**S4.** Sütun ekleme anlıktır ama `ACCESS EXCLUSIVE` ister. Tabloda uzun süren bir sorgu (rapor, `idle in transaction` oturum) `ACCESS SHARE` tutuyordu; `ALTER` 40 saniye onu bekledi ve **kuyrukta bekleyen** `ACCESS EXCLUSIVE` isteği, sonra gelen tüm `SELECT`/`INSERT`'leri de bekletti ([M14](../modules/M14_kilitler_deadlock.md) kuyruk etkisi). Sonraki göçte: `SET lock_timeout = '2s';` ile çalıştır, başarısızsa kısa aralıklarla yeniden dene; göçten önce `pg_stat_activity`'de uzun işlemleri kontrol et; `idle_in_transaction_session_timeout` ayarla.

**S5.** (1) `ALTER TABLE cocuk ADD CONSTRAINT fk FOREIGN KEY (x) REFERENCES ebeveyn (id) NOT VALID;` → iki tabloda `SHARE ROW EXCLUSIVE`, ama **anlık** (mevcut satırları taramaz; yeni satırlar için hemen zorlanır). (2) `ALTER TABLE cocuk VALIDATE CONSTRAINT fk;` → `cocuk`'ta `SHARE UPDATE EXCLUSIVE`, `ebeveyn`'de `ROW SHARE`; tarar ama okuma ve yazmalar sürer (Örnek 8). Tek adımlı `ADD FOREIGN KEY` aynı taramayı `SHARE ROW EXCLUSIVE` altında yapar: tarama boyunca iki tabloya da `INSERT/UPDATE/DELETE` durur.

**S6.** PostgreSQL'de göç tek bir işlemde çalıştırıldıysa (ya da araç öyle sarıyorsa) üçüncü ifadenin hatası işlemi iptal eder ve `ROLLBACK` ile **ilk iki DDL de geri alınır** — şema göç öncesi durumda kalır. MySQL'de her DDL örtük `COMMIT` yapar: ilk iki değişiklik **kalıcıdır**, şema yarım uygulanmış durumda kalır; göç aracının kaydında da göç "uygulanmadı" görünür. Bu yüzden MySQL'de göç başına tek DDL ya da her adımı idempotent yazmak (`IF NOT EXISTS` denetimleri) yaygındır.

## Laboratuvar çözüm notları

- **SV1:** Diyagramda olup şemada zorlanmayan: "her siparişin en az bir kalemi var" (`||--|{`) — şema kalemsiz siparişe izin verir; ve kardinalite isimleri (ilişki anlamı) katalogda yoktur. Şemada olup diyagramda görünmeyen: `UNIQUE (siparis_id, urun_id)`, `UNIQUE (urun_id, kullanici_id)` ve silme davranışları (`CASCADE`/`SET NULL`).
- **SV2 (a):** `integer → numeric(10,2)` **yeniden yazar** (farklı ikili biçim); `text → varchar(20)` de **yeniden yazar** (uzunluk sınırı ekleyen dönüşüm ikili uyumlu sayılmaz; PGlite ölçümünde dosya numarası değişti) ve 20'den uzun bir değer varsa `value too long for type character varying(20)` hatasıyla durur. Yalnız sınırı **genişletmek** ya da kaldırmak (`varchar(50) → varchar(100)`, `varchar → text`) yeniden yazmaz. Ölçüm: Örnek 6 yöntemi (`pg_relation_filenode`).
- **SV2 (b):** Tek tabloda SQL kursunun kitap sayısı kadar (3) satır; ayrışık tasarımda `kurs_egitmen`'e 1 satır.
- **SV3:** Varlıklar: `uye`, `kitap`, `kopya` (kitap 1:N kopya), `yazar`, `kitap_yazar` (N:M ara tablo), `odunc` (kopya 1:N odunc, uye 1:N odunc), `ceza` (odunc 1:0..1 ceza → `ceza.odunc_id UNIQUE`). "Aynı kopya aynı anda bir kez ödünçte": `CREATE UNIQUE INDEX ON odunc (kopya_id) WHERE iade_tarihi IS NULL;`. "En fazla 3 açık ödünç" tek satırlık bir kısıtla ifade edilemez (satırlar arası kural): `BEFORE INSERT` trigger'ı içinde üyenin satırını `FOR UPDATE` ile kilitleyip açık ödünçleri saymak (kilitsiz sayım iki eşzamanlı ödünçte yarışa açıktır — [M13a](../modules/M13a_transaction_acid_izolasyon.md)).
- **SV4 (iskelet):**
  1. `ALTER TABLE siparis ADD COLUMN musteri_id_yeni bigint;` (anlık, `lock_timeout` ile)
  2. Trigger: `NEW.musteri_id_yeni := NEW.musteri_id;` (anlık)
  3. Partili backfill: `UPDATE ... WHERE id BETWEEN a AND b AND musteri_id_yeni IS NULL` (yazmalar sürer; replika gecikmesini izle)
  4. `CHECK (musteri_id_yeni IS NOT NULL) NOT VALID` → `VALIDATE` → (gerekirse) FK `NOT VALID` → `VALIDATE`; index `CONCURRENTLY`
  5. Tek kısa işlemde: `lock_timeout` ile `ALTER TABLE ... RENAME COLUMN musteri_id TO musteri_id_eski; RENAME musteri_id_yeni TO musteri_id;` + trigger'ı kaldır
  6. Gözlem süresi sonrası `DROP COLUMN musteri_id_eski`
  Kabul testi: `SELECT count(*) FROM siparis WHERE musteri_id_yeni IS DISTINCT FROM musteri_id;` → 0 (adım 5'ten önce). Geri dönüş: 5. adıma kadar eski sütun yerinde ve güncel.

[⬅️ Modül](../modules/M08b_er_tasarim_migration.md) · [Cevap dizini](README.md)
