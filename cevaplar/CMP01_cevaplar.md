---
title: "CMP-01 — Cevap Anahtarı"
type: cevap
modul: "[[CMP01_window_functions_farklari|CMP01]]"
---

# CMP-01 — Cevap Anahtarı

> MySQL cevapları modülün MySQL 8.4 ölçümlerine dayanır; bu cevap anahtarı hazırlanırken MySQL yeniden çalıştırılmadı.

## Kontrol soruları

**1.** Telafi, grup numarasını `dense_rank()` ile üretip `grp - N` aralığını hesaplıyor. MySQL'de `dense_rank()` sonucu **`bigint unsigned`** tiptedir (`CREATE TABLE tip AS SELECT dense_rank() OVER (...) AS grp ...` sonrası `SHOW COLUMNS FROM tip` → `grp | bigint unsigned`). İlk grupta `grp = 1`: `1 - 1 = 0` geçerli bir işaretsiz değerdir, ama `1 - 2` negatif olur → `ERROR 1690 (22003): BIGINT UNSIGNED value is out of range in '(<cache>(g.grp) - 2)'`. İlk test (`1 PRECEDING`) hiçbir zaman negatif ara sonuç üretmediği için hatayı yakalayamadı — sınır değerleri test edilmeli. Çözüm: `CAST(grp AS SIGNED) - 2` (modülde PG yerleşiğiyle birebir: 200/200/350/550/650).

**2.** A: MySQL 8.4 `NULLS LAST` sözdizimini **desteklemez** → hata verir. (Sessiz değil.) B: MySQL aggregate `FILTER` yan tümcesini desteklemez → hata verir. İkisi de **hata** verir; ama A'nın yaygın "çözümü" — `NULLS LAST`'ı silmek — **sessiz yanlış** üretir: MySQL'de `DESC` sıralamada NULL'lar **sonda**, PG'de **başta**dır; ifadeyi kaldırınca PG'de sıra değişir. Taşınabilir yazım: `ORDER BY (skor IS NULL), skor DESC`; B için `count(CASE WHEN skor > 80 THEN 1 END) OVER ()`.

**3.** MySQL index'i okur (`Covering index scan on olay using ix_olay`) ama window adımının **`Sort` düğümü yerinde kalır** — index'in hazır sırasını window fonksiyonu için kullanmaz (T7). Cevabı veren satır: index sonrası MySQL planında `Covering index scan`'in **üstünde** hâlâ duran `Sort: olay.grup_id, olay.skor`. Süre bantları da örtüşür (675–790 ms vs 636–680 ms): güvenilir kazanç yok. PG'de aynı index `Sort`'u kaldırır (`Index Only Scan`, `Heap Fetches: 0`, ~1.55×). MySQL'de yol, window sayısını azaltmaktır.

**4.** `sum` **tersinir**dir: toplamdan çıkarılan bir değerin etkisi geri alınabilir (`t - x`). `max` tersinir değildir: çerçevenin en büyüğü satırın kendisiyse, onu "çıkarmak" ikinci en büyüğü bilmeyi gerektirir. §5 Örnek 5'in son satırında `max` = satırın kendi değeri (200.00) — `EXCLUDE CURRENT ROW` sonucu bir **başka** satırın değeri olmalıdır; `t - x` hilesinin bir karşılığı yoktur. Çözüm: korelasyonlu alt sorgu (`max(o2.skor) WHERE o2.grup = o.grup AND o2.id <> o.id`) ya da `ROW_NUMBER` ile ilk iki değeri bulup satır en büyükse ikinciyi seçmek — index şart (Soru 5).

**5.** Planda alt sorgunun (`SubPlan`) **hiç görünmemesi** ya da `never executed` olması: dış sorgu `count(*)` alt sorgunun değerini kullanmadığı için planner hedef listesindeki alt sorguyu **atar** → 0.4 ms "ölçülen" şey alt sorgusuz bir sayımdır. Düzeltme: alt sorgunun sonucunu tüket — `SELECT count(v)` ya da `sum(v)`; o zaman `SubPlan` `loops=5000` ile görünür ve gerçek maliyet (index'siz ~dakikalar, index'li ms) ölçülür.

## Laboratuvar çözüm notları

- PostgreSQL tezgâhı: `seed/tezgah/cmp01.sql`. MySQL tarafını aynı formüllerle kur.
- Her farkı üç sınıftan birine yerleştir: **sözdizimi** (hata verir), **semantik** (sessizce farklı sonuç — en tehlikelisi), **performans** (aynı sonuç, farklı maliyet). Semantik farkları 10 satırlık `satis`/`olcum` tablolarında elle doğrula.
- Ölçek karşılaştırmalarında iki motorun yapılandırmasını (bellek sınırları) yaz; sayıyı değil **yapıyı** taşı.

[⬅️ Modül](../modules/CMP01_window_functions_farklari.md) · [Cevap dizini](README.md)
