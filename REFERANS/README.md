---
title: "REFERANS — SQL el kitabı"
type: referans
tags:
  - referans
  - sozdizimi
---

# 📖 SQL el kitabı

Bu bir **başvuru** sayfasıdır, ders değil. Her komut için sözdizimi, amaç, kritik uyarı ve öğretildiği modül. Motorlar arası farklar: [motor_farklari.md](motor_farklari.md).

> Sözdizimi PostgreSQL 17'ye göredir. `[ ]` isteğe bağlı kısımdır.

## Sorgu

| Komut | Sözdizimi | Kritik uyarı | Modül |
|---|---|---|---|
| `SELECT` | `SELECT [DISTINCT] ifade [AS ad] FROM ... WHERE ... GROUP BY ... HAVING ... ORDER BY ... LIMIT n OFFSET m` | Mantıksal sıra: FROM → WHERE → GROUP BY → HAVING → SELECT → ORDER BY → LIMIT. `SELECT` takma adı `WHERE`'de kullanılamaz. | [M00](../modules/M00_ilk_adim.md), [M02](../modules/M02_select_temelleri.md) |
| `WHERE` | `WHERE kosul` | Yalnız **doğru** satırlar geçer; `NULL` karşılaştırması bilinmeyendir. `IS [NOT] NULL`, `IS DISTINCT FROM`. | [M02](../modules/M02_select_temelleri.md) |
| `ORDER BY` | `ORDER BY ifade [ASC\|DESC] [NULLS FIRST\|LAST]` | Benzersiz anahtar yoksa eşitlikte sıra tanımsız. PG'de `DESC` için NULL'lar önce gelir. | [M02](../modules/M02_select_temelleri.md) |
| `JOIN` | `a [INNER\|LEFT\|RIGHT\|FULL] JOIN b ON kosul` · `CROSS JOIN` · `JOIN b USING (sutun)` | LEFT JOIN'de sağ tablo filtresi `ON`'da; `WHERE`'de INNER'a döner. Bire-çok JOIN sonrası agrega şişer. | [M03](../modules/M03_join_turleri.md) |
| `GROUP BY` | `GROUP BY ifade, ... [HAVING kosul]` · `GROUPING SETS / ROLLUP / CUBE` | `SELECT`'teki her agrega dışı sütun grupta olmalı (ya da PK'ya fonksiyonel bağımlı). `count(sutun)` NULL saymaz. | [M05](../modules/M05_aggregate_group_by.md) |
| Agrega filtresi | `count(*) FILTER (WHERE kosul)` | `CASE` ile toplamaktan okunaklı. | [M05](../modules/M05_aggregate_group_by.md) |
| Alt sorgu | `WHERE [NOT] EXISTS (SELECT 1 ...)` · `x IN (SELECT ...)` · skaler `(SELECT ...)` | `NOT IN` + NULL = 0 satır. Skaler alt sorgu birden fazla satır dönerse hata. | [M06a](../modules/M06a_subquery_exists.md) |
| Küme | `UNION [ALL]` · `INTERSECT` · `EXCEPT [ALL]` | `UNION` tekrar atar (maliyet). Sonuç doğrulamada iki yönlü `EXCEPT`. | [M06b](../modules/M06b_set_lateral.md) |
| `LATERAL` | `FROM a CROSS JOIN LATERAL (SELECT ... WHERE b.x = a.x LIMIT n) b` | Satır başına alt sorgu: top-N-per-group; index yoksa pahalı. | [M06b](../modules/M06b_set_lateral.md) |
| `DISTINCT ON` | `SELECT DISTINCT ON (grup) ... ORDER BY grup, secim_sirasi` | PG'ye özgü. `ORDER BY` `DISTINCT ON` ifadeleriyle başlamalı. | [M06b](../modules/M06b_set_lateral.md) |
| CTE | `WITH ad AS [NOT] MATERIALIZED (SELECT ...) SELECT ...` | PG 12+ çoğu CTE'yi satır içine alır. Veri değiştiren CTE'ler (`WITH x AS (DELETE ... RETURNING *)`) her zaman bir kez çalışır. | [M07](../modules/M07_cte.md) |
| `RECURSIVE` | `WITH RECURSIVE r AS (taban UNION ALL SELECT ... FROM r JOIN ...)` · `CYCLE id SET dongu USING yol` | Döngü koruması yoksa sonsuz. `UNION` (ALL değil) tekrar eden satırı keser ama yol farklıysa korumaz. | [M07](../modules/M07_cte.md) |
| Window | `f() OVER (PARTITION BY ... ORDER BY ... ROWS\|RANGE\|GROUPS BETWEEN ... AND ...)` | `ORDER BY` varken varsayılan çerçeve `RANGE ... CURRENT ROW`. `WHERE`'de kullanılamaz (alt sorguya sar). | [M12](../modules/M12_window_functions.md) |
| `EXPLAIN` | `EXPLAIN (ANALYZE, BUFFERS[, COSTS OFF][, SETTINGS]) sorgu` | `ANALYZE` sorguyu **çalıştırır**: DML'i `BEGIN ... ROLLBACK` içinde dene. | [M11](../modules/M11_query_planner_explain.md) |

