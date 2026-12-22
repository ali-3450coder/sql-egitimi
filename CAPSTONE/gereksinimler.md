---
title: "CAPSTONE — Gereksinimler ve hd_api sözleşmesi"
type: capstone
---

# Gereksinimler

Bu belge müşterinin iş kurallarını ve kabul testlerinin dayandığı **kesin tanımları** verir. Aşama 1'de bunlardan yola çıkarak kendi gereksinim listeni (≥10 fonksiyonel, ≥5 fonksiyonel olmayan, her biri test edilebilir cümle) yazacaksın.

## 1. Varlıklar (iş dilinde)

- **Kiracı:** ürünü kullanan şirket. Her veri tam olarak bir kiracıya aittir.
- **Kullanıcı:** bir kiracıya ait kişi; rolü `musteri`, `ajan` ya da `yonetici`. Personel (ajan, yönetici) bir üst kişiye (`yonetici_id`) bağlı olabilir.
- **SLA politikası:** kiracı × öncelik (`P1`, `P2`, `P3`) için ilk yanıt ve çözüm hedefi, **mesai dakikası** cinsinden.
- **Tatil:** mesai sayılmayan tarih (tüm kiracılar için ortak).
- **Ticket:** müşterinin açtığı talep; kiracı, açan kişi, konu, öncelik, oluşturma anı.
- **Olay:** ticket üzerindeki her hareket: `yanit` (mesaj), `atama`, `durum` (`cozuldu` / `yeniden_acildi`). Olaylar değiştirilmez, yalnız eklenir (KVKK anonimleştirmesi hariç).

## 2. İş kuralları

- **K1 — Kiracı izolasyonu:** Uygulama rolü yalnız oturumdaki kiracının satırlarını görür. Kiracı kimliği ayarlanmamışsa **hiçbir satır** görünmez (fail-closed).
- **K2 — Çapraz kiracı bağlantısı yasak:** Bir ticket'ı açan kişi, ticket'ın kiracısına ait olmalı; bir kullanıcının yöneticisi aynı kiracıdan olmalı.
- **K3 — Olay günlüğü değişmez:** Durum ve SLA anları olaylardan türetilir; bir olayı silerek ya da değiştirerek geçmiş yeniden yazılamaz.
- **K4 — KVKK dökümü:** Bir müşterinin kimlik bilgileri ve açtığı tüm ticket'lar (arşivdekiler dahil) tek bir JSON belgesiyle verilir.
- **K5 — KVKK silme:** Müşteriyi tanımlayan her veri (ad, e-posta, kendi yazdığı mesaj metinleri ve kişisel veri içeren her kayıt) silinir ya da geri döndürülemez biçimde anonimleştirilir. Ticket'lar ve SLA istatistikleri korunur. Silme işleminin kendisi kayıt altına alınır, ama bu kayıt da kişisel veri içermez.
- **K6 — Arşiv:** Belirli bir andan önce açılmış ve **çözülmüş** ticket'lar canlı tablodan çıkarılır. SLA raporları arşivdekileri de içerir.
- **K7 — Eskalasyon:** Bir kişinin zinciri: doğrudan yöneticisi (seviye 1), onun yöneticisi (seviye 2)... Zincir bir döngüye girerse, daha önce görülmüş kişiye ulaşıldığında durur.

## 3. Kesin tanımlar (kabul testleri bunlara göre hesaplar)

- **Saat dilimi:** `Europe/Istanbul`. Mesai: **hafta içi 09:00–18:00** (18:00 hariç), tatil günleri hariç. Ayarlar `hd_girdi.parametre` tablosunda.
- **Mesai dakikası (a, b):** `[a, b)` aralığındaki dakikalardan, yerel saatle mesaiye düşenlerin sayısı. `b ≤ a` ise 0. Veri setindeki tüm anlar tam dakikadır.
- **İlk yanıt anı:** ticket'a **personel** (rolü `musteri` olmayan) tarafından yazılmış en erken `yanit` olayının zamanı. Atama yanıt değildir; müşterinin kendi mesajı yanıt değildir.
- **Çözüm anı:** ticket'ın **en son** `durum` olayı `cozuldu` ise onun zamanı; aksi halde (hiç durum olayı yok ya da en son olay `yeniden_acildi`) ticket açıktır ve çözüm anı yoktur.
- **Durum:** çözüm anı varsa `cozuldu`, yoksa `acik`.
- **İhlal:**
  - `ilk_yanit_ihlal` = mesai_dk(oluşturma, ilk yanıt **ya da yoksa rapor anı**) > politika.ilk_yanit_dk
  - `cozum_ihlal` = mesai_dk(oluşturma, çözüm **ya da yoksa rapor anı**) > politika.cozum_dk
  - **Rapor anı:** `now()` değil, `hd_girdi.parametre.rapor_zamani` (`2026-03-12 12:00+03`). Testlerin tekrarlanabilir olması için.

