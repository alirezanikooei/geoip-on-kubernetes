output "host_cpu_model" {
  description = "Architecture or CPU model reported by the connected hypervisor."
  value       = data.libvirt_node_info.host.cpu_model
}

output "nodes" {
  description = "Guest connection details for Ansible."
  value       = module.cluster.nodes
}
