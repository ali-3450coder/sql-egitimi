---
id: Deadlock
title: "Deadlock"
type: kavram
tags:
  - deadlock
  - kilitler
  - concurrency
  - postgresql
  - mysql
---

# Deadlock

> **Tanım:** İki (veya daha çok) işlemin, her birinin ötekinin tuttuğu kilidi beklemesi. PostgreSQL döngüyü `deadlock_timeout` (varsayılan 1 sn) sonra tespit eder ve işlemlerden birini `40P01` hatasıyla iptal eder.

## Nasıl çalışır

- Bir işlem kilit beklerken `deadlock_timeout` dolarsa bekleme grafiğinde döngü aranır; bulunursa bir işlem kurban seçilir, diğeri devam eder.
- Tespit her zaman olur; deadlock asla sonsuza dek sürmez — ama kurban işlemin tüm işi geri alınır.
- Kök neden neredeyse her zaman **tutarsız kilit sırasıdır**: A önce 1'i sonra 2'yi, B önce 2'yi sonra 1'i kilitler.

## Örnek

```sql
-- Oturum A                         -- Oturum B
BEGIN;                                BEGIN;
UPDATE hesap SET ... WHERE id = 1;    UPDATE hesap SET ... WHERE id = 2;
UPDATE hesap SET ... WHERE id = 2;    UPDATE hesap SET ... WHERE id = 1;  -- ERROR: deadlock detected
-- Önleme: kilitleri hep aynı sırada al
SELECT * FROM hesap WHERE id IN (1, 2) ORDER BY id FOR UPDATE;
```

## Yaygın hata

Deadlock'u `deadlock_timeout`'u büyüterek "çözmeye" çalışmak (yalnız tespiti geciktirir) ya da uygulamada `40P01`'i yakalayıp **yeniden denememek**. Doğrusu: kilit sırasını sabitle, işlemleri kısa tut, hatada tüm işlemi yeniden dene.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M14 — Concurrency + Kilitler + Deadlock](../modules/M14_kilitler_deadlock.md)
- [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](../modules/CMP02_izolasyon_mvcc_farklari.md)

## 🔗 İlgili Kavramlar

- [Kilitler (Locks)](Kilitler.md)
- `deadlock_timeout`
- `SKIP_LOCKED`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)