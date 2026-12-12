#!/bin/bash
# winvm - runs a Windows VM with QEMU inside a Pterodactyl server,
# exposes it over noVNC (web) / RDP and optionally a public tunnel.
# Console commands: stop | kill | reboot | address | status | help

cd /home/container || exit 1
mkdir -p logs tmp
export TMPDIR=/home/container/tmp

# ---------- settings (from egg variables) ----------
WIN_ISO="${WIN_ISO:-windows.iso}"
DISK_FILE="${DISK_FILE:-disk.qcow2}"
VM_DISK_SIZE="${VM_DISK_SIZE:-40}"
VM_RAM="${VM_RAM:-0}"
VM_CPUS="${VM_CPUS:-2}"
VNC_PASSWORD="${VNC_PASSWORD:-}"
RDP_PORT="${RDP_PORT:-0}"
TUNNEL_PROVIDER="$(echo "${TUNNEL_PROVIDER:-none}" | tr 'A-Z' 'a-z')"
TUNNEL_TARGET="$(echo "${TUNNEL_TARGET:-rdp}" | tr 'A-Z' 'a-z')"
NGROK_AUTHTOKEN="${NGROK_AUTHTOKEN:-}"
CLOUDFLARE_TOKEN="${CLOUDFLARE_TOKEN:-}"
BORE_SERVER="${BORE_SERVER:-bore.pub}"
BORE_SECRET="${BORE_SECRET:-}"
ATTACH_ISO="${ATTACH_ISO:-1}"
SHUTDOWN_TIMEOUT="${SHUTDOWN_TIMEOUT:-90}"
EXTRA_QEMU_ARGS="${EXTRA_QEMU_ARGS:-}"
VM_CPU_MODEL="${VM_CPU_MODEL:-auto}"
TCG_TB_SIZE="${TCG_TB_SIZE:-1024}"
case "$TCG_TB_SIZE" in ''|*[!0-9]*) TCG_TB_SIZE=1024;; esac
ISO_VERSION=$(sed -n 's/^ISO_VERSION=//p' .iso-info 2>/dev/null)
NOVNC_PORT="${SERVER_PORT:-6080}"

MON_SOCK=/home/container/tmp/qemu-monitor.sock
PIDS=()
QEMU_PID=""

C_G=$'\e[32m'; C_Y=$'\e[33m'; C_R=$'\e[31m'; C_C=$'\e[36m'; C_0=$'\e[0m'
log()  { echo "${C_C}[winvm]${C_0} $*"; }
warn() { echo "${C_Y}[winvm] UYARI:${C_0} $*"; }
err()  { echo "${C_R}[winvm] HATA:${C_0} $*"; }

mon() { # send a command to the QEMU monitor
  [ -S "$MON_SOCK" ] && printf '%s\n' "$*" | socat -t1 - "UNIX-CONNECT:$MON_SOCK" >/dev/null 2>&1
}

cleanup() {
  for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  [ -n "$QEMU_PID" ] && kill "$QEMU_PID" 2>/dev/null
  wait 2>/dev/null
}
trap cleanup EXIT

HAS_KVM=0
[ -e /dev/kvm ] && [ -r /dev/kvm ] && [ -w /dev/kvm ] && HAS_KVM=1
# ---------- checks ----------
case "$VM_RAM" in ''|*[!0-9]*) VM_RAM=0;; esac
if [ "$VM_RAM" -eq 0 ]; then
  if [ "${SERVER_MEMORY:-0}" -gt 0 ] 2>/dev/null; then
    # leave room for QEMU itself (+ the TCG translation cache without KVM)
    if [ $HAS_KVM = 1 ]; then VM_RAM=$(( SERVER_MEMORY - 512 )); else VM_RAM=$(( SERVER_MEMORY - 512 - TCG_TB_SIZE )); fi
  else
    VM_RAM=4096
  fi
fi
[ "$VM_RAM" -lt 1024 ] && { warn "RAM ${VM_RAM}MB cok dusuk, 1024MB kullaniliyor (sunucu RAM limitini artirin)."; VM_RAM=1024; }
case "$VM_CPUS" in ''|*[!0-9]*|0) VM_CPUS=2;; esac

