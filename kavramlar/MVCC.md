---
id: MVCC
title: "MVCC (Multi-Version Concurrency Control)"
type: kavram
tags:
  - mvcc
  - xmin
  - xmax
  - postgresql
  - internals
---

# MVCC (Multi-Version Concurrency Control)

> **Tanım:** Çok sürümlü eşzamanlılık denetimi: PostgreSQL bir satırı yerinde değiştirmez; `UPDATE` yeni bir **sürüm** yazar, eskisini "silindi" işaretler. Her işlem, snapshot'ına göre doğru sürümü görür.

## Nasıl çalışır

- Her satır sürümü `xmin` (yazan işlem) ve `xmax` (silen/güncelleyen işlem) taşır ([xmin xmax](xmin_xmax.md)).
- Okuyucu, [Snapshot](Snapshot.md)'ına göre hangi sürümün görünür olduğuna karar verir; bu yüzden **okuyucular yazanları, yazanlar okuyucuları beklemez**. İki yazar aynı satır için yine kilitle bekler.
- `ROLLBACK` ucuzdur: yazılan sürümler yerinde kalır, işlem *aborted* işaretlenir.
- Bedeli: ölü sürümler birikir ([Sisma](Sisma.md)) ve [VACUUM](VACUUM.md) ile temizlenmeleri gerekir.

## Örnek

```sql
CREATE TABLE t (id int, v int); INSERT INTO t VALUES (1, 10);
SELECT ctid, xmin, xmax, * FROM t;   -- (0,1)
UPDATE t SET v = 11;
SELECT ctid, xmin, xmax, * FROM t;   -- (0,2): yeni sürüm, yeni adres
```

## Yaygın hata

`UPDATE`'i "yerinde değişiklik" sanmak ve sık güncellenen tabloda autovacuum'u kapatmak ya da uzun açık işlemleri önemsememek: ölü sürümler temizlenemez, tablo ve index'ler şişer.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)
- [M14 — Concurrency + Kilitler + Deadlock](../modules/M14_kilitler_deadlock.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](../modules/CMP02_izolasyon_mvcc_farklari.md)

## 🔗 İlgili Kavramlar

- [xmin / xmax](xmin_xmax.md)
- [VACUUM](VACUUM.md)
- [Snapshot (Anlık Görüntü)](Snapshot.md)
- [WAL (Write-Ahead Log)](WAL.md)
- [Şişme (Bloat)](Sisma.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)