---
title: "G1 — Temel kapı (M03 sonu)"
type: kapi
---

# G1 — Temel kapı

**Ne zaman:** [M03](../modules/M03_join_turleri.md) bitince. **Süre:** 40 dakika. **Geçme ölçütü:** 5/5 doğru sonuç ve her birinde "neden" cümlesi.

1. Hiç sipariş vermemiş kullanıcıları (`id`, `isim`, `soyisim`) **iki farklı yolla** listele (anti-join). İki sonucun aynı olduğunu `EXCEPT` ile göster.
2. Hiçbir siparişte kullanılmamış adresleri say: önce `NOT IN` ile, sonra `NOT EXISTS` ile. Sonuçlar farklıysa hangisi doğru ve neden?
3. Bu sorgu neyi hesaplamaya çalışıyor, sonucu neden yanlış, düzelt:
   ```sql
   SELECT sum(s.toplam_tutar) FROM siparisler s JOIN siparis_kalemleri k ON k.siparis_id = s.id;
   ```
4. Her ürünü, varsa **onaylı** yorumlarının sayısıyla listele (yorumu olmayan ürün 0). Onay filtresini nereye yazdığın sonucu nasıl değiştirir?
5. Ödemesi `iade` olan siparişlerin kullanıcı adını ve sipariş tutarını getir. Kaç tablo, hangi JOIN türü, neden?

---

<details><summary>Beklenen sonuçlar</summary>

1. 4 kullanıcı: 1 Sistem Yonetici, 2 Ali Yilmaz, 3 Ayse Kaya, 10 Pasif Kullanici (`LEFT JOIN ... WHERE s.id IS NULL` ve `NOT EXISTS`).
2. `NOT IN` → **0**, `NOT EXISTS` → **1**. `siparisler.adres_id`'de NULL var. `x NOT IN (…, NULL)` hiçbir zaman doğru olamaz. Doğrusu `NOT EXISTS`.
3. Fan-out: 8 ve 10 numaralı siparişlerin ikişer kalemi var; tutarları iki kez sayılır. Yanlış 356 600, doğru 313 300 (`SELECT sum(toplam_tutar) FROM siparisler`).
4. `LEFT JOIN yorumlar y ON y.urun_id = u.id AND y.onaylandi` + `count(y.id)`. Filtre `WHERE`'de olursa yorumsuz ürünler düşer (LEFT JOIN fiilen INNER olur).
5. Üç tablo: `odemeler → siparisler → kullanicilar`. INNER JOIN, çünkü üç tarafın da var olması gerekiyor. Sonuç: sipariş 6, Emre, 1500.00.

Geçemediysen: [M02](../modules/M02_select_temelleri.md) §3 (NULL), [M03](../modules/M03_join_turleri.md) JOIN merdiveni ve fan-out, [M06a](../modules/M06a_subquery_exists.md).
</details>

[⬅️ G0](G0_hazirlik.md) · [FINAL](00_harita.md) · Sonraki: [G2](G2_cekirdek.md)
