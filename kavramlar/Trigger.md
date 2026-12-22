---
id: Trigger
title: "Trigger"
type: kavram
tags:
  - trigger
  - plpgsql
  - before
  - after
  - instead-of
  - postgresql
---

# Trigger

> **Tanım:** Bir tabloda (veya view'da) `INSERT`/`UPDATE`/`DELETE`/`TRUNCATE` olduğunda otomatik çalışan fonksiyon. Veri değişikliğine bağlı kural, denetim kaydı veya türetilmiş veri için kullanılır.

## Nasıl çalışır

- **Zaman:** `BEFORE` satır tetikleyicisi `NEW`'i değiştirebilir veya `NULL` döndürerek satırı atlatabilir; `AFTER` değişiklik yapıldıktan sonra yan etki için; `INSTEAD OF` yalnız view'larda, satır düzeyinde.
- **Kapsam:** `FOR EACH ROW` her satır için, `FOR EACH STATEMENT` ifade başına bir kez (0 satır etkilense bile). PG 10+'da ifade tetikleyicileri `REFERENCING NEW TABLE AS ...` ile tüm değişen satırları görebilir.
- **Sıra:** aynı olay ve zamandaki tetikleyiciler **ada göre alfabetik** sırayla çalışır.
- Tetikleyici, ifadeyle **aynı işlemde** çalışır: hata verirse ifade geri alınır.

## Örnek

```sql
CREATE FUNCTION guncellendi_damga() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.guncellendi := now(); RETURN NEW; END $$;
CREATE TRIGGER trg_guncellendi BEFORE UPDATE ON urun
  FOR EACH ROW EXECUTE FUNCTION guncellendi_damga();
```

## Yaygın hata

Bir tetikleyicinin aynı tabloyu güncelleyip kendini yeniden tetiklemesi (özyineleme) ve toplu yüklemede satır tetikleyicisinin milyonlarca kez çalışması. İş mantığını görünmez tetikleyicilere dağıtmak da hata ayıklamayı zorlaştırır.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M15b — Trigger + PL/pgSQL](../modules/M15b_trigger_plpgsql.md)
- [M09 — Veri Bütünlüğü](../modules/M09_veri_butunlugu.md)
- [M18b — Capstone II — Analitik + Tuning + Güvenlik](../modules/M18b_capstone_analitik_tuning.md)

## 🔗 İlgili Kavramlar

- `PL_pgSQL`
- `SECURITY_DEFINER`
- `audit_pattern`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)