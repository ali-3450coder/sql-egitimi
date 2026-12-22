-- CAPSTONE — Helpdesk SaaS v2 · Kontrol veri seti (hd_girdi şeması)
-- Önkoşul: PostgreSQL 17 (boş bir veritabanı da olur: createdb hd_capstone).
-- Çalıştır: psql -d hd_capstone -f CAPSTONE/kabul/kontrol_verisi.sql   (tekrar çalıştırılabilir)
--
-- Bu şema bir "girdi" alanıdır: senin şeman DEĞİL. Kendi şemanı istediğin gibi tasarla;
-- hd_api.kontrol_verisini_yukle() fonksiyonun bu tabloları okuyup kendi tablolarına aktarır.
-- Kabul testleri (kabul_testleri.sql) beklenen sonuçları bu tablolardan kendisi hesaplar.
-- Tüm değerler deterministiktir (random() yok). Zamanlar tam dakikadır, +03 (Europe/Istanbul).
-- E-posta alanları example.com/example.org kullanır; gerçek kişi değildir.

DROP SCHEMA IF EXISTS hd_girdi CASCADE;
CREATE SCHEMA hd_girdi;

CREATE TABLE hd_girdi.parametre (ad text PRIMARY KEY, deger text NOT NULL);
INSERT INTO hd_girdi.parametre VALUES
  ('rapor_zamani', '2026-03-12 12:00:00+03'),   -- "şimdi" yerine kullanılacak sabit an
  ('saat_dilimi',  'Europe/Istanbul'),
  ('mesai_basla',  '09:00'),
  ('mesai_bitis',  '18:00');

CREATE TABLE hd_girdi.kiraci (id int PRIMARY KEY, ad text NOT NULL);
INSERT INTO hd_girdi.kiraci VALUES (1, 'Anka Lojistik'), (2, 'Bora Yazilim');

-- rol: musteri | ajan | yonetici ; yonetici_id: eskalasyon zincirinde bir üst kişi
CREATE TABLE hd_girdi.kullanici (
  id int PRIMARY KEY, kiraci_id int NOT NULL, ad text NOT NULL, eposta text NOT NULL,
  rol text NOT NULL, yonetici_id int
);
INSERT INTO hd_girdi.kullanici VALUES
  (101, 1, 'Deniz Arslan',   'deniz.arslan@anka.example.com',   'ajan',     103),
  (102, 1, 'Ece Yildiz',     'ece.yildiz@anka.example.com',     'ajan',     103),
  (103, 1, 'Mert Kaplan',    'mert.kaplan@anka.example.com',    'yonetici', 104),
  (104, 1, 'Selin Ozkan',    'selin.ozkan@anka.example.com',    'yonetici', NULL),
  (111, 1, 'Ayse Kara',      'ayse.kara@musteri.example.org',   'musteri',  NULL),
  (112, 1, 'Burak Tunc',     'burak.tunc@musteri.example.org',  'musteri',  NULL),
  (113, 1, 'Cem Aydin',      'cem.aydin@musteri.example.org',   'musteri',  NULL),
  (201, 2, 'Oya Demir',      'oya.demir@bora.example.com',      'ajan',     202),
  (202, 2, 'Kaan Sezer',     'kaan.sezer@bora.example.com',     'yonetici', 203),
  (203, 2, 'Lale Erdem',     'lale.erdem@bora.example.com',     'yonetici', 202),  -- kasıtlı döngü: 202 <-> 203
  (211, 2, 'Nil Aksoy',      'nil.aksoy@musteri.example.org',   'musteri',  NULL),
  (212, 2, 'Umut Celik',     'umut.celik@musteri.example.org',  'musteri',  NULL);

-- Dakika cinsinden SLA hedefleri; ölçüm MESAİ dakikasıyla yapılır (gereksinimler §3).
CREATE TABLE hd_girdi.sla_politika (
  kiraci_id int NOT NULL, oncelik text NOT NULL, ilk_yanit_dk int NOT NULL, cozum_dk int NOT NULL,
  PRIMARY KEY (kiraci_id, oncelik)
);
INSERT INTO hd_girdi.sla_politika VALUES
  (1, 'P1',  60,  480), (1, 'P2', 240, 1440), (1, 'P3', 480, 2700),
  (2, 'P1',  30,  240), (2, 'P2', 120,  960), (2, 'P3', 480, 2700);

-- Mesai sayılmayan günler (iki kiracı için ortak)
CREATE TABLE hd_girdi.tatil (tarih date PRIMARY KEY, ad text NOT NULL);
INSERT INTO hd_girdi.tatil VALUES ('2026-03-04', 'Ornek tatil gunu');

