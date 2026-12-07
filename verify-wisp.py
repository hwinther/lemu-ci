import re
import sys
from pathlib import Path

from shell import clean
import framebuffer
import sound
import tier2

arch, machine, test, directory = sys.argv[1:]
output = Path(directory)
serial = clean((output / "serial.log").read_text(errors="replace"))
if "  powering off" not in serial.splitlines():
    sys.exit("Wisp did not power off cleanly")

if test == "audio":
    if [line for line in serial.splitlines() if line.startswith("WISP-SOUND ")] != [sound.RESULT]:
        sys.exit("Wisp did not finish the 440 Hz tone")
    print(sound.measure(output / "tone.wav"))
elif test == "display":
    data = serial.encode()
    mode = framebuffer.MODE.search(data)
    if not mode:
        sys.exit("No successful WISP-FB report")
    width, height, bpp, visual, stride = map(int, mode.groups())
    if (bpp, visual) not in ((8, 3), (16, 2), (32, 2)) or stride < width * (bpp // 8):
        sys.exit(f"Unexpected framebuffer layout: {mode[0]!r}")
    framebuffer.check_ppm((output / "bars.ppm").read_bytes(), width, height)
    checksum, rows = framebuffer.mandel_image(width, height)
    expected = (f"WISP-FBMANDEL v=1 xres={width} yres={height} bpp={bpp} "
                f"iter={framebuffer.MANDEL_ITER} sum={checksum}")
    if expected not in serial.splitlines():
        sys.exit(f"Missing result: {expected}")
    framebuffer.check_ppm((output / "mandel.ppm").read_bytes(), width, height, rows)
    picture = f"{width}x{height} {bpp}-bit bars and Mandelbrot pixels passed"
    if "LEMU-CI input=unavailable" in (output / "mcp.log").read_text(errors="replace").splitlines():
        # sun4u with firmware that gives Linux no PS/2 keyboard (wisp.mjs)
        if arch != "sparc64" or "keytest: keyboard unavailable" not in serial.splitlines():
            sys.exit("The input checks were left out, but the guest reported a keyboard")
        print(f"{picture}, input not tested: this firmware gives Linux no PS/2 keyboard")
        sys.exit(0)
    codes = [int(code) for code in re.findall(r"^WISP-KEY v=1 code=(\d+) value=1$", serial, re.M)]
    if codes != [30, 48, 28, 1]:
        sys.exit(f"Unexpected key codes: {codes}")
    events = framebuffer.mouse_events(data)
    print(f"{picture}, keys={codes}, mouse={events}")
elif test == "io":
    profile = tier2.shell_profile(arch, machine)
    problems, results = tier2.check(serial, profile, None, None)
    if arch == "sparc32":
        problems += tier2.check_image(output / "esp.raw", 0)
    else:
        for index in range(len(profile["disks"])):
            problems += tier2.check_image(output / f"disk{index}.raw", index)
    print(results)
    if problems:
        sys.exit("\n".join(problems))
else:
    sys.exit(f"Unknown Wisp test: {test}")
