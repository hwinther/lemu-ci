#!/bin/sh
# Boots a disk image or a CD on a sun4m or sun4u machine with the LEMU
# binaries next to this script (linux-x86_64/), the serial console on this
# terminal and a copy of it in a log file. The disk image is opened with
# snapshot=on, so nothing is written to it. Leave the console with Ctrl-A X.
#
# usage: boot-guest.sh MACHINE [--disk IMAGE] [--cdrom IMAGE] [--boot c|d]
#            [--memory MB] [--machine-options OPTS] [--display VGA]
#            [--log FILE] [--dry-run] [-- QEMU arguments]
# MACHINE: sun4u, or a sun4m machine (SS-5, SS-10, SS-20, SS-600MP, ...).
# --machine-options: added to -M, for example idle-halt=off on sun4u.
# --display: a window with this frame buffer (std on sun4u; tcx, cg3 on
#            sun4m); without it the firmware uses the serial console.
set -eu

usage() { sed -n '2,15s/^# \{0,1\}//p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage
machine=$1; shift
disk= cdrom= boot= memory= options= display= log= dry=
while [ $# -gt 0 ]; do
    case $1 in
    --disk) disk=$2; shift 2 ;;
    --cdrom) cdrom=$2; shift 2 ;;
    --boot) boot=$2; shift 2 ;;
    --memory) memory=$2; shift 2 ;;
    --machine-options) options=$2; shift 2 ;;
    --display) display=$2; shift 2 ;;
    --log) log=$2; shift 2 ;;
    --dry-run) dry=1; shift ;;
    --) shift; break ;;
    *) usage ;;
    esac
done
[ -n "$disk$cdrom" ] || { echo "Give --disk, --cdrom or both." >&2; exit 1; }

here=$(cd "$(dirname "$0")" && pwd)
case $machine in
sun4u) name=qemu-system-sparc64 image=openbios-sparc64 bus=ide nic=sunhme ;;
*) name=qemu-system-sparc image=openbios-sparc32 bus=scsi nic=lance ;;
esac
qemu=$here/linux-x86_64/$name
[ -x "$qemu" ] || { echo "$qemu is missing. Keep this script in the folder of the build." >&2; exit 1; }

# QEMU splits -drive and -chardev options at commas: a comma in a path is doubled
drive() {
    case $1 in
    *.qcow2) format=qcow2 ;;
    *) format=raw ;;
    esac
    printf 'file=%s,format=%s,%s' "$(printf '%s' "$1" | sed 's/,/,,/g')" "$format" "$2"
}

for f in "$disk" "$cdrom"; do
    [ -z "$f" ] || [ -r "$f" ] || { echo "$f: not readable" >&2; exit 1; }
done
[ -n "$memory" ] || { [ "$machine" = sun4u ] && memory=1024 || memory=256; }
[ -n "$boot" ] || { [ -n "$cdrom" ] && boot=d || boot=c; }
[ -n "$log" ] || log=boot-$machine-$(date +%Y%m%d-%H%M%S).log

set -- "$@"
if [ -n "$cdrom" ]; then
    set -- -drive "$(drive "$cdrom" "if=$bus,index=2,media=cdrom,readonly=on")" "$@"
fi
if [ -n "$disk" ]; then
    set -- -drive "$(drive "$disk" "if=$bus,index=0,snapshot=on")" "$@"
fi
if [ -n "$display" ]; then
    set -- -vga "$display" "$@"
else
    set -- -display none "$@"
fi
set -- -M "$machine${options:+,$options}" -m "$memory" -nodefaults -monitor none \
    -chardev "stdio,id=con,mux=on,signal=off,logfile=$(printf '%s' "$log" | sed 's/,/,,/g'),logappend=on" \
    -serial chardev:con -boot "$boot" -nic "user,model=$nic" "$@"

header() {
    echo "# $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "# $("$qemu" --version | head -n 1)"
    echo "# $qemu"
    echo "# firmware $here/share/qemu/$image sha256 $(sha256sum "$here/share/qemu/$image" | cut -d' ' -f1)"
    echo "# $name $*"
    echo
}
header "$@"
[ -z "$dry" ] || exit 0
header "$@" > "$log"
echo "Console log: $log. Leave with Ctrl-A X."
exec "$qemu" "$@"
