-- M18 tezgâhı — Capstone: çok kiracılı helpdesk (M18a'nın bitmiş şeması = M18b'nin devraldığı hâl)
-- Önkoşul: boş/var olan bir sql_egitim veritabanı (egitim şeması gerekmez).
-- Çalıştır: psql -d sql_egitim -f seed/tezgah/m18.sql   (tekrar çalıştırılabilir; ~1 dakika)
-- Hacim: kiraci 4 · kullanici 200 · proje 12 · etiket 40 · ticket 150.000 · atama 150.000
--        ticket_etiket 150.000 · durum_gecmisi ~235K · yorum ~247K · kuyruk (kiracı 1'in açık işleri)
-- Rastgelelik setseed ile sabitlendi; sayılar modülde yazanlardan birkaç birim farklı olabilir
-- (modül çıktıları yazarın kendi üretiminden alındı). İkincil index YOKTUR: M18b onları ölçerek ekler.
DROP SCHEMA IF EXISTS test_m18 CASCADE;
CREATE SCHEMA test_m18;
SET search_path = test_m18;

-- ---------- M18a Örnek 1: çekirdek tablolar ----------
CREATE DOMAIN eposta_t AS text CHECK (VALUE ~ '^[^@]+@[^@]+\.[^@]+$');

CREATE TABLE kiraci (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ad text NOT NULL UNIQUE,
  plan text NOT NULL DEFAULT 'free' CHECK (plan IN ('free','pro','enterprise')),
  olusturma timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE kullanici (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  eposta eposta_t NOT NULL,
  ad text NOT NULL,
  rol text NOT NULL DEFAULT 'uye' CHECK (rol IN ('uye','ajan','yonetici')),
  aktif boolean NOT NULL DEFAULT true,
  UNIQUE (kiraci_id, eposta)
);
CREATE TABLE proje (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  ad text NOT NULL,
  UNIQUE (kiraci_id, ad)
);
CREATE TABLE etiket (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  ad text NOT NULL,
  ust_etiket_id int REFERENCES etiket(id),              -- self-ref ağaç (M07)
  UNIQUE (kiraci_id, ad),
  CHECK (ust_etiket_id IS DISTINCT FROM id)
);

-- ---------- M18a Örnek 2: ticket ve bağlı tablolar ----------
CREATE TABLE ticket (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kiraci_id int NOT NULL REFERENCES kiraci(id),
  proje_id int NOT NULL REFERENCES proje(id),
  acan_id int NOT NULL REFERENCES kullanici(id),
  baslik text NOT NULL,
  oncelik text NOT NULL DEFAULT 'orta' CHECK (oncelik IN ('dusuk','orta','yuksek','kritik')),
  durum text NOT NULL DEFAULT 'acik' CHECK (durum IN ('acik','islemde','beklemede','cozuldu','kapandi')),
  acilis timestamptz NOT NULL DEFAULT now(),
  cozulme timestamptz,
  CHECK (cozulme IS NULL OR cozulme >= acilis)
);
CREATE TABLE ticket_etiket (
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  etiket_id int NOT NULL REFERENCES etiket(id),
  PRIMARY KEY (ticket_id, etiket_id)
);
CREATE TABLE atama (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  ajan_id int NOT NULL REFERENCES kullanici(id),
  atanma timestamptz NOT NULL DEFAULT now(),
  aktif boolean NOT NULL DEFAULT true
);
CREATE TABLE durum_gecmisi (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  eski text,
  yeni text NOT NULL CHECK (yeni IN ('acik','islemde','beklemede','cozuldu','kapandi')),
  an timestamptz NOT NULL DEFAULT now(),
  degistiren int REFERENCES kullanici(id)
);
CREATE TABLE yorum (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ticket_id bigint NOT NULL REFERENCES ticket(id),
  yazan_id int NOT NULL REFERENCES kullanici(id),
  an timestamptz NOT NULL DEFAULT now(),
  metin text NOT NULL
);
CREATE TABLE denetim_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tablo text NOT NULL, islem text NOT NULL, kayit_id text, aktor text NOT NULL,
  an timestamptz NOT NULL DEFAULT now()
);

-- ---------- Çekirdek veri ----------
SELECT setseed(0.18);
INSERT INTO kiraci (ad, plan) VALUES ('Acme','enterprise'), ('Globex','pro'), ('Initech','pro'), ('Umbrella','free');

-- kiracı başına 50 kullanıcı: 1 yönetici, 10 ajan, 39 üye
INSERT INTO kullanici (kiraci_id, eposta, ad, rol)
SELECT k.id, 'k' || k.id || '_u' || g || '@' || lower(k.ad) || '.test', k.ad || ' Kisi ' || g,
       CASE WHEN g = 1 THEN 'yonetici' WHEN g <= 11 THEN 'ajan' ELSE 'uye' END
FROM kiraci k CROSS JOIN generate_series(1, 50) g ORDER BY k.id, g;

INSERT INTO proje (kiraci_id, ad)
SELECT k.id, p FROM kiraci k CROSS JOIN unnest(ARRAY['Web','Mobil','Altyapi']) p ORDER BY k.id;

-- kiracı başına 10 etiket: 3 kök, 5 çocuk, 2 torun
INSERT INTO etiket (kiraci_id, ad) SELECT k.id, e FROM kiraci k CROSS JOIN unnest(ARRAY['Hata','Talep','Soru']) e ORDER BY k.id;
INSERT INTO etiket (kiraci_id, ad, ust_etiket_id)
SELECT e.kiraci_id, c.ad, e.id FROM etiket e
JOIN (VALUES ('Hata','Arayuz'),('Hata','Performans'),('Hata','Guvenlik'),('Talep','Ozellik'),('Soru','Faturalama')) c(ust, ad) ON c.ust = e.ad
ORDER BY e.kiraci_id, e.id;
INSERT INTO etiket (kiraci_id, ad, ust_etiket_id)
SELECT e.kiraci_id, c.ad, e.id FROM etiket e
JOIN (VALUES ('Performans','Yavas Sorgu'),('Guvenlik','Yetki')) c(ust, ad) ON c.ust = e.ad
ORDER BY e.kiraci_id, e.id;

-- ---------- M18a Örnek 3: 150K ticket (rastgelelik satıra korele) ----------
INSERT INTO ticket (kiraci_id, proje_id, acan_id, baslik, oncelik, durum, acilis, cozulme)
SELECT k.id,
       pa.arr[1+floor(rr.r1*array_length(pa.arr,1))::int],
       ua.arr[1+floor(rr.r2*array_length(ua.arr,1))::int],
       'Ticket #' || g || CASE WHEN rr.r3 < 0.02 THEN ' performans sorunu' ELSE '' END,
       (ARRAY['dusuk','orta','orta','yuksek','kritik'])[1+floor(rr.r4*5)::int],
       (ARRAY['acik','islemde','beklemede','cozuldu','kapandi','kapandi','cozuldu'])[1+floor(rr.r5*7)::int],
       timestamptz '2024-01-01' + (rr.r6*730)*interval '1 day', NULL
FROM kiraci k
JOIN (VALUES (1,60000),(2,45000),(3,30000),(4,15000)) cnt(kid,n) ON cnt.kid = k.id
CROSS JOIN LATERAL (SELECT array_agg(id ORDER BY id) arr FROM proje WHERE kiraci_id = k.id) pa
CROSS JOIN LATERAL (SELECT array_agg(id ORDER BY id) arr FROM kullanici WHERE kiraci_id = k.id) ua
CROSS JOIN LATERAL generate_series(1, cnt.n) g
CROSS JOIN LATERAL (SELECT random() r1, random() r2, random() r3, random() r4, random() r5, random() r6
                    WHERE g IS NOT NULL) rr
ORDER BY k.id, g;

-- çözülen/kapanan ticket'ların çözülme anı (öncelik ne kadar yüksekse o kadar hızlı)
UPDATE ticket SET cozulme = acilis + (random() * CASE oncelik WHEN 'kritik' THEN 48 WHEN 'yuksek' THEN 120
                                                  WHEN 'orta' THEN 300 ELSE 600 END) * interval '1 hour'
WHERE durum IN ('cozuldu','kapandi');

-- ---------- M18a Örnek 4: bağlı tablolar (ajan/yazan/etiket daima ticket'ın kiracısından) ----------
WITH ajanlar AS (SELECT kiraci_id, array_agg(id ORDER BY id) arr FROM kullanici WHERE rol = 'ajan' GROUP BY kiraci_id)
INSERT INTO atama (ticket_id, ajan_id, atanma, aktif)
SELECT t.id, a.arr[1+floor(random()*array_length(a.arr,1))::int], t.acilis + (random()*2)*interval '1 hour', true
FROM ticket t JOIN ajanlar a ON a.kiraci_id = t.kiraci_id ORDER BY t.id;

INSERT INTO durum_gecmisi (ticket_id, eski, yeni, an)
SELECT id, NULL, 'acik', acilis FROM ticket ORDER BY id;
INSERT INTO durum_gecmisi (ticket_id, eski, yeni, an)
SELECT id, 'acik', durum, cozulme FROM ticket WHERE cozulme IS NOT NULL ORDER BY id;

WITH kisiler AS (SELECT kiraci_id, array_agg(id ORDER BY id) arr FROM kullanici GROUP BY kiraci_id)
INSERT INTO yorum (ticket_id, yazan_id, an, metin)
SELECT t.id, ki.arr[1+floor(random()*array_length(ki.arr,1))::int], t.acilis + (s * random() * 24)*interval '1 hour', 'yorum ' || s
FROM ticket t JOIN kisiler ki ON ki.kiraci_id = t.kiraci_id
CROSS JOIN generate_series(1, 3) s
WHERE random() < 0.55
ORDER BY t.id, s;

WITH etiketler AS (SELECT kiraci_id, array_agg(id ORDER BY id) arr FROM etiket GROUP BY kiraci_id)
INSERT INTO ticket_etiket (ticket_id, etiket_id)
SELECT t.id, e.arr[1+floor(random()*array_length(e.arr,1))::int]
FROM ticket t JOIN etiketler e ON e.kiraci_id = t.kiraci_id ORDER BY t.id;

-- ---------- M18a Örnek 5: kiracı bütünlüğü — bileşik FK ----------
ALTER TABLE proje     ADD CONSTRAINT proje_kiraci_id_uq     UNIQUE (kiraci_id, id);
ALTER TABLE kullanici ADD CONSTRAINT kullanici_kiraci_id_uq UNIQUE (kiraci_id, id);
ALTER TABLE ticket ADD CONSTRAINT ticket_proje_kiraci_fk FOREIGN KEY (kiraci_id, proje_id) REFERENCES proje (kiraci_id, id);
ALTER TABLE ticket ADD CONSTRAINT ticket_acan_kiraci_fk  FOREIGN KEY (kiraci_id, acan_id)  REFERENCES kullanici (kiraci_id, id);

-- ---------- M18b Bölüm C'nin izole kuyruk tezgâhı ----------
CREATE TABLE kuyruk AS SELECT id, durum, acilis FROM ticket WHERE kiraci_id = 1 AND durum = 'acik';
ALTER TABLE kuyruk ADD PRIMARY KEY (id);

VACUUM ANALYZE;

SET search_path = test_m18, public;  -- modül oturumu
