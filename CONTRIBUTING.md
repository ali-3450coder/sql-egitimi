# Katkı rehberi

Bu eğitimin değeri, gösterdiği her çıktının **gerçek bir motordan** gelmesidir. Katkılar bu ilkeyi korumalıdır.

## Hata bildirimi

Bir bildirim şunları içermelidir:

1. Dosya ve bölüm (ör. `modules/M12_window_functions.md`, Örnek 4).
2. Motor ve sürüm (`SELECT version();`, `sqlite3 --version`, `SELECT VERSION();`).
3. Çalıştırdığın tezgâh (`seed/tezgah/mNN.sql`) ve sorgu.
4. Modülde yazan çıktı ile senin aldığın çıktı.

Süre farkları hata değildir (donanıma bağlıdır). Plan biçimi, satır sayısı ya da sonuç değeri farkları hatadır.

## İçerik değişikliği

- **Her çıktı yeniden üretilebilir olmalı.** Yeni bir örnek, ilgili modülün tezgâhında (`seed/tezgah/`) çalışmalıdır. Tezgâh betikleri tekrar çalıştırılabilir (idempotent) ve deterministiktir: `random()` yerine formül ya da `setseed`.
- **Ölçüm kuralları** [CALISMA_KURALLARI.md](CALISMA_KURALLARI.md)'dedir: süre iddiaları üçer koşum, ayrık bantlar; `enable_*` ile ölçümde `SET jit = off`.
- **Doğrulanmamış iddia yazma.** Bir motorda çalıştıramadığın bir davranışı yazıyorsan bunu açıkça belirt ("MySQL 8.4 belgesine göre; bu sürümde çalıştırılmadı").
- **Kasıtlı hata örnekleri** "kasıtlı hata" olarak etiketlenir ve beklenen hata mesajı birebir verilir.
- **Bağlantılar** göreli Markdown bağlantısıdır (`[M12](M12_window_functions.md)`). WikiLink kullanma: GitHub'da çalışmaz.
- **Modül yapısı:** META (Bağımlılık, Sonraki, Tezgâh), §1–§16 bölüm düzeni korunur. Yeni kontrol sorusu eklersen `cevaplar/` dosyasına cevabını da ekle.
- **Dil:** Türkçe ders metni; SQL anahtar kelimeleri büyük harf, tanımlayıcılar Türkçe ve ASCII (`musteri`, `siparis`).
- **Gizli bilgi yok:** Örneklerde gerçek parola, anahtar ya da kişisel veri kullanma. Sahte değerler `DUMMY` içerir (`sk_test_DUMMY...`), e-postalar `example.com`/`example.org` alan adındadır.

## Öğrenci notları

Kendi çözümlerini ve notlarını depo kökünde `_ogrenci/` klasöründe tut. Bu klasör `.gitignore`'dadır ve depoya girmez.

## Satır sonları

Depo LF kullanır (`.gitattributes`). Windows'ta düzenliyorsan editörünü LF'ye ayarla. `scripts/sq` CRLF ile çalışmaz.

## Lisans

Katkın, ders metinleri için CC BY-SA 4.0, kod ve SQL için MIT lisansıyla yayımlanır ([LICENSE-CONTENT.md](LICENSE-CONTENT.md), [LICENSE](LICENSE)).

[⬆️ Ana Sayfa](SQL_ANASAYFA.md)
