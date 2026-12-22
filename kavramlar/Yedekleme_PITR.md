---
id: Yedekleme_PITR
title: "Yedekleme ve PITR"
type: kavram
tags:
  - yedek
  - pitr
  - wal
  - operasyon
  - postgresql
---

# Yedekleme ve PITR

> **Tanım:** **Mantıksal yedek** (`pg_dump`) veritabanını SQL/arşiv olarak dışa aktarır; **fiziksel yedek** (`pg_basebackup`) veri dizininin kopyasıdır. Fiziksel yedek + sürekli **WAL arşivi**, herhangi bir ana dönmeyi (**PITR**, point-in-time recovery) sağlar.

## Nasıl çalışır

- **RPO** (kabul edilebilir veri kaybı) ve **RTO** (kabul edilebilir kesinti) yedek stratejisini belirler. Gecelik dump: RPO ≤ 24 saat.
- PITR: temel yedeği geri koy, WAL'ı `recovery_target_time`'a kadar oynat.
- Replika yedek değildir: `DROP TABLE` replikaya da anında gider.
- Yedek ancak **geri yükleme tatbikatıyla** kanıtlanır: satır sayısı + içerik parmak izi + nesne envanteri karşılaştırılır.
- `pg_dump` rolleri içermez: `pg_dumpall --globals-only`.

## Örnek

```bash
pg_dump -Fc -d sql_egitim -f yedek.dump
pg_restore -d sql_egitim_test yedek.dump
-- doğrulama: SELECT count(*), md5(string_agg(t::text, '|' ORDER BY id)) FROM siparis t;
```

## Yaygın hata

Yedeğin alındığını görmek ama hiç geri yüklememek; tablo düzeyinde geri yüklemede bağımlı görünüm, yetki ve trigger'ları unutmak.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M19 — Operasyon](../modules/M19_operasyon.md)

## 🔗 İlgili Kavramlar

- [WAL](WAL.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
