-- ============================================================
-- SQL EĞİTİM FIXTURE VERİSİ — PostgreSQL 17
-- Deterministik: her çalıştırmada aynı veri
-- SQLite/MySQL portları için tip dönüşümlerine dikkat
-- ============================================================

SET search_path = egitim;

-- Sıra sıfırla (idempotent)
TRUNCATE kategoriler, kullanicilar, adresler, urunler,
         siparisler, siparis_kalemleri, odemeler, yorumlar
  RESTART IDENTITY CASCADE;

-- ─── Kategoriler (self-ref hiyerarşi — M07 recursive CTE için) ──
INSERT INTO kategoriler (id, ad, ust_id) VALUES
(1,  'Elektronik',    NULL),
(2,  'Bilgisayar',    1),
(3,  'Telefon',       1),
(4,  'Laptop',        2),
(5,  'Masaüstü',      2),
(6,  'iPhone',        3),
(7,  'Android',       3),
(8,  'Giyim',         NULL),
(9,  'Kadin',         8),
(10, 'Erkek',         8);

SELECT setval('kategoriler_id_seq', 10);

-- ─── Kullanıcılar ─────────────────────────────────────────────
INSERT INTO kullanicilar (id, email, isim, soyisim, sifre_hash, rol, aktif) VALUES
(1,  'admin@egitim.io',    'Sistem',  'Yonetici', repeat('a',64), 'admin',   TRUE),
(2,  'satici1@egitim.io',  'Ali',     'Yilmaz',   repeat('b',64), 'satici',  TRUE),
(3,  'satici2@egitim.io',  'Ayse',    'Kaya',      repeat('c',64), 'satici',  TRUE),
(4,  'user1@egitim.io',    'Mehmet',  'Demir',     repeat('d',64), 'musteri', TRUE),
(5,  'user2@egitim.io',    'Fatma',   'Celik',     repeat('e',64), 'musteri', TRUE),
(6,  'user3@egitim.io',    'Can',     'Arslan',    repeat('f',64), 'musteri', TRUE),
(7,  'user4@egitim.io',    'Zeynep',  'Sahin',     repeat('g',64), 'musteri', TRUE),
(8,  'user5@egitim.io',    'Emre',    'Koc',       repeat('h',64), 'musteri', TRUE),
(9,  'user6@egitim.io',    'Selin',   'Kurt',      repeat('i',64), 'musteri', TRUE),
(10, 'inactive@egitim.io', 'Pasif',   'Kullanici', repeat('j',64), 'musteri', FALSE);

SELECT setval('kullanicilar_id_seq', 10);

-- ─── Adresler ─────────────────────────────────────────────────
INSERT INTO adresler (id, kullanici_id, baslik, sokak, sehir, posta_kodu, varsayilan) VALUES
(1, 4, 'Ev',  'Ataturk Cad. No:1',   'Istanbul',  '34000', TRUE),
(2, 5, 'Ev',  'Cumhuriyet Sok. No:5', 'Ankara',   '06000', TRUE),
(3, 6, 'Is',  'Bagcilar Mah. No:12', 'Izmir',     '35000', TRUE),
(4, 4, 'Is',  'Levent Plaza Kat:3',  'Istanbul',  '34330', FALSE);

SELECT setval('adresler_id_seq', 4);

-- ─── Ürünler ──────────────────────────────────────────────────
INSERT INTO urunler (id, kategori_id, satici_id, ad, aciklama, fiyat, stok_adedi, aktif) VALUES
(1,  4, 2, 'Dell XPS 15 Laptop',     'Intel i9, 32GB RAM, 1TB SSD', 45000.00, 12, TRUE),
(2,  4, 2, 'MacBook Pro 14 inc',     'Apple M3 Pro, 18GB Unified',  75000.00,  8, TRUE),
(3,  5, 3, 'PC Gaming Tower',        'RTX 4070, Ryzen 9 7900X',     25000.00,  5, TRUE),
(4,  6, 2, 'iPhone 15 Pro',          'A17 Pro, 256GB, Titanium',    55000.00, 20, TRUE),
(5,  7, 3, 'Samsung Galaxy S24',     'Snapdragon 8 Gen 3, 12GB',    35000.00, 15, TRUE),
(6,  7, 3, 'Pixel 8 Pro',            'Tensor G3, 12GB, 128GB',      30000.00,  7, TRUE),
(7,  2, 2, 'USB-C Hub 10 Port',      '4K HDMI, 100W PD, Gigabit',    1500.00, 50, TRUE),
(8,  2, 3, 'Mekanik Klavye Cherry',  'Cherry MX Red, RGB, TKL',      3500.00, 25, TRUE),
(9,  9, 3, 'Kadin Kislik Mont',      'Su gecirmez, %100 Polyester',  2800.00, 30, TRUE),
(10,10, 2, 'Erkek Spor Ayakkabi',    'Nike Air Max 270',             1800.00,  0, FALSE);

