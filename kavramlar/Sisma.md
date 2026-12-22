---
id: Sisma
title: "Şişme (Bloat)"
type: kavram
tags:
  - şişme
  - bloat
  - dead-tuple
  - vacuum
  - mvcc
---

# Şişme (Bloat)

> **Tanım:** Şişme (bloat): `UPDATE`/`DELETE` sonrası ölü satır sürümlerinin ve index girdilerinin yer kaplamaya devam etmesi. Tablo ve index'ler gerçek veriden çok daha büyük hâle gelir.

## Nasıl çalışır

- MVCC gereği eski sürümler, onları görebilecek bir işlem kaldığı sürece silinemez. Bu sınır **xmin ufku**dur.
- Ufku geride tutanlar: uzun açık işlemler (özellikle `idle in transaction`), unutulmuş hazırlanmış işlemler (`pg_prepared_xacts`), kullanılmayan replication slot'ları, uzun sorgular çalışan standby'lar (`hot_standby_feedback`).
- Düz `VACUUM` ölü alanı **yeniden kullanıma** açar ama dosyayı genelde küçültmez (yalnız sondaki boş sayfaları keser). `VACUUM FULL` tabloyu yeniden yazar ve küçültür, ama süresince `ACCESS EXCLUSIVE` kilit alır.

## Örnek

```sql
SELECT relname, n_live_tup, n_dead_tup, last_autovacuum
FROM pg_stat_user_tables ORDER BY n_dead_tup DESC LIMIT 5;
SELECT pid, state, xact_start FROM pg_stat_activity
WHERE state = 'idle in transaction' ORDER BY xact_start;
```

## Yaygın hata

Şişmeyi gidermek için üretimde `VACUUM FULL` çalıştırmak (tablo kilitlenir) ama asıl nedeni — saatlerdir açık kalan bir işlemi — bulmamak. Önce ufku tutan işlemi bul; `idle_in_transaction_session_timeout` ile tekrarını önle.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](../modules/CMP02_izolasyon_mvcc_farklari.md)

## 🔗 İlgili Kavramlar

- [MVCC (Multi-Version Concurrency Control)](MVCC.md)
- [VACUUM](VACUUM.md)
- [HOT Update (Heap Only Tuple)](HOT_Update.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)