---
title: "CAPSTONE — Referans çözüm"
type: capstone-cozum
---

# Referans çözüm

> ⚠️ Kendi çözümünü bitirmeden okuma. Bu, **bir** doğru çözümdür; seninki farklı olabilir ve daha iyi olabilir. Puanı kabul testleri ve gerekçe belirler, bu dosyaya benzerlik değil.

## Kurulum ve doğrulama

```bash
createdb hd_capstone
psql -d hd_capstone -f CAPSTONE/kabul/kontrol_verisi.sql
psql -d hd_capstone -f CAPSTONE/cozum/01_sema.sql
psql -d hd_capstone -f CAPSTONE/cozum/02_api.sql
psql -d hd_capstone -f CAPSTONE/cozum/03_guvenlik.sql
psql -d hd_capstone -f CAPSTONE/kabul/kabul_testleri.sql      # T01–T12 GECTI
psql -d hd_capstone -f CAPSTONE/cozum/04_perf_veri.sql         # aşama 5: ~200K ticket, ~970K olay
```

**Doğrulama kaydı:** Bu çözüm PostgreSQL 17.5 uyumlu PGlite üzerinde kuruldu ve **12/12 kabul testi geçti**. Testler oturum saat dilimi `UTC` ve `America/New_York` iken ayrı ayrı koşuldu, aynı sonuç alındı. Kurulum ikinci kez çalıştırıldı, testler tekrar 12/12 geçti. Testlerin hatalı çözümü yakaladığı dört **mutasyonla** kontrol edildi:

| Kasıtlı hata | Yakalayan test |
|---|---|
| Müşterinin kendi mesajı "ilk yanıt" sayılıyor | T04, T06 |
| Tatil günleri mesaiye sayılıyor | T04, T05, T06 |
| KVKK silmede mesaj metni temizlenmiyor | T10 (`hd.ticket_olay` = 7 satırda iz) |
| Hiçbir görünümde `security_invoker` yok (görünüm sahibi süper kullanıcı) | T08 (uygulama rolü 30 satır görüyor) |

## ER diyagramı

```mermaid
erDiagram
    KIRACI ||--o{ KULLANICI : "sahibi"
    KIRACI ||--o{ SLA_POLITIKA : "tanımlar"
    KULLANICI |o--o{ KULLANICI : "yonetici (aynı kiracı)"
    KULLANICI ||--o{ TICKET : "acar (aynı kiracı)"
    SLA_POLITIKA ||--o{ TICKET : "kiraci+oncelik"
    TICKET ||--o{ TICKET_OLAY : "olaylar (FK yok, ADR-003)"
    TICKET_ARSIV ||--o{ TICKET_OLAY : "olaylar"
    KULLANICI ||--o{ TICKET_OLAY : "yapan"
    TICKET {
      bigint id PK
      bigint kiraci_id
      bigint acan_id
      text oncelik
      timestamptz olusturma
    }
    TICKET_OLAY {
      bigint id PK
      timestamptz zaman PK "bölüm anahtarı"
      bigint kiraci_id
      bigint ticket_id
      text tur
      bigint yapan_id
    }
```

Normal form: tüm tablolar BCNF. Ticket'ta `durum`, `ilk_yanit` ve `cozum` sütunu **yok**. Bunlar olaylardan türetilir, çünkü saklansalar olay günlüğüne bağımlı türetilmiş veri olurlardı (ADR-002). Arşivde ise taşıma anında dondurulurlar, bilinçli bir denormalizasyon (ADR-003).

## Mimari kararlar (ADR özeti)

**ADR-001 — Kiracı bütünlüğü bileşik FK ile, görünürlük RLS ile.**
- *Karar:* Her tabloda `kiraci_id`. Kullanıcıya ve SLA politikasına giden FK'lar `(kiraci_id, …)` bileşik. RLS politikası `kiraci_id = hd.aktif_kiraci()`.
- *Reddedilen:* Yalnız RLS. RLS okumayı sınırlar ama yanlış kiracının kullanıcısını referans gösteren bir yazmayı (yönetici işlemleriyle) engellemez (M18a bulgusu).
- *Reddedilen:* Kiracı başına ayrı şema. 50 kiracıda yönetilebilir, 5000'de göç ve izleme maliyeti katlanır.

