-- CAPSTONE referans çözümü · Performans veri seti (aşama 5)
-- Önkoşul: 01–03 kurulu. Kontrol verisinin ÜZERİNE yazar: kabul testlerinden önce kontrol_verisini_yukle() çağır.
-- Çalıştır: psql -d hd_capstone -f CAPSTONE/cozum/04_perf_veri.sql   (~200 000 ticket, ~1 000 000 olay)
-- Deterministik: random() yok; tüm değerler id'den formülle üretilir.
SELECT hd_api.kontrol_verisini_yukle();

INSERT INTO hd.kiraci SELECT k, 'Perf Kiraci ' || k FROM generate_series(10, 59) k;
INSERT INTO hd.sla_politika SELECT k, o, d, d * 8 FROM generate_series(10, 59) k,
  (VALUES ('P1', 60), ('P2', 240), ('P3', 480)) v(o, d);
INSERT INTO hd.kullanici (id, kiraci_id, ad, eposta, rol, yonetici_id)
SELECT 100000 + k * 100 + u, k, 'Perf Kisi ' || k || '-' || u, 'perf' || k || '-' || u || '@ornek.example',
       CASE WHEN u <= 5 THEN 'ajan' ELSE 'musteri' END, NULL
FROM generate_series(10, 59) k, generate_series(1, 60) u;

INSERT INTO hd.ticket (id, kiraci_id, acan_id, konu, oncelik, olusturma)
SELECT 1000 + g, 10 + g % 50, 100000 + (10 + g % 50) * 100 + 6 + g % 55,
       'Perf talep ' || g, 'P' || (1 + g % 3),
       timestamptz '2026-01-05 09:00+03' + make_interval(mins => (g * 7) % 120000)
FROM generate_series(1, 200000) g;

-- Her ticket: atama + yanıt + (çoğunda) çözüm + bir müşteri mesajı + ek yanıt = ~5 olay
INSERT INTO hd.ticket_olay (id, kiraci_id, ticket_id, zaman, tur, yapan_id, deger)
SELECT 1000000 + t.id * 10 + v.n, t.kiraci_id, t.id,
       t.olusturma + make_interval(mins => (v.dk + (t.id * 13) % 400)::int),
       v.tur, CASE WHEN v.tur = 'yanit' AND v.n = 4 THEN t.acan_id ELSE 100000 + t.kiraci_id * 100 + 1 + t.id % 5 END,
       v.deger
FROM hd.ticket t
CROSS JOIN (VALUES (1, 1, 'atama', '1'), (2, 30, 'yanit', 'Inceliyoruz.'), (3, 300, 'yanit', 'Ek kontrol.'),
                   (4, 5, 'yanit', 'Ek bilgi.'), (5, 900, 'durum', 'cozuldu')) v(n, dk, tur, deger)
WHERE t.id >= 1000 AND (v.n <> 5 OR t.id % 6 <> 0);

ANALYZE hd.ticket; ANALYZE hd.ticket_olay; ANALYZE hd.kullanici;
SELECT (SELECT count(*) FROM hd.ticket) AS ticket, (SELECT count(*) FROM hd.ticket_olay) AS olay;
