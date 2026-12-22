---
title: "FINAL — Mülakat problemleri"
type: final
---

# 15 mülakat problemi

Üç tür: **sorgu** (tahtaya yaz), **tasarım** (şema ve gerekçe), **teşhis** (bir belirti verilir, adımlarını anlat). Her problemi süre tutarak sesli çöz, sonra puanla. Model cevap katlanmış bölümde.

## Puanlama (her problem 0–4)

| Puan | Ölçüt |
|---|---|
| 0 | Çözüm yok ya da yanlış yön |
| 1 | Doğru yön, ama yanlış sonuç veren bir hata var (NULL, fan-out, eşitlik) |
| 2 | Doğru sonuç; sınır durumlar (boş grup, eşitlik, NULL) düşünülmemiş |
| 3 | Doğru + sınır durumlar + neden bu yolu seçtiğini söyleyebiliyor |
| 4 | 3 + alternatifleri ve bedellerini (performans, eşzamanlılık, bakım) karşılaştırıyor |

**Hedef:** 15 problemde ≥ 45 puan (ortalama 3).

---

### Sorgu

**M1.** `calisan(id, ad, departman_id, maas)` tablosunda her departmanın en yüksek **ikinci** maaşını getir. Departmanda tek maaş düzeyi varsa departman `NULL` ile görünsün.
<details><summary>Model cevap</summary>

```sql
SELECT d.departman_id, max(m.maas) FILTER (WHERE m.r = 2) AS ikinci
FROM (SELECT DISTINCT departman_id FROM calisan) d
LEFT JOIN (SELECT departman_id, maas, dense_rank() OVER (PARTITION BY departman_id ORDER BY maas DESC) AS r
           FROM calisan) m ON m.departman_id = d.departman_id
GROUP BY d.departman_id;
```
`dense_rank` (eşit maaşlar tek düzey). `row_number` eşitlikte yanlış, `rank` boşluk bırakır. NULL maaşlar `ORDER BY ... DESC`'de **önce** gelir: `WHERE maas IS NOT NULL` ya da `NULLS LAST`.
</details>

**M2.** `giris(kullanici_id, tarih date)` (gün başına en çok bir satır). Her kullanıcının **en uzun ardışık giriş serisini** bul.
<details><summary>Model cevap</summary>

Gaps-and-islands: `tarih - row_number() OVER (PARTITION BY kullanici_id ORDER BY tarih)::int` ardışık günlerde sabittir; bu "ada" anahtarına göre grupla, `count(*)`'ın kullanıcı başına maksimumunu al. Günde birden fazla satır olabiliyorsa önce `DISTINCT`. Kanıt: [M12](../modules/M12_window_functions.md).
</details>

**M3.** Son 7 günün her günü için sipariş sayısı. **Siparişsiz günler 0 ile** görünsün.
<details><summary>Model cevap</summary>

`generate_series(current_date - 6, current_date, '1 day')` ile gün listesi, `LEFT JOIN` siparişler `ON s.olusturma >= g AND s.olusturma < g + 1`, `count(s.id)`. `count(*)` boş günü 1 sayar. `timestamptz` → gün dönüşümünde saat dilimi belirt.
</details>

**M4.** `kategori(id, ust_id, ad)` ağacında bir kategorinin tüm alt kategorilerini (derinlikleriyle) getir; veri bozulmuş olabilir, döngüye karşı korumalı ol.
<details><summary>Model cevap</summary>

`WITH RECURSIVE` + yol dizisi (`yol || id`, `WHERE NOT id = ANY(yol)`) ya da PG 14+ `CYCLE id SET dongu USING yol`. Derinlik sütunu. ([M07](../modules/M07_cte.md); CAPSTONE eskalasyon zinciri aynı desen.)
</details>

**M5.** `odeme(siparis_id, tutar, zaman)` tablosunda bir siparişe ait ödemelerin **kümülatif** toplamının sipariş tutarını ilk aştığı ödemeyi bul.
<details><summary>Model cevap</summary>