**ADR-002 — Durum ve SLA anları olaylardan türetilir.**
- *Karar:* `hd.v_ticket_durum`: ilk personel yanıtı (alt sorgu) + en son durum olayı (`LATERAL … LIMIT 1`).
- *Reddedilen:* Ticket'ta tetikleyiciyle güncellenen `durum`/`ilk_yanit` sütunları. Okuma daha hızlı olur, ama olay geç gelirse ya da sırası değişirse (yeniden açma) tetikleyici mantığı hataya açıktır ve tutarlılık testi gerekir.
- *Sonuç:* Ajan kuyruğu için yeterince hızlı (aşağıda). SLA özeti mesai hesabı nedeniyle pahalı. Bir sonraki adım, çözüm anında SLA sonucunu bir özet tabloya yazmak olurdu.

**ADR-003 — Olay günlüğü aylık bölümlenir; ticket arşivi ayrı tablo.**
- *Karar:* `ticket_olay` `RANGE (zaman)` ile aylık bölümlenir. PK `(id, zaman)` olur, çünkü bölüm anahtarı PK'da olmak zorunda. Çözülmüş eski ticket'lar `ticket_arsiv`'e tek ifadede taşınır (`DELETE … RETURNING` → `INSERT`).
- *Reddedilen:* `ticket`'ı `arsivde` boolean'ına göre LIST bölümlemek. Satır bölümler arasında otomatik taşınır, ama PK `(id, arsivde)` olmak zorunda kalır ve `id` tekilliği kaybolur.
- *Bedel:* `ticket_olay → ticket` FK'sı yok. Ticket iki tablodan birinde olabilir ve bölümlenmiş tablodan bölümlenmiş olmayana FK'nın taşıma sırasında bozulması gerekir. Bütünlük yükleme fonksiyonu ve uygulama katmanıyla korunur; bilinen bir sınır.
- *Öğrenilen:* Performans verisi Ocak–Nisan'a yayılıyor, ama yalnız Şubat ve Mart bölümleri tanımlı. Ocak ve Nisan olayları `DEFAULT` bölüme düştü. Üretimde gelecek ayların bölümleri önceden oluşturulmalı (zamanlanmış iş ya da `pg_partman`). `DEFAULT` bölümü dolduktan sonra o aralık için yeni bölüm eklemek, `DEFAULT`'un taranmasını ve kilitlenmesini gerektirir.

**ADR-004 — `security_invoker` görünümler + `FORCE ROW LEVEL SECURITY`.**
- *Karar:* API görünümleri çağıranın kimliğiyle çalışır. Uygulama rolü alttaki tablolarda `SELECT` yetkisine sahiptir, satırları RLS sınırlar. Yönetim fonksiyonları (yükleme, KVKK, arşiv) uygulama rolüne kapalıdır.
- *Reddedilen:* Varsayılan (sahip yetkili) görünümler. Sahip süper kullanıcı ya da tablo sahibi ise RLS atlanır ve mutasyon testinde 30 satır sızdı.

**ADR-005 — Mesai dakikası gün gün kesişimle hesaplanır.**
- *Karar:* `hd.mesai_dk(a, b)`: aralıktaki her yerel gün için `[09:00, 18:00)` ile kesişim; hafta sonu ve tatil hariç.
- *Tuzak (geliştirme sırasında yaşandı):* İlk sürüm `generate_series(date, date, interval)` kullanıyordu. Bu `timestamptz` döndürür ve gün başlangıcı oturumun saat diliminde (UTC) oluşur. Sonuç olarak 22 ticket'ın ilk yanıt süresi yanlış çıktı (T04 kaldı). Düzeltme: argümanları `::timestamp`'e çevirmek.

