# Pterodactyl Windows Egg (QEMU + noVNC + RDP + Tünel)

Bu egg, Pterodactyl sunucusunun içinde **QEMU** ile gerçek bir Windows sanal makinesi çalıştırır.
Windows otomatik kurulur, **RDP (Uzak Masaüstü)** açık gelir, ekran tarayıcıdan **noVNC** ile görülür ve
**bore / ngrok / Cloudflare** ile ücretsiz, herkese açık bir adres alınır.

## Dosyalar

| Dosya | Ne işe yarar |
|---|---|
| `egg-windows-qemu.json` | Panele import edilecek egg |
| `docker/` | Docker imajı (Dockerfile, `winvm` başlatıcı, otomatik kurulum üreticisi) |
| `.github/workflows/docker.yml` | İmajı GitHub'da otomatik derleyip `ghcr.io`'ya yükler |
| `install.sh` | Egg'in kurulum scripti (egg içinde zaten var, okumak için) |
| `wings-kvm/` | KVM hızlandırma için küçük Wings yaması (isteğe bağlı ama **şiddetle önerilir**) |

## Önce bilinmesi gerekenler (önemli)

1. **Hız / KVM:** Pterodactyl Wings, sunuculara normalde `/dev/kvm` vermez. KVM olmadan QEMU yazılımsal
   emülasyonla çalışır: Windows açılır ama **çok yavaştır** (kurulum saatler sürebilir, günlük kullanım zor).
   Rahat kullanım için aşağıdaki **KVM** bölümünü uygulayın. Node'unuz bir VPS ise sağlayıcının
   "nested virtualization" desteği olmalı.
2. **Lisans:** Egg, ISO'yu Microsoft'un resmi sunucularından indirir ama **lisans vermez**. Kalıcı kullanım için
   kendi anahtarınızı girin ya da deneme (eval) sürümlerini kullanın (90/180 gün).
3. **ngrok:** Ücretsiz planda TCP tüneli (RDP) için ngrok hesabınıza **kart eklemeniz** gerekir.
   HTTP (noVNC) için gerekmez. Kart istemeyen RDP için **bore** kullanın (varsayılan).
4. **bore.pub** ücretsiz ve hesapsızdır ama her başlatmada **port numarası değişir**, hız garantisi yoktur.
5. **Kaynak:** Windows 10/11 için en az **4 GB RAM** (sunucu limiti 4608 MB+), **2+ çekirdek**, **60 GB+ disk** önerilir.

## 1) Docker imajını hazırlama

İki yol var, birini seçin.

**A) GitHub ile (önerilen):**
1. GitHub'da yeni bir repo açın, bu klasördeki her şeyi (`.github` dahil) yükleyin.
2. *Actions* sekmesinde "Build Docker image" çalışır ve `ghcr.io/<kullanıcı-adınız>/pterodactyl-windows:latest` oluşur.
3. GitHub > Profil > *Packages* > `pterodactyl-windows` > *Package settings* > **Change visibility → Public**
   (Wings özel imajı çekemez).
4. Egg'deki imaj adı `ghcr.io/20260501001-cyber/pterodactyl-windows:latest` olarak ayarlı. Farklı bir hesap
   kullanırsanız panelde egg'in *Docker Images* alanını düzeltin.

**B) Node üzerinde yerel derleme:**
```bash
cd docker
docker build -t pterodactyl-windows:latest .
```
Sonra panelde egg'in Docker imajını `~pterodactyl-windows:latest` yapın (baştaki `~` Wings'in internetten
çekmeye çalışmamasını sağlar). Birden çok node varsa her node'da derleyin.

## 2) Egg'i içe aktarma

Panel > **Admin > Nests** > (isterseniz yeni bir nest oluşturun) > **Import Egg** > `egg-windows-qemu.json`.

## 3) Sunucu oluşturma

