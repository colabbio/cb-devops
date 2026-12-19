"""Stateless Tier-1 Edge Agent for CB-PLAN-MULTI-LEVEL-CONJECTURE-PILOT-074.

Reads ONLY its local read-only MedVFS partition (embeddings.json + clinical_omop.csv)
and executes a two-stage predictive evaluation:
  - Stage A (Morphology -> Molecular/Pathway): abMIL attention + virtual spatial pathway projection + PAC uncertainty.
  - Stage B (Molecular Prediction -> Clinical RWE): correlates predicted pathway signature with OMOP outcomes.

Strict privacy invariant:
  - Enforces k-anonymity (n >= MIN_COHORT_K, default 5).
  - Never returns patient IDs, raw rows, or file paths from other nodes.
"""

from __future__ import annotations

import csv
import json
import math
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from typing import Any

HOSPITAL_ID = os.getenv("HOSPITAL_ID", "hospital-unknown")
MEDVFS_DATA_DIR = Path(os.getenv("MEDVFS_DATA_DIR", "/mnt/medvfs"))
MIN_COHORT_K = max(5, int(os.getenv("MIN_COHORT_K", "5")))
PORT = int(os.getenv("PORT", "8090"))


def _pearson_r(xs: list[float], ys: list[float]) -> float:
    n = len(xs)
    if n < 2:
        return 0.0
    mx = sum(xs) / n
    my = sum(ys) / n
    num = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    dx = math.sqrt(sum((x - mx) ** 2 for x in xs))
    dy = math.sqrt(sum((y - my) ** 2 for y in ys))
    if dx < 1e-12 or dy < 1e-12:
        return 0.0
    return num / (dx * dy)


def _approximate_p_value(r: float, n: int) -> float:
    if n <= 2:
        return 1.0
    r_clamped = max(min(r, 0.9999), -0.9999)
    t_stat = abs(r_clamped) * math.sqrt((n - 2) / max(1e-12, 1.0 - r_clamped * r_clamped))
    # Two-sided normal approximation sufficient for pilot replication gating
    return round(math.erfc(t_stat / math.sqrt(2.0)), 6)


def load_local_partition(data_dir: Path) -> tuple[dict[str, dict[str, Any]], dict[str, dict[str, str]]]:
    emb_path = data_dir / "embeddings.json"
    omop_path = data_dir / "clinical_omop.csv"
    if not emb_path.exists() or not omop_path.exists():
        raise FileNotFoundError(f"Missing MedVFS partition files in {data_dir}")

    emb_raw = json.loads(emb_path.read_text(encoding="utf-8"))
    slides_by_id = {str(s["patient_id"]): s for s in emb_raw.get("slides", [])}

    clinical_by_id: dict[str, dict[str, str]] = {}
    with omop_path.open("r", encoding="utf-8") as fh:
        for row in csv.DictReader(fh):
            clinical_by_id[str(row["patient_id"])] = row
    return slides_by_id, clinical_by_id


