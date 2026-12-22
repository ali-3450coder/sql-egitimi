---
title: "M16b — Cevap Anahtarı"
type: cevap
modul: "[[M16b_yetkilendirme_rls|M16b]]"
---

# M16b — Cevap Anahtarı

## Kontrol soruları

**1.** Superuser'lar (ve `BYPASSRLS` roller) RLS politikalarını **her zaman atlar**: deney superuser ile yapılırsa politika hiç değerlendirilmez ve "çalışıyor" sanılır. Örnek 5'te iki rolün farklı satır sayısı görmesi, aynı sorgunun **kimin** çalıştırdığına göre farklı bir gizli `WHERE` aldığını gösterir. Denk düştüğü ders: [M13a](../modules/M13a_transaction_acid_izolasyon.md)'daki "aynı sorgu, farklı snapshot → farklı sonuç" gibi, sonuç yalnız sorgu metnine değil **bağlama** (rol, oturum ayarı) bağlıdır; test bağlamı üretim bağlamıyla aynı olmalıdır.

**2.** (a) Uygulama rolü tablonun **sahibi** — sahip, `FORCE ROW LEVEL SECURITY` olmadan politikaları atlar (Örnek 6). (b) Rol superuser ya da `BYPASSRLS` yetkili. (Üçüncü olasılık: `USING (true)` gibi geniş bir `PERMISSIVE` politika diğerleriyle `OR`'lanıyor.) Düzeltme: tablo sahipliğini ayrı bir role ver, uygulama rolünü `NOSUPERUSER NOBYPASSRLS` yap; gerekirse `ALTER TABLE ... FORCE ROW LEVEL SECURITY`.

**3.** View varsayılan olarak **sahibinin** yetkileriyle çalışır; view sahibi tablo sahibi ya da RLS'i atlayan bir rol ise kullanıcı view üzerinden politikasız okur (Örnek 11). Düzeltme (PG 15+): `ALTER VIEW v SET (security_invoker = true);` — politika ve yetkiler çağıran rol üzerinden uygulanır. Eski sürümlerde view sahibini RLS'e tabi, sahip olmayan bir rol yap.

**4.** Matview yenilendiği anda **yenileyen rolün** gördüğü satırlar diske yazılır; matview'in kendisinde RLS yoktur → her okuyan tüm kiracıların verisini görür (Örnek 12). Koruma okuma noktasına yazılmalı: kiracı filtresini uygulayan (ve `security_barrier`/`security_invoker` ile kurulan) bir view'i matview'in önüne koyup yalnız ona `GRANT` vermek; ya da kiracı başına ayrı matview/şema. Matview'e doğrudan `SELECT` yetkisi verilmez.

**5.** UNION injection saldırganın başka bir tabloyu (ör. `gizli_anahtarlar`) okumasına dayanır. Uygulama rolünün o tabloda `SELECT` yetkisi yoksa enjekte edilen `UNION SELECT` `permission denied` ile düşer; RLS varsa yalnız kiracının kendi satırları sızabilir. Bu, injection açığını **kapatmaz** (o iş parametreli sorgunundur) ama başarılı bir saldırının **hasarını** sınırlar: bir katman çöktüğünde diğeri tutar — defense in depth (Örnek 10).

## Laboratuvar çözüm notları

- Tezgâh: `seed/tezgah/m16b.sql` (rol oluşturma yetkisi gerekir). Her örneğin başındaki `RESET ROLE` / `DROP POLICY` adımlarını atlama — politikalar örnekler arasında birikir.
- Her yetki iddiasını **iki rolle** kanıtla: izinli rol beklenen satırları görür, izinsiz rol `permission denied` ya da 0 satır alır. Superuser ile test etme.
- Bağlantı havuzu senaryosunda kimliği `SET LOCAL app.kiraci = ...` ile işlem kapsamında ata; politika ifadesinde `nullif(current_setting('app.kiraci', true), '')::int` kullan — kimlik yoksa 0 satır (sızıntı değil).

[⬅️ Modül](../modules/M16b_yetkilendirme_rls.md) · [Cevap dizini](README.md)
