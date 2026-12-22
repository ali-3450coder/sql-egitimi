---
title: "G3 — Performans kapısı (M12 sonu)"
type: kapi
---

# G3 — Performans ve analitik kapı

**Ne zaman:** [M11](../modules/M11_query_planner_explain.md) ve [M12](../modules/M12_window_functions.md) bitince. **Süre:** 90 dakika. **Önkoşul:** `seed/perf_harness.sql` yüklü (`test_perf`). **Geçme ölçütü:** 1'de kanıtlı teşhis ve ölçülmüş iyileşme; 2–3 doğru.

1. **Teşhis.** Bu sorgu yavaş:
   ```sql
   SELECT id, musteri_id, tutar FROM test_perf.siparis
   WHERE tarih >= '2025-06-01' AND tarih < '2025-06-08'
   ORDER BY tutar DESC LIMIT 20;
   ```
   (a) `EXPLAIN (ANALYZE, BUFFERS)` çıktısında darboğazı göster. (b) **Bir** index öner ve gerekçesini seçicilikle açıkla. (c) Önce/sonra üçer koşum ölç; bantlar ayrık mı? (d) Index'in yazma maliyetini ölç (örn. 10 000 satırlık `INSERT`). (e) Ölçümden sonra index'i kaldır (`test_perf` paylaşılıyor).
2. **Window.** Her kategoride en pahalı ürün(ler)i getir; eşit fiyatlı iki ürün varsa ikisi de gelsin (`egitim.urunler`).
3. **Window çerçevesi.** Kullanıcı 4'ün siparişlerinin `id` sırasıyla kümülatif toplamını getir. Sonra `ORDER BY` içinde eşit değerler olsaydı varsayılan çerçevenin (`RANGE`) neyi değiştireceğini açıkla.

---

<details><summary>Beklenen sonuçlar</summary>

1. Plan: tablonun tamamı ya da büyük kısmı taranıp bir hafta süzülüyor (`Rows Removed by Filter` büyük), ardından `Sort` (top-N heapsort).
   - **Önerilen index:** `tarih`. Bir haftalık aralık ~%1 satır seçer; seçici, Bitmap/Index Scan beklenir. Ardından 9 590 satır sıralanır (`Bitmap Index Scan` → `Bitmap Heap Scan` → `Sort` → `Limit`, PG 17.5'te gözlendi).
   - **Alternatif:** `(tarih, tutar DESC)`. Aralık eşitlik olmadığı için `ORDER BY` index'ten tam olarak karşılanamaz. Neden işe yaramadığını ölçerek göstermek tam puandır.
   - Kanıt formatı: [M17](../modules/M17_performans_tuning.md) Örnek 2–3 ve 8.
2. `dense_rank() OVER (PARTITION BY kategori_id ORDER BY fiyat DESC) = 1` → 7 satır:

   | Kategori | Ürün |
   |---|---|
   | 2 | Mekanik Klavye Cherry |
   | 4 | MacBook Pro 14 inc |
   | 5 | PC Gaming Tower |
   | 6 | iPhone 15 Pro |
   | 7 | Samsung Galaxy S24 |
   | 9 | Kadin Kislik Mont |
   | 10 | Erkek Spor Ayakkabi |

   `row_number` eşitlikte birini keyfi seçer.
3. 45 000 → 120 000 → 125 300. `ORDER BY` değeri eşit satırlar `RANGE` çerçevesinde aynı "eş grup"tur: hepsi aynı kümülatif değeri alır. Satır satır istiyorsan `ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW` ve benzersiz sıralama ([M12](../modules/M12_window_functions.md)).

Geçemediysen: [M10a](../modules/M10a_btree_secim_stratejisi.md), [M11](../modules/M11_query_planner_explain.md), [M12](../modules/M12_window_functions.md).
</details>

[⬅️ G2](G2_cekirdek.md) · [FINAL](00_harita.md) · Sonraki: [G4](G4_uzmanlik.md)