`sum(tutar) OVER (PARTITION BY siparis_id ORDER BY zaman, id ROWS UNBOUNDED PRECEDING)`. Çerçeveyi `ROWS` yaz: varsayılan `RANGE` aynı zamanlı ödemeleri birlikte toplar. Sonra eşiği geçen ilk satır: `DISTINCT ON (siparis_id) ... WHERE kumulatif > siparis_tutar ORDER BY siparis_id, zaman, id`.
</details>

### Tasarım

**M6.** Bir otel rezervasyon sistemi: aynı oda için çakışan rezervasyon **asla** oluşmamalı, yüksek eşzamanlılıkta bile. Şema ve garanti.
<details><summary>Model cevap</summary>

`rezervasyon(oda_id, donem daterange)` + `EXCLUDE USING gist (oda_id WITH =, donem WITH &&)` (`btree_gist` uzantısı). Uygulama kontrolü TOCTOU'dur. Kısıt eşzamanlı iki eklemenin birini reddeder; uygulama hatayı "dolu" olarak çevirir. ([M10b](../modules/M10b_ozel_index_tipleri.md), [M09](../modules/M09_veri_butunlugu.md).)
</details>

**M7.** Çok kiracılı SaaS: tek veritabanı, tek şema, kiracı başına `kiraci_id`. Bir geliştirici yanlışlıkla `WHERE kiraci_id = ...` yazmayı unutursa ne olur? Mimariyle nasıl engellersin?
<details><summary>Model cevap</summary>

- RLS + `FORCE`.
- Kiracı kimliği `SET LOCAL app.kiraci` ile verilir, ayar yoksa fail-closed.
- Bileşik FK'larla çapraz kiracı bağlantısı imkânsız.
- Uygulama rolü RLS'i atlamaz (süper kullanıcı değil, `BYPASSRLS` yok, tablo sahibi değil).
- Görünümler `security_invoker`.
- Havuzda `SET` sızıntısı.

([M16b](../modules/M16b_yetkilendirme_rls.md), [CAPSTONE](../CAPSTONE/README.md).)
</details>

**M8.** Bir e-ticaret sipariş tablosunda "durum geçmişi" isteniyor (kim, ne zaman, hangi durumdan hangisine). Tablo ve yazma yolu.
<details><summary>Model cevap</summary>

- Eklemeli olay tablosu: `siparis_durum_gecmisi(siparis_id, eski, yeni, degistiren, zaman)`.
- Yazma yolu: (a) `AFTER UPDATE OF durum` tetikleyicisi ya da (b) uygulamada tek işlemde iki yazma. Tetikleyici unutulamaz, ama "kim" bilgisini oturum ayarından alması gerekir.
- Geçmiş tablosu güncellenmez: `UPDATE/DELETE` yetkisi yok. İsteğe bağlı olarak zaman bazlı bölümlenir.
</details>

**M9.** Ürün özellikleri kategoriye göre çok değişken (renk, beden, RAM, ekran boyutu...). EAV mi, jsonb mi, sütunlar mı?
<details><summary>Model cevap</summary>

- Ortak ve sorgulanan alanlar: sütun.
- Değişken alanlar: `jsonb` + GIN (`jsonb_path_ops`) içerme sorguları için. Sık filtrelenen bir alan: ifade index'i ya da üretilmiş sütun.
- EAV tip güvenliğini ve kısıtları kaybeder, sorguları karmaşıklaştırır.
- jsonb'de tip zorlaması `CHECK (jsonb_typeof(...))` ile yapılır.

([M09b](../modules/M09b_upsert_merge_json.md).)
</details>

**M10.** 2 milyar satırlık olay tablosunda `id integer` taşmak üzere. Kesintisiz `bigint`'e nasıl geçersin?
<details><summary>Model cevap</summary>

`ALTER COLUMN TYPE bigint` tabloyu yeniden yazar ve `ACCESS EXCLUSIVE` tutar: kabul edilemez. Expand–contract:
1. Yeni `id_yeni bigint` sütunu.
2. Tetikleyiciyle yeni satırlara yaz.
3. Parti parti doldur.
4. `CREATE UNIQUE INDEX CONCURRENTLY`.
5. Kısa bir işlemde PK'yı yeni index'e geçir, sütunları yeniden adlandır.
6. FK'ları `NOT VALID` + `VALIDATE` ile taşı.

