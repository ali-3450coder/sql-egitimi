-- M13b tezgâhı — MVCC İçten Dışa
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü. SUPERUSER ve postgresql-contrib paketi gerekir
--          (pageinspect, pg_visibility, pgstattuple, pg_freespacemap, pg_buffercache). Üretim sunucusunda KURMA (§8).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m13b.sql   (tekrar çalıştırılabilir; ~1-2 dk, ~200 MB disk)
-- Boyutlar yaklaşıktır; sayfa/MB değerleri sürüm ve platforma göre birkaç yüzde oynar.
-- Modül oturumu: aşağıdaki SET satırını psql oturumunda bir kez çalıştır.
DROP SCHEMA IF EXISTS test_m13b CASCADE;
CREATE SCHEMA test_m13b;
CREATE EXTENSION IF NOT EXISTS pageinspect     SCHEMA test_m13b;
CREATE EXTENSION IF NOT EXISTS pg_visibility   SCHEMA test_m13b;
CREATE EXTENSION IF NOT EXISTS pgstattuple     SCHEMA test_m13b;
CREATE EXTENSION IF NOT EXISTS pg_freespacemap SCHEMA test_m13b;
CREATE EXTENSION IF NOT EXISTS pg_buffercache  SCHEMA test_m13b;

-- Örnek 1-5, 13: 3 satır, her byte elle takip edilebilir
CREATE TABLE test_m13b.satir (
    id int PRIMARY KEY, sahip text NOT NULL, bakiye numeric(12,2) NOT NULL
) WITH (autovacuum_enabled = false, fillfactor = 100);
INSERT INTO test_m13b.satir VALUES (1,'Ali',1000.00),(2,'Ayse',500.00),(3,'Mehmet',0.00);

-- Örnek 7-9, 12: 1 000 000 satır (~80 MB)
CREATE TABLE test_m13b.buyuk (id int PRIMARY KEY, tutar numeric(12,2) NOT NULL, aciklama text NOT NULL)
  WITH (autovacuum_enabled = false);
INSERT INTO test_m13b.buyuk SELECT g, (g % 1000) + 0.5, md5(g::text) FROM generate_series(1, 1000000) g;
VACUUM (ANALYZE) test_m13b.buyuk;            -- visibility map dolsun: Örnek 9'un "temiz" başlangıcı

-- Örnek 10-11, 15: 200 000 satır (~19 MB)
CREATE TABLE test_m13b.sisme (id int PRIMARY KEY, deger int NOT NULL, dolgu text NOT NULL)
  WITH (autovacuum_enabled = false);
INSERT INTO test_m13b.sisme SELECT g, g % 100, md5(g::text) || left(md5((g+1)::text), 20) FROM generate_series(1, 200000) g;
VACUUM (ANALYZE) test_m13b.sisme;

-- Örnek 6: HOT update'in iki koşulu — üç özdeş tablo, yalnız fillfactor / güncellenen sütun farklı
CREATE TABLE test_m13b.a100   (id int PRIMARY KEY, indexli int NOT NULL, indexsiz int NOT NULL, dolgu text NOT NULL) WITH (autovacuum_enabled = false, fillfactor = 100);
CREATE TABLE test_m13b.b70    (LIKE test_m13b.a100 INCLUDING ALL) WITH (autovacuum_enabled = false, fillfactor = 70);
CREATE TABLE test_m13b.c70idx (LIKE test_m13b.a100 INCLUDING ALL) WITH (autovacuum_enabled = false, fillfactor = 70);
INSERT INTO test_m13b.a100   SELECT g, g, g, repeat('x', 120) FROM generate_series(1, 200000) g;
INSERT INTO test_m13b.b70    SELECT * FROM test_m13b.a100;
INSERT INTO test_m13b.c70idx SELECT * FROM test_m13b.a100;
CREATE INDEX a100_indexli_idx   ON test_m13b.a100   (indexli);
CREATE INDEX b70_indexli_idx    ON test_m13b.b70    (indexli);
CREATE INDEX c70idx_indexli_idx ON test_m13b.c70idx (indexli);
VACUUM (ANALYZE) test_m13b.a100; VACUUM (ANALYZE) test_m13b.b70; VACUUM (ANALYZE) test_m13b.c70idx;
-- Örnek 6'nın güncellemeleri (modülde anlatılan deney):
--   UPDATE test_m13b.a100   SET indexsiz = indexsiz + 1;
--   UPDATE test_m13b.b70    SET indexsiz = indexsiz + 1;
--   UPDATE test_m13b.c70idx SET indexli  = indexli  + 1;

-- §10: üretim ayarı örnekleri için sipariş tablosu
CREATE TABLE test_m13b.siparis (id int PRIMARY KEY, musteri_id int NOT NULL, tutar numeric(12,2) NOT NULL);
INSERT INTO test_m13b.siparis SELECT g, 1 + g % 5000, (g % 997) * 10 FROM generate_series(1, 50000) g;
CREATE INDEX siparis_musteri_idx ON test_m13b.siparis (musteri_id);

SET search_path = test_m13b, egitim, public;  -- modül oturumu
