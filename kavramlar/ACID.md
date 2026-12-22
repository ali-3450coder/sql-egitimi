---
id: ACID
title: "ACID"
type: kavram
tags:
  - acid
  - transaction
  - atomicity
  - isolation
  - durability
---

# ACID

> **Tanım:** Bir işlemin dört güvencesi: **A**tomicity (hep ya da hiç), **C**onsistency (kısıtlar korunur), **I**solation (eşzamanlı işlemler birbirini kontrollü görür), **D**urability (COMMIT edilen kaybolmaz).

## Nasıl çalışır

- **A** — PostgreSQL'de iptal edilen işlemin yazdığı satır sürümleri fiziksel olarak kalır ama işlem durum kaydında (`pg_xact`) *aborted* işaretlenir; hiçbir snapshot onları görmez. `ROLLBACK` bu yüzden ucuzdur.
- **C** — `PRIMARY KEY`, `FOREIGN KEY`, `CHECK`, `UNIQUE`, `EXCLUDE` ile **veritabanının** zorladığı kurallar. Uygulama koduyla korunan kural ACID'in C'si değildir.
- **I** — MVCC snapshot'ları + kilitler; ne kadar izolasyon olduğu seçilen seviyeye bağlıdır ([izolasyon seviyeleri](izolasyon_seviyeleri.md)).
- **D** — COMMIT dönmeden önce işlemin WAL kaydı diske `fsync` edilir ([WAL](WAL.md)).

## Örnek

```sql
BEGIN;
UPDATE hesap SET bakiye = bakiye - 100 WHERE id = 1;
UPDATE hesap SET bakiye = bakiye + 100 WHERE id = 2;  -- burada hata olursa...
COMMIT;                                               -- ...ilk UPDATE de geri alınır
```

## Yaygın hata

"Tek ifade olduğu için işleme gerek yok" ya da "ACID varsa yarış durumu olmaz" sanmak. ACID, `READ COMMITTED`'da **kayıp güncellemeyi** (lost update) önlemez; oku-hesapla-yaz desenleri için `SELECT ... FOR UPDATE`, atomik `UPDATE ... SET x = x - 1` ya da daha yüksek izolasyon gerekir.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13a — Transaction + ACID + İzolasyon Seviyeleri](../modules/M13a_transaction_acid_izolasyon.md)
- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)

## 🔗 İlgili Kavramlar

- `Transaction`
- [İzolasyon Seviyeleri](izolasyon_seviyeleri.md)
- [WAL (Write-Ahead Log)](WAL.md)
- [MVCC (Multi-Version Concurrency Control)](MVCC.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)