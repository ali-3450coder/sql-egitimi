---
title: "M00 — Cevap Anahtarı"
type: cevap
modul: "[[M00_ilk_adim|M00]]"
---

# M00 — Cevap Anahtarı

> Önce kendin çöz ve çalıştır. Çıktılar `egitim` şemasında PostgreSQL 17 ile doğrulandı.

## Kontrol soruları

**S1.** `SELECT ad` yalnız `ad` sütununu, `SELECT *` tablonun tüm sütunlarını döndürür; satır sayısı ikisinde de aynıdır (10). Uygulama kodunda ve raporlarda **ihtiyaç duyulan sütunları adıyla** yaz: tablo değişince sorgu sessizce bozulmaz, ağ ve bellek israfı olmaz. `SELECT *` yalnız tabloyu keşfederken kullanılır.

**S2.** Metin sabiti tek tırnak ister; tırnaksız `MacBook Pro 14 inc` sütun adları/anahtar kelimeler olarak okunur → `syntax error`. Düzeltme:
```sql
SELECT ad, fiyat FROM egitim.urunler WHERE ad = 'MacBook Pro 14 inc';   -- 1 satır, 75000.00
```

**S3.**
```sql
SELECT ad, fiyat FROM egitim.urunler ORDER BY fiyat ASC LIMIT 2;
-- USB-C Hub 10 Port 1500.00 · Erkek Spor Ayakkabi 1800.00
```
"En ucuz" küçükten büyüğe sıralamanın **ilk** satırlarıdır → `ASC` (varsayılan). `DESC` en pahalıları verir.

**S4.** `OR` satır sayısını **artırır ya da aynı bırakır**, asla azaltmaz: bir satırın geçmesi için iki koşuldan biri yeter. Ölçüm: `AND` → 4, `OR` → 9 (10 ürünün yalnız `MacBook Pro 14 inc` — 75000 TL, stok 8 — iki koşulu da sağlamaz).

**S5.** `DISTINCT`, seçilen sütunların aynı olduğu satırları teke indirir; 10 kullanıcının rolü yalnız üç farklı değer alır (`admin` 1, `musteri` 7, `satici` 2). `DISTINCT` kaldırılırsa 10 satır gelir (tekrarlı roller).

## Laboratuvar çözüm notları

- **SV1:** 1) `*` tüm sütunları, ikinci sorgu 2 sütunu döndürür; tablo değişmez, yalnız **görünüm** değişir. 2) `WHERE` satırları *eler*, silmez — tablo hâlâ 10 satırdır (7 `musteri`).
- **SV2:** (a) `fiyat > 5000` → 6 satır; `ORDER BY` yalnız sırayı değiştirir. (b) `LIMIT` "kaç satır", `ORDER BY` "hangi satırlar önce" sorusunu belirler; `LIMIT` sıralamadan **sonra** uygulanır, bu yüzden `ORDER BY` olmadan `LIMIT`'in döndürdüğü satırlar tanımsızdır. (c) `rol = satici` → `column "satici" does not exist`: tırnaksız kelime sütun adı sanılır.
- **SV3:** modüldeki `<details>` bloğunda doğrulanmış çözüm var.
- **SV4:**
```sql
SELECT count(DISTINCT rol) FROM egitim.kullanicilar;                          -- 3
SELECT ad, fiyat FROM egitim.urunler ORDER BY fiyat DESC LIMIT 3;            -- MacBook Pro 14 inc, iPhone 15 Pro, Dell XPS 15 Laptop
SELECT ad FROM egitim.urunler WHERE ad LIKE '%Pro%';                          -- MacBook Pro 14 inc, iPhone 15 Pro, Pixel 8 Pro
```

[⬅️ Modül](../modules/M00_ilk_adim.md) · [Cevap dizini](README.md)
