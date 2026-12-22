---
title: "M00b — Cevap Anahtarı"
type: cevap
modul: "[[M00b_veri_tipleri_ddl_dml|M00b]]"
---

# M00b — Cevap Anahtarı

## Kontrol soruları

**S1.** `real` ikili kayan noktadır: 0.1 gibi ondalık kesirleri tam temsil edemez, her işlemde küçük bir hata kalır ve toplamlarda birikir (Örnek 2: `0.1 + 0.2 = 0.30000000000000004`). `numeric(12,2)` (ya da kuruş cinsinden `bigint`) kullanılmalı. Geçiş pahalıdır çünkü: (1) `ALTER COLUMN ... TYPE numeric` tabloyu yeniden yazar ve süresince `ACCESS EXCLUSIVE` kilit tutar; (2) zaten saklanmış değerler hatalıdır — dönüşüm sırasında nasıl yuvarlanacağına karar vermek ve geçmiş raporları yeniden üretmek gerekir; (3) uygulama kodundaki tip varsayımları da değişir.

**S2.** PostgreSQL: `10 / 4` = **2** (tamsayı bölme), `10 / 4.0` = **2.5000000000000000**, `10::numeric / 4` = **2.5000000000000000**. MySQL'de `10 / 4` = **2.5000** (tamsayı bölme için `10 DIV 4` = 2).

**S3.** Tüm hesapların bakiyesini %10 artırdı (`WHERE` yok) ve autocommit olduğu için hemen kalıcı oldu; geri dönüş yalnız yedekten ya da denetim kaydından mümkündür. Alışkanlıklar: (1) DML'den önce aynı `WHERE` ile `SELECT count(*)` — kaç satır etkilenecek? (2) Elle yapılan değişikliği `BEGIN` ile işlem içinde yapıp `RETURNING`/etkilenen satır sayısını kontrol ettikten sonra `COMMIT` etmek (psql'de `\set AUTOCOMMIT off` da bir seçenektir).

**S4.** `CASE` dalları sırayla denenir; 85 ve üstü her puan zaten ilk dal olan `>= 50`'yi sağlar ve 'geçti' alır — ikinci dala hiç ulaşılmaz. Doğrusu en dar koşulu önce yazmak: `WHEN puan >= 85 THEN 'pekiyi' WHEN puan >= 50 THEN 'geçti' ELSE 'kaldı'`. `puan` NULL ise her `WHEN` bilinmiyor olur → `ELSE` dalı: **'kaldı'**. Bu çoğu zaman yanlıştır (girmeyen öğrenci kaldı mı?); `WHEN puan IS NULL THEN 'girmedi'` dalını açıkça ekle.

**S5.** PostgreSQL tipi zorlar; `'on adet'` `integer`'a çevrilemez → hata. SQLite'ta sütun tipi bir **yakınlıktır** (affinity): değeri çevirmeyi dener, çeviremezse olduğu gibi (metin) saklar (Örnek 15). Hata almak için tabloyu `STRICT` tanımla: `CREATE TABLE t (stok INTEGER) STRICT;` → `cannot store TEXT value in INTEGER column t.stok`. (Alternatif: `CHECK (typeof(stok) = 'integer')`.)

**S6.** `timestamptz`. `timestamp` saat dilimi bilgisi olmayan bir duvar saati değeri saklar; "14:00" yazıldığında hangi dilimin 14:00'ü olduğu kaybolur, sunucunun yerel saati değişince yeni kayıtlar farklı dilimde yazılır ve eski/yeni kayıtlar karışır. `timestamptz` girişi UTC'ye çevirip **anı** saklar ve gösterimde oturumun `timezone` ayarını uygular (Örnek 17) — sunucunun nerede olduğu anlamı değiştirmez.

## Laboratuvar çözüm notları

- **SV2 (a):** `real` ile `sum(fiyat) = 0.3` → `f` (yanlış); `numeric(10,2)` ile `t`.
- **SV2 (b):** Sıra tersine çevrilince 50 000 ve üstü ürünler (MacBook, iPhone) 'premium' yerine 'orta' olur; diğerleri değişmez.
- **SV3:** `isbn char(13) UNIQUE` ya da `text UNIQUE CHECK (length(isbn) = 13)`; `fiyat numeric(8,2) NOT NULL CHECK (fiyat >= 0)`; `stokta boolean NOT NULL DEFAULT true`. Üç ihlal mesajı: `null value in column "baslik" ... violates not-null constraint`, `duplicate key value violates unique constraint "kitap_isbn_key"`, `... violates check constraint "kitap_fiyat_check"`. İndirim: `UPDATE kitap SET fiyat = round(fiyat * 0.9, 2) WHERE yayin_tarihi < date '2020-01-01' RETURNING id, fiyat;` — `RETURNING`'deki satır sayısı önceki `SELECT count(*)` ile aynı olmalı.
- **SV4:** Geçerli biçimleri önce ayır, sonra dönüştür:
  ```sql
  SELECT deger,
         CASE WHEN deger ~ '^[0-9]{1,3}(\.[0-9]{3})*(,[0-9]+)?$' OR deger ~ '^[0-9]+(,[0-9]+)?$'
              THEN replace(replace(deger, '.', ''), ',', '.')::numeric(12,2) END AS fiyat
  FROM gelen;
  -- Dönüştürülemeyenler (sessizce 0 yapmadan):
  SELECT deger FROM gelen WHERE deger IS NOT NULL
    AND NOT (deger ~ '^[0-9]{1,3}(\.[0-9]{3})*(,[0-9]+)?$' OR deger ~ '^[0-9]+(,[0-9]+)?$');
  ```
  `'1.250,50'` → 1250.50, `'899'` → 899.00, `'ücretsiz'` → listelenir (iş kuralı kararı: 0 mı, NULL mı?), `NULL` → NULL kalır.

[⬅️ Modül](../modules/M00b_veri_tipleri_ddl_dml.md) · [Cevap dizini](README.md)
