---
title: "M15a — Cevap Anahtarı"
type: cevap
modul: "[[M15a_view_materialized_view|M15a]]"
---

# M15a — Cevap Anahtarı

## Kontrol soruları

**S1.** `EXPLAIN` → `Subquery Scan on v` + `Filter: (musteri_id = 42)` + `Rows Removed by Filter: 999995`, altında 1M satırın tamamı için `WindowAgg` + `Sort`. `row_number() OVER (ORDER BY tutar DESC)` her satırın **tüm tablodaki** sırasını verir; `musteri_id = 42` filtresi pencere hesabından önce uygulanırsa numaralar değişir — planner bu yüzden filtreyi view'in içine itemez. View'i değiştirmeden **çözülemez**: `PARTITION BY musteri_id` eklemek filtreyi itilebilir yapar ama view'in anlamını (global sıra → müşteri içi sıra) değiştirir. Bu doğru cevaptır.

**S2.** View `WHERE durum = 'beklemede'` ile tanımlı ama `durum = 'odendi'` satırı ekleniyor: basit view güncellenebilir olduğu için `INSERT` alttaki tabloya gider, ama satır view'in koşulunu sağlamadığı için view'den **görünmez**. Düzeltme: `CREATE OR REPLACE VIEW v_bekleyen AS ... WITH CHECK OPTION;` → böyle bir `INSERT` `new row violates check option for view` hatası verir.

**S3.** `REFRESH MATERIALIZED VIEW CONCURRENTLY mv;` → `cannot refresh materialized view "..." concurrently` + `HINT: Create a unique index with no WHERE clause on one or more columns of the materialized view.` Düzeltme: `CREATE UNIQUE INDEX ON mv (anahtar);` (matview bir kez doldurulmuş olmalı). Neden: `CONCURRENTLY` yeni sonucu geçici bir tabloda hesaplar ve eski içerikle **satır satır fark** alıp yalnız değişenleri `INSERT/UPDATE/DELETE` eder — satırları eşleştirmek için benzersiz anahtar gerekir. Örnek 15'in sayaçlarında yalnız değişen satır sayısı kadar yazma görülür; bedeli düz `REFRESH`'ten daha uzun süredir.

**S4.** Düz `REFRESH` matview üzerinde **`ACCESS EXCLUSIVE`** alır → diğer oturumdaki `SELECT` (`ACCESS SHARE`) yenileme bitene kadar bekler. `CONCURRENTLY` **`EXCLUSIVE`** alır → `ACCESS SHARE` ile uyumludur, `SELECT` beklemeden eski içeriği okur (ama iki eşzamanlı `CONCURRENTLY` yenileme birbirini bekler). Matriste: `ACCESS EXCLUSIVE × ACCESS SHARE` = çatışma; `EXCLUSIVE × ACCESS SHARE` = uyumlu.

**S5.** Yeni oluşturulan/yenilenen matview'in istatistiği yoktur (autovacuum henüz `ANALYZE` etmedi) → planner varsayılan tahminlerle yanlış satır sayısı ve yanlış join algoritması seçti. Yenileme betiğine: `REFRESH MATERIALIZED VIEW ...; ANALYZE mv;`.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m15a.sql`.
- **SV3:** satıcı 1'in view'i: `CREATE VIEW v_satici1 WITH (security_barrier) AS SELECT id, ad, fiyat, aktif FROM urun WHERE satici_id = 1 WITH CHECK OPTION;` Garantiler: başka satıcının satırını göremez/değiştiremez (`WHERE` + `CHECK OPTION`), `satici_id`'yi değiştiremez (sütun view'de yok ya da `CHECK OPTION` engeller), sızıntılı fonksiyonla satır sızdıramaz (`security_barrier`, §8.3). Yetki: tabloya değil yalnız view'e `GRANT`.
- **SV4:** widget için matview + `UNIQUE` index + `REFRESH ... CONCURRENTLY` (zamanlanmış) + `ANALYZE`; tazelik gereksinimini (ör. 5 dk) ve yenileme süresini birlikte raporla. Canlı sorgu ile matview okumasını üçer koşumla karşılaştır.

[⬅️ Modül](../modules/M15a_view_materialized_view.md) · [Cevap dizini](README.md)