## Performans (aşama 5)

Veri: 04_perf_veri.sql ile 200 030 ticket ve 966 761 olay, 52 kiracı. PGlite, `SET jit = off`, üçer koşum. Süreler PGlite'a özgüdür: oranları karşılaştır.

| Sorgu | Index'lerle | Not |
|---|---|---|
| Q2 Ajan kuyruğu: kiracı 10'un açık ticket'ları, en eski 50 | 4 / 3 / 2 ms | `ix_ticket_kiraci_olusturma` sırayla okur. 147 ticket'ın durumu hesaplanınca 50 açık bulunur ve durur (`Limit`). Hedef < 50 ms ✅ |
| Q3 KVKK dökümü (363 ticket'lı müşteri) | 10 / 10 / 12 ms | Index'siz (`ix_olay_ticket` silinince): 100 ms (tek koşum), plan 3 bölümde Seq Scan |
| Q1 SLA özeti, kiracı 10 (4000 ticket) | 757 / 710 / 705 ms | Darboğaz `hd.mesai_dk`: ticket başına 4 çağrı, her biri gün listesi üretir. İndex yardım etmez. Çözüm ADR-002'deki özet tablo ya da günlük önceden hesaplanmış "mesai takvimi" tablosu (kümülatif dakika ile O(1) fark). |

Ajan kuyruğu planı (kısaltılmış):
```
Limit (actual rows=50 loops=1)
  ->  Nested Loop Left Join (actual rows=50 loops=1)
        Rows Removed by Filter: 97
        ->  Index Scan using ix_ticket_kiraci_olusturma on ticket t (actual rows=147 loops=1)
        ->  Limit (actual rows=1 loops=147)
              ->  Merge Append  -- üç bölümde Index Scan Backward on (ticket_id, tur, zaman)
```

## Operasyon (aşama 7) — runbook özeti

| Adım | Komut / yöntem | Bu ortamda |
|---|---|---|
| Mantıksal yedek | `pg_dump -Fc -d hd_capstone -f hd.dump` | M19 §5 A tatbikatı ile aynı yöntem |
| Geri yükleme tatbikatı | `createdb hd_geri && pg_restore -d hd_geri hd.dump` + kabul testleri + satır sayısı ve parmak izi karşılaştırması | Yöntem M19'da PGlite ile doğrulandı. Bu projenin dump süresi ölçülmedi |
| Tablo kurtarma | `pg_restore -t ticket_arsiv -d hd_capstone hd.dump` → bağımlı görünümleri ve yetkileri yeniden uygula (`02_api.sql`, `03_guvenlik.sql`) | M19 Örnek 4: tablo düzeyi geri yükleme görünümü getirmez |
| RPO 15 dk | WAL arşivi (`archive_mode = on`, `archive_timeout = 300`) + haftalık `pg_basebackup` | **Ölçülmedi** (PGlite'ta WAL arşivi yok). Tasarım M19 §5 B |
| RTO 1 saat | PITR süresi = temel yedek kopyası + WAL oynatma. Tatbikatla ölçülmeli | **Ölçülmedi** |
| İzleme | M19 §5 C sorguları: `pg_stat_statements` (Q1 en üstte beklenir), kilit bekleme ağacı, `DEFAULT` bölüm boyutu | — |

## Bilinen sınırlar

- İki oturumlu eşzamanlılık betiği (aşama 6) bu klasörde yok. PGlite tek oturumludur. Desen için [M14](../../modules/M14_kilitler_deadlock.md) ve [M13a](../../modules/M13a_transaction_acid_izolasyon.md) adım adım betiklerine bak; atama için `SELECT … FOR UPDATE` ya da koşullu `UPDATE … WHERE atanan IS NULL RETURNING`.
- `ticket_olay → ticket` FK'sı yok (ADR-003).
- Q1 SLA özeti büyük kiracıda yavaş (ADR-002 sonucu).

[⬅️ CAPSTONE](../README.md)
