---
id: izolasyon_seviyeleri
title: "İzolasyon Seviyeleri"
type: kavram
tags:
  - izolasyon
  - acid
  - transaction
  - read-committed
  - repeatable-read
  - serializable
---

# İzolasyon Seviyeleri

> **Tanım:** SQL standardının dört seviyesi: READ UNCOMMITTED, READ COMMITTED, REPEATABLE READ, SERIALIZABLE. Her seviye bazı anomalileri yasaklar. PostgreSQL varsayılanı **READ COMMITTED**, MySQL InnoDB'ninki **REPEATABLE READ**.

## Nasıl çalışır

- **PostgreSQL'de READ UNCOMMITTED** READ COMMITTED gibi davranır: kirli okuma hiç yoktur.
- **READ COMMITTED:** her ifade yeni snapshot görür; tekrarlanamayan okuma ve phantom olabilir. Eşzamanlı güncellenmiş satırı güncellerken en son sürüm üzerinde yeniden değerlendirir.
- **REPEATABLE READ (PG):** işlem boyunca tek snapshot (snapshot isolation) — phantom da görülmez. Başkasının commit ettiği bir satırı güncellemeye çalışırsan `40001 could not serialize access` alırsın. *Write skew* hâlâ mümkündür.
- **SERIALIZABLE (PG):** SSI; işlemler bir seri sırayla çalışmış gibi sonuç vermezse biri `40001` ile iptal edilir.
- MySQL InnoDB'nin REPEATABLE READ'i farklı çalışır: düz `SELECT` tutarlı snapshot okur, ama kilitli okumalar ve `UPDATE` **en güncel** sürümü görür ve next-key kilitleri kullanır.

## Örnek

```sql
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT sum(bakiye) FROM hesap WHERE sahip = 'ali';
UPDATE hesap SET bakiye = bakiye - 100 WHERE id = 1;
COMMIT;   -- 40001 dönebilir → uygulama tüm işlemi yeniden denemeli
```

## Yaygın hata

Yüksek izolasyon seviyesi seçip `40001` için **yeniden deneme** döngüsü yazmamak. REPEATABLE READ ve SERIALIZABLE'da serileştirme hatası bir hata değil, protokolün parçasıdır.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13a — Transaction + ACID + İzolasyon Seviyeleri](../modules/M13a_transaction_acid_izolasyon.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](../modules/CMP02_izolasyon_mvcc_farklari.md)

## 🔗 İlgili Kavramlar

- [Snapshot (Anlık Görüntü)](Snapshot.md)
- `dirty_read`
- `write_skew`
- `SSI`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)