## Veri değiştirme

| Komut | Sözdizimi | Kritik uyarı | Modül |
|---|---|---|---|
| `INSERT` | `INSERT INTO t (a, b) VALUES (...), (...) [RETURNING *]` · `INSERT INTO t SELECT ...` | Sütun listesini her zaman yaz. | [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) |
| `UPDATE` | `UPDATE t SET a = ... [FROM diger] WHERE ... [RETURNING *]` | `WHERE`'siz UPDATE tüm tabloyu değiştirir: elle DML'i işlem içinde yap. `FROM` ile birleştirmede eşleşme birden çoksa sonuç belirsiz. | [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) |
| `DELETE` | `DELETE FROM t [USING diger] WHERE ... [RETURNING *]` | Büyük silmeler şişme yaratır; zaman bazlı veride bölüm `DETACH`/`DROP`. | [M00b](../modules/M00b_veri_tipleri_ddl_dml.md), [M17](../modules/M17_performans_tuning.md) |
| UPSERT | `INSERT ... ON CONFLICT (anahtar) DO UPDATE SET x = EXCLUDED.x [WHERE ...]` · `DO NOTHING` | Unique kısıt/index gerekir. Aynı ifadede aynı anahtar iki kez gelirse hata. | [M09b](../modules/M09b_upsert_merge_json.md) |
| `MERGE` | `MERGE INTO hedef USING kaynak ON kosul WHEN MATCHED [AND ...] THEN UPDATE\|DELETE WHEN NOT MATCHED [BY TARGET] THEN INSERT WHEN NOT MATCHED BY SOURCE THEN ... [RETURNING merge_action(), ...]` | Dallar sırayla denenir. `BY SOURCE` + boş kaynak = hedefin tamamı etkilenir. `BY SOURCE` ve `RETURNING`: PG 17+. | [M09b](../modules/M09b_upsert_merge_json.md) |
| `TRUNCATE` | `TRUNCATE t [, ...] [RESTART IDENTITY] [CASCADE]` | `ACCESS EXCLUSIVE` kilit; satır trigger'larını tetiklemez. | [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) |
| `COPY` | `COPY t FROM 'dosya' (FORMAT csv, HEADER)` · `\copy` (istemci tarafı) | Sunucu dosyası için yetki gerekir; istemci dosyası için `\copy`. | [M19](../modules/M19_operasyon.md) |

## Şema

| Komut | Sözdizimi | Kritik uyarı | Modül |
|---|---|---|---|
| `CREATE TABLE` | `CREATE TABLE t (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, ad text NOT NULL, ...)` | `serial` yerine identity. Para için `numeric`, an için `timestamptz`. | [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) |
| Kısıtlar | `PRIMARY KEY` · `UNIQUE` · `NOT NULL` · `CHECK (...)` · `REFERENCES p (id) ON DELETE ...` · `EXCLUDE USING gist (...)` | `CHECK` NULL'u geçirir. FK'nın çocuk tarafına index otomatik gelmez. | [M09](../modules/M09_veri_butunlugu.md) |
| `ALTER TABLE` | `ADD COLUMN` · `ADD CONSTRAINT ... NOT VALID` · `VALIDATE CONSTRAINT` · `ALTER COLUMN ... TYPE` · `SET NOT NULL` | Çoğu `ACCESS EXCLUSIVE` alır; tip değişikliği tabloyu yeniden yazar. Göçte `lock_timeout`. | [M08b](../modules/M08b_er_tasarim_migration.md) |
| `CREATE INDEX` | `CREATE [UNIQUE] INDEX [CONCURRENTLY] ad ON t [USING btree\|gin\|gist\|brin\|hash] (sutun\|(ifade)) [INCLUDE (...)] [WHERE ...]` | `CONCURRENTLY` işlem bloğunda çalışmaz; başarısız olursa geçersiz index kalır. Her index yazmayı yavaşlatır. | [M10a](../modules/M10a_btree_secim_stratejisi.md), [M10b](../modules/M10b_ozel_index_tipleri.md) |
| `CREATE VIEW` | `CREATE VIEW v [WITH (security_invoker = true)] AS SELECT ...` · `CREATE MATERIALIZED VIEW` + `REFRESH MATERIALIZED VIEW [CONCURRENTLY]` | Varsayılan görünüm sahibin yetkisiyle çalışır; RLS için `security_invoker`. Matview RLS almaz. | [M15a](../modules/M15a_view_materialized_view.md) |
| Bölümleme | `CREATE TABLE t (...) PARTITION BY RANGE (k)` · `CREATE TABLE t_2025 PARTITION OF t FOR VALUES FROM (...) TO (...)` · `DETACH PARTITION` | PK/UNIQUE bölüm anahtarını içermeli. Kapsam dışı satır hata verir (`DEFAULT` bölüm). | [M17](../modules/M17_performans_tuning.md) |
| İstatistik | `ANALYZE t` · `CREATE STATISTICS ad (dependencies, ndistinct, mcv) ON a, b FROM t` · `ALTER TABLE t ALTER COLUMN c SET STATISTICS 1000` | Tanımdan sonra `ANALYZE` gerekir. | [M17](../modules/M17_performans_tuning.md) |

