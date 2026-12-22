---
id: WAL
title: "WAL (Write-Ahead Log)"
type: kavram
tags:
  - wal
  - write-ahead-log
  - durability
  - acid
  - postgresql
---

# WAL (Write-Ahead Log)

> **Tanım:** Write-Ahead Log: her değişiklik veri dosyalarından **önce** sıralı bir günlüğe yazılır. Çökmeden sonra veritabanı WAL'ı yeniden oynatarak tutarlı duruma döner; ACID'in **D**'si ve replikasyon buradan gelir.

## Nasıl çalışır

- `COMMIT` dönmeden önce işlemin WAL kayıtları diske `fsync` edilir (`synchronous_commit = on`). Veri sayfaları ise daha sonra checkpoint/arka plan yazıcısı tarafından yazılır.
- `synchronous_commit = off`: COMMIT, WAL diske inmeden döner. Çökmede **son birkaç yüz milisaniyelik** commit kaybolabilir (en fazla ≈ 3 × `wal_writer_delay`), ama veritabanı **bozulmaz**. Oturum veya işlem bazında açılabilir.
- `fsync = off` bambaşkadır: çökmede veritabanı **bozulabilir**; üretimde asla.
- Akış replikasyonu ve PITR (zaman noktasına geri dönüş) WAL kayıtlarının başka yere gönderilmesi/arşivlenmesidir.

## Örnek

```sql
BEGIN;
SET LOCAL synchronous_commit = off;   -- yalnız bu işlem: kaybı kabul edilebilir log verisi
INSERT INTO tiklama_log SELECT ... ;
COMMIT;
```

## Yaygın hata

Toplu yükleme yavaş diye sunucu genelinde `fsync = off` yapmak. Kayıp toleransı olan veride işlem bazında `synchronous_commit = off` yeterlidir ve bozulma riski taşımaz.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)

## 🔗 İlgili Kavramlar

- [MVCC (Multi-Version Concurrency Control)](MVCC.md)
- `synchronous_commit`
- [ACID](ACID.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)