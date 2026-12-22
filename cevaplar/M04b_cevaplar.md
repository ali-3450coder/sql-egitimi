---
title: "M04b — Cevap Anahtarı"
type: cevap
modul: "[[M04b_planner_secimi|M04b]]"
---

# M04b — Cevap Anahtarı

## Kontrol soruları

**1.** `başlangıç..toplam` maliyet: ilk satırın üretilebilmesi için gereken tahmini maliyet ve tüm satırların maliyeti (birimsiz, `seq_page_cost = 1` ölçeğinde). `Sort` girdisinin **tamamını** okumadan ilk satırı veremez → başlangıç maliyeti ≈ çocuğun toplam maliyeti + sıralama maliyeti.

**2.** `relpages × seq_page_cost + reltuples × cpu_tuple_cost = 1472 × 1.0 + 200000 × 0.01 = 3472`. `EXPLAIN SELECT * FROM test_perf.musteri` → `Seq Scan on musteri (cost=0.00..3472.00 rows=200000 ...)`. Tutar (filtre olmadığı için `cpu_operator_cost` terimi yok).

**3.** Tahmin `rows=1`, gerçek 5000: 5000× **eksik tahmin**. Planner iç tarafın 1 kez çalışacağını sandığı için Nested Loop'u seçti; gerçekte 5000 kez çalışıyor. Müdahaleler: (a) tahmini düzelt — `ANALYZE`, sütunun istatistik hedefini artır (`ALTER TABLE ... ALTER COLUMN ... SET STATISTICS 1000`), korelasyonlu koşullar için `CREATE STATISTICS (dependencies)`; (b) sorguyu yeniden yaz. Tercih (a): kök nedeni giderir ve veri değişince de doğru kalır. `enable_nestloop = off` tercih edilmez (Soru 5).

**4.** Negatif `n_distinct` satır sayısıyla orantılı bir **oran**dır: `-0.5` → farklı değer sayısı = 0.5 × satır sayısı = 1 000 000 × 0.5 = **500 000**. Tablo büyüdükçe tahmin de büyür (pozitif değer ise sabit bir sayı demektir).

**5.** Sakıncalar: (1) bayrak **oturumun tüm sorgularını** etkiler ve kök nedeni (yanlış tahmin) gizler; (2) veri dağılımı değişince zorlanan plan yanlış hâle gelir; (3) `enable_*` alternatifi olmayan düğümlerin maliyetini 1e10'a şişirir → JIT eşiği aşılır, ölçüme derleme süresi eklenir ([M04a](../modules/M04a_join_mekanigi.md) §7). Doğru müdahale:
```sql
RESET enable_seqscan;
CREATE STATISTICS test_m04b.st_ilce_il (dependencies) ON ilce, il FROM test_m04b.adres;
ANALYZE test_m04b.adres;
EXPLAIN ANALYZE SELECT count(*) FROM test_m04b.adres WHERE ilce = 42 AND il = 4;   -- tahmin ≈ gerçek (5000)
```

## Laboratuvar çözüm notları

- **SV1:** `1472 + 200000 × 0.01 = 3472` (Soru 2).
- **SV2:** (a) `LIMIT 1` → index yoksa `Limit → Sort (top-N heapsort)`; başlangıç maliyeti düşük plan kazanır. (b) `LIMIT 100000` → tam sıralama; başlangıç maliyeti, okunacak satır oranı büyüdükçe önemsizleşir. (c) `random_page_cost = 1.1` index/bitmap taramayı ucuzlatır; plan değişmediyse seçicilik (50 000 müşteri × 5 = %25 satır) hâlâ tarama lehinedir.
- **SV3:** (1) `WHERE musteri_id = 42` → tahmin 5, gerçek 5. (2) iki korelasyonlu koşul (`ilce`/`il`) ya da ifade (`WHERE tutar * 2 > 1000`) — sapma = gerçek / tahmin. (3)–(4) Örnek 6 ve 8'in kurulumu; `ndistinct` istatistiği `GROUP BY ilce, il`'in grup sayısı tahminini düzeltir (bağımsızlık varsayımı çarpımı fazla tahmin eder). (5) `musteri` tarafında geçiş noktası farklıdır çünkü satır genişliği, sayfa sayısı ve join'in hangi tarafta index kullandığı farklıdır.
- **SV4:** sapma ≈ 5000 / tahmin (bağımsızlık varsayımı `sel(ilce) × sel(il)` çarpar; `ilce` `il`'i belirler). Sorun algoritmada değil **tahminde**. `CREATE STATISTICS (dependencies)` + `ANALYZE` sonrası tahmin ~5000'e oturur. Veri 10× büyüdüğünde istatistik tabanlı çözüm `ANALYZE` ile kendini günceller; bayrak ise hiçbir veriyle ilgilenmez. `CREATE STATISTICS` bedeli `ANALYZE` süresine küçük bir ektir; korelasyonu olmayan sütun çiftlerinde ödeme.

[⬅️ Modül](../modules/M04b_planner_secimi.md) · [Cevap dizini](README.md)
