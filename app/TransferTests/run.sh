#!/bin/bash
# Test uvoza/izvoza bez Xcode projekta: kompajlira Transfer/ kod kao CLI alat i proverava
# čitanje qemu-img fixture-a (SHA256 sadržaja) i pravi izlaze (qcow2, VMDK, OVA, .vpcvm).
# Pokretanje: app/TransferTests/run.sh  → rezultati u app/TransferTests/out/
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
  $APP/Transfer/VMTransfer.swift $APP/Models/VMConfiguration.swift main.swift -o "$W/vpctool" 2>&1 | tee out/compile.txt
[[ -x $W/vpctool ]] || { echo "COMPILE FAILED"; exit 1; }
V=$W/vpctool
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
if command -v VBoxManage >/dev/null; then echo "== VBoxManage"; VBoxManage import out/export.ova --dry-run; fi
} 2>&1 | tee out/results.txt
rm -f out/export.vpcvm   # veliki i proveren re-importom
rm -rf "$W"
