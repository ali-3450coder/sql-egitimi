# 04 — Olay Senaryoları (Incident Tatbikatı)

Her senaryo bir üretim olayıdır. Önce **yalnız Belirti**'yi oku ve kendi müdahale planını yaz: hangi sorguyu çalıştırırsın, neye bakarsın, neyi **yapmazsın**? Sonra `<details>` bölümünü aç.

Tatbikat kuralları:

1. **Önce gözlem, sonra müdahale.** İlk adım her zaman salt-okunur bir katalog sorgusudur.
2. **Geri alınamaz adım atmadan önce kanıt topla.** `pg_terminate_backend`, `VACUUM FULL`, `DROP INDEX` ve geri yükleme etkisi geniş adımlardır.
3. **Önlem yazılmadan olay kapanmaz.** Aynı olayın tekrarını engelleyen bir değişiklik (izleme, kısıt, zaman aşımı) çıkar.

Sorgular PostgreSQL 17 kataloglarına göredir.

---

## O1 — "Uygulama dondu, her istek zaman aşımına uğruyor"

**Belirti:** Saat 14:02'den beri sipariş ekranı yanıt vermiyor. CPU düşük, disk G/Ç düşük. Bağlantı sayısı artıyor.

<details><summary>Müdahale</summary>

**Teşhis:** CPU ve G/Ç düşükken bekleme varsa sebep çoğunlukla **kilit** beklemesidir.

```sql
SELECT pid, state, wait_event_type, wait_event,
       pg_blocking_pids(pid) AS engelleyen,
       now() - xact_start AS islem_suresi, left(query, 60) AS sorgu
FROM pg_stat_activity
WHERE datname = current_database() AND pid <> pg_backend_pid()
ORDER BY xact_start NULLS LAST;
```

Zincirin başında genellikle `state = 'idle in transaction'` olan, dakikalardır açık bir oturum vardır: biri `BEGIN` deyip bir satırı güncellemiş ve commit etmeden beklemektedir (bir yönetim betiği, açık kalmış bir GUI sekmesi).

**Onarım:** Engelleyen oturumun sahibini bul. Ulaşılamıyorsa `SELECT pg_terminate_backend(<pid>);` — o oturumun işlemi geri alınır.

**Önlem:** `idle_in_transaction_session_timeout` (ör. `60s`) ve uygulama rolü için `lock_timeout`. Şema değişikliklerinde `SET lock_timeout = '3s'` ile deneyip tekrarla.

**Modül:** [M14](../modules/M14_kilitler_deadlock.md), [M08b](../modules/M08b_er_tasarim_migration.md) §4.2.
</details>

---

## O2 — "Bir migration sonrası her şey kilitlendi"

**Belirti:** Gün ortasında `ALTER TABLE siparis ADD COLUMN kanal text NOT NULL DEFAULT 'web'` çalıştırıldı. Komut hemen bitmedi; o sırada `siparis`'e yapılan **okumalar** bile bekliyor.

<details><summary>Müdahale</summary>

**Teşhis:** `ALTER TABLE` `ACCESS EXCLUSIVE` kilidi ister. Kendisi, tabloda uzun süren bir sorgunun bitmesini bekliyorsa **kuyrukta bekler** — ama arkasına gelen herkes de onun arkasında bekler. Sabit bir `DEFAULT` PG 11+'da tabloyu yeniden yazmaz; burada sorun yeniden yazım değil, **kilit kuyruğudur**.

```sql
SELECT pid, mode, granted, relation::regclass
FROM pg_locks WHERE relation = 'siparis'::regclass ORDER BY granted DESC;
```

**Onarım:** `ALTER` oturumunu iptal et (`pg_cancel_backend`). Kuyruk hemen çözülür.

**Önlem:** Migration'ları `SET lock_timeout = '3s'` ile çalıştır ve başarısızlıkta tekrar dene. Uzun sorguları izle. Yeniden yazım gerektiren değişiklikleri (tip değişimi) genişlet–taşı–daralt deseniyle yap.

**Modül:** [M08b](../modules/M08b_er_tasarim_migration.md) §4.2 ve §5 C.
</details>

---

## O3 — "Disk doluyor, tablo boyutu üç günde iki katına çıktı"

**Belirti:** `olay` tablosu 40 GB'tan 80 GB'a çıktı. Satır sayısı neredeyse aynı. Sorgular yavaşladı.

<details><summary>Müdahale</summary>

**Teşhis:** Satır sayısı sabitken büyüme, **ölü satır** birikmesidir. `VACUUM` ölü satırları temizleyemiyorsa sebep genellikle eski bir anlık görüntüyü tutan şeydir.

