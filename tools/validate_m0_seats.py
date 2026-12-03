#!/usr/bin/env python3
"""Exercise the M0 seats on the normal level with a host and two ENet clients."""

import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import subprocess
import tempfile

from validate import ROOT, await_event, engine_errors, godot_process, port_lock


def validate(logs):
    with tempfile.TemporaryDirectory(prefix="godot-m0-seats-") as temporary, port_lock(), ExitStack() as workers:
        scratch = Path(temporary)
        control = scratch / "control"
        control.mkdir()
        command = [
            os.environ.get("GODOT_BIN", "godot"), "--headless", "--path", str(ROOT),
            "res://tests/headless/m0_seats.tscn", "--",
        ]

        def start(role):
            log = logs / f"{role}.log"
            profile = scratch / role
            env = os.environ | {
                f"XDG_{kind}_HOME": str(profile / kind.lower())
                for kind in ("DATA", "CONFIG", "CACHE")
            }
            process = workers.enter_context(godot_process([*command, role, str(control)], log, env))
            return process, log

        server = start("server")
        await_event(*server, "server-ready")
        alice = start("alice")
        bob = start("bob")
        for pair, event in [
            (server, "server-passed"),
            (alice, "alice-replicated-swap-and-recovery"),
            (bob, "bob-restored-local-camera-and-collision-then-reentered"),
        ]:
            await_event(*pair, event)
        for process, log in (server, alice, bob):
            status = process.wait(timeout=10)
            engine_errors(log)
            if status:
                raise RuntimeError(f"{log.stem} exited with {status}")
            print(log.read_text().strip())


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
