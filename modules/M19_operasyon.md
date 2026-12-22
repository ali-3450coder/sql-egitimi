---
id: M19
title: "Operasyon: Yedek, Geri Yükleme, İzleme, Güvenlik"
subtitle: "Veritabanını Ayakta Tutmak ve Kaybettiğinde Geri Getirmek"
phase: "Faz-3 Uzmanlık"
difficulty: ileri
motors: [postgresql, sqlite, mysql]
tags:
  - operasyon
  - yedekleme
  - pitr
  - replikasyon
  - izleme
  - pooling
  - şifreleme
prereqs: ["[[M13b_mvcc_icten_disa|M13b]]", "[[M16b_yetkilendirme_rls|M16b]]", "[[M17_performans_tuning|M17]]"]
next: ["[[M18a_capstone_tasarim|M18a]]"]
kavramlar: ["pg_dump", "pg_restore", "RPO", "RTO", "WAL", "PITR", "streaming-replication", "pg_stat_statements", "connection-pooling", "SCRAM", "pgcrypto", "amcheck"]
ozet: "Mantıksal yedek ve geri yükleme tatbikatı (pg_dump 17.5, parmak izi doğrulaması; CASCADE ile kaybolan view dersi), RPO/RTO, WAL/PITR ve replikasyon temeli, pg_stat_statements iş akışı, havuzlama tuzakları, SCRAM/TLS/pgcrypto, amcheck ile bozulma denetimi."
type: modül
---

# MODÜL [M19](M19_operasyon.md): OPERASYON — YEDEK, GERİ YÜKLEME, İZLEME, GÜVENLİK
## Faz: Uzmanlık | Motor: PostgreSQL 17 · SQLite 3.46+ · MySQL 8.4 LTS | Süre: ~5 saat

---

### META
- **Bağımlılık:** [M13b](M13b_mvcc_icten_disa.md) (WAL, xmin ufku, VACUUM), [M16b](M16b_yetkilendirme_rls.md) (roller, yetkiler), [M17](M17_performans_tuning.md) (teşhis iş akışı).
- **Sonraki:** [M18a](M18a_capstone_tasarim.md) → [Capstone](../CAPSTONE/README.md) (7. aşama bu modülün tatbikatını ister)
- **Tezgâh / önce çalıştır:** `psql -d sql_egitim -f seed/tezgah/m19.sql` — `test_m19` (20 000 müşteri, 100 000 sipariş, bir view, bir FK, bir index).
- **Anahtar kavramlar:** mantıksal vs fiziksel yedek, `pg_dump`/`pg_restore`/`pg_dumpall --globals-only`, geri yükleme tatbikatı, parmak izi doğrulaması, RPO/RTO, WAL, `pg_basebackup`, WAL arşivi, PITR, streaming replikasyon, replikasyon slotu, `pg_stat_statements`, `pg_stat_activity`, bağlantı havuzu (PgBouncer kipleri), `max_connections`, SCRAM-SHA-256, `pg_hba.conf`, TLS, `pgcrypto`, `amcheck`

> **Doğrulama durumu — dürüst kapsam:**
> - **Çalıştırıldı:** §5 A'daki yedek → kaza → geri yükleme tatbikatı, PGlite 0.3 (PostgreSQL 17.5) ve WASM `pg_dump` 17.5 (`@electric-sql/pglite-tools`) ile, **düz SQL** biçiminde. Parmak izleri ve "view kayboldu" bulgusu bu koşumdan. `amcheck` ve `pgcrypto` örnekleri PGlite'ın eklenti paketleriyle çalıştırıldı.
> - **Çalıştırılmadı:** `-Fc`/`pg_restore`, `pg_basebackup`, WAL arşivi, PITR, replikasyon, PgBouncer, TLS — bunlar sunucu süreci, dosya sistemi ve ikinci makine gerektirir. Komutlar PostgreSQL 17 dokümantasyonuna dayanır; kendi sunucunda §6 SV4 ile tatbik et.
> - **PGlite'ta anlamsız:** `pg_stat_*` sayaçları (tek kullanıcılı kip; istatistik toplayıcı çalışmıyor, sayaçlar 0), `pg_stat_activity` (oturum yok), `statement_timeout` (uygulanmadı). İzleme sorguları (§5 C) gerçek bir sunucu için yazıldı; çıktılar örnek değil, **ne aranacağının** tarifidir.

---

### 1. ÖĞRENME HEDEFLERİ (Bloom Taksonomisi)

Bu modülü tamamlayan öğrenci:

- **Hatırlar:** Mantıksal ve fiziksel yedeğin farkını; RPO ve RTO tanımlarını; `pg_dump`'ın rolleri içermediğini.
- **Anlar:** WAL'ın hem çökme kurtarmanın hem PITR'ın hem de replikasyonun temeli olduğunu; havuzlamanın oturum durumunu neden bozduğunu.
- **Uygular:** Bir şemayı yedekler, kazayı simüle eder, geri yükler ve **parmak iziyle** doğrular.
- **Analiz eder:** `pg_stat_statements` çıktısından toplam zamana en çok katkı yapan sorguyu bulur; `pg_stat_activity`'den kilit zincirini çıkarır.
- **Değerlendirir:** Bir sistem için RPO/RTO hedefine göre yedek stratejisini (günlük dump mı, PITR mı, replika mı) seçer.
- **Yeni durumda üretir:** Ölçülmüş süreleri içeren bir geri yükleme runbook'u yazar.

---

### 2. NEDEN BU MODÜL VAR?

"Yedeğimiz var" cümlesi, **geri yüklenmemiş** bir yedek için bir umuttur, bir gerçek değil. Yedeklerin bozuk, eksik (roller yok, bir şema dışarıda kalmış), şifresi kayıp ya da geri yüklemesi 14 saat süren biçimde olduğu çoğu zaman ilk gerçek kazada öğrenilir. Bu modülün merkezinde bir **tatbikat** var: yedekle, boz, geri getir, doğrula, süreyi ölç.

