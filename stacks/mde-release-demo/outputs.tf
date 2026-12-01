output "resource_group_name" {
  description = "The demo's resource group."
  value       = local.rg_name
}

output "key_vault_name" {
  description = "The vault holding the SSH key and the demo's secrets."
  value       = local.kv_name
}

output "ssh_private_key_secret_name" {
  description = "The vault secret holding the admin account's SSH private key."
  value       = local.ssh_key_name
}

output "vm_ids" {
  description = "The VMs' resource ids, by role: standing, and test_host while it exists."
  value = merge(
    { standing = module.vms.ids[local.vm_standing] },
    var.test_host_enabled ? { test_host = module.vms.ids[local.vm_test] } : {},
  )
}

output "vm_names" {
  description = "The VMs' resource names, by role."
  value = merge(
    { standing = local.vm_standing },
    var.test_host_enabled ? { test_host = local.vm_test } : {},
  )
}

output "bastion_name" {
  description = "The bastion's name while it exists, or null."
  value       = var.bastion_enabled ? "bas-${local.suffix}-001" : null
}
