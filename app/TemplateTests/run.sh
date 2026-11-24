#!/bin/bash
# Test "Ubuntu Server u par klikova" bez Xcode projekta: kompajlira ISO9660Writer + CloudInit kao CLI,
# pravi seed.iso i proverava da je bajt-po-bajt isti kao Python referenca, da je user-data ispravan YAML
# i (na Mac-u) da ga hdiutil montira sa labelom "cidata".
# Pokretanje: app/TemplateTests/run.sh  → rezultati u app/TemplateTests/out/
set -u
cd "$(dirname "$0")"
APP=$PWD/../VirtualPC
W=$(mktemp -d)
mkdir -p out; rm -rf out/*
swiftc -O $APP/Templates/ISO9660Writer.swift $APP/Templates/CloudInit.swift main.swift -o "$W/vpcseed" 2>&1 | tee out/compile.txt
[[ -x $W/vpcseed ]] || { echo "COMPILE FAILED"; exit 1; }
{
"$W/vpcseed" out
echo "== swift seed.iso: $(shasum -a 256 out/seed.iso | cut -d' ' -f1) ($(stat -f%z out/seed.iso 2>/dev/null || stat -c%s out/seed.iso) B)"
python3 -I iso9660_reference.py out "$W/ref.iso"
echo "== python ref:     $(shasum -a 256 "$W/ref.iso" | cut -d' ' -f1)"
cmp out/seed.iso "$W/ref.iso" && echo "ISO IDENTICAL" || echo "ISO DIFFERENT"
python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1])); u=d["users"][0]; print("YAML OK", u["name"], repr(u["plain_text_passwd"]), u.get("ssh_authorized_keys"))' out/user-data 2>/dev/null \
  || ruby -ryaml -e 'd=YAML.safe_load(File.read(ARGV[0])); u=d["users"][0]; puts "YAML OK (ruby) #{u["name"]} #{u["plain_text_passwd"].inspect} #{u["ssh_authorized_keys"].inspect}"' out/user-data 2>&1 \
  || echo "(ni PyYAML ni ruby nisu dostupni, preskačem YAML proveru)"
if command -v hdiutil >/dev/null; then
  M=$(mktemp -d)
  hdiutil attach -quiet -readonly -nobrowse -mountpoint "$M" out/seed.iso && {
    echo "== hdiutil mount: $(diskutil info "$M" | awk -F': *' '/Volume Name/{print $2}')"; ls -la "$M"
    cmp "$M/user-data" out/user-data && echo "user-data OK"; cmp "$M/meta-data" out/meta-data && echo "meta-data OK"
    hdiutil detach -quiet "$M"; }
fi
} 2>&1 | tee out/results.txt
rm -rf "$W"
