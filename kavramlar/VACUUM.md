---
id: VACUUM
title: "VACUUM"
type: kavram
tags:
  - vacuum
  - ölü-tuple
  - şişme
  - bakım
  - postgresql
---

# VACUUM

> **Tanım:** PostgreSQL'in bakım komutu: ölü satır sürümlerinin alanını yeniden kullanıma açar, visibility map'i ve boş alan haritasını günceller, eski işlem kimliklerini **dondurarak** sarma (wraparound) riskini önler. `autovacuum` bunu otomatik yapar.

## Nasıl çalışır

- **Düz `VACUUM`:** `SHARE UPDATE EXCLUSIVE` kilidi alır — okuma ve yazmalarla **eşzamanlı** çalışır. Alanı işletim sistemine genelde geri vermez, aynı tabloda yeniden kullanılabilir yapar.
- **`VACUUM FULL`:** tabloyu yeni bir dosyaya yeniden yazar ve küçültür; süresince `ACCESS EXCLUSIVE` kilit alır (okumalar da bekler) ve geçici olarak ek disk ister.
- **`VACUUM (ANALYZE)`:** temizlik + planner istatistiklerinin tazelenmesi.
- Ölü sürüm, xmin ufkundan yeniyse temizlenemez ([Sisma](Sisma.md)).
- Not: `CONCURRENTLY` VACUUM'un değil, `CREATE INDEX` / `REINDEX` / `REFRESH MATERIALIZED VIEW`'in seçeneğidir.

## Örnek

```sql
VACUUM (VERBOSE, ANALYZE) siparis;
SELECT relname, n_dead_tup, last_vacuum, last_autovacuum
FROM pg_stat_user_tables WHERE relname = 'siparis';
```

## Yaygın hata

Autovacuum'u "performans için" kapatmak: ölü satırlar birikir, index-only scan'ler bozulur ve en sonunda sarma koruması için zorunlu (ve agresif) vacuum gelir. Doğrusu, yoğun tablolarda autovacuum'u tablo bazında **daha sık** çalışacak şekilde ayarlamaktır.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
- [M15a — View + Materialized View](../modules/M15a_view_materialized_view.md)
- [M17 — Performans Tuning](../modules/M17_performans_tuning.md)

## 🔗 İlgili Kavramlar

- [MVCC (Multi-Version Concurrency Control)](MVCC.md)
- [Şişme (Bloat)](Sisma.md)
- `autovacuum`
- `visibility_map`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)