# Değişiklik günlüğü

## 2026-12-07 — Denetim sonrası düzeltme sürümü

Bağımsız bir içerik denetiminin bulguları uygulandı. Denetimin kendisi bu klasörün dışında tutuluyor.

### Doğrulama

| Motor | Durum |
|---|---|
| PostgreSQL 17.5 | Örnekler ve tezgâhlar PGlite 0.3.16 (PostgreSQL 17.5 WASM) ile yeniden çalıştırıldı. PGlite'ta olmayan eklentiler (`pgstattuple`, `pg_stat_statements`, `pageinspect` vb.), PITR, replikasyon, PgBouncer ve iki oturumlu deneyler **çalıştırılamadı**. |
| SQLite | Taşınabilirlik iddiaları SQLite 3.45 (Python `sqlite3`) ve 3.53 (komut satırı) ile denendi. |
| MySQL 8.4 | **Yeniden çalıştırılmadı.** `[MySQL]` bloklarının regresyonu gerçek bir MySQL 8.4 sunucusu ister ve hâlâ yapılmalıdır. |

Süre ve buffer sayıları donanıma bağlıdır. Bazı tezgâh betikleri veriyi formülle **yeniden kurar**; başlıklarında belirtildiği gibi mutlak sayılar metinden birkaç yüzde farklı çıkabilir.

### Eklendi

- **Yeni modüller:** M00b (veri tipleri, DDL, DML), M08b (ER tasarımı, 4NF/5NF, migration), M09b (UPSERT, MERGE, JSON), M19 (operasyon: yedek, geri yükleme, izleme, güvenlik). Toplam 34 modül.
- **M17 §5 B:** teşhis iş akışı. Sargable yeniden yazım, genişletilmiş istatistik, şişme, `work_mem` ve bölümleme örnekleri, hepsi ölçümlü.
- **Tezgâhlar:** `seed/tezgah/` (30 betik) ve iki oturumlu deneyler için `seed/oturum/`. Her modülün META'sında "Tezgâh / önce çalıştır" satırı var.
- **Cevap anahtarları:** `cevaplar/`.
- **CAPSTONE:** bağımsız, çok kiracılı destek masası projesi. Gereksinimler, aşamalar, rubrik, 12 otomatik kabul testi ve referans çözüm. Kabul testleri iki saat diliminde 12/12 geçti; mutasyon testleri hatalı çözümleri yakaladı.
- **FINAL:** aşama kapıları G0–G5, 30 yaygın yanılgı, 20 karma problem, 15 mülakat problemi, 8 üretim olayı senaryosu.
- **REFERANS:** sözdizimi el kitabı ve motor farkları tablosu.
- **Kavram kartları:** UPSERT/MERGE, şema göçü, yedekleme/PITR, bölümleme, genişletilmiş istatistik (toplam 33).
- **PG 18 notları:** `disable_cost` yerine "disabled nodes", `BUFFERS` varsayılanı, B-tree skip scan, `NOT NULL` kısıtlarının `pg_constraint`'te görünmesi, `RETURNING old/new`, sanal üretilmiş sütunlar.
- `CONTRIBUTING.md`, `SECURITY.md`, `.gitattributes` (LF), `.gitignore`'da `_ogrenci/`.

### Düzeltildi

- Teknik hatalar: NULL istisnaları, SQLite `NUMERIC` afinitesi, `min`/`max`'ın yeniden agregelenebilmesi, `UNION` tip çözümleme mesajı, plan sayıları, EXPLAIN seçenek sayısı ve benzeri.
- Sorgu ile "gerçek çıktı" uyuşmazlıkları: eksik `ORDER BY`, takma ad başlıkları, örnek sorgu ile çıktının farklı olması.
- Ölçülmemiş sayısal iddialar ya ölçüldü ya da "çıkarım" olarak işaretlendi.
- Gezinme: frontmatter `prereqs`/`next` META satırlarından üretildi (tutarlılık betiği 0 fark). Eski modül adları (M04, M06, M10, M15, M16, CMP-03) bağlantılı yarı modüllere çevrildi. Anlamsız kavram bağlantıları kaldırıldı. Göreli bağlantı denetimi: 0 kırık.
- Obsidian grafik renk grupları `difficulty` özelliğine bağlandı.
- Kurulum: `createdb --locale=C.UTF-8`, MySQL için `utf8mb4`; M00'daki MySQL komutu README ile hizalandı.
- Sahte anahtarlar `DUMMY` biçimine çevrildi.

### Bilinen açıklar

- MySQL regresyonu yapılmadı (bkz. Doğrulama).
- M15b Örnek 17 yeniden çalıştırılmadı.
- CAPSTONE referans çözümünde SLA özeti sorgusu 200 000 bilette ~0,7 sn sürer. Darboğaz belgelenmiştir (`CAPSTONE/cozum/README.md`); iyileştirmesi öğrenciye bırakılmıştır.
- Modüller hâlâ uzundur (ortalama ~1100 satır). Süreç notlarının bir kısmı katlanır bölüme alındı; yapısal kısaltma yapılmadı.
- Depo henüz bir git deposu değil. `git init` sonrası `git add --renormalize .` ile satır sonları `.gitattributes`'a göre normalize edilmeli.

[⬆️ Ana Sayfa](SQL_ANASAYFA.md)
