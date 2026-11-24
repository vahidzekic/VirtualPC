#!/bin/bash
# Pravi test fixture-e PRAVIM VirtualBox-om (VBoxManage, radi i bez kernel drajvera):
#  - SnapVM: VDI osnovni disk + 2 snapshot-a (lanac od 3 VDI diska), trenutno stanje = vrh lanca
#  - XP Sním: VMDK osnovni disk + 2 snapshot-a, pa "restore S2" (trenutno stanje je grana iz S2;
#    VirtualBox VMDK snapshot diskovi imaju parentCID=ffffffff, roditelj je u ddb.uuid.parent)
#  - snapvm.ova: VirtualBox izvoz SnapVM-a (VirtualBox sam spljošti snapshot lanac)
# Očekivani sadržaj (SHA256) dobija se od samog VirtualBox-a: clonemedium <disk> --format RAW.
# Pokretanje: app/TransferTests/make-vbox-fixtures.sh  → app/TransferTests/vbox-fixtures.tgz
set -euo pipefail
export LC_ALL=C.UTF-8
T=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
export VBOX_USER_HOME=$W/vboxhome          # ne dira korisnikov VirtualBox registar
cd "$W"
vb() { VBoxManage "$@" 2>&1 | grep -vE "vboxdrv|dkms|linux-headers|start VMs until|^\s*$|^WARNING|^[0-9]+%" || true; }
cur() { VBoxManage showvminfo "$1" --machinereadable 2>/dev/null | grep "\"$2-ImageUUID-0-0\"" | cut -d'"' -f4; }
sha() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1; }

python3 - <<'PY'
import random
r = random.Random(7)
size = 16 << 20
A = bytearray(size)
for mb in range(0, 16, 2):                       # 64K slučajnih podataka na svaka 2 MB
    A[mb << 20:(mb << 20) + 65536] = r.randbytes(65536)
B = bytearray(A)
B[(3 << 20) + 100:(3 << 20) + 100 + 200000] = r.randbytes(200000)    # preko granice bloka
B[0:65536] = bytes(65536)                        # brisanje (nule) postojećih podataka
C = bytearray(B)
C[(15 << 20):(15 << 20) + 500000] = r.randbytes(500000)
C[(4 << 20):(4 << 20) + 4096] = r.randbytes(4096)
for n, d in (("A", A), ("B", B), ("C", C)): open(n + ".raw", "wb").write(d)
PY
for n in A B C; do vb convertfromraw $n.raw $n.vmdk --format VMDK --variant Fixed; done   # nule se kopiraju

# --- SnapVM (VDI lanac)
N=SnapVM
vb createvm --name $N --ostype Ubuntu_64 --register --basefolder "$W/vms"
vb modifyvm $N --memory 1536 --cpus 2 --natpf1 ssh,tcp,,2222,,22
vb storagectl $N --name SATA --add sata
vb convertfromraw A.raw "$W/vms/$N/$N.vdi" --format VDI
vb storageattach $N --storagectl SATA --port 0 --device 0 --type hdd --medium "$W/vms/$N/$N.vdi"
vb snapshot $N take S1; vb clonemedium "$W/B.vmdk" "$(cur $N SATA)" --existing
vb snapshot $N take S2; vb clonemedium "$W/C.vmdk" "$(cur $N SATA)" --existing
vb clonemedium "$(cur $N SATA)" snapvm-current.raw --format RAW
vb export $N -o snapvm.ova --ovf10

# --- XP Sním (VMDK lanac, vraćen na S2)
N="XP Sním"
vb createvm --name "$N" --ostype WindowsXP --register --basefolder "$W/vms"
vb modifyvm "$N" --memory 512 --cpus 1
vb storagectl "$N" --name IDE --add ide
vb convertfromraw A.raw "$W/vms/$N/XP.vmdk" --format VMDK
vb storageattach "$N" --storagectl IDE --port 0 --device 0 --type hdd --medium "$W/vms/$N/XP.vmdk"
vb snapshot "$N" take S1; vb clonemedium "$W/B.vmdk" "$(cur "$N" IDE)" --existing
vb snapshot "$N" take S2; vb clonemedium "$W/C.vmdk" "$(cur "$N" IDE)" --existing
vb snapshot "$N" restore S2
vb clonemedium "$(cur "$N" IDE)" xp-current.raw --format RAW

for vm in SnapVM "XP Sním"; do vb unregistervm "$vm"; done   # fajlovi ostaju
rm -f vms/*/*.vbox-prev
mkdir -p out/vbox && mv vms/* out/vbox/ && mv snapvm.ova out/vbox/
{
  echo "snapvm-current $(sha snapvm-current.raw)"
  echo "xp-current $(sha xp-current.raw)"
  echo "A $(sha A.raw)"; echo "B $(sha B.raw)"; echo "C $(sha C.raw)"
  echo "virtualbox $(VBoxManage --version 2>/dev/null | tail -1)"
} > out/vbox/expected.txt
cat out/vbox/expected.txt
tar czf "$T/vbox-fixtures.tgz" -C out vbox
ls -la "$T/vbox-fixtures.tgz"; tar tzvf "$T/vbox-fixtures.tgz"
