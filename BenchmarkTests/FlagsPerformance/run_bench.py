#!/usr/bin/env python3
"""Driver for the iOS Flags SDK first-pass benchmark.

It runs the FlagsPerf app on one iOS simulator, one measurement per launch, and keeps the raw
`BENCH_RESULT` of each launch. `to_perf_results.py` turns the raw files into `perf-result` files.

Secrets: the client token comes from an environment variable (see `--token-env`). The driver
passes it to the app through `SIMCTL_CHILD_BENCH_CONFIG` and never writes or prints it.
"""

import argparse
import base64
import datetime
import json
import os
import subprocess
import sys
import time
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
BUNDLE_ID = "com.datadoghq.FlagsPerf"
APP_PATH = os.path.join(HERE, ".build/dd/Build/Products/Release-iphonesimulator/FlagsPerf.app")
ENDPOINT = "https://preview.ff-cdn.datad0g.com/precompute-assignments"


def sh(*args, check=True, timeout=None, env=None):
    return subprocess.run(args, check=check, capture_output=True, text=True, timeout=timeout, env=env)


def host_snapshot():
    """Records host state: uptime, CPU, memory, free memory, power source."""
    vm = sh("vm_stat").stdout
    page = 16384
    free_pages = 0
    for line in vm.splitlines():
        if "page size of" in line:
            page = int(line.split("page size of")[1].split()[0])
        if line.startswith("Pages free:") or line.startswith("Pages speculative:"):
            free_pages += int(line.split(":")[1].strip().rstrip("."))
    sysctl = sh("sysctl", "-n", "machdep.cpu.brand_string", "hw.ncpu", "hw.memsize").stdout.split("\n")
    return {
        "time": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "uptime": sh("uptime").stdout.strip(),
        "load_1m": os.getloadavg()[0],
        "cpu_brand": sysctl[0].strip(),
        "ncpu": int(sysctl[1]),
        "memsize_bytes": int(sysctl[2]),
        "free_memory_bytes": free_pages * page,
        "power": sh("pmset", "-g", "batt").stdout.splitlines()[0].strip(),
        "rtt_ms": connect_rtt_ms(),
        "booted_devices": [l.strip() for l in sh("xcrun", "simctl", "list", "devices", "booted").stdout.splitlines() if "Booted" in l],
    }


def connect_rtt_ms(host="preview.ff-cdn.datad0g.com"):
    """TCP connect time from the Mac to the CDN, median of 5."""
    values = []
    for _ in range(5):
        r = sh("curl", "-s", "-o", "/dev/null", "-w", "%{time_connect}", f"https://{host}/", check=False, timeout=15)
        try:
            values.append(float(r.stdout) * 1000)
        except ValueError:
            pass
    return sorted(values)[len(values) // 2] if values else None


def wait_for_load(limit, max_wait):
    start = time.time()
    while os.getloadavg()[0] >= limit:
        if time.time() - start > max_wait:
            print(f"load average still {os.getloadavg()[0]:.2f} after {max_wait}s", file=sys.stderr)
            return False
        time.sleep(15)
    return True


class Simulator:
    def __init__(self, udid):
        self.udid = udid

    def install(self):
        sh("xcrun", "simctl", "install", self.udid, APP_PATH)

    def uninstall(self):
        sh("xcrun", "simctl", "uninstall", self.udid, BUNDLE_ID, check=False)

    def terminate(self):
        sh("xcrun", "simctl", "terminate", self.udid, BUNDLE_ID, check=False)

    def launch(self, config, timeout=90):
        """Launches the app, waits until it exits, and returns the parsed BENCH_RESULT."""
        env = dict(os.environ)
        env["SIMCTL_CHILD_BENCH_CONFIG"] = base64.b64encode(json.dumps(config).encode()).decode()
        t = time.time()
        proc = subprocess.run(
            ["xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", self.udid, BUNDLE_ID],
            capture_output=True, text=True, timeout=timeout, env=env,
        )
        wall = time.time() - t
        for line in proc.stdout.splitlines():
            if line.startswith("BENCH_RESULT "):
                result = json.loads(line[len("BENCH_RESULT "):])
                result["driver_wall_s"] = wall
                return result
        return {"error": "no BENCH_RESULT", "stdout_tail": proc.stdout[-2000:], "stderr_tail": proc.stderr[-2000:]}


def base_config(profile, token, mode, run_id, key, track_exposures=True):
    return {
        "run_id": run_id,
        "mode": mode,
        "client_token": token,
        "env": profile["dd_env"],
        "endpoint": profile.get("endpoint", ENDPOINT),
        "exposure_endpoint": profile.get("exposure_endpoint"),
        "evaluation_endpoint": profile.get("evaluation_endpoint"),
        "track_exposures": track_exposures,
        "track_evaluations": profile.get("track_evaluations", True),
        "targeting_key": key,
        "attributes": profile.get("attributes", {}),
        "probe_key": profile.get("probe_key"),
        "cache_wait_seconds": 15,
    }


def write_raw(out_dir, name, payload):
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, name), "w") as f:
        json.dump(payload, f, indent=1, sort_keys=True)


