#!/usr/bin/env python3
"""
ColabBio Ephemeral Federated Learning Round Sidecar (CB-PLAN-FED-DIST-001 §A).

Runs inside a short-lived Kubernetes Job sharing a RAM-backed emptyDir (/dev/shm/federated-exchange)
with the isolated tenant training container. Coordinates global weight pull, 1-epoch local training,
weight delta calculation + optional Gaussian Differential Privacy noise, and egress-only delta
submission over Tailscale/HTTPS 443, wiping RAM state upon Job completion.
"""

import argparse
import json
import os
import random
import shutil
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def http_get_json(url: str, headers: dict) -> dict | None:
    req = urllib.request.Request(url, headers=headers, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None


def http_post_json(url: str, payload: dict, headers: dict) -> dict | None:
    hdrs = dict(headers)
    hdrs["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=json.dumps(payload).encode("utf-8"), headers=hdrs, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        print(f"[FL Sidecar] POST error to {url}: {exc}", file=sys.stderr)
        return None


def compute_delta(orig_params: dict, opt_params: dict, dp_sigma: float, rng: random.Random) -> dict:
    deltas = {}
    for key, orig_vals in orig_params.items():
        opt_vals = opt_params.get(key, orig_vals)
        if isinstance(orig_vals, list) and isinstance(opt_vals, list):
            d = []
            for o, n in zip(orig_vals, opt_vals):
                noise = rng.gauss(0.0, dp_sigma) if dp_sigma > 0.0 else 0.0
                d.append(round((float(n) - float(o)) + noise, 6))
            deltas[key] = d
    return deltas


def run_federated_job(args) -> int:
    shared_dir = Path(args.shared_dir)
    shared_dir.mkdir(parents=True, exist_ok=True)
    weights_file = shared_dir / "weights.json"

    headers = {
        "Authorization": f"Bearer {args.auth_token}",
        "X-ColabBio-Grant-Id": args.grant_id,
        "X-ColabBio-Client-Id": args.client_id,
    }
    rng = random.Random(args.seed)
    completed_rounds = 0

    try:
        while True:
            state = http_get_json(args.aggregator_url.rstrip("/") + "/weights", headers)
            if state is None:
                if args.max_retries <= 0:
                    raise RuntimeError("Aggregator unreachable")
                args.max_retries -= 1
                time.sleep(0.5)
                continue

            current_round = int(state["current_round"])
            total_rounds = int(state["total_rounds"])
            global_weights = state["weights"]

            if current_round > total_rounds:
                print(f"[FL Sidecar] Completed all {total_rounds} federated rounds.")
                break

            if current_round > completed_rounds:
                weights_file.write_text(json.dumps(global_weights, indent=2), encoding="utf-8")
                cmd = f"{args.tenant_command} --resume {weights_file} --out {weights_file} --epoch-id {current_round}"
                res = subprocess.run(cmd, shell=True, capture_output=True, text=True)
                if res.returncode != 0:
                    print(res.stderr, file=sys.stderr)
                    return res.returncode

                updated_weights = json.loads(weights_file.read_text(encoding="utf-8"))
                delta = compute_delta(
                    global_weights.get("parameters", {}),
                    updated_weights.get("parameters", {}),
                    args.dp_sigma,
                    rng,
                )
                submit_res = http_post_json(
                    args.aggregator_url.rstrip("/") + "/submit",
                    {
                        "client_id": args.client_id,
                        "grant_id": args.grant_id,
                        "round": current_round,
                        "delta": delta,
                        "weights": updated_weights,
                    },
                    headers,
                )
                if submit_res and submit_res.get("status") == "success":
                    completed_rounds = current_round
                else:
                    return 1
            else:
                time.sleep(0.2)
    finally:
        # Double Sovereignty & Hygiene: wipe RAM checkpoint upon Job exit
        if weights_file.exists():
            weights_file.unlink()
        if args.wipe_shared_dir and shared_dir.exists():
            shutil.rmtree(shared_dir, ignore_errors=True)

    return 0


def parse_args():
    p = argparse.ArgumentParser(description="ColabBio Ephemeral Federated Learning Round Sidecar")
    p.add_argument("--client-id", required=True)
    p.add_argument("--aggregator-url", required=True)
    p.add_argument("--tenant-command", required=True)
    p.add_argument("--shared-dir", default=os.getenv("COLABBIO_FL_SHARED_DIR", "/dev/shm/federated-exchange"))
    p.add_argument("--grant-id", default=os.getenv("COLABBIO_COHORT_GRANT_ID", "GRANT-2026-LAFE-001"))
    p.add_argument("--auth-token", default=os.getenv("COLABBIO_AUTH_TOKEN", "dev-token"))
    p.add_argument("--dp-sigma", type=float, default=float(os.getenv("COLABBIO_DP_SIGMA", "0.0")))
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--max-retries", type=int, default=5)
    p.add_argument("--wipe-shared-dir", action="store_true", help="Remove shared directory on exit")
    return p.parse_args()


if __name__ == "__main__":
    sys.exit(run_federated_job(parse_args()))