```sql
SELECT relname, n_live_tup, n_dead_tup, last_autovacuum
FROM pg_stat_user_tables ORDER BY n_dead_tup DESC LIMIT 5;

SELECT pid, now() - xact_start AS sure, state, backend_xmin
FROM pg_stat_activity WHERE backend_xmin IS NOT NULL ORDER BY xact_start LIMIT 5;

SELECT slot_name, active, xmin, catalog_xmin FROM pg_replication_slots;
SELECT gid, prepared FROM pg_prepared_xacts;
```

Üç olağan şüpheli: uzun süredir açık bir işlem (rapor sorgusu, `idle in transaction`), **kullanılmayan bir replikasyon slotu**, unutulmuş bir hazırlanmış işlem (`PREPARE TRANSACTION`).

**Onarım:** Tutucuyu kaldır (işlemi bitir, slotu düşür, hazırlanmış işlemi `ROLLBACK PREPARED` ile kapat). Sonra `VACUUM` ölü satırları yeniden kullanılabilir yapar; dosya küçülmez. Dosyayı küçültmek `VACUUM FULL` ister (tablo boyunca `ACCESS EXCLUSIVE`); bunu bakım penceresinde yap.

**Önlem:** `n_dead_tup`, en eski `backend_xmin` yaşı ve slot gecikmesi için alarm.

**Modül:** [M13b](../modules/M13b_mvcc_icten_disa.md), [M17](../modules/M17_performans_tuning.md) Örnek 10, [M19](../modules/M19_operasyon.md).
</details>

---

## O4 — "WHERE'siz UPDATE"

**Belirti:** 10 dakika önce bir geliştirici üretimde `UPDATE musteri SET email = 'test@example.com';` çalıştırdı. 2 milyon satır etkilendi. Autocommit açıktı.

<details><summary>Müdahale</summary>

**Teşhis:** İşlem commit edilmiş; `ROLLBACK` mümkün değil. Veri yalnız yedekten gelir.

**Onarım (sırayla):**

1. Uygulamanın bu sütunu **kullanmasını durdur** ya da yazmayı dondur; hasar büyümesin.
2. Son tam yedeği ve WAL arşivini **ayrı bir sunucuya**, olaydan hemen öncesine geri yükle (PITR, `recovery_target_time`).
3. Yalnız etkilenen sütunu geri getir: geri yüklenen sunucudan `id, email` dök, üretimde geçici tabloya yükle, `UPDATE ... FROM` ile birleştir.
4. Arada kayıt olan ya da e-postasını değiştiren müşterileri ayrıca kontrol et.

Üretimi topluca eski zamana geri sarma: olaydan sonraki 10 dakikanın tüm diğer işlemleri kaybolur.

**Önlem:** Üretimde elle değişiklik için `BEGIN` ile başla ve önce etkilenen satır sayısına bak. Geri yükleme tatbikatını düzenli yap: hiç denenmemiş bir yedek, yedek sayılmaz.

**Modül:** [M19](../modules/M19_operasyon.md), [M13a](../modules/M13a_transaction_acid_izolasyon.md).
</details>

---

## O5 — "Dün hızlıydı, bugün 40 kat yavaş"

**Belirti:** Gece toplu veri yüklendi. Sabahtan beri raporlama sorgusu 0,3 saniye yerine 12 saniye sürüyor. Sorgu ve index'ler değişmedi.

<details><summary>Müdahale</summary>

**Teşhis:** Kod değişmeden plan değiştiyse ilk şüpheli **istatistiklerdir**.

```sql
SELECT relname, n_mod_since_analyze, last_analyze, last_autoanalyze
FROM pg_stat_user_tables WHERE relname IN ('siparis', 'kalem');
```

`EXPLAIN (ANALYZE, BUFFERS)` ile tahmin (`rows=`) ve gerçek satır sayılarını karşılaştır. Fark 100 kat ve üstündeyse planner yanlış join yöntemi seçmiştir.

**Onarım:** `ANALYZE siparis;` Plan düzelmezse ilişkili sütunlar için `CREATE STATISTICS` ya da `ALTER TABLE ... ALTER COLUMN ... SET STATISTICS 1000`.

**Yapma:** `enable_nestloop = off` gibi bayrakları sunucu geneline koymak. O sorguyu kurtarır, başkalarını bozar.

**Önlem:** Toplu yüklemenin son adımı `ANALYZE` olsun.

**Modül:** [M11](../modules/M11_query_planner_explain.md), [M17](../modules/M17_performans_tuning.md) Örnek 9, [M04b](../modules/M04b_planner_secimi.md).
</details>

