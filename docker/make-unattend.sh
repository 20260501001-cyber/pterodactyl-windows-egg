#!/bin/bash
# Builds unattend.iso (contains autounattend.xml) for a hands-free Windows install
# with a local admin account and Remote Desktop enabled.
# Usage: make-unattend <output-dir>
set -euo pipefail

OUT="${1:-/home/container}"
WIN_USERNAME="${WIN_USERNAME:-user}"
WIN_PASSWORD="${WIN_PASSWORD:-}"
WIN_LOCALE="${WIN_LOCALE:-en-US}"
WIN_KEYBOARD="${WIN_KEYBOARD:-tr-TR}"
WIN_TIMEZONE="${WIN_TIMEZONE:-Turkey Standard Time}"
WIN_PRODUCT_KEY="${WIN_PRODUCT_KEY:-}"
WIN_IMAGE_INDEX="${WIN_IMAGE_INDEX:-}"
WIN_COMPUTER_NAME="${WIN_COMPUTER_NAME:-PTERO-WIN}"

# Hints written by the egg installer when it downloaded the ISO itself.
UI_LANG="$WIN_LOCALE"
if [ -f "$OUT/.iso-info" ]; then
  ISO_LANG=$(sed -n 's/^ISO_LANG=//p' "$OUT/.iso-info")
  ISO_INDEX=$(sed -n 's/^ISO_INDEX=//p' "$OUT/.iso-info")
  ISO_KEY=$(sed -n 's/^ISO_KEY=//p' "$OUT/.iso-info")
  ISO_VERSION=$(sed -n 's/^ISO_VERSION=//p' "$OUT/.iso-info")
  [ -n "$ISO_LANG" ] && UI_LANG="$ISO_LANG"
  [ -z "$WIN_IMAGE_INDEX" ] && WIN_IMAGE_INDEX="$ISO_INDEX"
  [ -z "$WIN_PRODUCT_KEY" ] && WIN_PRODUCT_KEY="$ISO_KEY"
fi

if [ -z "$WIN_PASSWORD" ]; then
  echo "[unattend] WIN_PASSWORD bos olamaz (RDP icin sifre gerekli)." >&2
  exit 1
fi

xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' \
                         -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"
}

U=$(xml_escape "$WIN_USERNAME")
P=$(xml_escape "$WIN_PASSWORD")
L=$(xml_escape "$WIN_LOCALE")
UL=$(xml_escape "$UI_LANG")
K=$(xml_escape "$WIN_KEYBOARD")
TZ_=$(xml_escape "$WIN_TIMEZONE")
CN=$(xml_escape "${WIN_COMPUTER_NAME:0:15}")

PRODUCT_KEY_XML=""
if [ -n "$WIN_PRODUCT_KEY" ]; then
  PRODUCT_KEY_XML="<ProductKey><Key>$(xml_escape "$WIN_PRODUCT_KEY")</Key><WillShowUI>OnError</WillShowUI></ProductKey>"
fi
INSTALL_FROM_XML=""
if [[ "$WIN_IMAGE_INDEX" =~ ^[0-9]+$ ]]; then
  INSTALL_FROM_XML="<InstallFrom><MetaData wcm:action=\"add\"><Key>/IMAGE/INDEX</Key><Value>${WIN_IMAGE_INDEX}</Value></MetaData></InstallFrom>"
fi

ARCH='processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'
RDP_FW='@FirewallAPI.dll,-28752'

WORK=$(mktemp -d "${TMPDIR:-/tmp}/unattend.XXXXXX")
trap 'chmod -R u+w "$WORK" 2>/dev/null || true; rm -rf "$WORK"' EXIT