İkinci neden: önceki modüller tek bir sorguya bakıyordu. Üretimde soru "bu sorgu neden yavaş?" değil "**veritabanının zamanı nereye gidiyor?**" sorusudur. Cevap tek tek `EXPLAIN`'lerde değil `pg_stat_statements`'tadır.

---

### 3. KAVRAMSAL TEMEL — FIRST-PRINCIPLES

#### 3.1 İki soru: ne kadar veri, ne kadar süre

- **RPO (Recovery Point Objective):** Kabul edilebilir en fazla **veri kaybı**. Gece 02:00 dump'ı → RPO ≈ 24 saat (öğlen 14:00'te kaybedersen 12 saatlik veri gider).
- **RTO (Recovery Time Objective):** Kabul edilebilir en fazla **kesinti süresi**. 300 GB'lık dump'ın geri yüklemesi + index kurulumu 6 saatse RTO ≥ 6 saat.

Strateji bu iki sayıdan türetilir, tersi değil.

| Yöntem | Tipik RPO | Tipik RTO | Ne korur |
|---|---|---|---|
| Periyodik `pg_dump` | Dump aralığı (saatler) | Veri boyutuyla doğrusal (uzun) | Mantıksal hata, tablo silme, sürüm geçişi |
| Temel yedek + WAL arşivi (PITR) | Dakikalar/saniyeler | Temel yedek + WAL yeniden oynatma | Herhangi bir **ana** dönüş ("13:41:59'a geri dön") |
| Streaming replika | ~0 (senkron) / saniyeler (asenkron) | Dakikalar (devralma) | Donanım/makine kaybı — **mantıksal hatayı korumaz** (`DROP TABLE` replikaya da gider) |

#### 3.2 WAL: her şeyin temeli

PostgreSQL her değişikliği önce **Write-Ahead Log**'a yazar, sonra veri dosyasına. Çökmede WAL yeniden oynatılarak tutarlı duruma dönülür. Aynı WAL kaydı:
- arşivlenirse → bir temel yedeğin üzerine **istenen ana kadar** oynatılabilir (PITR);
- başka bir sunucuya akıtılırsa → o sunucu sürekli oynatarak bir **replika** olur.

#### 3.3 Mantıksal vs fiziksel yedek

