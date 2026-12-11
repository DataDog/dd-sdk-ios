#!/usr/bin/env python3
"""Turns the raw run_bench.py files into perf-result files.

Each `<name>.json` holds one perf-result object (one JSON line, valid for the JSONL schema).
The schema does not allow extra fields, so `<name>.host.json` next to it holds host details:
uptime, sysctl values and free memory before and after, phase percentiles, edge cache headers, notes.

A workflow whose variant does not match the expected variant gets no perf-result file.
"""

import argparse
import collections
import json
import os
import subprocess

SDK_VERSION = "3.23.0"
PROVIDER_VERSION = "0.3.0"
RUNTIME_NAME = "iPhone 17 Pro, iOS 26.5 simulator"
ENDPOINT_HOST = "preview.ff-cdn.datad0g.com"


def pct(values, q):
    """Nearest-rank percentile, the same method as the app."""
    s = sorted(values)
    i = max(0, min(len(s) - 1, -(-int(q * len(s) * 1000) // 1000) - 1))
    return s[i]


def summary(values):
    return {"n": len(values), "p50": pct(values, 0.5), "p90": pct(values, 0.9), "p99": pct(values, 0.99),
            "min": min(values), "max": max(values)}


def sh(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout.strip()


_HOST = {}


def host_block(snapshot):
    if _HOST:
        return dict(_HOST, cpu=snapshot["cpu_brand"], cores=snapshot["ncpu"])
    _HOST.update({
        "model": sh("sysctl", "-n", "hw.model"),
        "cpu": snapshot["cpu_brand"],
        "cores": snapshot["ncpu"],
        "memory_gb": round(snapshot["memsize_bytes"] / 2**30, 1),
        "os": f"macOS {sh('sw_vers', '-productVersion')} ({sh('sw_vers', '-buildVersion')}), Xcode {sh('xcodebuild', '-version').splitlines()[0].split()[-1]}",
    })
    return dict(_HOST)


def sdk_commit():
    """Commit of the release tag, read from this dd-sdk-ios clone."""
    return sh("git", "-C", os.path.dirname(os.path.abspath(__file__)), "rev-parse", f"{SDK_VERSION}^{{commit}}")


class Writer:
    def __init__(self, raw, out):
        self.raw, self.out = raw, out
        self.commit = sdk_commit()
        os.makedirs(out, exist_ok=True)
        self.written = []

    def host(self, stage, profile):
        with open(os.path.join(self.raw, f"host-{stage}-{profile}.json")) as f:
            return json.load(f)

    def write(self, name, stage, profile, measurement, values, unit, phases, exposure, workflow=None, extra=None):
        h = self.host(stage, profile)
        record = {
            "sdk": "ios",
            "sdk_version": SDK_VERSION,
            "sdk_commit": self.commit,
            "host": host_block(h["before"]),
            "runtime": {"kind": "simulator", "name": RUNTIME_NAME, "cpu_limit": None, "memory_limit_mb": None},
            "network": {"kind": "staging-cdn", "endpoint": ENDPOINT_HOST, "rtt_ms": h["before"].get("rtt_ms"), "throttle": None},
            "profile": profile,
            "measurement": measurement,
            "workflow": workflow,
            "exposure_logging": exposure,
            "phases": {k: round(v, 3) for k, v in phases.items() if v is not None and v >= 0},
            "n": len(values),
            "p50": round(pct(values, 0.5), 3),
            "p90": round(pct(values, 0.9), 3),
            "p99": round(pct(values, 0.99), 3),
            "unit": unit,
            "started_at": h["before"]["time"],
            "load_avg_before": round(h["before"]["load_1m"], 2),
            "load_avg_after": round(h["after"]["load_1m"], 2),
        }
        with open(os.path.join(self.out, f"{name}.json"), "w") as f:
            f.write(json.dumps(record, sort_keys=True) + "\n")
        side = {"host_before": h["before"], "host_after": h["after"], "stage_duration_s": h["duration_s"],
                "provider_version": PROVIDER_VERSION, "openfeature_swift_sdk": "0.3.1", "build": "Release"}
        side.update(extra or {})
        with open(os.path.join(self.out, f"{name}.host.json"), "w") as f:
            json.dump(side, f, indent=1, sort_keys=True)
        self.written.append((name, record))


def startup_values(runs):
    """Per-run marks relative to init_start (the Flags.enable call)."""
    rows = []
    for r in runs:
        m = r.get("marks_ms", {})
        if "provider_initialized" not in m or r.get("provider_status") != "ready":
            continue
        t0 = m["init_start"]
        net = (r.get("network") or [{}])[0]
        row = {
            "ttr": m["provider_initialized"] - t0,
            "core_init": m["core_init_done"] - m["core_init_start"],
            "flags_enable": m["flags_enable_done"] - t0,
            "provider_create": m["provider_created"] - m["flags_enable_done"],
            "request_sent": net.get("request_sent_ms", -1) - t0 if net else None,
            "fetch": (net["response_received_ms"] - net["request_sent_ms"]) if net.get("response_received_ms") else None,
            "response_to_ready": (m["provider_initialized"] - net["response_received_ms"]) if net.get("response_received_ms") else None,
            "ready_event": m.get("ready_event", -1) - t0 if "ready_event" in m else None,
            "first_value": m["first_value"] - t0 if "first_value" in m else None,
            "cache_written": m["cache_written"] - t0 if "cache_written" in m else None,
            "headers": net.get("headers", {}),
            "body_bytes": net.get("body_bytes"),
            "key_kind": r.get("key_kind"),
        }
        rows.append(row)
    return rows


PHASES = ["core_init", "flags_enable", "provider_create", "request_sent", "fetch", "response_to_ready",
          "ready_event", "first_value", "cache_written"]


def phase_stats(rows):
    med, full = {}, {}
    for p in PHASES:
        vals = [r[p] for r in rows if r.get(p) is not None]
        if vals:
            med[p] = pct(vals, 0.5)
            full[p] = summary(vals)
    return med, full


def edge_summary(rows):
    counts = collections.defaultdict(collections.Counter)
    for r in rows:
        for k, v in r["headers"].items():
            if k in ("x-cache", "x-cache-hits", "cf-cache-status", "age", "x-served-by", "cache-control"):
                counts[k][v if k != "x-served-by" else v.split("-")[-1]] += 1
    return {k: dict(v) for k, v in counts.items()}


def status_counts(runs):
    """HTTP status of each precompute response. Runs that do not reach READY are not in the numbers."""
    c = collections.Counter()
    for r in runs:
        for n in r.get("network", []):
            c[str(n.get("status") or n.get("error"))] += 1
    return dict(c)


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--raw", required=True)
    a.add_argument("--out", required=True)
    a.add_argument("--profile", action="append", required=True)
    args = a.parse_args()
    w = Writer(args.raw, args.out)
    failures = []
    notes_ttr = ("time to ready = Flags.enable call to OpenFeature setProviderAndWait return. "
                 "Datadog.initialize runs before and is in phases.core_init, not in the total. "
                 "parse_done is not observable on the released SDK: phases.response_to_ready holds decode, install and callbacks.")

    for profile in args.profile:
        def load(name):
            path = os.path.join(args.raw, f"raw-{name}-{profile}.json")
            return json.load(open(path)) if os.path.exists(path) else None

        cold = load("cold")
        if cold:
            rows = startup_values(cold)
            for label, subset in (("", rows), ("-new-key", [r for r in rows if r["key_kind"] == "new"]),
                                  ("-repeated-key", [r for r in rows if r["key_kind"] == "repeated"])):
                med, full = phase_stats(subset)
                w.write(f"ios-{profile}-time_to_ready_cold{label}", "cold", profile, "time_to_ready_cold",
                        [r["ttr"] for r in subset], "ms", med, True,
                        extra={"key_selection": label.strip("-") or "all (new and repeated keys take turns)",
                               "runs_total": len(cold), "runs_ready": len(subset), "http_status_counts_all_runs": status_counts(cold), "phase_percentiles_ms": full,
                               "edge_cache_headers": edge_summary(subset),
                               "response_body_bytes": sorted({r["body_bytes"] for r in subset}),
                               "notes": notes_ttr})
        warm = load("warm")
        if warm:
            rows = startup_values(warm)
            med, full = phase_stats(rows)
            w.write(f"ios-{profile}-time_to_ready_warm", "warm", profile, "time_to_ready_warm",
                    [r["ttr"] for r in rows], "ms", med, True,
                    extra={"runs_total": len(warm), "runs_ready": len(rows), "http_status_counts_all_runs": status_counts(warm), "phase_percentiles_ms": full,
                           "time_to_first_cached_value_ms": summary([r["first_value"] for r in rows if r["first_value"] is not None]),
                           "time_to_refreshed_values_ms": summary([r["ttr"] for r in rows]),
                           "edge_cache_headers": edge_summary(rows),
                           "notes": notes_ttr + " first_value: FlagsClient.onFirstFlags fired from the disk cache and the probe flag was read."})
        for r in load("lookup") or []:
            exp = r["track_exposures"]
            for kind, d in sorted(r.get("lookup", {}).items()):
                if kind == "clock_overhead":
                    continue
                if d.get("error_code") not in (None, "null"):
                    failures.append(f"lookup {profile} {kind} {d['flag_key']}: error {d['error_code']}")
                    continue
                s = d["stats"]
                rec = {"n": s["n"], "p50": s["p50"], "p90": s["p90"], "p99": s["p99"]}
                name = f"ios-{profile}-lookup-{kind}-exposures-{'on' if exp else 'off'}"
                w.write(name, "lookup", profile, "lookup", [0], "ns", {}, exp,
                        extra={"flag_key": d["flag_key"], "type": kind, "value": d["value"], "variant": d["variant"],
                               "reason": d["reason"], "stats_ns": s, "clock_overhead_ns": r["lookup"]["clock_overhead"]})
                patch(args.out, name, rec)
        for r in load("workflows") or []:
            exp = r["track_exposures"]
            for d in r.get("workflows", []):
                flag, which = d["name"].split(":")
                if not d["correct"]:
                    failures.append(f"workflow {profile} {d['name']} exposures={exp}: variant {d['variant']}, expected {d['expected_variant']}")
                    continue
                if which != "matching":
                    continue
                s = d["stats"]
                name = f"ios-{profile}-evaluation-{flag}-exposures-{'on' if exp else 'off'}"
                w.write(name, "workflow", profile, "evaluation", [0], "ns", {"context_switch": d["context_switch_ms"]}, exp,
                        workflow=flag,
                        extra={"variant": d["variant"], "expected_variant": d["expected_variant"], "reason": d["reason"],
                               "stats_ns": s, "phases_unit": "ms",
                               "non_matching_checks": [x for x in r["workflows"] if x["name"] == f"{flag}:non_matching"
                                                       and (x.pop("stats", None) or True)]})
                patch(args.out, name, {"n": s["n"], "p50": s["p50"], "p90": s["p90"], "p99": s["p99"]})
    print(json.dumps({"written": len(w.written), "failures": failures}, indent=1))


def patch(out, name, values):
    """Sets n and percentiles from the in-app summary (the raw samples stay in the app)."""
    path = os.path.join(out, f"{name}.json")
    record = json.loads(open(path).read())
    record.update(values)
    with open(path, "w") as f:
        f.write(json.dumps(record, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
