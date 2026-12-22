---
title: "G0 — Hazırlık kapısı (M00 + M00b sonu)"
type: kapi
---

# G0 — Hazırlık kapısı

**Ne zaman:** [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) bitince, [M01](../modules/M01_iliskisel_model.md)'e geçmeden. **Süre:** 30 dakika. **Kural:** modüle ve cevap anahtarına bakma; yalnız PostgreSQL belgelerine bakabilirsin.
**Geçme ölçütü:** A bölümü eksiksiz + B'de en az 5/6 + C'de 5/5.

## A — Tablo kur ve değiştir (`g0` şemasında)

1. `g0` şeması oluştur. İçinde `kitap` tablosu: otomatik artan kimlik (PK), başlık (boş olamaz), fiyat (para, negatif olamaz, boş olamaz), yayın tarihi (tarih), stok (tam sayı, varsayılan 0).
2. Üç kitabı **tek** `INSERT` ifadesiyle ekle ve eklenen satırların kimliklerini aynı ifadeyle geri al.
3. Bir işlem aç; tüm fiyatlara %10 zam yap; sonucu kontrol et; **geri al**. Fiyatların değişmediğini göster.
4. Negatif fiyatlı bir kitap eklemeyi dene ve hatanın hangi kısıttan geldiğini söyle.
5. Bir kitabı sil ve silinen satırı aynı ifadeyle göster.

## B — Çalıştırmadan tahmin et (sonra çalıştır ve karşılaştır)

```sql
SELECT 7 / 2, 7 / 2.0, NULL = NULL, 'a' || NULL, coalesce(NULL, 'x'), round(2.5);
```
Altı değerin her birini önce kâğıda yaz.

## C — Eğitim veritabanında beş filtre (`egitim` şeması)

1. Fiyatı 2 000 ile 30 000 arasında (iki uç dahil) kaç ürün var?
2. Adında büyük/küçük harf duyarsız "pro" geçen ürünlerin adları.
3. Aktif olmayan **ya da** stoğu 0 olan kaç ürün var?
4. Durumu iptal ya da beklemede **olmayan** ve tutarı en az 30 000 olan kaç sipariş var?
5. Adresi boş (`NULL`) olan kaç sipariş var? (`= NULL` ile yazarsan ne olur?)

---

<details><summary>Beklenen sonuçlar (çözdükten sonra aç)</summary>

- **A:** `CREATE TABLE g0.kitap (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, baslik text NOT NULL, fiyat numeric(10,2) NOT NULL CHECK (fiyat >= 0), yayin date, stok int NOT NULL DEFAULT 0);` · `INSERT ... VALUES (...), (...), (...) RETURNING id;` · `BEGIN; UPDATE ...; SELECT ...; ROLLBACK;` · hata `new row for relation "kitap" violates check constraint "kitap_fiyat_check"` · `DELETE ... RETURNING *`.
- **B:** `3` (tam sayı bölmesi) · `3.5000000000000000` · `NULL` (bilinmeyen; `true` değil) · `NULL` · `x` · `3` (`numeric` yarımı sıfırdan uzağa yuvarlar; `float8` olsaydı `2`).
- **C:** 1) **4** · 2) MacBook Pro 14 inc, Pixel 8 Pro, iPhone 15 Pro. Sıra yerel ayara bağlıdır: `C` locale'de büyük harfler önce gelir. 3) **1** · 4) **6** · 5) **3**; `adres_id = NULL` her satır için bilinmeyen döner → **0** satır.

Geçemediysen: [M00](../modules/M00_ilk_adim.md) §5, [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) §5 ve §7.
</details>

[⬅️ FINAL](00_harita.md) · Sonraki kapı: [G1](G1_temel.md)