| | Mantıksal (`pg_dump`) | Fiziksel (`pg_basebackup` + WAL) |
|---|---|---|
| İçerik | SQL/ikili nesne tanımları + veri | Veri dizininin bayt kopyası |
| Seçicilik | Şema/tablo seçilebilir | Tüm küme |
| Sürümler arası | ✅ (yeni sürüme geri yüklenebilir) | ❌ (aynı ana sürüm) |
| Zaman noktası | Dump'ın başladığı an (tutarlı snapshot) | WAL ile herhangi bir an |
| Geri yükleme hızı | Yavaş (index'ler yeniden kurulur) | Hızlı (dosya kopyası + WAL) |
| Roller, tablespace | ❌ → `pg_dumpall --globals-only` | ✅ |

---

### 4. TEKNİK DERİNLİK

#### 4.1 `pg_dump` biçimleri

| Biçim | Bayrak | Geri yükleme | Not |
|---|---|---|---|
| Düz SQL | `-Fp` (varsayılan) | `psql -f` | Okunabilir; seçici geri yükleme yok |
| Özel | `-Fc` | `pg_restore` | Sıkıştırılmış; nesne seçerek ve paralel (`-j`) geri yükleme |
| Dizin | `-Fd` | `pg_restore` | Paralel **yedekleme** de (`-j`) |
| Tar | `-Ft` | `pg_restore` | — |

`pg_dump` tek bir `REPEATABLE READ` snapshot'ı içinde çalışır ([M13a](M13a_transaction_acid_izolasyon.md)): uzun süren dump boyunca yazmalar sürer ama dump tutarlıdır. Bedeli: dump süresince xmin ufku geride kalır ([M13b](M13b_mvcc_icten_disa.md)).

> [!NOTE]
> **PG 18 notu:** PostgreSQL 18'de `pg_upgrade` planner istatistiklerini taşır (yükseltme sonrası tam `ANALYZE` gerekmeden makul planlar). `md5` parola doğrulaması kullanımdan kaldırılma uyarısı verir: SCRAM kullan. OAuth tabanlı kimlik doğrulama eklendi. Yedekleme/PITR mekanizması aynıdır.

#### 4.2 Havuzlama kipleri (PgBouncer)

| Kip | Sunucu bağlantısı ne zaman geri verilir | Bozulan oturum özellikleri |
|---|---|---|
| `session` | İstemci bağlantıyı kapatınca | Yok (ama bağlantı tasarrufu da az) |
| `transaction` | Her işlem sonunda | `SET` (işlem dışı), oturum düzeyi `PREPARE`, `LISTEN`, oturum advisory kilitleri, geçici tablolar |
| `statement` | Her ifade sonunda | Çok ifadeli işlemler hiç çalışmaz |

`transaction` kipinde RLS kimliği `SET` ile değil **`SET LOCAL`** ile atanmalıdır; aksi halde değer başka istemcinin işlemine taşınır ([M16b](M16b_yetkilendirme_rls.md) Örnek 9 sızıntısı). PgBouncer 1.21+ protokol düzeyi hazırlanmış ifadeleri `max_prepared_statements` ile destekler.

#### 4.3 Motor farkları

| Konu | PostgreSQL 17 | SQLite 3.46+ | MySQL 8.4 |
|---|---|---|---|
| Mantıksal yedek | `pg_dump`, `pg_dumpall` | `.dump`, `VACUUM INTO 'dosya'` | `mysqldump`, MySQL Shell `util.dumpInstance` |
| Çevrimiçi fiziksel | `pg_basebackup` | Online Backup API, `.backup` | MySQL Enterprise Backup, Percona XtraBackup, `CLONE` |
| Zaman noktasına dönüş | WAL arşivi + `recovery_target_time` | Yok (WAL dosyası tek bağlantı içindir) | Binlog + `mysqlbinlog` ile yeniden oynatma |
| Replikasyon | Fiziksel streaming, mantıksal (yayın/abone) | Yok (dış araçlar: Litestream, LiteFS) | Binlog tabanlı, GTID, Group Replication |
| Sorgu istatistiği | `pg_stat_statements` | Yok (`sqlite3_trace`, `.timer`) | `performance_schema.events_statements_summary_by_digest`, sys şeması |
| Parola | SCRAM-SHA-256 (varsayılan) | Yok (dosya erişimi = veri erişimi) | `caching_sha2_password` |
| Bozulma denetimi | `amcheck` | `PRAGMA integrity_check` | `CHECK TABLE` |

---

### 5. SORGU YÜRÜYÜŞLERİ + GERÇEK ÇIKTILAR

#### A. GERİ YÜKLEME TATBİKATI

##### Örnek 1 — Önce parmak izi

Geri yüklemenin "başarılı" olduğunu satır sayısıyla değil içerikle kanıtla. Her tablo için sıralı birleştirmenin `md5`'i:

```sql
SELECT 'musteri' AS tablo, count(*) AS satir,
       md5(string_agg(id || '|' || ad || '|' || sehir, ',' ORDER BY id)) AS parmak_izi
FROM test_m19.musteri
UNION ALL
SELECT 'siparis', count(*),
       md5(string_agg(id || '|' || musteri_id || '|' || tutar || '|' || tarih, ',' ORDER BY id))
FROM test_m19.siparis;
```
```
  tablo  | satir  |            parmak_izi
---------+--------+----------------------------------
 musteri |  20000 | f9c1829995d68ed1802a56526b3be5d7
 siparis | 100000 | 1f20fced266ac34c4bb248d6f803819a
```

**Yorum:** Bu çıktıyı kaydet (`\o parmak_once.txt`). Tezgâh deterministik formüllerle kurulduğu için senin sunucunda da aynı değerler çıkmalı; çıkmıyorsa tezgâh farklı kurulmuştur. Büyük tablolarda tüm tabloyu birleştirmek pahalıdır — üretimde tablo başına satır sayısı + anahtar aralığı + birkaç sütunun `sum`'ı gibi daha ucuz bir parmak izi kullanılır.

##### Örnek 2 — Yedekle

```bash
# Gerçek sunucuda (çalıştırılmadı): özel biçim, sıkıştırılmış, paralel geri yüklenebilir
pg_dump -d sql_egitim -n test_m19 -Fc -f test_m19.dump
# Roller ve tablespace'ler pg_dump'ta YOK — ayrıca:
pg_dumpall --globals-only -f globals.sql
```

Bu modülün koşumunda (PGlite + WASM `pg_dump` 17.5) düz SQL biçimi alındı: `pg_dump --schema=test_m19 --no-owner --no-privileges`. Dosyadaki nesne satırları:
```
CREATE SCHEMA test_m19;
CREATE TABLE test_m19.musteri (
CREATE TABLE test_m19.siparis (
CREATE VIEW test_m19.v_ozet AS
ALTER TABLE ONLY test_m19.musteri
ALTER TABLE ONLY test_m19.siparis
CREATE INDEX ix_siparis_musteri ON test_m19.siparis USING btree (musteri_id);
ALTER TABLE ONLY test_m19.siparis
```

**Yorum:** Sıra önemlidir: önce tablolar, sonra **veri**, en son kısıtlar (`ALTER TABLE ... ADD CONSTRAINT` — PK ve FK) ve index'ler. Veriyi index'siz yüklemek, sonra index kurmak satır satır index güncellemekten çok daha hızlıdır. (PGlite aracı veriyi `INSERT` satırlarıyla yazdı — 8.7 MB, 120 113 satır; sunucudaki `pg_dump` varsayılan olarak `COPY` kullanır ve hem küçük hem hızlıdır.)

##### Örnek 3 — Kaza

```bash
psql -d sql_egitim -c "DROP TABLE test_m19.siparis CASCADE;"
```
```
NOTICE:  drop cascades to view test_m19.v_ozet
DROP TABLE
```

**Yorum:** `CASCADE` uyarısını oku: tablo ile birlikte ona bağlı **view de silindi**. Kazanın kapsamı "bir tablo" değil.

##### Örnek 4 — Tablo düzeyi geri yükleme ve kaybolan view

Yalnız tabloyu geri yüklersen:
```bash
pg_restore -d sql_egitim -n test_m19 -t siparis test_m19.dump    # gerçek sunucuda (çalıştırılmadı)
```
Bu modülün koşumunda tablo düzeyi dump (`--table=test_m19.siparis`) geri yüklendi, sonra Örnek 1 ve view sayısı:
```
  tablo  | satir  |            parmak_izi
---------+--------+----------------------------------
 musteri |  20000 | f9c1829995d68ed1802a56526b3be5d7
 siparis | 100000 | 1f20fced266ac34c4bb248d6f803819a
```
```sql
SELECT count(*) FROM pg_views WHERE schemaname = 'test_m19';
```
```
 count
-------
     0
```

**Yorum:** Veri birebir geri geldi (parmak izleri aynı), index ve FK de (tablo dump'ı kendi kısıtlarını ve index'lerini içerir) — ama **`v_ozet` yok**: tablo düzeyi yedek, tabloya bağımlı nesneleri içermez. Kontrol listesinde yalnız tablonun parmak izi olsaydı tatbikat "başarılı" sayılır, rapor ekranı ertesi sabah "relation v_ozet does not exist" ile kırılırdı. Doğrulama **nesne envanterini** de içermeli (Örnek 5).

##### Örnek 5 — Ayrı bir hedefe tam geri yükleme ve envanter

Üretimde geri yükleme önce **ayrı** bir veritabanına yapılır (kaza yerini ezmemek ve doğrulamak için):
```bash
createdb sql_egitim_geri
pg_restore -d sql_egitim_geri --no-owner -j 4 test_m19.dump      # gerçek sunucuda (çalıştırılmadı)
```
Koşumda şema dump'ı boş bir PGlite örneğine yüklendi. Parmak izi aynı (Örnek 1 çıktısı birebir), envanter:
```sql
SELECT indexname FROM pg_indexes WHERE schemaname = 'test_m19' ORDER BY 1;
SELECT conname, contype FROM pg_constraint WHERE connamespace = 'test_m19'::regnamespace ORDER BY 1;
SELECT count(*) FROM test_m19.v_ozet;
```
```
     indexname
--------------------
 ix_siparis_musteri
 musteri_pkey
 siparis_pkey

         conname         | contype
-------------------------+---------
 musteri_pkey            | p
 siparis_musteri_id_fkey | f
 siparis_pkey            | p

 count
-------
 20000
```

**Yorum:** Tam şema geri yüklemesi view'i de getirdi. Tatbikatın kabul ölçütü: parmak izleri eşit **ve** envanter (tablolar, index'ler, kısıtlar, view'ler, fonksiyonlar, trigger'lar, yetkiler) kaynakla aynı. Envanteri iki tarafta aynı sorgularla alıp `EXCEPT` ile karşılaştır. Son adım: geçen süreyi kaydet — o sayı senin **ölçülmüş RTO**'ndur.

