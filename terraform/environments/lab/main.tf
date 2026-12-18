locals {
  site = jsondecode(file("${path.module}/environment.json"))
}

provider "libvirt" {
  uri = "qemu+sshcmd://${local.site.hypervisor}/system"
}

data "libvirt_node_info" "host" {}

module "cluster" {
  source     = "../../modules/libvirt"
  bridge     = local.site.bridge
  guest_user = local.site.guest_user
  nodes = {
    for name, node in local.site.nodes : name => merge(node, {
      disk_path = "/dev/${local.site.vg}/${name}"
      data_path = "/dev/${local.site.vg}/${name}-data"
      seed_path = "${local.site.seed_dir}/${name}.iso"
    })
  }
}
