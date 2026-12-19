#!/usr/bin/env python3
"""Non-IID TCGA-PRAD Tissue Source Site (TSS) partitioner for CB-PLAN-MULTI-LEVEL-CONJECTURE-PILOT-074.

Splits TCGA-PRAD cribriform prostate adenocarcinoma data by distinct Tissue Source Sites (TSS)
into two isolated simulated hospital partitions:
  - hospital-a: Predominantly localized stage / distinct scanner batch (TSS: CH, EJ, G9, HC)
  - hospital-b: Higher-grade cribriform-enriched cohort / shifted batch (TSS: KC, KK, V1, VN, XK)

The Non-IID design guarantees realistic inter-hospital divergence so that:
  - True mechanistic pathway conjectures (e.g., DNA_REPAIR_HRD, PTEN_PI3K_LOSS) replicate across both sites.
  - Batch-confounded or site-specific hypotheses (e.g., STROMAL_SCANNER_ARTIFACT, AR_V7_HIGH_GRADE_ONLY)
    hold in one hospital and fail in the other, exercising negative experimental memory.

Supports either an existing --input-csv or deterministic synthetic cohort generation (--generate-synthetic).
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import random
from pathlib import Path
from typing import Any

HOSPITAL_A_TSS = {"CH", "EJ", "G9", "HC"}
HOSPITAL_B_TSS = {"KC", "KK", "V1", "VN", "XK"}

PATHWAYS = [
    "DNA_REPAIR_HRD",
    "PTEN_PI3K_LOSS",
    "AR_V7_SIGNALING",
    "STROMAL_IMMUNE_INFILTRATION",
    "HYPOXIA_EMT",
    "SCANNER_STAIN_ARTIFACT",
]

TREATMENTS = ["RADICAL_PROSTATECTOMY", "ADT_PLUS_RT", "PARP_INHIBITOR", "ACTIVE_SURVEILLANCE"]


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _sigmoid(x: float) -> float:
    return 1.0 / (1.0 + math.exp(-max(min(x, 20.0), -20.0)))


def generate_synthetic_records(n_per_site: int = 80, seed: int = 2026074) -> list[dict[str, Any]]:
    """Generate a deterministic Non-IID TCGA-PRAD-like cribriform cohort."""
    rng = random.Random(seed)
    records: list[dict[str, Any]] = []

    for site_label, tss_pool, is_high_grade in [
        ("hospital-a", sorted(HOSPITAL_A_TSS), False),
        ("hospital-b", sorted(HOSPITAL_B_TSS), True),
    ]:
        scanner_batch = "aperio_gt450_batch1" if not is_high_grade else "hamamatsu_s360_batch2"
        for idx in range(n_per_site):
            tss = tss_pool[idx % len(tss_pool)]
            patient_id = f"TCGA-{tss}-{1000 + idx:04d}"
            gleason = rng.choices(
                ["3+4", "4+3", "4+4", "4+5"],
                weights=[0.45, 0.35, 0.15, 0.05] if not is_high_grade else [0.15, 0.25, 0.35, 0.25],
            )[0]
            cribriform_present = 1 if rng.random() < (0.38 if not is_high_grade else 0.62) else 0
            abmil_attention = round(
                min(0.99, max(0.05, (0.68 if cribriform_present else 0.28) + rng.gauss(0, 0.12))), 4
            )
            pac_uncertainty = round(
                min(0.95, max(0.08, (0.42 if cribriform_present else 0.22) + (0.08 if is_high_grade else 0.0) + rng.gauss(0, 0.09))),
                4,
            )

            # True cross-site mechanistic signals (replicate in BOTH Hospital A and B)
            dna_repair = round(0.65 * cribriform_present + 0.30 * abmil_attention + rng.gauss(0, 0.15), 4)
            pten_pi3k = round(0.55 * cribriform_present + 0.25 * abmil_attention + rng.gauss(0, 0.18), 4)

            # Divergent / Non-IID signals (trigger negative memory across sites!)
            # AR_V7 behaves strongly in Hospital A (localized ADT) but weakly/inverted in Hospital B
            ar_v7 = round(
                (0.55 * cribriform_present + 0.25 * abmil_attention)
                if not is_high_grade
                else (-0.25 * cribriform_present + 0.10),
                4,
            )
            ar_v7 = round(ar_v7 + rng.gauss(0, 0.16), 4)

            # Scanner stain artifact correlates strongly in Hospital A only
            scanner_artifact = round(
                (0.60 * abmil_attention if not is_high_grade else -0.35 * abmil_attention) + rng.gauss(0, 0.18),
                4,
            )

            # Stromal immune & hypoxia moderate
            stromal_immune = round(
                (0.32 if not is_high_grade else 0.02) * cribriform_present + rng.gauss(0, 0.22), 4
            )
            hypoxia_emt = round(0.40 * cribriform_present + 0.20 * (1 if is_high_grade else 0) + rng.gauss(0, 0.17), 4)

            # Clinical treatment & response (OMOP outcome)
            treatment = rng.choices(
                TREATMENTS,
                weights=[0.45, 0.25, 0.15, 0.15] if not is_high_grade else [0.20, 0.45, 0.25, 0.10],
            )[0]

            # Outcome driven positively by DNA_REPAIR_HRD and PTEN_PI3K_LOSS in BOTH hospitals,
            # while AR_V7 and SCANNER_STAIN_ARTIFACT diverge across sites.
            logit = (
                -0.3
                + 1.35 * dna_repair
                + 1.15 * pten_pi3k
                + (1.20 if not is_high_grade else -0.90) * ar_v7
                + (1.10 if not is_high_grade else -0.80) * scanner_artifact
                + 0.45 * hypoxia_emt
                + rng.gauss(0, 0.45)
            )
            treatment_response = 1 if rng.random() < _sigmoid(logit) else 0
            bcr_months = round(max(3.0, 48.0 - 18.0 * treatment_response + rng.gauss(0, 8.0)), 1)

            records.append(
                {
                    "patient_id": patient_id,
                    "tss": tss,
                    "site_hint": site_label,
                    "scanner_batch": scanner_batch,
                    "gleason_score": gleason,
                    "cribriform_present": cribriform_present,
                    "abmil_attention": abmil_attention,
                    "pac_uncertainty": pac_uncertainty,
                    "treatment_concept": treatment,
                    "treatment_response": treatment_response,
                    "bcr_months": bcr_months,
                    "pathway_DNA_REPAIR_HRD": dna_repair,
                    "pathway_PTEN_PI3K_LOSS": pten_pi3k,
                    "pathway_AR_V7_SIGNALING": ar_v7,
                    "pathway_STROMAL_IMMUNE_INFILTRATION": stromal_immune,
                    "pathway_HYPOXIA_EMT": hypoxia_emt,
                    "pathway_SCANNER_STAIN_ARTIFACT": scanner_artifact,
                }
            )
    return records


def write_partition(out_dir: Path, hospital_id: str, rows: list[dict[str, Any]]) -> dict[str, Any]:
    out_dir.mkdir(parents=True, exist_ok=True)
    clinical_path = out_dir / "clinical_omop.csv"
    embeddings_path = out_dir / "embeddings.json"

    clinical_cols = [
        "patient_id",
        "tss",
        "scanner_batch",
        "gleason_score",
        "cribriform_present",
        "treatment_concept",
        "treatment_response",
        "bcr_months",
    ]
    with clinical_path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=clinical_cols)
        writer.writeheader()
        for r in rows:
            writer.writerow({c: r[c] for c in clinical_cols})

    # Compact H-optimus-0 / abMIL derived feature projections (no large binaries)
    emb_payload = {
        "hospital_id": hospital_id,
        "encoder": "H-optimus-0+abMIL-virtual-spatial",
        "record_count": len(rows),
        "slides": [
            {
                "patient_id": r["patient_id"],
                "tss": r["tss"],
                "abmil_attention": float(r["abmil_attention"]),
                "pac_uncertainty": float(r["pac_uncertainty"]),
                "pathways": {p: float(r[f"pathway_{p}"]) for p in PATHWAYS},
            }
            for r in rows
        ],
    }
    embeddings_path.write_text(json.dumps(emb_payload, indent=2), encoding="utf-8")

    return {
        "hospital_id": hospital_id,
        "patient_count": len(rows),
        "tss_codes": sorted({r["tss"] for r in rows}),
        "cribriform_rate": round(sum(int(r["cribriform_present"]) for r in rows) / max(len(rows), 1), 4),
        "files": {
            "clinical_omop.csv": {"sha256": _sha256_file(clinical_path)},
            "embeddings.json": {"sha256": _sha256_file(embeddings_path)},
        },
    }


def partition_records(records: list[dict[str, Any]], output_root: Path) -> dict[str, Any]:
    hosp_a: list[dict[str, Any]] = []
    hosp_b: list[dict[str, Any]] = []
    for r in records:
        tss = str(r.get("tss", "")).upper()
        if tss in HOSPITAL_A_TSS:
            hosp_a.append(r)
        elif tss in HOSPITAL_B_TSS:
            hosp_b.append(r)
        else:
            # Deterministic TSS hash fallback for arbitrary real TCGA TSS codes
            bucket = int(hashlib.sha256(tss.encode("utf-8")).hexdigest(), 16) % 2
            (hosp_a if bucket == 0 else hosp_b).append(r)

    manifest = {
        "pilot_id": "CB-PLAN-MULTI-LEVEL-CONJECTURE-PILOT-074",
        "split_strategy": "non_iid_tcga_tss",
        "partitions": {
            "hospital-a": write_partition(output_root / "hospital-a", "hospital-a", hosp_a),
            "hospital-b": write_partition(output_root / "hospital-b", "hospital-b", hosp_b),
        },
    }
    manifest_path = output_root / "partition_manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    return manifest


def main() -> None:
    parser = argparse.ArgumentParser(description="Non-IID TCGA-PRAD TSS partitioner")
    parser.add_argument("--input-csv", type=Path, help="Optional real TCGA-PRAD CSV input")
    parser.add_argument("--output-dir", type=Path, default=Path("local/pilot-074-data"))
    parser.add_argument("--n-per-site", type=int, default=80)
    parser.add_argument("--seed", type=int, default=2026074)
    args = parser.parse_args()

    if args.input_csv and args.input_csv.exists():
        with args.input_csv.open("r", encoding="utf-8") as fh:
            records = list(csv.DictReader(fh))
    else:
        records = generate_synthetic_records(n_per_site=args.n_per_site, seed=args.seed)

    manifest = partition_records(records, args.output_dir)
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
