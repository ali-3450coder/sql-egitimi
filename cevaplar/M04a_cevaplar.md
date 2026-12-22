---
title: "M04a — Cevap Anahtarı"
type: cevap
modul: "[[M04a_join_mekanigi|M04a]]"
---

# M04a — Cevap Anahtarı

> Süreler makineye göre değişir; cevaplar **yapıyı** (düğüm, `Batches`, `loops`) hedefler.

## Kontrol soruları

**1.** Hash tablosu `work_mem × hash_mem_multiplier` sınırına sığmadı; build tarafı 64 parçaya (batch) bölündü ve parçalar geçici dosyalara yazılıp tekrar okundu. Yavaşlık ek disk/önbellek G/Ç'sinden gelir. Düzeltme: o sorgu için belleği artır (`SET LOCAL work_mem = '64MB'` bir işlem içinde) ya da build tarafını küçült (daha seçici filtre, daha az sütun, doğru tahmin). Risk: `work_mem` **düğüm başına, işlem başına** bir sınırdır — sunucu genelinde büyütmek, çok bağlantı × çok düğümde belleği tüketir.

**2.** Aritmetik aynı, anlam farklı. Nested Loop içinde `loops=5`: iç düğüm **5 kez yeniden çalıştı**, her seferde ortalama 100 satır → toplam ~500. `Gather` altında `loops=5`: düğüm 5 süreçte (worker'lar + lider) **birer kez** çalıştı ve iş bölündü; `rows=100` süreç başına ortalamadır → toplam ~500.

**3.** Düğümler 0.1 ms, buffer sayısı küçük, ama yürütme 80 ms: zaman sorgunun kendisinde değil — en olası neden **JIT derlemesi** (planın altındaki `JIT:` bölümünde `Timing: ... Total` satırı). Kanıt: `SET jit = off;` ve aynı `EXPLAIN ANALYZE`'ı tekrarla; süre düğüm toplamına iner. (Diğer adaylar: trigger süresi — `Trigger ...: time=` satırı.)

**4.** `Materialize` iç tarafın çıktısını bir kez belleğe alır: `Materialize` düğümünde `loops=N`, altındaki tarama `loops=1`. `enable_material=off` ile ara bellek kalkar ve iç **tarama** dış satır sayısı kadar yeniden çalışır: altındaki düğümde `loops=N`, süre ve buffer sayısı buna göre artar.

**5.** Dış tarafın **tahmini satır sayısı** (filtrenin seçiciliği). Az satır döndüren dış taraf + iç tarafta index → Nested Loop (her dış satır için bir index araması ucuz). Çok satır → Hash Join (tek geçişte build + probe). Örnek 6 ile 9 arasındaki fark `WHERE` koşulunun daralttığı satır sayısıdır.

## Laboratuvar çözüm notları

- **SV1:** Varsayılan ayarlarda `Batches: 1`; paralel planda `rows=333333 loops=3` → ~1 000 000 satır.
- **SV2:** `Batches` ilk olarak hash tablosu `work_mem × hash_mem_multiplier`'ı aşınca 1'den büyür (bu tezgâhta 4MB ile 1MB arasında). Batch sayısı ile süre **doğrusal değildir** — veri işletim sistemi önbelleğinde kaldığı sürece ceza küçüktür (bkz. modülün "diske taşma ~1.7×" ölçümü). `Memory Usage` sınırı biraz aşabilir: sınır hash tablosu için kontrol edilir, batch'leme kararı ve bucket dizisi ek bellek kullanır.
- **SV3:** (1) `enable_hashjoin/mergejoin/nestloop` bayraklarını ikişer ikişer kapat (`SET jit = off` ile). (2) `SET enable_indexscan = off; SET enable_bitmapscan = off;` → Merge Join altında iki `Sort` görünür; Örnek 6'da girdiler index'ten sıralı geldiği için `Sort` yoktu. (3) `SET enable_material = off` farkını Soru 4'teki gibi göster. (4) Eşitlik dışı bir koşulla join (`ON s.tutar > m.id`) — `Rows Removed by Join Filter`, iç taraftan okunup koşulu sağlamayan satır sayısıdır. (5) Dış tarafı çok daraltan bir filtre (`WHERE s.musteri_id < 10`) ile NL'nin Hash'i yendiğini üçer koşumla göster.
- **SV4:** `work_mem='64kB'`'da hem `Hash` hem `HashAggregate` batch'lere bölünür (`Batches:` / `Disk Usage:` satırları); `256MB`'da ikisi de 1 batch. Kök neden tek satır: `Buckets: ... Batches: N ...`. Sunucu genelinde `256MB`: 200 bağlantı × birden çok bellek düğümü → onlarca GB, OOM riski; doğrusu sorgu/rol bazında `SET LOCAL` ya da `ALTER ROLE rapor SET work_mem`. Her bellek kullanan düğüm `work_mem`'i **ayrı ayrı** kullanır (paylaşmaz). Tuzak avı: `enable_hashjoin=off` maliyeti şişirip JIT eşiğini aştırır; `jit=off` ile görülen fark sorgunun değil derlemenin süresidir.

[⬅️ Modül](../modules/M04a_join_mekanigi.md) · [Cevap dizini](README.md)
