# Güvenlik

## Örneklerin amacı

Bu eğitim, savunmayı öğretmek için **saldırıları canlı gösterir**:

- SQL injection vektörleri (M16a)
- `SECURITY DEFINER` + `search_path` ile ayrıcalık yükseltme (M15b)
- RLS atlama ve bağlantı havuzu sızıntısı (M16b)
- Hata mesajı ve zamanlama yan kanalları

Bu örnekler **yalnız eğitim amaçlıdır** ve yalnız kendi kurduğun eğitim veritabanında (`sql_egitim`, `hd_capstone`) çalıştırılmalıdır.

- Örnekleri sana ait olmayan ya da yazılı izin almadığın sistemlerde deneme. Bu, birçok ülkede suçtur.
- Tezgâh betikleri şema düşürür (`DROP SCHEMA ... CASCADE`) ve rol oluşturur/siler. Üretim ya da paylaşılan bir veritabanına **bağlanmadan** çalıştır.
- Örneklerdeki parola, anahtar ve e-posta değerleri sahtedir (`DUMMY`, `example.com`). Gerçek bir sırrı hiçbir dosyaya yazma.

## Güvenlik açığı bildirimi

Bu depoda bir güvenlik sorunu bulursan, herkese açık bir issue açmadan önce depo sahibine özel olarak bildir. Örnekler:

- Gerçek bir sır ya da kişisel veri içeren bir dosya.
- Okuyanı güvensiz bir uygulamaya yönlendiren bir "savunma" örneği.
- Bir betiğin beklenmedik biçimde eğitim dışı nesneleri silmesi.

Bildirimde dosya ve satır, sorunun açıklaması ve önerilen düzeltme yer almalı. Sorun düzeltilene kadar ayrıntıları paylaşmamanı rica ederiz.

## Savunma özeti

Modüllerde öğretilen savunmaların tek sayfalık listesi:

| Tehdit | Savunma | Modül |
|---|---|---|
| SQL injection | Parametreli sorgu; tanımlayıcılar için beyaz liste + `format('%I')` | M16a |
| Ayrıcalık yükseltme | `SECURITY DEFINER` fonksiyonlarda `SET search_path`; `REVOKE EXECUTE ... FROM PUBLIC` | M15b |
| Kiracılar arası sızıntı | RLS + `FORCE`, `security_invoker` görünümler, `SET LOCAL`, fail-closed politika | M16b, CAPSTONE |
| Aşırı yetki | En az ayrıcalıklı uygulama rolü; süper kullanıcı, `BYPASSRLS` ya da tablo sahibi olmayan | M16b |
| Kimlik bilgisi | SCRAM-SHA-256, TLS, `pg_hba.conf` kısıtları | M19 |
| Veri kaybı | Test edilmiş geri yükleme, PITR | M19 |
| Kişisel veri | Anonimleştirme, serbest metinde kişisel veri taraması, KVKK dökümü | CAPSTONE |

[⬆️ Ana Sayfa](SQL_ANASAYFA.md)
