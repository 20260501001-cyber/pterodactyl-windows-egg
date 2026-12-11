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
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/autounattend.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="windowsPE">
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
        <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>reg add HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\OOBE /v BypassNRO /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>2</Order><Path>reg add "HKLM\\SYSTEM\\CurrentControlSet\\Control\\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>3</Order><Path>powershell -NoProfile -Command "Enable-NetFirewallRule -Group '$RDP_FW'"</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>4</Order><Path>powercfg /hibernate off</Path></RunSynchronousCommand>
      </RunSynchronous>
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
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add"><Order>1</Order><CommandLine>powercfg /change standby-timeout-ac 0</CommandLine></SynchronousCommand>
        <SynchronousCommand wcm:action="add"><Order>2</Order><CommandLine>powercfg /change monitor-timeout-ac 0</CommandLine></SynchronousCommand>
        <SynchronousCommand wcm:action="add"><Order>3</Order><CommandLine>reg add "HKLM\\SYSTEM\\CurrentControlSet\\Control\\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f</CommandLine></SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
XML

genisoimage -quiet -J -r -V UNATTEND -o "$OUT/unattend.iso" "$WORK/autounattend.xml"
echo "[unattend] $OUT/unattend.iso olusturuldu (kurulum dili: $UI_LANG, surum no: ${WIN_IMAGE_INDEX:-sor})."
