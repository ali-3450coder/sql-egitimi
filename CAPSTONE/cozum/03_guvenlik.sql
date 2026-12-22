-- CAPSTONE referans çözümü · 3/3 Güvenlik (rol, yetki, RLS)
-- Önkoşul: 01_sema.sql + 02_api.sql; rol oluşturma yetkisi.
-- Çalıştır: psql -d hd_capstone -f CAPSTONE/cozum/03_guvenlik.sql   (tekrar çalıştırılabilir)
--
-- Uygulama rolü hd_uygulama: girişsiz (NOLOGIN) bir "grup" rolüdür; gerçek bağlantı rolü bunun üyesi olur:
--   CREATE ROLE hd_app LOGIN PASSWORD '...' IN ROLE hd_uygulama;   -- parolayı depoya yazma
-- Her istekte: BEGIN; SET LOCAL app.kiraci = '<kiraci_id>'; ...; COMMIT;   (havuzda SET değil SET LOCAL — M16b)

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'hd_uygulama') THEN
    CREATE ROLE hd_uygulama NOLOGIN;
  END IF;
END $$;

REVOKE ALL ON SCHEMA hd, hd_api FROM PUBLIC;
GRANT USAGE ON SCHEMA hd, hd_api TO hd_uygulama;

-- security_invoker görünümler alttaki tablolara çağıranın yetkisiyle erişir: okuma yetkisi gerekir,
-- satır görünürlüğünü RLS sınırlar. Yönetim fonksiyonları (yükleme, KVKK, arşiv) uygulamaya AÇILMAZ.
GRANT SELECT ON hd.ticket, hd.ticket_arsiv, hd.ticket_olay, hd.kullanici, hd.sla_politika,
                hd.tatil, hd.ayar, hd.v_ticket_durum TO hd_uygulama;
GRANT SELECT ON hd_api.v_ticket, hd_api.v_ticket_arsiv, hd_api.v_sla, hd_api.v_sla_ozet TO hd_uygulama;
GRANT INSERT ON hd.ticket_olay TO hd_uygulama;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA hd_api FROM PUBLIC;
GRANT EXECUTE ON FUNCTION hd_api.eskalasyon_zinciri(bigint) TO hd_uygulama;

-- Kiracı kimliği yoksa (ayar boş/tanımsız) karşılaştırma NULL → hiçbir satır görünmez (fail-closed).
CREATE OR REPLACE FUNCTION hd.aktif_kiraci() RETURNS bigint
LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('app.kiraci', true), '')::bigint $$;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['ticket', 'ticket_arsiv', 'ticket_olay', 'kullanici', 'sla_politika'] LOOP
    EXECUTE format('ALTER TABLE hd.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE hd.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('DROP POLICY IF EXISTS kiraci_izolasyonu ON hd.%I', t);
    EXECUTE format('CREATE POLICY kiraci_izolasyonu ON hd.%I USING (kiraci_id = hd.aktif_kiraci()) '
                   'WITH CHECK (kiraci_id = hd.aktif_kiraci())', t);
  END LOOP;
END $$;
-- Not: FORCE, tablo sahibine de RLS uygular. Süper kullanıcı ve BYPASSRLS rolleri yine de atlar:
-- yönetim fonksiyonları ve kabul testleri bu yüzden sahip/süper kullanıcıyla çalışır.
