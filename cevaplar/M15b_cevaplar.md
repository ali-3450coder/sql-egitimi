---
title: "M15b — Cevap Anahtarı"
type: cevap
modul: "[[M15b_trigger_plpgsql|M15b]]"
---

# M15b — Cevap Anahtarı

## Kontrol soruları

**S1.** `AFTER` trigger satır **yazıldıktan sonra** çalışır; `NEW`'e yapılan atama ve `RETURN NEW` yok sayılır. Düzeltme: `BEFORE INSERT` (güncellemelerde de damga isteniyorsa `BEFORE INSERT OR UPDATE`). Örnek 2.

**S2.** `BEFORE` satır trigger'ı `NULL` döndürürse o satırın işlemi **sessizce atlanır** → `INSERT 0 0`, hata yok (Örnek 3). Bul: `SELECT tgname, pg_get_triggerdef(oid) FROM pg_trigger WHERE tgrelid = 'tablo'::regclass AND NOT tgisinternal;` ve fonksiyon gövdesinde `RETURN NULL` yolunu ara (`pg_get_functiondef`). Kural reddetmek içinse sessiz `RETURN NULL` yerine `RAISE EXCEPTION '...'` kullan.

**S3.** `ALTER FUNCTION f(...) SET search_path = pg_catalog, pg_temp;` (gövdedeki nesneleri şema adıyla yaz). Örnek 15'te saldırgan, kendi şemasında aynı adlı bir fonksiyon/operatör/tablo oluşturup `search_path`'ini öne alıyordu; `SECURITY DEFINER` fonksiyon sahibinin yetkisiyle ama **çağıranın** `search_path`'iyle ad çözüyordu. Sabitlenmiş `search_path` ad çözümünü güvenilir şemalara kilitler (ve `pg_temp` en sona konarak geçici tablo hilesi de kapanır). Ek olarak: `REVOKE EXECUTE ... FROM PUBLIC` (Örnek 16b).

**S4.** `CREATE TRIGGER` tablo üzerinde **`SHARE ROW EXCLUSIVE`** alır: `SELECT` (`ACCESS SHARE`) geçer, `INSERT` (`ROW EXCLUSIVE`) bloke olur. Matris: `SHARE ROW EXCLUSIVE × ROW EXCLUSIVE` = çatışma, `× ACCESS SHARE` = uyumlu. (`CREATE TRIGGER`'ın kendisi kısa sürer; uzun süren, onun önündeki işlemi beklemesidir — kuyruk etkisi.)

**S5.** `TRUNCATE` satır silmez, dosyayı değiştirir → `FOR EACH ROW` `DELETE` trigger'ları **çalışmaz**. Kapatma: `CREATE TRIGGER denetim_truncate AFTER TRUNCATE ON hesap FOR EACH STATEMENT EXECUTE FUNCTION denetim_truncate_kaydi();` (yalnız ifade düzeyinde desteklenir; silinen satırları görmek istiyorsan `TRUNCATE` yetkisini uygulama rolünden `REVOKE` et ve silmeyi `DELETE` ile yaptır).

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m15b.sql`.
- **SV3:** tek `AFTER INSERT OR DELETE OR UPDATE OF kategori_id` satır trigger'ı: `INSERT` → yeni kategoriye +1; `DELETE` → eski kategoriye −1; `UPDATE` ve `OLD.kategori_id IS DISTINCT FROM NEW.kategori_id` → eskiye −1, yeniye +1. Doğrulama: `SELECT k.id FROM kategori k WHERE k.urun_sayisi <> (SELECT count(*) FROM urun u WHERE u.kategori_id = k.id);` → 0 satır; eşzamanlı eklemelerde sayaç güncellemesi satır kilidiyle serileşir.
- **SV4:** `AFTER INSERT OR UPDATE OR DELETE ... FOR EACH ROW` denetim trigger'ı; kayıt: `TG_OP`, tablo, `to_jsonb(OLD)`, `to_jsonb(NEW)`, `current_user`/`session_user`, `now()` (işlem zamanı) ya da `clock_timestamp()`. Denetim tablosuna uygulama rolünün yalnız `INSERT` yetkisi olmamalı — trigger sahibi rolle yazılmalı ve uygulama rolü denetim tablosunu **silememeli/güncelleyememeli**; bunu `SECURITY DEFINER` yapmadan sağlamak için M18b S6'ya bak. `TRUNCATE` için S5'teki ifade trigger'ı.

[⬅️ Modül](../modules/M15b_trigger_plpgsql.md) · [Cevap dizini](README.md)
