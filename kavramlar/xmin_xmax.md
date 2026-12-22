---
id: xmin_xmax
title: "xmin / xmax"
type: kavram
tags:
  - xmin
  - xmax
  - tuple
  - mvcc
  - internals
---

# xmin / xmax

> **Tanım:** Her satır sürümünün başlığında iki işlem kimliği vardır: `xmin` (bu sürümü yazan işlem) ve `xmax` (bu sürümü silen, güncelleyen **veya kilitleyen** işlem; yoksa 0).

## Nasıl çalışır

- Bir sürüm, snapshot için şu durumda görünürdür: `xmin` commit etmiş ve snapshot'a göre görünür **ve** `xmax` ya boş, ya iptal edilmiş, ya da snapshot'a göre henüz görünmeyen bir işlem.
- `UPDATE`: eski sürümün `xmax`'ına güncelleyen işlem yazılır, yeni sürümün `xmin`'i aynı işlemdir; eski sürümün `ctid`'i yenisini gösterir.
- `SELECT ... FOR UPDATE/SHARE` da `xmax`'a yazar (satır kilidi), satır silinmiş olmaz — `xmax ≠ 0` her zaman "silindi" demek değildir.
- *Hint bit*'ler commit/abort durumunu satırın üzerine önbelleğe alır; bu yüzden ilk okuma bir sayfayı "kirletebilir".

## Örnek

```sql
BEGIN;
SELECT xmin, xmax, * FROM hesap WHERE id = 1;   -- xmax = 0
SELECT * FROM hesap WHERE id = 1 FOR UPDATE;
SELECT xmin, xmax, * FROM hesap WHERE id = 1;   -- xmax = bu işlemin kimliği (kilit)
ROLLBACK;
```

## Yaygın hata

`xmax` değeri dolu diye satırın silinmiş olduğu sonucuna varmak; ya da `xmin`'i bir zaman damgası gibi kullanıp sıralama yapmak (işlem kimlikleri sarılır ve başlama sırası commit sırası değildir).

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)

## 🔗 İlgili Kavramlar

- [MVCC (Multi-Version Concurrency Control)](MVCC.md)
- [Snapshot (Anlık Görüntü)](Snapshot.md)
- `ctid`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)