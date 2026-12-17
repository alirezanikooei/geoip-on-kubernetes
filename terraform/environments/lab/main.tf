terraform {
  required_version = ">= 1.6, < 2.0"

  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "0.9.9"
    }
  }
}

variable "libvirt_uri" {
  description = "Remote system libvirt endpoint using an OpenSSH host alias or user@host."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^qemu\\+sshcmd://[^/[:space:]]+/system$", var.libvirt_uri))
    error_message = "Use qemu+sshcmd://HOST/system for the lab hypervisor."
  }
}

provider "libvirt" {
  uri = var.libvirt_uri
}

data "libvirt_node_info" "host" {}

output "host_cpu_model" {
  description = "Architecture or CPU model reported by the connected hypervisor."
  value       = data.libvirt_node_info.host.cpu_model
}

module "cluster" {
  source = "../../modules/libvirt"
  lab    = jsondecode(file("${path.module}/lab.json"))
}

output "nodes" {
  description = "Guest connection details for Ansible."
  value       = module.cluster.nodes
}
