---
title: "Sorgu Yazma — SELECT'ten CTE'ye"
type: moc
tags:
  - moc
  - harita
---

# 🗺️ Sorgu Yazma — SELECT'ten CTE'ye

Veri sorgulamak için gereken tüm araçlar: filtreden JOIN'e, aggregate'ten window'a.

---

## Modüller

### 🟢 [M00 — SQL'e İlk Adım](../modules/M00_ilk_adim.md)
> SQL sıfırdan: SELECT/FROM/WHERE iskeleti, üç motorun istemcisi ve temel operatörler.

### 🟢 [M00b — Veri Tipleri, DDL ve DML Temelleri](../modules/M00b_veri_tipleri_ddl_dml.md)
> Doğru tip seçimi (numeric vs float, timestamptz), CREATE/ALTER TABLE, INSERT ... RETURNING, işlem içinde güvenli UPDATE/DELETE. SQLite STRICT ve tip yakınlığı.

### 🟢 [M01 — İlişkisel Model & Küme-Temelli Düşünme](../modules/M01_iliskisel_model.md)
> İlişkisel cebir (σπ×⋈∪∩−), küme vs bag farkı, NULL'a ilk temas, deklaratif düşünme.

### 🟢 [M02 — SELECT Temelleri](../modules/M02_select_temelleri.md)
> Üç değerli mantık (TRUE/FALSE/UNKNOWN), NULL yayılması, NOT IN tuzağı, deterministik sayfalama.

### 🟡 [M03 — Çoklu Tablo — JOIN Türleri ve Sözdizimi](../modules/M03_join_turleri.md)
> JOIN merdiveni, fan-out tehlikesi, anti-join deseni, LEFT JOIN + WHERE tuzağı.

### 🟡 [M05 — Aggregate Fonksiyonlar + GROUP BY / HAVING](../modules/M05_aggregate_group_by.md)
> Fan-out sonrası şişen SUM tuzağı, AVG NULL atlama, Batches merdiveni, paralel iki aşamalı toplama.

### 🟡 [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](../modules/M06a_subquery_exists.md)
> NOT IN NULL tuzağı: adres_id 3 NULL → 0 satır (yanlış) / NOT EXISTS → 7 satır. ~7000× performans farkı ölçüldü.

### 🟡 [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](../modules/M06b_set_lateral.md)
> UNION gizli DISTINCT tuzağı, LATERAL vs ROW_NUMBER dağılıma bağlı: az grup + index→LATERAL çok daha hızlı (M06b verisinde ~2500×), çok grup→ROW_NUMBER kazanır.

### 🟡 [M07 — CTE — Common Table Expressions](../modules/M07_cte.md)
> CTE optimizer fence folkloru kırıldı: PG 17'de varsayılan inline. RECURSIVE ile ağaç gezme, çevrim koruması.

### 🟠 [M12 — Window Functions](../modules/M12_window_functions.md)
> Tez: window bir AGREGA DEĞİL SÜTUN ÜRETİCİSİ. Varsayılan frame tuzağı, pencere paylaşımı bir performans aracı.

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)