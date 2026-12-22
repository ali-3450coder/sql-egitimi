---
title: "REFERANS — PostgreSQL / SQLite / MySQL farkları"
type: referans
---

# Motor farkları — hızlı başvuru

Sürümler: **PostgreSQL 17**, **SQLite 3.46+**, **MySQL 8.4 LTS**. Ayrıntılı ve ölçümlü karşılaştırma CMP modüllerinde ve her modülün §4.2–4.4 bölümlerinde.

> **Doğrulama notu:** PostgreSQL ve SQLite satırları bu sürümde motorlarda denendi. **MySQL satırları belgelere ve önceki ölçümlere dayanır; bu sürümde MySQL'de yeniden çalıştırılmadı.** Kendi kurulumunda doğrula.

## Tipler ve değerler

| Konu | PostgreSQL | SQLite | MySQL (InnoDB) |
|---|---|---|---|
| Tip denetimi | Katı | Tip yakınlığı (affinity): `'abc'`, `INTEGER` sütuna kabul edilir. `STRICT` tablo ile katı. | Katı (`STRICT_TRANS_TABLES` varsayılan açık) |
| Otomatik kimlik | `GENERATED ... AS IDENTITY` (ya da `serial`) | `INTEGER PRIMARY KEY` (rowid takma adı), `AUTOINCREMENT` isteğe bağlı | `AUTO_INCREMENT` |
| Boolean | `boolean` | Yok; 0/1 tam sayı | `BOOL` = `TINYINT(1)` |
| Zaman | `timestamptz` (an) / `timestamp` | Yerel tip yok; metin (ISO-8601), gerçek ya da tam sayı olarak saklanır | `DATETIME` (saat dilimsiz) / `TIMESTAMP` (UTC'ye çevrilir, 2038 sınırı) |
| Tam sayı bölmesi `7/2` | `3` | `3` | `3.5000` (`/` her zaman ondalık; tam sayı bölmesi `DIV`) |
| Metin birleştirme | `\|\|` | `\|\|` | `CONCAT()` (`\|\|` varsayılan olarak mantıksal VEYA) |
| Büyük/küçük harf duyarlılığı | Duyarlı (`ILIKE`, `lower()`, `citext`) | `LIKE` ASCII'de duyarsız, `=` duyarlı | Varsayılan collation'da (`utf8mb4_0900_ai_ci`) **duyarsız** ve aksan duyarsız |
| Boş metin vs NULL | Ayrı | Ayrı | Ayrı |
| JSON | `json`, `jsonb` + GIN, `JSON_TABLE` (17) | `json_*` fonksiyonları, JSONB ikili biçim (3.45+) | `JSON` tipi, `JSON_TABLE`, çok değerli index |

## Sorgu

| Konu | PostgreSQL | SQLite | MySQL |
|---|---|---|---|
| `FULL OUTER JOIN` | Var | Var (3.39+) | **Yok**: `LEFT JOIN UNION RIGHT JOIN` |
| `INTERSECT` / `EXCEPT` | Var (+ `ALL`) | Var (`ALL` yok) | Var (8.0.31+) |
| `LATERAL` | Var | Yok | Var (8.0.14+) |
| `DISTINCT ON` | Var | Yok | Yok (window ile) |
| `NULLS FIRST/LAST` | Var | Var (3.30+) | Yok (`ORDER BY x IS NULL, x`) |
| Window function | Tam | Var (3.25+) | Var (8.0+). Çerçeve ve isimli pencere farkları: [CMP-01](../modules/CMP01_window_functions_farklari.md) |
| `RECURSIVE` CTE | Var + `CYCLE`/`SEARCH` | Var | Var (`CYCLE` yok) |
| `RETURNING` | Var | Var (3.35+) | **Yok** (`LAST_INSERT_ID()`) |
| UPSERT | `ON CONFLICT ... DO UPDATE` | `ON CONFLICT ... DO UPDATE` | `INSERT ... ON DUPLICATE KEY UPDATE` |
| `MERGE` | Var (15+) | Yok | Yok |
| `FILTER (WHERE ...)` | Var | Var | Yok (`SUM(CASE ...)`) |
| `GROUP BY` katılığı | Agrega dışı sütun grupta olmalı (PK bağımlılığı hariç) | Serbest (keyfi satırdan değer) | `ONLY_FULL_GROUP_BY` varsayılan açık |

## Şema, kilit, işlem

| Konu | PostgreSQL | SQLite | MySQL |
|---|---|---|---|
| DDL işlem içinde | Evet (çoğu DDL geri alınabilir) | Evet | **Hayır**: DDL örtük `COMMIT` yapar |
| FK denetimi | Hep açık | **Varsayılan kapalı**: `PRAGMA foreign_keys = ON` (oturum başına) | Açık (InnoDB) |
| `CHECK` | Var | Var | Var (8.0.16+; öncesinde yok sayılırdı) |
| Kısmi index | `WHERE` ile | `WHERE` ile | Yok (fonksiyonel index ile benzetilir) |
| Varsayılan izolasyon | `READ COMMITTED` | `SERIALIZABLE` (tek yazar) | `REPEATABLE READ` |
| MVCC | Satır sürümleri tabloda; `VACUUM` ile temizlenir | Yok: dosya/sayfa kilidi; WAL kipinde okuyucular yazarı bekletmez | Undo log; eski sürümler undo'da, purge ile temizlenir |
| Deadlock tespiti | `deadlock_timeout` (1 s) sonra | — (tek yazar; `SQLITE_BUSY`) | Anında (wait-for graph). Ölçüm: [CMP-02](../modules/CMP02_izolasyon_mvcc_farklari.md) |
| Eşzamanlı yazma | Satır düzeyi kilit | **Tek yazar** (veritabanı düzeyi) | Satır + aralık (gap/next-key) kilitleri |
| RLS | Var | Yok | Yok (görünüm + yetki ile) |
| Bölümleme | Bildirimsel (RANGE/LIST/HASH) | Yok | Var (PK bölüm anahtarını içermeli) |

## Plan ve performans

| Konu | PostgreSQL | SQLite | MySQL |
|---|---|---|---|
| Plan gösterimi | `EXPLAIN (ANALYZE, BUFFERS)` | `EXPLAIN QUERY PLAN` | `EXPLAIN ANALYZE` (8.0.18+), `EXPLAIN FORMAT=TREE` |
| Tablo düzeni | Heap (sırasız) + ayrı index'ler | B-tree (rowid sıralı) | Kümelenmiş index: tablo PK sırasında. İkincil index PK'yı taşır. [CMP-03a](../modules/CMP03a_plan_dili_fiziksel_yerlesim.md) |
| JOIN algoritmaları | Nested Loop, Hash, Merge | Nested Loop (+ otomatik geçici index) | Nested Loop, Hash (8.0.18+) |
| Index türleri | B-tree, Hash, GIN, GiST, SP-GiST, BRIN | B-tree | B-tree, tam metin, uzamsal |
| İstatistik | `ANALYZE`, `CREATE STATISTICS` | `ANALYZE` (`sqlite_stat1`) | `ANALYZE TABLE`, histogramlar (8.0+) |

## Komut satırı

| Konu | PostgreSQL | SQLite | MySQL |
|---|---|---|---|
| Bağlan | `psql -d sql_egitim` | `sqlite3 seed/egitim.db` (ya da `./scripts/sq`) | `mysql -u root -p --default-character-set=utf8mb4 sql_egitim` |
| Tabloları listele | `\dt egitim.*` | `.tables` | `SHOW TABLES;` |
| Tablo yapısı | `\d tablo` | `.schema tablo` | `DESCRIBE tablo;` / `SHOW CREATE TABLE tablo;` |
| Dosya çalıştır | `\i dosya.sql` / `psql -f` | `.read dosya.sql` | `source dosya.sql` |
| Süre ölçümü | `\timing on` | `.timer on` | Çıktıda otomatik |

[⬅️ El kitabı](README.md) · [⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
