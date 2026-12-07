#!/usr/bin/env bash
set -euo pipefail

profile=$1
export PYTHONPATH="$RUNNER_TEMP/wsh-pve/e2e/wisp"

case "$profile" in
  sun4m-*) arch=sparc32; qemu=qemu-system-sparc; machine=SS-5; memory=128 ;;
  sun4u-*) arch=sparc64; qemu=qemu-system-sparc64; machine=sun4u; memory=256 ;;
  *) printf 'Unknown Wisp profile: %s\n' "$profile" >&2; exit 1 ;;
esac
case "$profile" in
  sun4m-audio) test=audio; variants=(audio) ;;
  sun4m-display) test=display; variants=(cg3 tcx) ;;
  sun4m-io) test=io; variants=(lance-esp) ;;
  sun4u-display) test=display; variants=(std) ;;
  sun4u-io) test=io; variants=(cmd646-virtio-hme) ;;
  # wsh-pve's NetBSD PID 1 (e2e/wisp-netbsd); the variants are machines
  sun4m-netbsd) test=netbsd; variants=(SS-5 SS-10 SS-20 SS-600MP) ;;
  sun4u-netbsd) test=netbsd; variants=(sun4u) ;;
  *) printf 'Unknown Wisp profile: %s\n' "$profile" >&2; exit 1 ;;
esac

run_guest() (
  set -euo pipefail
  local label=$1 binary=$2 firmware=$3 variant=$4
  local output="$RUNNER_TEMP/logs/wisp-$label-$variant"
  local machine_arg=$machine kernel_args='console=ttyS0 panic=-1 wisp=shell' vm_pid
  local -a devices=()
  mkdir -p "$output"
  if [[ "$test" == netbsd ]]; then
    # PID 1 runs its checks, prints the result line and powers off: there
    # is no shell to drive. wsh-pve's runner boots it (sparc32 with
    # -kernel, sparc64 from the boot disk) and checks the lines.
    local status=0
    python3 "$RUNNER_TEMP/wsh-pve/e2e/wisp-netbsd/run.py" --arch "$arch" \
      --qemu-dir "$(dirname "$binary")" --firmware "$firmware" --machine "$variant" \
      --out "$RUNNER_TEMP/netbsd" --timeout 180 --label "$label" --log-dir "$output" \
      --json "$output/result.json" >"$output/run.log" 2>&1 || status=$?
    cat "$output/run.log"
    python3 "$GITHUB_WORKSPACE/netbsd-result.py" "$output/result.json" | tee "$output/result.txt"
    return "$status"
  fi
  case "$arch-$test" in
    sparc32-audio)
      machine_arg+=,audiodev=snd0
      devices=(-audiodev "wav,id=snd0,path=$output/tone.wav")
      ;;
    sparc32-display)
      devices=(-vga "$variant")
      ;;
    sparc64-display)
      # ps2-mouse?: the EBus 8042's mouse node of OpenBIOS patch 0035. Linux
      # takes the PS/2 keyboard only with it; firmware without the patch
      # ignores the variable, and wisp.mjs then skips the input checks.
      devices=(-vga "$variant" -prom-env 'ps2-mouse?=true')
      ;;
    sparc32-io)
      python3 -c 'import sys, tier2; tier2.make_image(sys.argv[1], 0)' "$output/esp.raw"
      devices=(-drive "file=$output/esp.raw,format=raw,if=scsi,index=0" -nic "user,model=lance")
      kernel_args+=' esp_scsi.esp_bus_reset_settle=0 lpj=2000000'
      ;;
    sparc64-io)
      # wsh-pve's own tier-2 profile for sun4u: a disk on the cmd646, one on
      # virtio-blk, and the sunhme
      mapfile -t devices < <(python3 "$GITHUB_WORKSPACE/wisp-io.py" args "$arch" "$machine" "$output")
      kernel_args+=" $(python3 "$GITHUB_WORKSPACE/wisp-io.py" append "$arch" "$machine" "$output")"
      ;;
  esac

  "$binary" -name "Wisp Linux $machine ($label/$variant)" \
    -M "$machine_arg" -m "$memory" -display none -serial stdio -monitor none \
    -no-reboot -nodefaults -mcp on -L "$firmware" \
    -kernel "$RUNNER_TEMP/kernel-fb" -append "$kernel_args" \
    "${devices[@]}" </dev/null >"$output/serial.log" 2>&1 &
  vm_pid=$!
  trap 'kill "$vm_pid" 2>/dev/null || true' EXIT
  timeout 240 node "$GITHUB_WORKSPACE/wisp.mjs" "$binary" "$vm_pid" "$arch" "$test" "$output" \
    2>&1 | tee "$output/mcp.log"
  wait "$vm_pid"
  trap - EXIT
  python3 "$GITHUB_WORKSPACE/verify-wisp.py" "$arch" "$machine" "$test" "$output" \
    2>&1 | tee "$output/result.txt"
)

printf '\n### Wisp %s (%s)\n\n' "$machine" "$profile" >> "$GITHUB_STEP_SUMMARY"
failed=0
for build in base candidate; do
  case "$build" in
    base)
      binary="$RUNNER_TEMP/base-build/$qemu"
      firmware="$RUNNER_TEMP/base/pc-bios"
      ;;
    candidate)
      binary="$RUNNER_TEMP/build/$qemu"
      firmware="$RUNNER_TEMP/lemu/pc-bios"
      ;;
  esac
  if [[ "$test" == audio ]]; then
    firmware="$RUNNER_TEMP/firmware"
  fi
  for variant in "${variants[@]}"; do
    set +e
    run_guest "$build" "$binary" "$firmware" "$variant"
    status=$?
    set -e
    result=$(tail -n 1 "$RUNNER_TEMP/logs/wisp-$build-$variant/result.txt" 2>/dev/null || true)
    printf -- '- %s / %s exit status: %s. %s\n' "$build" "$variant" "$status" "$result" \
      >> "$GITHUB_STEP_SUMMARY"
    if [[ "$build" == candidate && "$status" != 0 ]]; then
      failed=1
    fi
  done
done
exit "$failed"
