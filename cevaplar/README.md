---
title: "Cevap Anahtarları"
type: cevap-dizini
---

# Cevap Anahtarları

Her modülün **§12 Kontrol Soruları** için cevaplar ve **§6 Laboratuvar (SV1–SV4)** için çözüm notları burada, modül başına bir dosyada.

**Nasıl kullanılır:**
1. Önce soruyu kendin çöz ve **çalıştır** — cevap anahtarı çalıştırmanın yerine geçmez.
2. Sonra buradaki cevapla karşılaştır. Cevaplar *gerekçeyi* verir; tam sayılar senin tezgâhında birkaç birim farklı çıkabilir (süreler her zaman farklıdır).
3. Sonuç tablosu olan sorularda kendi sonucunu `EXCEPT` ile doğrula:

```sql
-- Senin sorgun ile referans sorgu aynı satırları mı veriyor? İki yönde de 0 satır beklenir.
(SELECT ... senin sorgun ...) EXCEPT ALL (SELECT ... referans ...);
(SELECT ... referans ...)     EXCEPT ALL (SELECT ... senin sorgun ...);
```

**Sabitlenmiş tarih:** Tarihe bağlı sorularda (`now()`, `current_date`) cevaplar tezgâh verisinin sabit tarihlerine göre yazılmıştır; kendi denemende `now()` yerine `timestamptz '2026-01-01'` kullan.

| Faz | Dosyalar |
|---|---|
| Temel | [M00](M00_cevaplar.md) · [M00b](M00b_cevaplar.md) · [M01](M01_cevaplar.md) · [M02](M02_cevaplar.md) |
| Çekirdek | [M03](M03_cevaplar.md) · [M04a](M04a_cevaplar.md) · [M04b](M04b_cevaplar.md) · [M05](M05_cevaplar.md) · [M06a](M06a_cevaplar.md) · [M06b](M06b_cevaplar.md) · [M07](M07_cevaplar.md) · [M08](M08_cevaplar.md) · [M08b](M08b_cevaplar.md) · [M09](M09_cevaplar.md) · [M09b](M09b_cevaplar.md) · [M10a](M10a_cevaplar.md) · [M10b](M10b_cevaplar.md) · [M11](M11_cevaplar.md) · [M12](M12_cevaplar.md) |
| Uzmanlık | [M13a](M13a_cevaplar.md) · [M13b](M13b_cevaplar.md) · [M14](M14_cevaplar.md) · [M15a](M15a_cevaplar.md) · [M15b](M15b_cevaplar.md) · [M16a](M16a_cevaplar.md) · [M16b](M16b_cevaplar.md) · [M17](M17_cevaplar.md) · [M19](M19_cevaplar.md) · [M18a](M18a_cevaplar.md) · [M18b](M18b_cevaplar.md) |
| Karşılaştırma | [CMP01](CMP01_cevaplar.md) · [CMP02](CMP02_cevaplar.md) · [CMP03a](CMP03a_cevaplar.md) · [CMP03b](CMP03b_cevaplar.md) |

[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
