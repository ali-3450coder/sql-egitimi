<p align="center">
  <img src="assets/hero-3d.svg" alt="SQL Sıfırdan Zirveye — 3D Veritabanı Motorları ve Sorgu Planlayıcı" width="100%" />
</p>

<p align="center">
  <strong>PostgreSQL 17 · SQLite 3.46+ · MySQL 8.4 LTS — Üç Gerçek Motorda Ölçülmüş Uygulamalı SQL Eğitimi</strong><br />
  Hazırlayan: <strong>ali-3450coder</strong>
</p>

<p align="center">
  <a href="SQL_ANASAYFA.md"><strong>🏠 Ana Sayfa</strong></a> ·
  <a href="OGRENME_HARITASI.md"><strong>🗺️ Öğrenme Haritası</strong></a> ·
  <a href="ogrenme_haritasi.html"><strong>🌐 İnteraktif Harita</strong></a> ·
  <a href="modules/M00_ilk_adim.md"><strong>🚀 İlk Modül (M00)</strong></a> ·
  <a href="CAPSTONE/"><strong>🏆 Capstone</strong></a> ·
  <a href="REFERANS/"><strong>📖 Referans</strong></a>
</p>

<p align="center"><img src="assets/divider.svg" alt="" width="100%" /></p>

## Hızlı Bakış

| Metrik | Değer |
|---|---|
| **Modüller** | **34 modül** (**30 ana** `M00`–`M19` + **4 karşılaştırma** `CMP01`–`CMP03b`) |
| **Ek Paketler** | **33 kavram kartı** · **7 MOC haritası** · **Cevap anahtarları** · **CAPSTONE** · **FINAL (G0–G5)** |
| **Motorlar** | **PostgreSQL 17** · **SQLite 3.46+** · **MySQL 8.4 LTS** |
| **Büyük Veri Tezgâhı** | `seed/perf_harness.sql` — 200.000 müşteri, 1.000.000 sipariş (~77 MB) |
| **Lisans** | SQL/Betik: [MIT](LICENSE) · İçerik: [CC BY-SA 4.0](LICENSE-CONTENT.md) · **© 2026 ali-3450coder** |

Modüllerdeki PostgreSQL ve SQLite sorgu sonuçları, `EXPLAIN ANALYZE` planları ve süre ölçümleri gerçek motor çıktılarıdır; MySQL bölümlerinin durumu için aşağıdaki **Doğrulama durumu** tablosuna bak. Süreler ve bazı plan seçimleri donanıma, sürüme ve ayarlara göre değişir.

## İçerik ve Klasör Yapısı

| Klasör / dosya | İçerik |
|---|---|
| [`SQL_ANASAYFA.md`](SQL_ANASAYFA.md) | Ana sayfa — buradan başla |
| [`OGRENME_HARITASI.md`](OGRENME_HARITASI.md) · [`ogrenme_haritasi.html`](ogrenme_haritasi.html) | Modüllerin ön koşul akış şeması (HTML sürümü tarayıcıda açılır) |
| [`CALISMA_KURALLARI.md`](CALISMA_KURALLARI.md) | Deney ortamı, ölçüm ve etik kuralları, başarı ölçütleri |
| [`modules/`](modules/) | 34 modül (`M00` … `M19`, `CMP01` … `CMP03b`) |
| [`cevaplar/`](cevaplar/) | Cevap anahtarları (modül başına bir dosya) |
| [`CAPSTONE/`](CAPSTONE/) | Bitirme projesi: brief, gereksinimler, rubrik, kabul testleri, `cozum/` |
| [`FINAL/`](FINAL/) · [`REFERANS/`](REFERANS/) | Sık yanlış bilinenler, mülakat, olay tatbikatları, aşama kapıları (G0–G5) ve başvuru el kitabı |
| [`kavramlar/`](kavramlar/) · [`MOC/`](MOC/) | 33 kavram kartı ve 7 konu haritası |
| [`seed/`](seed/) | Üç motor için şema/örnek veri dosyaları ve `seed/tezgah/` deney tezgâhları |
| [`scripts/sq`](scripts/sq) | SQLite kısayolu (`seed/egitim.db`, yabancı anahtar açık, UTF-8) |

