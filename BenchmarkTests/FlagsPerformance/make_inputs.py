#!/usr/bin/env python3
"""Builds `inputs.json` for run_bench.py from ffe-system-test-data/performance-suites.

YAML is read with Ruby (Psych), because the system Python has no YAML module.
"""

import argparse
import json
import os
import subprocess

TYPE_MAP = {"BOOLEAN": "boolean", "STRING": "string", "INTEGER": "integer", "NUMERIC": "double", "JSON": "object"}


def load_yaml(path):
    out = subprocess.run(["ruby", "-ryaml", "-rjson", "-e", "puts JSON.generate(YAML.load_file(ARGV[0]))", path],
                         check=True, capture_output=True, text=True).stdout
    return json.loads(out)


def first_context(path):
    with open(path) as f:
        return json.loads(f.readline())


def lookup_keys(ufc_path):
    """One flag key per type: the first key in sort order whose allocations include one without rules."""
    with open(ufc_path) as f:
        flags = json.load(f)
    flags = flags.get("flags", flags)
    keys = {}
    for key in sorted(flags):
        flag = flags[key]
        kind = TYPE_MAP.get(flag.get("variationType"))
        if kind and kind not in keys and any(not a.get("rules") for a in flag.get("allocations", [])):
            keys[kind] = key
    return keys


def workflows(spec):
    result = []
    for flag in spec["flags"]:
        kind = TYPE_MAP[flag["value_type"]]
        for which in ("matching", "non_matching"):
            ctx = flag["contexts"][which]
            result.append({
                "name": f"{flag['key']}:{which}",
                "flag_key": flag["key"],
                "type": kind,
                "targeting_key": ctx["targetingKey"],
                "attributes": ctx.get("attributes") or {},
                "expected_variant": flag["contexts"][f"{which}_variant"],
            })
    return result


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--suites", required=True, help="path to ffe-system-test-data/performance-suites")
    p.add_argument("--profile", action="append", required=True, help="small or large")
    p.add_argument("--large-ufc", help="UFC file for Large (generate.py --profile large)")
    p.add_argument("--lookup-keys", help="JSON file {type: flag key}, used instead of the UFC file")
    p.add_argument("--out", required=True)
    args = p.parse_args()

    wf = workflows(load_yaml(os.path.join(args.suites, "workflows.yaml")))
    profiles = []
    for name in args.profile:
        ufc = os.path.join(args.suites, "ufc", f"{name}.json") if name == "small" else args.large_ufc
        if args.lookup_keys:
            with open(args.lookup_keys) as f:
                keys = json.load(f)
        else:
            keys = lookup_keys(ufc)
        ctx = first_context(os.path.join(args.suites, "contexts", f"{name}.jsonl"))
        profiles.append({
            "name": name,
            "dd_env": f"bench-{name}",
            "token_env": f"BENCH_CLIENT_TOKEN_{name.upper()}",
            "attributes": ctx.get("attributes") or {},
            "lookup_targeting_key": ctx["targetingKey"],
            "probe_key": keys.get("string"),
            "lookup_keys": keys,
            "workflows": wf,
        })
    with open(args.out, "w") as f:
        json.dump({"profiles": profiles}, f, indent=1)


if __name__ == "__main__":
    main()