def evaluate_conjecture(spec: dict[str, Any], data_dir: Path | None = None, hospital_id: str | None = None) -> dict[str, Any]:
    root = data_dir or MEDVFS_DATA_DIR
    site = hospital_id or HOSPITAL_ID
    min_k = max(MIN_COHORT_K, int(spec.get("minCohortK", MIN_COHORT_K)))
    if "targetPathway" not in spec or not str(spec.get("targetPathway", "")).strip():
        raise ValueError("Missing required field: targetPathway")
    target_pathway = str(spec["targetPathway"])
    endpoint = str(spec.get("clinicalEndpoint", "treatment_response"))
    treatment_filter = spec.get("treatmentFilter")
    min_effect = float(spec.get("minEffectSize", 0.15))
    max_pac = float(spec.get("maxPacUncertainty", 0.65))

    slides_by_id, clinical_by_id = load_local_partition(root)

    xs: list[float] = []
    ys: list[float] = []
    attentions: list[float] = []
    pacs: list[float] = []

    for pid, slide in slides_by_id.items():
        clin = clinical_by_id.get(pid)
        if not clin:
            continue
        if treatment_filter and str(clin.get("treatment_concept", "")).upper() != str(treatment_filter).upper():
            continue
        pathways = slide.get("pathways", {})
        if target_pathway not in pathways:
            continue
        pathway_score = float(pathways[target_pathway])
        att = float(slide.get("abmil_attention", 0.0))
        pac = float(slide.get("pac_uncertainty", 0.0))
        if endpoint == "bcr_months":
            y_val = float(clin.get("bcr_months", 0.0))
        else:
            y_val = float(clin.get("treatment_response", 0.0))

        xs.append(pathway_score)
        ys.append(y_val)
        attentions.append(att)
        pacs.append(pac)

    n = len(xs)
    if n < min_k:
        return {
            "hospitalId": site,
            "conjectureId": spec.get("conjectureId"),
            "conjectureHash": spec.get("conjectureHash"),
            "targetPathway": target_pathway,
            "status": "SUPPRESSED_K_LT_5",
            "suppressed": True,
            "cohortSize": 0,
            "minCohortK": min_k,
            "supported": False,
            "failureReason": f"Cohort subgroup size below k={min_k} privacy threshold",
        }

    r_val = round(_pearson_r(xs, ys), 4)
    p_val = _approximate_p_value(r_val, n)
    mean_att = round(sum(attentions) / n, 4)
    mean_pac = round(sum(pacs) / n, 4)
    mean_pathway = round(sum(xs) / n, 4)

    # Positive mechanistic support requires effect size >= min_effect, p < 0.05, and calibrated PAC
    effect_ok = r_val >= min_effect if endpoint != "bcr_months" else abs(r_val) >= min_effect
    cal_ok = mean_pac <= max_pac
    supported = bool(effect_ok and p_val < 0.05 and cal_ok)

    failure_reason = ""
    if not effect_ok:
        failure_reason = f"Weak/inverted effect size r={r_val} (< {min_effect})"
    elif p_val >= 0.05:
        failure_reason = f"Non-significant p={p_val} (>= 0.05)"
    elif not cal_ok:
        failure_reason = f"High epistemic uncertainty PAC={mean_pac} (> {max_pac})"

    return {
        "hospitalId": site,
        "conjectureId": spec.get("conjectureId"),
        "conjectureHash": spec.get("conjectureHash"),
        "targetPathway": target_pathway,
        "clinicalEndpoint": endpoint,
        "status": "OK",
        "suppressed": False,
        "cohortSize": n,
        "minCohortK": min_k,
        "stageA": {
            "meanAbmilAttention": mean_att,
            "meanPathwayScore": mean_pathway,
            "meanPacUncertainty": mean_pac,
        },
        "stageB": {
            "effectSize": r_val,
            "pValue": p_val,
            "test": spec.get("statisticalTest", "point_biserial_r"),
        },
        "supported": supported,
        "failureReason": failure_reason,
    }


class EdgeAgentHandler(BaseHTTPRequestHandler):
    def _send_json(self, code: int, payload: dict[str, Any]) -> None:
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:
        if self.path == "/health":
            self._send_json(
                200,
                {
                    "status": "ok",
                    "hospitalId": HOSPITAL_ID,
                    "medvfsDirExists": MEDVFS_DATA_DIR.exists(),
                    "minCohortK": MIN_COHORT_K,
                },
            )
        else:
            self._send_json(404, {"error": "not found"})

    def do_POST(self) -> None:
        if self.path == "/evaluate":
            length = int(self.headers.get("Content-Length", "0"))
            spec = json.loads(self.rfile.read(length).decode("utf-8") or "{}")
            try:
                res = evaluate_conjecture(spec)
                self._send_json(200, res)
            except FileNotFoundError as exc:
                self._send_json(503, {"error": str(exc), "hospitalId": HOSPITAL_ID})
            except Exception as exc:
                self._send_json(400, {"error": str(exc), "hospitalId": HOSPITAL_ID})
        else:
            self._send_json(404, {"error": f"unknown endpoint {self.path}"})

    def log_message(self, format: str, *args: Any) -> None:
        return


def main() -> None:
    server = HTTPServer(("0.0.0.0", PORT), EdgeAgentHandler)
    print(f"cb-edge-conjecture-agent ({HOSPITAL_ID}) listening on :{PORT}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
