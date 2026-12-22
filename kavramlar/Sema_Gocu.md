---
id: Sema_Gocu
title: "Şema Göçü (Migration)"
type: kavram
tags:
  - migration
  - ddl
  - kilit
  - postgresql
---

# Şema Göçü (Migration)

> **Tanım:** Çalışan bir veritabanının şemasını sürümlü, tekrarlanabilir ve mümkünse kesintisiz değiştirmek. Her göç bir dosyadır, bir kez uygulanır ve hangi göçlerin uygulandığı bir tabloda (`schema_migrations`) tutulur.

## Nasıl çalışır

- Her DDL bir kilit alır; çoğu `ACCESS EXCLUSIVE` (okumalar da bekler). Kısa sürmesi değil, **beklemede kalması** tehlikelidir: uzun bir sorgu bitene kadar arkasındaki herkes kuyruğa girer (`lock_timeout` kullan).
- Tabloyu yeniden yazan değişiklikler (tip değişimi, volatile varsayılanlı sütun) büyük tabloda dakikalar sürer; sabit varsayılanlı `ADD COLUMN` yeniden yazmaz.
- Kısıtı iki adımda ekle: `ADD CONSTRAINT ... NOT VALID` (anlık) + `VALIDATE CONSTRAINT` (`SHARE UPDATE EXCLUSIVE`, yazmalarla eşzamanlı).
- Index: `CREATE INDEX CONCURRENTLY` (işlem bloğu içinde çalışmaz).
- **Expand–contract:** yeni yapıyı ekle → iki yere yaz → geçmişi parti parti doldur → okumayı taşı → eskiyi kaldır.

## Örnek

```sql
SET lock_timeout = '3s';
ALTER TABLE siparis ADD CONSTRAINT siparis_tutar_pozitif CHECK (tutar > 0) NOT VALID;
ALTER TABLE siparis VALIDATE CONSTRAINT siparis_tutar_pozitif;
```

## Yaygın hata

Üretimde büyük tabloya tek ifadede `ALTER COLUMN ... TYPE bigint` ya da `CREATE INDEX` (CONCURRENTLY olmadan) çalıştırmak; ya da göçü geri dönüş planı olmadan uygulamak.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M08b — ER Tasarımı, 4NF/5NF, Şema Göçü](../modules/M08b_er_tasarim_migration.md)
- [M14 — Kilitler ve Deadlock](../modules/M14_kilitler_deadlock.md)

## 🔗 İlgili Kavramlar

- [Kilitler](Kilitler.md)
- [Normalizasyon](Normalizasyon.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
