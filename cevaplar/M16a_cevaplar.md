---
title: "M16a — Cevap Anahtarı"
type: cevap
modul: "[[M16a_sql_injection|M16a]]"
---

# M16a — Cevap Anahtarı

## Kontrol soruları

**1.** Ayrıştırıcı (parser) yalnız **sorgu metnini** okur: `SELECT ... WHERE ad = $1`. `$1`'in değeri ayrı bir kanaldan (bind mesajı / `EXECUTE ... USING`) gelir ve ayrıştırma bittikten **sonra** bir sabit olarak bağlanır. `' OR '1'='1` hiçbir zaman SQL olarak okunmaz; `ad` sütunuyla karşılaştırılan 11 karakterlik bir metindir. Örnek 2'nin `EXPLAIN`'i bunu gösterir: koşul `Filter: (ad = $1)` / `(ad = '''' OR ''1''=''1''')` biçiminde tek bir karşılaştırmadır, `OR` düğümü yoktur.

**2.** `%L` değeri doğru tırnaklar, ama `%s` `p_sutun`'u **ham** metin olarak yapıştırır → `ORDER BY` sonrasına `ad; DROP TABLE t` ya da `(SELECT ...)` enjekte edilebilir. Düzeltme: tanımlayıcı için `%I` **ve** izin listesi:
```sql
IF p_sutun NOT IN ('ad', 'fiyat', 'tarih') THEN RAISE EXCEPTION 'gecersiz siralama'; END IF;
EXECUTE format('SELECT * FROM t WHERE ad = $1 ORDER BY %I', p_sutun) USING p_ad;
```
(Değer için `%L` yerine `USING $1` daha da iyidir.)

**3.** Kötü niyetli girdi önce **güvenli** biçimde (parametreli `INSERT`) veritabanına yazılır; açık, o veri **daha sonra başka bir kod yolunda** (rapor, toplu iş, admin paneli) birleştirmeyle bir sorguya konduğunda ortaya çıkar. İnceleme, iki parçayı ayrı ayrı görür ve her biri yerel olarak "doğru" görünür; veritabanından okunan değer "güvenilir" sanılır (Örnek 8). Kural: kaynağı ne olursa olsun **her** değer parametreyle bağlanır.

**4.** Tırnak gerekmeyen bağlamda saldırgan da tırnak kullanmaz: `id = ' || girdi` ile `girdi = '1 OR 1=1'` ya da `1 UNION SELECT ...` doğrudan SQL olur (Örnek 16). "Sayısal" bir girdinin gerçekten sayı olduğu ancak **tipine çevrilerek** (`int` parametre) garanti edilir.

**5.** `IN ($1)` tek bir değer bekler; `'1,2,3'` metni tek değer olarak karşılaştırılır (tip uyuşmazlığı ya da hiç eşleşme yok). Doğru yol: listeyi **dizi** olarak tek parametreyle bağlamak — `WHERE id = ANY($1::int[])` (§10 Desen 2); ya da istemcide eleman sayısı kadar yer tutucu (`$1, $2, $3`) üretmek. Değerleri metne birleştirmek asla.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m16a.sql` (tüm anahtarlar `DUMMY` — gerçek gizli bilgi yok).
- Her saldırıyı **önce** zararsız tezgâhta yeniden üret (tautology, UNION, boolean/zaman tabanlı kör injection, second-order), **sonra** aynı sorguyu parametreli yazıp aynı girdinin etkisiz kaldığını çıktıyla göster.
- Savunma raporunda üç katman: parametreli sorgu (yapısal), en az yetki + [RLS](../modules/M16b_yetkilendirme_rls.md) (hasar yarıçapı), hata mesajı bastırma + hız sınırlama (yan kanal).

[⬅️ Modül](../modules/M16a_sql_injection.md) · [Cevap dizini](README.md)
