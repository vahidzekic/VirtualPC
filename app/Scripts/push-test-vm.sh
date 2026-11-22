#!/bin/bash
# Napravi test VM i iskopiraj ga u VirtualPC na povezanom telefonu (bez kucanja na telefonu).
#
#   Scripts/push-test-vm.sh ubuntu <noble-server-cloudimg-arm64.img>   # cloud image + cloud-init (vahid / virtualpc)
#   Scripts/push-test-vm.sh alpine <alpine-virt-*-aarch64.iso>         # live ISO (root bez lozinke)
#
# Posle: xcrun devicectl device process launch --device <id> com.vahidzekic.virtualpc.app -- -autostart "<ime>"
# Disk (qcow2 overlay preko cloud image-a) aplikacija pravi sama pri prvom pokretanju.
set -euo pipefail
KIND="${1:?ubuntu|alpine}"; IMAGE="${2:?putanja do image-a}"
BUNDLE=com.vahidzekic.virtualpc.app
HERE="$(cd "$(dirname "$0")" && pwd)"
# Pravi (ne simulirani) iPhone: red sa "available"/"connected", ID je UDID (00008160-...) ili CoreDevice UUID.
DEVICE="${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk 'tolower($0) ~ /iphone/ && tolower($0) !~ /simulat/ && /(available|connected)/ {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/ || $i ~ /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/) {print $i; exit}}')}"
[[ -n "$DEVICE" ]] || { echo "Nema povezanog iPhone-a (postavi DEVICE=<id>)" >&2; exit 1; }

ID="$(uuidgen)"; PF="$(uuidgen)"
WORK="$(mktemp -d)/$ID"; mkdir -p "$WORK"
NOW=$(( $(date +%s) - 978307200 ))   # Date() u Swift JSON-u = sekunde od 2001-01-01

case "$KIND" in
  ubuntu)
    cp "$IMAGE" "$WORK/base.qcow2"
    hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata -o "$WORK/seed.iso" "$HERE/cloud-init"
    NAME="Ubuntu"; EXTRA='"baseImageFileName":"base.qcow2","seedFileName":"seed.iso","bootFromCD":false,'
    MEM=2048; DISK=16 ;;
  alpine)
    cp "$IMAGE" "$WORK/$(basename "$IMAGE")"
    NAME="Alpine"; EXTRA="\"isoFileName\":\"$(basename "$IMAGE")\",\"bootFromCD\":true,"
    MEM=1024; DISK=4 ;;
  *) echo "nepoznat tip $KIND" >&2; exit 1 ;;
esac

cat > "$WORK/config.json" <<JSON
{"id":"$ID","name":"$NAME","architecture":"aarch64","cpuCores":2,"memoryMB":$MEM,"diskSizeGB":$DISK,
 "display":"serialConsole","portForwards":[{"id":"$PF","hostPort":2222,"guestPort":22}],
 "keepRunningInBackground":true,"hardware":"modern",$EXTRA"createdAt":$NOW}
JSON

xcrun devicectl device copy to --device "$DEVICE" --domain-type appDataContainer \
  --domain-identifier "$BUNDLE" --source "$WORK" --destination "Documents/VMs/$ID"
echo "VM \"$NAME\" ($ID) je na telefonu. Pokreni:"
echo "  xcrun devicectl device process launch --device $DEVICE --terminate-existing $BUNDLE -- -autostart \"$NAME\""
