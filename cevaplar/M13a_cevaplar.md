---
title: "M13a — Cevap Anahtarı"
type: cevap
modul: "[[M13a_transaction_acid_izolasyon|M13a]]"
---

# M13a — Cevap Anahtarı

## Kontrol soruları

**S1.** `READ COMMITTED`'da **her ifade** yeni snapshot alır: iki sorgu arasında başka bir işlemin commit'i ikinci sorguya görünür → **tekrarlanamayan okuma / tutarsız okuma (read skew)**. Düzeltme: raporu `BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;` içinde çalıştırmak — iki sorgu aynı snapshot'ı görür. Bedeli: uzun süren rapor işlemi xmin ufkunu tutar (VACUUM gecikir, [M13b](../modules/M13b_mvcc_icten_disa.md)); yazan işlemlerde ise `40001` serileştirme hatası ve yeniden deneme gerekir.

**S2.** SSI yalnız **tüm katılımcı işlemler** `SERIALIZABLE` çalıştığında çatışmayı görür. En olası sebep: işlemlerden biri (başka bir servis, bağlantı havuzu varsayılanı, `SET SESSION CHARACTERISTICS` unutulmuş yol) hâlâ `READ COMMITTED`'da çalışıyor (§5 Örnek 7). Kanıt: her iki yoldan `SHOW transaction_isolation;` logla ya da `pg_stat_activity`/uygulama loglarında yalnız bir tarafın `40001` aldığını göster; ikisini de `SERIALIZABLE` yapınca anomalinin `40001`'e dönüştüğünü yeniden üret.

**S3.** (a) **Constraint** (`CHECK (stok >= 0)`) + atomik `UPDATE stok = stok - 1` — kural tek satırdadır, en ucuz ve kesin çözüm. (b) **Constraint**: `UNIQUE` (büyük/küçük harf duyarsızsa `lower(eposta)` üzerinde unique index) — oku-sonra-yaz kontrolü yarışa açıktır (M09 S6). (c) **İzolasyon** (`SERIALIZABLE` + retry) ya da açık kilit (vardiya satırını `FOR UPDATE` ile kilitleyip sayma) — kural **birden çok satıra** yayılır, tek satır kısıtıyla ifade edilemez (write skew sınıfı).

**S4.** PostgreSQL'de `READ UNCOMMITTED` = `READ COMMITTED`: kirli okuma yoktur. MySQL'de gerçekten **kirli okuma** yapar: henüz commit edilmemiş (ve belki geri alınacak) bakiyeler toplama girer — rapor hiç var olmamış bir durumu gösterebilir. Ayrıca "hız" kazancı MySQL'de de çoğu zaman ihmal edilebilir; tutarlı okuma zaten kilitsizdir (§4.4).

**S5.** Kapatmak **semptomu** giderir: işlem geri alınır, xmin ufku ilerler ve sonraki VACUUM'lar ölü satırları temizlemeye başlar — ama 9 saatlik birikmiş şişme hemen geri gelmez. Kök neden: uygulamanın işlemi açık bırakan yolu (commit/rollback eksik, istisna yolu). Önlem: `idle_in_transaction_session_timeout`, uygulamada `try/finally` ile işlem sonu, izleme (`xact_start` yaşı alarmı).

**S6.** (1) **Kilit süresince tut**: işi `FOR UPDATE SKIP LOCKED` ile al ve işlemi iş bitene kadar açık tut — işçi çökerse işlem geri alınır, iş otomatik serbest kalır; risk: uzun açık işlemler (xmin ufku, bağlantı tüketimi). (2) **Kira (lease)**: `durum = 'isleniyor', alan_pid, baslangic = now()` yazıp commit et; bir süpürücü `baslangic < now() - interval '5 min'` olanları `bekliyor`'a geri alır; risk: yavaş ama canlı işçinin işi iki kez işlenir → iş **idempotent** olmalı.

## Laboratuvar çözüm notları

- **SV3:** `UPDATE is_kuyrugu SET durum = 'isleniyor' WHERE id = (SELECT id FROM is_kuyrugu WHERE durum = 'bekliyor' ORDER BY id FOR UPDATE SKIP LOCKED LIMIT 1) RETURNING id;` Kanıt: N işçi (ya da `seed/oturum/` betikleri) çalıştır, `SELECT id, count(*) FROM islenen GROUP BY id HAVING count(*) > 1` → 0 satır, ve `count(*) = iş sayısı`.
- **SV4:** dört invaryant için doğrulanmış çözüm modülün §11'indedir. Desen: kilitleri **id sırasıyla** al (`SELECT ... WHERE id IN (a, b) ORDER BY id FOR UPDATE`), `CHECK (bakiye >= 0)`, toplam bakiye korunumunu yük sonrası `sum(bakiye)` ile doğrula; `SERIALIZABLE` kullanıyorsan `40001`/`40P01` için tam işlemi yeniden deneyen döngü.

[⬅️ Modül](../modules/M13a_transaction_acid_izolasyon.md) · [Cevap dizini](README.md)
