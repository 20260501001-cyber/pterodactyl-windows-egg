#!/bin/bash
# Pterodactyl install script: downloads a Windows ISO from Microsoft's official
# servers (or a custom URL) into the server folder.
# Runs in ghcr.io/pterodactyl/installers:debian as root, server files at /mnt/server.
#
# WIN_VERSION:
#   win11            Windows 11 (consumer ISO, microsoft.com/software-download)
#   win10            Windows 10 22H2 (consumer ISO)
#   win11-eval       Windows 11 Enterprise, 90 day evaluation (Evaluation Center)
#   win11-ltsc-eval  Windows 11 Enterprise LTSC, 90 day evaluation
#   server2025-eval  Windows Server 2025, 180 day evaluation
#   server2022-eval  Windows Server 2022, 180 day evaluation
#   server2019-eval  Windows Server 2019, 180 day evaluation
#   server20XX-core  Same Server ISO, installed without desktop (Server Core, lighter)
#   server2012r2-eval Windows Server 2012 R2, 180 day evaluation (end of life, no security updates)
#   custom           WIN_ISO_URL, or an ISO you upload yourself
set -u

# ---------- tools: curl, jq, unzip (works on Debian/Ubuntu/Alpine installer images) ----------
need() { command -v "$1" >/dev/null 2>&1; }
if ! need curl || ! need jq || ! need unzip; then
  if need apt-get; then
    (apt-get update -qq && apt-get install -y -qq curl ca-certificates jq unzip) >/tmp/pkg.log 2>&1 || true
  elif need apk; then
    apk add --no-cache curl ca-certificates jq unzip >/tmp/pkg.log 2>&1 || true
  elif need dnf; then
    dnf install -y -q curl jq unzip >/tmp/pkg.log 2>&1 || true
  fi
fi
if ! need jq && need curl; then   # last resort: official static jq binary
  mkdir -p /tmp/bin && curl -fsSL -o /tmp/bin/jq https://github.com/jqlang/jq/releases/latest/download/jq-linux-amd64 \
    && chmod +x /tmp/bin/jq && export PATH="/tmp/bin:$PATH"
fi
need curl || { echo "[install] HATA: curl yok ve kurulamadi."; exit 1; }
need jq   || { echo "[install] HATA: jq yok ve kurulamadi."; exit 1; }
unzip_to() { # unzip_to <zip> <dir>
  if need unzip; then unzip -o -q "$1" -d "$2"
  elif need python3; then python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"
  elif need busybox; then mkdir -p "$2" && busybox unzip -o -q "$1" -d "$2"
  else echo "[install] HATA: unzip yok."; return 1; fi
}

mkdir -p /mnt/server && cd /mnt/server || exit 1
mkdir -p logs tmp

ISO="${WIN_ISO:-windows.iso}"
VERSION="$(echo "${WIN_VERSION:-win11}" | tr 'A-Z' 'a-z')"
LANG_ID="$(echo "${WIN_LOCALE:-en-US}" | tr 'A-Z' 'a-z')"
FALLBACK="${ISO_FALLBACK:-1}"
AGENT="Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0"
ISO_URL=""; ISO_LANG=""; ISO_INDEX=""; ISO_KEY=""

say()  { echo "[install] $*"; }
fail() { echo "[install] HATA: $*"; }
req()  { curl -sSf --retry 3 --max-time 60 -A "$AGENT" "$@"; }

