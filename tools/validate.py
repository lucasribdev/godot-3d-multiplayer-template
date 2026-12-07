#!/usr/bin/env python3
"""Run the Linux template checks from an isolated copy of the working tree."""

import argparse
from contextlib import ExitStack, contextmanager
import fcntl
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]
ENGINE_VERSION = (ROOT / "tools/godot-version").read_text().strip()
PROJECT_PATHS = (
    "project.godot", "icon.png", "icon.png.import", "assets", "scenes",
    "scripts", "screenshots", "tests",
)
COLD_FONT_ERRORS = (
    "Cannot open file 'res://.godot/imported/Kurland.ttf-",
    "Failed loading resource: res://.godot/imported/Kurland.ttf-",
    "Failed loading resource: res://assets/fonts/Kurland.ttf.",
    "Error loading custom project font 'res://assets/fonts/Kurland.ttf'",
)


def snapshot_project(destination):
    paths = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *PROJECT_PATHS],
        cwd=ROOT,
    )
    for entry in set(paths.split(b"\0")) - {b""}:
        relative = Path(os.fsdecode(entry))
        source = ROOT / relative
        if not source.exists():
            continue
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)


def engine_errors(log, *, cold=False):
    errors = []
    for line in log.read_text(errors="replace").splitlines():
        match = re.match(r"(?:SCRIPT |USER )?ERROR: (.*)", line.strip())
        if match and not (cold and match.group(1).startswith(COLD_FONT_ERRORS)):
            errors.append(line)
    if errors:
        raise RuntimeError(f"Godot errors in {log.name}: " + " | ".join(errors))


def run_logged(command, log, *, timeout, cwd=ROOT, env=None):
    with log.open("w") as output:
        subprocess.run(
            command, cwd=cwd, env=env, stdout=output,
            stderr=subprocess.STDOUT, timeout=timeout, check=True,
        )


@contextmanager
def port_lock():
    # The production session uses a fixed UDP port. Serialise checks by user and host.
    lock = Path(tempfile.gettempdir()) / f"godot-template-udp-8080-{os.getuid()}.lock"
    descriptor = os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "w") as file:
        try:
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise RuntimeError("Another template validation is using UDP 8080") from error
        yield


@contextmanager
def godot_process(command, log, env):
    with log.open("w") as output:
        process = subprocess.Popen(
            command, env=env, stdout=output, stderr=subprocess.STDOUT,
        )
        try:
            yield process
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def await_event(process, log, event):
    deadline = time.monotonic() + 14
    while time.monotonic() < deadline:
        engine_errors(log)
        if f"SMOKE {event}" in log.read_text(errors="replace").splitlines():
            return
        if process.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(f"{log.stem} did not report {event} (exit {process.poll()})")


def smoke(command, logs, control, env):
    control.mkdir()
    with ExitStack() as workers:
        def start(role):
            log = logs / f"{role}.log"
            worker = workers.enter_context(godot_process(
                [*command, "--script", "res://tests/headless/network_smoke.gd", "--", role, str(control)],
                log, env,
            ))
            return worker, log

        server = start("server")
        await_event(*server, "server-ready")
        alice = start("alice")
        await_event(*server, "alice-registered")
        bob = start("bob")
        await_event(*server, "both-registered")
        await_event(*alice, "both-replicated")
        await_event(*bob, "both-replicated")
        (control / "bob-leave").touch()
        await_event(*bob, "session-closed")
        await_event(*server, "bob-removed")
        await_event(*alice, "bob-removed")
        (control / "stop-server").touch()
        await_event(*server, "session-closed")
        await_event(*alice, "server-disconnected")
        for worker, log in (server, alice, bob):
            result = worker.wait(timeout=5)
            engine_errors(log)
            if result != 0:
                raise RuntimeError(f"{log.stem} exited with {result}")
            print(f"{log.name}: exit {result}\n{log.read_text().strip()}")


def vehicle_session(engine, logs, control, env, scenario):
    control.mkdir()
    logs.mkdir()
    scene = {
        "seats": "m0_seats",
        "wheel_dedicated": "m1_wheel_coop",
        "wheel_playable": "m1_wheel_coop",
        "fuel_dedicated": "m2_fuel_coop",
        "fuel_playable": "m2_fuel_coop",
        "road_playable": "m3_road_coop",
        "road_duo": "m3_road_coop",
        "human_carry": "m5_human_carry",
        "trunk_duo": "road_trip_trunk",
        "battery_duo": "road_trip_trunk",
        "road_finish_playable": "m3_road_finish",
    }.get(scenario, "m0_remote")
    args = [] if scenario == "seats" else [scenario]

    with ExitStack() as workers:
        processes = {}

        def start(role):
            log = logs / f"{role}.log"
            profile = control / role
            worker_env = env | {
                f"XDG_{kind}_HOME": str(profile / kind.lower())
                for kind in ("DATA", "CONFIG", "CACHE")
            }
            command = [*engine, f"res://tests/headless/{scene}.tscn", "--", *args, role, str(control)]
            processes[role] = workers.enter_context(godot_process(command, log, worker_env)), log

        def wait_flag(name, timeout=20):
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                for worker, log in processes.values():
                    engine_errors(log)
                    if worker.poll() not in (None, 0):
                        raise RuntimeError(f"{log.stem} exited with {worker.returncode}")
                if (control / name).is_file():
                    return
                time.sleep(0.05)
            raise RuntimeError(f"{scenario} did not reach {name}")

        start("server")
        await_event(*processes["server"], "server-ready")
        first_clients = ("driver", "observer") if scene == "m0_remote" else ("alice", "bob")
        for role in first_clients[:1] if scenario in ("road_duo", "human_carry", "trunk_duo", "battery_duo") else first_clients:
            start(role)
        if scenario.endswith("playable") or scenario in ("road_duo", "human_carry", "trunk_duo", "battery_duo"):
            join_timeout = {"road_duo": 80, "trunk_duo": 50, "battery_duo": 50}
            wait_flag("join-late", timeout=join_timeout.get(scenario, 20))
            start("late")
        if scenario == "playable":
            wait_flag("try-fifth")
            start("fifth")

        deadline = time.monotonic() + 48
        for worker, log in processes.values():
            status = worker.wait(timeout=max(0.1, deadline - time.monotonic()))
            engine_errors(log)
            if status:
                raise RuntimeError(f"{scenario}/{log.stem} exited with {status}")
            print(f"{scenario}/{log.name}: exit {status}\n{log.read_text().strip()}")