if [ -z "$VNC_PASSWORD" ]; then
  err "VNC_PASSWORD bos. noVNC herkese acik oldugu icin sifre zorunlu."
  exit 1
fi

if [ "${INSTALL_MODE:-iso}" = "prebuilt" ] && [ ! -f .prebuilt ]; then
  err "INSTALL_MODE=prebuilt ama hazir imaj kurulmamis. Kurulum (Reinstall) cikisindaki hataya bakin;"
  err "PREBUILT_TOKEN ve WIN_VERSION'i kontrol edip WIPE_DISK_ON_REINSTALL=1 ile tekrar Reinstall yapin."
  exit 1
fi
if [ ! -f "$DISK_FILE" ]; then
  log "Disk bulunamadi, ${VM_DISK_SIZE}G olusturuluyor: $DISK_FILE"
  qemu-img create -f qcow2 "$DISK_FILE" "${VM_DISK_SIZE}G" >/dev/null || { err "Disk olusturulamadi."; exit 1; }
  rm -f .installed
  if [ "${UNATTENDED:-1}" = "1" ]; then
    log "Otomatik kurulum dosyasi (unattend.iso) hazirlaniyor..."
    if AUTO_SHUTDOWN=1 make-unattend /home/container; then
      touch .install-phase
    else
      warn "unattend.iso olusturulamadi; kurulum noVNC uzerinden elle yapilmali."
    fi
  else
    rm -f unattend.iso
  fi
else
  cur=$(qemu-img info --output=json "$DISK_FILE" 2>/dev/null | jq -r '."virtual-size"' 2>/dev/null)
  want=$(( VM_DISK_SIZE * 1024 * 1024 * 1024 ))
  if [ -n "$cur" ] && [ "$cur" != "null" ] && [ "$want" -gt "$cur" ]; then
    log "Disk ${VM_DISK_SIZE}G boyutuna buyutuluyor (Windows icinde Disk Yonetimi'nden C: bolumunu genisletin)."
    qemu-img resize "$DISK_FILE" "${VM_DISK_SIZE}G" >/dev/null
  fi
fi

# ---------- acceleration / CPU model ----------
if [ $HAS_KVM = 1 ]; then
  [ "$VM_CPU_MODEL" = "auto" ] && VM_CPU_MODEL="host,hv_relaxed,hv_spinlocks=0x1fff,hv_vapic,hv_time"
  ACCEL=(-accel kvm -cpu "$VM_CPU_MODEL")
  log "${C_G}KVM aktif${C_0} - donanim hizlandirma kullaniliyor."
else
  if [ "$VM_CPU_MODEL" = "auto" ]; then
    case "$ISO_VERSION" in
      win11*|server2025*) VM_CPU_MODEL="max" ;;   # needs SSE4.2/POPCNT and newer CPUID
      *) VM_CPU_MODEL="Westmere" ;;               # simple, widely compatible model for older Windows
    esac
  fi
  ACCEL=(-accel "tcg,thread=multi,tb-size=${TCG_TB_SIZE}" -cpu "$VM_CPU_MODEL")
  warn "/dev/kvm yok -> yazilimsal emulasyon (TCG, cok cekirdekli). Windows yavas calisir; ilk kurulum uzun surebilir."
  warn "Hafif surum onerisi: server2022-core / server2012r2-eval / win11-ltsc-eval. Hiz icin KVM'li bir node en iyisidir."
fi

DISK_BUS=$(cat .disk-bus 2>/dev/null || echo ahci)
[ "${VIRTIO:-0}" = "1" ] || DISK_BUS=ahci
log "Disk/ag: ${DISK_BUS} | CPU modeli: ${VM_CPU_MODEL%%,*}"

# ---------- QEMU ----------
RDP_LOCAL_PORT=13389
if [ "${RDP_PORT:-0}" -gt 0 ] 2>/dev/null; then
  RDP_LOCAL_PORT="$RDP_PORT"
  HOSTFWD="hostfwd=tcp:0.0.0.0:${RDP_PORT}-:3389"
else
  HOSTFWD="hostfwd=tcp:127.0.0.1:${RDP_LOCAL_PORT}-:3389"
fi

