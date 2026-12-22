---
title: "Veritabanı İç Yapısı"
type: moc
tags:
  - moc
  - harita
---

# 🗺️ Veritabanı İç Yapısı

MVCC, VACUUM, WAL, kilitler — PostgreSQL'in motor odası.

---

## Modüller

### 🟠 [M13a — Transaction + ACID + İzolasyon Seviyeleri](../modules/M13a_transaction_acid_izolasyon.md)
> SERIALIZABLE iş kuralını garanti etmez: retry + doğru mantık BİRLİKTE gerekli. Write skew RR'nin tek boşluğu.

### 🔴 [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)
> Tez: PG bir satırı hiç yerinde güncellemez. Tek açık transaction tabloyu 19→116 MB şişirdi (6.1×). SELECT sayfayı İKİ kez yazar.

### 🔴 [M14 — Concurrency + Kilitler + Deadlock](../modules/M14_kilitler_deadlock.md)
> 64 hücreli çatışma matrisi ölçülerek türetildi. KUYRUK TUZAĞI: uyumlu SELECT bile bloke oldu. SKIP LOCKED ~4.7× hız farkı.

### 🔴 [M19 — Operasyon: Yedek, Geri Yükleme, İzleme, Güvenlik](../modules/M19_operasyon.md)
> Yedek ≠ geri yükleme: tatbikat ve parmak izi doğrulaması; tablo düzeyi geri yüklemede görünüm kayboldu. WAL arşivi, PITR, replikasyon, izleme sorguları.

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)