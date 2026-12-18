output "nodes" {
  value = { for name, vm in libvirt_domain.node : name => {
    hostname   = vm.name
    private_ip = var.nodes[name].ip
    ssh_host   = var.nodes[name].ip
    ssh_user   = var.guest_user
  } }
}
