---
title: "FINAL — Karma problemler"
type: final
---

# 20 karma problem

Problemler konu sırasına göre **değil**, karışık verilmiştir: her birinde önce "hangi araç?" sorusunu cevapla, sonra çöz. SQL problemleri eğitim veritabanında (`egitim` şeması, [README](../README.md) kurulumu) çalışır. Beklenen sonuçlar [çözümler](02_karma_cozumler.md) dosyasında. Kendi sorgunu doğrulamak için `EXCEPT` kullan.

**Önerilen süre:** 20 problem için 3 saat. Bir problemde 15 dakikayı geçersen işaretle, sonra dön.

---

**K1.** Aktif her kullanıcı için `id`, `isim` ve iptal edilmemiş en az bir siparişi olup olmadığını (`true`/`false`) listele. Hiç siparişi olmayan aktif kullanıcılar da görünmeli.

**K2.** Her kullanıcının **en yüksek tutarlı** siparişini (sipariş `id` ve tutarı) getir. Eşitlikte küçük `id` kazansın. İki farklı yöntemle yaz ve sonuçların aynı olduğunu `EXCEPT` ile göster.

**K3.** Bir geliştirici şu sorguyla "toplam ciro"yu 356 600 buluyor. Muhasebe 313 300 diyor. Kim haklı, sorgunun hatası ne, düzelt.
```sql
SELECT sum(s.toplam_tutar) FROM siparisler s JOIN siparis_kalemleri k ON k.siparis_id = s.id;
```

**K4.** İptal edilmemiş siparişlerde en çok **adet** satılan 3 ürünü getir (eşitlikte ürün adına göre).

**K5.** Sipariş başlığındaki `toplam_tutar`, kalemlerin `miktar × birim_fiyat` toplamıyla tutarsız olan siparişleri bul. Sonra bu tutarlılığı **veritabanının** garanti etmesi için iki yol öner ve birini seç.

**K6.** Hiç sipariş edilmemiş ürünleri bul. `NOT IN` ile yazmak istiyorsun: bu sorguda güvenli mi? Neden?

**K7.** Sipariş durumlarının dağılımını, her durumun yüzdesiyle (bir ondalık) tek sorguda getir.

**K8.** Kargolanmış, teslim edilmiş ya da hazırlanan ama ödemesi `basarili` olmayan siparişler var mı? Bu bir veri kalitesi kuralı: sonucu 0 satır olmalı. Bu kuralı sürekli nasıl denetlersin?

**K9.** Onaylı yorumu olan ürünlerin ortalama puanını (2 ondalık) ve yorum sayısını getir. Ortalaması en yüksekten başla.

**K10.** Kullanıcı 4'ün siparişlerini sırayla listele; her siparişte bir öncekine göre tutar farkını göster (ilk siparişte `NULL`).

**K11.** Kategori ağacında her kök kategori (Elektronik, Giyim) için iptal dışı ciroyu getir. **Hiç satışı olmayan kök de 0 ile görünmeli.**

**K12.** `urunler` tablosuna saniyede 200 stok güncellemesi geliyor; aynı ürüne eşzamanlı iki "stoktan 1 düş" isteği bazen stoğu yalnız 1 azaltıyor. Hangi anomali, iki düzeltme.

**K13.** Ürün arama kutusu `WHERE ad ILIKE '%' || $1 || '%'` çalıştırıyor ve 5 milyon üründe 2 saniye sürüyor. Ne önerirsin, ne ölçersin?

**K14.** Bir rapor sorgusu dün 200 ms, bugün 40 saniye. Kod değişmedi, gece büyük bir veri yüklemesi yapıldı. İlk üç adımın?

**K15.** Ürünün "son 30 günde fiyat geçmişi"ni tutmak istiyorsun. Tablo tasarımı ve fiyat değişikliğinde otomatik kayıt nasıl olur? Hangi riskleri var?

**K16.** Mobil uygulama `GET /siparisler?sirala=toplam_tutar` parametresini doğrudan `ORDER BY` arasına yerleştiriyor. Ne yanlış, nasıl düzeltirsin?

**K17.** `siparisler.durum` sütununa yeni bir değer (`'iade_talebi'`) eklenmesi gerekiyor. Tablo 80 milyon satır, kesinti kabul edilmiyor. Adımlar?

**K18.** Ürün başına "fiyatı kendi kategorisinin ortalamasının üstünde mi?" bayrağını getir: `id`, `ad`, `fiyat`, kategori ortalaması, bayrak. Self-join'siz yaz.

**K19.** Gece yedeği alınıyor ama hiç geri yüklenmedi. Yöneticine "yedeğimiz çalışıyor" demek için neyi kanıtlaman gerekir? Ölçülecek üç şey.

**K20.** Satıcıların yalnız kendi ürünlerini görmesi ve güncellemesi gerekiyor; uygulama tek bir veritabanı rolüyle ve bağlantı havuzuyla bağlanıyor. Tasarla: rol, politika, oturum ayarı, havuz tuzağı.

[⬅️ FINAL](00_harita.md) · [Çözümler →](02_karma_cozumler.md)