# ---------- per-server config CD (user/password applied inside Windows at boot) ----------
make_config_iso() {
  [ -n "${WIN_PASSWORD:-}" ] || return 0
  local d; d=$(mktemp -d "$TMPDIR/cfg.XXXXXX")
  {
    printf 'USERNAME=%s\r\n' "${WIN_USERNAME:-user}"
    printf 'PASSWORD_B64=%s\r\n' "$(printf '%s' "$WIN_PASSWORD" | base64 -w0)"
  } > "$d/config.txt"
  genisoimage -quiet -J -r -V PTEROCFG -o ptero-config.iso "$d" 2>/dev/null
  rm -rf "$d"
}

start_qemu() {
  local cache=writeback
  if [ -f .install-phase ]; then
    cache=unsafe
    log "Kurulum asamasi: hizli disk modu (cache=unsafe). Kurulum bitince VM kendini kapatir ve normal modda yeniden acilir."
  fi
  make_config_iso
  DRIVES=(-drive "file=${DISK_FILE},if=none,id=hd0,format=qcow2,cache=${cache},aio=threads,discard=unmap")
  if [ "$DISK_BUS" = virtio ]; then
    DRIVES+=(-device "virtio-blk-pci,drive=hd0,bootindex=1")
    NIC=(-device "virtio-net-pci,netdev=n0")
  else
    DRIVES+=(-device "ide-hd,drive=hd0,bus=ide.0,bootindex=1")
    NIC=(-device "e1000,netdev=n0")
  fi
  if [ "$ATTACH_ISO" = "1" ] && [ -f "$WIN_ISO" ] && [ ! -f .prebuilt ]; then
    DRIVES+=(-drive "file=${WIN_ISO},if=none,id=cd0,media=cdrom,readonly=on" -device "ide-cd,drive=cd0,bus=ide.1,bootindex=2")
  elif [ "$ATTACH_ISO" = "1" ] && [ ! -f .prebuilt ]; then
    warn "ISO bulunamadi: $WIN_ISO (Windows zaten kuruluysa sorun yok)."
  fi
  if [ "$ATTACH_ISO" = "1" ] && [ -f unattend.iso ] && [ -f .install-phase ]; then
    DRIVES+=(-drive "file=unattend.iso,if=none,id=cd1,media=cdrom,readonly=on" -device "ide-cd,drive=cd1,bus=ide.2")
  fi
  if [ "$ATTACH_ISO" = "1" ] && [ -f virtio-win.iso ]; then
    DRIVES+=(-drive "file=virtio-win.iso,if=none,id=cd2,media=cdrom,readonly=on" -device "ide-cd,drive=cd2,bus=ide.3")
  fi
  if [ -f ptero-config.iso ]; then
    DRIVES+=(-drive "file=ptero-config.iso,if=none,id=cd3,media=cdrom,readonly=on" -device "ide-cd,drive=cd3,bus=ide.4")
  fi

  rm -f "$MON_SOCK"
  # shellcheck disable=SC2086
  qemu-system-x86_64 \
    -name windows -machine q35,hpet=off "${ACCEL[@]}" \
    -smp "$VM_CPUS" -m "$VM_RAM" \
    -rtc base=localtime,clock=host,driftfix=slew \
    "${DRIVES[@]}" \
    -netdev "user,id=n0,${HOSTFWD}" "${NIC[@]}" \
    -device qemu-xhci -device usb-tablet \
    -vga std -display none -vnc 127.0.0.1:0,password=on \
    -monitor "unix:${MON_SOCK},server,nowait" \
    -boot menu=off \
    $EXTRA_QEMU_ARGS \
    >>logs/qemu.log 2>&1 &
  QEMU_PID=$!

  for _ in $(seq 1 30); do [ -S "$MON_SOCK" ] && break; sleep 0.5; done
  if ! kill -0 "$QEMU_PID" 2>/dev/null; then
    err "QEMU baslatilamadi. logs/qemu.log:"; tail -n 20 logs/qemu.log; exit 1
  fi
  mon "set_password vnc ${VNC_PASSWORD:0:8}" || mon "change vnc password ${VNC_PASSWORD:0:8}"
}