# ---------- language helpers ----------
consumer_lang_name() { # tr-tr -> "Turkish" (names used by Microsoft's download page)
  case "$1" in
    tr*) echo "Turkish";;            en-gb) echo "English International";;
    en*) echo "English (United States)";;
    de*) echo "German";;             fr-ca) echo "French Canadian";;
    fr*) echo "French";;             es-mx) echo "Spanish (Mexico)";;
    es*) echo "Spanish";;            it*) echo "Italian";;
    ru*) echo "Russian";;            pt-br) echo "Brazilian Portuguese";;
    pt*) echo "Portuguese";;         nl*) echo "Dutch";;
    pl*) echo "Polish";;             ar*) echo "Arabic";;
    ja*) echo "Japanese";;           ko*) echo "Korean";;
    zh-tw) echo "Chinese (Traditional)";;  zh*) echo "Chinese (Simplified)";;
    uk*) echo "Ukrainian";;          *) echo "English (United States)";;
  esac
}
consumer_lang_tag() { # "Turkish" -> tr-TR (used for the unattended setup UI language)
  case "$1" in
    "Turkish") echo tr-TR;; "English International") echo en-GB;;
    "German") echo de-DE;; "French Canadian") echo fr-CA;; "French") echo fr-FR;;
    "Spanish (Mexico)") echo es-MX;; "Spanish") echo es-ES;; "Italian") echo it-IT;;
    "Russian") echo ru-RU;; "Brazilian Portuguese") echo pt-BR;; "Portuguese") echo pt-PT;;
    "Dutch") echo nl-NL;; "Polish") echo pl-PL;; "Arabic") echo ar-SA;;
    "Japanese") echo ja-JP;; "Korean") echo ko-KR;; "Chinese (Traditional)") echo zh-TW;;
    "Chinese (Simplified)") echo zh-CN;; "Ukrainian") echo uk-UA;; *) echo en-US;;
  esac
}

