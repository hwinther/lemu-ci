#!/usr/bin/env bash
# Adds qemu-system-sparc64 to LEMU's machines/release/build-*.sh: the kits
# have no sun4u machine, so the scripts don't build it. Each of the two
# lists must be found exactly once, so a changed script fails here and not
# in the middle of a build. usage: add-sparc64.sh SCRIPT...
set -euo pipefail
for script in "$@"; do
  [[ $(grep -c '^BINS="[^"]*"$' "$script") == 1 ]]
  [[ $(grep -c -- '--target-list=[^ ]* \\$' "$script") == 1 ]]
  before=$(sed -n 's/^BINS="\([^"]*\)"$/\1/p' "$script" | wc -w)
  sed -i -e 's/^\(BINS="[^"]*\)"$/\1 qemu-system-sparc64"/' \
         -e 's/\(--target-list=[^ ]*\) \\$/\1,sparc64-softmmu \\/' "$script"
  after=$(sed -n 's/^BINS="\([^"]*\)"$/\1/p' "$script" | wc -w)
  [[ $after == $((before + 1)) ]]
  [[ $(grep -c 'qemu-system-sparc64"$' "$script") == 1 ]]
  [[ $(grep -c -- ',sparc64-softmmu \\$' "$script") == 1 ]]
  sh -n "$script"
  echo "$script: ok ($after binaries)"
done