##### Örnek 6 — PITR ve replikasyon (komutlar; çalıştırılmadı)

```bash
# postgresql.conf — WAL arşivi
#   wal_level = replica
#   archive_mode = on
#   archive_command = 'test ! -f /arsiv/%f && cp %p /arsiv/%f'
# Temel yedek:
pg_basebackup -D /yedek/temel -Ft -z -X stream -P
# Kaza 14:32'de oldu; 14:31:59'a dönmek için temel yedeği yeni bir veri dizinine aç ve:
#   restore_command = 'cp /arsiv/%f %p'
#   recovery_target_time = '2026-12-07 14:31:59+03'
#   recovery_target_action = 'pause'
touch /yeni_veri/recovery.signal
pg_ctl -D /yeni_veri start
# Doğrula; doğruysa: SELECT pg_wal_replay_resume();
```
```bash
# Streaming replika
pg_basebackup -h birincil -D /replika -R -X stream -C -S replika1   # -R: standby.signal + primary_conninfo, -C -S: slot
pg_ctl -D /replika start
# Birincilde gözlem:
psql -c "SELECT client_addr, state, sent_lsn, replay_lsn, replay_lag FROM pg_stat_replication;"
```

**Yorum:** `recovery_target_action = 'pause'` hedefe ulaşınca durur ve sorgulamana izin verir; yanlış anı seçtiysen ilerletebilirsin. Replikasyon slotu, replika kopuk kalsa bile WAL'ı **siler mi silmez mi** sorusunu "silmez" yapar — kopuk bir slot birincilin diskini doldurur ve xmin ufkunu tutar ([M13b](M13b_mvcc_icten_disa.md) S4). `max_slot_wal_keep_size` ile sınırla.

#### B. BÜTÜNLÜK DENETİMİ

##### Örnek 7 — `amcheck`: index tutarlılığı

```sql
CREATE EXTENSION IF NOT EXISTS amcheck;
SELECT bt_index_check('test_m19.ix_siparis_musteri'::regclass) AS sonuc;
```
```
 sonuc
-------

```

