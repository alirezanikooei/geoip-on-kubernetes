variable "bridge" {
  type        = string
  description = "Existing Linux bridge for the guest NICs."
}

variable "guest_user" {
  type        = string
  description = "Account provisioned in the guest by cloud-init."
}

variable "nodes" {
  description = "VM hardware and pre-provisioned raw block and NoCloud devices, keyed by stable hostname."
  type = map(object({
    ip         = string
    mac        = string
    vcpu       = number
    memory_mib = number
    disk_path  = string
    data_path  = optional(string)
    seed_path  = string
  }))

  validation {
    condition = length(var.nodes) > 0 && alltrue([
      for name, n in var.nodes : (
        can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", name)) &&
        n.vcpu >= 1 && floor(n.vcpu) == n.vcpu &&
        n.memory_mib >= 1 && floor(n.memory_mib) == n.memory_mib &&
        can(cidrnetmask("${n.ip}/32")) &&
        can(regex("^52:54:00(:[a-f0-9]{2}){3}$", n.mac)) &&
        startswith(n.disk_path, "/dev/") && startswith(n.seed_path, "/")
      )
    ])
    error_message = "Use valid hostnames, positive integer CPU and RAM, IPv4, lowercase QEMU MACs and absolute device paths."
  }

  validation {
    condition = alltrue([for n in var.nodes : n.data_path == null ? true : (
      startswith(n.data_path, "/dev/") &&
      !contains([for other in var.nodes : other.disk_path], n.data_path) &&
      length([for other in var.nodes : other if other.data_path == n.data_path]) == 1
    )])
    error_message = "Data devices must be unique and separate from root devices."
  }

  validation {
    condition = alltrue([
      for attr in ["ip", "mac", "disk_path", "seed_path"] :
      length(distinct([for n in var.nodes : n[attr]])) == length(var.nodes)
    ])
    error_message = "Every node must have a unique address, MAC, disk and seed."
  }
}
