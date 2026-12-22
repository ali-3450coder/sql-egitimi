---
title: "M18b — Cevap Anahtarı"
type: cevap
modul: "[[M18b_capstone_analitik_tuning|M18b]]"
---

# M18b — Cevap Anahtarı

## Kontrol soruları

**1.** İki bağımsız çocuk tablo (`yorum`, `atama`) aynı ticket üzerinden join'lenince satırlar **çarpılır**: ticket başına `y × a` satır (fan-out, [M03](../modules/M03_join_turleri.md)). Ölç:
```sql
SELECT avg(c) FROM (SELECT ticket_id, count(*) c FROM yorum  GROUP BY 1) x;   -- ticket başına yorum
SELECT avg(c) FROM (SELECT ticket_id, count(*) c FROM atama GROUP BY 1) x;   -- ticket başına atama
```
`atama` ticket başına tam 1 satırsa onu kaldırmak sonucu **değiştirmez** (×1); birden çoksa değiştirir. Doğrusu: her çocuğu ayrı alt sorguda ticket başına topla, sonra join'le ya da `count(DISTINCT t.id)`.

**2.** (a) `kiraci_id = 2 AND durum = 'kapandi' ORDER BY acilis DESC LIMIT 10` → **`(kiraci_id, durum, acilis DESC)`**: iki eşitlik + sıralama sütunu index sırasıyla birebir eşleşir; ilk 10 girdi okunup durulur. (b) `durum IN ('acik', 'islemde')` iki ayrı aralık üretir; birleşik sıra index'te hazır değildir → ya bu index'ten iki aralık okunup **sıralama** yapılır, ya da `(kiraci_id, acilis DESC)` index'i sırayla taranıp `durum` filtresiyle 10 eşleşme bulunana kadar ilerlenir. Planner, iki durumun sık olduğunu bilirse ikincisini (sıralama yok, erken durma) seçer. `EXPLAIN (ANALYZE)` ile doğrula; tahmin, durum dağılımına bağlıdır.

**3.** Fark plan ağacında değil, alttaki satırlardadır: `Planning Time`, `Trigger ...: time=` (FK kontrolü, denetim trigger'ı) ya da `JIT:` bölümü. Yeniden üret: index'siz bir child tabloya `ON DELETE CASCADE` FK ile bağlı parent'tan tek satır sil — plan düğümü 0.0x ms, `Trigger for constraint ...` satırı ms düzeyinde (CMP03a T6).

**4.** (a) Kimlik hiç atanmamışsa `current_setting('app.kiraci')` hata verir (`unrecognized configuration parameter`) — ya da oturumda daha önce atanmışsa **önceki** kiracının değeri kalır (havuzda bağlantı yeniden kullanılınca sızıntı). (b) `SET LOCAL` işlemden sonra değeri `''`'ye döndürür (parametre tanımlı kalır); `''::int` → `invalid input syntax for type integer`. Düzeltme:
```sql
CREATE POLICY p ON ticket USING (kiraci_id = nullif(current_setting('app.kiraci', true), '')::int);
-- uygulama: her işlemde BEGIN; SET LOCAL app.kiraci = '2'; ...; COMMIT;
```
Kimlik yoksa NULL → 0 satır (hata ya da sızıntı yerine güvenli varsayılan).

**5.** Kayıp güncelleme / son yazanın kazanması: iki ajan aynı eski durumu okuyup ikisi de yazıyor; son durum geçerli ama **durum geçmişi** (`durum_gecmisi`) ile `ticket.durum`/`cozulme` tutarsız ya da bir geçiş kayıp. Kanıt: son geçmiş kaydı ile ticket durumunu karşılaştıran sorgu (`DISTINCT ON (ticket_id) ... ORDER BY ticket_id, an DESC` → `yeni <> t.durum` satırları). Düzeltme: geçişi atomik yap — `UPDATE ticket SET durum = $yeni WHERE id = $id AND durum = $beklenen` (etkilenen satır 0 ise çakışma; yeniden oku) ya da `SELECT ... FOR UPDATE`; geçmişi trigger ile aynı işlemde yaz (Örnek 17b). Üç koşumda denetim 0 satır.

**6.** `SECURITY DEFINER` trigger fonksiyonu **sahibinin** kimliğiyle çalışır: içinde `current_user` sahibi gösterir → denetim kaydındaki "kim" sütunu herkes için aynı rol olur, günlük faili kaybeder. Çalıştırarak: `SET ROLE m18_app; UPDATE ...; SELECT degistiren FROM denetim_log ORDER BY id DESC LIMIT 1;` → sahibin adı. Korumayı `SECURITY DEFINER` olmadan sağlamak: trigger fonksiyonu normal (`SECURITY INVOKER`) kalır ve `session_user`/`current_user` doğru faili yazar; `m18_app`'e denetim tablosunda yalnız `INSERT` ver, `UPDATE/DELETE/TRUNCATE` verme (`REVOKE`); tablo sahibi başka bir rol olsun. Böylece uygulama kayıt ekleyebilir ama silemez.

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m18.sql`. Rol değiştiren her adımdan sonra `RESET ROLE` (yoksa sonraki DDL yetki hatası verir).
- Analitik sorgularda her sonucu bir **bağımsız sayımla** doğrula (fan-out kontrolü); tuning adımlarında önce/sonra planı ve üçer koşumu ver; güvenlik adımlarında hem izinli hem izinsiz rolle sonuç göster.
- Drift/tutarlılık denetimleri `DISTINCT ON` + join ile yazılmalı (korelasyonlu alt sorgu index'siz büyük tabloda karesel büyür).

[⬅️ Modül](../modules/M18b_capstone_analitik_tuning.md) · [Cevap dizini](README.md)
