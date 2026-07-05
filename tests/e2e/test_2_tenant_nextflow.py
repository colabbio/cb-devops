import subprocess
import time
import pytest

def run_cmd(cmd):
    result = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    return result

def test_tenant_pipeline_submits():
    # Initialize mock modules repo locally
    run_cmd("cd /home/ubuntu/cb-nextflow-modules && git init && git add . && git config user.email 'test@example.com' && git config user.name 'Test' && git commit -m 'Test init'")
    
    # Patch YAML for VM environment (namespace, paths, and bypass GCR auth)
    run_cmd("sed -i 's/colabbio-dev/colabbio/g' /home/ubuntu/cb-slidelab-abmil/pipelines/nextflow-runner-job.yaml")
    run_cmd("sed -i 's/colabbio-dev/colabbio/g' /home/ubuntu/cb-slidelab-abmil/pipelines/nextflow.config")
    run_cmd("sed -i 's|/home/jmolmo/git/colabbio|/home/ubuntu|g' /home/ubuntu/cb-slidelab-abmil/pipelines/nextflow-runner-job.yaml")
    run_cmd("find /home/ubuntu -name '*.nf' -exec sed -i 's|gcr.io/prevvy1/colabbio/[^:]*:latest|ubuntu:latest|g' {} +")
    
    # Patch and apply PVCs
    run_cmd("sed -i 's/colabbio-dev/colabbio/g' /home/ubuntu/cb-slidelab-abmil/pipelines/nextflow-work-pvc.yaml")
    res_pvc = run_cmd("microk8s kubectl apply -f /home/ubuntu/cb-slidelab-abmil/pipelines/nextflow-work-pvc.yaml")
    assert res_pvc.returncode == 0, f"Failed to submit Nextflow PVC: {res_pvc.stderr}"
    
    # Create the mock medvfs-wsi-pvc needed by the worker pods in the test environment
    pvc_yaml = """
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: medvfs-wsi-pvc
  namespace: colabbio
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 1Gi
"""
    run_cmd(f"cat <<EOF | microk8s kubectl apply -f -\n{pvc_yaml}\nEOF")
    
    # Submit job
    res = run_cmd("microk8s kubectl apply -f /home/ubuntu/cb-slidelab-abmil/pipelines/nextflow-runner-job.yaml")
    assert res.returncode == 0, f"Failed to submit Nextflow job: {res.stderr}"

def test_tenant_pipeline_completes_mlops():
    # Wait for completion (up to 10 mins)
    res = run_cmd("microk8s kubectl wait --for=condition=complete --timeout=600s job/nextflow-runner -n colabbio")
    if res.returncode != 0:
        print("\n--- NEXTFLOW RUNNER PODS ---")
        pod_res = run_cmd("microk8s kubectl get pods -n colabbio | grep nextflow")
        print(pod_res.stdout)
        
        print("\n--- NEXTFLOW RUNNER LOGS ---")
        log_res = run_cmd("microk8s kubectl logs job/nextflow-runner -n colabbio")
        print(log_res.stdout)
        print(log_res.stderr)
        
        print("\n--- DESCRIBE JOB ---")
        desc_res = run_cmd("microk8s kubectl describe job/nextflow-runner -n colabbio")
        print(desc_res.stdout)
        
        assert False, f"Nextflow job did not complete successfully: {res.stderr}"

    
    # Check logs for MLFLOW_REGISTER
    res = run_cmd("microk8s kubectl logs job/nextflow-runner -n colabbio")
    logs = res.stdout
    
    assert "MLFLOW_REGISTER" in logs, "MLFLOW_REGISTER module was not invoked by the pipeline."
    assert "TRITON_DEPLOY" in logs, "TRITON_DEPLOY module was not invoked by the pipeline."
