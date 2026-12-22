---
title: "G4 — Uzmanlık kapısı (M16b sonu)"
type: kapi
---

# G4 — Uzmanlık kapısı

**Ne zaman:** [M16b](../modules/M16b_yetkilendirme_rls.md) bitince. **Süre:** 2 saat. **Gerekli:** gerçek bir PostgreSQL sunucusu ve **iki ayrı `psql` oturumu** (A ve B). **Geçme ölçütü:** üç görevin üçü de kanıtla (çıktı kopyası) teslim.

1. **İki oturumlu anomali.** `g4.hesap(id, bakiye)` tablosunda iki hesap (100, 100). Kural: iki bakiyenin toplamı negatif olamaz.
   - (a) `REPEATABLE READ`'de A ve B aynı anda farklı hesaptan 150 çeksin. Her biri önce toplamı kontrol etsin. Kural ihlali (write skew) oluşsun. Adım sırasını ve çıktıları yaz.
   - (b) Aynı senaryoyu `SERIALIZABLE`'da tekrarla. Hangi oturum hangi hatayı alıyor?
   - (c) Uygulama tarafında doğru yeniden deneme döngüsünü yaz (sözde kod yeterli).
2. **RLS'li çok kiracılı şema.** `g4.not_(id, kiraci_id, metin)`.
   - Uygulama rolü `g4_app` yalnız `app.kiraci` ayarındaki kiracının satırlarını okuyup yazabilsin.
   - Ayar yoksa 0 satır.
   - Başka kiracı adına `INSERT` reddedilsin.
   - Tablo sahibi de politikaya tabi olsun.

   Kanıt: dört sorgu ve çıktıları (kiracı 1, kiracı 2, ayarsız, yabancı `INSERT`).
3. **Injection düzeltme.** Aşağıdaki fonksiyon hem arama metni hem sıralama sütunu için açık. Saldırıyı gösteren bir çağrı yaz, sonra fonksiyonu düzelt.
   ```sql
   CREATE FUNCTION g4.ara(p_metin text, p_sirala text) RETURNS SETOF egitim.urunler
   LANGUAGE plpgsql AS $$
   BEGIN
     RETURN QUERY EXECUTE 'SELECT * FROM egitim.urunler WHERE ad ILIKE ''%' || p_metin || '%'' ORDER BY ' || p_sirala;
   END $$;
   ```

---

<details><summary>Değerlendirme notları</summary>

1. 
   - (a) Her oturum kendi anlık görüntüsünde toplam = 200 görür, 150 çekmeye izin verir. Sonuç (−50, −50), toplam −100. RR satır kilidi çakışmadığı için hata vermez ([M13a](../modules/M13a_transaction_acid_izolasyon.md)).
   - (b) `SERIALIZABLE`: ikinci `COMMIT` eden oturum `could not serialize access due to read/write dependencies among transactions` (SQLSTATE `40001`) alır.
   - (c) Döngü: `40001` ve `40P01`'de **tüm işlemi** baştan tekrarla (fonksiyon içinde değil, istemcide), deneme sınırı ve rastgele bekleme ile.
2. `ENABLE` + `FORCE ROW LEVEL SECURITY`; politika `USING (kiraci_id = nullif(current_setting('app.kiraci', true), '')::int) WITH CHECK (aynı)`. `g4_app` süper kullanıcı değil, `BYPASSRLS` yok. Yabancı `INSERT` hatası: `new row violates row-level security policy`. Havuzda `SET LOCAL` ([M16b](../modules/M16b_yetkilendirme_rls.md)).
3. Saldırılar:
   - `ara('x%'' OR ''1''=''1', 'id')` → tüm satırlar.
   - `ara('x', 'id; DROP TABLE ...')`. `RETURN QUERY EXECUTE` tek ifade kabul ettiği için ikinci ifade çalışmayabilir, ama alt sorguyla veri sızdırma mümkündür: `p_sirala = '(SELECT ...)'`.

   Düzeltme:
   ```sql
   IF p_sirala NOT IN ('ad', 'fiyat', 'id') THEN RAISE EXCEPTION 'gecersiz siralama'; END IF;
   RETURN QUERY EXECUTE format('SELECT * FROM egitim.urunler WHERE ad ILIKE $1 ORDER BY %I', p_sirala)
     USING '%' || replace(replace(replace(p_metin, '\', '\\'), '%', '\%'), '_', '\_') || '%';
   ```
   ([M16a](../modules/M16a_sql_injection.md), [M15b](../modules/M15b_trigger_plpgsql.md).)
</details>

[⬅️ G3](G3_performans.md) · [FINAL](00_harita.md) · Sonraki: [G5](G5_capstone.md)
