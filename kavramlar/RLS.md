---
id: RLS
title: "Row-Level Security (RLS)"
type: kavram
tags:
  - rls
  - row-level-security
  - güvenlik
  - postgresql
---

# Row-Level Security (RLS)

> **Tanım:** Row-Level Security: tabloya tanımlanan **politikalar**, her sorguya otomatik bir satır filtresi ekler. Uygulamanın `WHERE`'ine güvenmek yerine kural tabloda durur.

## Nasıl çalışır

- `ALTER TABLE t ENABLE ROW LEVEL SECURITY;` olmadan politikalar çalışmaz. Etkinse ve rol için uygun politika yoksa varsayılan **hiçbir satır** (default deny).
- `USING (...)` okunabilecek/değiştirilebilecek mevcut satırları, `WITH CHECK (...)` yazılacak yeni satırları sınırlar.
- **Atlayanlar:** superuser'lar ve `BYPASSRLS` yetkili roller **her zaman** atlar. Tablo **sahibi** de atlar — sahibe de uygulatmak için `ALTER TABLE t FORCE ROW LEVEL SECURITY`.
- Politika ifadesinin içindeki fonksiyonlar `LEAKPROOF` değilse, planner kullanıcının koşullarını politikanın önüne geçirmez (sızıntı koruması).

## Örnek

```sql
ALTER TABLE belge ENABLE ROW LEVEL SECURITY;
CREATE POLICY kiraci_izolasyonu ON belge
  USING (kiraci_id = current_setting('app.kiraci')::int)
  WITH CHECK (kiraci_id = current_setting('app.kiraci')::int);
SET ROLE uygulama; SET app.kiraci = '7';
SELECT count(*) FROM belge;   -- yalnız kiracı 7'nin satırları
```

## Yaygın hata

RLS'yi tablo sahibiyle ya da superuser ile test edip "çalışıyor" sanmak (bu roller politikayı hiç görmez) ve uygulamanın tablo sahibi rolle bağlanması. Uygulama rolü ayrı, sahiplik ayrı olmalı.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](../modules/M16b_yetkilendirme_rls.md)
- [M17 — Performans Tuning](../modules/M17_performans_tuning.md)
- [M15a — View + Materialized View](../modules/M15a_view_materialized_view.md)
- [M18b — Capstone II — Analitik + Tuning + Güvenlik](../modules/M18b_capstone_analitik_tuning.md)

## 🔗 İlgili Kavramlar

- `POLICY`
- `GRANT`
- [SQL Injection](SQL_Injection.md)
- `security_invoker`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)