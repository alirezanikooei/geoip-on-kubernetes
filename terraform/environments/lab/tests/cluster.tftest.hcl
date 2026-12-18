mock_provider "libvirt" {}

variables {
  bridge     = "br-test"
  guest_user = "operator"
  nodes = {
    alpha = {
      vcpu      = 2, memory_mib = 4096, ip = "10.0.0.2", mac = "52:54:00:00:00:02"
      data_path = "/dev/test/alpha-data", disk_path = "/dev/test/alpha", seed_path = "/seeds/alpha.iso"
    }
    beta = {
      vcpu      = 5, memory_mib = 12288, ip = "10.0.0.3", mac = "52:54:00:00:00:03"
      disk_path = "/dev/test/beta", seed_path = "/seeds/beta.iso"
    }
  }
}

run "different_hardware" {
  command = plan
  module {
    source = "../../modules/libvirt"
  }
  assert {
    condition = (
      libvirt_domain.node["alpha"].vcpu == 2 &&
      libvirt_domain.node["beta"].vcpu == 5 &&
      libvirt_domain.node["beta"].memory == 12288 &&
      libvirt_domain.node["alpha"].devices.disks[0].source.block.dev == "/dev/test/alpha" &&
      libvirt_domain.node["alpha"].devices.disks[1].source.block.dev == "/dev/test/alpha-data" &&
      length(libvirt_domain.node["beta"].devices.disks) == 2 &&
      output.nodes["beta"].ssh_user == "operator"
    )
    error_message = "The module must preserve node-specific hardware and SSH settings."
  }
}

run "reject_duplicate_disk" {
  command = plan
  module {
    source = "../../modules/libvirt"
  }
  variables {
    nodes = merge(var.nodes, { beta = merge(var.nodes.beta, { disk_path = "/dev/test/alpha" }) })
  }
  expect_failures = [var.nodes]
}

run "reject_data_on_root_disk" {
  command = plan
  module {
    source = "../../modules/libvirt"
  }
  variables {
    nodes = merge(var.nodes, { beta = merge(var.nodes.beta, { data_path = "/dev/test/alpha" }) })
  }
  expect_failures = [var.nodes]
}
