---
id: SQL_Injection
title: "SQL Injection"
type: kavram
tags:
  - sql-injection
  - güvenlik
  - parametreli-sorgu
  - kanal-ayrımı
---

# SQL Injection

> **Tanım:** Kullanıcı girdisinin SQL metnine **birleştirilerek** kodun parçası hâline gelmesi. Savunma: parametreli sorgu — değer sorgu metninden ayrı kanalda gönderilir ve hiçbir zaman SQL olarak ayrıştırılmaz.

## Nasıl çalışır

- Metin birleştirme (`'... WHERE ad = ''' || girdi || ''''`) girdideki `'`, `--`, `UNION` gibi parçaları **kod** yapar.
- Parametreli sorguda istemci önce `... WHERE ad = $1` metnini, sonra `$1` değerini ayrı gönderir (genişletilmiş protokol / `PREPARE ... EXECUTE`, PL/pgSQL'de `EXECUTE ... USING`). Değer ne içerirse içersin yalnız **veridir**.
- **Tanımlayıcılar** (tablo/sütun adı, `ORDER BY` yönü) parametre olamaz: izin listesi (allowlist) + `format('%I', ad)` / `quote_ident` kullan.
- Hasar yarıçapını sınırlamak ayrı katmandır: en az yetki, [RLS](RLS.md), hassas tablolara ayrı rol.

## Örnek

```sql
-- PL/pgSQL içinde dinamik SQL
EXECUTE format('SELECT count(*) FROM %I WHERE ad = $1', tablo_adi)
  INTO n
  USING aranan_ad;            -- değer parametre, tablo adı %I ile tırnaklanmış
```

## Yaygın hata

"Girdiyi temizliyorum / tırnakları kaçırıyorum" diyerek birleştirmeye devam etmek, ya da sayısal girdiyi "zaten sayı" diye doğrudan birleştirmek (`id = ' || girdi`). Kara liste her zaman bir boşluk bırakır; yapısal çözüm parametredir.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M16a — Güvenlik I — SQL Injection](../modules/M16a_sql_injection.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](../modules/M06a_subquery_exists.md)

## 🔗 İlgili Kavramlar

- `Parametreli_Sorgu`
- [Row-Level Security (RLS)](RLS.md)
- `Guvenlik`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)