: > logs/qemu.log
start_qemu
[ ${#VNC_PASSWORD} -gt 8 ] && warn "VNC sifresi 8 karakterden uzun; sadece ilk 8 karakter gecerli."

# ---------- noVNC ----------
websockify --web /usr/share/novnc "0.0.0.0:${NOVNC_PORT}" 127.0.0.1:5900 >logs/novnc.log 2>&1 &
PIDS+=($!)

# ---------- tunnels ----------
want_rdp=0; want_vnc=0
case "$TUNNEL_TARGET" in rdp) want_rdp=1;; novnc|vnc) want_vnc=1;; both|all) want_rdp=1; want_vnc=1;; esac

start_ngrok() {
  [ -z "$NGROK_AUTHTOKEN" ] && { err "TUNNEL_PROVIDER=ngrok ama NGROK_AUTHTOKEN bos."; return; }
  mkdir -p .ngrok
  {
    echo 'version: "2"'
    echo "authtoken: ${NGROK_AUTHTOKEN}"
    echo "web_addr: 127.0.0.1:4040"
    echo "tunnels:"
    [ $want_rdp = 1 ] && printf '  rdp:\n    proto: tcp\n    addr: 127.0.0.1:%s\n' "$RDP_LOCAL_PORT"
    [ $want_vnc = 1 ] && printf '  novnc:\n    proto: http\n    addr: 127.0.0.1:%s\n' "$NOVNC_PORT"
  } > .ngrok/ngrok.yml
  chmod 600 .ngrok/ngrok.yml
  ngrok start --all --config .ngrok/ngrok.yml --log stdout --log-format logfmt >logs/tunnel.log 2>&1 &
  PIDS+=($!)
}
start_cloudflared() {
  if [ -n "$CLOUDFLARE_TOKEN" ]; then
    cloudflared tunnel --no-autoupdate run --token "$CLOUDFLARE_TOKEN" >logs/tunnel.log 2>&1 &
  else
    [ $want_rdp = 1 ] && warn "Cloudflare hizli tunel (token'siz) sadece HTTP tasir: noVNC acilacak, RDP icin bore/ngrok kullanin."
    cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:${NOVNC_PORT}" >logs/tunnel.log 2>&1 &
  fi
  PIDS+=($!)
}
start_bore() {
  local sec=()
  [ -n "$BORE_SECRET" ] && sec=(--secret "$BORE_SECRET")
  : > logs/tunnel.log
  if [ $want_rdp = 1 ]; then
    bore local "$RDP_LOCAL_PORT" --local-host 127.0.0.1 --to "$BORE_SERVER" "${sec[@]}" >logs/tunnel-rdp.log 2>&1 &
    PIDS+=($!)
  fi
  if [ $want_vnc = 1 ]; then
    bore local "$NOVNC_PORT" --local-host 127.0.0.1 --to "$BORE_SERVER" "${sec[@]}" >logs/tunnel-novnc.log 2>&1 &
    PIDS+=($!)
  fi
}

case "$TUNNEL_PROVIDER" in
  ngrok) start_ngrok ;;
  cloudflared|cloudflare) TUNNEL_PROVIDER=cloudflared; start_cloudflared ;;
  bore) start_bore ;;
  none|"") ;;
  *) warn "Bilinmeyen TUNNEL_PROVIDER: $TUNNEL_PROVIDER (none|ngrok|cloudflared|bore)";;
esac

