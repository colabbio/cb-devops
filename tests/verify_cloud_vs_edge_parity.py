#!/usr/bin/env python3
"""Automated E2E verification of Flagship `.cbundle` packaging and Cloud <-> Air-Gapped Edge parity."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path

import jsonschema
import yaml

DEVOPS_ROOT = Path(__file__).resolve().parent.parent
WORKSPACE_ROOT = DEVOPS_ROOT.parent
SPECS_ROOT = WORKSPACE_ROOT / "cb-specs"
FLAGSHIP_DIR = DEVOPS_ROOT / "flagship/prad-multicenter"
CBUNDLE_SCRIPT = DEVOPS_ROOT / "scripts/colabbio-cbundle.sh"


def main() -> int:
    # 1. Validate study.yaml against canonical study.v1.1.schema.json
    study_schema = json.loads((SPECS_ROOT / "schemas/study.v1.1.schema.json").read_text(encoding="utf-8"))
    study_doc = yaml.safe_load((FLAGSHIP_DIR / "study.yaml").read_text(encoding="utf-8"))
    jsonschema.Draft202012Validator(study_schema).validate(study_doc)
    assert study_doc["privacy"]["min_cohort_k"] >= 5
    assert study_doc["privacy"]["encrypt_model_weights"] is True
    print("[PASS] Flagship study.yaml validated against study.v1.1.schema.json (k>=5, encrypted weights).")

    # 2. Verify Cloud vs Edge VFS source parity (identical logical mount contract `/mnt/medvfs` + `wsi/` output)
    cloud_vfs = yaml.safe_load((FLAGSHIP_DIR / "vfs.cloud.yaml").read_text(encoding="utf-8"))
    edge_vfs = yaml.safe_load((FLAGSHIP_DIR / "vfs.edge.yaml").read_text(encoding="utf-8"))
    assert cloud_vfs["mount"]["path"] == edge_vfs["mount"]["path"] == "/mnt/medvfs"
    assert cloud_vfs["mount"]["readonly"] is True and edge_vfs["mount"]["readonly"] is True
    print("[PASS] Cloud S3 TCGA and Hospital Edge VFS overlays expose identical read-only /mnt/medvfs contract.")

    # 3. Package, verify, and tamper-test the air-gapped .cbundle
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        bundle_out = tmp_path / "flagship-prad-multicenter.cbundle"

        subprocess.run(
            [
                "bash",
                str(CBUNDLE_SCRIPT),
                "build",
                "--study", str(FLAGSHIP_DIR / "study.yaml"),
                "--vfs", str(FLAGSHIP_DIR / "vfs.edge.yaml"),
                "--proxy", str(FLAGSHIP_DIR / "proxy.edge.yaml"),
                "--app", str(SPECS_ROOT / "catalog/apps/qupath-spatial-mil-app.yaml"),
                "--model", str(SPECS_ROOT / "catalog/models/h-optimus-spatial-prad-model.yaml"),
                "--output", str(bundle_out),
            ],
            check=True,
        )
        subprocess.run(["bash", str(CBUNDLE_SCRIPT), "verify", str(bundle_out)], check=True)
        print("[PASS] Air-gapped .cbundle built and cryptographically verified.")

        # 4. Verify tampered bundle is rejected
        bundle_out.write_bytes(bundle_out.read_bytes() + b"tamper")
        res = subprocess.run(["bash", str(CBUNDLE_SCRIPT), "verify", str(bundle_out)], capture_output=True)
        assert res.returncode != 0, "Tampered .cbundle must fail verification!"
        print("[PASS] Tampered .cbundle rejected with non-zero security exit code.")

        # 5. Verify plaintext secret guard rejects leaked credentials
        bad_proxy = tmp_path / "bad_proxy.yaml"
        bad_proxy.write_text("password: SuperSecretHospitalPassword123\n", encoding="utf-8")
        res_secret = subprocess.run(
            [
                "bash",
                str(CBUNDLE_SCRIPT),
                "build",
                "--study", str(FLAGSHIP_DIR / "study.yaml"),
                "--vfs", str(FLAGSHIP_DIR / "vfs.edge.yaml"),
                "--proxy", str(bad_proxy),
                "--output", str(tmp_path / "bad.cbundle"),
            ],
            capture_output=True,
        )
        assert res_secret.returncode != 0, "Plaintext secret must be rejected!"
        print("[PASS] Plaintext credential leak guard verified.")

    print("All Cloud <-> Air-Gapped Edge parity and .cbundle checks PASSED.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
