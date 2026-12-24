# MacGlance

Menü çubuğunda yaşayan, küçük ve hafif bir macOS sistem izleyicisi. İşlemci, bellek ve disk
durumunu canlı gösterir; isterseniz masaüstünde de küçük bir panel olarak durur.
Arayüz Türkçedir. Dış bağımlılık yoktur (Swift Package, SwiftUI + AppKit).

## Ne yapar

- Menü çubuğu: işlemci ve bellek yüzdesi (isteğe bağlı disk). Yük yükselince turuncu/kırmızıya döner.
- Tıklayınca panel: işlemci grafiği, bellek (kullanılan/toplam, baskı, takas), her diskin doluluğu,
  toplam okuma/yazma hızı ve en çok kaynak kullanan 5 işlem.
- İşlem listesi uygulamaya göre toplanır: bir uygulamanın tüm alt süreçleri (ör. Chrome yardımcıları,
  Docker sanal makinesi) tek satırda, uygulama adı ve simgesiyle görünür; satırın üzerinde bekleyince en
  yüksek 3 süreç görülür. Terminal/IDE içinden başlatılan süreçler sorumlu uygulamanın altında toplanır.
- Masaüstü paneli (varsayılan kapalı): masaüstü simgelerinin üstünde, pencerelerin altında,
  tüm Space'lerde görünür; sürüklenebilir, konumu hatırlanır.
- "Oturum açılınca başlat" (varsayılan kapalı).

İşlem gruplaması sistemin "sorumlu süreç" bilgisini (`responsibility_get_pid_responsible_for_pid`, belgesiz bir işlev)
kullanır; bulunamazsa süreçler kendi adıyla listelenir.

Başka kullanıcıya ya da root'a ait süreçlerde (WindowServer gibi) `proc_pid_rusage` okunamadığından bellek değeri,
işlem listesi görünürken en fazla dakikada bir çalışan `top -l 1 -stats pid,mem` çıktısından alınır; değer yoksa RSS'e düşülür.

Ölçümler Etkinlik Monitörü ile aynı tanımları kullanır: kullanılan bellek = uygulama + sabit +
sıkıştırılmış; işlem CPU'su tek çekirdek = %100.

## Gereksinimler

macOS 14 veya üstü, Xcode komut satırı araçları (Swift 5.9+).

## Derleme

```sh
./build.sh
```

`dist/MacGlance.app` oluşur (LSUIElement, ad-hoc imzalı). Çalıştırmak için:

```sh
open dist/MacGlance.app
```

## Kurulum

Uygulama paketini istediğiniz yere kopyalayın (ör. `/Applications`). Otomatik kurulum yapılmaz.
Ad-hoc imzalı olduğu için başka bir Mac'e taşırsanız ilk açılışta Gatekeeper onayı gerekebilir.

## Doğrulama kipleri

```sh
dist/MacGlance.app/Contents/MacOS/MacGlance --dump               # tüm ölçümler JSON (iki örnek arası 1 sn)
dist/MacGlance.app/Contents/MacOS/MacGlance --snapshot <dizin>   # popover ve masaüstü paneli PNG (açık/koyu)
```

## Lisans

MIT, bkz. `LICENSE`.
