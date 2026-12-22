<p align="center">
  <img src="assets/hero-3d.svg" alt="SQL Sıfırdan Zirveye — 3D Veritabanı Motorları ve Sorgu Planlayıcı" width="100%" />
</p>

<p align="center">
  <a href="SQL_ANASAYFA.md"><strong>🏠 Ana Sayfa</strong></a> &nbsp;•&nbsp;
  <a href="OGRENME_HARITASI.md"><strong>🗺️ Öğrenme Haritası</strong></a> &nbsp;•&nbsp;
  <a href="ogrenme_haritasi.html"><strong>🌐 İnteraktif Harita</strong></a> &nbsp;•&nbsp;
  <a href="modules/M00_ilk_adim.md"><strong>🚀 İlk Modül (M00)</strong></a> &nbsp;•&nbsp;
  <a href="CAPSTONE/"><strong>🏆 Capstone</strong></a> &nbsp;•&nbsp;
  <a href="FINAL/"><strong>🎯 Final (G0–G5)</strong></a>
</p>

<p align="center">
  <img src="assets/engines-pipeline.svg" alt="PostgreSQL 17, SQLite 3.46+ ve MySQL 8.4 Sorgu İşleme Hattı" width="100%" />
</p>

## Motor Doğrulama Durumu (Şeffaf Pano)

<table>
  <tr>
    <td width="33%" align="center" valign="top">
      <h3>🟢 PostgreSQL 17</h3>
      <p><strong>Birincil Motor</strong><br/>PG 17.5 uyumlu motorda (PGlite) modül tezgâhlarıyla doğrulandı. <em>(<code>pgstattuple</code>, 2-oturumlu kilit ve replikasyon gerçek sunucuda denenir.)</em></p>
    </td>
    <td width="33%" align="center" valign="top">
      <h3>🟢 SQLite 3.46+</h3>
      <p><strong>Gömülü Motor</strong><br/>SQLite 3.45 (Python) ve 3.53 (CLI) ile <code>./scripts/sq</code> üzerinden doğrulandı.</p>
    </td>
    <td width="33%" align="center" valign="top">
      <h3>🟡 MySQL 8.4 LTS</h3>
      <p><strong>CMP &amp; Karşılaştırma</strong><br/>Bu sürümde yeniden çalıştırılmadı; önceki ölçümlerdir. Kendi MySQL 8.4 kurulumunda doğrula.</p>
    </td>
  </tr>
</table>

<p align="center"><img src="assets/divider.svg" alt="" width="100%" /></p>

## Hızlı İçerik Mimarisi

| Paket | Adet | Ne İçerir? |
|---|---|---|
| [`modules/`](modules/) | **34 modül** | **30 ana** (`M00`–`M19`) + **4 karşılaştırma** (`CMP01`–`CMP03b`) |
| [`cevaplar/`](cevaplar/) | **34 dosya** | Her modülün kontrol soruları ve `SV1 → SV4` laboratuvar çözümleri |
| [`kavramlar/`](kavramlar/) · [`MOC/`](MOC/) | **33 kart · 7 MOC** | MVCC, WAL, B-tree, izolasyon seviyeleri ve konu haritaları |
| [`CAPSTONE/`](CAPSTONE/) | **Tam Proje** | Brief, gereksinimler, rubrik, kabul testleri ve ayrı `cozum/` |
| [`FINAL/`](FINAL/) · [`REFERANS/`](REFERANS/) | **G0–G5 + El Kitabı** | Sık yanlış bilinenler, karma problemler, mülakat, olay tatbikatları, sözdizimi |
| [`seed/`](seed/) · [`scripts/sq`](scripts/sq) | **~77 MB Tezgâh** | 3 motor şema/veri + `perf_harness.sql` (200.000 müşteri, 1.000.000 sipariş) |

## Kurulum (3 Adım)

> **Motorlar:** [PostgreSQL 17](https://www.postgresql.org/download/) · [SQLite 3.46+](https://www.sqlite.org/download.html) · [MySQL 8.4 LTS](https://dev.mysql.com/downloads/mysql/). Windows'ta **Git Bash** önerilir (`scripts/sq` bash betiğidir). PostgreSQL varsayılan kullanıcısı `postgres` ise `export PGUSER=postgres` çalıştır.

```bash
# 1) PostgreSQL (çıktılar C.UTF-8 ile alındı; Windows'ta --locale=C kullanabilirsin)
createdb --template=template0 --encoding=UTF8 --locale=C.UTF-8 sql_egitim
psql -d sql_egitim -f seed/schema_pg.sql
psql -d sql_egitim -f seed/fixtures.sql
psql -d sql_egitim -c "ALTER DATABASE sql_egitim SET search_path = egitim, public;"

# 2) SQLite ve MySQL
./scripts/sq < seed/schema_sqlite.sql
./scripts/sq < seed/fixtures_sqlite.sql
mysql -u root -p --default-character-set=utf8mb4 < seed/schema_mysql.sql
mysql -u root -p --default-character-set=utf8mb4 < seed/fixtures_mysql.sql

# 3) Performans tezgâhı (M04a/b, M10a/b, M11, M17+) ve doğrulama (üç motor da 10 dönmeli)
psql -d sql_egitim -f seed/perf_harness.sql
psql -d sql_egitim -tAc "SELECT count(*) FROM kullanicilar;"
./scripts/sq "SELECT count(*) FROM kullanicilar;"
mysql -u root -p sql_egitim -sN -e "SELECT count(*) FROM kullanicilar;"
```

<details>
<summary><strong>🛠️ Ek Notlar: <code>scripts/sq</code>, GUI İstemcileri, PG 18 ve Sıfırlama</strong></summary>

- **`scripts/sq`:** `seed/egitim.db` dosyasına bağlanır, yabancı anahtarları açar ve UTF-8 Türkçe karakterleri korur (`./scripts/sq -header -column "SELECT * FROM kategoriler;"`). Özel yol için `SQLITE_EXE` / `EGITIM_DB` değişkenlerini kullan.
- **GUI (DBeaver, pgAdmin, DB Browser, Workbench):** `\d`, `\gset`, `\timing`, `\set` çalışmaz; otomatik commit ve 200–500 satır sınırı uygulanır. `M13a–M14` iki oturumlu deneyler için iki **psql** penceresi, ölçüm için `EXPLAIN (ANALYZE)` kullan.
- **Sıfırlama:** PG şeması kendini düşürüp yeniden kurar; SQLite için önce `seed/egitim.db` dosyasını sil.
- **PostgreSQL 18:** İçerik PG 17'ye göredir; PG 18 farkları (`uuidv7()`, `OLD`/`NEW` `RETURNING`, sanal üretilmiş sütunlar, asenkron I/O) ilgili yerlerde not edilmiştir.
- **Çalışma yolu:** [`SQL_ANASAYFA.md`](SQL_ANASAYFA.md) → [`CALISMA_KURALLARI.md`](CALISMA_KURALLARI.md) → [`modules/M00_ilk_adim.md`](modules/M00_ilk_adim.md) (her modülün `SV4` laboratuvarını tamamla).

</details>

<p align="center"><img src="assets/divider.svg" alt="" width="100%" /></p>

## Lisans, Katkı ve İletişim

Telif hakkı © 2026 **ali-3450coder** · SQL/Betikler: [MIT](LICENSE) · İçerik: [CC BY-SA 4.0](LICENSE-CONTENT.md) · [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · Soru ve katkılar için **GitHub Issues / Discussions**.
