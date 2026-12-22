-- M15a tezgâhı — View ve Materialized View
-- Önkoşul: seed/schema_pg.sql + seed/fixtures.sql + seed/perf_harness.sql yüklü. Rol oluşturma yetkisi (CREATEROLE/superuser) gerekir.
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m15a.sql   (tekrar çalıştırılabilir; modülün oluşturduğu view/matview'ler de silinir)
DROP SCHEMA IF EXISTS test_m15a CASCADE;
DROP ROLE IF EXISTS m15a_analist;
CREATE SCHEMA test_m15a;

-- Örnek 5-8, 17: güncellenebilir view deneyleri (sütun sırası Örnek 7'nin hata satırıyla aynı: id, ad, fiyat, aktif, satici_id)
CREATE TABLE test_m15a.urun (
  id serial PRIMARY KEY, ad text NOT NULL, fiyat numeric(10,2) NOT NULL,
  aktif boolean NOT NULL DEFAULT true, satici_id int NOT NULL
);
INSERT INTO test_m15a.urun (ad, fiyat, aktif, satici_id) VALUES
  ('Klavye', 450, true, 1), ('Mouse', 300, true, 1), ('Monitor', 4500, true, 2), ('Kulaklik', 800, false, 2);
CREATE VIEW test_m15a.v_aktif AS SELECT id, ad, fiyat, satici_id FROM test_m15a.urun WHERE aktif;

-- §8.3: maddeleştirme örneğinin kaynağı (kimlik taşıyan hassas tablo)
CREATE TABLE test_m15a.hassas_tablo (id int PRIMARY KEY, musteri_kimlik text NOT NULL, bolge text NOT NULL, tutar numeric(10,2) NOT NULL);
INSERT INTO test_m15a.hassas_tablo SELECT g, 'TCKN-' || lpad(g::text, 11, '0'), (ARRAY['Kuzey','Guney','Bati'])[1 + g % 3], g * 10 FROM generate_series(1, 30) g;

-- §8.4: security_barrier deneyi
CREATE TABLE test_m15a.hesap_notu (id int PRIMARY KEY, sahip text NOT NULL, not_metni text NOT NULL);
INSERT INTO test_m15a.hesap_notu VALUES (1,'ali','ali notu'),(2,'ayse','ayse GIZLI'),(3,'ayse','ayse GIZLI 2');
CREATE TABLE test_m15a.casus_log (deger text);

-- Modül oturumu: aşağıdaki SET satırını psql oturumunda bir kez çalıştır; §7-§8 tuzaklarındaki öneksiz adlar (urun, v_ucuz, mv_panel…) test_m15a'dan okunur.
SET search_path = test_m15a, egitim, public;  -- modül oturumu