## 4. Fonksiyonel olmayan gereksinimler (müşteriden)

- **RPO ≤ 15 dakika, RTO ≤ 1 saat** (brief).
- Uygulama bağlantı havuzu kullanır (PgBouncer, `transaction` kipi varsayılsın).
- Ölçek hedefi: kiracı başına yılda ~50 000 ticket, ticket başına ~5 olay, 50 kiracı → aşama 5 için **en az 1 000 000 olay**.
- Ajan kuyruğu sorgusu (kiracının açık ticket'ları, en eski önce, ilk 50) 1M olayda **50 ms altında** kalmalı.

## 5. Kontrol veri seti

`kabul/kontrol_verisi.sql` → `hd_girdi` şeması: 2 kiracı, 12 kullanıcı (bir yönetici döngüsü dahil), 6 SLA politikası, 1 tatil, 30 ticket, 95 olay. Bilerek eklenmiş tuzaklar: hafta sonu ve mesai dışı açılan ticket'lar, tatile denk gelen süreler, atama olayları, müşteri mesajları (biri imza olarak adını içerir), yeniden açılan ve tekrar çözülen ticket'lar, hiç yanıt almamış ticket'lar.

## 6. `hd_api` sözleşmesi

Kabul testleri **yalnız** bunları kullanır. İç şeman serbesttir. Sütun adları birebir aynı olmalıdır; tipler uyumlu olmalıdır (tam sayı kimlikler `int` ya da `bigint` olabilir).

| Nesne | Tür | Sözleşme |
|---|---|---|
| `hd_api.kontrol_verisini_yukle()` | fonksiyon → herhangi bir tip | `hd_girdi`'yi kendi tablolarına aktarır. **Tekrar çağrılabilir:** her çağrı önceki veriyi (arşiv ve KVKK kayıtları dahil) temizleyip yeniden yükler. |
| `hd_api.v_ticket` | görünüm | Aktif (arşivlenmemiş) ticket'lar: `ticket_id`, `kiraci_id`, `oncelik`, `durum` (`'acik'`/`'cozuldu'`) + istediğin diğer sütunlar. K1'e uyar. |
| `hd_api.v_ticket_arsiv` | görünüm | Arşivdeki ticket'lar: en az `ticket_id`, `kiraci_id`. K1'e uyar. |
| `hd_api.v_sla` | görünüm | Aktif + arşiv, ticket başına bir satır: `ticket_id`, `kiraci_id`, `oncelik`, `ilk_yanit_mesai_dk`, `cozum_mesai_dk` (yoksa `NULL`), `ilk_yanit_ihlal`, `cozum_ihlal` (boolean). K1'e uyar. |
| `hd_api.eskalasyon_zinciri(bigint)` | fonksiyon → `TABLE (seviye int, kullanici_id bigint)` | K7. Zirvedeki kişi için boş sonuç. |
| `hd_api.musteri_disa_aktar(bigint)` | fonksiyon → `jsonb` | K4. Biçim: `{"kullanici": {"eposta": ..., ...}, "ticketlar": [{"ticket_id": ..., ...}, ...]}` |
| `hd_api.musteri_sil(bigint)` | fonksiyon | K5. |
| `hd_api.arsivle(timestamptz)` | fonksiyon → tam sayı | K6: argümandan önce açılmış, çözülmüş aktif ticket'ları arşive taşır; taşınan sayısını döndürür. |
| `hd_uygulama` | rol | Uygulamanın kullandığı rol. Kiracı kimliği oturumda `app.kiraci` ayarıyla verilir (`SET LOCAL app.kiraci = '1'`). Testler `SET ROLE hd_uygulama` ile `v_ticket` ve `v_sla`'yı okur. |
| — | — | En az bir **bölümlenmiş** tablo (K6 ya da olay günlüğü için). |

**Test çalıştırma kimliği:** Kabul testleri süper kullanıcı ya da `BYPASSRLS` yetkili sahip rolüyle çalıştırılır; T10 KVKK taraması tüm tablolarını okuyabilmelidir.

[⬅️ CAPSTONE](README.md)