> Her modül aynı düzeni izler: öğrenme hedefleri, kavramsal temel, gerçek çıktılı sorgu yürüyüşleri, dört seviyeli laboratuvar (`SV1 → SV4`), tuzaklar, güvenlik ve performans boyutu, mini proje, kontrol soruları ve öz-değerlendirme karnesi. Depo [Obsidian](https://obsidian.md) kasası olarak da düz Markdown olarak da kullanılabilir.

<p align="center"><img src="assets/divider.svg" alt="" width="100%" /></p>

## Kurulum

### 1. Motorları Kur

| Motor | Gerekli mi? | Kaynak |
|---|---|---|
| **PostgreSQL 17** | **Evet** — modüllerin çoğu PostgreSQL üzerinde ilerler | https://www.postgresql.org/download/ |
| **SQLite 3.46+** (`sqlite3`) | Evet — motor farkı bölümleri için | https://www.sqlite.org/download.html |
| **MySQL 8.4 LTS** | Karşılaştırma modülleri (CMP) ve `[MySQL]` bölümleri için | https://dev.mysql.com/downloads/mysql/ |

`psql`, `sqlite3` ve `mysql` komutlarının PATH'te olduğundan emin ol. Windows'ta komutları **Git Bash** ile çalıştırman önerilir (`scripts/sq` bash betiğidir).

> **PostgreSQL kullanıcısı:** Kurulumun yalnız `postgres` kullanıcısını oluşturduysa komutlara `-U postgres` ekle ya da bir kez `export PGUSER=postgres` çalıştır.

### 2. Eğitim Veritabanını Kur

Komutları **proje kökünden** çalıştır (`fixtures.sql` yalnız PostgreSQL içindir):

```bash
# PostgreSQL (modül çıktıları C.UTF-8 ile alındı; Windows'ta --locale=C kullanabilirsin)
createdb --template=template0 --encoding=UTF8 --locale=C.UTF-8 sql_egitim
psql -d sql_egitim -f seed/schema_pg.sql
psql -d sql_egitim -f seed/fixtures.sql
psql -d sql_egitim -c "ALTER DATABASE sql_egitim SET search_path = egitim, public;"

# SQLite — seed/egitim.db dosyasını oluşturur
./scripts/sq < seed/schema_sqlite.sql
./scripts/sq < seed/fixtures_sqlite.sql

# MySQL — sql_egitim veritabanını kendisi oluşturur
mysql -u root -p --default-character-set=utf8mb4 < seed/schema_mysql.sql
mysql -u root -p --default-character-set=utf8mb4 < seed/fixtures_mysql.sql
```

Performans modülleri (`M04a/M04b`, `M10a/M10b`, `M11`, `M17+`) için büyük veri seti (200.000 müşteri, 1.000.000 sipariş; ~77 MB):

```bash
psql -d sql_egitim -f seed/perf_harness.sql
```

### 3. Kurulumu Doğrula

Üç motor da **10** kullanıcı döndürmeli:

```bash
psql -d sql_egitim -tAc "SELECT count(*) FROM kullanicilar;"
./scripts/sq "SELECT count(*) FROM kullanicilar;"
mysql -u root -p sql_egitim -sN -e "SELECT count(*) FROM kullanicilar;"
```

Tablolar: `kategoriler` · `kullanicilar` · `adresler` · `urunler` · `siparisler` · `siparis_kalemleri` · `odemeler` · `yorumlar`

<details>
<summary><strong>Ek notlar: <code>scripts/sq</code>, grafik arayüz (GUI) ve sıfırlama</strong></summary>

- **`scripts/sq`:** `seed/egitim.db` dosyasına bağlanır, yabancı anahtar denetimini açar ve Türkçe karakterleri bozmadan iletir. Örnek: `./scripts/sq -header -column "SELECT * FROM kategoriler;"`. `sqlite3` PATH'te değilse `SQLITE_EXE`, başka bir dosya için `EGITIM_DB` ortam değişkenini kullan.
- **Grafik arayüz (DBeaver, pgAdmin, DB Browser, MySQL Workbench):** `psql` meta-komutları (`\d`, `\gset`, `\timing`, `\set`) GUI'de çalışmaz; GUI'ler otomatik commit ve 200–500 satır sınırı uygular. `M13a–M14` iki oturumlu deneyleri için iki ayrı **psql** penceresi, ölçüm için `EXPLAIN (ANALYZE)` kullan.
- **Sıfırlama:** PostgreSQL şeması kendini düşürüp yeniden kurar; SQLite için önce `seed/egitim.db` dosyasını sil.

</details>

## Nasıl Çalışmalı?

1. [`SQL_ANASAYFA.md`](SQL_ANASAYFA.md) ve [`OGRENME_HARITASI.md`](OGRENME_HARITASI.md) ile yolu gör.
2. [`CALISMA_KURALLARI.md`](CALISMA_KURALLARI.md) dosyasını bir kez oku.
3. [`modules/M00_ilk_adim.md`](modules/M00_ilk_adim.md) ile başla ve modülleri sırayla izle.
4. Her sorguyu **kendin çalıştır** ve çıktını modüldeki çıktıyla karşılaştır (donanıma göre sürelerden çok **oranlar ve plan biçimleri** karşılaştırılır).
5. Her modülün **SV4** laboratuvarını tamamlamadan sonrakine geçme.

<p align="center"><img src="assets/divider.svg" alt="" width="100%" /></p>

## Doğrulama Durumu

| Kapsam | Durum |
|---|---|
| PostgreSQL blokları | PostgreSQL 17.5 uyumlu bir motorda (PGlite) modül tezgâhlarıyla yeniden çalıştırıldı. Sözde kod, bilerek hata veren örnekler ve aşağıdaki istisnalar dışında hatasız. |
| PostgreSQL'de çalıştırılamayanlar | `pgstattuple`, `pg_stat_statements` sayaçları, iki oturumlu kilit senaryoları (M13a/M14), PITR/replikasyon/PgBouncer (M19), `REINDEX CONCURRENTLY`. Bunları gerçek bir PostgreSQL sunucusunda dene. |
| İstatistik ve süreler | `pg_stat_*` sayaçları ve süreler ortamına göre değişir; oranlar ve plan biçimleri karşılaştırılır. |
| SQLite blokları | SQLite 3.45 (Python `sqlite3`) ve 3.53 (komut satırı) ile denendi. |
| MySQL blokları | **Bu sürümde yeniden çalıştırılmadı.** CMP modüllerindeki ve `[MySQL]` bölümlerindeki çıktılar önceki ölçümlerdir; kendi MySQL 8.4 kurulumunda doğrula. |
| PostgreSQL 18 | İçerik PG 17'ye göredir; PG 18'de değişen davranışlar ilgili yerde not edildi (`uuidv7()`, `OLD`/`NEW` `RETURNING`, sanal üretilmiş sütunlar, asenkron I/O). |

Hata bulursan: [`CONTRIBUTING.md`](CONTRIBUTING.md). Güvenlik notu: [`SECURITY.md`](SECURITY.md).

## Lisans

Telif hakkı © 2026 **ali-3450coder**.

- Ders metinleri ve eğitim içeriği: **CC BY-SA 4.0** — bkz. [`LICENSE-CONTENT.md`](LICENSE-CONTENT.md)
- SQL dosyaları ve betikler: **MIT** — bkz. [`LICENSE`](LICENSE)
