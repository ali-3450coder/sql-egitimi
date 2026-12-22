---
title: "M11 — Cevap Anahtarı"
type: cevap
modul: "[[M11_query_planner_explain|M11]]"
---

# M11 — Cevap Anahtarı

## Kontrol soruları

**S1.** `actual time` döngü başına ortalamadır: ~0.009 ms × 450 000 ≈ **4 050 ms** — 5 200 ms'nin ~%78'i. Evet, baş şüpheli. Tek tek ucuz ama 450 000 kez çalışıyor: aynı anahtarlar tekrarlıyorsa **`Memoize`** (PG 14+; iç tarafın sonuçlarını önbelleğe alır, §5 Örnek 8) ya da dış satır sayısı büyükse Hash Join'e geçişi sağlayacak doğru tahmin.

**S2.** (A) kategori **(a) tahmin hatası** (50 vs 48 000 → ~1000×): ilk iş `ANALYZE` ve tahminin nerede doğduğunu bulmak (istatistik hedefi, `CREATE STATISTICS`, sorgu yazımı); yapılmayacak şey `enable_*` bayraklarıyla planı zorlamak. (B) tahmin isabetli (402 623 vs 400 000) ama yavaş: kategori **(b)/(c) — işin kendisi pahalı**; ilk iş hangi düğümün zamanı/buffer'ı tükettiğini bulmak ve gereksinimi/erişim yolunu sorgulamak (daha az satır, covering index, ön-agregasyon); yapılmayacak şey istatistikle uğraşmak — tahmin zaten doğru.

**S3.** `random_page_cost = 1.0` rastgele okumayı sıralı okuma kadar ucuz sayar → planner yüksek seçicilikteki sorgularda da Index/Bitmap Scan'e geçer. Veri RAM'de değilse ya da çok satır döndürülüyorsa bu, Seq Scan'den çok daha fazla sayfa okuması demektir (§5 Örnek 6: 3.3× kötüleşme). Doğru yaklaşım: değişikliği temsili sorgu kümesiyle önce/sonra ölçmek, en dar kapsamda uygulamak (`SET LOCAL`, rol/veritabanı ya da tablespace düzeyi) ve 1.0 yerine ölçülmüş bir değer (ör. 1.1–2) seçmek.

**S4.** (1) **Ağ/istemci aktarımı ve serileştirme** — `EXPLAIN ANALYZE` satırları istemciye göndermez: `EXPLAIN (ANALYZE, SERIALIZE)` (PG 17+) ya da istemci tarafında `\timing`; (2) **farklı plan** — uygulama parametreli sorgu (generic plan) kullanıyor: `EXPLAIN (GENERIC_PLAN)` / `auto_explain` ile uygulamanın gerçek planını yakala; (3) **bekleme** — kilit ya da bağlantı havuzu kuyruğu: `pg_stat_activity.wait_event`, `log_lock_waits`, havuz metrikleri. (Ayrıca planlama süresi: `Planning Time`.)

**S5.** Planlama süresinde: `EXPLAIN (ANALYZE, SUMMARY)` → `Planning Time`. 15 tablo `join_collapse_limit`/`from_collapse_limit` (8) ve `geqo_threshold`'u (12) aşar. Çözümler: (1) **hazırlanmış ifade** (generic plan yeniden kullanılır) — bedeli: parametreye özgü olmayan, bazı değerlerde kötü bir plan; (2) `join_collapse_limit`'i düşürüp yazılan join sırasını planner'a dayatmak — bedeli: sırayı artık sen seçiyorsun, veri değişince yanlış kalabilir. (GEQO'yu açık tutmak da planlamayı hızlandırır ama planlar deterministik olmayabilir.)

**S6.** MySQL: `EXPLAIN ANALYZE` (TREE biçimi) ve `EXPLAIN FORMAT=JSON` — **kaybedilen**: buffer/I-O sayaçları. SQLite: `EXPLAIN QUERY PLAN` — gerçek süre ve satır sayısı yok (yalnız strateji). **Kazanılan**: MySQL'in düz `EXPLAIN`'indeki `possible_keys`/`key` (değerlendirilip reddedilen index'ler) ve `optimizer_trace` (maliyet karşılaştırmalarının dökümü) — PostgreSQL seçilmeyen planları göstermez.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m11.sql`. Örnek 1'in referans sorgusu 999 grup döndürür (sebep: `sehir_id = 0` eşleşmez — §5 Örnek 2).
- SV'lerde her plan için: (1) en pahalı düğümü `actual time × loops` ile bul; (2) tahmin/gerçek oranını her düğümde hesapla ve sapmanın **ilk** doğduğu düğümü işaretle; (3) müdahaleyi §3.4 kategorisine göre seç; (4) önce/sonra ölçümünü üçer koşumla ver.
- §11 mini projesinin doğrulanmış adımları ve "müdahale etmeme" kararı modülün kendisindedir.

[⬅️ Modül](../modules/M11_query_planner_explain.md) · [Cevap dizini](README.md)
