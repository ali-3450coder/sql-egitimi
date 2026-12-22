-- M17 tezgâhı — Performans tuning
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü; rol oluşturma yetkisi.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m17.sql   (tekrar çalıştırılabilir)
-- Ölçümler test_perf'te yapılır (öneksiz musteri/siparis oradan okunur); izole DDL test_m17'dedir.
-- Not: Örnek 2/6/7 test_perf'e index ekler. Ölçüm bitince temizlemek için:
--      DROP INDEX IF EXISTS test_perf.idx_siparis_tutar, test_perf.idx_siparis_tarih, test_perf.idx_kapsayan;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'm17_kiraci') THEN
    EXECUTE 'DROP OWNED BY m17_kiraci'; EXECUTE 'DROP ROLE m17_kiraci';
  END IF;
END $$;
DROP SCHEMA IF EXISTS test_m17 CASCADE;
CREATE SCHEMA test_m17;

-- Örnek 4: denormalize müşteri cirosu + tutarlılığı koruyan trigger
CREATE TABLE test_m17.musteri_d AS
SELECT m.id, coalesce(sum(s.tutar), 0)::numeric(14,2) AS toplam_ciro
FROM test_perf.musteri m LEFT JOIN test_perf.siparis s ON s.musteri_id = m.id GROUP BY m.id;
ALTER TABLE test_m17.musteri_d ADD PRIMARY KEY (id);
CREATE TABLE test_m17.siparis_yeni (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                                    musteri_id int NOT NULL, tutar numeric(10,2) NOT NULL);
CREATE FUNCTION test_m17.ciro_esitle() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE test_m17.musteri_d SET toplam_ciro = toplam_ciro + NEW.tutar WHERE id = NEW.musteri_id;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_ciro AFTER INSERT ON test_m17.siparis_yeni
  FOR EACH ROW EXECUTE FUNCTION test_m17.ciro_esitle();

-- Örnek 5: RLS maliyeti — 200 000 satır, 50 kiracı (kiracı başına 4000), FORCE RLS
CREATE TABLE test_m17.kiracili (id int PRIMARY KEY, kiraci text NOT NULL, ad text NOT NULL);
INSERT INTO test_m17.kiracili SELECT g, (1 + g % 50)::text, 'kayit_' || g FROM generate_series(1, 200000) g;
ALTER TABLE test_m17.kiracili ENABLE ROW LEVEL SECURITY;
ALTER TABLE test_m17.kiracili FORCE ROW LEVEL SECURITY;
CREATE POLICY kiraci_izolasyonu ON test_m17.kiracili
  USING (kiraci = current_setting('app.k', true));   -- kimlik atanmamışsa NULL → 0 satır
CREATE ROLE m17_kiraci NOLOGIN;
GRANT USAGE ON SCHEMA test_m17, test_perf TO m17_kiraci;
GRANT SELECT ON test_m17.kiracili TO m17_kiraci;

VACUUM ANALYZE test_m17.musteri_d; VACUUM ANALYZE test_m17.kiracili;

SET search_path = test_perf, test_m17, egitim, public;  -- modül oturumu