Admin > Servers > Create:
- **Egg:** Windows (QEMU + noVNC + RDP)
- **Memory:** örn. `6144` MB (Windows'a otomatik olarak 512 MB eksiği verilir)
- **Disk:** `VM disk boyutu + ISO (5-7 GB) + 3 GB` → 40 GB disk için en az **50000 MB**
- **CPU:** sınırsız (0) veya en az %200
- **Primary allocation:** noVNC (tarayıcı) portu
- **Ek allocation (isteğe bağlı):** RDP'yi doğrudan açmak istiyorsanız ekleyin ve numarasını `RDP_PORT` değişkenine yazın
- Değişkenler:
  - `VNC_PASSWORD` – noVNC şifresi (4-8 karakter, zorunlu)
  - `WIN_USERNAME` / `WIN_PASSWORD` – Windows'taki yönetici hesabı (RDP ile bununla girilir)
  - `WIN_VERSION` – Hangi Windows indirilsin (tablo aşağıda). Varsayılan `win11`.
  - `WIN_LOCALE` – Dil (`tr-TR`, `en-US` ...). ISO bu dilde indirilir.
  - `WIN_PRODUCT_KEY` – Kendi lisans anahtarınız (isteğe bağlı, etkinleştirme için).
  - `TUNNEL_PROVIDER` – `bore` (varsayılan), `ngrok`, `cloudflared` veya `none`

### Windows sürümleri (otomatik indirme)

ISO, kurulum sırasında **Microsoft'un kendi sunucularından** indirilir. Elle bir şey yüklemenize gerek yok.

| `WIN_VERSION` | Ne kurulur | Lisans | Türkçe |
|---|---|---|---|
| `win11` | Windows 11 Pro (güncel) | Kendi anahtarınız gerekir, yoksa etkinleşmemiş çalışır | ✔ |
| `win10` | Windows 10 Pro 22H2 | Aynı | ✔ |
| `win11-eval` | Windows 11 Enterprise | 90 gün ücretsiz deneme | Genelde ✘ (İngilizce iner) |
| `win11-ltsc-eval` | Windows 11 Enterprise LTSC (hafif, mağazasız) | 90 gün deneme | ✘ |
| `server2025-eval` | Windows Server 2025 (masaüstü deneyimi) | 180 gün deneme | ✘ |
| `server2022-eval` | Windows Server 2022 (masaüstü deneyimi) | 180 gün deneme | ✘ |
| `server2019-eval` | Windows Server 2019 (masaüstü deneyimi) | 180 gün deneme | ✘ |
| `server2025-core` / `server2022-core` / `server2019-core` | Server Core: masaüstü yok, sadece komut satırı/`sconfig` | 180 gün deneme | ✘ |
| `server2012r2-eval` | Windows Server 2012 R2 (masaüstü), eski ve hafif | 180 gün deneme | ✘ |
| `custom` | `WIN_ISO_URL` linkindeki veya SFTP ile yüklediğiniz `windows.iso` | Size bağlı | – |

Notlar:
- `win11` / `win10`'da anahtar boşsa Microsoft'un **genel kurulum anahtarı** kullanılır. Windows kurulur ama
  **etkinleşmez** (masaüstünde filigran olur, kişiselleştirme kısıtlı). Kendi anahtarınızı `WIN_PRODUCT_KEY`'e yazın
  veya kurulumdan sonra Ayarlar > Etkinleştirme'den girin.
- Microsoft bazen **veri merkezi IP'lerinden** `win11`/`win10` indirmesini engelliyor. O zaman egg otomatik olarak
  `win11-eval` indirir (`ISO_FALLBACK=0` ile kapatılır). Değerlendirme Merkezi sürümleri bu engellemeye takılmaz.
- Deneme sürümünün dili İngilizceyse kurulum dili otomatik ayarlanır; bölge/klavye yine Türkçe olur.
  Türkçe arayüz için kurulumdan sonra Ayarlar > Dil'den Türkçe dil paketi ekleyebilirsiniz.
- **Sürüm değiştirmek:** `WIN_VERSION`'ı değiştirin, `WIPE_DISK_ON_REINSTALL=1` yapın, Panel > Settings > **Reinstall**.
  (Eski Windows diski silinir.) Sonra `WIPE_DISK_ON_REINSTALL`'ı tekrar `0` yapın.

## 4) İlk açılış

Sunucuyu başlatın. Konsolda şuna benzer bir blok çıkar:

```
==================== BAGLANTI BILGILERI ====================
 noVNC (tarayici) : http://1.2.3.4:25565/vnc.html
 bore RDP         : bore.pub:41234
 Windows kullanici: user
=============================================================
```

- Tarayıcıdan **noVNC** adresine girip VNC şifresiyle kurulumu canlı izleyin.
- Windows otomatik kurulur (diski siler, hesabı oluşturur, RDP'yi ve güvenlik duvarı kuralını açar, uykuyu kapatır).
  Kurulum birkaç kez yeniden başlar; bu normal.
- Kurulum bitince **Uzak Masaüstü Bağlantısı** (`mstsc`) ile `bore.pub:41234` adresine `WIN_USERNAME` / `WIN_PASSWORD` ile bağlanın.
- Kurulum bitince `ATTACH_ISO` değerini `0` yapabilirsiniz (ISO'yu silip disk alanı da kazanabilirsiniz).

## Hazır imaj ile kurulum (KVM yoksa en hızlı yol)

KVM olmayan bir node'da Windows'u ISO'dan kurmak saatler sürer. Bunun yerine Windows bir kez **GitHub'ın KVM'li
sunucularında** (dakikalar içinde) kurulur, hazır disk olarak saklanır ve egg bu diski indirir.

1. **İmajı derletin:** GitHub'da repo > **Actions** > **Build prebuilt Windows image** > **Run workflow** >
   sürümü seçin (örn. `server2012r2-eval`). Yaklaşık 30-60 dakika sürer. Bitince çalıştırmanın altında
   `windows-<sürüm>` adlı bir çıktı görürsünüz. Çıktı 90 gün saklanır; süresi dolunca iş akışını tekrar çalıştırın.
2. **Token oluşturun:** [github.com/settings/personal-access-tokens/new](https://github.com/settings/personal-access-tokens/new)
   > *Repository access: Only select repositories* > `pterodactyl-windows-egg` > *Permissions* > **Actions: Read-only** > Generate.
3. **Panelde (admin):** sunucunun Startup ayarlarında `INSTALL_MODE=prebuilt`, `WIN_VERSION=server2012r2-eval`
   (derlettiğiniz sürüm) ve `PREBUILT_TOKEN=<token>` yapın. Ardından `WIPE_DISK_ON_REINSTALL=1` yapıp **Reinstall** deyin.
   Sunucunun disk limiti en az **60 GB** olsun (indirilen ~4,5 GB'lık arşiv açılırken geçici olarak iki kat yer kaplar).
4. Sunucuyu başlatın. Windows doğrudan açılır. İlk açılışta `WIN_USERNAME` / `WIN_PASSWORD` Windows içinde otomatik
   ayarlanır (1-2 dakika sürebilir). Şifre imajın içine gömülmez; her sunucu kendi şifresini kullanır.
   Paneldeki şifreyi daha sonra değiştirip sunucuyu yeniden başlatırsanız Windows şifresi de güncellenir.

Neden gizli? Hazır imaj Microsoft yazılımının bir kopyasıdır. Herkese açık yayınlamak lisans şartlarına aykırı olur.
Bu yüzden imaj herkese açık bir dosya olarak değil, sadece sizin token'ınızla indirilebilen bir GitHub Actions çıktısı olarak saklanır.

Deneme süresi: Değerlendirme sürümlerinin 180 günlük süresi imajın **kurulduğu gün** başlar. Süre azaldığında iş akışını
tekrar çalıştırıp yeni imajla yeniden kurabilirsiniz.

## KVM yoksa (VPS'lerde sık görülür)

`ls /dev/kvm` hata veriyor ve `egrep -c '(vmx|svm)' /proc/cpuinfo` sonucu `0` ise node'unuzda KVM yok. Egg yine çalışır
ama işlemci tamamen yazılımla taklit edilir. Bu yüzden Windows, KVM'li bir sunucuya göre **birkaç kat ile onlarca kat arası daha yavaş** çalışır.
Egg bu durumda otomatik olarak şunları yapar:

- QEMU'yu çok çekirdekli yazılım modunda çalıştırır (`tcg,thread=multi`). Sunucuya ne kadar çekirdek verirseniz o kadar iyi.
- Eski Windows'larda daha uyumlu bir CPU modeli seçer (`Westmere`). Windows 11 ve Server 2025 için `max` kullanır.
- Standart SATA disk ve e1000 ağ kartı kullanır. `VIRTIO=1` ile virtio sürücüleri denenebilir ama testlerde Windows
  kurulumu virtio diskini göremedi; bu yüzden varsayılan olarak kapalı.
- Windows'u hafifletir (`OPTIMIZE=1`): arama dizini, SysMain, telemetri, animasyonlar, saydamlık ve zamanlanmış
  birleştirme kapanır, yüksek performans güç planı açılır.
- QEMU'ya 1 GB çeviri önbelleği verir (`TCG_TB_SIZE`) ve bunu RAM hesabından otomatik düşer.
- **Kurulum aşamasında** diski hızlı ama güvensiz modda (`cache=unsafe`) kullanır. Kurulum bitince Windows kendini
  kapatır, egg bunu algılar ve VM'i normal (güvenli) disk moduyla otomatik yeniden açar. Bu sırada sunucuyu durdurmayın.

**Öneriler (en hafiften ağıra):**
1. `server2022-core` / `server2019-core`: Masaüstü yok, en hızlısı. Sadece komut satırı ve PowerShell gerekiyorsa.
2. `server2012r2-eval`: Masaüstü olan en hafif seçenek, KVM'siz kullanıma en uygunu.
3. `win11-ltsc-eval`: Mağaza ve gereksiz uygulamalar olmayan Windows 11.
4. `server2022-eval`: Normal masaüstü, Windows 10 kadar ağır.

En az 4 çekirdek ve 4-6 GB RAM verin. İlk kurulum KVM'siz **1-3 saat** sürebilir. noVNC'den izleyin, sunucuyu kapatmayın.
`DISABLE_DEFENDER=1` ciddi hız kazandırır ama RDP internete açıkken güvenlik riskidir.

> ⚠️ **Windows Server 2012 R2'nin desteği Ekim 2023'te bitti.** Artık güvenlik güncellemesi almıyor. RDP'yi bore/ngrok ile
> internete açıyorsanız **uzun ve güçlü bir şifre** kullanın, mümkünse `TUNNEL_TARGET=novnc` ile sadece noVNC açın
> ve önemli veri tutmayın. 

## Tünel seçenekleri

| Sağlayıcı | Hesap | RDP | noVNC | Not |
|---|---|---|---|---|
| `bore` | Gerekmez | ✔ | ✔ (http) | Ücretsiz, adres her açılışta değişir |
| `ngrok` | Gerekir (`NGROK_AUTHTOKEN`) | ✔ (kart doğrulaması şart) | ✔ (https) | `TUNNEL_TARGET=both` ikisini birden açar |
| `cloudflared` (token yok) | Gerekmez | ✘ | ✔ (https, trycloudflare.com) | Sadece web ekranı |
| `cloudflared` (`CLOUDFLARE_TOKEN`) | Cloudflare hesabı + alan adı | Zero Trust ayarına bağlı | ✔ | Kalıcı adres; hedefleri Cloudflare panelinden `localhost:<port>` olarak tanımlayın |
| `none` | – | Ek port ile | Ana port ile | Sunucu IP'si zaten açıksa tünel gerekmez |

`TUNNEL_TARGET`: `rdp`, `novnc` veya `both`. Cloudflare hızlı tünelde RDP desteklenmez.
Cloudflare token modunda hedef portlar: noVNC = sunucunun ana portu, RDP = `RDP_PORT` (0 ise `13389`).

## Şifre değiştirmek

Windows içinde `C:\ptero\firstboot.ps1` her açılışta çalışır. Paneldeki `WIN_USERNAME` / `WIN_PASSWORD` değişirse
sunucuyu yeniden başlatmanız yeterli; kullanıcı oluşturulur ya da şifresi güncellenir, RDP açık tutulur ve disk
büyütüldüyse C: sürücüsü otomatik genişletilir. Günlük: `C:\ptero\firstboot.log`.

## Konsol komutları

| Komut | Açıklama |
|---|---|
| `stop` | Windows'u düzgün kapatır (paneldeki **Stop** düğmesi de bunu yapar) |
| `kill` | VM'i anında kapatır (kayıp olabilir) |
| `reboot` | VM'i yeniden başlatır |
| `address` | Bağlantı adreslerini tekrar gösterir |
| `status` | VM durumunu gösterir |

## KVM (donanım hızlandırma)

1. Node'da kontrol: `ls -l /dev/kvm` dosyası olmalı ve `egrep -c '(vmx|svm)' /proc/cpuinfo` 0'dan büyük olmalı.
   Yoksa BIOS'tan sanallaştırmayı açın veya VPS sağlayıcınızdan nested virtualization isteyin.
2. `wings-kvm/README.md` içindeki adımlarla Wings'i yamayla derleyip kurun.
   Yama sadece `PTERO_KVM=1` olan sunuculara `/dev/kvm` verir; diğer sunucular etkilenmez.
3. Admin panelinden sunucunun **Startup** ayarında `PTERO_KVM` değerini `1` yapın
   (kullanıcılar değiştiremez, sadece admin).
4. Sunucuyu yeniden başlatın. Konsolda `KVM aktif` yazmalı.

## Sorun giderme

- **"VNC_PASSWORD bos"** → değişkeni doldurun.
- **"Microsoft'tan link alınamadı"** → Biraz sonra Reinstall deneyin, `win11-eval` / `server2022-eval` seçin
  veya `WIN_VERSION=custom` ile kendi linkinizi verin.
- **Kurulum dil hatası verdi (custom ISO)** → `WIN_LOCALE`'yi ISO'nun diliyle aynı yapın, sonra `disk.qcow2` ve `unattend.iso`'yu
  silip yeniden başlatın (veya `WIPE_DISK_ON_REINSTALL=1` ile Reinstall).
- **Elle kurmak istiyorum** → `UNATTENDED=0`, `disk.qcow2` ve `unattend.iso`'yu silin, noVNC'den kurun.
  RDP'yi kendiniz açmanız gerekir (Ayarlar > Sistem > Uzak Masaüstü).
- **Sunucu "out of memory" ile kapanıyor** → `VM_RAM`'i düşürün veya sunucu RAM limitini artırın.
- **Disk doldu** → Sunucu disk limiti `disk.qcow2` + ISO'yu karşılamalı. `VM_DISK_SIZE` artırılırsa disk büyür;
  Windows içinde Disk Yönetimi > C: > Birimi Genişlet yapın.
- Günlükler: `logs/qemu.log`, `logs/tunnel*.log`, `logs/novnc.log`.

## Güvenlik

- RDP bore/ngrok ile **internete açılır**; güçlü bir `WIN_PASSWORD` kullanın, Windows güncellemelerini açık tutun.
- Otomatik kurulum dosyası (`unattend.iso`) şifreyi düz metin içerir; kurulumdan sonra silebilirsiniz.
  Şifreyi kurulumdan sonra Windows içinden değiştirmeniz önerilir.
- KVM yaması sadece güvendiğiniz sunuculara `PTERO_KVM=1` vererek kullanılmalı.

## Test durumu

Docker imajı derlendi; Pterodactyl'e benzer kısıtlı bir konteynerde (salt okunur kök dosya sistemi, 988 kullanıcısı)
QEMU'nun açıldığı, noVNC'nin yanıt verdiği, `status` / `stop` / `kill` komutlarının çalıştığı ve otomatik kurulum
XML'inin geçerli oluştuğu doğrulandı. Sürüm seçimi Microsoft'un gerçek Değerlendirme Merkezi sayfalarıyla
(link listesi) ve taklit yönlendirmelerle (dil/mimari seçimi) test edildi. ngrok yapılandırması `ngrok config check` ile doğrulandı, Wings yaması v1.13.6
üzerinde derlendi. Bu ortamın ağı Microsoft'un indirme sunucularına izin vermediği için gerçek ISO indirme, uçtan uca kurulum ve tünellerin internete açılması bu ortamda
denenemedi; ilk denemede konsol çıktısını paylaşırsanız birlikte düzeltiriz.
