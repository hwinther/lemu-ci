#!/usr/bin/env bash
# Packs what machines/release/build-windows.sh or build-linux.sh left in OUT
# with the firmware and keymaps of the source tree, in the layout the
# relocatable binaries look in, so that they run without -L.
# Run from the LEMU source tree. usage: pack.sh windows|linux OUT DEST
# BINS: the built binaries (qemu-system-...), from the build script.
set -euo pipefail

platform=$1 out=$2 dest=$3
here=$(cd "$(dirname "$0")" && pwd)
source_note=${RUNNER_TEMP:-/tmp}/source.txt

case "$platform" in
  # the exes look in share/ next to them, the kits' layout
  windows) built=$out/windows-x86_64 bin=$dest share=$dest/share ext=.exe ;;
  # the binaries look in ../share/qemu, the layout of the kits' bin/
  linux) built=$out/linux-x86_64 bin=$dest/linux-x86_64 share=$dest/share/qemu ext= ;;
  *) echo "usage: $0 windows|linux OUT DEST" >&2; exit 1 ;;
esac

mkdir -p "$(dirname "$dest")" "$dest"
# the container wrote OUT as root: copy it to a folder of our own
cp -R "$built" "$bin.tmp"
if [[ "$platform" == windows ]]; then
  cp -R "$bin.tmp/." "$dest/"
  rm -rf "$bin.tmp"
else
  mv "$bin.tmp" "$bin"
fi
mkdir -p "$share/dtb" "$share/keymaps" "$dest/logs"

# Every firmware blob pc-bios/meson.build installs that is in the tree (the
# .bz2 edk2 images are not in that list, and no target here needs them).
for f in $(sed -n "/^blobs = \[/,/^\]/s/^ *'\([^']*\)',\$/\1/p" pc-bios/meson.build); do
  if [[ -f "pc-bios/$f" ]]; then
    cp "pc-bios/$f" "$share/"
  fi
done
for f in $(sed -n "/^dtbs = \[/,/^\]/s/^ *'\([^']*\)',\$/\1/p" pc-bios/dtb/meson.build); do
  if [[ -f "pc-bios/dtb/$f" ]]; then
    cp "pc-bios/dtb/$f" "$share/dtb/"
  fi
done
find pc-bios/keymaps -type f ! -name meson.build ! -name Makefile -exec cp {} "$share/keymaps/" \;
cp COPYING COPYING.LIB "$dest/"
cp "$out"/*.log "$dest/logs/"
cp "$out"/*.features "$dest/logs/" 2>/dev/null || true
cp "$source_note" "$dest/logs/source.txt"

fail=0
for b in $BINS; do
  [[ -s "$bin/$b$ext" ]] || { echo "MISSING: $b$ext"; fail=1; }
done
for f in openbios-sparc32 openbios-sparc64 'QEMU,tcx.bin' 'QEMU,cgthree.bin' \
         openbios-ppc bios-256k.bin vgabios-stdvga.bin keymaps/en-us; do
  [[ -s "$share/$f" ]] || { echo "MISSING: $f"; fail=1; }
done
if [[ "$platform" == windows ]]; then
  [[ -s "$dest/SDL3.dll" ]] || { echo "MISSING: SDL3.dll"; fail=1; }
  grep -q '^ *Relocatable install *: YES' "$out/windows-x86_64-configure.log" ||
    { echo "MISSING: relocatable install"; fail=1; }
  # a qemu-bundle folder next to the exe would replace share/
  [[ ! -e "$dest/qemu-bundle" ]] || { echo "UNEXPECTED: qemu-bundle"; fail=1; }
fi
[[ $fail == 0 ]] || exit 1

if [[ "$platform" == linux ]]; then
  # Run from the packed layout: the binaries must start and find their
  # libraries, and the firmware without -L.
  for b in $BINS; do
    "$bin/$b" --version | head -n 1
  done
  if [[ " $BINS " == *" qemu-system-sparc "* ]]; then
    timeout 20 "$bin/qemu-system-sparc" -M SS-5 -nographic -prom-env 'auto-boot?=false' \
      </dev/null >"$dest/logs/boot-ss5.log" 2>&1 || true
    grep -a OpenBIOS "$dest/logs/boot-ss5.log" ||
      { echo "MISSING: the OpenBIOS banner on the SS-5"; cat "$dest/logs/boot-ss5.log"; exit 1; }
  fi
fi

cp "$here/tools/boot-guest.ps1" "$here/tools/boot-guest.sh" "$dest/"
{
  echo "LEMU for $platform x86_64, built by GitHub Actions"
  echo
  cat "$source_note"
  echo "Run: $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
  echo
  echo "Binaries (TCG only): $(for b in $BINS; do printf '%s ' "$b$ext"; done)"
  echo "Built with LEMU's machines/release/build-$platform.sh, as for its kits. A"
  echo "version that ends in -dirty has qemu-system-sparc64 added to that script"
  echo "and no other change to the source."
  echo
  echo "Keep the folder together: the binaries find the firmware and the keymaps"
  echo "in share, so -L is not needed. logs holds the build logs and source.txt."
  if [[ "$platform" == windows ]]; then
    echo "LEMU does not test its Windows build: it is built, but not run here."
    echo
    echo "boot-guest.ps1 boots a disk image or a CD with these binaries and keeps"
    echo "the serial console in a log, without changing the image:"
    echo
    echo "  .\\boot-guest.ps1 -Machine sun4u -Disk C:\\vm\\solaris10.qcow2"
    echo "  .\\boot-guest.ps1 -Machine SS-5 -Cdrom C:\\iso\\netbsd-sparc.iso"
    echo "  Get-Help .\\boot-guest.ps1 -Full"
  else
    echo
    echo "boot-guest.sh boots a disk image or a CD with these binaries and keeps"
    echo "the serial console in a log, without changing the image:"
    echo
    echo "  ./boot-guest.sh sun4u --disk /vm/solaris10.qcow2"
    echo "  ./boot-guest.sh SS-5 --cdrom /iso/netbsd-sparc.iso"
  fi
  echo
  echo "SHA-256 of the OpenBIOS images:"
  (cd "$share" && sha256sum openbios-sparc32 openbios-sparc64 openbios-ppc)
} > "$dest/README.txt"
if [[ "$platform" == windows ]]; then
  sed -i 's/$/\r/' "$dest/README.txt"
  path=$dest
else
  # a tar keeps the execute bits, which the artifact zip drops
  path=$dest.tar.gz
  tar -C "$(dirname "$dest")" -czf "$path" "$(basename "$dest")"
fi
echo "path=$path" >> "$GITHUB_OUTPUT"
(cd "$dest" && find . -type f | LC_ALL=C sort && du -sh .)
