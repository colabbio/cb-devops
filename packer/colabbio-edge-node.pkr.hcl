packer {
  required_plugins {
    qemu = {
      version = ">= 1.0.9"
      source  = "github.com/hashicorp/qemu"
    }
  }
}

variable "bundle_path" {
  type    = string
  default = "../scripts/colabbio-offline-bundle-v1.tar.gz"
}

source "qemu" "colabbio_node" {
  iso_url          = "https://releases.ubuntu.com/22.04.4/ubuntu-22.04.4-live-server-amd64.iso"
  iso_checksum     = "45f873de9f8cb637345d6e66a583762730bbea30277ef7b32c9c3bd6700a32b2"
  output_directory = "output-colabbio"
  shutdown_command = "echo 'packer' | sudo -S shutdown -P now"
  disk_size        = "50G"
  format           = "qcow2"
  accelerator      = "kvm"
  http_directory   = "http"
  ssh_username     = "ubuntu"
  ssh_password     = "ubuntu"
  ssh_timeout      = "30m"
  vm_name          = "colabbio-edge-node.qcow2"
  net_device       = "virtio-net"
  disk_interface   = "virtio"
  memory           = 16384
  cpus             = 8
  headless         = true
  boot_wait        = "5s"
  boot_command = [
    "<wait>",
    "e<wait>",
    "<down><down><down><end>",
    " autoinstall ds=\"nocloud-net;s=http://{{ .HTTPIP }}:{{ .HTTPPort }}/\"",
    "<f10>"
  ]
}

build {
  sources = ["source.qemu.colabbio_node"]

  # 1. Upload the offline bundle to the VM
  provisioner "file" {
    source      = var.bundle_path
    destination = "/tmp/colabbio-offline-bundle.tar.gz"
  }

  # 2. Extract and run the offline installer
  provisioner "shell" {
    inline = [
      "echo 'Extracting ColabBio Bundle...'",
      "cd /tmp",
      "tar -xzf colabbio-offline-bundle.tar.gz",
      "cd colabbio-offline-bundle-v1",
      "echo 'Running node initialization in offline mode...'",
      "sudo ./colabbio-node-init.sh --role master --offline",
      "echo 'Cleanup...'",
      "rm -rf /tmp/colabbio-offline-bundle*"
    ]
  }
}
