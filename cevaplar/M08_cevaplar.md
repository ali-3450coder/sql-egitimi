---
title: "M08 — Cevap Anahtarı"
type: cevap
modul: "[[M08_normalizasyon|M08]]"
---

# M08 — Cevap Anahtarı

## Kontrol soruları

**1.** `departman → departman_binasi` FD'si var ama `departman` anahtar değil: anahtar olmayan bir sütun başka bir anahtar olmayan sütuna bağlı → **3NF ihlali** (geçişli bağımlılık `id → departman → bina`). Anomali sınıfı: **güncelleme anomalisi** (binayı bir satırda değiştirip diğerlerinde unutmak tutarsızlık üretir); ayrıca ekleme (çalışansız departman kaydedilemez) ve silme (son çalışan silinince bina bilgisi kaybolur). Düzeltme: `departman(ad PK, bina)` ve `calisan(id, departman REFERENCES departman)`.

**2.** Her `X` değeri için tek bir `Y` değeri olmalı:
```sql
SELECT x FROM t GROUP BY x HAVING count(DISTINCT y) > 1;   -- 0 satır → FD bu veride sağlanıyor
```
(Not: bu, FD'nin **mevcut veride** sağlandığını gösterir; kural olarak garanti etmek için şema gerekir.)

**3.** Ayrıştırma **kayıplı**: parçaları join'lediğinde orijinalde olmayan 2 sahte satır (ya da orijinalde olup kaybolan satırlar) çıkıyor. Ortak sütun parçalardan birinde **anahtar değil**; kayıpsız ayrıştırmada ortak sütun(lar) en az bir parçanın süper anahtarı olmalıdır.

**4.** BCNF ayrıştırması bazı FD'leri tek bir tabloda bırakmayabilir → **bağımlılık korunumu** kaybedilir: o kuralı artık tek tablo kısıtıyla (`UNIQUE`/`PK`) değil, tablolar arası denetimle (trigger, sorgu) zorlamak gerekir. Kuralı veritabanında ucuzca zorlamak önemliyse 3NF'te durmak haklıdır (§5 Örnek 5).

**5.** Sipariş tutarı **o andaki** fiyat ve indirimlerle sabitlenmesi gereken tarihsel bir değerdir ve her raporda kalemleri toplamak yerine okunması ucuzdur. Bedeli: kalemlerle tutarsız olabilir. Ödeme yolu: kalem değişikliklerinde trigger ile güncellemek ya da düzenli tutarlılık denetimi (`toplam_tutar <> sum(miktar*birim_fiyat)` sorgusu) çalıştırmak (§9.2; mekanizma [M15b](../modules/M15b_trigger_plpgsql.md)).

## Laboratuvar çözüm notları

- Her ayrıştırmayı **iki testle** doğrula: (1) FD testi (Soru 2'deki `HAVING count(DISTINCT ...) > 1` sorgusu), (2) kayıpsızlık testi — parçaları join'leyip orijinalle `EXCEPT ALL` iki yönde 0 satır.
- Normal form iddiasını FD listesiyle gerekçelendir: anahtar(lar)ı yaz, her FD'nin sol tarafının süper anahtar olup olmadığını kontrol et.
- Denormalizasyon kararı verdiysen bedelini (tutarlılık mekanizması) ve kazancını (ölçülmüş okuma süresi) birlikte yaz.

[⬅️ Modül](../modules/M08_normalizasyon.md) · [Cevap dizini](README.md)