def run_cold(sim, profile, token, runs, out_dir):
    """Cold start: app data deleted before each launch. Odd runs use a new key, even runs a repeated key."""
    repeated_key = f"perf-ios-repeat-{profile['name']}"
    sim.uninstall(); sim.install()
    sim.launch(base_config(profile, token, "startup", "prime", repeated_key))  # warms the edge cache for the repeated key
    results = []
    for i in range(runs):
        new_key = i % 2 == 0
        key = f"perf-ios-{uuid.uuid4()}" if new_key else repeated_key
        sim.uninstall(); sim.install()
        r = sim.launch(base_config(profile, token, "startup", f"cold-{i}", key))
        r["key_kind"] = "new" if new_key else "repeated"
        results.append(r)
        print(f"cold {profile['name']} {i} {r['key_kind']}: ready={r.get('marks_ms', {}).get('provider_initialized')}", flush=True)
    write_raw(out_dir, f"raw-cold-{profile['name']}.json", results)
    return results


def run_warm(sim, profile, token, runs, out_dir):
    """Warm start: relaunch with the cache from an earlier launch with the same key."""
    key = f"perf-ios-warm-{profile['name']}-{uuid.uuid4()}"
    sim.uninstall(); sim.install()
    sim.launch(base_config(profile, token, "startup", "warm-prime", key))
    results = []
    for i in range(runs):
        sim.terminate()
        r = sim.launch(base_config(profile, token, "startup", f"warm-{i}", key))
        results.append(r)
        print(f"warm {profile['name']} {i}: first_value={r.get('marks_ms', {}).get('first_value')} ready={r.get('marks_ms', {}).get('provider_initialized')}", flush=True)
    write_raw(out_dir, f"raw-warm-{profile['name']}.json", results)
    return results


def run_lookup(sim, profile, token, iterations, out_dir):
    results = []
    for exposures in (True, False):
        sim.uninstall(); sim.install()
        config = base_config(profile, token, "lookup", f"lookup-exposures-{'on' if exposures else 'off'}",
                             profile.get("lookup_targeting_key", f"perf-ios-lookup-{profile['name']}"), track_exposures=exposures)
        config["lookup"] = {"iterations": iterations, "warmup": 1000, "keys": profile["lookup_keys"]}
        r = sim.launch(config, timeout=900)
        r["track_exposures"] = exposures
        results.append(r)
        print(f"lookup {profile['name']} exposures={exposures}: {json.dumps({k: v.get('stats', {}).get('p50') for k, v in r.get('lookup', {}).items() if isinstance(v, dict) and 'stats' in v})}", flush=True)
    write_raw(out_dir, f"raw-lookup-{profile['name']}.json", results)
    return results


def run_workflows(sim, profile, token, iterations, out_dir):
    if not profile.get("workflows"):
        return None
    results = []
    for exposures in (True, False):
        sim.uninstall(); sim.install()
        config = base_config(profile, token, "workflow", f"workflows-exposures-{'on' if exposures else 'off'}",
                             f"perf-ios-wf-{profile['name']}", track_exposures=exposures)
        config["lookup"] = {"iterations": iterations, "warmup": 1000, "keys": {}}
        config["workflows"] = profile["workflows"]
        r = sim.launch(config, timeout=1800)
        r["track_exposures"] = exposures
        results.append(r)
        for w in r.get("workflows", []):
            print(f"workflow {profile['name']} exposures={exposures} {w['name']}: correct={w['correct']} variant={w.get('variant')} expected={w.get('expected_variant')} p50={w['stats']['p50']}", flush=True)
    write_raw(out_dir, f"raw-workflows-{profile['name']}.json", results)
    return results


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--udid", required=True)
    p.add_argument("--inputs", required=True, help="JSON with a `profiles` list (see README)")
    p.add_argument("--profile", action="append", help="profile names to run (default: all)")
    p.add_argument("--out", required=True)
    p.add_argument("--runs", type=int, default=50)
    p.add_argument("--iterations", type=int, default=100_000)
    p.add_argument("--only", action="append", choices=["cold", "warm", "lookup", "workflow"])
    p.add_argument("--load-limit", type=float, default=6.0)
    args = p.parse_args()

    with open(args.inputs) as f:
        inputs = json.load(f)
    sim = Simulator(args.udid)
    stages = args.only or ["cold", "warm", "lookup", "workflow"]
    for profile in inputs["profiles"]:
        if args.profile and profile["name"] not in args.profile:
            continue
        token = os.environ.get(profile["token_env"])
        if not token:
            sys.exit(f"missing client token in ${profile['token_env']}")
        for stage in stages:
            load_ok = wait_for_load(args.load_limit, 1800)
            before = host_snapshot()
            started = time.time()
            if stage == "cold":
                run_cold(sim, profile, token, args.runs, args.out)
            elif stage == "warm":
                run_warm(sim, profile, token, args.runs, args.out)
            elif stage == "lookup":
                run_lookup(sim, profile, token, args.iterations, args.out)
            else:
                run_workflows(sim, profile, token, args.iterations, args.out)
            write_raw(args.out, f"host-{stage}-{profile['name']}.json",
                      {"before": before, "after": host_snapshot(), "duration_s": time.time() - started,
                       "load_limit": args.load_limit, "load_limit_met_before": load_ok})


if __name__ == "__main__":
    main()
