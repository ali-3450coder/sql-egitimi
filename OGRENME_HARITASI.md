---
title: "Öğrenme Haritası — SQL Müfredatı"
type: roadmap
tags:
  - harita
  - müfredat
  - akış
---

# 🗺️ SQL Öğrenme Yolu — Organize Akış Şeması

> **Okuma Rehberi:** Yukarıdan aşağıya izle. Her ok bir ön koşul bağımlılığını gösterir.  
> Düğümler zorluk seviyesine göre renklendirilmiştir.

---

```mermaid
flowchart TD
    classDef faz0  fill:#14532d,stroke:#4ade80,color:#fff
    classDef faz1  fill:#1e3a5f,stroke:#60a5fa,color:#fff
    classDef faz2a fill:#78350f,stroke:#fbbf24,color:#fff
    classDef faz2b fill:#3730a3,stroke:#818cf8,color:#fff
    classDef faz3  fill:#7f1d1d,stroke:#f87171,color:#fff
    classDef proj  fill:#064e3b,stroke:#34d399,color:#fff
    classDef cmp   fill:#4c1d95,stroke:#c4b5fd,color:#fff

    %% ── FAZ 0 ─────────────────────────────────────────
    M00("🟢 M00\nSQL'e İlk Adım"):::faz0
    M00b("🟢 M00b\nTipler/DDL/DML"):::faz0

    %% ── FAZ 1 ─────────────────────────────────────────
    M01("🔵 M01\nİlişkisel Model"):::faz1
    M02("🔵 M02\nSELECT & NULL"):::faz1

    %% ── FAZ 2 — ÇEKIRDEK ──────────────────────────────
    M03("🟡 M03\nJOIN Türleri"):::faz2a

    %% Schema kolonu
    M08("🟡 M08\nNormalizasyon"):::faz2a
    M09("🟡 M09\nVeri Bütünlüğü"):::faz2a
    M08b("🟡 M08b\nER/4NF-5NF/Göç"):::faz2a
    M09b("🟡 M09b\nUPSERT/MERGE/JSON"):::faz2a
    M10a("🟠 M10a\nB-tree Index"):::faz2a
    M10b("🟠 M10b\nGIN/GiST/BRIN"):::faz2a

    %% Planner kolonu
    M04a("🟠 M04a\nJOIN Mekaniği"):::faz2a
    M04b("🟠 M04b\nCost Model"):::faz2a

    %% Query kolonu
    M05("🟡 M05\nAggregate"):::faz2a
    M06a("🟡 M06a\nSubquery/EXISTS"):::faz2a
    M06b("🟡 M06b\nUNION/LATERAL"):::faz2a
    M07("🟡 M07\nCTE & RECURSIVE"):::faz2a

    %% Hub — Faz 2 sonu
    M11("🔷 M11\nEXPLAIN ANALYZE"):::faz2b
    M12("🔷 M12\nWindow Functions"):::faz2b

    %% ── FAZ 3 — UZMANLIK ──────────────────────────────
    M13a("🔴 M13a\nTransaction/ACID"):::faz3
    M13b("🔴 M13b\nMVCC"):::faz3
    M14("🔴 M14\nKilitler/Deadlock"):::faz3

    M15a("🔴 M15a\nView/MatView"):::faz3
    M15b("🔴 M15b\nTrigger/PL/pgSQL"):::faz3
    M16a("🔴 M16a\nSQL Injection"):::faz3
    M16b("🔴 M16b\nRLS/GRANT"):::faz3
    M17("🔴 M17\nPerformans Tuning"):::faz3
    M19("🔴 M19\nOperasyon"):::faz3

    %% ── CAPSTONE ──────────────────────────────────────
    M18a("🟩 M18a\nCapstone I"):::proj
    M18b("🟩 M18b\nCapstone II"):::proj

    %% ── KARŞILAŞTIRMA ─────────────────────────────────
    C01("💜 CMP-01\nWindow PG↔MySQL"):::cmp
    C02("💜 CMP-02\nMVCC PG↔MySQL"):::cmp
    C3a("💜 CMP-03a\nPlan Dili"):::cmp
    C3b("💜 CMP-03b\nIndex 2. Yüz ⭐"):::cmp

    %% ── BAĞLANTILAR ───────────────────────────────────

    %% Ana hat
    M00 --> M00b --> M01 --> M02 --> M03

    %% M03 dallanması (3 paralel kol)
    M03 -->|Schema| M08 --> M09 --> M08b --> M09b --> M10a --> M10b --> M11
    M03 -->|Query| M05 --> M06a --> M06b --> M07
    M05 -->|Planner| M04a --> M04b --> M11

    %% M07 dallanması
    M07 --> M12
    M07 -.->|Capstone| M18a

    %% M09 Faz3'e köprü
    M09 -->|Transaction| M13a

    %% Hub bağlantıları
    M11 --> M17
    M11 --> C3a
    M12 --> M15a
    M12 --> C01

    %% Faz 3 zincirleri
    M13a --> M13b --> M14
    M13b --> C02
    M14 --> M15a --> M15b --> M16a --> M16b --> M17

    %% Capstone
    M17 --> M19 --> M18a --> M18b
    M16b --> M19

    %% CMP zinciri
    C3a --> C3b
```

---

> **Önerilen yürüyüş sırası:** M00 → M01 → M02 → M03 → **M05** → M04a → M04b → M06a → M06b → M07 → M08 → M09 → **M08b → M09b** → M10a → M10b → M11 → M12 → M13a … M17 → **M19** → M18a → M18b; M00'dan sonra **M00b**. Bağımsız bitirme projesi: [CAPSTONE/](CAPSTONE/README.md); tekrar ve sınav: [FINAL/](FINAL/00_harita.md). Planner kolu (M04a/M04b) `GROUP BY`/`count` kullandığı için [M05](modules/M05_aggregate_group_by.md)'ten sonra gelir; plan okumanın ön bilgisi M04a §5'in başındaki *Plan okuma 101* kutusundadır. M01–M03 ve M09'daki ileri araçlar (alt sorgu, `GROUP BY`, işlem) her modülün §5 başındaki **ön bilgi** kutusunda kısaca açıklanır; M03'ün SV4'ü ve mini projesi M05'ten sonra yapılır.

## 📊 Müfredat Özeti

| Faz | Modüller | Modül sayısı |
|-----|----------|--------------|
| 🟢 Faz 0 — Hazırlık | M00, M00b | 2 |
| 🔵 Faz 1 — Temel | M01, M02 | 2 |
| 🟡🟠 Faz 2 — Çekirdek | M03–M12 (M08b, M09b dahil) | 15 |
| 🔴 Faz 3 — Uzmanlık | M13a–M19, M18a/b | 11 |
| 💜 CMP — Karşılaştırma | CMP-01–03b | 4 |
| **TOPLAM** | | **34 modül** |

---

[⬆️ Ana Sayfa](SQL_ANASAYFA.md)
