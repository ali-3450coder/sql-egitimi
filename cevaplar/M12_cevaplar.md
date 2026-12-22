---
title: "M12 — Cevap Anahtarı"
type: cevap
modul: "[[M12_window_functions|M12]]"
---

# M12 — Cevap Anahtarı

## Kontrol soruları

**S1.** `ORDER BY` varken varsayılan çerçeve `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`'dur: `last_value` her satırda **o satıra kadarki** son değeri, yani satırın kendi cirosunu (ve eşlerini) verir. Düzeltmeler:
```sql
last_value(ciro) OVER (PARTITION BY bolge ORDER BY ciro ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
max(ciro)        OVER (PARTITION BY bolge)
```
Tercih `max(...) OVER (PARTITION BY bolge)`: niyeti doğrudan söyler, çerçeve ve sıralama gerektirmez.

**S2.** (A) `WHERE` pencereden **önce** uygulanır: "ay 1 satırları içinde bölge toplamı" (yalnız ay 1). (B) pencere tüm aylar üzerinde hesaplanır, sonra ay 1 satırları gösterilir: "ay 1 satırlarının yanında bölgenin **tüm** aylardaki toplamı". Filtre hesaba dahil olmalıysa (A), bağlam (pay/oran: "bu ayın yıllık toplamdaki payı") gerekiyorsa (B).

**S3.** `row_number` → tam **10** satır (eşitlerden biri keyfi olarak dışarıda kalır, sonuç deterministik değil); `rank` → **11** satır (iki ürün de 10. sırada; sonraki sıra 12 olurdu); `dense_rank <= 10` → en az 11 satır (10 **farklı** fiyat düzeyi; eşitler varsa daha fazla). İş kuralı "eşit fiyatlı ürünlerden birini keyfi olarak düşürme" ise `rank`; "tam 10" zorunluysa `row_number` + deterministik tie-breaker (`ORDER BY fiyat DESC, id`).

**S4.** Üç farklı sıralama = üç `Sort`, biri diske taşıyor. Yollar: (1) pencereleri **aynı** `PARTITION BY/ORDER BY`'a hizalamak (ya da ortak önekli yapmak) — planner tek sıralamayı paylaşır; bedel: iş kuralı izin vermeyebilir; (2) `work_mem`'i o sorgu için artırmak (`SET LOCAL`) → `quicksort` bellekte; bedel: bellek, eşzamanlılıkta risk; (3) sıralamayı index'ten almak (`(grup, skor)`) → `Sort` kalkar; bedel: index bakımı ve S5'teki heap erişimi.

**S5.** Index `Sort`'u kaldırdı ama sorgu index sırasıyla **her satır için heap'e** gidiyor (`Heap Fetches: 1000000` → visibility map güncel değil ya da sorgu index'te olmayan sütunlar istiyor): rastgele 1M heap okuması, bellek içi sıralamadan pahalı. Yapılacak: `VACUUM` (visibility map) ve gerekli sütunları index'e eklemek (`INCLUDE`) → `Index Only Scan`, `Heap Fetches: 0`; ya da index'i kaldırıp sıralamayı kabul etmek.

**S6.** MySQL 8.4: `GROUPS` çerçevesi ve `EXCLUDE` desteklenmez → sözdizimi hatası; `ROWS`/`RANGE` ve alt sorgu/self-join ile yeniden yazılır. SQLite (3.28+): `GROUPS` ve `EXCLUDE TIES` **desteklenir**, sorgu çalışır. Beklentinin tersine davranan SQLite'tır: "en hafif" motor, MySQL'in desteklemediği standart çerçeve özelliklerini destekler.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m12.sql`. 10 satırlık `satis` tablosunun sonuçları elle doğrulanabilir (Kuzey 850, Güney 1700); her pencere sonucunu önce kâğıtta hesapla.
- Çerçeve sorularında `ROWS` / `RANGE` / `GROUPS` farkını `test_m12.f` (1, 1, 2, 5) üzerinde göster: eşler (`1, 1`) `RANGE`/`GROUPS`'ta birlikte, `ROWS`'ta ayrı ele alınır.
- Ölçek sorularında (`olay`, 1M satır) süreleri üçer koşumla, `SET jit = off` ile ver; index'li ve index'siz planları `Sort` ve `Heap Fetches` satırlarıyla karşılaştır.

[⬅️ Modül](../modules/M12_window_functions.md) · [Cevap dizini](README.md)
