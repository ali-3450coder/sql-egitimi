---
title: "M10b — Cevap Anahtarı"
type: cevap
modul: "[[M10b_ozel_index_tipleri|M10b]]"
---

# M10b — Cevap Anahtarı

## Kontrol soruları

**S1.** `\d tablo`'da index'in **tipine** bak (`btree`) ve planın `Filter: (etiketler @> ...)` satırına: B-tree diziyi bütün olarak sıralar, `@>`/`&&` operatörlerini desteklemez → index aday bile olmaz. Düzeltme: `CREATE INDEX ON t USING gin (etiketler);` — planda `Bitmap Index Scan` + `Index Cond: (etiketler @> ...)` beklenir.

**S2.** Teşhis: `SELECT correlation FROM pg_stats WHERE tablename = 't' AND attname = 'ts';` Değer ±1'den uzaksa BRIN aralıkları geniştir ve hiçbir şeyi eleyemez (gece `UPDATE`'leri yeni sürümleri rastgele sayfalara yazıp sırayı bozar). Ayrıca özetlenmemiş aralıklar için `brin_summarize_new_values()`/autovacuum. Çözümler: (1) `UPDATE` deseni değiştirilemiyorsa BRIN yerine B-tree (daha büyük ama korelasyondan bağımsız); (2) toplu `UPDATE`'i yeni satır ekleme + eskiyi silme/arşivleme ile değiştirmek ya da tabloyu `ts`'ye göre bölümlemek (partitioning) — eski bölümler değişmez, korelasyon korunur.

**S3.** İki sorguyu da tek index'le karşılayan **`jsonb_ops`** (varsayılan) — `jsonb_path_ops` `?` operatörünü desteklemez. `jsonb_path_ops` daha küçük ve `@>`'de daha hızlıdır (Örnek 4'ün boyut/buffer karşılaştırması); iki index kurmak her yazmada iki GIN güncellemesi ve iki kat bakım demektir. Karar: tek `jsonb_ops`; `@>` çok sıcak ve `?` nadirse `jsonb_path_ops` + `?` için ifade index'i (`(j ? 'iptal_sebebi')` üzerinde kısmi B-tree) değerlendirilir.

**S4.** (a) içerme araması → `gin (ad gin_trgm_ops)` (`LIKE '%..%'`, `ILIKE`, `%` benzerlik); (b) en yakın 5 öneri → **sıralama** gerektirir, GIN sıralayamaz → `gist (ad gist_trgm_ops)` ile `ORDER BY ad <-> 'girdi' LIMIT 5`. Tek GiST trigram index'i ikisine de hizmet edebilir (GiST `LIKE` ve `%`'yi de destekler) ama içerme aramasında GIN'den yavaştır; iki index kurmak yazma maliyetini artırır. Planda (a) için `Bitmap Index Scan on ..._gin`, (b) için `Index Scan using ..._gist` + `Order By: (ad <-> ...)`.

**S5.** Olası nedenler: (1) **seçicilik düşük** — index çok satır döndürüyor, rastgele heap okumaları tam taramadan pahalı: `EXPLAIN (ANALYZE, BUFFERS)`'ta `rows` ve `Heap Blocks`/buffer sayısını Seq Scan'le karşılaştır; (2) **yanlış tahmin** — planner index'i az satır bekleyerek seçti: `rows=` vs `actual rows=` farkı, `pg_stats`; (3) **kayıplı index'te recheck** — GIN/BRIN/trigram sonuçlarının çoğu yeniden kontrolde atılıyor: `Rows Removed by Index Recheck` ve `Heap Blocks: lossy=`. (Bonus: soğuk önbellek — `read=` sayısı.)

**S6.** MySQL 8.4'te GIN/GiST/BRIN yoktur. `gin(etiketler)` → dizi yerine JSON dizisi + **multi-valued index** (`CREATE INDEX ... ((CAST(etiketler->'$' AS CHAR(32) ARRAY)))`, `MEMBER OF`/`JSON_CONTAINS`) ya da etiket tablosu (normalize, B-tree). `gin_trgm_ops` → `FULLTEXT` index (`MATCH ... AGAINST`) sözcük tabanlıdır; **keyfi alt dizgi** (`LIKE '%abc%'`) ve trigram **benzerlik/KNN** karşılığı yoktur — tamamen kaybedilir (dış arama motoru gerekir). `brin(ts)` → B-tree (daha büyük) ya da `ts`'ye göre partitioning; InnoDB clustered PK'yı `ts` ile başlatmak da aralık taramasını ucuzlatır.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m10b.sql` (pg_trgm ve btree_gist eklentileri gerekir).
- SV görevlerini §5 örnekleriyle eşle: B-tree'nin `@>`'yi desteklememesi (Örnek 1), `jsonb_ops` vs `jsonb_path_ops` (Örnek 4), GiST + `EXCLUDE` (Örnek 5), BRIN ve korelasyon (Örnek 6), trigram ve KNN (Örnek 7–8).
- **SV4 / §11 mini proje:** doğrulanmış çözüm §11'de (`test_m10b_proje`): A1 `gin (etiketler)`, A2 `gin (ozellikler jsonb_path_ops)`, A3 `gin (aciklama gin_trgm_ops)`, A4 `brin (eklenme_tarihi)` (tablo bu sütuna göre sıralı), A5 `gist (ad gist_trgm_ops)`. Her index için boyut ve yazma bedelini raporla.

[⬅️ Modül](../modules/M10b_ozel_index_tipleri.md) · [Cevap dizini](README.md)
