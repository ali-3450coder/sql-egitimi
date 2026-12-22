---
title: "M06a — Cevap Anahtarı"
type: cevap
modul: "[[M06a_subquery_exists|M06a]]"
---

# M06a — Cevap Anahtarı

## Kontrol soruları

**S1.** İlki **kullanıcı** sayar (`IN` bir semi-join'dir: her kullanıcı, kaç siparişi olursa olsun bir kez sayılır) → 6. İkincisi **sipariş** sayar → 10. "Kaç müşterinin siparişi var?" sorusunun cevabı 6'dır.

**S2.** İki hata: (1) anlam — `kullanicilar.id` ile `siparisler.adres_id` karşılaştırılıyor (kullanıcı ile adres kimliği), soru "adresi olmayan kullanıcılar"dır; (2) `adres_id` NULL içerir → `NOT IN` her satır için TRUE olamaz → boş sonuç. Düzeltmeler:
```sql
SELECT * FROM egitim.kullanicilar k WHERE NOT EXISTS (SELECT 1 FROM egitim.adresler a WHERE a.kullanici_id = k.id);
SELECT * FROM egitim.kullanicilar WHERE id NOT IN (SELECT kullanici_id FROM egitim.adresler WHERE kullanici_id IS NOT NULL);
```
Üretimde `NOT EXISTS`: NULL'dan etkilenmez ve planner onu `Anti Join`'e çevirir.

**S3.** "Kendi ortalaması" her müşteri için farklıdır → alt sorgu dış satırın müşterisine bağlı olmalıdır (korelasyonlu). Korelasyonsuz eşdeğeri, müşteri başına ortalamayı bir kez hesaplayıp join'lemektir (türetilmiş tablo ya da window fonksiyonu) — planner'ın korelasyonlu sürümü de çoğu zaman buna benzer bir plana çevirmesi beklenir:
```sql
SELECT s.kullanici_id, s.id, s.toplam_tutar FROM egitim.siparisler s
WHERE s.toplam_tutar > (SELECT avg(s2.toplam_tutar) FROM egitim.siparisler s2 WHERE s2.kullanici_id = s.kullanici_id);
-- (4,1,45000) (4,2,75000) (5,3,55000) (6,10,38000)
```

**S4.** Planda `SubPlan` (hashed **olmayan**) ve altındaki taramada `loops=8000`: alt sorgu sonucu `work_mem`'e sığmadığı için hash'lenemedi, her dış satır için 1M satır yeniden tarandı. Yeniden yazım:
```sql
SELECT count(*) FROM test_m06.m_8000 m
WHERE NOT EXISTS (SELECT 1 FROM test_perf.siparis s WHERE s.musteri_id = m.id);   -- Hash/Merge Anti Join, ~ms
```
`work_mem = 256MB` alt sorguyu `hashed SubPlan`'e geçirir (~211 ms) ama `NOT EXISTS`'in ~4 ms'sine inmez: `NOT IN` NULL semantiği yüzünden anti join'e çevrilemez. Parametre, yazım hatasını kapatmaz.

**S5.** `5 IN (1, NULL)` ≡ `5 = 1 OR 5 = NULL` ≡ `FALSE OR UNKNOWN` = **UNKNOWN** (NULL). `5 IN (5, NULL)` ≡ `TRUE OR UNKNOWN` = **TRUE** (doğrulandı).

## Laboratuvar çözüm notları

- **SV1:** filtreleyen sorgu yalnız eşleşen satırları, sayı koyan sorgu her kullanıcıyı döndürür. `0` veren `NOT IN` NULL zehirlenmesidir; doğru sayı `NOT EXISTS`'in verdiğidir.
- **SV3** (doğrulanmış):
```sql
SELECT u.id, u.ad, u.fiyat FROM egitim.urunler u
WHERE NOT EXISTS (SELECT 1 FROM egitim.siparis_kalemleri k WHERE k.urun_id = u.id);
-- 9 Kadin Kislik Mont 2800.00 · 10 Erkek Spor Ayakkabi 1800.00
```
`NOT IN` seçilmez: alt sorguya bir gün NULL girerse sonuç sessizce boşalır.
- **SV4:** oracle — girdi: `x' OR EXISTS (SELECT 1 FROM kullanicilar WHERE rol = 'admin' AND sifre_hash LIKE 'A%') --`; sonuç satır sayısı 1/0 olarak TRUE/FALSE sızdırır, karakter karakter tarama yapılır. Kapatma: `PREPARE q(text) AS SELECT ... WHERE kadi = $1; EXECUTE q('<girdi>');` — girdi ayrıştırma aşamasından sonra **değer** olarak bağlanır, SQL olarak hiç ayrıştırılmaz. Savunma paragrafı: parametreli sorgu gereklidir; ayrıca hata mesajlarını kullanıcıya göstermemek, uygulama rolünü hash tablosundan uzak tutmak (en az yetki, [M16b](../modules/M16b_yetkilendirme_rls.md)) ve istek hızını sınırlamak boolean yan kanalın bant genişliğini düşürür. Ayrıntı: [M16a](../modules/M16a_sql_injection.md).

[⬅️ Modül](../modules/M06a_subquery_exists.md) · [Cevap dizini](README.md)
