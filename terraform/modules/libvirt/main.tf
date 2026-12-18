resource "libvirt_domain" "node" {
  for_each    = var.nodes
  name        = each.key
  type        = "kvm"
  running     = true
  autostart   = true
  memory      = each.value.memory_mib
  memory_unit = "MiB"
  vcpu        = each.value.vcpu
  cpu         = { mode = "host-passthrough" }
  features    = { acpi = true, apic = {} }
  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    type_machine = "q35"
    firmware     = "efi"
    firmware_info = {
      features = [
        # Match libvirt XML order because the provider compares by list index.
        { name = "enrolled-keys", enabled = "no" },
        { name = "secure-boot", enabled = "no" }
      ]
    }
  }
  devices = {
    # Match libvirt XML order: VirtIO disks precede the SATA seed.
    disks = concat([
      {
        device = "disk"
        driver = { name = "qemu", type = "raw", cache = "none" }
        source = { block = { dev = each.value.disk_path } }
        target = { dev = "vda", bus = "virtio" }
      },
      ], each.value.data_path == null ? [] : [{
        device = "disk"
        serial = "k8s-${substr(sha256(each.key), 0, 12)}"
        driver = { name = "qemu", type = "raw", cache = "none" }
        source = { block = { dev = each.value.data_path } }
        target = { dev = "vdb", bus = "virtio" }
      }], [
      {
        device    = "cdrom"
        read_only = true
        driver    = { name = "qemu", type = "raw" }
        source    = { file = { file = each.value.seed_path } }
        target    = { dev = "sda", bus = "sata" }
      }
    ])
    interfaces = [{
      mac    = { address = each.value.mac }
      model  = { type = "virtio" }
      source = { bridge = { bridge = var.bridge } }
    }]
    consoles = [{ target = { type = "serial", port = 0 } }]
  }
}
