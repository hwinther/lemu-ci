"""QEMU arguments (one per line) or kernel arguments for wsh-pve's tier-2 shell profile of a
machine, with the profile's disk images made in the output directory."""
import sys
from pathlib import Path

import tier2

what, arch, machine, directory = sys.argv[1:]
profile = tier2.shell_profile(arch, machine)
images = [str(Path(directory) / f"disk{index}.raw") for index in range(len(profile["disks"]))]
if what == "args":
    for index, image in enumerate(images):
        tier2.make_image(image, index)
    print("\n".join(tier2.qemu_args(profile, images)))
elif what == "append":
    print(" ".join(tier2.kernel_args(profile, arch)))
else:
    sys.exit(f"Unknown request: {what}")
