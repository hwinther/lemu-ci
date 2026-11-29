#!/usr/bin/env bash
set -euo pipefail

profile=$1
export PYTHONPATH="$RUNNER_TEMP/wsh-pve/e2e/wisp"

run_guest() (
  set -euo pipefail
  local label=$1 binary=$2 firmware=$3 test=$4 variant=$5
  local output="$RUNNER_TEMP/logs/wisp-$label-$variant"
  local machine=SS-5 kernel_args='console=ttyS0 panic=-1 wisp=shell' vm_pid
  local -a devices=()
  mkdir -p "$output"
  case "$test" in
    audio)
      machine+=,audiodev=snd0
      devices=(-audiodev "wav,id=snd0,path=$output/tone.wav")
      ;;
    display)
      devices=(-vga "$variant")
      ;;
    io)
      python3 -c 'import sys, tier2; tier2.make_image(sys.argv[1], 0)' "$output/esp.raw"
      devices=(-drive "file=$output/esp.raw,format=raw,if=scsi,index=0" -nic "user,model=lance")
      kernel_args+=' esp_scsi.esp_bus_reset_settle=0 lpj=2000000'
      ;;
  esac

  "$binary" -name "Wisp Linux SPARC SS-5 ($label/$variant)" \
    -M "$machine" -m 128 -display none -serial stdio -monitor none \
    -no-reboot -nodefaults -mcp on -L "$firmware" \
    -kernel "$RUNNER_TEMP/kernel-fb" -append "$kernel_args" \
    "${devices[@]}" </dev/null >"$output/serial.log" 2>&1 &
  vm_pid=$!
  trap 'kill "$vm_pid" 2>/dev/null || true' EXIT
  timeout 150 node "$GITHUB_WORKSPACE/wisp.mjs" "$binary" "$vm_pid" "$test" "$output" \
    2>&1 | tee "$output/mcp.log"
  wait "$vm_pid"
  trap - EXIT
  python3 "$GITHUB_WORKSPACE/verify-wisp.py" "$test" "$output" \
    2>&1 | tee "$output/result.txt"
)

case "$profile" in
  sun4m-audio) test=audio; variants=(audio) ;;
  sun4m-display) test=display; variants=(cg3 tcx) ;;
  sun4m-io) test=io; variants=(lance-esp) ;;
  *) printf 'Unknown Wisp profile: %s\n' "$profile" >&2; exit 1 ;;
esac

printf '\n### Wisp SS-5 (%s)\n\n' "$profile" >> "$GITHUB_STEP_SUMMARY"
failed=0
for build in base candidate; do
  case "$build" in
    base)
      binary="$RUNNER_TEMP/base-build/qemu-system-sparc"
      firmware="$RUNNER_TEMP/base/pc-bios"
      ;;
    candidate)
      binary="$RUNNER_TEMP/build/qemu-system-sparc"
      firmware="$RUNNER_TEMP/lemu/pc-bios"
      ;;
  esac
  if [[ "$test" == audio ]]; then
    firmware="$RUNNER_TEMP/firmware"
  fi
  for variant in "${variants[@]}"; do
    set +e
    run_guest "$build" "$binary" "$firmware" "$test" "$variant"
    status=$?
    set -e
    printf -- '- %s / %s exit status: %s\n' "$build" "$variant" "$status" >> "$GITHUB_STEP_SUMMARY"
    if [[ "$build" == candidate && "$status" != 0 ]]; then
      failed=1
    fi
  done
done
exit "$failed"
