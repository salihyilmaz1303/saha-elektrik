# Saha Elektrik

Elektrik müteahhitliği saha işleri için Android uygulaması (Flutter).
Kişisel kullanım içindir. Veriler telefonda (SQLite) tutulur.

## Telefona kurulum

1. GitHub'da depoda **Releases** (Sürümler) bölümünü telefondan açın.
2. En üstteki sürümde `SahaElektrik-XX.apk` dosyasına dokunup indirin.
3. İndirme bitince dosyaya dokunun. "Bilinmeyen uygulamaları yükle" izni
   sorulursa tarayıcıya (Chrome / Samsung Internet) izin verin ve **Yükle** deyin.

Releases sayfası `main` dalına her birleştirmede otomatik güncellenir.
Bir PR'ın APK'sı ise **Actions → APK → ilgili çalışma → Artifacts** altından
indirilebilir (zip içinde APK).

## Modüller

| Sekme | Durum | İçerik |
|---|---|---|
| Projeler | ✅ | İş bazlı kayıt, durum, tarih, notlar, fotoğraf (kamera/galeri), hesap sonucunu işe not olarak ekleme |
| Hesaplamalar | ✅ | Direk tepe kuvveti, gerilim düşümü, kesit seçimi, kısa devre, trafo yüklenmesi, kompanzasyon, topraklama, Ohm/güç, sehim, iletken tablosu, düzenlenebilir direk kataloğu |
| Harita | 🔜 | Canlı GPS, nokta alma, DXF/DWG projeyi haritaya oturtma (ITRF96 3° TM), TKGM parsel |

## Hesap dayanakları ve kabuller

- **Tepe kuvveti:** Elektrik Kuvvetli Akım Tesisleri Yönetmeliği Md.45–49
  (Çizelge-9 buz, Çizelge-10 şekil katsayıları, Çizelge-11 rüzgar basınçları,
  Çizelge-12 durdurucu azaltma katsayıları). Kuvvetler bağlantı yüksekliği /
  direk boyu oranıyla tepeye indirgenir; kgf ≈ daN alınır. Varsayılan çekme
  kuvveti yönetmelik üst sınırıdır (kopma yükünün %45'i) — proje değerinizi girin.
- **Direk kataloğu:** İlk açılışta gelen kayıtlar *örnektir*. Kullandığınız
  direklerin (örme, parçalı kaynaklı, kaynaklı, müşterek AG, OG, beton) anma
  tepe kuvvetlerini uygulamadaki katalog ekranından girin.
- **İletkenler:** ACSR değerleri ASTM B232. AER / OG ABC demet kablo değerleri
  yaklaşık (≈) olarak işaretlidir, üretici kataloğuyla kontrol edin.
- **Kesit seçimi:** VDE 0298-4 NYY akım tabloları, Al için 0,78; düşüm
  k(Cu)=56, k(Al)=35.
- **Kısa devre:** IEC 60909 yaklaşımı (c=1,05 max / 0,95 min).
- **Topraklama:** Topraklama Yönetmeliği yaklaşık formülleri + Dwight.

## Geliştirme

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64
```

Kod yapısı:

```
lib/
  core/db        SQLite (projects, notes, photos, poles, points, layers)
  core/geo       ITRF96 3° TM ⇄ WGS84 dönüşümü (harita aşaması için hazır)
  core/ui        tema, ortak bileşenler
  features/projects
  features/calc  data/ (iletken, direk), engine/ (saf hesap, testli), ui/
  features/map
```

### Sabit imza (güncellemelerin veriyi silmeden kurulması için)

GitHub Actions, depoda şu iki secret varsa APK'yı sabit anahtarla imzalar:
`ANDROID_KEYSTORE_BASE64` (keystore dosyasının base64 hali) ve
`ANDROID_KEYSTORE_PASSWORD` (keystore ve anahtar parolası, anahtar adı `saha`).
Yoksa debug anahtarı kullanılır.
