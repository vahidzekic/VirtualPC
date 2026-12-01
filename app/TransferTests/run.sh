#!/bin/bash
# Test uvoza/izvoza bez Xcode projekta: kompajlira Transfer/ kod kao CLI alat i proverava
# čitanje qemu-img fixture-a (SHA256 sadržaja) i pravi izlaze (qcow2, VMDK, OVA, .vpcvm).
# Pokretanje: app/TransferTests/run.sh  → rezultati u app/TransferTests/out/
# Radi na macOS-u i na Linux-u (Swift toolchain + zlib). Sa vbox-fixtures.tgz proverava i
# VirtualBox snapshot lance, a ako je VBoxManage instaliran i uvoz naših .ova u pravi VirtualBox.
# Izlazni kod je 1 ako bilo koja provera (CHECK) ne prođe.
set -u
cd "$(dirname "$0")"
T=$PWD
APP=$T/../VirtualPC
W=$(mktemp -d)
mkdir -p out; rm -rf out/*
tar xzf fixtures.tgz -C "$W"
F=$W/tf
swiftc -O -import-objc-header shim.h -lz \
  $APP/Transfer/BinaryIO.swift $APP/Transfer/Zlib.swift $APP/Transfer/DiskReaders.swift \
  $APP/Transfer/DiskWriters.swift $APP/Transfer/Tar.swift $APP/Transfer/VirtualBoxFormat.swift \
  $APP/Transfer/VMTransfer.swift $APP/Models/VMConfiguration.swift LinuxShims.swift main.swift -o "$W/vpctool" 2>&1 | tee out/compile.txt
[[ -x $W/vpctool ]] || { echo "COMPILE FAILED"; exit 1; }
V=$W/vpctool
FAILS=0
# check <naziv> <očekivani sha> <izlaz "sha ..." komande>
check() {
  local got=${3%% *}
  if [[ -n $2 && $got == "$2" ]]; then echo "CHECK OK   $1"; else echo "CHECK FAIL $1: očekivano $2, dobijeno $3"; FAILS=$((FAILS+1)); fi
}
expect() { grep "^$1 " "$2" | cut -d' ' -f2; }
{
echo "== expected"; cat $F/expected.txt
echo "== sha (reader)"
for f in dyn.vdi fixed.vdi sparse.vmdk stream.vmdk flat.vmdk split.vmdk comp.qcow2 v3.qcow2 base.qcow2 overlay.qcow2; do
  echo "$f $($V sha $F/$f)"
done
echo "== writers"
$V toqcow2 $F/dyn.vdi out/from-vdi.qcow2
$V toqcow2 $F/overlay.qcow2 out/from-overlay.qcow2
$V tovmdk $F/overlay.qcow2 out/stream-out.vmdk
echo "roundtrip qcow2 $($V sha out/from-vdi.qcow2)"
echo "roundtrip overlay $($V sha out/from-overlay.qcow2)"
echo "roundtrip vmdk $($V sha out/stream-out.vmdk)"
echo "== analyze"
$V analyze $F/WinXP.ova
$V analyze $F/WinXP-pax.ova
$V analyze $F/Ubuntu.vbox $F/dyn.vdi
echo "(očekivana greška: OVF traži WinXP-disk001.vmdk)"; $V analyze $F/xp.ovf $F/stream.vmdk
$V analyze $F/split.vmdk $F/split-s001.vmdk
$V analyze $F/vmfolder
echo "== import"
mkdir -p $W/vms
D1=$($V import $W/vms $F/WinXP.ova); echo "ova -> $D1"; ls -la "$D1"; echo "disk $($V sha $D1/disk.qcow2)"
D2=$($V import $W/vms $F/Ubuntu.vbox $F/dyn.vdi); echo "vbox -> $D2"; echo "disk $($V sha $D2/disk.qcow2)"; cat $D2/config.json; echo
echo "== export"
$V export $F/vmfolder ova out/export.ova
$V export $F/vmfolder native out/export.vpcvm
tar tvf out/export.ova; tar tvf out/export.vpcvm
D3=$($V import $W/vms out/export.vpcvm); echo "native -> $D3"; ls $D3; echo "disk $($V sha $D3/disk.qcow2)"
D4=$($V import $W/vms out/export.ova); echo "ova re-import -> $D4"; echo "disk $($V sha $D4/disk.qcow2)"; cat $D4/config.json; echo

if [[ -f vbox-fixtures.tgz ]]; then
  echo "== VirtualBox snapshot lanci (fixture-i napravljeni pravim VirtualBox-om, make-vbox-fixtures.sh)"
  tar xzf vbox-fixtures.tgz -C "$W"; X=$W/vbox; E=$X/expected.txt; cat "$E"
  SNAP_LEAF=$(grep -o 'Image uuid="{[^}]*}' "$X/SnapVM/SnapVM.vbox" | tail -1 | cut -d'{' -f2 | tr -d '}')
  check "VDI lanac direktno" "$(expect snapvm-current $E)" "$($V sha "$X/SnapVM/Snapshots/{$SNAP_LEAF}.vdi")"
  D=$($V import $W/vms "$X/SnapVM/SnapVM.vbox" "$X/SnapVM"); echo "SnapVM .vbox -> $D"; cat "$D/config.json"; echo
  check "SnapVM .vbox uvoz" "$(expect snapvm-current $E)" "$($V sha "$D/disk.qcow2")"
  $V analyze "$X/SnapVM/SnapVM.vbox" "$X/SnapVM"
  D=$($V import $W/vms "$X/SnapVM/SnapVM.vdi" "$X/SnapVM/Snapshots/"*.vdi); echo "SnapVM samo diskovi -> $D"; grep -o '"name":"[^"]*"' "$D/config.json"
  check "SnapVM diskovi bez .vbox" "$(expect snapvm-current $E)" "$($V sha "$D/disk.qcow2")"
  $V analyze "$X/XP Sním"
  D=$($V import $W/vms "$X/XP Sním"); echo "XP folder -> $D"; cat "$D/config.json"; echo
  check "XP VMDK lanac (restore S2)" "$(expect xp-current $E)" "$($V sha "$D/disk.qcow2")"
  D=$($V import $W/vms "$X/snapvm.ova"); echo "VirtualBox OVA -> $D"
  check "OVA iz VirtualBox-a" "$(expect snapvm-current $E)" "$($V sha "$D/disk.qcow2")"
  echo "(očekivana greška: samo snapshot disk bez roditelja)"
  $V import $W/vms "$X/SnapVM/Snapshots/{$SNAP_LEAF}.vdi"
  if [[ $? -ne 0 ]]; then echo "CHECK OK   snapshot bez roditelja odbijen"; else echo "CHECK FAIL snapshot bez roditelja uvezen"; FAILS=$((FAILS+1)); fi

  if command -v VBoxManage >/dev/null; then
    echo "== Naši .ova u pravi VirtualBox ($(VBoxManage --version 2>/dev/null | tail -1))"
    export VBOX_USER_HOME=$W/vboxhome LC_ALL=C.UTF-8
    vbimport() {  # vbimport <ova> <ime> [dodatni argumenti] → sha diska koji je VirtualBox uvezao
      VBoxManage import "$1" --vsys 0 --vmname "$2" --basefolder "$W/vbvms" "${@:3}" 2>&1 | grep -E "error|Successfully" >&2
      local disk; disk=$(find "$W/vbvms/$2" -name '*.vmdk' | head -1)
      [[ -n $disk ]] && VBoxManage clonemedium "$disk" "$W/$2.raw" --format RAW >/dev/null 2>&1 \
        && (sha256sum "$W/$2.raw" 2>/dev/null || shasum -a 256 "$W/$2.raw") | cut -d' ' -f1
    }
    for vmdir in $(ls -d $W/vms/*/); do
      name=$(grep -o '"name":"[^"]*"' "$vmdir/config.json" | head -1 | cut -d'"' -f4)
      arch=$(grep -o '"architecture":"[^"]*"' "$vmdir/config.json" | cut -d'"' -f4)
      want=$($V sha "$vmdir/disk.qcow2")
      $V export "$vmdir" ova "$W/rt.ova" >/dev/null || { echo "CHECK FAIL izvoz $name"; FAILS=$((FAILS+1)); continue; }
      vm="rt-$(basename "$vmdir")"
      got=$(vbimport "$W/rt.ova" "$vm")
      if [[ -z $got && $arch == aarch64 ]]; then
        echo "  ($name: arm64 OSType postoji tek u VirtualBox 7.1+ na Apple Silicon-u; proba sa --ostype Linux_64)"
        got=$(vbimport "$W/rt.ova" "$vm" --ostype Linux_64)
      fi
      check "VirtualBox uvoz našeg .ova: $name ($arch)" "${want%% *}" "${got:-nije uvezen}"
      VBoxManage showvminfo "$vm" --machinereadable 2>/dev/null | grep -E '^(ostype|memory|cpus|nic1)=|ImageUUID-0-0' | tr '\n' ' '; echo
    done
  fi
fi
echo "== ukupno neuspelih provera: $FAILS"
echo $FAILS > "$W/fails"
} 2>&1 | tee out/results.txt
FAILS=$(cat "$W/fails" 2>/dev/null || echo 1)
rm -f out/export.vpcvm   # veliki i proveren re-importom
rm -rf "$W"
[[ $FAILS == 0 ]]