-- 30 ticket: tek id -> kiraci 1, çift id -> kiraci 2. 2026-02-27 (Cuma) 08:00'den itibaren 397 dk arayla.
CREATE TABLE hd_girdi.ticket (
  id int PRIMARY KEY, kiraci_id int NOT NULL, acan_id int NOT NULL,
  konu text NOT NULL, oncelik text NOT NULL, olusturma timestamptz NOT NULL
);
INSERT INTO hd_girdi.ticket
SELECT g,
       CASE WHEN g % 2 = 1 THEN 1 ELSE 2 END,
       CASE WHEN g % 2 = 1 THEN (ARRAY[111, 112, 113])[1 + g % 3] ELSE (ARRAY[211, 212])[1 + g % 4 / 2] END,
       'Talep ' || g || ': ' || (ARRAY['fatura sorunu', 'giris yapamiyorum', 'rapor hatali', 'entegrasyon hatasi', 'yavaslik'])[1 + g % 5],
       'P' || (1 + g % 3),
       timestamptz '2026-02-27 08:00:00+03' + make_interval(mins => g * 397)
FROM generate_series(1, 30) g;

-- Olay günlüğü. tur: yanit | durum | atama ; durum degeri: cozuldu | yeniden_acildi
CREATE TABLE hd_girdi.ticket_olay (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ticket_id int NOT NULL, zaman timestamptz NOT NULL, tur text NOT NULL, yapan_id int NOT NULL, deger text
);
-- (a) Müşteri ek mesajı (her 4. ticket, açılıştan 2 dk sonra) — personel yanıtı DEĞİLDİR; adı imza olarak içerir.
INSERT INTO hd_girdi.ticket_olay (ticket_id, zaman, tur, yapan_id, deger)
SELECT t.id, t.olusturma + interval '2 minutes', 'yanit', t.acan_id, 'Ek bilgi gonderiyorum. Saygilar, ' || k.ad
FROM hd_girdi.ticket t JOIN hd_girdi.kullanici k ON k.id = t.acan_id
WHERE t.id % 4 = 0;
-- (b) Atama (her ticket, açılıştan 1 dk sonra) — yanıt DEĞİLDİR
INSERT INTO hd_girdi.ticket_olay (ticket_id, zaman, tur, yapan_id, deger)
SELECT t.id, t.olusturma + interval '1 minute', 'atama',
       CASE WHEN t.kiraci_id = 1 THEN 103 ELSE 202 END,
       CASE WHEN t.kiraci_id = 1 THEN (ARRAY['101', '102'])[1 + t.id % 2] ELSE '201' END
FROM hd_girdi.ticket t;
-- (c) İlk personel yanıtı (7'nin katı olmayan ticket'lar)
INSERT INTO hd_girdi.ticket_olay (ticket_id, zaman, tur, yapan_id, deger)
SELECT t.id, t.olusturma + make_interval(mins => (t.id * 53) % 600 + 5), 'yanit',
       CASE WHEN t.kiraci_id = 1 THEN (ARRAY[101, 102])[1 + t.id % 2] ELSE 201 END,
       'Inceliyoruz.'
FROM hd_girdi.ticket t WHERE t.id % 7 <> 0;
-- (d) İkinci personel yanıtı (3'ün katları) — ilk yanıt DEĞİLDİR
INSERT INTO hd_girdi.ticket_olay (ticket_id, zaman, tur, yapan_id, deger)
SELECT t.id, t.olusturma + make_interval(mins => (t.id * 53) % 600 + 125), 'yanit',
       CASE WHEN t.kiraci_id = 1 THEN 103 ELSE 202 END, 'Ek kontrol yapildi.'
FROM hd_girdi.ticket t WHERE t.id % 7 <> 0 AND t.id % 3 = 0;
-- (e) Çözüm (yanıtı olan ve 5'in katı olmayan ticket'lar)
INSERT INTO hd_girdi.ticket_olay (ticket_id, zaman, tur, yapan_id, deger)
SELECT t.id, t.olusturma + make_interval(mins => (t.id * 53) % 600 + 5 + (t.id * 331) % 3000 + 30), 'durum',
       CASE WHEN t.kiraci_id = 1 THEN (ARRAY[101, 102])[1 + t.id % 2] ELSE 201 END, 'cozuldu'
FROM hd_girdi.ticket t WHERE t.id % 7 <> 0 AND t.id % 5 <> 0;
-- (f) Yeniden açılanlar: 12 yeniden açıldı ve hâlâ açık; 16 yeniden açıldı ve tekrar çözüldü
INSERT INTO hd_girdi.ticket_olay (ticket_id, zaman, tur, yapan_id, deger)
SELECT o.ticket_id, o.zaman + interval '30 minutes', 'durum', t.acan_id, 'yeniden_acildi'
FROM hd_girdi.ticket_olay o JOIN hd_girdi.ticket t ON t.id = o.ticket_id
WHERE o.tur = 'durum' AND o.deger = 'cozuldu' AND o.ticket_id IN (12, 16);
INSERT INTO hd_girdi.ticket_olay (ticket_id, zaman, tur, yapan_id, deger)
SELECT o.ticket_id, o.zaman + interval '90 minutes', 'durum', 201, 'cozuldu'
FROM hd_girdi.ticket_olay o
WHERE o.tur = 'durum' AND o.deger = 'yeniden_acildi' AND o.ticket_id = 16;

ANALYZE hd_girdi.ticket;
ANALYZE hd_girdi.ticket_olay;
