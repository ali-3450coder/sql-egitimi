---
title: "G5 — Bitirme kapısı (CAPSTONE)"
type: kapi
---

# G5 — Bitirme kapısı

**Ne zaman:** Tüm modüller ([M19](../modules/M19_operasyon.md) dahil) ve G0–G4 geçildikten sonra. **Süre:** 25–40 saat.

G5 bir sınav değil, bağımsız bir projedir: **[CAPSTONE — Helpdesk SaaS v2](../CAPSTONE/README.md)**.

**Geçme ölçütü:**
- `kabul/kabul_testleri.sql` T01–T12'nin tamamı **GECTI**.
- [Rubrik](../CAPSTONE/rubrik.md)'ten **en az 70/100**.
- Hiçbir kalemde 0 yok.

**Teslim kontrol listesi:**
- [ ] Temiz bir veritabanında tek komutla kurulum + testler
- [ ] `docs/gereksinimler.md`: ≥10 fonksiyonel, ≥5 fonksiyonel olmayan gereksinim
- [ ] ER diyagramı + ADR-001..003 (reddedilen alternatiflerle)
- [ ] `queries/`: ≥8 rapor, beklenen sonuçlarla doğrulanmış
- [ ] `perf/rapor.md`: ≥1M olay, 3 sorgu, önce/sonra üçer koşum, plan kanıtı
- [ ] `security/`: iki oturumlu betik (kayıp güncelleme, havuz sızıntısı)
- [ ] `ops/runbook.md`: ölçülmüş geri yükleme tatbikatı, tablo kurtarma, RPO/RTO yolu
- [ ] README: kurulum, mimari özeti, bilinen sınırlar

[⬅️ G4](G4_uzmanlik.md) · [FINAL](00_harita.md)
