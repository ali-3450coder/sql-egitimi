-- M10b tezgâhı — GIN / GiST / BRIN / SP-GiST
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü;
--          pg_trgm ve btree_gist eklentileri (postgresql-contrib).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m10b.sql   (tekrar çalıştırılabilir)
-- Veri formülle üretilir; dağılımlar modül metnindekilerle aynı orandadır ('indirimli' ≈ 3/7,
-- 'sinirli_uretim' = 40 satır), ama metin içerikleri yeniden kurulmuştur — buffer/süre sayıları farklı çıkabilir.
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS btree_gist;
DROP SCHEMA IF EXISTS test_m10b CASCADE;
DROP SCHEMA IF EXISTS test_m10b_proje CASCADE;
CREATE SCHEMA test_m10b;
CREATE SCHEMA test_m10b_proje;

-- BRIN deneyi: id fiziksel sıralı (correlation 1), tarih neredeyse rastgele (g % 730)
CREATE TABLE test_m10b.siparis AS SELECT * FROM test_perf.siparis;

-- urun: dizi + jsonb + metin
CREATE TABLE test_m10b.urun (
  id int PRIMARY KEY, ad text NOT NULL, etiketler text[] NOT NULL, ozellikler jsonb NOT NULL,
  aciklama text NOT NULL, eklenme_tarihi date NOT NULL, satici_id int NOT NULL);
INSERT INTO test_m10b.urun
SELECT g,
       'urun_' || g,
       ARRAY[(ARRAY['kitap','elektronik','mutfak','oyuncak','giyim'])[g % 5 + 1],
             (ARRAY['roman','aksesuar','pratik','egitici','spor','hediye'])[g % 6 + 1]]
         || CASE WHEN g % 7 IN (1, 3, 5) THEN ARRAY['indirimli'] ELSE ARRAY[]::text[] END
         || CASE WHEN g % 5000 = 0 THEN ARRAY['sinirli_uretim'] ELSE ARRAY[]::text[] END,
       jsonb_build_object('renk', (ARRAY['mavi','kirmizi','siyah','beyaz'])[g % 4 + 1],
                          'stok', jsonb_build_object('adet', g % 50, 'depo', g % 5 + 1),
                          'agirlik', g % 10 + 1)
         || CASE WHEN g % 10 = 0 THEN jsonb_build_object('garanti_ay', (ARRAY[12, 24])[g % 2 + 1]) ELSE '{}'::jsonb END,
       'Bu urun ' || (ARRAY['hafif','saglam','kablosuz','su gecirmez','katlanir'])[g % 5 + 1]
         || ' bir ' || (ARRAY['alet','cihaz','urun','set'])[g % 4 + 1]
         || ' olup ' || (ARRAY['sarjli','pilli','elektrikli','manuel'])[g % 4 + 1] || ' calisir.',
       DATE '2023-01-01' + ((g::bigint * 7919) % 730)::int,
       1 + (g * 31) % 5000
FROM generate_series(1, 200000) g;

-- GiST deneyi: 100 000 rezervasyon, tsrange
CREATE TABLE test_m10b.rezervasyon (id int PRIMARY KEY, oda_id int NOT NULL, zaman tsrange NOT NULL);
INSERT INTO test_m10b.rezervasyon
SELECT g, 1 + g % 200,
       tsrange(timestamp '2026-01-01' + (g % 2000) * interval '1 hour' + (g % 3) * interval '20 minutes',
               timestamp '2026-01-01' + (g % 2000) * interval '1 hour' + (g % 3) * interval '20 minutes' + interval '2 hours')
FROM generate_series(1, 100000) g;

-- §11 mini proje: aynı urun, eklenme_tarihi'ne göre fiziksel sıralı (BRIN ön koşulu)
CREATE TABLE test_m10b_proje.urun AS SELECT * FROM test_m10b.urun ORDER BY eklenme_tarihi;
ALTER TABLE test_m10b_proje.urun ADD PRIMARY KEY (id);

VACUUM ANALYZE test_m10b.siparis; VACUUM ANALYZE test_m10b.urun;
VACUUM ANALYZE test_m10b.rezervasyon; VACUUM ANALYZE test_m10b_proje.urun;

SET search_path = test_m10b, egitim, public;  -- modül oturumu