# ---------- Windows 10 / 11 consumer ISO (official Microsoft download API) ----------
get_consumer() {
  local product_id="$1" page="$2" lname="$3"
  local profile="606624d44113" org="y6jn8c31" inst="560dc9f3-1aa5-4a2f-b63c-9e18f8d0e175"
  local session ov token ticks sku_json sku link_json
  session=$(cat /proc/sys/kernel/random/uuid)

  # Session registration + anti-abuse challenge required by Microsoft before links are issued.
  req -o /dev/null "https://vlscppe.microsoft.com/tags?org_id=${org}&session_id=${session}" || return 1
  ov=$(req "https://ov-df.microsoft.com/mdt.js?instanceId=${inst}&PageId=si&session_id=${session}") || return 1
  [[ $ov =~ [\?\&]w=([A-Fa-f0-9]+) ]] && token="${BASH_REMATCH[1]}" || return 1
  [[ $ov =~ rticks=\"\+?([0-9]+) ]] && ticks="${BASH_REMATCH[1]}" || return 1
  sleep 0.3
  req -o /dev/null "https://ov-df.microsoft.com/?session_id=${session}&CustomerId=${inst}&PageId=si&w=${token}&mdt=$(date +%s%3N)&rticks=${ticks}" || return 1

  sku_json=$(req --referer "$page" "https://www.microsoft.com/software-download-connector/api/getskuinformationbyproductedition?profile=${profile}&ProductEditionId=${product_id}&SKU=undefined&friendlyFileName=undefined&Locale=en-US&sessionID=${session}") || return 1
  sku=$(echo "$sku_json" | jq -r --arg L "$lname" 'first(.Skus[]? | select(.Language==$L) | .Id) // empty' 2>/dev/null)
  if [ -z "$sku" ]; then
    fail "'$lname' dili icin indirme bulunamadi, English (United States) deneniyor."
    lname="English (United States)"
    sku=$(echo "$sku_json" | jq -r --arg L "$lname" 'first(.Skus[]? | select(.Language==$L) | .Id) // empty' 2>/dev/null)
    [ -z "$sku" ] && return 1
  fi

  link_json=$(req --referer "$page" "https://www.microsoft.com/software-download-connector/api/GetProductDownloadLinksBySku?profile=${profile}&ProductEditionId=undefined&SKU=${sku}&friendlyFileName=undefined&Locale=en-US&sessionID=${session}") || return 1
  if echo "$link_json" | grep -q "Sentinel marked this request as rejected\|unable to complete your request"; then
    fail "Microsoft bu sunucunun IP adresinden otomatik indirmeyi engelledi (veri merkezi IP'lerinde sik olur)."
    return 1
  fi
  ISO_URL=$(echo "$link_json" | jq -r 'first(.ProductDownloadOptions[]? | select(.DownloadType==1) | .Uri) // empty' 2>/dev/null)
  [ -z "$ISO_URL" ] && return 1
  ISO_LANG=$(consumer_lang_tag "$lname")
  return 0
}

# ---------- Evaluation Center ISOs ----------
get_eval() {
  local slug="$1" want="$2" lang="$3"   # want: regex the final ISO file name must match
  local page links l target cands=()
  page=$(req -L "https://www.microsoft.com/en-us/evalcenter/download-${slug}") || return 1
  page=$(printf '%s' "$page" | sed 's/&amp;/\&/g')
  links=$(echo "$page" | grep -Eio "https://go\.microsoft\.com/fwlink(/p)?/\?[^\"'<>[:space:]]+" | grep -i "culture=" | awk '!s[$0]++')
  [ -z "$links" ] && return 1
  say "Microsoft Degerlendirme Merkezi linkleri kontrol ediliyor..."
  while read -r l; do
    target=$(curl -sS -o /dev/null -I -L --max-time 30 -A "$AGENT" -w '%{url_effective}' "$l" 2>/dev/null)
    [[ "${target,,}" =~ \.iso(\?|$) ]] || continue
    echo "$target" | grep -Eiq "$want" || continue
    echo "$target" | grep -iq "arm64\|a64fre" && continue
    cands+=("$target")
  done <<< "$links"
  [ ${#cands[@]} -eq 0 ] && return 1
  for t in "${cands[@]}"; do   # requested language first, then English (US), then anything
    echo "$t" | grep -iq "_${lang}\.iso\|_${lang}_" && { ISO_URL="$t"; break; }
  done
  if [ -z "$ISO_URL" ]; then
    [ "$lang" != "en-us" ] && say "Bu surum '$lang' dilinde yok, Ingilizce (en-US) indiriliyor."
    for t in "${cands[@]}"; do echo "$t" | grep -iq "en-us" && { ISO_URL="$t"; break; }; done
  fi
  [ -z "$ISO_URL" ] && ISO_URL="${cands[0]}"
  ISO_LANG=$(echo "${ISO_URL%%\?*}" | grep -Eio '_[a-z]{2}-[a-z]{2}(_|\.iso)' | head -1 | tr -d '_' | sed 's/\.iso$//I')
  if [ -n "$ISO_LANG" ]; then ISO_LANG="$(echo "${ISO_LANG%%-*}" | tr 'A-Z' 'a-z')-$(echo "${ISO_LANG#*-}" | tr 'a-z' 'A-Z')"; else ISO_LANG="en-US"; fi
  return 0
}

resolve() {
  case "$1" in
    win11)
      ISO_INDEX=6; ISO_KEY="VK7JG-NPHTM-C97JM-9MPGT-3V66T"   # Pro, Microsoft generic install key (does not activate)
      get_consumer 3321 "https://www.microsoft.com/en-us/software-download/windows11" "$(consumer_lang_name "$LANG_ID")" ;;
    win10)
      ISO_INDEX=6; ISO_KEY="VK7JG-NPHTM-C97JM-9MPGT-3V66T"
      get_consumer 2618 "https://www.microsoft.com/en-us/software-download/windows10ISO" "$(consumer_lang_name "$LANG_ID")" ;;
    win11-eval)      ISO_INDEX=1; get_eval windows-11-enterprise 'CLIENTENTERPRISEEVAL' "$LANG_ID" ;;
    win11-ltsc-eval) ISO_INDEX=1; get_eval windows-11-enterprise 'CLIENT_LTSC_EVAL' "$LANG_ID" ;;
    server2025-eval) ISO_INDEX=2; get_eval windows-server-2025 'SERVER' "$LANG_ID" ;;
    server2022-eval) ISO_INDEX=2; get_eval windows-server-2022 'SERVER' "$LANG_ID" ;;
    server2019-eval) ISO_INDEX=2; get_eval windows-server-2019 'SERVER' "$LANG_ID" ;;
    server2025-core) ISO_INDEX=1; get_eval windows-server-2025 'SERVER' "$LANG_ID" ;;
    server2022-core) ISO_INDEX=1; get_eval windows-server-2022 'SERVER' "$LANG_ID" ;;
    server2019-core) ISO_INDEX=1; get_eval windows-server-2019 'SERVER' "$LANG_ID" ;;
    server2012r2-eval) ISO_INDEX=2; get_eval windows-server-2012-r2 'SERVER' "$LANG_ID" ;;
    *) return 1 ;;
  esac
}

