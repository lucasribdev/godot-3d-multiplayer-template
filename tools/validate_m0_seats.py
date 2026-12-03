#!/usr/bin/env python3
"""Exercise the M0 seats on the normal level with a host and two ENet clients."""

import argparse
import os
from pathlib import Path
import subprocess
import tempfile

from validate import ROOT, port_lock, vehicle_session


def validate(logs):
    with tempfile.TemporaryDirectory(prefix="godot-m0-seats-") as temporary, port_lock():
        engine = [os.environ.get("GODOT_BIN", "godot"), "--headless", "--path", str(ROOT)]
        vehicle_session(engine, logs / "seats", Path(temporary) / "control", os.environ, "seats")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log-dir", type=Path, help="new directory for validation logs")
    args = parser.parse_args()
    logs = args.log_dir or Path(tempfile.mkdtemp(prefix="godot-m0-seats-logs-"))
    if args.log_dir:
        logs.mkdir(parents=True)
    print(f"Seat validation logs: {logs}", flush=True)
    try:
        validate(logs)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Seat validation failed: {error}\n")


if __name__ == "__main__":
    main()
