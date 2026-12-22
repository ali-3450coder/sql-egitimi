---
title: "M01 — Cevap Anahtarı"
type: cevap
modul: "[[M01_iliskisel_model|M01]]"
---

# M01 — Cevap Anahtarı

## Kontrol soruları

**1.** İlişkisel teoride relation bir **kümedir**; π(rol) tekrarsızdır → doğru sonuç `DISTINCT`'li 3 satırdır. SQL tabloyu **bag** (çoklu küme) kabul eder ve tekrar elemeyi varsayılan yapmaz, çünkü (a) tekrar eleme sıralama/hash gerektirir, pahalıdır; (b) `count`, `sum` gibi işlemler tekrarlara ihtiyaç duyar (aynı tutarlı iki sipariş iki ayrı satırdır).

**2.** `adres_id = NULL` her satır için UNKNOWN'dur, `WHERE` yalnız TRUE'yu geçirir → 0 satır. Doğrusu:
```sql
SELECT * FROM siparisler WHERE adres_id IS NULL;   -- 3 satır (id 5, 6, 7)
```

**3.** `Nested Loop` altında **`Materialize`** ve join koşulu (`Join Filter` / `Hash Cond`) **olmaması**: iç taraf bir kez belleğe alınıp dış taraftaki her satır için baştan sona okunuyor — bu bir **kartezyen çarpımdır** (unutulmuş `ON`/`WHERE` koşulu). `actual rows=2400000` = iki tablonun satır sayısının çarpımı.

**4.** Küme aksiyomu R ∪ R = R: `UNION` tekrarları eler, sonuç girdideki **farklı** şehirlerdir (girdi zaten tekrarsızsa birebir aynı). `UNION ALL` bag birleşimidir, eleme yapmaz → her satır iki kez gelir (kardinalite 2×).

**5.** PostgreSQL: `invalid input syntax for type integer: "merhaba"` — tip **zorlanır** (domain bütünlüğü veritabanında). SQLite (STRICT olmayan tablo): değer **kabul edilir**, `typeof()` `text` döner — tip bir *eğilimdir* (type affinity). Sorumluluk SQLite'ta uygulama katmanına kayar; SQLite'ta `STRICT` tablo ya da `CHECK (typeof(x) = 'integer')` ile kapatılır.

## Laboratuvar çözüm notları

- **SV1:** 10 satır → `DISTINCT` ile farklı durum sayısı kadar satır; azalma, tablodaki **tekrar sayısını** ölçer (`count(*) - count(DISTINCT durum)`).
- **SV2:** (a) farklı şehir sayısı, (b) adres sayısının 2 katı, (c) (a) ile aynı, (d) 0 satır. (a), (c), (d) küme teorisinden önceden bilinir; (b)'yi bozan SQL değil, `UNION ALL`'ın bag işlemi olmasıdır.
- **SV3** (doğrulanmış):
```sql
SELECT email FROM kullanicilar WHERE id IN (SELECT id FROM kullanicilar EXCEPT SELECT kullanici_id FROM siparisler);
-- admin@egitim.io, inactive@egitim.io, satici1@egitim.io, satici2@egitim.io
SELECT kullanici_id FROM yorumlar INTERSECT SELECT kullanici_id FROM siparisler;  -- 4,5,6,7,8,9
SELECT count(*), count(adres_id), count(DISTINCT adres_id) FROM siparisler;       -- 10 | 7 | 3
-- count(DISTINCT ...) NULL'ları saymaz; 3 NULL adres hiçbir sayıya girmez.
SELECT count(*) FROM kategoriler, kullanicilar;                                    -- 10 × 10 = 100
```
- **SV4:**
```sql
SELECT DISTINCT a.sehir FROM adresler a JOIN kullanicilar k ON k.id = a.kullanici_id
WHERE k.aktif ORDER BY a.sehir;      -- Ankara, Istanbul, Izmir
```
`DISTINCT` problemi ("tekrarsız şehir listesi") doğrudan ifade eder; `UNION` iki ayrı kaynağı birleştirmek içindir. Planda tekrar eleme `HashAggregate` ya da `Unique` (+ `Sort`) düğümüdür. 400 000 kullanıcıda join `Hash Join`'e, eleme büyük bir `HashAggregate`'e döner; `work_mem` aşılırsa diske taşar.

[⬅️ Modül](../modules/M01_iliskisel_model.md) · [Cevap dizini](README.md)
