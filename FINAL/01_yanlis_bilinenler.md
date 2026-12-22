---
title: "FINAL — Yaygın yanılgılar"
type: final
---

# 30 yaygın yanılgı

Her satır: yanılgı → gerçek → kanıtın olduğu modül. Önce sağ sütunları kapat ve her yanılgıyı **neden** yanlış olduğunu söyleyerek çürüt.

## Sorgu semantiği

| # | Yanılgı | Gerçek | Kanıt |
|---|---|---|---|
| 1 | `WHERE x <> 5` NULL olan satırları da getirir. | `NULL <> 5` bilinmeyendir; `WHERE` yalnız doğruyu geçirir. NULL'ları istiyorsan `IS DISTINCT FROM` ya da `OR x IS NULL`. | [M02](../modules/M02_select_temelleri.md) |
| 2 | `NOT IN (alt sorgu)` ile `NOT EXISTS` aynıdır. | Alt sorgu tek bir NULL döndürürse `NOT IN` **hiç satır** döndürmez. Fixture verisinde: `NOT IN` 0 satır, `NOT EXISTS` 1 satır (G1). | [M06a](../modules/M06a_subquery_exists.md) · [kart](../kavramlar/NOT_IN_Tuzagi.md) |
| 3 | `ORDER BY` olmadan sonuç ekleme sırasıyla gelir. | Sıra tanımsızdır; plan değişince (paralel tarama, index, VACUUM sonrası) değişir. `LIMIT`/sayfalama için benzersiz bir sıralama anahtarı şart. | [M02](../modules/M02_select_temelleri.md) |
| 4 | `ORDER BY ... LIMIT` eşitlikte hep aynı satırı seçer. | Eşit değerlerde seçim tanımsızdır. Sıralamaya benzersiz bir sütun (ör. `id`) ekle. | [M02](../modules/M02_select_temelleri.md) · [M12](../modules/M12_window_functions.md) |
| 5 | `count(sutun)` ile `count(*)` aynıdır. | `count(sutun)` NULL'ları saymaz. `avg` de NULL'ları atlar: payda değişir. | [M05](../modules/M05_aggregate_group_by.md) |
| 6 | JOIN'den sonra `sum()` doğrudur. | Bire-çok JOIN satırları çoğaltır (fan-out). Fixture: sipariş toplamı 313 300, kalemlerle JOIN sonrası 356 600. Önce topla, sonra birleştir. | [M03](../modules/M03_join_turleri.md) · [M05](../modules/M05_aggregate_group_by.md) |
| 7 | `LEFT JOIN` + sağ tabloda `WHERE` filtresi hâlâ LEFT JOIN'dir. | `WHERE sag.kolon = ...` eşleşmeyen (NULL) satırları atar; sorgu fiilen INNER JOIN olur. Filtreyi `ON`'a taşı. | [M03](../modules/M03_join_turleri.md) |
| 8 | `UNION` iki sonucu yan yana ekler. | `UNION` tekrarları atar (gizli DISTINCT, sıralama/hash maliyeti). Tekrar istemiyorsan bile niyetin buysa `UNION ALL`. | [M06b](../modules/M06b_set_lateral.md) |
| 9 | Window function'ın varsayılan çerçevesi tüm bölümdür. | `ORDER BY` varsa varsayılan `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`: `last_value` "son" değeri değil mevcut satırı verir; eşitlikler birlikte gelir. | [M12](../modules/M12_window_functions.md) |
| 10 | CTE her zaman bir kez hesaplanır ve optimizasyon sınırıdır. | PG 12+ yan etkisiz ve tek kullanılan CTE'yi satır içine alır; bariyer istiyorsan `MATERIALIZED`. | [M07](../modules/M07_cte.md) |

## Modelleme ve bütünlük

| # | Yanılgı | Gerçek | Kanıt |
|---|---|---|---|
| 11 | `CHECK (tutar > 0)` NULL tutarı engeller. | CHECK bilinmeyeni geçirir. `NOT NULL` ayrıca gerekir. | [M09](../modules/M09_veri_butunlugu.md) |
| 12 | Uygulama "önce kontrol et, sonra ekle" yaparsa tekrar olmaz. | İki istek aynı anda "yok" görür (TOCTOU). Tek doğru: UNIQUE kısıt + `ON CONFLICT`. | [M09](../modules/M09_veri_butunlugu.md) · [M09b](../modules/M09b_upsert_merge_json.md) |
| 13 | FK sütununa PK gibi otomatik index gelir. | PostgreSQL FK'nın **referans veren** tarafına index açmaz; ebeveyn silme/güncellemede çocuk tablo taranır. | [M09](../modules/M09_veri_butunlugu.md) |
| 14 | Normalizasyon her zaman yavaşlatır, denormalizasyon hızlandırır. | Denorm okumayı hızlandırabilir ama yazmayı ve tutarlılığı vergilendirir. Ölçmeden karar verme. | [M08](../modules/M08_normalizasyon.md) · [M17](../modules/M17_performans_tuning.md) |
| 15 | BCNF'deki bir tablo artık tekrar içermez. | Çok-değerli bağımlılıklar (4NF) ve birleştirme bağımlılıkları (5NF) BCNF'de kalabilir; yanlış ayrıştırma sahte satır üretir. | [M08b](../modules/M08b_er_tasarim_migration.md) |
| 16 | `float` para için yeterince hassastır. | İkili kayan nokta 0.1'i tam temsil etmez. Para: `numeric`. | [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) |
| 17 | `timestamp` ve `timestamptz` aynı şeyi saklar. | `timestamptz` bir anı saklar ve oturum saat dilimine göre gösterir; `timestamp` saat dilimsiz bir duvar saatidir. Olay anları için `timestamptz`. | [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) · [CAPSTONE ADR-005](../CAPSTONE/cozum/README.md) |
| 18 | `ADD COLUMN` büyük tabloda hep tabloyu yeniden yazar. | Sabit varsayılanla yeniden yazmaz (PG 11+); volatile varsayılan (`random()`) ya da tip değişikliği yeniden yazar. | [M08b](../modules/M08b_er_tasarim_migration.md) |

