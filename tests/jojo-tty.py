"""Run fanout with one answer on a local pseudo-terminal, leaving stdout separate."""

import os
import pty
import subprocess
import sys
from pathlib import Path

fanout = Path(__file__).resolve().parents[1] / "scripts" / "fanout.sh"
master, slave = pty.openpty()
try:
    os.write(master, (sys.argv[1] + "\n").encode())
    result = subprocess.run(["bash", fanout, *sys.argv[2:]], stdin=slave, timeout=15)
    sys.exit(result.returncode)
finally:
    os.close(master)
    os.close(slave)
