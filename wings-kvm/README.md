# Wings KVM yamasi

Pterodactyl Wings, sunucu konteynerlerine `/dev/kvm` cihazini vermez. Bu yama,
ortam degiskenlerinde `PTERO_KVM=1` olan sunuculara (sadece onlara) `/dev/kvm`
cihazini ve cihazin grubunu ekler. Diger sunucular etkilenmez.

Test edilen surum: pterodactyl/wings v1.13.6 (yama uygulanip derlendi).

```bash
# Node uzerinde (root), Go 1.26+ gerekir
git clone https://github.com/pterodactyl/wings.git && cd wings
git checkout v1.13.6   # kullandiginiz surum: wings --version
git apply /yol/wings-kvm.patch
go build -o wings-kvm .
systemctl stop wings
cp /usr/local/bin/wings /usr/local/bin/wings.bak
install -m 755 wings-kvm /usr/local/bin/wings
systemctl start wings
```

Geri almak icin: `cp /usr/local/bin/wings.bak /usr/local/bin/wings && systemctl restart wings`.

Not: Wings guncellemesi yaptiginizda yamayi yeniden uygulamaniz gerekir.
Node'da KVM var mi: `ls -l /dev/kvm` ve `egrep -c '(vmx|svm)' /proc/cpuinfo` (0'dan buyuk olmali).
