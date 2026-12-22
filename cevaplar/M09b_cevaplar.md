---
title: "M09b — Cevap Anahtarı"
type: cevap
modul: "[[M09b_upsert_merge_json|M09b]]"
---

# M09b — Cevap Anahtarı

## Kontrol soruları

**S1.** İki eşzamanlı istek aynı kullanıcı için `SELECT`'te "yok" görür, ikisi de `INSERT` eder; ikincisi unique kısıta takılır. Yalnız iki istek milisaniyeler içinde çakıştığında olduğu için "ara sıra". Düzeltme (e-posta üzerinde `UNIQUE` olduğu varsayımıyla):
```sql
INSERT INTO kullanici (eposta, ad) VALUES ($1, $2)
ON CONFLICT (eposta) DO NOTHING
RETURNING id;
-- satır dönmezse mevcut kaydı oku: SELECT id FROM kullanici WHERE eposta = $1;
```
(Kimliği her durumda tek ifadede almak için `DO UPDATE SET eposta = EXCLUDED.eposta RETURNING id` kullanılabilir; bedeli her çağrıda gereksiz bir satır sürümü yazmaktır.)

**S2.** İki satır çakıştı ama `stok.adet <> EXCLUDED.adet` **yanlıştı** (gelen adet mevcutla aynıydı): `DO UPDATE ... WHERE` yanlışsa satır olduğu gibi kalır ve `RETURNING` onu döndürmez. Dönen tek satır ya yeni eklenen ya da değeri gerçekten değişen satırdır. (Yeni eklenen satırlar her zaman döner.)

**S3.** En olası neden: kaynak tablo **boş** (ya da çok eksik) yüklendi — dosya gelmedi, yükleme hatası sessizce yutuldu — ve `WHEN NOT MATCHED BY SOURCE THEN UPDATE SET adet = 0` hedefteki her satırı "kaynakta yok" saydı (Örnek 7, T5). Önlemler: (1) MERGE'den önce aynı işlemde kaynak satır sayısını beklenen eşikle karşılaştır, eşiğin altındaysa `ROLLBACK` (Desen 3); (2) `RETURNING merge_action()` sayılarını işlem içinde kontrol et (ör. `BY SOURCE` dalı hedefin %5'inden fazlasını etkiliyorsa geri al) ve sonuçları kaydet.

**S4.** GIN (`jsonb_path_ops` ya da `jsonb_ops`) içerme/varlık operatörlerini (`@>`, `?`, ...) index'ler; `(veri->>'musteri')::int = 42` bir **ifade eşitliğidir** ve GIN bu operatörü desteklemez (Örnek 16). Düzeltme 1: sorguyu index'lenebilir operatörle yaz: `WHERE veri @> '{"musteri": 42}'`. Düzeltme 2: ifade için B-tree index: `CREATE INDEX ON olay (((veri->>'musteri')::int));` (sorgudaki ifade index ifadesiyle **birebir** aynı olmalı). Üçüncü yol: alanı üretilmiş sütuna taşımak (SV4).

**S5.** Yeni gelen bir belgede `tutar` sayıya çevrilemeyen bir metin (`"1.250,00"`, `"yok"`, `""`) içeriyor; jsonb tip zorlamadığı için `INSERT` kabul edildi, hata ancak dönüşüm sırasında çıktı (Örnek 12). Bulma (PG 16+):
```sql
SELECT id, veri->'tutar' AS tutar, jsonb_typeof(veri->'tutar') AS tip
FROM odeme_doc
WHERE veri ? 'tutar'
  AND NOT (jsonb_typeof(veri->'tutar') = 'number'
           OR pg_input_is_valid(veri->>'tutar', 'numeric'));
```
Kalıcı önlem: `CHECK (jsonb_typeof(veri->'tutar') = 'number')` (Örnek 18) ya da `tutar`'ı sütuna taşımak.

**S6.** `INSERT INTO ayar (anahtar, deger) VALUES ($1, $2) ON CONFLICT (anahtar) DO UPDATE SET deger = EXCLUDED.deger;`. `REPLACE` sil + ekle yapar: (1) ifadede verilmeyen sütunlar (`guncelleyen`, `olusturma`) eski değerlerini kaybeder ve varsayılana döner; (2) silme, bu satıra `ON DELETE CASCADE` ile bağlı çocuk satırları siler ve `DELETE` trigger'larını tetikler; (3) yeni satır yeni bir kimlik alabilir (`AUTO_INCREMENT`/`IDENTITY`), referansları kırar (Örnek 9, T3).

## Laboratuvar çözüm notları

- **SV2 (a):** Genel `WHEN MATCHED THEN UPDATE` dalı önde olunca B2 bu dala girer (dallar sırayla denenir) ve **silinmez**, `adet = 0` olarak güncellenir; `sil` dalına hiç ulaşılmaz.
- **SV2 (b):** Boş kaynakla `MATCHED` ve `NOT MATCHED BY TARGET` dalları hiç çalışmaz; hedefteki **tüm** satırlar `NOT MATCHED BY SOURCE` dalına girer ve `adet = 0` olur — S3'teki kazanın kendisi.
- **SV2 (c):** `CREATE INDEX ix_olay_musteri ON olay (((veri->>'musteri')::int));` sonrası plan `Bitmap Index Scan on ix_olay_musteri` (ya da `Index Scan`) olur; `count` iki sorguda da 40.
- **SV3:**
  ```sql
  INSERT INTO odeme_bildirimi AS h (saglayici_id, durum, tutar, zaman)
  SELECT DISTINCT ON (saglayici_id) saglayici_id, durum, tutar, zaman
  FROM gelen_parti
  ORDER BY saglayici_id, zaman DESC
  ON CONFLICT (saglayici_id) DO UPDATE
    SET durum = EXCLUDED.durum, tutar = EXCLUDED.tutar, zaman = EXCLUDED.zaman
    WHERE h.zaman < EXCLUDED.zaman;
  ```
  Kanıt: beklenen son durum tablosu (her `saglayici_id` için en büyük `zaman`'lı satır) ile `EXCEPT` iki yönde 0 satır — partileri hangi sırayla uygularsan uygula.
- **SV4:** Beklenen sonuç: tek alan eşitliği/aralığı için (b) ve (c) planı `Index Scan`/`Bitmap` ile GIN'den hızlı ve küçüktür; (c) aralık sorgusunda (`fiyat BETWEEN`) istatistik de aldığı için tahminler daha doğrudur (ifade index'i de `ANALYZE` ile istatistik toplar). Yazma maliyeti: (a) belge başına çok sayıda GIN girdisi; (b)/(c) iki B-tree girdisi; (c) ayrıca satır başına iki sütun saklar. Karar gerekçesi: sorgu deseni sabit ve alan her belgede varsa (c); alanlar değişkense (a).

[⬅️ Modül](../modules/M09b_upsert_merge_json.md) · [Cevap dizini](README.md)
