terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = ">= 0.9.9, < 0.10"
    }
  }
}

variable "lab" {
  type = object({
    vg       = string
    bridge   = string
    seed_dir = string
    nodes    = map(object({ ip = string, mac = string }))
  })
  validation {
    condition     = length(distinct([for n in var.lab.nodes : n.ip])) == length(var.lab.nodes) && length(distinct([for n in var.lab.nodes : lower(n.mac)])) == length(var.lab.nodes) && alltrue([for n in var.lab.nodes : can(cidrnetmask("${n.ip}/32")) && can(regex("^52:54:00(:[a-f0-9]{2}){3}$", n.mac))])
    error_message = "Use unique IPv4 addresses and unique lowercase QEMU MAC addresses."
  }
}

variable "memory_mib" {
  type    = number
  default = 8192
}
variable "vcpu" {
  type    = number
  default = 3
}

resource "libvirt_domain" "node" {
  for_each    = var.lab.nodes
  name        = each.key
  type        = "kvm"
  running     = true
  autostart   = true
  memory      = var.memory_mib
  memory_unit = "MiB"
  vcpu        = var.vcpu
  cpu         = { mode = "host-passthrough" }
  features    = { acpi = true }
  os          = { type = "hvm", type_arch = "x86_64", type_machine = "q35" }
  devices = {
    disks = [
      {
        device = "disk"
        driver = { name = "qemu", type = "raw", cache = "none" }
        source = { block = { dev = "/dev/${var.lab.vg}/${each.key}" } }
        target = { dev = "vda", bus = "virtio" }
      },
      {
        device    = "cdrom"
        read_only = true
        driver    = { name = "qemu", type = "raw" }
        source    = { file = { file = "${var.lab.seed_dir}/${each.key}.iso" } }
        target    = { dev = "sda", bus = "sata" }
      }
    ]
    interfaces = [{
      mac    = { address = each.value.mac }
      model  = { type = "virtio" }
      source = { bridge = { bridge = var.lab.bridge } }
    }]
    consoles = [{ target = { type = "serial", port = 0 } }]
  }
}

output "nodes" {
  value = { for name, vm in libvirt_domain.node : name => {
    hostname   = vm.name
    private_ip = var.lab.nodes[name].ip
    ssh_host   = var.lab.nodes[name].ip
    ssh_user   = "debian"
  } }
}
