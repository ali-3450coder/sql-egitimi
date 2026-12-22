---
title: "FINAL — Tekrar haritası ve aşama kapıları"
type: final
tags:
  - final
  - tekrar
---

# 🎯 FINAL — Tekrar haritası

Bu klasör müfredatı **birleştirir**. Yeni konu öğretmez: konular arası bağlantıyı kurar, yanılgıları tek listede toplar ve hangi aracı ne zaman seçeceğini sınar.

| Dosya | Ne zaman |
|---|---|
| [Aşama kapıları G0–G5](#aşama-kapıları) | Her fazın sonunda: geçmeden ilerleme |
| [01 — Yaygın yanılgılar](01_yanlis_bilinenler.md) | Bir fazı bitirince ve sınavdan önce: 30 iddia, her biri kanıt modülüyle |
| [02 — Karma problemler](02_karma_problemler.md) · [çözümler](02_karma_cozumler.md) | Tüm müfredattan sonra: hangi araç? |
| [03 — Mülakat problemleri](03_mulakat.md) | İş görüşmesine hazırlık: sorgu, tasarım, teşhis |
| [04 — Olay senaryoları](04_olay_senaryolari.md) | Üretim olayına müdahale tatbikatı: belirti → teşhis → onarım → önlem |
| [REFERANS](../REFERANS/README.md) | Başvuru: sözdizimi ve motor farkları |

## Aşama kapıları

Kapı, bir sonraki faza geçmeden **yardımsız** (modüle ve cevap anahtarına bakmadan) çözmen gereken kısa bir sınavdır. Geçemezsen kapının "geri dön" sütunundaki bölümleri tekrar et.

| Kapı | Nerede | Ölçtüğü | Dosya |
|---|---|---|---|
| G0 | M00b sonu | Tablo kur, veri ekle/güncelle/sil, filtre sorgusu, sonucu çalıştırmadan tahmin | [G0](G0_hazirlik.md) |
| G1 | M03 sonu | NULL'lı veride doğru JOIN/anti-join, fan-out teşhisi, NOT IN tuzağı | [G1](G1_temel.md) |
| G2 | M07 + M09 sonu | İş sorusundan GROUP BY + alt sorgu + CTE; kısıtlarla şema ve ihlal testi | [G2](G2_cekirdek.md) |
| G3 | M12 sonu | Yavaş sorguyu EXPLAIN ile teşhis, index önerisi, önce/sonra ölçüm; window function | [G3](G3_performans.md) |
| G4 | M16b sonu | İki oturumlu anomali, RLS'li çok kiracılı şema, injection düzeltme | [G4](G4_uzmanlik.md) |
| G5 | Müfredat sonu | Rubrikli bağımsız proje | [G5 → CAPSTONE](G5_capstone.md) |

## Dokuz tema

Her temada önce kendine sor: "Bunu birine anlatabilir miyim?" Anlatamıyorsan bağlantıdaki bölüme dön.

### 1. Sorgu semantiği
Mantıksal işlem sırası (FROM → WHERE → GROUP BY → HAVING → SELECT → ORDER BY → LIMIT), üç değerli mantık, NULL'ın yayılması, bag ve küme farkı, deterministik sıralama.
→ [M01](../modules/M01_iliskisel_model.md) · [M02](../modules/M02_select_temelleri.md) · [M05](../modules/M05_aggregate_group_by.md) · [M06a](../modules/M06a_subquery_exists.md) · kart: [Üç değerli mantık](../kavramlar/Uc_Degerli_Mantik.md), [NOT IN tuzağı](../kavramlar/NOT_IN_Tuzagi.md)

### 2. Veri modelleme
Varlıklar ve ilişkiler, kardinalite, fonksiyonel bağımlılık, 1NF→BCNF, 4NF/5NF, denormalizasyonun bedeli, tip seçimi.
→ [M00b](../modules/M00b_veri_tipleri_ddl_dml.md) · [M08](../modules/M08_normalizasyon.md) · [M08b](../modules/M08b_er_tasarim_migration.md) · [M18a](../modules/M18a_capstone_tasarim.md)

### 3. Bütünlük
Kısıtlar veritabanının son savunma hattıdır: PK, FK, UNIQUE, CHECK (NULL geçer!), bileşik FK ile kiracı bütünlüğü, TOCTOU yarışı, UPSERT.
→ [M09](../modules/M09_veri_butunlugu.md) · [M09b](../modules/M09b_upsert_merge_json.md) · [M15b](../modules/M15b_trigger_plpgsql.md)

### 4. İleri SQL
JOIN merdiveni, alt sorgu ve EXISTS, set işlemleri, LATERAL, CTE ve RECURSIVE, window function ve çerçeve, MERGE, JSON.
→ [M03](../modules/M03_join_turleri.md) · [M06b](../modules/M06b_set_lateral.md) · [M07](../modules/M07_cte.md) · [M12](../modules/M12_window_functions.md) · [M09b](../modules/M09b_upsert_merge_json.md)

### 5. Performans
Planner maliyet modeli, JOIN algoritmaları, seçicilik, B-tree ve özel index'ler, EXPLAIN okuma, tahmin hataları, teşhis iş akışı, bölümleme.
→ [M04a](../modules/M04a_join_mekanigi.md) · [M04b](../modules/M04b_planner_secimi.md) · [M10a](../modules/M10a_btree_secim_stratejisi.md) · [M10b](../modules/M10b_ozel_index_tipleri.md) · [M11](../modules/M11_query_planner_explain.md) · [M17](../modules/M17_performans_tuning.md) · [CMP-03a/b](../modules/CMP03a_plan_dili_fiziksel_yerlesim.md)

### 6. Eşzamanlılık
ACID, izolasyon seviyeleri ve anomaliler, MVCC ve şişme, kilit modları, deadlock, SKIP LOCKED kuyruğu, göçte kilit seviyeleri.
→ [M13a](../modules/M13a_transaction_acid_izolasyon.md) · [M13b](../modules/M13b_mvcc_icten_disa.md) · [M14](../modules/M14_kilitler_deadlock.md) · [M08b](../modules/M08b_er_tasarim_migration.md) · [CMP-02](../modules/CMP02_izolasyon_mvcc_farklari.md)

### 7. Güvenlik
Injection (kanal karışımı), parametreli sorgu, en az ayrıcalık, RLS ve havuz sızıntısı, SECURITY DEFINER + search_path, şifreleme, pg_hba.
→ [M16a](../modules/M16a_sql_injection.md) · [M16b](../modules/M16b_yetkilendirme_rls.md) · [M15b](../modules/M15b_trigger_plpgsql.md) · [M19](../modules/M19_operasyon.md)

### 8. Operasyon
Yedek ≠ geri yükleme, RPO/RTO, PITR, replikasyon, izleme sorguları, bakım (VACUUM, REINDEX), şema göçü.
→ [M19](../modules/M19_operasyon.md) · [M08b](../modules/M08b_er_tasarim_migration.md) · [M13b](../modules/M13b_mvcc_icten_disa.md)

### 9. Gerçek senaryolar
Çok kiracılı SaaS, iş kuyruğu, raporlama, denetim izi, KVKK.
→ [M18a](../modules/M18a_capstone_tasarim.md) · [M18b](../modules/M18b_capstone_analitik_tuning.md) · [CAPSTONE](../CAPSTONE/README.md)

[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
