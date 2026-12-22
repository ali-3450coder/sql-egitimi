---
title: "SQL Vault — Ana Sayfa"
type: home
tags:
  - anasayfa
  - moc
  - sql
---

# 🗄️ SQL Vault — Sıfırdan Zirveye

> **34 modül · PostgreSQL 17 · MySQL 8.4 · SQLite 3.46+**  
> PostgreSQL ve SQLite çıktıları gerçek motorlarda alındı. **MySQL bölümleri bu sürümde yeniden çalıştırılmadı**; MySQL çıktılarını kendi kurulumunda doğrula (bkz. [README](README.md) "Doğrulama durumu"). Süreler ve bazı sayılar senin ortamında farklı çıkar.

**Başlamadan önce:** kurulum için [README](README.md), deney ve ölçüm kuralları için [Çalışma Kuralları](CALISMA_KURALLARI.md). İlk modül: [M00 — SQL'e İlk Adım](modules/M00_ilk_adim.md). Akış: [Öğrenme Haritası](OGRENME_HARITASI.md) · Cevaplar: [cevaplar/](cevaplar/README.md) · Bitirme projesi: [CAPSTONE/](CAPSTONE/README.md) · Tekrar ve sınav: [FINAL/](FINAL/00_harita.md) · Başvuru: [REFERANS/](REFERANS/README.md).

---

## 🗺️ Haritalar — Buradan Başla

> Ana sayfa **yalnızca MOC haritalarına** bağlanır.  
> Modüllere oradan ulaş — graf görünümü daha temiz ve hiyerarşik görünür.

| Harita | Kapsam |
|--------|--------|
| [📝 Sorgu Yazma](MOC/MOC_Sorgu_Yazma.md) | SELECT → JOIN → Aggregate → Window |
| [🏗️ Şema Tasarımı](MOC/MOC_Sema_Tasarim.md) | Normalizasyon, Constraint, FK |
| [⚡ Performans & Index](MOC/MOC_Performans_Index.md) | B-tree, EXPLAIN, Tuning |
| [🔧 İç Yapı](MOC/MOC_Internals.md) | MVCC, VACUUM, WAL, Kilitler |
| [🔒 Güvenlik](MOC/MOC_Guvenlik.md) | Injection, RLS, GRANT |
| [🛠️ İleri Araçlar](MOC/MOC_Ileri_Araclar.md) | View, Trigger, PL/pgSQL |
| [⚖️ Motor Farkları](MOC/MOC_Motor_Farklari.md) | PG vs MySQL vs SQLite |

---

## 📊 İstatistikler

| Metrik | Değer |
|--------|-------|
| Toplam modül | 34 |
| Kavram kartı | 33 |
| Konu haritası (MOC) | 7 |
| Motorlar | PG 17 · MySQL 8.4 · SQLite 3.46+ (çıktılar 3.52 ile alındı) |

---

## 🎨 Graf Renk Rehberi

- 🟡 **Altın** → Ana Sayfa (sen buradasın)
- 🔵 **Mavi** → MOC haritaları (7 adet)
- 🩵 **Turkuaz** → Kavram kartları (33 adet)
- 🟢 **Yeşil** → Başlangıç modüller (M00, M00b, M01, M02)
- 🟡 **Sarı** → Orta seviye (M03–M09, M08b, M09b)
- 🟠 **Turuncu** → İleri seviye (M10–M15)
- 🔴 **Kırmızı** → Uzman (M13b, M14, M16b, M17, M19, M18)
- 💜 **Mor** → Karşılaştırma (CMP-01/02/03)
