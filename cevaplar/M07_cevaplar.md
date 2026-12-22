---
title: "M07 — Cevap Anahtarı"
type: cevap
modul: "[[M07_cte|M07]]"
---

# M07 — Cevap Anahtarı

## Kontrol soruları

**1.** `RECURSIVE` olmadan CTE adı kendi tanımı içinde görünmez; PostgreSQL onu sıradan bir tablo sanar → `ERROR: relation "s" does not exist` (PG 17'de doğrulandı). Düzeltme tek kelime: `WITH` → `WITH RECURSIVE`.

**2.** Özyineli terimin durma koşulu yok — sonsuza kadar satır üretir (yalnız dış sorgudaki `LIMIT` ya da `statement_timeout` durdurur). Düzeltme: özyineli terime koşul ekle — `SELECT n + 1 FROM s WHERE n < 100`.

**3.** `WorkTable Scan` özyineli terimin önceki turun sonuçlarını okuduğu düğümdür; `loops=5000` özyineli terimin (ya da içindeki join'in iç tarafının) 5000 kez çalıştığını gösterir — örn. bir Nested Loop'ta her çalışma tablosu satırı için bir arama. Join sütununda index yoksa her döngü tam tarama olur: süre ≈ döngü sayısı × tablo boyutu (karesel büyüme); index ile her döngü bir arama.

**4.** PG 11 ve öncesinde her CTE **her zaman** bir kez hesaplanıp saklanırdı (optimizasyon çiti): dış koşullar içeri itilemezdi. PG 12+'da yan etkisiz, özyinelemesiz ve **tek kez** başvurulan CTE inline edilir; çit ancak `AS MATERIALIZED` ile istenir. Kanıt: aynı sorguyu `WITH x AS (...)` ve `WITH x AS MATERIALIZED (...)` ile `EXPLAIN` et — ilkinde dış `WHERE` taramada `Filter`/`Index Cond` olarak görünür, ikincisinde `CTE Scan` + `Filter`.

**5.** Çevrimli grafta `UNION ALL` ile: PostgreSQL ve SQLite sonsuz döngüye girer (PostgreSQL'de `statement_timeout`'a kadar, SQLite'ta durdurulana kadar); MySQL 8.4 `cte_max_recursion_depth` (varsayılan 1000) sınırına ulaşınca **hata verir** — otomatik koruyan odur. Doğru çözüm her motorda: ziyaret edilen yolu tutup döngüyü elemek ya da PG 14+'da `CYCLE` yan tümcesi (modül §5 Örnek 10).

## Laboratuvar çözüm notları

SV görevleri §5 örneklerinin genişletmesidir; doğrulanmış çıktılar orada. Kontrol listesi:
- Her özyineli sorguda **durma koşulu** ve **döngü koruması** (yol dizisi / `CYCLE`) var mı?
- Hiyerarşide derinlik (`seviye + 1`) ve yol (`ARRAY[id]`, `yol || id`) sütunlarını üret; sonuç sayısını `count(*)` ile tablo satır sayısıyla karşılaştır.
- Performans iddiasını `EXPLAIN (ANALYZE)` ile kanıtla: özyineli join sütununda (`yonetici_id`, `ust_id`) index olmalı.
- CTE'nin inline edilip edilmediğini `MATERIALIZED` / `NOT MATERIALIZED` ile planda göster.

[⬅️ Modül](../modules/M07_cte.md) · [Cevap dizini](README.md)