def validate(logs):
    godot = os.environ.get("GODOT_BIN", "godot")
    version = subprocess.check_output([godot, "--version"], text=True, timeout=10).strip()
    if version != ENGINE_VERSION:
        raise RuntimeError(f"Expected Godot {ENGINE_VERSION}, got {version}")
    for tool in ("gdlint", "gdformat"):
        version = subprocess.check_output([tool, "--version"], text=True, timeout=10).strip()
        if version != f"{tool} 4.5.0":
            raise RuntimeError(f"Expected {tool} 4.5.0, got {version}")
    run_logged(["gdlint", "scripts", "tests"], logs / "lint.log", timeout=60)
    run_logged(["gdformat", "--check", "scripts", "tests"], logs / "format.log", timeout=60)
    print("GDScript lint and formatting passed.")

    with tempfile.TemporaryDirectory(prefix="godot-template-project-") as scratch:
        scratch = Path(scratch)
        project = scratch / "project"
        snapshot_project(project)
        env = os.environ | {
            f"XDG_{kind}_HOME": str(scratch / kind.lower())
            for kind in ("DATA", "CONFIG", "CACHE")
        }
        engine = [godot, "--headless", "--path", str(project)]
        for name in ("import-cold", "import-repeat"):
            log = logs / f"{name}.log"
            run_logged([*engine, "--import"], log, timeout=120, env=env)
            engine_errors(log, cold=name == "import-cold")
        print("Cold import and repeat import passed. See the cold log for known Kurland messages.")
        vehicle = logs / "vehicle-traversals.log"
        run_logged(
            [*engine, "--fixed-fps", "60", "--script", "res://tests/validate_m0_vehicle.gd"],
            vehicle, timeout=35, env=env,
        )
        engine_errors(vehicle)
        print(vehicle.read_text().strip())
        with port_lock():
            log = logs / "startup.log"
            run_logged([*engine, "--quit-after", "60"], log, timeout=25, env=env)
            engine_errors(log)
            if "Multiplayer: host listening on UDP port 8080." not in log.read_text():
                raise RuntimeError("The default scene did not start the dedicated server on UDP 8080")
            log = logs / "join-menu.log"
            run_logged(
                [*engine, "--script", "res://tests/headless/join_menu.gd"],
                log, timeout=25, env=env,
            )
            engine_errors(log)
            print(log.read_text().strip())
            for scene, options in (
                ("m1_wheel", []),
                ("m1_wheel_comparison", ["--fixed-fps", "60"]),
                ("m2_fuel", ["--fixed-fps", "60"]),
                ("m2_fuel_can", ["--fixed-fps", "60"]),
                ("m3_road_routes", ["--fixed-fps", "60"]),
                ("m4_navigation", ["--fixed-fps", "60"]),
                ("road_trip_trunk", ["--fixed-fps", "60"]),
                ("m5_player_movement", ["--fixed-fps", "60"]),
            ):
                log = logs / f"{scene.replace('_', '-')}.log"
                run_logged([*engine, *options, f"res://tests/headless/{scene}.tscn"], log, timeout=25, env=env)
                engine_errors(log)
                print(log.read_text().strip())
            smoke(engine, logs, scratch / "control", env)
            for scenario in (
                "seats", "dedicated", "playable", "wheel_dedicated", "wheel_playable", "fuel_dedicated", "fuel_playable", "road_playable", "road_duo", "human_carry", "road_finish_playable", "trunk_duo", "battery_duo",
            ):
                vehicle_session(engine, logs / scenario, scratch / scenario, env, scenario)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log-dir", type=Path, help="new directory for validation logs")
    args = parser.parse_args()
    if args.log_dir is None:
        logs = Path(tempfile.mkdtemp(prefix="godot-template-validation-"))
    else:
        logs = args.log_dir.resolve()
        logs.mkdir(parents=True)
    print(f"Validation logs: {logs}", flush=True)
    try:
        validate(logs)
    except (OSError, subprocess.SubprocessError, RuntimeError) as error:
        for log in sorted(logs.rglob("*.log")):
            print(f"--- {log.relative_to(logs)} ---")
            print("\n".join(log.read_text(errors="replace").splitlines()[-12:]))
        parser.exit(1, f"Validation failed: {error}\n")
    print("Validation passed.")


if __name__ == "__main__":
    main()
