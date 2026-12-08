# lemu-ci

Workflows for testing and building branches of [LEMU](https://github.com/tenox7/lemu) from
outside the LEMU repository, so that the fork needs no CI branches. All of them are started by hand
(`workflow_dispatch`) and take either a branch of `hwinther/lemu` or the number of a pull request
in `tenox7/lemu`. Nothing is pushed anywhere.

## LEMU regression (`regression.yml`)

Merges the candidate into `tenox7/lemu` master, builds that and master itself, boots the
[Wisp](https://github.com/hwinther/wsh-pve/tree/main/e2e/wisp) test kernel on both, and runs the
candidate's qtests for the profile's target. Only a failure of the candidate fails the job; the
run on master is there to tell a regression from something master does too.

| Profile | Machine | What Wisp checks |
| --- | --- | --- |
| `sun4m-audio` | SS-5 | a 440 Hz tone on the CS4231, with wsh-pve's OpenBIOS (LEMU's has no CS4231 node) and the SBus level commit below |
| `sun4m-display` | SS-5 | colour bars and a Mandelbrot picture on the cg3 and the TCX, keyboard and mouse |
| `sun4m-io` | SS-5 | a disk on the ESP and the Lance |
| `sun4u-display` | sun4u | the same pictures on the VGA; keyboard and mouse when the firmware gives Linux the PS/2 keyboard |
| `sun4u-io` | sun4u | a disk on the cmd646, one on virtio-blk, and the sunhme |
| `sun4m-netbsd` | SS-5, SS-10, SS-20, SS-600MP | NetBSD 11.1 with wsh-pve's [PID 1](https://github.com/hwinther/wsh-pve/tree/main/e2e/wisp-netbsd): boot with `-kernel`, the clock, a file on the memory disk, power-off |
| `sun4u-netbsd` | sun4u | the same, booted from an IDE disk through NetBSD's `bootblk` and `ofwboot` |

The `sun4m-*` profiles run `check-qtest-sparc`, the `sun4u-*` profiles `check-qtest-sparc64`.

Every profile but `sun4m-audio` uses the OpenBIOS images of the tree under test (`pc-bios`).
wsh-pve's OpenBIOS gives the CS4231 node SBus level 5, and LEMU raises the codec's interrupt at
level 3, so `sun4m-audio` adds the commit of `hwinther/lemu` `feat/openbios-fixes` that moves it
(`SBUS_OVERLAY` in the workflow) to the base build and to the candidate. It takes `sun4m.c` from
the commit and sets the three level lines of `sun4m-cs4231-test.c` itself, so a candidate may
change that test. What it tests is
therefore master and the candidate with that commit, not as they are.
On sun4u, Linux takes the PS/2 keyboard only when the firmware describes the mouse too (OpenBIOS
patch 0035 of wsh-pve). Until LEMU's image has it, `sun4u-display` reports "input not tested".

The Wisp kernels come from wsh-pve's `wisp-fb` and `wisp-netbsd` releases, pinned by SHA-256, and the scripts that
check the output from the wsh-pve commit pinned as `WISP_REVISION`.

## LEMU build (`build.yml`)

Builds the candidate as it is (not merged with master) for Windows x86_64, Linux x86_64 or both,
with LEMU's own `machines/release/build-windows.sh` and `build-linux.sh`, and uploads an artifact
that runs as it is: the binaries with their libraries, the firmware and keymaps of that tree, the
build logs and `logs/source.txt`.

`sparc64` (on by default) adds `qemu-system-sparc64`, which LEMU's kits don't build
(`add-sparc64.sh`). The version of such a build ends in `-dirty`: that script is the only file
changed.

The artifact has `boot-guest.ps1` (Windows) or `boot-guest.sh` (Linux) for a quick test with a
disk image or CD of your own. The image is opened with `snapshot=on`, and the serial console is
copied to a log that starts with the version, the firmware's SHA-256 and the command line:

```
.\boot-guest.ps1 -Machine sun4u -Disk C:\vm\solaris10.qcow2
.\boot-guest.ps1 -Machine sun4u -Disk C:\vm\netbsd.qcow2 -MachineOptions idle-halt=off
./boot-guest.sh SS-5 --cdrom /iso/NetBSD-11.1-sparc.iso
```

LEMU does not test its Windows build, and neither does this workflow: it is built, not run.
