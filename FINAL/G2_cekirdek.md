---
title: "G2 — Çekirdek kapı (M07 + M09 sonu)"
type: kapi
---

# G2 — Çekirdek kapı

**Ne zaman:** [M07](../modules/M07_cte.md) ve [M09](../modules/M09_veri_butunlugu.md) bitince. **Süre:** 60 dakika. **Geçme ölçütü:** 1–3'te doğru sonuç; 4'te tüm ihlal testleri beklenen hatayı veriyor.

1. **İş sorusu:** "İptal dışı en az 2 siparişi olan müşteriler kimler, toplam ne harcadılar?" `kullanici_id`, sipariş sayısı, toplam; toplam azalan.
2. **Hiyerarşi:** Her kök kategori için iptal dışı ciro. **Satışı olmayan kök 0 ile görünmeli.** Recursive CTE kullan.
3. **Alt sorgu mu, CTE mi, JOIN mi?** Ortalama sipariş tutarının üstündeki siparişleri getir. İki yazım yap (skaler alt sorgu ve CTE), planlarını karşılaştır. Fark var mı, neden?
4. **Kısıtlı şema** (`g2` şeması): `uye(id, eposta)` ve `odunc(id, uye_id, kitap_kodu, alis date, iade date)`. Kurallar:
   - E-posta büyük/küçük harf duyarsız benzersiz.
   - Ödünç bir üyeye ait olmalı; üye silinirse ödünç kaydı silinmesin, işlem reddedilsin.
   - İade tarihi alıştan önce olamaz (iade boş olabilir).
   - Aynı kitap aynı anda iki kişide olamaz: iadesi boş olan tek kayıt.

   Her kural için ihlal eden bir `INSERT`/`DELETE` yaz ve aldığın hatayı not et.

---

<details><summary>Beklenen sonuçlar</summary>

1. (4, 3, 125 300.00) · (5, 2, 80 000.00) · (6, 2, 73 000.00). `WHERE durum <> 'iptal' GROUP BY kullanici_id HAVING count(*) >= 2`.
2. Elektronik 311 800.00 · Giyim 0. Çözüm: [karma problem K11](02_karma_cozumler.md).
3. İkisi de ortalamayı **bir kez** hesaplar, ama plan biçimleri farklıdır. Skaler alt sorgu `InitPlan` olur: `Filter: (toplam_tutar > (InitPlan 1).col1)`. CTE satır içine alınır (PG 12+), tek satırlık `Aggregate` ile `Nested Loop` + `Join Filter` olarak birleşir. Bu boyutta süre farkı ölçülemez. Ders: "CTE her zaman ayrı hesaplanır" varsayma, planı oku ([M07](../modules/M07_cte.md)). `MATERIALIZED` yazarsan `CTE Scan` görürsün.
4. Kısıtlar:
   - `CREATE UNIQUE INDEX ON g2.uye (lower(eposta));`
   - `REFERENCES g2.uye (id) ON DELETE RESTRICT` (ya da varsayılan `NO ACTION`)
   - `CHECK (iade IS NULL OR iade >= alis)`
   - `CREATE UNIQUE INDEX ON g2.odunc (kitap_kodu) WHERE iade IS NULL;` (kısmi benzersiz index)

   Hatalar: `duplicate key value violates unique constraint`, `update or delete on table "uye" violates foreign key constraint`, `violates check constraint`. Dördüncü kural için uygulama tarafı kontrol yeterli değildir (TOCTOU, [M09](../modules/M09_veri_butunlugu.md)).

Geçemediysen: [M05](../modules/M05_aggregate_group_by.md), [M06a](../modules/M06a_subquery_exists.md), [M07](../modules/M07_cte.md), [M09](../modules/M09_veri_butunlugu.md) §5.
</details>

[⬅️ G1](G1_temel.md) · [FINAL](00_harita.md) · Sonraki: [G3](G3_performans.md)
