---
id: Snapshot
title: "Snapshot (Anlık Görüntü)"
type: kavram
tags:
  - snapshot
  - mvcc
  - izolasyon
  - postgresql
---

# Snapshot (Anlık Görüntü)

> **Tanım:** Bir işlemin veya ifadenin "hangi işlemlerin sonuçlarını görüyorum" kaydı. PostgreSQL'de `xmin:xmax:xip_list` ile tanımlanır; **ne zaman** alındığı izolasyon seviyesine bağlıdır.

## Nasıl çalışır

- `xmin`: hâlâ aktif olan en eski işlem; ondan küçük her işlem bitmiştir. `xmax`: henüz başlamamış ilk işlem numarası; ≥ olanlar görünmez. `xip_list`: snapshot anında aktif olan işlemler (görünmez).
- **READ COMMITTED:** her **ifadenin** başında yeni snapshot alınır — aynı işlem içinde iki `SELECT` farklı sonuç görebilir.
- **REPEATABLE READ / SERIALIZABLE:** snapshot işlemin **ilk ifadesinde** alınır (`BEGIN` anında değil) ve işlem boyunca aynı kalır. PostgreSQL'de bu, RR seviyesinde phantom okumaları da önler.

## Örnek

```sql
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT pg_current_snapshot();   -- ör. 812:815:812,813
SELECT count(*) FROM siparis;   -- bu sayı işlem bitene kadar değişmez
COMMIT;
```

## Yaygın hata

Snapshot'ın `BEGIN` anında alındığını sanmak: `BEGIN ISOLATION LEVEL REPEATABLE READ;` yazıp bekledikten sonraki ilk sorgu, o bekleme sırasında commit edilen değişiklikleri **görür**.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13a — Transaction + ACID + İzolasyon Seviyeleri](../modules/M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](../modules/CMP02_izolasyon_mvcc_farklari.md)

## 🔗 İlgili Kavramlar

- [MVCC (Multi-Version Concurrency Control)](MVCC.md)
- [İzolasyon Seviyeleri](izolasyon_seviyeleri.md)
- [xmin / xmax](xmin_xmax.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)