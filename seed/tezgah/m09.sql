-- M09 tezgâhı — Veri Bütünlüğü
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü
--          (§8 EXCLUDE örnekleri için sunucuda btree_gist eklentisi gerekir: postgresql-contrib paketi).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m09.sql   (tekrar çalıştırılabilir; §9-§10 tabloyu değiştirir, baştan almak için yeniden çalıştır)
-- Modül oturumu: aşağıdaki SET satırını psql oturumunda bir kez çalıştır; örneklerdeki öneksiz tablolar test_m09'dan okunur.
DROP SCHEMA IF EXISTS test_m09 CASCADE;
CREATE SCHEMA test_m09;

-- Örnek 5: NO ACTION / RESTRICT farkı için parent
CREATE TABLE test_m09.p2 (id int PRIMARY KEY);
INSERT INTO test_m09.p2 VALUES (1),(2);

-- Örnek 7: TOCTOU yarışı (iki oturum: seed/oturum/m09_toctou.sql)
CREATE TABLE test_m09.uye_kontrolsuz (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, email text NOT NULL);
CREATE TABLE test_m09.uye_korumali   (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, email text NOT NULL UNIQUE);

-- Örnek 9: soft delete tablosu
CREATE TABLE test_m09.hesap (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, email text NOT NULL, silindi boolean NOT NULL DEFAULT false);

-- Örnek 10: iki CHECK'i birden ihlal eden satır (§11 mini projedeki kayit tablosunun FK'siz kopyası, 10 satır dolu)
CREATE TABLE test_m09.kayit (
  id       int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ogr_id   int NOT NULL,
  kurs_id  int NOT NULL,
  durum    text NOT NULL DEFAULT 'aktif' CHECK (durum IN ('aktif','iptal','tamamlandi')),
  indirim  numeric(4,3) NOT NULL DEFAULT 0 CHECK (indirim >= 0 AND indirim < 1),
  iptal_ts timestamptz,
  CHECK ((durum = 'iptal') = (iptal_ts IS NOT NULL))
);
INSERT INTO test_m09.kayit (ogr_id, kurs_id) SELECT g, 1 FROM generate_series(1,10) g;

-- §12 S4: üç motorda denenen tanımın parent'ı
CREATE TABLE test_m09.ana (id int PRIMARY KEY);
INSERT INTO test_m09.ana VALUES (1);

-- §9-§10: test_perf'ten türetilmiş 200 000 parent + 1 000 000 child, FK sütununda index YOK, 3 kirli satır
CREATE TABLE test_m09.perf_musteri (id int PRIMARY KEY, ad text);
INSERT INTO test_m09.perf_musteri SELECT id, ad FROM test_perf.musteri;
CREATE TABLE test_m09.perf_siparis (
  id int PRIMARY KEY,
  musteri_id int NOT NULL REFERENCES test_m09.perf_musteri(id) ON DELETE CASCADE,
  tutar numeric(10,2) NOT NULL
);
INSERT INTO test_m09.perf_siparis SELECT id, musteri_id, tutar FROM test_perf.siparis;
UPDATE test_m09.perf_siparis SET tutar = -1 WHERE id IN (7, 42, 99);
VACUUM ANALYZE test_m09.perf_musteri;
VACUUM ANALYZE test_m09.perf_siparis;

SET search_path = test_m09, egitim, public;  -- modül oturumu