---

## O6 — "Bir müşteri başka şirketin biletlerini gördü"

**Belirti:** Çok kiracılı uygulamada bir kullanıcı, kendi şirketine ait olmayan kayıtları listede gördüğünü bildirdi. RLS açık.

<details><summary>Müdahale</summary>

**Teşhis:** RLS açıkken sızıntının olağan sebepleri:

- Uygulama tablo sahibi ya da `BYPASSRLS` rolüyle bağlanıyor (`FORCE ROW LEVEL SECURITY` yoksa sahip politikaları atlar).
- Görünüm `security_invoker` olmadan tanımlı; görünüm sahibinin haklarıyla çalışıyor.
- Kiracı bağlamı `SET` (oturum düzeyi) ile kuruluyor; havuzdaki bağlantı bir önceki isteğin kiracısını taşıyor. `SET LOCAL` olmalı.
- Politika `current_setting('app.kiraci', true)` boşken herkesi geçiriyor (fail-open).

```sql
SELECT rolname, rolsuper, rolbypassrls FROM pg_roles WHERE rolname = current_user;
SELECT relname, relrowsecurity, relforcerowsecurity FROM pg_class WHERE relname = 'ticket';
SELECT c.relname, c.reloptions FROM pg_class c WHERE c.relkind = 'v';
```

**Onarım:** Kök nedeni düzelt, sonra etkilenen kayıtları ve erişimleri log'dan çıkar. Kişisel veri sızdıysa KVKK bildirim yükümlülüğünü hukuk birimiyle değerlendir.

**Önlem:** Kiracılar arası erişimi deneyen otomatik test (CAPSTONE T08 gibi).

**Modül:** [M16b](../modules/M16b_yetkilendirme_rls.md), [CAPSTONE](../CAPSTONE/README.md).
</details>

---

## O7 — "Deadlock hataları dakikada onlarca"

**Belirti:** Yeni stok rezervasyonu özelliği yayına girdi. Log'da `ERROR: deadlock detected` satırları birikiyor.

<details><summary>Müdahale</summary>

**Teşhis:** Log'daki `DETAIL` iki işlemin hangi satırları hangi sırayla beklediğini yazar. Neredeyse her zaman iki kod yolu aynı satırları **farklı sırada** kilitliyordur. Örneğin bir sepet ürünleri sepetteki sırayla, öbürü `urun_id` sırasıyla günceller.

**Onarım:** Kilitleri her yerde aynı sırayla al:

```sql
SELECT id FROM stok WHERE id = ANY($1) ORDER BY id FOR UPDATE;
```

Deadlock'a giren işlem geri alınır; uygulama bu hatada (`40P01`) işlemi **baştan tekrar etmelidir**.

**Önlem:** Kilit sırası kuralını kod incelemesine ekle. `log_lock_waits = on`.

**Modül:** [M14](../modules/M14_kilitler_deadlock.md).
</details>

---

## O8 — "Bağlantı hatası: too many clients already"

**Belirti:** Trafik artışında uygulama `FATAL: sorry, too many clients already` alıyor. `max_connections = 100`.

<details><summary>Müdahale</summary>

**Teşhis:**

```sql
SELECT usename, application_name, state, count(*)
FROM pg_stat_activity GROUP BY 1, 2, 3 ORDER BY 4 DESC;
```

Bağlantıların çoğu `idle` ise sorun kapasite değil, **havuzsuz** ya da çok büyük havuzlu uygulama örnekleridir. Her örnek 20 bağlantı açar; 6 örnek 120 bağlantı ister.

**Onarım:** Uygulama havuz boyutlarını düşür ya da önüne PgBouncer koy. `max_connections`'ı körlemesine büyütme: her bağlantı bellek tüketir ve `work_mem` bağlantı başına çarpılır.

**Önlem:** Toplam havuz boyutu < `max_connections` − yönetim payı. Transaction pooling kullanıyorsan oturum durumuna (`SET`, prepared statement, advisory lock) güvenme.

**Modül:** [M19](../modules/M19_operasyon.md) §4.2, [M05](../modules/M05_aggregate_group_by.md) (`work_mem` uyarısı).
</details>

---

> [!NOTE]
> Teşhis sorguları PostgreSQL 17.5 üzerinde hatasız çalıştırıldı (tek oturumlu ortamda; kilit ve replikasyon satırları boş döner). Olayların kendisi canlandırılmadı; çözüm adımları modüllerde ölçülen davranışlara dayanır.

[⬅️ Final haritası](00_harita.md) · [⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