## Performans

| # | Yanılgı | Gerçek | Kanıt |
|---|---|---|---|
| 19 | Index her zaman hızlandırır. | Düşük seçicilikte Seq Scan kazanır; her index her yazmayı yavaşlatır (4 index → INSERT ~11×). | [M10a](../modules/M10a_btree_secim_stratejisi.md) · [M17](../modules/M17_performans_tuning.md) |
| 20 | Index %5–10 seçicilik altında kullanılır. | Eşik tablonun fiziksel düzenine ve maliyet ayarlarına bağlıdır; ölçülen devrilme bu veride ~%38–40. Satır yüzdesi ≠ sayfa yüzdesi. | [M10a](../modules/M10a_btree_secim_stratejisi.md) |
| 21 | `LIKE '%kelime%'` index kullanamaz. | B-tree kullanamaz; `pg_trgm` GIN index'i kullanabilir. | [M10b](../modules/M10b_ozel_index_tipleri.md) |
| 22 | `WHERE date_trunc('month', tarih) = ...` tarih index'ini kullanır. | Fonksiyon içindeki sütun sargable değildir; aralığa çevir (~20×). | [M17](../modules/M17_performans_tuning.md) Örnek 8 |
| 23 | Planner'ın tahmini yanlışsa `enable_*` ile düzeltilir. | Bayrak belirtiyi bastırır. Neden çoğunlukla istatistiktir: `ANALYZE`, `CREATE STATISTICS` (tahmin 3 → 246, gerçek 247). | [M04b](../modules/M04b_planner_secimi.md) · [M17](../modules/M17_performans_tuning.md) Örnek 9 |
| 24 | `EXPLAIN` sorguyu çalıştırmaz, `EXPLAIN ANALYZE` de yan etkisizdir. | `EXPLAIN ANALYZE` sorguyu **çalıştırır**: `DELETE` siler. İşlem içinde dene ve geri al. | [M11](../modules/M11_query_planner_explain.md) |
| 25 | `VACUUM` tabloyu küçültür. | Alanı yeniden kullanıma açar, dosyayı küçültmez (54 MB → 54 MB). `VACUUM FULL` küçültür ama `ACCESS EXCLUSIVE` kilit alır. | [M13b](../modules/M13b_mvcc_icten_disa.md) · [M17](../modules/M17_performans_tuning.md) Örnek 10 |
| 26 | Bölümleme her sorguyu hızlandırır. | Yalnız bölüm anahtarıyla filtreleyen sorgular budanır; asıl kazanç çoğu zaman yaşam döngüsüdür (DETACH 3 ms vs DELETE 362 ms). | [M17](../modules/M17_performans_tuning.md) Örnek 12 |

## Eşzamanlılık, güvenlik, operasyon

| # | Yanılgı | Gerçek | Kanıt |
|---|---|---|---|
| 27 | `REPEATABLE READ` her anomaliyi önler. | Write skew'i önlemez; bunun için `SERIALIZABLE` + yeniden deneme döngüsü gerekir. | [M13a](../modules/M13a_transaction_acid_izolasyon.md) |
| 28 | `SELECT` hiç kilit beklemez. | `ACCESS EXCLUSIVE` bekleyen bir DDL'in arkasındaki `SELECT` de kuyruğa girer (kuyruk tuzağı). Göçte `lock_timeout`. | [M14](../modules/M14_kilitler_deadlock.md) · [M08b](../modules/M08b_er_tasarim_migration.md) |
| 29 | ORM ya da "string kaçırma" injection'ı önler. | Tırnaksız sayısal bağlamda kaçırma işe yaramaz; ORM'in ham SQL kapıları açıktır. Tek savunma parametreli sorgu + tanımlayıcı için beyaz liste. | [M16a](../modules/M16a_sql_injection.md) |
| 30 | Replika varsa yedeğe gerek yok. | `DROP TABLE` replikaya da milisaniyede gider. Zaman noktasına dönülebilen yedek (PITR) ve **tatbikat** şart. | [M19](../modules/M19_operasyon.md) |

[⬅️ FINAL](00_harita.md)
