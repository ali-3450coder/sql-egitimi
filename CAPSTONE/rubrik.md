---
title: "CAPSTONE — Değerlendirme rubriği"
type: capstone
---

# Değerlendirme rubriği (100 puan)

Her kalem 0–3 düzeyle değerlendirilir; puan = ağırlık × düzey / 3 (yuvarlanır). Referans çözümle aynı olma şartı **yoktur**: kabul testlerini geçen ve kararlarını gerekçelendiren her çözüm tam puan alabilir. **Geçme eşiği: 70 puan ve tüm kabul testleri GECTI.**

| Kalem | Ağırlık | 0 — yok | 1 — başlangıç | 2 — yeterli | 3 — usta |
|---|---|---|---|---|---|
| **Doğruluk** | 25 | Kabul testlerinin yarısından azı geçer | T01–T07'nin çoğu geçer; raporlar doğrulanmamış | Tüm kabul testleri geçer; ≥8 rapor, her biri kontrol verisinde `EXCEPT` ile doğrulanmış | + sınır durumlar için kendi testlerin (boş kiracı, aynı dakikada iki olay, mesai sınırında açılan ticket, saat dilimi değişen oturum) |
| **Tasarım ve gerekçe** | 20 | ER ya da ADR yok | ER var, ADR'ler kararı söyler ama gerekçe yok | 3 ADR; her birinde bağlam, karar, reddedilen ≥1 alternatif, sonuç. Normal form gerekçesi | + kararların ölçümle desteklendiği ADR (ör. türetme vs tetikleyici: okuma/yazma maliyeti ölçüldü); kısıtlarla geçersiz durumlar temsil edilemez |
| **Performans kanıtı** | 15 | Ölçüm yok | Tek koşum süreleri ya da plan yok | 1M+ olay; 3 sorgu; önce/sonra üçer koşum, ayrık bantlar; plan kanıtı | + yazma maliyeti ölçülmüş; reddedilen bir index ya da yeniden yazım ve nedeni; hedef (< 50 ms) karşılanmış |
| **Güvenlik ve eşzamanlılık** | 15 | Kiracı izolasyonu yok | RLS var ama T08 ya da T10 kalır | T08, T10 geçer; iki oturumlu betik kayıp güncellemeyi önler | + havuz sızıntısı (`SET` vs `SET LOCAL`) gösterilmiş; uygulama rolü en az ayrıcalıklı; yönetim fonksiyonları uygulamaya kapalı |
| **Operasyon** | 10 | Runbook yok | Yedek komutları var, tatbikat yok | Ölçülmüş geri yükleme tatbikatı + parmak izi doğrulaması; tablo kurtarma | + RPO/RTO hedefine giden yol (WAL arşivi/PITR) ve izleme sorguları; ölçülemeyenler açıkça işaretli |
| **Test ve tekrar üretilebilirlik** | 10 | Elle kurulum | Kurulum betiği var ama ikinci çalıştırmada hata | Tek komut kurulum + test; idempotent; deterministik veri | + CI benzeri betik (temiz veritabanında baştan sona); negatif ve güvenlik testleri |
| **Dokümantasyon** | 5 | README yok | Kurulum adımları var | Mimari özeti, kararların bağlantıları, bilinen sınırlar | + bir yeni geliştiricinin 15 dakikada kurup testleri koşabileceği netlikte |

## Kabul testi ↔ aşama eşlemesi

| Test | Ne doğrular | Aşama |
|---|---|---|
| T01 | Sözleşme nesneleri mevcut | 3 |
| T02 | Yükleme idempotent | 3, 8 |
| T03 | Durum (yeniden açılan ticket'lar) | 3–4 |
| T04 | İlk yanıt mesai dakikası | 4 |
| T05 | Çözüm mesai dakikası (tatil, hafta sonu) | 4 |
| T06 | SLA ihlal bayrakları | 4 |
| T07 | Eskalasyon zinciri, döngü | 4 |
| T08 | Kiracı izolasyonu, fail-closed | 6 |
| T09 | KVKK dökümü | 6 |
| T10 | KVKK silme: iz yok, istatistik korunur | 6 |
| T11 | Arşivleme | 7 |
| T12 | Bölümlenmiş tablo | 5, 7 |

## Yetkinlik ↔ aşama izlenebilirliği

| Yetkinlik ([Çalışma Kuralları](../CALISMA_KURALLARI.md) başarı ölçütleri) | Aşama |
|---|---|
| 5+ tablo, CTE ve window function içeren analitik sorgu | 4 |
| BCNF normalizasyon ve gerekçe | 2 |
| `EXPLAIN` ile darboğaz → index/yeniden yazım kararı | 5 |
| İzolasyon seviyesi farkı, kayıp güncelleme | 6 |
| Deadlock tespiti ve kilit sırası | 6 |
| `SECURITY DEFINER`/`security_invoker` + RLS | 6 |
| Sıfırdan kurulum ve optimizasyon raporu | 3, 5 |
| Yedek, geri yükleme, kurtarma ([M19](../modules/M19_operasyon.md)) | 7 |
| UPSERT/MERGE, JSON ([M09b](../modules/M09b_upsert_merge_json.md)) | 3–4 (KVKK dökümü JSON) |
| Şema göçü ([M08b](../modules/M08b_er_tasarim_migration.md)) | 3 (`migrations/`) |

[⬅️ CAPSTONE](README.md)
