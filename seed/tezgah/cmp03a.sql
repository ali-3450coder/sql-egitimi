-- CMP-03a tezgâhı — Plan dili ve fiziksel yerleşim (PostgreSQL tarafı)
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/cmp03a.sql   (tekrar çalıştırılabilir; ~1M satır)
-- Veri formülle üretilir (random() yok); MySQL tarafında aynı formül kullanılır.
-- Not: tutar formülü modül metnindeki özdeşlik satırını (min 10.00, max 1138.87) verir; toplam
-- metindeki 574435000.00'dan ~%0.0003 farklıdır (yeniden kurulmuş formül). Süreler makineye bağlıdır.
DROP SCHEMA IF EXISTS test_cmp03 CASCADE;
CREATE SCHEMA test_cmp03;

CREATE TABLE test_cmp03.musteri (id int PRIMARY KEY, ad text NOT NULL, sehir_id int NOT NULL, aktif boolean NOT NULL);
INSERT INTO test_cmp03.musteri
SELECT g, 'musteri_' || g, g % 1000, (g % 7 = 0) FROM generate_series(1, 200000) g;

CREATE TABLE test_cmp03.siparis (id int PRIMARY KEY, musteri_id int NOT NULL, tutar numeric(10,2) NOT NULL, tarih date NOT NULL);
INSERT INTO test_cmp03.siparis
SELECT g, 1 + (g % 200000), 10 + ((g::bigint * 7919) % 112888) / 100.0, DATE '2024-01-01' + (g % 730)
FROM generate_series(1, 1000000) g;
CREATE INDEX ix_siparis_tutar ON test_cmp03.siparis (tutar);
-- FK bilinçli olarak YOK: Bölüm C'de (C.2) modülün kendisi ekler.
VACUUM ANALYZE test_cmp03.musteri;
VACUUM ANALYZE test_cmp03.siparis;

SET search_path = test_cmp03, egitim, public;  -- modül oturumu