## İşlem ve kilit

| Komut | Sözdizimi | Kritik uyarı | Modül |
|---|---|---|---|
| İşlem | `BEGIN [ISOLATION LEVEL READ COMMITTED\|REPEATABLE READ\|SERIALIZABLE]; ... COMMIT\|ROLLBACK;` · `SAVEPOINT s; ROLLBACK TO s;` | `SERIALIZABLE` ve RR'de `40001` hatası için **tüm işlemi** yeniden dene. | [M13a](../modules/M13a_transaction_acid_izolasyon.md) |
| Satır kilidi | `SELECT ... FOR UPDATE [NOWAIT\|SKIP LOCKED]` · `FOR NO KEY UPDATE` · `FOR SHARE` | Kilitleri hep aynı sırayla al (deadlock). Kuyruk deseni: `SKIP LOCKED`. | [M14](../modules/M14_kilitler_deadlock.md) |
| Tablo kilidi | `LOCK TABLE t IN ... MODE` · `SET lock_timeout = '3s'` | Bekleyen `ACCESS EXCLUSIVE` arkasındaki herkesi bekletir. | [M14](../modules/M14_kilitler_deadlock.md) |
| Danışma kilidi | `pg_advisory_xact_lock(anahtar)` | Uygulama düzeyinde karşılıklı dışlama; işlem sonunda bırakılır. | [M14](../modules/M14_kilitler_deadlock.md) |

## Güvenlik

| Komut | Sözdizimi | Kritik uyarı | Modül |
|---|---|---|---|
| Rol | `CREATE ROLE r [LOGIN] [PASSWORD '...'] [IN ROLE grup]` · `GRANT grup TO r` | Uygulama rolü süper kullanıcı, tablo sahibi ya da `BYPASSRLS` olmamalı. Parolayı depoya yazma. | [M16b](../modules/M16b_yetkilendirme_rls.md) |
| Yetki | `GRANT SELECT, INSERT ON t TO r` · `REVOKE ALL ON SCHEMA s FROM PUBLIC` · `ALTER DEFAULT PRIVILEGES` | `PUBLIC` varsayılan yetkilerini gözden geçir (fonksiyon `EXECUTE`). | [M16b](../modules/M16b_yetkilendirme_rls.md) |
| RLS | `ALTER TABLE t ENABLE ROW LEVEL SECURITY; ALTER TABLE t FORCE ROW LEVEL SECURITY; CREATE POLICY p ON t USING (...) WITH CHECK (...)` | Kimliği `SET LOCAL app.x` ile ver (havuz). `current_setting('app.x', true)` + `nullif` = fail-closed. | [M16b](../modules/M16b_yetkilendirme_rls.md) |
| Dinamik SQL | `EXECUTE format('SELECT ... FROM %I WHERE x = $1', tablo) USING deger` | Değerler `USING`/`%L`, tanımlayıcılar `%I` + beyaz liste. String birleştirme = injection. | [M16a](../modules/M16a_sql_injection.md) |
| `SECURITY DEFINER` | `CREATE FUNCTION ... SECURITY DEFINER SET search_path = pg_catalog, pg_temp` | `search_path` sabitlenmezse ayrıcalık yükseltme. | [M15b](../modules/M15b_trigger_plpgsql.md) |

## Operasyon

| Komut | Sözdizimi | Kritik uyarı | Modül |
|---|---|---|---|
| Mantıksal yedek | `pg_dump -Fc -d db -f yedek.dump` · `pg_restore -d hedef [-t tablo] yedek.dump` · `pg_dumpall --globals-only` | Roller dump'ta yok. Yedek yalnız geri yükleme tatbikatıyla kanıtlanır. | [M19](../modules/M19_operasyon.md) |
| Fiziksel yedek | `pg_basebackup -D dizin -X stream` + `archive_mode`/`archive_command` | PITR: `recovery_target_time`. | [M19](../modules/M19_operasyon.md) |
| Bakım | `VACUUM [ANALYZE] t` · `VACUUM FULL t` · `REINDEX [CONCURRENTLY] INDEX i` | `VACUUM FULL` `ACCESS EXCLUSIVE` alır. | [M13b](../modules/M13b_mvcc_icten_disa.md), [M19](../modules/M19_operasyon.md) |
| İzleme | `pg_stat_activity` · `pg_stat_statements` · `pg_locks` + `pg_blocking_pids()` · `pg_stat_user_tables` · `pg_stat_replication` | `pg_stat_statements` `shared_preload_libraries` ister. | [M19](../modules/M19_operasyon.md) |

[⬆️ Ana Sayfa](../SQL_ANASAYFA.md) · [Motor farkları →](motor_farklari.md)
