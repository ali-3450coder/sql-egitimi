---
title: "M19 — Cevap Anahtarı"
type: cevap
modul: "[[M19_operasyon|M19]]"
---

# M19 — Cevap Anahtarı

## Kontrol soruları

**S1.** **RPO ≈ 15 saat** (03:00 dump'ı ile 18:00 kazası arasındaki tüm siparişler kaybolur). **RTO ≥ 5 saat** (geri yükleme) + karar ve doğrulama süresi. Ayrıca 18:00'e kadarki siparişleri yeniden girmek ayrı bir iş. İyileştirme: **WAL arşivi + temel yedek (PITR)** — `recovery_target_time = '... 17:59:59'` ile kaza anının hemen öncesine dönülür (RPO dakikalar/saniyeler), ve geri yükleme dosya kopyası + WAL oynatması olduğu için çoğu zaman dump'tan hızlıdır. Kaza tek tabloyu etkilediğinden en hızlısı: PITR'ı **ayrı** bir sunucuya yapıp yalnız `siparis` tablosunu oradan geri taşımak. Önleyici: elle DML işlem içinde ([M00b](../modules/M00b_veri_tipleri_ddl_dml.md) T2), üretimde geliştiriciye `DELETE` yetkisi yok.

**S2.** Replika **erişilebilirlik** sağlar, geçmişi değil: birincildeki her değişikliği — `DROP TABLE`, `WHERE`'siz `DELETE`, hatalı göç, uygulama hatasıyla bozulan veri, fidye yazılımının şifrelediği satırlar — milisaniyeler içinde kendine de uygular. Mantıksal hataya (insan/uygulama hatası) karşı hiçbir şey yapmaz. Gerekli: zaman noktasına dönülebilen yedek (PITR) ve/veya gecikmeli replika (`recovery_min_apply_delay = '1h'`).

**S3.** `pg_dump` (özellikle `--no-privileges` ya da `--no-owner` ile) ya da yalnız şema dump'ı rolleri içermez; rol yoksa `GRANT`'lar da uygulanamaz. Eksik: `pg_dumpall --globals-only` ile alınan roller (ve parola hash'leri) ve/veya yetki betiği. Tatbikatta yakalama: geri yüklenen veritabanına **uygulama rolüyle** bağlanıp temel işlemleri (okuma, yazma) çalıştıran bir duman testi; envanter karşılaştırmasına yetkileri de eklemek (`information_schema.role_table_grants` ya da `\dp` çıktısı).

**S4.** **A** ile: toplam zamanı 4 200 000 × 0.8 ms ≈ 3 360 s ≈ 56 dakika; B: 12 × 9 s = 108 s. A toplamın ~30 katı. İlk şüphe **N+1 deseni**: uygulama bir döngüde satır başına aynı sorguyu çalıştırıyor (ör. her sipariş için müşteriyi ayrı ayrı çekmek). Çözüm sorguyu hızlandırmak değil çağrı sayısını düşürmek: tek sorguda `JOIN` ya da `WHERE id = ANY($1)`. A gerçekten tekil çağrılar ise: `EXPLAIN (ANALYZE, BUFFERS)` ile planına bak (0.8 ms'nin çoğu planlama ya da ağ olabilir; hazırlanmış ifade düşün).

**S5.** `SET` oturum düzeyinde kalıcıdır. `transaction` kipinde PgBouncer her işlemden sonra sunucu bağlantısını havuza geri verir; `app.kiraci` değeri o **sunucu bağlantısında** kalır. Başka bir istemcinin işlemi aynı sunucu bağlantısını aldığında, kendi `SET`'ini yapmadan önce (ya da `SET`'i hiç yapmayan bir kod yolunda) önceki kiracının kimliğiyle çalışır → RLS politikası yanlış kiracının satırlarını döndürür. Düzeltme: her işlemde `BEGIN; SET LOCAL app.kiraci = $1; ...; COMMIT;` — `SET LOCAL` işlem sonunda geri alınır. Politikada `nullif(current_setting('app.kiraci', true), '')::int` → kimlik yoksa 0 satır ([M16b](../modules/M16b_yetkilendirme_rls.md) Örnek 9). Ek önlem: PgBouncer `server_reset_query` `transaction` kipinde **uygulanmaz**; ona güvenme.

**S6.** (1) **Kopuk/geride kalan replikasyon slotu**: slot, tüketicisinin almadığı WAL'ı silinmekten korur.
```sql
SELECT slot_name, active, restart_lsn,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS tutulan_wal
FROM pg_replication_slots ORDER BY restart_lsn;
```
(2) **WAL arşivlemesi başarısız**: `archive_command` hata veriyorsa PostgreSQL arşivlenmemiş WAL'ı silmez.
```sql
SELECT archived_count, failed_count, last_failed_wal, last_failed_time, last_archived_time
FROM pg_stat_archiver;
```
(Üçüncü olasılık: çok yüksek `wal_keep_size`/`min_wal_size` ayarı — `SHOW` ile kontrol.) Müdahale: kullanılmayan slotu `pg_drop_replication_slot`, arşiv hedefini düzelt; önlem `max_slot_wal_keep_size` ve disk/slot alarmı.

## Laboratuvar çözüm notları

- **SV1:** Tezgâh formülleri deterministiktir; değerler §5 Örnek 1 ile aynı olmalı. Farklıysa: tezgâh farklı bir sürümle kurulmuş ya da `test_m19` önceki deneylerle değişmiş (yeniden kur). `numeric` metne çevriminde ondalık biçim aynı olduğu sürece motor sürümü etkilemez.
- **SV2 (a):** Parmak izi **değişir**, satır sayısı değişmez — sayımın yetersizliğinin kanıtı. **(b)** Hayır: `ORDER BY`'sız `string_agg` girdiyi planın ürettiği sırayla birleştirir; paralel tarama, farklı plan ya da geri yükleme sonrası farklı fiziksel sıra farklı metin → farklı `md5` üretir (aynı veri için "yanlış alarm"). **(c)** `musteri`'ye bağlı FK kısıtı (`siparis_musteri_id_fkey`) silinir — `siparis` tablosu **silinmez**, yalnız kısıt; `CASCADE`'siz `DROP` şu hatayı verir: `cannot drop table musteri because other objects depend on it` / `DETAIL: constraint siparis_musteri_id_fkey on table siparis depends on table musteri` / `HINT: Use DROP ... CASCADE to drop the dependent objects too.` (PGlite'ta doğrulandı).
- **SV3 (iskelet):**
  ```sql
  SELECT n.nspname AS sema, c.relkind::text AS tur, c.relname AS ad
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'test_m19'
  UNION ALL
  SELECT connamespace::regnamespace::text, 'kisit:' || contype, conname FROM pg_constraint WHERE connamespace = 'test_m19'::regnamespace
  UNION ALL
  SELECT pronamespace::regnamespace::text, 'fonksiyon', proname FROM pg_proc WHERE pronamespace = 'test_m19'::regnamespace
  UNION ALL
  SELECT n.nspname, 'trigger', t.tgname FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'test_m19' AND NOT t.tgisinternal;
  ```
  İki veritabanında çıktıyı bir tabloya (ya da dosyaya) al, iki yönlü `EXCEPT`. Örnek 4 durumunda kaynakta olup hedefte olmayan satır: `test_m19 | v | v_ozet`.
- **SV4:** Değerlendirme ölçütü runbook'un **ölçülmüş** süreleri ve doğrulama adımlarıdır. Tablo + bağımlıları için: `pg_restore -l test_m19.dump > liste.txt`, listede `siparis` tablosu, verisi, kısıtları, index'i ve `v_ozet` satırlarını bırakıp diğerlerini `;` ile yorumla, `pg_restore -L liste.txt -d sql_egitim test_m19.dump`.

[⬅️ Modül](../modules/M19_operasyon.md) · [Cevap dizini](README.md)
