---
title: "CMP-03b — Cevap Anahtarı"
type: cevap
modul: "[[CMP03b_indexin_ikinci_yuzu|CMP03b]]"
---

# CMP-03b — Cevap Anahtarı

> MySQL cevapları modülün MySQL 8.4 ölçümlerine dayanır; bu cevap anahtarı hazırlanırken MySQL yeniden çalıştırılmadı. C.3'ün düzeltilmiş deney prosedürünün yeni çıktısı MySQL 8.4'te henüz ölçülmedi (bkz. modül notu).

## Kontrol soruları

**1.** InnoDB `REPEATABLE READ`'de koşulu index'le daraltamadığında **taradığı her kaydı** (ve aralıklarını, `supremum` dahil) kilitler: 20 satırlık tabloda 20 kayıt + supremum = 21. Tablo 200 satır olursa ~201 kilit — sayı **taranan** satıra bağlıdır. PostgreSQL yalnız **güncellediği** 4 satırı kilitler (`xmax`); taranıp koşulu sağlamayan satırlar kilitlenmez → sayı tablo boyutundan bağımsızdır. MySQL'de koşul sütununa (`depo`) index eklemek kilitleri koşulu sağlayan aralığa indirir.

**2.** Ayrı ölçülmesi gerekenler: (a) geçici tablonun **diske çevrilip çevrilmediği** (`Created_tmp_disk_tables` deltası), (b) bellek içi sınırların değeri (`tmp_table_size`, `temptable_max_ram`, `temptable_max_mmap`), (c) **süre** farkı (üçer koşum). `memory/temptable/physical_disk` sayacı yalnız TempTable'ın mmap taşma dosyalarını sayar; taşma InnoDB disk geçici tablosuna olduğunda bu sayaç sıfır kalır → "diske düşmedi" kanıtı geçersizdi. İddiayı yine de çürüten ölçüm: diske çevrilme **zorlandığında** (`Created_tmp_disk_tables` deltası 1) sürenin ölçülebilir biçimde **değişmemesi** — yavaşlığın açıklaması diske taşma değildir.

**3.** Plan: `Window aggregate: row_number() OVER (ORDER BY musteri_id)` → `Sort: siparis.musteri_id` → `Covering index scan ... ix_siparis_musteri`. MySQL'in optimizer'ı index sırasını **window fonksiyonunun sıralama gereksinimi** için kullanmaz: window adımı kendi `Sort`'unu her zaman ekler (CMP-01 T7 ile aynı davranış) ve sonucu `Materialize` ile ara tabloya yazar. Düz `ORDER BY musteri_id` için ise optimizer'ın klasik "index sırasıyla sırala" (filesort'tan kaçınma) optimizasyonu devrededir → `Sort` yok. Fark mekanizmanın hangi kod yolunda olduğudur: sıralama-için-index optimizasyonu `ORDER BY`'da var, window'da yok.

**4.** Kaynak, iç tarafın **döngü başına** okuduğu satır sayısıdır — PG `Limit` altında `Index Scan` (`rows=3 loops=730`: her gün için index'ten yalnız 3 girdi), MySQL'de ise iç adım her grup için grubun **tamamını** (≈1369 satır) maddeleştirip sıralar (`rows≈1369 loops=730`). Grup boyutu 13 690'a çıkarsa PG'nin süresi neredeyse **değişmez** (yine 3 girdi/döngü), MySQL'in süresi grup boyutuyla yaklaşık **doğrusal** artar (~10×).

**5.** Geçici tablo RAM'de kaldığı hâlde (diske çevrilme yok) MySQL'in yine ~6.5× yavaş kaldığını gösteren ölçüm. Doğru açıklama: maddeleştirmenin bedeli disk G/Ç'si değil, **satırları kopyalama, ara yapıya yazma ve tekrar okuma/sıralama** işinin kendisidir; PG aynı sorguda veriyi bir akış (pipeline) olarak işler ve ara yapı kurmaz.

## Laboratuvar çözüm notları

- PostgreSQL tezgâhı: `seed/tezgah/cmp03b.sql` (`stok` depo toplamları 340/380/420/460/500 — elle doğrulanabilir).
- Kilit hacmi deneylerinde iki motorda aynı `UPDATE`'i çalıştır ve kilit sayısını katalogdan oku (MySQL `performance_schema.data_locks`; PG `pg_locks` + değişen satır sayısı); sonra koşul sütununa index ekleyip tekrarla.
- Her performans iddiası için "ne ölçülmeli" listesini (sayaç + süre + yapılandırma) yaz; tek bir sayaçla sonuç çıkarma.

[⬅️ Modül](../modules/CMP03b_indexin_ikinci_yuzu.md) · [Cevap dizini](README.md)
