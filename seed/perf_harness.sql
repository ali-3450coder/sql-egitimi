-- ============================================================
-- PERFORMANS TEZGAHI — büyük veri seti üreteci
-- Kullanan modüller: M04 (join mekaniği), M10 (index),
--                    M11 (EXPLAIN), M17 (tuning)
--
-- NEDEN VAR: egitim şeması 10 satırlıktır. O ölçekte join
-- algoritmaları, index kazancı ve plan maliyetleri ÖLÇÜLEMEZ
-- (tüm süreler ~0.07 ms gürültüsünde kalır). Bu script gerçek
-- ölçüm yapılabilecek boyutta izole bir veri seti kurar.
--
-- KURULUM:  psql -d sql_egitim -f seed/perf_harness.sql
-- SÜRE:     ~1-2 saniye        BOYUT: ~77 MB (index'ler dahil, ölçüldü)
-- SIFIRLA:  script'i tekrar çalıştır (idempotent)
--
-- NOT: test_perf şema adı, deney şemalarının ortak test_ önekini taşır
-- (bkz. CALISMA_KURALLARI.md).
-- ============================================================

DROP SCHEMA IF EXISTS test_perf CASCADE;
CREATE SCHEMA test_perf;

-- ─── musteri: 200.000 satır ───────────────────────────────
-- id ardışık ve benzersiz → PK üzerinden index'li erişim
-- sehir_id 1000 farklı değer → orta seçicilik (grup başına 200)
CREATE TABLE test_perf.musteri AS
SELECT g                    AS id,
       'musteri_' || g      AS ad,
       (g % 1000)           AS sehir_id,
       (g % 7 = 0)          AS aktif
FROM generate_series(1, 200000) g;

-- ─── siparis: 1.000.000 satır ─────────────────────────────
-- musteri_id: her müşteriye tam 5 sipariş (1M / 200K)
-- Deterministik dağılım — random() KULLANILMADI, çünkü
-- modüllerdeki satır sayıları her çalıştırmada aynı olmalı.
CREATE TABLE test_perf.siparis AS
SELECT g                                  AS id,
       (1 + (g % 200000))                 AS musteri_id,
       ((g::bigint * 7919) % 100000)::numeric / 100 AS tutar,  -- bigint: 1M*7919 int'i taşırır
       (DATE '2024-01-01' + (g % 730))    AS tarih
FROM generate_series(1, 1000000) g;

-- ─── Index'ler ────────────────────────────────────────────
-- musteri.id PK  → Nested Loop'un iç tarafı için
-- siparis.musteri_id → dar sonuçlu sorgular için
ALTER TABLE test_perf.musteri ADD PRIMARY KEY (id);
CREATE INDEX siparis_musteri_id_idx ON test_perf.siparis (musteri_id);

-- ─── İstatistikler — planner'ın doğru seçim yapması için ──
ANALYZE test_perf.musteri;
ANALYZE test_perf.siparis;

-- ─── Doğrulama raporu ─────────────────────────────────────
SELECT 'PERF TEZGAHI HAZIR'                                   AS durum,
       (SELECT count(*) FROM test_perf.musteri)               AS musteri,
       (SELECT count(*) FROM test_perf.siparis)               AS siparis,
       (SELECT count(DISTINCT musteri_id) FROM test_perf.siparis) AS farkli_musteri,
       pg_size_pretty(pg_total_relation_size('test_perf.siparis')
                    + pg_total_relation_size('test_perf.musteri')) AS boyut;
