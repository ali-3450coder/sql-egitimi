---
title: "M09 — Cevap Anahtarı"
type: cevap
modul: "[[M09_veri_butunlugu|M09]]"
---

# M09 — Cevap Anahtarı

## Kontrol soruları

**S1.** İhlal yolları: (1) `fiyat` NULL — `CHECK (fiyat > 0)` UNKNOWN'u kabul eder; (2) `stok` NULL — aynı sebep; (3) `ad` NULL ya da `''`/`'   '` — hiçbir kısıt yok.
```sql
INSERT INTO urun_v1 VALUES (1, NULL, NULL, NULL);   -- kabul edilir
CREATE TABLE urun_v2 (
  id    int PRIMARY KEY,
  ad    text    NOT NULL CHECK (btrim(ad) <> ''),
  fiyat numeric NOT NULL CHECK (fiyat > 0),
  stok  int     NOT NULL CHECK (stok >= 0)
);
```
(Niyet "stok **pozitif**" ise `stok > 0`; metin "pozitif fiyatı ve stoğu" der ama sıfır stok çoğu iş kuralında geçerlidir — kararı yaz.)

**S2.** Plan ağacı yalnız `DELETE`'in kendisini gösterir; FK kontrolleri **trigger** olarak çalışır ve süresi planın altındaki `Trigger for constraint ...: time=... calls=...` satırındadır. Child tablonun FK sütununda index olmadığı için her silinen parent için child tablo baştan sona taranır. Düzeltme: `CREATE INDEX CONCURRENTLY ON child (parent_id);`.

**S3.** Üç çözüm:
```sql
-- (a) geçici değer: üç UPDATE, kısıt hiçbir anda ihlal edilmez
BEGIN; UPDATE t SET poz = -1 WHERE id = 1; UPDATE t SET poz = 1 WHERE id = 2; UPDATE t SET poz = 2 WHERE id = 1; COMMIT;
-- (b) tek ifadede takas: PG NOT DEFERRABLE UNIQUE'i satır başına kontrol eder → duplicate key hatası (PG 17'de doğrulandı)
UPDATE t SET poz = CASE id WHEN 1 THEN 2 WHEN 2 THEN 1 END WHERE id IN (1, 2);
-- (c) kısıtı ertelenebilir yap: kontrol COMMIT'e kayar
ALTER TABLE t DROP CONSTRAINT t_poz_key, ADD CONSTRAINT t_poz_key UNIQUE (poz) DEFERRABLE INITIALLY IMMEDIATE;
BEGIN; SET CONSTRAINTS t_poz_key DEFERRED; UPDATE t SET poz = CASE id WHEN 1 THEN 2 WHEN 2 THEN 1 END WHERE id IN (1, 2); COMMIT;
```
(a) her zaman çalışır (geçici değer başka satırla çakışmamalı); (b) PostgreSQL'de `NOT DEFERRABLE` UNIQUE satır satır kontrol edildiği için başarısız olur (`duplicate key value violates unique constraint`); (c) kısıt tanımını değiştirmeyi gerektirir.

**S4.** PostgreSQL: `ON DELETE SET DEFAULT` uygulanır — parent silinince `m_id` 1 olur; 1 numaralı parent yoksa FK ihlali hatası. SQLite: FK'lar varsayılan **kapalıdır** (`PRAGMA foreign_keys = ON` olmadan hiçbir şey olmaz); açıkken PG gibi davranır. MySQL/InnoDB: DDL hatasız kabul edilir ve `SHOW CREATE TABLE`'da görünür, ama InnoDB `SET DEFAULT`'u uygulamaz; silme anında `NO ACTION` gibi davranıp parent silmeyi reddeder (modül §4.4b'deki ölçüm: sözdizimi kabulü ≠ semantik). Ayrıca MySQL'de `TEXT` sütun index uzunluğu belirtilmeden PK olamaz.

**S5.** Plan:
1. `ALTER TABLE odeme ADD CONSTRAINT tutar_pozitif CHECK (tutar > 0) NOT VALID;` — kısa `ACCESS EXCLUSIVE` (yalnız katalog), mevcut satırlar taranmaz; **yeni** yazılar hemen denetlenir. Önce `SET lock_timeout = '2s'` ile kuyruk riski sınırlanır.
2. 1 200 negatif satırı iş kuralına göre düzelt/taşı (küçük parçalarla `UPDATE`, normal satır kilitleri).
3. `ALTER TABLE odeme VALIDATE CONSTRAINT tutar_pozitif;` — `SHARE UPDATE EXCLUSIVE`: okuma ve yazmalarla eşzamanlı çalışır, tabloyu tarar.
Sıra değişirse: düzeltmeden önce `VALIDATE` hata verir; `NOT VALID` olmadan `ADD CONSTRAINT` tüm tabloyu `ACCESS EXCLUSIVE` altında tarar (80M satır boyunca yazmalar durur); düzeltmeyi kısıttan önce yaparsan, arada yeni negatif satırlar girebilir.

**S6.** İki oturum, ikisi de `READ COMMITTED`:
```sql
-- A: BEGIN; SELECT count(*) FROM kullanici WHERE eposta = 'x@y';   -- 0 → uygulama mantığı "yok, ekle" der (doğru)
-- B: BEGIN; SELECT count(*) FROM kullanici WHERE eposta = 'x@y';   -- 0 → aynı karar (doğru)
-- A: INSERT INTO kullanici(eposta) VALUES ('x@y'); COMMIT;
-- B: INSERT INTO kullanici(eposta) VALUES ('x@y'); COMMIT;          -- ikisi de başarılı → kopya
```
Her oturumun kontrolü kendi snapshot'ında **doğruydu**; hata mantıkta değil, kontrol ile yazma arasındaki pencerededir. `UNIQUE` kısıtı varken B'nin `INSERT`'i A'nın commit'ini bekler ve `duplicate key` alır.

## Laboratuvar çözüm notları

- **SV3:** (1) `GENERATED` ifadesi yalnız aynı satırın sütunlarına bakabilir → `cannot use subquery in column generation expression`. (2) `CHECK` de alt sorgu içeremez → `cannot use subquery in check constraint`. (3) Çalışan çözüm: `siparis_kalemleri.ara_toplam numeric GENERATED ALWAYS AS (miktar * birim_fiyat) STORED`; sipariş toplamı `CREATE VIEW siparis_toplam AS SELECT siparis_id, sum(ara_toplam) ...` ile türetilir, `toplam_tutar` sütunu kaldırılır.
- **SV4:** tam DDL, 11 ihlal ve geçerli işlem çıktıları modülün §11 mini projesindedir (I1–I11; I11 `kayit_durum_check` ihlalidir). Kritik noktalar: e-posta için `CHECK (eposta ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$')` + `UNIQUE (lower(eposta))` index'i; ad için `CHECK (btrim(ad) <> '')`; "bir kez aktif" için **kısmi** unique index: `CREATE UNIQUE INDEX ON kayit (ogr_id, kurs_id) WHERE durum <> 'iptal'`; çift yönlü iptal kuralı `CHECK ((durum = 'iptal') = (iptal_ts IS NOT NULL))` (ve `durum` NOT NULL); indirim `CHECK (indirim >= 0 AND indirim < 1)`; FK sütunlarına index.

[⬅️ Modül](../modules/M09_veri_butunlugu.md) · [Cevap dizini](README.md)