SELECT setval('urunler_id_seq', 10);

-- ─── Siparişler ───────────────────────────────────────────────
INSERT INTO siparisler (id, kullanici_id, adres_id, durum, toplam_tutar, olusturma) VALUES
(1,  4, 1, 'teslim_edildi', 45000.00, NOW() - INTERVAL '30 days'),
(2,  4, 1, 'teslim_edildi', 75000.00, NOW() - INTERVAL '20 days'),
(3,  5, 2, 'kargolandi',    55000.00, NOW() - INTERVAL '5 days'),
(4,  6, 3, 'odendi',        35000.00, NOW() - INTERVAL '2 days'),
(5,  7, NULL,'beklemede',    3500.00, NOW() - INTERVAL '1 day'),
(6,  8, NULL,'iptal',        1500.00, NOW() - INTERVAL '15 days'),
(7,  9, NULL,'teslim_edildi',30000.00,NOW() - INTERVAL '45 days'),
(8,  4, 1, 'teslim_edildi',  5300.00, NOW() - INTERVAL '60 days'),
(9,  5, 2, 'hazirlaniyor',  25000.00, NOW() - INTERVAL '3 days'),
(10, 6, 3, 'teslim_edildi', 38000.00, NOW() - INTERVAL '90 days');

SELECT setval('siparisler_id_seq', 10);

-- ─── Sipariş Kalemleri ────────────────────────────────────────
INSERT INTO siparis_kalemleri (siparis_id, urun_id, miktar, birim_fiyat) VALUES
(1,  1, 1, 45000.00),
(2,  2, 1, 75000.00),
(3,  4, 1, 55000.00),
(4,  5, 1, 35000.00),
(5,  8, 1,  3500.00),
(6,  7, 1,  1500.00),
(7,  6, 1, 30000.00),
(8,  7, 2,  1500.00),
(8,  8, 1,  2300.00),
(9,  3, 1, 25000.00),
(10, 5, 1, 35000.00),
(10, 7, 2,  1500.00);

-- ─── Ödemeler ─────────────────────────────────────────────────
INSERT INTO odemeler (siparis_id, yontem, tutar, durum) VALUES
(1,  'kredi_karti',  45000.00, 'basarili'),
(2,  'havale',       75000.00, 'basarili'),
(3,  'kredi_karti',  55000.00, 'basarili'),
(4,  'kredi_karti',  35000.00, 'basarili'),
(5,  'kapida_odeme',  3500.00, 'beklemede'),
(6,  'kredi_karti',   1500.00, 'iade'),
(7,  'havale',       30000.00, 'basarili'),
(8,  'kredi_karti',   5300.00, 'basarili'),
(9,  'havale',       25000.00, 'basarili'),
(10, 'kredi_karti',  38000.00, 'basarili');

-- ─── Yorumlar ─────────────────────────────────────────────────
INSERT INTO yorumlar (urun_id, kullanici_id, puan, baslik, icerik, onaylandi) VALUES
(1, 4, 5, 'Mukemmel laptop',   'Hizli, sessiz, ekrani cok guzel.',       TRUE),
(2, 4, 4, 'Pahali ama deger',  'M3 Pro cok hizli. Pil omru harika.',     TRUE),
(4, 5, 5, 'En iyi telefon',    'Kamera kalitesi inanilmaz.',             TRUE),
(5, 6, 3, 'Idare eder',        'Orta segment icin iyi ama pahali.',      TRUE),
(6, 7, 4, 'Kamera harika',     'Gece modunda rakipsiz.',                 FALSE),
(8, 8, 5, 'Cok iyi klavye',    'Cherry MX Red aksler yumusak.',          TRUE),
(1, 9, 4, 'Tavsiye ederim',    'Dell kalitesi her zaman tutarli.',       TRUE),
(3, 5, 2, 'Gurultulu fan',     'Yuk altinda fan sesi rahatsiz ediyor.',  TRUE);

-- ─── Sonuç raporu ─────────────────────────────────────────────
SELECT 'FIXTURE YUKLE TAMAM' AS durum,
       (SELECT count(*) FROM kategoriler)      AS kategoriler,
       (SELECT count(*) FROM kullanicilar)     AS kullanicilar,
       (SELECT count(*) FROM urunler)          AS urunler,
       (SELECT count(*) FROM siparisler)       AS siparisler,
       (SELECT count(*) FROM siparis_kalemleri)AS kalemler,
       (SELECT count(*) FROM odemeler)         AS odemeler,
       (SELECT count(*) FROM yorumlar)         AS yorumlar;