print_addresses() {
  echo "${C_G}==================== BAGLANTI BILGILERI ====================${C_0}"
  local ip="${SERVER_IP:-SUNUCU_IP}"
  [ "$ip" = "0.0.0.0" ] && ip="SUNUCU_IP"
  echo " noVNC (tarayici) : http://${ip}:${NOVNC_PORT}/vnc.html  (VNC sifresi: egg degiskeni)"
  if [ "${RDP_PORT:-0}" -gt 0 ] 2>/dev/null; then
    echo " RDP (dogrudan)   : ${ip}:${RDP_PORT}"
  fi
  case "$TUNNEL_PROVIDER" in
    ngrok)
      local j; j=$(curl -s --max-time 3 http://127.0.0.1:4040/api/tunnels)
      if [ -n "$j" ]; then
        echo "$j" | jq -r '.tunnels[] | " ngrok \(.name)\t : \(.public_url)"' | sed 's#tcp://##'
      fi
      if grep -q "ERR_NGROK_8013\|card\|payment" logs/tunnel.log 2>/dev/null; then
        warn "ngrok TCP tuneli icin hesabiniza kart eklemeniz gerekiyor (ucretsiz planda). RDP icin 'bore' secin veya noVNC kullanin."
      fi ;;
    cloudflared)
      if [ -n "$CLOUDFLARE_TOKEN" ]; then
        echo " Cloudflare tunel : Cloudflare Zero Trust panelinde tanimladiginiz adres"
      else
        local u; u=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' logs/tunnel.log | head -1)
        [ -n "$u" ] && echo " Cloudflare noVNC : ${u}/vnc.html"
      fi ;;
    bore)
      local a
      a=$(grep -o 'listening at [^ ]*' logs/tunnel-rdp.log 2>/dev/null | tail -1 | cut -d' ' -f3)
      [ -n "$a" ] && echo " bore RDP         : $a"
      a=$(grep -o 'listening at [^ ]*' logs/tunnel-novnc.log 2>/dev/null | tail -1 | cut -d' ' -f3)
      [ -n "$a" ] && echo " bore noVNC       : http://$a/vnc.html"
      ;;
  esac
  echo " Windows kullanici: ${WIN_USERNAME:-user}  (sifre: WIN_PASSWORD degiskeni)"
  echo "${C_G}=============================================================${C_0}"
}

log "Windows VM started (RAM ${VM_RAM}MB, CPU ${VM_CPUS})"
[ "$TUNNEL_PROVIDER" != "none" ] && sleep 6
print_addresses
log "Konsol komutlari: stop | kill | reboot | address | status | help"
[ "$TUNNEL_PROVIDER" != "none" ] && ( sleep 20; kill -0 "$QEMU_PID" 2>/dev/null && print_addresses ) &

graceful_stop() {
  trap - TERM INT
  log "Windows'a kapatma sinyali gonderiliyor (en fazla ${SHUTDOWN_TIMEOUT}s)..."
  mon system_powerdown
  for _ in $(seq 1 "$SHUTDOWN_TIMEOUT"); do
    kill -0 "$QEMU_PID" 2>/dev/null || { log "VM kapandi."; exit 0; }
    sleep 1
  done
  warn "Windows zamaninda kapanmadi, VM zorla durduruluyor."
  mon quit; sleep 2; exit 0
}
trap graceful_stop TERM INT

# ---------- console loop ----------
while true; do
while kill -0 "$QEMU_PID" 2>/dev/null; do
  read -r -t 2 cmd; rc=$?
  if [ $rc -gt 128 ]; then continue; fi        # timeout
  if [ $rc -ne 0 ]; then sleep 2; continue; fi  # stdin closed
  if true; then
    case "$cmd" in
      stop|shutdown) graceful_stop ;;
      kill|quit) warn "VM zorla kapatiliyor."; mon quit; sleep 2; exit 0 ;;
      reboot|reset) log "VM yeniden baslatiliyor."; mon system_reset ;;
      address|adres|ip) print_addresses ;;
      status)
        st=$(printf 'info status\n' | socat -t1 - "UNIX-CONNECT:$MON_SOCK" 2>/dev/null | tr -d '\r' | grep -m1 '^VM status')
        log "QEMU PID $QEMU_PID - ${st:-durum alinamadi}" ;;
      help|yardim) log "Komutlar: stop (duzgun kapat) | kill (zorla) | reboot | address (adresleri goster) | status" ;;
      "") ;;
      *) warn "Bilinmeyen komut: $cmd (help yazin)" ;;
    esac
  fi
done
if [ -f .install-phase ]; then
  wait "$QEMU_PID" 2>/dev/null
  rm -f .install-phase; touch .installed
  log "${C_G}Windows kurulumu tamamlandi.${C_0} VM normal (guvenli) disk moduyla yeniden baslatiliyor..."
  start_qemu
  log "Windows VM started"
  continue
fi
break
done
log "VM kapandi."
tail -n 5 logs/qemu.log
