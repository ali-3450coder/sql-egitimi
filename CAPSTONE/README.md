---
title: "CAPSTONE — Helpdesk SaaS v2"
type: capstone
tags:
  - capstone
  - proje
---

# 🏁 CAPSTONE — Helpdesk SaaS v2

[M18a](../modules/M18a_capstone_tasarim.md) ve [M18b](../modules/M18b_capstone_analitik_tuning.md) bir **çözümlü vaka çalışmasıdır**: yazar bir helpdesk sistemini tasarlar, ölçer ve anlatır. Bu klasör ise **senin** projendir. Aynı alanda (çok kiracılı helpdesk) yeni gereksinimleri kendi tasarımınla karşılarsın. Adım adım tarif yok; bir müşteri brief'i, gereksinimler, kabul testleri ve puanlama ölçütü var.

## Müşteri brief'i

> **Kimden:** Operasyon Direktörü, "Helpdesk SaaS" şirketi
> **Konu:** v2 veritabanı
>
> İki yıldır çok kiracılı bir destek masası ürünü işletiyoruz. Müşterilerimiz (kiracılar) bizden üç şey istiyor ve bir düzenleyici yükümlülüğümüz var:
>
> 1. **SLA raporu.** Her kiracının öncelik başına "ilk yanıt" ve "çözüm" hedefleri var, ama hedefler **mesai saatiyle** ölçülüyor: hafta sonu, tatil ve mesai dışı saymaz. Bugünkü rapor takvim saatiyle hesaplıyor ve kiracılar haklı olarak itiraz ediyor.
> 2. **Eskalasyon.** SLA ihlalinde ticket'ın ajanın yönetim zincirinde yukarı çıkması gerekiyor. Organizasyon şemaları kiracının elinde; geçen ay bir kiracı iki yöneticiyi birbirinin yöneticisi yaptı ve eski sistem sonsuz döngüye girdi.
> 3. **Arşiv.** Ticket tablosu büyüyor; çözülmüş eski ticket'lar canlı sorguları yavaşlatıyor ama raporlarda görünmeye devam etmeli.
> 4. **KVKK.** Bir müşteri verisinin dökümünü isteyebilir ve silinmesini talep edebilir. Silme, SLA istatistiklerimizi bozmamalı. Geçen denetimde müşterinin adının mesaj metinlerinde ve bir log tablosunda kaldığı bulundu.
>
> Kiracılar birbirinin verisini **hiçbir koşulda** görmemeli. Uygulamamız bağlantı havuzu kullanıyor. Bir felaket senaryosunda en fazla 15 dakikalık veri kaybını ve 1 saatlik kesintiyi kabul edebiliriz.

## Dosyalar

| Dosya | Ne için |
|---|---|
| [gereksinimler.md](gereksinimler.md) | İş kuralları, kesin tanımlar (mesai dakikası, ilk yanıt, ihlal), **`hd_api` sözleşmesi** |
| [asamalar.md](asamalar.md) | 8 aşama, teslimler, kabul kriterleri, kademeli ipuçları |
| [rubrik.md](rubrik.md) | 100 puanlık değerlendirme ölçütü (0–3 düzeyleri) |
| [kabul/kontrol_verisi.sql](kabul/kontrol_verisi.sql) | Kontrol veri seti (`hd_girdi` şeması); senin şeman değil, girdi |
| [kabul/kabul_testleri.sql](kabul/kabul_testleri.sql) | 12 otomatik kabul testi (T01–T12) |
| [cozum/](cozum/README.md) | **Referans çözüm.** Kendi çözümünü bitirmeden açma |

## Nasıl başlanır

```bash
createdb hd_capstone
psql -d hd_capstone -f CAPSTONE/kabul/kontrol_verisi.sql
# ... kendi şemanı, hd_api sözleşmesini ve güvenlik ayarlarını kur ...
psql -d hd_capstone -f CAPSTONE/kabul/kabul_testleri.sql
```

Testler senin şemanın iç yapısına bakmaz; yalnız `hd_api` şemasındaki görünüm ve fonksiyonları çağırır, beklenen sonuçları `hd_girdi`'den kendileri hesaplar. Bu yüzden **birden fazla doğru tasarım** vardır: tetikleyiciyle güncellenen özet sütunlar, olay günlüğünden türetme, materialized view, farklı arşiv yaklaşımları... Testleri geçen her çözüm geçerlidir; puanı tasarımın gerekçesi, kanıtı ve operasyonel olgunluğu belirler ([rubrik](rubrik.md)).

## Kurallar

- Çalışmanı kendi deposunda tut: `README.md`, `schema/`, `migrations/`, `queries/`, `perf/`, `security/`, `ops/`, `tests/`, `adr/`. Tek komutla kurulmalı (ör. `make kur` ya da `./kur.sh`).
- Tüm sayısal iddialar ölçümle: üç koşum, ayrık bantlar ([Çalışma Kuralları](../CALISMA_KURALLARI.md)).
- Kod ve sorgular senin olmalı. Bir kaynaktan yararlandıysan ADR'de belirt.
- Önkoşul modüller: M00b–M17 ve M19. Özellikle [M08b](../modules/M08b_er_tasarim_migration.md) (göç), [M09b](../modules/M09b_upsert_merge_json.md) (UPSERT/JSON), [M12](../modules/M12_window_functions.md), [M07](../modules/M07_cte.md) (RECURSIVE), [M16b](../modules/M16b_yetkilendirme_rls.md) (RLS, havuz), [M17](../modules/M17_performans_tuning.md) (teşhis, bölümleme), [M19](../modules/M19_operasyon.md) (yedek, tatbikat).

[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
