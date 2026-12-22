---
title: "Çalışma Kuralları"
type: rehber
tags:
  - rehber
  - kurallar
---

# 📏 Çalışma Kuralları

Modüller bu sayfadaki kurallara atıf yapar. Başlamadan önce bir kez oku.

---

## Deney ortamı

- **Seed verisine dokunma.** `egitim` şeması (PostgreSQL), `sql_egitim` veritabanı (MySQL) ve
  `seed/egitim.db` (SQLite) tüm modüllerin ortak başlangıç noktasıdır. Okuma sorguları burada çalışır.
- **Yıkıcı deneyleri izole şemada yap.** Tablo oluşturan, silen ya da veriyi değiştiren her deney
  kendi şemasında koşar: `test_m01`, `test_m05`, `test_security` … Şema adı **daima `test_` ile başlar**;
  böylece deney şemaları tek bakışta ayırt edilir ve `DROP`/`TRUNCATE` gibi komutların yalnız bu önekli
  şemalarda çalıştırılması kuralı kolayca denetlenir.
- **Modül bitince deney şemasını düşür.** `DROP SCHEMA test_mNN CASCADE;` (MySQL'de `DROP DATABASE test_mNN;`).
  Tek istisna, birçok modülün ortak kullandığı performans tezgâhı `test_perf`'tir.
- **SQLite'ta deney için ayrı dosya kullan:** `EGITIM_DB=seed/test_mNN.db ./scripts/sq "..."`.
  SQLite'ta şema kavramı olmadığı için izolasyon dosya düzeyinde yapılır.
- Bir şey bozulursa seed'i yeniden kur (bkz. `README.md` → Sıfırlama).

## Ölçüm kuralları

- **Tek koşum bir ölçüm değildir.** Süre iddialarını en az 3 koşumla ölç ve tek sayı yerine
  **bant** (en düşük–en yüksek) olarak oku. İki bant örtüşüyorsa "daha hızlı" deme.
- **İlk koşumu ayır.** İlk çalıştırma önbellek ısınmadığı için çoğu zaman aykırıdır.
- **Önbellek etkisini unutma.** `test_perf` gibi küçük tezgâhlar çoğu zaman tamamen paylaşılan
  bellekte (shared buffers) durur. Bu durumda ölçülen süre disk G/Ç'sini değil, CPU ve plan
  maliyetini yansıtır. Gerçek diskli sistemde mutlak süreler farklı olur; **yapısal** sonuç
  (hangi plan, kaç satır, kaç döngü) taşınabilir olandır.
- **`VACUUM` işlem bloğu içinde çalışmaz.** `VACUUM ANALYZE` komutunu diğer komutlardan **ayrı bir
  çağrıda** çalıştır; aynı `psql -c "..."` dizesine birden fazla komut yazmak onu örtük bir işlem
  bloğuna sokar ve `VACUUM` hata verir.
- **Ölçmediğini iddia etme.** Bir sonuç belgelere ya da çıkarıma dayanıyorsa bunu açıkça belirt.
  Modüllerdeki "⚠️ ÖLÇÜLMEDİ" notları bu kuralın uygulamasıdır.
- **Motor farkını her motorda dene.** Bir davranışın motorlar arasında farklı olabileceğini
  düşünüyorsan her motorda ayrı ayrı çalıştır. Modüllerde `[PostgreSQL]`, `[SQLite]`, `[MySQL]`
  etiketleri bunun için vardır.

## Etik çerçeve

- SQL injection ve yetki yükseltme konuları **yalnız savunma amaçlı** ve **izole test şemasında** işlenir.
- Her saldırı örneğinin yanında parametreli sorgu ve savunma deseni **paralel** olarak verilir.
- Gerçek sistemlere, sana ait olmayan ya da test izni almadığın hiçbir veritabanına deneme yapılmaz.
  Tüm güvenlik örnekleri `test_security` şemasında çalışır.

## Başarı ölçütleri

Müfredatı bitiren biri şunları yapabilmelidir:

1. 5+ tabloyu birleştiren, CTE kullanan ve pencere fonksiyonu içeren analitik bir sorgu yazmak
2. Anomali içeren bir şemayı BCNF'e normalize edip gerekçelendirmek
3. `EXPLAIN ANALYZE` çıktısından darboğazı tespit edip doğru index tipini seçmek
4. READ COMMITTED ile REPEATABLE READ farkını phantom read senaryosuyla göstermek
5. Deadlock oluşturan iki transaction'ı tespit edip yeniden sıralamak
6. `SECURITY DEFINER` + RLS ile rol bazlı erişim kontrollü bir view yazmak
7. Bir uygulama veritabanını sıfırdan kurmak, doldurmak ve optimizasyon raporu yazmak

Hangi modülün hangi ölçütü karşıladığı [CMP-03b](modules/CMP03b_indexin_ikinci_yuzu.md)'nin kapanış bölümünde haritalanmıştır.

---

⬅️ [Ana Sayfa](SQL_ANASAYFA.md)