**Yorum:** Boş sonuç = hata yok. Bozulma (donanım, dosya sistemi, hatalı sürüm yükseltmesi, collation değişikliği sonrası metin index'leri) varsa fonksiyon `ERROR` ile hangi sayfada neyin tutarsız olduğunu söyler. `bt_index_check` hafif bir kilit (`AccessShareLock`) alır; daha derin `bt_index_parent_check` yazmaları durdurur. İşletim sistemi `glibc` sürümü değiştiğinde (collation sıralaması değişebilir) metin index'lerinin denetimi rutin kontrol listesine girmelidir.

#### C. İZLEME (gerçek sunucu için; PGlite'ta sayaçlar 0)

##### Örnek 8 — `pg_stat_statements` iş akışı

```sql
-- postgresql.conf: shared_preload_libraries = 'pg_stat_statements'  (yeniden başlatma gerekir)
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
SELECT pg_stat_statements_reset();         -- ölçüm penceresini başlat
-- ... iş yükü çalışır ...
SELECT queryid,
       calls,
       round(total_exec_time::numeric, 1)                AS toplam_ms,
       round(mean_exec_time::numeric, 2)                 AS ort_ms,
       round(100 * total_exec_time / sum(total_exec_time) OVER (), 1) AS yuzde,
       rows,
       shared_blks_hit + shared_blks_read                AS blok,
       left(query, 70)                                   AS sorgu
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 10;
```

**Ne aranır:**
1. **`yuzde`** sütununun ilk 3–5 satırı genellikle toplam zamanın büyük kısmıdır. Optimizasyon oradan başlar — en yavaş tekil sorgudan değil.
2. `calls` çok yüksek, `ort_ms` düşük → N+1 deseni (uygulama döngüde sorguluyor); çözüm sorguyu değil **çağrı desenini** değiştirmek.
3. `rows / calls` beklenenden çok büyük → eksik `WHERE`/`LIMIT` ya da fan-out ([M03](M03_join_turleri.md)).
4. Seçilen sorguyu temsilî parametrelerle `EXPLAIN (ANALYZE, BUFFERS)` ile aç ([M11](M11_query_planner_explain.md), [M17](M17_performans_tuning.md)).
5. Değişiklikten sonra `pg_stat_statements_reset()` ve aynı pencereyle tekrar ölç.

##### Örnek 9 — Anlık durum: kim ne yapıyor, kim kimi bekliyor

```sql
SELECT pid, usename, state, wait_event_type, wait_event,
       now() - xact_start  AS islem_yasi,
       now() - query_start AS sorgu_yasi,
       pg_blocking_pids(pid) AS bekleten,
       left(query, 60) AS sorgu
FROM pg_stat_activity
WHERE backend_type = 'client backend' AND state <> 'idle'
ORDER BY xact_start NULLS LAST;
```

**Ne aranır:** `idle in transaction` ve büyük `islem_yasi` (xmin ufku, kilitler — [M13b](M13b_mvcc_icten_disa.md)); dolu `bekleten` dizisi (kilit zinciri — zincirin başındaki pid'i bul, [M14](M14_kilitler_deadlock.md)); `wait_event_type = 'IO'` yoğunluğu (bellek/disk). Müdahale: önce `pg_cancel_backend(pid)` (sorguyu iptal), gerekirse `pg_terminate_backend(pid)` (oturumu kapat).

##### Örnek 10 — Tablo ve veritabanı sağlığı

```sql
SELECT relname, n_live_tup, n_dead_tup,
       round(100.0 * n_dead_tup / nullif(n_live_tup + n_dead_tup, 0), 1) AS olu_yuzde,
       last_autovacuum, last_autoanalyze, seq_scan, idx_scan
FROM pg_stat_user_tables ORDER BY n_dead_tup DESC LIMIT 10;

SELECT datname, round(100.0 * blks_hit / nullif(blks_hit + blks_read, 0), 2) AS onbellek_isabet,
       xact_commit, xact_rollback, deadlocks, temp_files, pg_size_pretty(temp_bytes) AS gecici
FROM pg_stat_database WHERE datname = current_database();

SELECT pg_size_pretty(pg_total_relation_size('test_m19.siparis')) AS toplam,
       pg_size_pretty(pg_relation_size('test_m19.siparis'))       AS tablo,
       pg_size_pretty(pg_indexes_size('test_m19.siparis'))        AS indexler;
```

Son sorgu boyut bilgisidir ve PGlite'ta da anlamlıdır:
```
 toplam  | tablo   | indexler
---------+---------+----------
 9272 kB | 5888 kB | 3360 kB
```

**Ne aranır:** yüksek `olu_yuzde` + eski `last_autovacuum` (autovacuum yetişemiyor ya da xmin ufku tutuluyor); büyük tabloda `idx_scan` ≈ 0 ve yüksek `seq_scan` (eksik index); `deadlocks` artışı; `temp_files` artışı (`work_mem` yetersiz — [M17](M17_performans_tuning.md)); `xact_rollback` oranında ani artış (uygulama hatası). Önbellek isabeti tek başına sağlık göstergesi değildir: %99 isabet, büyük bir gereksiz taramanın da belirtisi olabilir.

#### D. GÜVENLİK OPERASYONU

##### Örnek 11 — Parola saklama ve alan şifreleme (`pgcrypto`)

```sql
CREATE EXTENSION IF NOT EXISTS pgcrypto;
SELECT length(crypt('Gizli-Parola-1', gen_salt('bf', 10))) AS hash_uzunluk,
       crypt('Gizli-Parola-1', h) = h AS dogru,
       crypt('yanlis', h) = h AS yanlis
FROM (SELECT crypt('Gizli-Parola-1', gen_salt('bf', 10)) AS h) x;
```
```
 hash_uzunluk | dogru | yanlis
--------------+-------+--------
           60 | t     | f
```
```sql
SELECT pgp_sym_decrypt(pgp_sym_encrypt('TR00 0000 DUMMY', 'anahtar-DUMMY'), 'anahtar-DUMMY') AS cozulmus,
       length(pgp_sym_encrypt('TR00 0000 DUMMY', 'anahtar-DUMMY')) AS sifreli_bayt;
SELECT pgp_sym_decrypt(pgp_sym_encrypt('x', 'dogru-DUMMY'), 'yanlis-DUMMY');    -- kasıtlı hata
```
```
    cozulmus     | sifreli_bayt
-----------------+--------------
 TR00 0000 DUMMY |           81

ERROR:  Wrong key or corrupt data
```

**Yorum:** Uygulama kullanıcılarının parolaları için `crypt` + `gen_salt('bf')` (bcrypt): tuzlu ve yavaş; aynı parolanın iki hash'i farklıdır, karşılaştırma `crypt(girdi, saklanan) = saklanan` ile yapılır. Alan şifrelemede (`pgp_sym_encrypt`) asıl sorun **anahtardır**: anahtar SQL metninde geçerse sorgu loglarına, `pg_stat_statements`'a ve `pg_stat_activity`'ye düşer. Anahtar uygulama tarafında bir anahtar yönetim servisinde tutulmalı ve parametre olarak gönderilmelidir; çoğu sistemde şifreleme uygulamada yapılır. Buradaki değerler `DUMMY` — gerçek anahtar ya da IBAN değildir.

##### Örnek 12 — Kimlik doğrulama ve bağlantı güvenliği (yapılandırma; çalıştırılmadı)

```
# postgresql.conf
password_encryption = scram-sha-256        # PG 14+ varsayılan; PGlite'ta SHOW çıktısı da bu
ssl = on
ssl_cert_file = 'server.crt'
ssl_key_file  = 'server.key'
ssl_min_protocol_version = 'TLSv1.2'
log_connections = on
log_line_prefix = '%m [%p] %q%u@%d '

# pg_hba.conf — ilk eşleşen satır kazanır; en dar kural en üstte
# TYPE    DATABASE    USER        ADDRESS          METHOD
local     all         postgres                     peer
hostssl   sql_egitim  app_rol     10.0.0.0/24      scram-sha-256
hostssl   sql_egitim  rapor_rol   10.0.1.15/32     scram-sha-256
host      all         all         0.0.0.0/0        reject
```

**Yorum:** `md5` yöntemi eskidir (parola hash'i ağda tekrar oynatılabilir); `trust` yalnız yerel geliştirme içindir. `hostssl` TLS'siz bağlantıyı reddeder; istemci tarafında `sslmode=verify-full` sunucunun kimliğini de doğrular (`require` yalnız şifreler, sahte sunucuya karşı korumaz). Son satırdaki `reject` "eşleşmeyen her şey reddedilir" kuralını açık yazar. Değişiklikten sonra `SELECT pg_reload_conf();` ve `SELECT * FROM pg_hba_file_rules WHERE error IS NOT NULL;` ile sözdizimi hatası denetimi.

##### Örnek 13 — SQLite ve MySQL yedek karşılıkları (çalıştırılmadı)

```bash
# [SQLite] Çevrimiçi, tutarlı kopya (yazmalar sürerken güvenli):
sqlite3 uygulama.db "VACUUM INTO 'yedek-2026-12-07.db'"
sqlite3 yedek-2026-12-07.db "PRAGMA integrity_check;"       # beklenen: ok
# [MySQL] Mantıksal, tutarlı (InnoDB):
mysqldump --single-transaction --routines --triggers --events sql_egitim > yedek.sql
# Zaman noktasına dönüş: dump + binlog'ların yeniden oynatılması
mysqlbinlog --stop-datetime="2026-12-07 14:31:59" binlog.000042 | mysql sql_egitim
```

**Yorum:** SQLite dosyasını uygulama çalışırken `cp` ile kopyalamak, yarım yazılmış bir işlemi ve WAL dosyasını kaçırabilir — `VACUUM INTO` ya da `.backup` kullan. `mysqldump --single-transaction` olmadan InnoDB dump'ı tutarsız ya da kilitli olur; MyISAM tablolarında tutarlılık için yine tablo kilidi gerekir.

---

### 6. LABORATUVAR — SV1 → SV4

#### SV1 — Çalıştır & Gözlemle
Tezgâhı kur, Örnek 1'in parmak izini al. Kendi değerlerin §5 ile aynı mı? Farklıysa neden olabilir?

#### SV2 — Modifiye Et & Hipotez Kur
**(a)** `test_m19.musteri`'den tek bir satırın `sehir`'ini değiştir. Parmak izi değişir mi? Satır sayısı?
**(b)** Tabloya `ORDER BY`'sız `string_agg` ile parmak izi alırsan iki çalıştırmada aynı değer garanti mi? Neden?
**(c)** `DROP TABLE test_m19.musteri CASCADE` ne siler? Önce `pg_depend`'i ya da `CASCADE`'siz `DROP`'un hata mesajını okuyarak tahmin et.

#### SV3 — Sıfırdan Yaz
Envanter karşılaştırma betiği: kaynak ve hedef veritabanında aynı sorguyla (`schema`, `nesne_turu`, `ad`) listesi üret — tablolar, view'ler, index'ler, kısıtlar, fonksiyonlar, trigger'lar, sequence'ler — ve iki yönlü `EXCEPT` ile farkları raporla. Örnek 4'teki "kaybolan view" durumunu yakaladığını göster.

#### SV4 — Üretim Senaryosu: Tatbikat Runbook'u
Kendi PostgreSQL 17 sunucunda (Docker yeterli):
1. `pg_dump -Fc` ve `pg_dumpall --globals-only` al; süreleri ve dosya boyutlarını kaydet.
2. `DROP TABLE test_m19.siparis CASCADE;` ile kazayı yap.
3. Önce **ayrı** veritabanına tam geri yükle (`-j 4`), parmak izi + SV3 envanteri ile doğrula.
4. Sonra kaynak veritabanında yalnız `siparis` ve `v_ozet`'i geri getir (`pg_restore -l` ile liste dosyası düzenleyerek).
5. Runbook yaz: adımlar, komutlar, **ölçülmüş** süreler (RTO), dump zamanı ile kaza arası (RPO), kontrol sorguları, iletişim adımı.
İleri: WAL arşivi kur ve Örnek 6'daki PITR'ı uygula; `recovery_target_time` olarak kazadan 1 saniye öncesini seç.

---

### 7. TUZAKLAR & ANTİ-PATTERN'LAR

**T1 — Geri yüklenmemiş yedek.** Yedek dosyasının varlığı geri yüklenebilirliğin kanıtı değildir. *Doğrusu:* Takvimli tatbikat; ölçülmüş RTO.

**T2 — Rolleri unutmak.** `pg_dump` rolleri içermez; geri yüklemede `role "app_rol" does not exist` hataları ve sahipsiz nesneler. *Doğrusu:* `pg_dumpall --globals-only` (ya da `--no-owner --no-privileges` + yetki betiği).

**T3 — Yalnız satır sayısıyla doğrulamak.** Aynı sayıda yanlış satır. *Doğrusu:* Parmak izi + envanter (Örnek 1, 5).

**T4 — Tablo düzeyi geri yüklemede bağımlıları unutmak.** Örnek 4.

**T5 — Replikayı yedek sanmak.** `DROP TABLE` milisaniyeler içinde replikaya da gider. *Doğrusu:* Replika erişilebilirlik içindir; mantıksal hataya karşı PITR ya da gecikmeli replika (`recovery_min_apply_delay`).

**T6 — Kopuk replikasyon slotu.** Disk dolar, VACUUM durur. *Doğrusu:* `pg_replication_slots` izleme + `max_slot_wal_keep_size`.

**T7 — Transaction havuzunda `SET`.** Oturum ayarı başka istemciye taşınır. *Doğrusu:* `SET LOCAL` (§4.2).

**T8 — `max_connections`'ı çözüm sanmak.** Her bağlantı bir süreçtir; 2000 bağlantı belleği ve kilit yönetimini boğar. *Doğrusu:* Havuz (uygulama + PgBouncer), veritabanında az sayıda gerçek bağlantı.

**T9 — Anahtarı SQL metnine gömmek.** Örnek 11. *Doğrusu:* Parametre, anahtar yönetim servisi.

**T10 — En yavaş sorguyu optimize etmek.** Günde bir kez çalışan 30 saniyelik rapor, saniyede 500 kez çalışan 4 ms'lik sorgudan daha az zaman tüketir. *Doğrusu:* `pg_stat_statements`'ta toplam zamana göre sırala (Örnek 8).

---

### 8. GÜVENLİK GÖZÜYLE

- **Yedek dosyası veritabanının kendisidir.** Şifrele (dinlenirken), erişimi kısıtla, saklama süresini KVKK/GDPR silme yükümlülükleriyle uyumlu tut: silinmesi istenen kişinin verisi 90 günlük yedeklerde de durur — silme politikası yedekleri de kapsamalı.
- Geri yükleme testini üretim verisiyle geliştirici makinesinde yapma; maskelenmiş kopya ya da ayrı, erişimi denetlenen ortam.
- `log_statement = 'all'` hata ayıklamada cazip ama parametreleri (parola, kişisel veri) loglara yazar.
- Süper kullanıcıyla uygulama çalıştırma; RLS ve yetkiler süper kullanıcıya uygulanmaz ([M16b](M16b_yetkilendirme_rls.md)).
- Bu modüldeki tüm anahtar ve hesap değerleri `DUMMY` örneklerdir.

---

### 9. PERFORMANS BOYUTU

- Dump süresi okuma hızıyla, geri yükleme süresi çoğunlukla **index ve kısıt kurulumu**yla sınırlıdır. `pg_restore -j N` index'leri paralel kurar; `maintenance_work_mem`'i geri yükleme süresince artırmak index kurulumunu hızlandırır.
- Uzun dump xmin ufkunu tutar (VACUUM gecikir); büyük sistemlerde mantıksal dump'ı bir replikadan al.
- `pg_stat_statements` ihmal edilebilir bir yük getirir ve üretimde açık olmalıdır; `track_io_timing = on` G/Ç sürelerini de ekler (saat çağrısı maliyetini `pg_test_timing` ile ölç).
- Havuz boyutu: CPU çekirdeği ve disk paralelliğiyle sınırlıdır; "daha çok bağlantı = daha çok iş" değildir. Başlangıç noktası olarak çekirdek sayısının birkaç katı ile ölçerek ayarla.

---

### 10. GERÇEK DÜNYA DESENLERİ

**Desen 1 — 3-2-1 kuralı:** 3 kopya, 2 farklı ortam, 1 farklı yer (bulut bölgesi/hesap). Yedek hesabı üretim hesabından **ayrı** kimlik bilgileriyle (fidye yazılımı yedekleri de siler).

**Desen 2 — Katmanlı strateji:** streaming replika (donanım kaybı, dakikalar) + WAL arşivi ve haftalık temel yedek (PITR, dakikalar RPO) + günlük mantıksal dump (sürüm geçişi, tek tablo kurtarma, uzun saklama).

**Desen 3 — Tatbikat takvimi:** ayda bir otomatik geri yükleme + parmak izi + envanter; sonuç ve süre bir tabloya yazılır, süre RTO'yu aşarsa alarm.

**Desen 4 — İzleme panosu (en az):** bağlantı sayısı / `max_connections`, en eski işlem yaşı, replikasyon gecikmesi, en eski slotun tuttuğu WAL, ölü satır oranı en yüksek 5 tablo, `pg_stat_statements` toplam zaman ilk 5, disk doluluğu, son başarılı yedek ve son başarılı **geri yükleme** zamanı.

---

### 11. MİNİ PROJE — "Gece Yarısı Kazası" Runbook'u

`docs/runbook_geri_yukleme.md` yaz (capstone 7. aşamanın provası):
1. Tetikleyici: hangi alarm/şikâyet bu runbook'u başlatır.
2. Karar ağacı: tek tablo mu, tüm veritabanı mı, mantıksal hata mı, donanım mı → hangi yöntem.
3. Komutlar (kopyala-yapıştır), her biri için beklenen çıktı.
4. Doğrulama: parmak izi + envanter betikleri (SV3).
5. Ölçülmüş süreler: bu tezgâhta yedek alma, tam geri yükleme, tablo geri yükleme.
6. İletişim ve kayıt: kim bilgilendirilir, olay sonrası inceleme şablonu.

---

### 12. KONTROL SORULARI

> **Cevaplar:** [cevaplar/M19](../cevaplar/M19_cevaplar.md) — önce kendin çöz ve çalıştır. Laboratuvar (SV) çözüm notları da aynı dosyada.

**S1.** Bir e-ticaret sitesi her gece 03:00'te `pg_dump` alıyor; dump'ın geri yüklemesi 5 saat sürüyor. Saat 18:00'de bir geliştirici `DELETE FROM siparis` (WHERE'siz) çalıştırıyor. RPO ve RTO nedir? Hangi yöntem ikisini de iyileştirir?

**S2.** "Senkron streaming replikamız var, yedeğe gerek yok" cümlesindeki hata nedir? Hangi kaza türüne karşı replika hiçbir şey yapmaz?

**S3.** Geri yükleme sonrası uygulama `permission denied for table siparis` hatası veriyor; tablolar ve veri yerinde. Ne eksik ve tatbikatta nasıl yakalanmalıydı?

**S4.** `pg_stat_statements` çıktısında A sorgusu: `calls = 4 200 000`, `mean = 0.8 ms`; B sorgusu: `calls = 12`, `mean = 9 000 ms`. Hangisiyle başlarsın, neden? A için ilk şüphen ne olur?

**S5.** Uygulama PgBouncer'a (`transaction` kipi) geçtikten sonra çok kiracılı RLS'de nadiren başka kiracının verisi görünüyor. Kodda `SET app.kiraci = ...` kullanılıyor. Mekanizmayı açıkla ve düzelt.

**S6.** Sunucunun disk doluluğu her gün %3 artıyor ama tablo boyutları sabit. `pg_wal` dizini büyüyor. İki olası neden ve her biri için teşhis sorgusu yaz.

---

### 13. ÖZ-DEĞERLENDİRME KARNESİ

| Hedef | Yapabiliyorum mu? | Kanıt |
|-------|-------------------|-------|
| RPO/RTO'dan yedek stratejisi türetiyorum | ☐ Evet ☐ Hayır | |
| Yedek → kaza → geri yükleme tatbikatını yapıp parmak izi + envanterle doğruluyorum | ☐ Evet ☐ Hayır | |
| `pg_dump`'ın neyi içermediğini (roller, bağımlı nesneler) biliyorum | ☐ Evet ☐ Hayır | |
| WAL'ın PITR ve replikasyondaki rolünü açıklıyorum | ☐ Evet ☐ Hayır | |
| `pg_stat_statements` ile toplam zamana göre öncelik belirliyorum | ☐ Evet ☐ Hayır | |
| `pg_stat_activity`'den kilit zincirini ve uzun işlemi buluyorum | ☐ Evet ☐ Hayır | |
| Havuzlama kiplerinin bozduğu oturum özelliklerini sayıyorum | ☐ Evet ☐ Hayır | |
| SCRAM, `pg_hba.conf`, TLS ve alan şifrelemenin rolünü ayırıyorum | ☐ Evet ☐ Hayır | |

---

### 14. ÖZET KART

```
M19 — OPERASYON
──────────────────────────────────────────────────────────
RPO / RTO         : ne kadar VERİ / ne kadar SÜRE kaybedebilirsin → strateji buradan
pg_dump           : tutarlı snapshot, seçici, sürümler arası; ROLLER YOK (pg_dumpall -g)
-Fc + pg_restore  : seçici ve paralel (-j) geri yükleme
Tatbikat          : yedekle → boz → AYRI hedefe geri yükle → parmak izi + envanter → süreyi ölç
Tablo geri yükle  : bağımlı view/trigger gelmez (CASCADE ile gitmiş olabilir)
WAL               : çökme kurtarma + PITR + replikasyon
PITR              : temel yedek + WAL arşivi + recovery_target_time (pause)
Replika           : donanım kaybına karşı; DROP TABLE'a karşı DEĞİL
Slot              : kopuk slot = dolan disk + tutulan xmin
İzleme            : pg_stat_statements (toplam zaman!), pg_stat_activity, pg_stat_user_tables
Havuz             : transaction kipi → SET LOCAL, oturum PREPARE/LISTEN/advisory yok
Kimlik            : scram-sha-256, hostssl, verify-full, en dar pg_hba kuralı üstte
pgcrypto          : crypt+gen_salt('bf') parola; anahtar SQL metnine girmez
amcheck           : bt_index_check → boş sonuç = tutarlı
SQLite            : VACUUM INTO / .backup ; MySQL: mysqldump --single-transaction + binlog
```

---

### 15. İLERİ OKUMA

- PostgreSQL 17 Docs — *Backup and Restore* (Ch. 25: SQL Dump, File System Level Backup, Continuous Archiving and PITR), *High Availability, Load Balancing, and Replication* (Ch. 26), *Monitoring Database Activity* (Ch. 27), *Client Authentication* (Ch. 20, `pg_hba.conf`), *pg_stat_statements*, *amcheck*, *pgcrypto*.
- PgBouncer — *Features* (kiplerin desteklediği oturum özellikleri tablosu).
- SQLite — *VACUUM INTO*, *Online Backup API*, *PRAGMA integrity_check*.
- MySQL 8.4 Reference Manual — *Backup and Recovery* (Ch. 9), *mysqldump*, *Point-in-Time Recovery Using Binary Log*.

---

### 16. SONRAKİ MODÜLE KÖPRÜ

Artık bir veritabanını kurmayı, sorgulamayı, hızlandırmayı, güvenceye almayı ve kaybettiğinde geri getirmeyi biliyorsun. [M18a](M18a_capstone_tasarim.md)/[M18b](M18b_capstone_analitik_tuning.md) bunların hepsini bir çok kiracılı helpdesk sisteminde **çözümlü örnek** olarak birleştirir. Ardından gelen [Capstone](../CAPSTONE/README.md) aynı alanda yeni gereksinimleri **senin** karşılamanı ister — 7. aşaması bu modüldeki tatbikatın ölçülmüş runbook'udur.

---

## 🔗 Bağlantılar

### ➡️ Sıradaki Modüller
- [M18a — Capstone Tasarım](M18a_capstone_tasarim.md) · [Capstone brief](../CAPSTONE/README.md)

### ⬅️ Önceki
- [M17 — Performans Tuning](M17_performans_tuning.md)

### 💡 Temel Kavramlar
- `pg_dump` · `pg_restore` · RPO/RTO · WAL · PITR · replikasyon
- `pg_stat_statements` · havuzlama · SCRAM · `pgcrypto` · `amcheck`
- Kartlar: [Yedekleme ve PITR](../kavramlar/Yedekleme_PITR.md) · [WAL](../kavramlar/WAL.md) · [VACUUM](../kavramlar/VACUUM.md)

### 🏠 Ana Sayfa
- [⬆️ SQL Vault Ana Sayfa](../SQL_ANASAYFA.md)
