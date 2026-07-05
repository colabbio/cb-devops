import subprocess
import time
import pytest

def run_cmd(cmd):
    result = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    return result

def test_microk8s_running():
    res = run_cmd("microk8s status --wait-ready")
    assert res.returncode == 0, f"MicroK8s not ready: {res.stderr}"

def test_colabbio_namespace_exists():
    res = run_cmd("microk8s kubectl get namespace colabbio")
    assert res.returncode == 0, "Namespace 'colabbio' does not exist."

def test_core_platform_pods_running():
    # Wait up to 5 minutes for pods to be running
    max_retries = 30
    for i in range(max_retries):
        res = run_cmd("microk8s kubectl get pods -n colabbio --no-headers")
        if res.returncode != 0:
            time.sleep(10)
            continue
            
        lines = res.stdout.strip().split('\n')
        all_ready = True
        valid_pods = 0
        for line in lines:
            if not line:
                continue
            # Typical kubectl get pods output: NAME READY STATUS RESTARTS AGE
            parts = line.split()
            if len(parts) >= 3:
                valid_pods += 1
                status = parts[2]
                if status not in ["Running", "Completed"]:
                    all_ready = False
                    break
                    
        if all_ready and valid_pods > 0:
            return # Success
            
        time.sleep(10)
        
    pytest.fail("Pods did not reach Running state within the timeout.")

def test_medvfs_daemon_mounted():
    res = run_cmd("ls /mnt/colabbio/")
    assert res.returncode == 0, "MedVFS mount point /mnt/colabbio/ not found or inaccessible."