([M08b](../modules/M08b_er_tasarim_migration.md).)
</details>

### Teşhis

**M11.** "Veritabanı yavaş" şikâyeti geliyor; hiçbir bilgi yok. İlk 10 dakikada neye bakarsın?
<details><summary>Model cevap</summary>

1. `pg_stat_activity`: aktif sorgular, `wait_event`, en uzun süren işlem ve `idle in transaction`.
2. Kilit bekleme ağacı (`pg_blocking_pids`).
3. `pg_stat_statements`: toplam zamana göre ilk 10.
4. Sistem: CPU, I/O, disk doluluğu.
5. Replikasyon gecikmesi.

Belirtiyle eşleştir: tek sorgu mu, her şey mi, bir saatten beri mi? ([M19](../modules/M19_operasyon.md) §5 C.)
</details>

**M12.** Bir tablo 3 GB'tan 40 GB'a çıktı, satır sayısı değişmedi.
<details><summary>Model cevap</summary>

Şişme: ölü sürümler temizlenemiyor. Nedenler:
- Uzun açık işlem ya da `idle in transaction` (xmin ufku tutuluyor).
- Terk edilmiş replikasyon slotu.
- Hazırlanmış (prepared) işlem.
- Autovacuum yetişemiyor (yüksek güncelleme hızı, düşük `autovacuum_vacuum_cost_limit`).

Teşhis: `pg_stat_user_tables.n_dead_tup`, `last_autovacuum`, `backend_xmin`. Düzeltme: nedeni kaldır, sonra `VACUUM`. Kalıcı küçültme için bakım penceresinde `VACUUM FULL`/`pg_repack`. ([M13b](../modules/M13b_mvcc_icten_disa.md), [M17](../modules/M17_performans_tuning.md) Örnek 10.)
</details>

**M13.** Gece işi ara sıra `deadlock detected` ile düşüyor.
<details><summary>Model cevap</summary>

İki işlem aynı satırları **farklı sırayla** kilitliyor. Log'daki `DETAIL` iki ifadeyi gösterir. Düzeltmeler:
- Kilitleri deterministik sırayla al (`ORDER BY id FOR UPDATE`).
- İşlemleri küçült.
- Deadlock'u yeniden denenebilir hata olarak ele al (SQLSTATE `40P01`).

([M14](../modules/M14_kilitler_deadlock.md).)
</details>

**M14.** Aynı sorgu `psql`'de 50 ms, uygulamada 8 saniye.
<details><summary>Model cevap</summary>

Uygulama hazırlanmış ifade kullanıyor: 5 çalıştırmadan sonra **genel plan** seçilmiş olabilir. Çarpık bir parametre değeri için genel plan kötüdür. `psql`'de `PREPARE`/`EXECUTE` ile 6 kez dene ve `EXPLAIN` et; `plan_cache_mode = force_custom_plan` ile karşılaştır.

Diğer adaylar:
- Farklı `search_path` ya da rol (RLS politikası ekleniyor).
- Farklı `work_mem`.
- Ağ ve sonuç boyutu: ORM tüm satırları çekiyor.
- N+1 deseni.
</details>

**M15.** Bir geliştirici üretimde `UPDATE musteri SET email = ...` çalıştırdı ve `WHERE`'i unuttu, 10 dakika önce. Ne yaparsın?
<details><summary>Model cevap</summary>

1. Yazmayı durdur ya da uygulamayı salt okunur yap (hasarın yayılmasını engelle).
2. Kapsamı belirle.
3. PITR ile kazadan hemen önceki ana **ayrı bir sunucuda** dön (`recovery_target_time`), yalnız etkilenen sütunu oradan geri taşı (`UPDATE … FROM`).
4. Doğrula: parmak izi, örnek kayıtlar.
5. Olay sonrası değerlendirme:
   - Elle DML her zaman işlem içinde.
   - Üretimde geliştiriciye yazma yetkisi yok.
   - `pg_stat_statements`/denetim.

Gecelik dump'tan geri dönmek 10 dakikalık değil gün içindeki tüm değişiklikleri kaybettirir. ([M19](../modules/M19_operasyon.md).)
</details>

[⬅️ FINAL](00_harita.md)