# ---------- prebuilt disk image (built with KVM on GitHub Actions) ----------
get_prebuilt() {
  local repo="${PREBUILT_REPO:-20260501001-cyber/pterodactyl-windows-egg}" name="windows-${VERSION}"
  local disk="${DISK_FILE:-disk.qcow2}" api art url
  if [ -f "$disk" ] && [ "${WIPE_DISK_ON_REINSTALL:-0}" != "1" ]; then
    say "$disk zaten var, hazir imaj indirilmedi (yeniden kurmak icin WIPE_DISK_ON_REINSTALL=1)."; return 0
  fi
  if [ -z "${PREBUILT_TOKEN:-}" ]; then
    fail "INSTALL_MODE=prebuilt icin PREBUILT_TOKEN (GitHub token, Actions: read) gerekli."; return 1
  fi
  api=(-H "Authorization: Bearer ${PREBUILT_TOKEN}" -H "Accept: application/vnd.github+json")
  art=$(curl -sSf "${api[@]}" "https://api.github.com/repos/${repo}/actions/artifacts?name=${name}&per_page=10") || { fail "GitHub API'ye erisilemedi (token/repo kontrol edin)."; return 1; }
  url=$(echo "$art" | jq -r '[.artifacts[] | select(.expired==false)][0].archive_download_url // empty')
  if [ -z "$url" ]; then
    fail "'${name}' hazir imaji bulunamadi veya suresi dolmus. GitHub'da Actions > 'Build prebuilt Windows image' is akisini ${VERSION} icin calistirin."; return 1
  fi
  SIZE_MB=$(echo "$art" | jq -r '[.artifacts[] | select(.expired==false)][0].size_in_bytes / 1048576 | floor')
  say "Hazir Windows imaji indiriliyor ($name, ${SIZE_MB} MB)..."
  rm -f prebuilt.zip
  # GitHub answers with a short-lived signed storage URL: resolve it, download without the token,
  # resume with a fresh URL if the connection drops or stalls.
  local ok=0 n blob
  for n in 1 2 3 4 5 6; do
    blob=$(curl -sS -o /dev/null -w '%{redirect_url}' "${api[@]}" "$url")
    if [ -z "$blob" ]; then fail "Indirme linki alinamadi (token yetkisi: Actions Read-only olmali)."; sleep 5; continue; fi
    curl -sSfL -C - --connect-timeout 30 --speed-limit 102400 --speed-time 120 -o prebuilt.zip "$blob" &
    local cp=$! rc
    while kill -0 $cp 2>/dev/null; do
      sleep 15
      say "  indirildi: $(( $(stat -c %s prebuilt.zip 2>/dev/null || echo 0) / 1048576 )) / ${SIZE_MB} MB"
    done
    wait $cp; rc=$?
    if [ $rc = 0 ]; then ok=1; break; fi
    say "Indirme kesildi, kaldigi yerden devam ediliyor (deneme $n/6)..."; sleep 5
  done
  [ $ok = 1 ] || { fail "Indirme basarisiz."; rm -f prebuilt.zip; return 1; }
  say "Indirme tamam ($(( $(stat -c %s prebuilt.zip) / 1048576 )) MB), arsiv aciliyor..."
  rm -f "$disk" unattend.iso .install-phase
  unzip_to prebuilt.zip prebuilt.tmp && rm -f prebuilt.zip || { fail "Arsiv acilamadi (disk alani yetmiyor olabilir)."; rm -rf prebuilt.zip prebuilt.tmp; return 1; }
  mv -f prebuilt.tmp/disk.qcow2 "$disk"
  cp -f prebuilt.tmp/iso-info .iso-info 2>/dev/null
  if [ -f prebuilt.tmp/disk-bus ]; then cp -f prebuilt.tmp/disk-bus .disk-bus; else echo ahci > .disk-bus; fi
  rm -rf prebuilt.tmp
  touch .prebuilt .installed
  say "Hazir imaj kuruldu. Ilk acilista kullanici adi/sifre paneldeki degiskenlerden ayarlanir."
}

# ---------- main ----------
if [ "${INSTALL_MODE:-iso}" = "prebuilt" ]; then
  get_prebuilt || exit 1
  chown -R "$(stat -c %u:%g /mnt/server)" /mnt/server 2>/dev/null
  say "Tamamlandi. Sunucuyu baslatin."
  exit 0
fi
rm -f .prebuilt
WANT_ID="${VERSION}|${WIN_ISO_URL:-}|${LANG_ID}"
if [ -f "$ISO" ] && [ "$(cat .iso-source 2>/dev/null)" = "$WANT_ID" ] && [ "${FORCE_REDOWNLOAD:-0}" != "1" ]; then
  say "$ISO zaten indirilmis ($VERSION), atlandi. (FORCE_REDOWNLOAD=1 ile yeniden indirilir)"
