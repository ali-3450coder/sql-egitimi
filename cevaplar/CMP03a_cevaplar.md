---
title: "CMP-03a — Cevap Anahtarı"
type: cevap
modul: "[[CMP03a_plan_dili_fiziksel_yerlesim|CMP03a]]"
---

# CMP-03a — Cevap Anahtarı

> MySQL cevapları modülün MySQL 8.4 ölçümlerine dayanır; bu cevap anahtarı hazırlanırken MySQL yeniden çalıştırılmadı.

## Kontrol soruları

**1.** Düz **`EXPLAIN`** (tablo biçimi) ve iki sütunu: **`possible_keys`** (`ix_siparis_tutar`) ve **`key`** (`NULL`) — optimizer index'i gördü ve reddetti; `EXPLAIN ANALYZE` yalnız seçilen planı (`Table scan`) gösterir, reddedilen alternatifi göstermez. `filtered` ve `rows` sütunları da reddin gerekçesini (tahmini seçicilik) verir.

**2.** InnoDB ikincil index girdisi **PK değerini** taşır: `id` (PK) istendiğinde zaten index'tedir, ek okuma yok. PostgreSQL index girdisi `ctid` taşır: `id` index'te olmadığı için her eşleşmede heap sayfası okunur (26 → 1069 buffer). MySQL'in avantajı bedava değildir: her ikincil index aramasında satırın geri kalanı için **ikinci bir B-tree araması** (clustered index) gerekir; geniş PK'lar her ikincil index'i büyütür; PK değişikliği tüm ikincil index'leri günceller. PG'de karşılığı: `INCLUDE (id)`.

**3.** Fark plan ağacının altında, **`Trigger for constraint fk_...: time=31.373 calls=1`** satırındadır: `ON DELETE CASCADE` FK kontrolü/kaskadı trigger olarak çalışır ve child tablodaki index'siz tarama orada harcanır. Bu satırı görmeyen geliştirici "`DELETE` hızlı, yavaşlık başka yerde (ağ/disk)" sonucuna varır ve child FK sütununa index eklemeyi kaçırır.

**4.** Çocuk tablo aramaları (`WHERE musteri_id = ?`) ve parent `DELETE`/`UPDATE`'lerdeki FK kontrolü/kaskadı yavaşladı. Hata alınmadı çünkü MySQL'in FK için **kendiliğinden** yarattığı index elle yazılmış `CREATE TABLE` metninde yoktu; PostgreSQL FK için index yaratmaz ve eksik index bir hata değil, bir performans sorunudur. Doğru kaynak: **katalog** — MySQL `information_schema.statistics` (ya da `SHOW CREATE TABLE`/`mysqldump` çıktısı, ki otomatik index'leri içerir), PG'de `pg_indexes` ile karşılaştırma.

**5.** Bir **koruma**: index, FK kontrollerinin tam tarama yapmasını engeller; MySQL FK'yı destekleyen başka bir index yoksa onu düşürmene izin vermez. Kurtulmanın yolları: FK'yı düşürmek (`ALTER TABLE siparis DROP FOREIGN KEY fk_siparis_musteri`, sonra index) — bedeli referans bütünlüğünü veritabanında kaybetmek; ya da FK sütunlarıyla **başlayan** başka bir index kurmak (bu durumda otomatik index düşürülebilir) — bedeli o index'in kendi bakım maliyeti. Child'da hiç arama olmasa bile parent silme/güncellemede FK kontrolü child'ı arar; index'siz FK her parent `DELETE`'te tam tarama demektir.

## Laboratuvar çözüm notları

- PostgreSQL tezgâhı: `seed/tezgah/cmp03a.sql` (FK yok; C.2'de eklenir).
- Göç denetim raporu (§11): iki motorun katalog sorgularını (`information_schema.statistics` / `pg_indexes`) karşılaştıran ve "MySQL'de var, PG'de yok" index'lerini listeleyen bir sorgu; her satır için karar (yarat / gerekmez) ve ölçülmüş gerekçe (child arama süresi, cascade `DELETE` süresi, index'li ve index'siz).

[⬅️ Modül](../modules/CMP03a_plan_dili_fiziksel_yerlesim.md) · [Cevap dizini](README.md)
