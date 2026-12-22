---
id: Kilitler
title: "Kilitler (Locks)"
type: kavram
tags:
  - kilitler
  - pg_locks
  - concurrency
  - deadlock
  - postgresql
---

# Kilitler (Locks)

> **Tanım:** PostgreSQL'de 8 tablo düzeyi ve 4 satır düzeyi kilit modu vardır. Kilit, "hangi işlemler aynı anda yapılabilir" sorusunun **uyumluluk tablosudur**; uyumsuz istekler sırayla bekler.

## Nasıl çalışır

- **Tablo modları** (zayıftan güçlüye): `ACCESS SHARE` (SELECT) … `ROW EXCLUSIVE` (INSERT/UPDATE/DELETE) … `SHARE UPDATE EXCLUSIVE` (VACUUM, CREATE INDEX CONCURRENTLY) … `SHARE` (CREATE INDEX) … `ACCESS EXCLUSIVE` (çoğu ALTER TABLE, DROP, TRUNCATE, VACUUM FULL). `ACCESS EXCLUSIVE` düz `SELECT`'i bile bekletir.
- **Satır modları:** `FOR UPDATE`, `FOR NO KEY UPDATE`, `FOR SHARE`, `FOR KEY SHARE`. Satır kilitleri bellekte değil satırın `xmax` alanında tutulur.
- **Kuyruk:** bekleyen güçlü bir istek, ondan sonra gelen zayıf istekleri de bekletir — bir `ALTER TABLE` uzun bir `SELECT`'i beklerken arkasındaki tüm `SELECT`'ler de durur.
- İzleme: `pg_locks`, `pg_blocking_pids(pid)`.

## Örnek

```sql
SET lock_timeout = '3s';          -- kilidi 3 sn içinde alamazsan vazgeç
ALTER TABLE siparis ADD COLUMN not_ text;
SELECT pid, pg_blocking_pids(pid), wait_event_type, query
FROM pg_stat_activity WHERE wait_event_type = 'Lock';
```

## Yaygın hata

Üretimde `lock_timeout` olmadan DDL çalıştırmak: DDL'in kendisi kısa sürse de kuyrukta beklerken tüm trafiği durdurur. Ayrıca `SELECT ... FOR UPDATE`'i uzun işlemlerde tutmak.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M14 — Concurrency + Kilitler + Deadlock](../modules/M14_kilitler_deadlock.md)
- [M09 — Veri Bütünlüğü](../modules/M09_veri_butunlugu.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
- [M15a — View + Materialized View](../modules/M15a_view_materialized_view.md)
- [M15b — Trigger + PL/pgSQL](../modules/M15b_trigger_plpgsql.md)

## 🔗 İlgili Kavramlar

- [Deadlock](Deadlock.md)
- `SKIP_LOCKED`
- `kilit_kuyrugu`
- `advisory_lock`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)