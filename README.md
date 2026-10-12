# MacAsistan

Mac'te yaşayan, çalışmalarını gözlemleyip öğrenen, soru soran, hatırlatan ve onayınla aksiyon alan çalışma arkadaşı.

## Parçalar

| Parça | Ne yapar |
|---|---|
| **Menü çubuğu** (`App/UI/PanelView`) | Şu an ne yaptığın, bekleyen sorular, yapılacaklar, hızlı soru kutusu |
| **Ana pencere** (`App/UI/MainView`) | Şimdi · Sorular · Sohbet · Yapılacaklar · Ben (kendini tanıtma + ayarlar) |
| **Masaüstü widget'ı** (`Widget/`) | Şu anki etkinlik, Claude Code durumu, asistan notu, yapılacaklar; **Konuş** ve **Sorular** butonları |
| **Gözlemciler** (`App/Observers`) | Öndeki uygulama + pencere başlığı (WhatsApp hariç), `~/Desktop/Projeler` dosya/commit değişiklikleri, Claude Code hook'ları, Apple Mail (10 dk'da bir, yalnız okuma, Mail açıksa) |
| **Proje bekçisi** (`App/Observers/GitBekci`) | 3 saatte bir: git'e girmiş/korumasız gizli dosyalar, push edilmemiş commit'ler; aktif projelerde commit edilmemiş iş, uzak depo/git yokluğu → öneri kartı |
| **Brifingler** (`App/Brain/Brifing`) | Günün ilk etkinliğinde günaydın brifingi; projeye 24+ saat sonra dönünce "nerede kalmıştın" notu |
| **Hızlı soru** (`App/UI/HizliPanel`) | ⌥Space ile her yerden açılan Spotlight benzeri panel (ana sohbeti kullanır) |
| **Beyin** (`App/Brain`) | `claude -p` (headless). Periyodik düşünme (varsayılan 45 dk, Sonnet) + sohbet (Opus, yalnız okuma araçları) |
| **Hafıza** | `~/.macasistan/` — `olaylar.sqlite` (ham olaylar), `hafiza/ben.md`, `ogrenilenler.md`, `cevaplar.md`, `gunluk/` |

## Kurulum

```bash
./scripts/install-hooks.sh   # Claude Code hook'larını ~/.claude/settings.json'a ekler (yedek alır)
./scripts/build.sh           # xcodegen + xcodebuild, ~/Applications/MacAsistan.app olarak kurar ve başlatır
```

İlk açılışta:
1. **Erişilebilirlik izni** (pencere başlıkları için): Ana pencere → Şimdi → "İzin ver" ya da Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik.
2. **Bildirim izni**: sorulduğunda izin ver.
3. **Mail (Otomasyon) izni**: ilk taramada macOS sorar; reddedildiyse Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon → MacAsistan → Mail.
4. **Widget**: masaüstünde sağ tık → "Widget'ları Düzenle" → MacAsistan.

## Kurallar

- Asistan hiçbir aksiyonu kendisi yapmaz; öneri kartı oluşturur. Onaylanan Claude Code işleri görünür bir Terminal penceresinde başlar.
- Asistanın kendi `claude -p` çağrıları kullanıcı ayarlarını/hook'larını yüklemez (`--setting-sources ""`) ve `MACASISTAN_BRAIN=1` ile işaretlenir; böylece kendini gözlemlemez.
- Sorular bir sonraki uygulama geçişinde bildirilir (odak bozulmasın diye). Günlük soru limiti ayarlardan.

## URL şeması

`macasistan://sohbet` · `sorular` · `gorevler` · `ben` · `simdi` · `dusun` (hemen düşün) · `brifing` · `bekci` · `donus/<Proje>` · `sor` (hızlı panel)

Sohbet ve kart konuşmalarında asistan yalnız `~/.macasistan/bin/proje-durumu.sh <Proje>` (salt okunur git özeti) komutunu çalıştırabilir; diğer kabuk komutları `--allowedTools` ile engellidir.
