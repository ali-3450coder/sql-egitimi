---
id: Normalizasyon
title: "Normalizasyon"
type: kavram
tags:
  - normalizasyon
  - 1nf
  - 2nf
  - 3nf
  - bcnf
  - şema
---

# Normalizasyon

> **Tanım:** Tabloları **fonksiyonel bağımlılıklara** göre ayrıştırarak her bilginin tek yerde saklanmasını sağlama. Amaç: güncelleme, ekleme ve silme anomalilerini yapısal olarak imkânsız kılmak.

## Nasıl çalışır

- **1NF:** her hücre tek bir değer; tekrar eden grup sütunları (`tel1, tel2, tel3`) yok.
- **2NF:** 1NF + bileşik anahtarın **bir kısmına** bağlı sütun yok (ör. `(siparis_id, urun_id)` anahtarlı tabloda `urun_adi`).
- **3NF:** 2NF + anahtar olmayan sütun başka bir anahtar olmayan sütuna bağlı değil (geçişli bağımlılık; ör. `posta_kodu → sehir`).
- **BCNF:** her belirleyici (A → B'deki A) bir süper anahtardır.
- Denormalizasyon bilinçli bir performans kararıdır; tutarlılığı artık veritabanı değil sen korursun (trigger, iş mantığı).

## Örnek

```sql
-- Anomalili: urun_adi her sipariş satırında tekrar ediyor
-- siparis_kalemi(siparis_id, urun_id, urun_adi, adet)
-- 2NF'e ayrıştırma:
CREATE TABLE urun (id int PRIMARY KEY, ad text NOT NULL);
CREATE TABLE siparis_kalemi (siparis_id int, urun_id int REFERENCES urun, adet int,
                             PRIMARY KEY (siparis_id, urun_id));
```

## Yaygın hata

Normalizasyonu "daha çok tablo" diye anlamak ya da tersine her şeyi tek geniş tabloda tutup "JOIN yavaş" demek. Önce normalize et, yavaşlığı **ölç**, ancak sonra ölçülmüş bir gerekçeyle denormalize et.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M08 — Şema Tasarımı + Normalizasyon](../modules/M08_normalizasyon.md)
- [M18a — Capstone I — Domain Tasarımı](../modules/M18a_capstone_tasarim.md)

## 🔗 İlgili Kavramlar

- `Fonksiyonel_Bagimlilik`
- `Denormalizasyon`
- `BCNF`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)