-- M19 tezgâhı — Operasyon: yedek, geri yükleme, izleme, güvenlik
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql yüklü.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m19.sql   (tekrar çalıştırılabilir; test_m19'u sıfırlar)
-- Geri yükleme tatbikatı (§5 A) bu şemayı yedekler, bir tabloyu "kaza ile" siler ve geri getirir.
-- UYARI: Tatbikat adımlarını yalnız bu eğitim veritabanında çalıştır; üretim veritabanına yönlendirme.
DROP SCHEMA IF EXISTS test_m19 CASCADE;
CREATE SCHEMA test_m19;

CREATE TABLE test_m19.musteri (
  id     bigint PRIMARY KEY,
  ad     text NOT NULL,
  sehir  text NOT NULL
);
INSERT INTO test_m19.musteri
SELECT g, 'Musteri ' || g, (ARRAY['Istanbul', 'Ankara', 'Izmir', 'Bursa'])[1 + g % 4]
FROM generate_series(1, 20000) g;

CREATE TABLE test_m19.siparis (
  id          bigint PRIMARY KEY,
  musteri_id  bigint NOT NULL REFERENCES test_m19.musteri (id),
  tutar       numeric(12,2) NOT NULL,
  tarih       date NOT NULL
);
INSERT INTO test_m19.siparis
SELECT g, 1 + (g::bigint * 7919) % 20000, 10 + (g::bigint * 104729 % 100000) / 100.0, date '2025-01-01' + (g % 365)
FROM generate_series(1, 100000) g;
CREATE INDEX ix_siparis_musteri ON test_m19.siparis (musteri_id);

CREATE VIEW test_m19.v_ozet AS
SELECT musteri_id, count(*) AS n, sum(tutar) AS toplam
FROM test_m19.siparis GROUP BY musteri_id;

ANALYZE test_m19.musteri;
ANALYZE test_m19.siparis;

SET search_path = test_m19, egitim, public;  -- modül oturumu