else
  if [ "$VERSION" = "custom" ]; then
    if [ -n "${WIN_ISO_URL:-}" ]; then
      ISO_URL="$WIN_ISO_URL"
    else
      say "WIN_VERSION=custom ve WIN_ISO_URL bos: ISO'yu SFTP/Dosya Yoneticisi ile '$ISO' adiyla yukleyin."
    fi
  else
    say "Surum: $VERSION  Dil: $LANG_ID  -> Microsoft'tan indirme linki aliniyor..."
    if ! resolve "$VERSION"; then
      fail "$VERSION icin Microsoft'tan link alinamadi."
      if [ "$FALLBACK" = "1" ] && [[ "$VERSION" == win1? ]]; then
        say "Yedek olarak Windows 11 Enterprise degerlendirme surumu (90 gun) indiriliyor (ISO_FALLBACK=0 ile kapatilir)."
        VERSION=win11-eval; ISO_URL=""; ISO_KEY=""
        resolve win11-eval || { fail "Yedek indirme de basarisiz. WIN_VERSION=custom ve WIN_ISO_URL kullanin."; exit 1; }
      else
        fail "WIN_VERSION=custom yapip WIN_ISO_URL'ye kendi linkinizi yazin veya ISO'yu SFTP ile yukleyin."; exit 1
      fi
    fi
  fi

  if [ -n "$ISO_URL" ]; then
    rm -f .iso-info .iso-source
    say "Indiriliyor: ${ISO_URL%%\?*}"
    rm -f "$ISO.part"
    if ! curl -fL --retry 5 --retry-delay 5 -A "$AGENT" -o "$ISO.part" "$ISO_URL"; then
      fail "Indirme basarisiz."; rm -f "$ISO.part"; exit 1
    fi
    mv -f "$ISO.part" "$ISO"
    SIZE=$(stat -c %s "$ISO")
    if [ "$SIZE" -lt 100000000 ]; then
      fail "Indirilen dosya cok kucuk ($SIZE bayt). Link gecersiz veya suresi dolmus olabilir."; rm -f "$ISO"; exit 1
    fi
    say "ISO hazir ($((SIZE/1024/1024)) MB)."
    echo "$WANT_ID" > .iso-source
    # Hints for the unattended setup (setup UI language must match the ISO).
    { echo "ISO_LANG=${ISO_LANG}"; echo "ISO_INDEX=${ISO_INDEX}"; echo "ISO_KEY=${ISO_KEY}"; echo "ISO_VERSION=${VERSION}"; } > .iso-info
  fi
fi

# ---------- virtio drivers (faster disk + network, important without KVM) ----------
if [ "${VIRTIO:-0}" = "1" ]; then
  IV=$(sed -n 's/^ISO_VERSION=//p' .iso-info 2>/dev/null)
  if [ "$IV" = "server2012r2-eval" ] || [ "${VIRTIO_OS:-}" = "2k12R2" ]; then
    VURL="https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/archive-virtio/virtio-win-0.1.240-1/virtio-win-0.1.240.iso"
  else
    VURL="https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso"
  fi
  if [ -f virtio-win.iso ] && [ "$(cat .virtio-source 2>/dev/null)" = "$VURL" ]; then
    say "virtio-win.iso zaten var."
  else
    say "virtio suruculeri indiriliyor (hizli disk/ag icin)..."
    if curl -fL --retry 5 --retry-delay 5 -o virtio-win.iso.part "$VURL"; then
      mv -f virtio-win.iso.part virtio-win.iso; echo "$VURL" > .virtio-source
    else
      rm -f virtio-win.iso.part; say "virtio indirilemedi; standart (daha yavas) disk/ag kullanilacak."
    fi
  fi
fi

if [ "${WIPE_DISK_ON_REINSTALL:-0}" = "1" ]; then
  say "WIPE_DISK_ON_REINSTALL=1 -> eski Windows diski ve unattend.iso siliniyor."
  rm -f "${DISK_FILE:-disk.qcow2}" unattend.iso .disk-bus
fi
chown -R "$(stat -c %u:%g /mnt/server)" /mnt/server 2>/dev/null
say "Tamamlandi. Sunucuyu baslatin; ilk acilista Windows otomatik kurulur."
