---
title: "M10a — Cevap Anahtarı"
type: cevap
modul: "[[M10a_btree_secim_stratejisi|M10a]]"
---

# M10a — Cevap Anahtarı

## Kontrol soruları

**S1.** `Heap Blocks: exact=6370` ≈ tablonun 6400 sayfasının neredeyse tamamı: eşleşen satırlar **tüm sayfalara dağılmış**. Index hangi satırları bulacağını söyler ama yine de hemen her sayfa okunur; kazanç küçüktür. Seçenekler: sorgunun ihtiyaç duyduğu sütunları index'e koyup heap'i atlamak (`INCLUDE` → Index Only Scan, `VACUUM` ile visibility map), tabloyu o sütuna göre fiziksel sıralamak (`CLUSTER`, bakım bedeliyle) ya da seçiciliği artırmak. Bazen doğru cevap: bu sorgu için index'in değeri yoktur.

**S2.** (1) Önde gelen sütun `durum` sorguda yok → index'in sırası `musteri_id`'ye göre değil, önce `durum`'a göre; `musteri_id = 500` aralığı index'te tek bir bölge değildir. (2) `ORDER BY tarih DESC LIMIT 20` için sıralama da index'ten gelmeli. Düzeltme:
```sql
CREATE INDEX ON siparis (musteri_id, tarih DESC);   -- eşitlik sütunu önce, sıralama sütunu sonra
```
(`tarih` B-tree'de iki yönde de okunabildiği için `DESC` zorunlu değildir; birden çok sıralama sütununun yönleri farklıysa önemlidir.)

**S3.** `(a, b)` index'i `a` üzerindeki her aramaya hizmet eder; `(a)` genelde gereksizdir. Ama silmeden önce: `(a)` UNIQUE/PK/FK desteği mi, kısmi/ifade index'i mi, ve `(a)` daha küçük olduğu için bazı sorgularda tercih ediliyor mu? Kontrol: `EXPLAIN` ile kritik sorgular `(a)` olmadan `(a, b)`'yi seçiyor mu (bir işlem içinde `DROP INDEX` + `EXPLAIN` + `ROLLBACK`). `pg_stat_user_indexes.idx_scan` yetmez: sayaç yalnız o sunucudaki, son sıfırlamadan bu yana kullanımı gösterir — replika'daki okumalar, ayda bir çalışan raporlar ve kısıt desteği orada görünmez.

**S4.** InnoDB'de ikincil index girdisi **PK değerini** taşır: `SELECT tutar, id` tamamen index'ten karşılanır (covering). PostgreSQL'de index girdisi satırın fiziksel adresini (`ctid`) taşır; `id` için her eşleşmede heap okunur. Kapatma:
```sql
CREATE INDEX ix_tutar_inc ON siparis (tutar) INCLUDE (id);
VACUUM siparis;   -- visibility map → Index Only Scan, Heap Fetches: 0
```

**S5.** "%10" sabit bir eşik değildir. (a) Seçiciliği kademeli artırarak (`tutar < N`) planın Index/Bitmap Scan'den Seq Scan'e döndüğü noktayı ölç — bu tezgâhta %38–40 civarı; (b) eşik `random_page_cost`'a (ve `effective_cache_size`'a) bağlıdır: `SET random_page_cost = 1.1` ile aynı ölçümü tekrarla, eşik kayar. Index'in değeri "kaç satır döndürdüğü"ne değil, sorgu karışımına ve bu maliyet parametrelerine bağlıdır.

**S6.** Plan:
1. Oturum: `SET lock_timeout = '3s'; SET statement_timeout = 0; SET maintenance_work_mem = '1GB';` (kilit alamazsa beklemeden vazgeç).
2. `CREATE INDEX CONCURRENTLY ix ON t (...);` — `SHARE UPDATE EXCLUSIVE` alır: okuma **ve** yazmalar devam eder; tabloyu iki kez tarar ve önceden başlamış işlemleri bekler (normal `CREATE INDEX`'ten 2–3× uzun sürer).
3. Başarısız olursa index `INVALID` kalır ve yazma maliyeti getirmeye devam eder: `SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid;` → `DROP INDEX CONCURRENTLY ix;` ve yeniden dene.
4. Sonra `ANALYZE t;` ve hedef sorguların planını doğrula.
`CONCURRENTLY` bir işlem bloğu içinde çalışamaz.

## Laboratuvar çözüm notları

- SV1–SV3 §5 örneklerinin yeniden üretimidir (index yüksekliği, seçicilik eşiği, covering index, kısmi index); doğrulanmış sayılar örneklerdedir. Ölçümleri `SET jit = off` ve üçer koşumla al.
- **SV4 / §11 mini proje:** doğrulanmış çözüm modülün §11'indedir (`test_m10_proje`): S1 için `(musteri_id, tarih DESC)`, S2 için kısmi `(tarih) WHERE durum = 'beklemede'`, S3 için `(tarih) INCLUDE (tutar)`, S4 PK ile karşılanır. Her index için okuma kazancını **ve** yazma bedelini (§9.4) birlikte raporla.

[⬅️ Modül](../modules/M10a_btree_secim_stratejisi.md) · [Cevap dizini](README.md)
