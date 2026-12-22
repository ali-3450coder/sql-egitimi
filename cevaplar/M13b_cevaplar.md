---
title: "M13b — Cevap Anahtarı"
type: cevap
modul: "[[M13b_mvcc_icten_disa|M13b]]"
---

# M13b — Cevap Anahtarı

## Kontrol soruları

**S1.** Ölü satır yok (VACUUM onları temizlemiş) ama alanın %78'i **boş**: geçmişte büyük bir silme/güncelleme dalgası oldu, düz `VACUUM` alanı yeniden kullanıma açtı ama dosyayı küçültmedi (yalnız sondaki boş sayfaları keser; Örnek 11–12). Tablo yeniden büyüyecekse bu alan zaten kullanılacak — bir şey yapma. Diski geri istiyorsan: bakım penceresinde `VACUUM FULL` (`ACCESS EXCLUSIVE`, tablo boyutu kadar ek disk) ya da kesintisiz yeniden yazan `pg_repack` (eklenti). Ardından silme desenini (ör. bölümleme + `DROP PARTITION`) gözden geçir.

**S2.** Tuzaklı soru: **ikisi de** (neredeyse) yazmaz. Hint bit'leri ilk okuyan yazar (Örnek 3) — ama burada ilk okuyan `VACUUM`'dur: satırların görünürlüğünü kontrol ederken hint bit'leri yazar ve sayfaları all-visible işaretler. A da B de sayfaları hazır bulur. A'nın yazdığı durum, **VACUUM'suz** yeni yüklenmiş/değiştirilmiş tablodur: commit'ten sonraki ilk `SELECT` her sayfayı kirletir, ikincisi kirletmez. Ölçüm: her sorgudan sonra `EXPLAIN (ANALYZE, BUFFERS)`'taki `dirtied=` sayısı ya da
```sql
SELECT count(*) FROM pg_buffercache WHERE relfilenode = pg_relation_filenode('buyuk') AND isdirty;
```
(VACUUM'dan sonra A ve B'de 0; VACUUM'suz senaryoda A'da sayfa sayısı kadar, B'de 0.)

**S3.** `Heap Fetches` index'in bozuk olduğunu değil, **visibility map'in güncel olmadığını** gösterir: sayfalar all-visible işaretli değil, her girdi için heap'e gidiliyor. `REINDEX` bunu değiştirmez. Doğru komut: `VACUUM tablo;` (ve sık güncellenen tablolarda autovacuum'u o tablo için daha sık çalışacak şekilde ayarlamak: `ALTER TABLE ... SET (autovacuum_vacuum_scale_factor = 0.02)`).

**S4.** (a) 3.5 milyon ölü sürüm **silinemiyor**: daha eski bir snapshot onları hâlâ görebilir — xmin ufku geride. (b) Ufku tutanı bul:
```sql
SELECT pid, state, xact_start, backend_xmin FROM pg_stat_activity WHERE backend_xmin IS NOT NULL ORDER BY age(backend_xmin) DESC;
SELECT slot_name, xmin, catalog_xmin FROM pg_replication_slots;
SELECT gid, prepared FROM pg_prepared_xacts;
```
(c) Ufku tutan işlemi sonlandır (`pg_terminate_backend`), kullanılmayan slotu düşür, yetim hazırlanmış işlemi `ROLLBACK PREPARED` et; sonra `VACUUM`. Tekrarını önle: `idle_in_transaction_session_timeout`, slot izleme.

**S5.** Büyük olasılıkla güncellenen sütun **index'li**: index'li bir sütunu değiştiren `UPDATE` HOT olamaz (PG 16+'da BRIN gibi özetleyen index'ler hariç). Ayrıca `fillfactor` yalnız **yeni yazılan** sayfalara uygulanır — mevcut sayfalar dolu kalır (`ALTER TABLE` sonrası `VACUUM FULL`/yeniden yazma gerekir). Doğrulama: `SELECT indexdef FROM pg_indexes WHERE tablename = '...'` ile güncellenen sütunun index'lerde olup olmadığını kontrol et; `pageinspect` ile sayfa boş alanına bak (`heap_page_items`, `lower/upper`); `n_tup_hot_upd` değişimini sütunu değiştirmeyen bir `UPDATE` ile karşılaştır.

**S6.** InnoDB eski sürümleri tablo dosyasında değil **undo log**'da tutar; şişme orada görünür. Metrik: `SHOW ENGINE INNODB STATUS` → `History list length` (temizlenmemiş undo kayıtları) ve `information_schema.INNODB_METRICS`'teki `trx_rseg_history_len`; undo tablespace dosya boyutları. Uzun açık bir işlem altında history list length'in büyüdüğünü göster — MVCC bedeli ortadan kalkmamış, başka yere taşınmıştır (purge thread bu borcu öder). Ayrıca InnoDB tablolarında silme sonrası boş alan da `OPTIMIZE TABLE`'a kadar geri verilmez.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m13b.sql` (pageinspect, pgstattuple, pg_buffercache: contrib).
- Her SV'de üç kaynağı birlikte oku: `heap_page_items` (sayfa içi gerçek), `pg_stat_user_tables` (sayaçlar — gecikmeli ve yaklaşık), `pgstattuple` (tam tarama ile ölçülen gerçek). Örnek 7'deki gibi sayaç ile gerçek farklıysa nedenini (pruning) yaz.
- SV4: şişmenin kök nedenini üç daldan (uzun işlem / yetersiz autovacuum / büyük toplu silme) hangisi olduğunu kanıtla; müdahaleyi dala göre seç (§10.1).

[⬅️ Modül](../modules/M13b_mvcc_icten_disa.md) · [Cevap dizini](README.md)
