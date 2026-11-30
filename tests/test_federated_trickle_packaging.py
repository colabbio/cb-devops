#!/usr/bin/env python3
"""
End-to-End Verification Suite for CB-PLAN-FED-DIST-001 (Trickle-Down Federated Model
Distribution Daemon, Ephemeral FL Round Sidecar, and Helm Chart cb-node v0.3.0).
"""

import hashlib
import http.server
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DOCKER_DIR = REPO_ROOT / "docker" / "federated-trickle"
CHART_DIR = REPO_ROOT / "cluster" / "charts" / "cb-node"

sys.path.insert(0, str(DOCKER_DIR))
import trickle_down_daemon  # noqa: E402


class FederatedTricklePackagingTest(unittest.TestCase):

    def test_trickle_down_sync_onnx_export_triton_reload_and_dpo_revocation_guard(self):
        weights_payload = b'{"arch":"AttentionMIL","backbone":"H-optimus-0","epoch":25}'
        weights_sha256 = hashlib.sha256(weights_payload).hexdigest()

        state = {
            "grant_revoked": False,
            "mlflow_calls": [],
            "triton_loaded": [],
        }

        class MockEcosystemHandler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass

            def do_GET(self):
                if self.path == "/feed":
                    body = json.dumps({
                        "models": [{
                            "model_name": "hrd_abmil_prad",
                            "version": "2.1.0",
                            "triton_version": 1,
                            "feature_dim": 1024,
                            "num_classes": 2,
                            "weights_url": f"http://127.0.0.1:{self.server.server_port}/weights.pt",
                            "sha256": weights_sha256,
                        }]
                    }).encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.end_headers()
                    self.wfile.write(body)
                elif self.path == "/weights.pt":
                    self.send_response(200)
                    self.end_headers()
                    self.wfile.write(weights_payload)
                elif self.path.endswith("/api/v1/a2ui/workspaces/mlops/envelope"):
                    body = json.dumps({"grantRevoked": state["grant_revoked"]}).encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.end_headers()
                    self.wfile.write(body)
                else:
                    self.send_response(404)
                    self.end_headers()

            def do_POST(self):
                if "/api/2.0/mlflow/" in self.path:
                    state["mlflow_calls"].append(self.path)
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.end_headers()
                    self.wfile.write(b'{"status":"ok"}')
                elif self.path == "/v2/repository/models/hrd_abmil_prad/load":
                    state["triton_loaded"].append("hrd_abmil_prad")
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.end_headers()
                    self.wfile.write(b"{}")
                else:
                    self.send_response(404)
                    self.end_headers()

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockEcosystemHandler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()

        tmp_repo = Path(tempfile.mkdtemp(prefix="cb_triton_test_"))
        try:
            base_url = f"http://127.0.0.1:{server.server_port}"

            class Args:
                upstream_feed_url = f"{base_url}/feed"
                airgap_dir = ""
                control_plane_url = base_url
                local_mlflow_url = base_url
                triton_url = base_url
                triton_repo = str(tmp_repo)
                tenant_id = "hospital-lafe"
                grant_id = "GRANT-2026-LAFE-001"
                auth_token = "dev-token"

            receipts = trickle_down_daemon.run_poll_cycle(Args)
            self.assertEqual(len(receipts), 1)
            self.assertEqual(receipts[0]["tritonReloadStatus"], "TRITON_EXPLICIT_HOT_RELOAD_OK")
            self.assertEqual(receipts[0]["localMlflowStatus"], "REGISTERED_LOCAL_MLFLOW")
            self.assertIn("hrd_abmil_prad", state["triton_loaded"])
            self.assertEqual(len(state["mlflow_calls"]), 2)

            pbtxt = (tmp_repo / "hrd_abmil_prad" / "config.pbtxt").read_text(encoding="utf-8")
            self.assertIn('name: "hrd_abmil_prad"', pbtxt)
            self.assertIn('name: "pac_scores"', pbtxt)
            self.assertTrue((tmp_repo / "hrd_abmil_prad" / "1" / "model.onnx").is_file())
            self.assertTrue((tmp_repo / "hrd_abmil_prad" / "1" / "lineage_receipt.json").is_file())

            # Simulate DPO Grant Revocation -> daemon MUST block deployment
            state["grant_revoked"] = True
            with self.assertRaises(PermissionError):
                trickle_down_daemon.run_poll_cycle(Args)
        finally:
            server.shutdown()
            server.server_close()
            shutil.rmtree(tmp_repo, ignore_errors=True)

    def test_ephemeral_federated_sidecar_multiround_delta_and_ram_cleanup(self):
        agg_state = {
            "round": 1,
            "total": 2,
            "weights": {"parameters": {"attn.weight": [0.10, -0.20, 0.50]}},
            "submissions": [],
        }

        class MockAggregatorHandler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass

            def do_GET(self):
                if self.path == "/weights":
                    body = json.dumps({
                        "current_round": agg_state["round"],
                        "total_rounds": agg_state["total"],
                        "weights": agg_state["weights"],
                    }).encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.end_headers()
                    self.wfile.write(body)

            def do_POST(self):
                if self.path == "/submit":
                    raw = self.rfile.read(int(self.headers.get("Content-Length", "0")))
                    sub = json.loads(raw.decode("utf-8"))
                    agg_state["submissions"].append(sub)
                    agg_state["weights"] = sub["weights"]
                    agg_state["round"] += 1
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.end_headers()
                    self.wfile.write(b'{"status":"success"}')

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockAggregatorHandler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()

        tmp_dir = Path(tempfile.mkdtemp(prefix="cb_fl_ram_"))
        trainer_script = tmp_dir / "mock_trainer.py"
        trainer_script.write_text(
            "import argparse, json\n"
            "p = argparse.ArgumentParser()\n"
            "p.add_argument('--resume'); p.add_argument('--out'); p.add_argument('--epoch-id')\n"
            "a = p.parse_args()\n"
            "d = json.loads(open(a.resume).read())\n"
            "d['parameters']['attn.weight'] = [round(v + 0.05, 4) for v in d['parameters']['attn.weight']]\n"
            "open(a.out, 'w').write(json.dumps(d))\n",
            encoding="utf-8",
        )
        exchange_dir = tmp_dir / "exchange"

        try:
            cmd = [
                sys.executable,
                str(DOCKER_DIR / "federated_round_sidecar.py"),
                "--client-id=hosp-lafe-val",
                f"--aggregator-url=http://127.0.0.1:{server.server_port}",
                f"--tenant-command={sys.executable} {trainer_script}",
                f"--shared-dir={exchange_dir}",
                "--grant-id=GRANT-2026-LAFE-001",
                "--dp-sigma=0.0",
                "--wipe-shared-dir",
            ]
            res = subprocess.run(cmd, capture_output=True, text=True, check=True)
            self.assertIn("Completed all 2 federated rounds", res.stdout)
            self.assertEqual(len(agg_state["submissions"]), 2)
            self.assertEqual(agg_state["submissions"][0]["delta"]["attn.weight"], [0.05, 0.05, 0.05])
            # Verify RAM directory was wiped on exit
            self.assertFalse(exchange_dir.exists())
        finally:
            server.shutdown()
            server.server_close()
            shutil.rmtree(tmp_dir, ignore_errors=True)

    def test_helm_chart_lint_and_template_rendering(self):
        helm_bin = shutil.which("helm") or ("/snap/bin/helm" if Path("/snap/bin/helm").exists() else None)
        self.assertTrue((DOCKER_DIR / "Dockerfile").is_file())
        if helm_bin:
            lint = subprocess.run([helm_bin, "lint", str(CHART_DIR)], capture_output=True, text=True, check=True)
            self.assertIn("0 chart(s) failed", lint.stdout)

            rendered = subprocess.run(
                [helm_bin, "template", "lafe-edge", str(CHART_DIR), "--set", "federatedTrainingJob.enabled=true"],
                capture_output=True,
                text=True,
                check=True,
            ).stdout
            self.assertIn("name: lafe-edge-triton-models-pvc", rendered)
            self.assertIn("name: lafe-edge-triton-server", rendered)
            self.assertIn("--model-control-mode=poll", rendered)
            self.assertIn("name: lafe-edge-trickle-down-daemon", rendered)
            self.assertIn('name: "lafe-edge-fl-round-sync"', rendered)
            self.assertIn("medium: Memory", rendered)
            # Verify rootless HostToContainer DaemonSet CSI projection & PodSecurity restricted (cb-devops#19)
            self.assertIn("name: lafe-edge-medvfs-node-publisher", rendered)
            self.assertIn("mountPropagation: Bidirectional", rendered)
            self.assertIn("mountPropagation: HostToContainer", rendered)
            self.assertIn("runAsNonRoot: true", rendered)
            self.assertIn("allowPrivilegeEscalation: false", rendered)
            # Verify invariant Kubernetes Service DNS names & selector switching (cb-devops#17)
            self.assertIn("name: cb-fhir", rendered)
            self.assertIn("name: cb-orthanc", rendered)
            self.assertIn("name: cb-omero", rendered)
            self.assertIn("name: cb-omop-db", rendered)

            rendered_local = subprocess.run(
                [
                    helm_bin,
                    "template",
                    "biobank-edge",
                    str(CHART_DIR),
                    "--set",
                    "clinicalProtocols.omero.mode=local",
                    "--set",
                    "clinicalProtocols.omop.mode=local",
                ],
                capture_output=True,
                text=True,
                check=True,
            ).stdout
            self.assertIn("app: cb-local-omero-web", rendered_local)
            self.assertIn("app: cb-local-omop-postgres", rendered_local)

        edge_vfs = (REPO_ROOT / "flagship" / "prad-multicenter" / "vfs.edge.yaml").read_text(encoding="utf-8")
        self.assertIn('upstream_ref: "proxy://omero"', edge_vfs)
        self.assertIn('upstream_ref: "proxy://fhir"', edge_vfs)
        self.assertNotIn("secret_ref:", edge_vfs)
        self.assertNotIn("hospital.internal", edge_vfs)


if __name__ == "__main__":
    unittest.main()
