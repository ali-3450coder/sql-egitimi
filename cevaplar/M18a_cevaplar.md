---
title: "M18a — Cevap Anahtarı"
type: cevap
modul: "[[M18a_capstone_tasarim|M18a]]"
---

# M18a — Cevap Anahtarı

## Kontrol soruları

**1.** `ticket.proje_id REFERENCES proje(id)` yalnız projenin **var olduğunu** denetler, hangi kiracıya ait olduğunu değil: kiracı 1'in ticket'ı kiracı 2'nin projesini gösterebilir. Şema düzeyi çözüm **bileşik FK**: `proje` üzerinde `UNIQUE (kiraci_id, id)` ve `ticket` üzerinde `FOREIGN KEY (kiraci_id, proje_id) REFERENCES proje (kiraci_id, id)` — referans artık kiracıyı da eşleştirmek zorunda (Örnek 5).

**2.** `random()` alt sorgu/`generate_series` argümanında satıra bağlı değilse planner onu **bir kez** hesaplar (korelasyonsuz ifade) → her ticket aynı sayıyı alır. Düzeltme: üreteci dış satıra bağla — `CROSS JOIN LATERAL generate_series(1, floor(random() * 4)::int + 0 * t.id)` ya da sayıyı satır başına önceden hesapla (`SELECT id, floor(random()*4)::int AS n FROM ticket`), sonra `generate_series(1, n)` (Örnek 3–4, T2). Doğrula: `SELECT n, count(*) FROM (SELECT ticket_id, count(*) n FROM yorum GROUP BY 1) x GROUP BY n;` birden çok değer göstermeli.

**3.** Bir **bilinen-pozitif** test et: denetimin yakalaması gereken bir ihlali bilerek ekle (ya da bir işlem içinde kısıtı geçici kaldırıp kötü satır yaz), denetim 1 döndürmeli; sonra `ROLLBACK`. Sorgu bilinen ihlali de 0 gösteriyorsa bozuk demektir (yanlış join sütunu, ters koşul, `NULL` karşılaştırması) — Örnek 6.

**4.** Çok kiracılı sistemde aynı e-posta **farklı kiracılarda** ayrı kullanıcı olabilir (aynı kişi iki müşteri firmasında). `UNIQUE(eposta)` buna izin vermez ve ayrıca bir kiracıya, e-postanın başka bir kiracıda kayıtlı olduğunu (hata mesajıyla) sızdırır. `UNIQUE (kiraci_id, eposta)` tekilliği kiracı içinde zorlar (Örnek 1, T7). Büyük/küçük harf için `UNIQUE (kiraci_id, lower(eposta))` index'i ya da `citext`.

**5.** Referans verilen sütun kümesinde (`(kiraci_id, id)`) bir **`UNIQUE` ya da `PRIMARY KEY` kısıtı** (unique index) gerekir: FK, hedefteki satırın tek olduğunu ve hızlıca bulunabileceğini varsayar; PostgreSQL bunu olmadan `there is no unique constraint matching given keys for referenced table` hatası verir. `id` zaten PK olsa bile bileşik küme için ayrı `UNIQUE (kiraci_id, id)` gerekir (Örnek 5).

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m18.sql` (tam kurulum, PGlite'ta ~16 sn; 150 000 ticket, 4 kiracı).
- Her tasarım kararını üç parçayla teslim et: DDL, **ihlal denemesi ve gerçek hata**, ve bir **bilinen-pozitif** denetim sorgusu (0 → 1 → 0).
- Kiracı izolasyonunu iki düzeyde kanıtla: şema (bileşik FK'lar, `UNIQUE (kiraci_id, ...)`) ve satır erişimi (M18b'deki RLS).

[⬅️ Modül](../modules/M18a_capstone_tasarim.md) · [Cevap dizini](README.md)