# ---------- virtio drivers ----------
# Windows Setup automatically loads (and installs) drivers found in a
# "$WinPEDriver$" folder at the root of any attached disc.
DISK_BUS=ahci
if [ "${VIRTIO:-1}" = "1" ] && [ -f "$OUT/virtio-win.iso" ]; then
  case "${ISO_VERSION:-}" in
    win11*) FOLDERS="w11 w10";;            win10*) FOLDERS="w10";;
    server2025*) FOLDERS="2k25 2k22";;     server2022*) FOLDERS="2k22 2k19";;
    server2019*) FOLDERS="2k19 2k16";;     server2012r2*) FOLDERS="2k12R2";;
    *) FOLDERS="${VIRTIO_OS:-w10}";;
  esac
  DRV="$WORK/\$WinPEDriver\$"
  for f in $FOLDERS; do
    chmod -R u+w "$DRV" 2>/dev/null || true; rm -rf "$DRV"; mkdir -p "$DRV"
    for d in viostor vioscsi NetKVM; do
      xorriso -osirrox on -indev "$OUT/virtio-win.iso" -extract "/$d/$f/amd64" "$DRV/$d" >/dev/null 2>&1 || true
    done
    if ls "$DRV"/viostor/*.inf >/dev/null 2>&1 && ls "$DRV"/NetKVM/*.inf >/dev/null 2>&1; then
      DISK_BUS=virtio; echo "[unattend] virtio suruculeri eklendi ($f)."; break
    fi
  done
  [ "$DISK_BUS" = virtio ] || { chmod -R u+w "$DRV" 2>/dev/null || true; rm -rf "$DRV"; echo "[unattend] Uygun virtio surucusu bulunamadi, standart disk/ag kullanilacak."; }
fi
echo "$DISK_BUS" > "$OUT/.disk-bus"
# Also point Setup explicitly at the driver folder on whichever drive letter the CD gets.
DRIVERPATHS_XML=""
if [ "$DISK_BUS" = virtio ]; then
  k=1
  for d in D E F G H I J; do
    DRIVERPATHS_XML+="<PathAndCredentials wcm:action=\"add\" wcm:keyValue=\"$k\"><Path>${d}:\\\$WinPEDriver\$</Path></PathAndCredentials>"; k=$((k+1))
  done
  DRIVERPATHS_XML="<component name=\"Microsoft-Windows-PnpCustomizationsWinPE\" $ARCH><DriverPaths>${DRIVERPATHS_XML}</DriverPaths></component>"
fi

# ---------- performance tweaks (important without KVM) ----------
SPEC_CMDS=(
  'reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f'
  'reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f'
  "powershell -NoProfile -Command \"Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'\""
  'powercfg /hibernate off'
)
LOGON_CMDS=(
  'powercfg /change standby-timeout-ac 0'
  'powercfg /change monitor-timeout-ac 0'
  'reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f'
)
if [ "${OPTIMIZE:-1}" = "1" ]; then
  SPEC_CMDS+=(
    'powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    'sc config WSearch start= disabled'
    'sc config SysMain start= disabled'
    'sc config DiagTrack start= disabled'
    'schtasks /Change /TN "\Microsoft\Windows\Defrag\ScheduledDefrag" /Disable'
    'reg add HKLM\SOFTWARE\Microsoft\ServerManager /v DoNotOpenServerManagerAtLogon /t REG_DWORD /d 1 /f'
    'reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent" /v DisableWindowsConsumerFeatures /t REG_DWORD /d 1 /f'
    'reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search" /v AllowCortana /t REG_DWORD /d 0 /f'
  )
  LOGON_CMDS+=(
    'reg add HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects /v VisualFXSetting /t REG_DWORD /d 2 /f'
    'reg add HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize /v EnableTransparency /t REG_DWORD /d 0 /f'
    'reg add "HKCU\Control Panel\Desktop" /v MenuShowDelay /t REG_SZ /d 0 /f'
    'reg add "HKCU\Control Panel\Desktop\WindowMetrics" /v MinAnimate /t REG_SZ /d 0 /f'
  )
fi
if [ "${DISABLE_DEFENDER:-0}" = "1" ]; then
  SPEC_CMDS+=(
    'reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection" /v DisableRealtimeMonitoring /t REG_DWORD /d 1 /f'
    'powershell -NoProfile -Command "Set-MpPreference -DisableRealtimeMonitoring $true"'
  )
  LOGON_CMDS+=('powershell -NoProfile -Command "Set-MpPreference -DisableRealtimeMonitoring $true"')
fi
# PteroConfig startup task: applies panel user/password at every boot (see firstboot.ps1)
FIRSTBOOT_PS1="${FIRSTBOOT_PS1:-/usr/local/share/ptero/firstboot.ps1}"
if [ -f "$FIRSTBOOT_PS1" ]; then
  cp "$FIRSTBOOT_PS1" "$WORK/firstboot.ps1"
  SPEC_CMDS+=(
    'cmd /c "md C:\ptero & for %d in (D E F G H I J K L) do @if exist %d:\firstboot.ps1 copy /y %d:\firstboot.ps1 C:\ptero\"'
    'schtasks /Create /F /TN PteroConfig /SC ONSTART /RU SYSTEM /RL HIGHEST /TR "powershell -NoProfile -ExecutionPolicy Bypass -File C:\ptero\firstboot.ps1"'
  )
fi

# AUTO_SHUTDOWN=1: log on once automatically, run the first-logon commands, then power
# off. The egg sees the shutdown and restarts the VM with safe disk settings.
# BUILD_MODE=1: same, plus TRIM before shutdown (used to make prebuilt disk images).
AUTOLOGON_XML=""
if [ "${AUTO_SHUTDOWN:-0}" = "1" ] || [ "${BUILD_MODE:-0}" = "1" ]; then
  AUTOLOGON_XML="<AutoLogon><Password><Value>$P</Value><PlainText>true</PlainText></Password><Enabled>true</Enabled><LogonCount>1</LogonCount><Username>$U</Username></AutoLogon>"
  [ "${BUILD_MODE:-0}" = "1" ] && LOGON_CMDS+=('defrag C: /L')
  LOGON_CMDS+=('shutdown /s /t 15 /c "Kurulum tamamlandi"')
fi

SPEC_XML=""; i=1
for c in "${SPEC_CMDS[@]}"; do
  SPEC_XML+="        <RunSynchronousCommand wcm:action=\"add\"><Order>$i</Order><Path>$(xml_escape "$c")</Path></RunSynchronousCommand>"$'\n'; i=$((i+1))
done
LOGON_XML=""; i=1
for c in "${LOGON_CMDS[@]}"; do
  LOGON_XML+="        <SynchronousCommand wcm:action=\"add\"><Order>$i</Order><CommandLine>$(xml_escape "$c")</CommandLine></SynchronousCommand>"$'\n'; i=$((i+1))
done

cat > "$WORK/autounattend.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="windowsPE">
    $DRIVERPATHS_XML
    <component name="Microsoft-Windows-International-Core-WinPE" $ARCH>
      <SetupUILanguage><UILanguage>$UL</UILanguage></SetupUILanguage>
      <InputLocale>$K</InputLocale>
      <SystemLocale>$L</SystemLocale>
      <UILanguage>$UL</UILanguage>
      <UserLocale>$L</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" $ARCH>
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>2</Order><Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassSecureBootCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>3</Order><Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassRAMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>4</Order><Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassCPUCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
      </RunSynchronous>
      <DiskConfiguration>
        <Disk wcm:action="add">
          <DiskID>0</DiskID>
          <WillWipeDisk>true</WillWipeDisk>
          <CreatePartitions>
            <CreatePartition wcm:action="add"><Order>1</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
          </CreatePartitions>
          <ModifyPartitions>
            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Active>true</Active><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
          </ModifyPartitions>
        </Disk>
        <WillShowUI>OnError</WillShowUI>
      </DiskConfiguration>
      <ImageInstall>
        <OSImage>
          $INSTALL_FROM_XML
          <InstallTo><DiskID>0</DiskID><PartitionID>1</PartitionID></InstallTo>
          <WillShowUI>OnError</WillShowUI>
        </OSImage>
      </ImageInstall>
      <UserData>
        <AcceptEula>true</AcceptEula>
        $PRODUCT_KEY_XML
      </UserData>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" $ARCH>
      <ComputerName>$CN</ComputerName>
      <TimeZone>$TZ_</TimeZone>
    </component>
    <component name="Microsoft-Windows-TerminalServices-LocalSessionManager" $ARCH>
      <fDenyTSConnections>false</fDenyTSConnections>
    </component>
    <component name="Networking-MPSSVC-Svc" $ARCH>
      <FirewallGroups>
        <FirewallGroup wcm:action="add" wcm:keyValue="RemoteDesktop">
          <Active>true</Active><Group>$RDP_FW</Group><Profile>all</Profile>
        </FirewallGroup>
      </FirewallGroups>
    </component>
    <component name="Microsoft-Windows-Deployment" $ARCH>
      <RunSynchronous>
$SPEC_XML      </RunSynchronous>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" $ARCH>
      <InputLocale>$K</InputLocale>
      <SystemLocale>$L</SystemLocale>
      <UILanguage>$UL</UILanguage>
      <UserLocale>$L</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" $ARCH>
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <UserAccounts>
        <AdministratorPassword><Value>$P</Value><PlainText>true</PlainText></AdministratorPassword>
        <LocalAccounts>
          <LocalAccount wcm:action="add">
            <Name>$U</Name>
            <DisplayName>$U</DisplayName>
            <Group>Administrators</Group>
            <Password><Value>$P</Value><PlainText>true</PlainText></Password>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      $AUTOLOGON_XML
      <FirstLogonCommands>
$LOGON_XML      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
XML

genisoimage -quiet -J -joliet-long -r -V UNATTEND -o "$OUT/unattend.iso" "$WORK"
echo "[unattend] $OUT/unattend.iso olusturuldu (kurulum dili: $UI_LANG, surum no: ${WIN_IMAGE_INDEX:-sor})."
