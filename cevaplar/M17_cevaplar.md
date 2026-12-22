---
title: "M17 — Cevap Anahtarı"
type: cevap
modul: "[[M17_performans_tuning|M17]]"
---

# M17 — Cevap Anahtarı

## Kontrol soruları

**1.** İlk adım **ölçmek ve yeniden üretmek**: sorgunun gerçek süresini ve sıklığını (`pg_stat_statements`), uygulamanın gönderdiği tam metni ve parametreleri yakala; sonra `EXPLAIN (ANALYZE, BUFFERS)` ile zamanın hangi düğümde harcandığını bul. "Index ekle" yanlış başlangıçtır çünkü darboğazı varsayar: yavaşlık tahmin hatasından, kilit beklemesinden, JIT'ten, ağdan ya da istemciden gelebilir; gereksiz index yazmaları da vergilendirir (§3, Örnek 1).

**2.** Index yine hemen her sayfayı okutuyor (6370/6400), yani kazanç **daha az sayfa okumaktan** gelmedi. Kazanç: (a) yalnız eşleşen satırların işlenmesi — `Seq Scan` her satır için filtreyi değerlendirir, `Bitmap Heap Scan` yalnız bitmap'teki satırları; (b) sayfaların **fiziksel sırayla**, bir kez okunması (bitmap). Sayfa sayısı benzer, CPU işi daha az.

**3.** Her index her `INSERT`'te (ve indexli sütunu değiştiren her `UPDATE`'te) ayrıca güncellenir: beş index → satır başına altı yazma, daha çok WAL, HOT güncellemelerinin kaybı (Örnek 6b: 0 → 4 index ~11×). Teşhis: ETL'yi `EXPLAIN (ANALYZE, WAL)` ile ölç; `pg_stat_user_indexes.idx_scan` ile hiç okunmayan index'leri bul; `n_tup_hot_upd/n_tup_upd` oranına bak. Çözüm: kullanılmayan index'leri kaldır; büyük yüklemelerde index'leri yükleme sonrası kurmayı değerlendir.

**4.** Okuma ağırlıklı (rapor/pano), toplamın sık okunduğu ve canlı hesabın ölçülmüş biçimde pahalı olduğu durumda denormalize et; yazma ağırlıklı ya da tutarlılığın kritik olduğu yerde JOIN'de kal. Tutarlılık: `AFTER INSERT/UPDATE/DELETE` trigger'ı (aynı işlemde günceller) + periyodik tutarlılık denetimi sorgusu (`denorm ≠ gerçek` → 0 satır) (Örnek 4). Alternatif: matview + zamanlanmış yenileme (tazelik gecikmesi kabul edilebiliyorsa).

**5.** Politika sütunundaki **index** (`kiraci`): RLS sorguya `WHERE kiraci = ...` ekler; index yoksa her kiracı sorgusu tüm tabloyu tarar (Örnek 5: ~15 ms → ~2 ms). Ayrıca politika ifadesindeki fonksiyonların `STABLE`/`LEAKPROOF` olup olmadığına bak — `VOLATILE` ya da sızıntılı fonksiyonlar index kullanımını ve koşul itmeyi engeller.

**S6.** Index `olusturma` değerlerini sıralar, `extract(year FROM olusturma)` değerlerini değil; koşul sargable değil. (1) **Aralığa çevir** (tercih): `WHERE olusturma >= '2025-01-01' AND olusturma < '2026-01-01'` — mevcut index kullanılır, yeni yazma maliyeti yok; `timestamptz` ise sınırları açık saat dilimiyle yaz. (2) **İfade index'i**: `CREATE INDEX ON t ((extract(year FROM olusturma)))` — sorgu değişmeden hızlanır ama her yazmaya ikinci bir index maliyeti eklenir ve yalnız birebir aynı ifadeyi destekler; `timestamptz` üzerinde `extract` IMMUTABLE olmadığından bu index hata verir. Aralık yazımı neredeyse her zaman doğru cevaptır (Örnek 8: ~20×).

**S7.** Dış taraf için tahmin 4000× düşük: büyük olasılıkla birbirine bağımlı birden fazla koşul (planner bağımsız sayıp seçicilikleri çarpıyor) ya da güncel olmayan istatistik (büyük yüklemeden sonra `ANALYZE` yapılmamış). Planner 12 satır sanıp Nested Loop seçti; 48 000 dış satır için iç tarafa 48 000 kez gidiyor. Düzeltmeler: (1) `ANALYZE tablo;` ve tahmini yeniden kontrol; (2) bağımlı sütunlar için `CREATE STATISTICS ... (dependencies) ON a, b FROM tablo; ANALYZE tablo;` (Örnek 9); (3) çarpık bir sütunsa `ALTER TABLE ... ALTER COLUMN ... SET STATISTICS 1000`. `enable_nestloop = off` bir teşhis aracıdır, kalıcı çözüm değildir.

**S8.** `work_mem` sorgu başına değil sıralama/hash **düğümü** başına, paralel işçi başına ayrılır: 100 bağlantı × 3 düğüm × 2 GB teorik olarak 600 GB demektir → yük altında işletim sistemi bellek yetersizliğiyle PostgreSQL süreçlerini öldürür. Doğru yol: yalnız rapor işinde `BEGIN; SET LOCAL work_mem = '2GB'; ...; COMMIT;` ya da rapor rolüne `ALTER ROLE rapor SET work_mem = '1GB'`. Önce sorgunun gerçekten 1.2 GB sıralaması gerekip gerekmediğine bak: `ORDER BY` + `LIMIT` index'le (Örnek 3) ya da daha erken filtre ile sıralanan veri küçültülebilir.

**S9.** (1) **Sorgular bölüm anahtarıyla filtreliyor mu?** Sorguların çoğu `WHERE tarih ...` içermiyorsa her bölüm taranır; bölümleme hızlandırmaz, planlama yükü ve index sayısı artar (Örnek 12, `musteri_id = 42`). (2) **Veri yaşam döngüsü ve boyut**: tablo gerçekten büyük mü (yüz milyonlarca satır, index'ler belleğe sığmıyor) ve eski veri düzenli olarak arşivleniyor/siliniyor mu? Saklama politikası varsa `DETACH`/`DROP` anlık (3 ms vs `DELETE` 362 ms + VACUUM borcu) ve asıl kazanç budur. İkisi de "hayır" ise uygun index yeterlidir. Ek maliyetler: bölüm anahtarı her PK/UNIQUE kısıtında yer almalı, gelecek bölümler önceden oluşturulmalı.

## Laboratuvar çözüm notları

- Tezgâh: `seed/perf_harness.sql` + `seed/tezgah/m17.sql`; ölçümler `test_perf`'te, izole DDL `test_m17`'de. Örnek 2/6/7 `test_perf`'e index ekler — ölçüm sonrası betiğin başındaki `DROP INDEX` satırıyla temizle.
- Her tuning adımını **önce/sonra** üçer koşumla, `SET jit = off` ile ve aynı ısınma durumunda raporla; okuma kazancının yanına yazma bedelini (index başına `INSERT` maliyeti) koy.
- SV3: canlı `GROUP BY` ile denormalize sayaç/matview arasında okuma süresi, yazma süresi ve tutarlılık denetimi sonucu üçlüsünü tablola.

[⬅️ Modül](../modules/M17_performans_tuning.md) · [Cevap dizini](README.md)
