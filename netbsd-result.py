"""One line per boot for the summary, from the records wsh-pve's wisp-netbsd runner wrote."""
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        records = [json.loads(line) for line in fh if line.strip()]
except OSError:
    records = []
if not records:
    sys.exit("NetBSD: the runner wrote no result")
for rec in records:
    machine = rec.get("machine_arg")
    if rec.get("ok"):
        print(f"NetBSD PID 1 passed ({', '.join(sorted(rec.get('checks', {})))}) on {machine}")
    else:
        print(f"NetBSD PID 1 failed on {machine}: {'; '.join(rec.get('problems', []))}")
