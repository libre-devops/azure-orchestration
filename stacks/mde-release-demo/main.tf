# The mdatp release demo on Azure: a network with no public IP but the NAT gateway's and the
# bastion's, the standing VM (Katello and the OpenVox server, which reach the internet through the
# NAT gateway), the test host (no route out: its subnet has no NAT gateway and no default outbound
# access), a private DNS zone the VMs register their names in, a deny-by-default key vault holding
# the SSH key, and, while bastion_enabled, a Standard bastion everything is reached through.

data "azurerm_client_config" "current" {}

locals {
  suffix    = "${var.short_name}-ldo-${var.location_short}-${var.workspace}"
  rg_name   = "rg-${local.suffix}-001"
  vnet_name = "vnet-${local.suffix}-001"
  kv_name   = "kv-${local.suffix}-001"

  subnet_standing = "snet-${local.suffix}-standing"
  subnet_test     = "snet-${local.suffix}-test"

  vm_standing = "vm-${local.suffix}-${var.standing.name}"
  vm_test     = "vm-${local.suffix}-${var.test_host.name}"

  # Both VMs: the pinned image, the vaulted key, and no Azure Monitor agent, which the test host
  # (no route out) could never install.
  vm_common = {
    source_image_reference = var.image
    admin_username         = var.admin_username
    admin_ssh_keys         = [{ public_key = module.ssh_key.public_keys_openssh[local.ssh_key_name] }]
    monitor_agent_enabled  = false
  }
  ssh_key_name = "ssh-${local.suffix}-001"
}

module "tags" {
  source  = "libre-devops/tags/azurerm"
  version = "~> 4.0"

  cost_centre     = "1888/67"
  owner           = "platform@example.com"
  additional_tags = merge({ Application = "azure-orchestration-mde-release-demo" }, var.tags)
}

module "rg" {
  source  = "libre-devops/rg/azurerm"
  version = "~> 5.0"

  resource_groups = [
    {
      name     = local.rg_name
      location = var.location
      tags     = module.tags.tags
    },
  ]
}

module "network" {
  source  = "libre-devops/network/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  vnet_name     = local.vnet_name
  address_space = [var.address_space.vnet]
  subnets = {
    (local.subnet_standing) = { address_prefixes = [var.address_space.standing] }
    (local.subnet_test)     = { address_prefixes = [var.address_space.test] }
    "AzureBastionSubnet"    = { address_prefixes = [var.address_space.bastion] }
  }
}

# The standing VM: SSH from the bastion only, Katello's HTTPS and the OpenVox server from the test
# host. Outbound stays open, through the NAT gateway.
module "nsg_standing" {
  source  = "libre-devops/nsg/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  name                = "nsg-${local.suffix}-standing"
  apply_default_rules = false
  security_rules = {
    "AllowSshFromBastion" = {
      priority                   = 100
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "22"
      source_address_prefix      = var.address_space.bastion
      destination_address_prefix = "*"
      description                = "Ansible and the tunnels, through the bastion."
    }
    "AllowHttpsFromBastion" = {
      priority                   = 110
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefix      = var.address_space.bastion
      destination_address_prefix = "*"
      description                = "Katello's API and web UI, through the bastion's tunnel."
    }
    "AllowKatelloAndOpenVoxFromTestHost" = {
      priority                   = 120
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = ["443", "8140"]
      source_address_prefix      = var.address_space.test
      destination_address_prefix = "*"
      description                = "The test host's content from Katello, and its catalogue from the OpenVox server."
    }
    "DenyAllOtherInbound" = {
      priority                   = 4096
      direction                  = "Inbound"
      access                     = "Deny"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = "*"
      destination_address_prefix = "*"
      description                = "Nothing else, the rest of the virtual network included."
    }
  }
  subnet_associations = { (local.subnet_standing) = module.network.subnet_ids[local.subnet_standing] }
}

# The test host: SSH from the bastion only, and out to Katello and the OpenVox server only.
module "nsg_test" {
  source  = "libre-devops/nsg/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  name                = "nsg-${local.suffix}-test"
  apply_default_rules = false
  security_rules = {
    "AllowSshFromBastion" = {
      priority                   = 100
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "22"
      source_address_prefix      = var.address_space.bastion
      destination_address_prefix = "*"
      description                = "Ansible, through the bastion."
    }
    "DenyAllOtherInbound" = {
      priority                   = 4096
      direction                  = "Inbound"
      access                     = "Deny"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = "*"
      destination_address_prefix = "*"
      description                = "Nothing else, the rest of the virtual network included."
    }
    "AllowKatelloAndOpenVox" = {
      priority                   = 100
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = ["443", "8140"]
      source_address_prefix      = "*"
      destination_address_prefix = var.address_space.standing
      description                = "Content from Katello, and catalogues from the OpenVox server."
    }
    # Azure's own platform endpoints, which an explicit deny would otherwise block: the platform DNS
    # (the private zone's names), the instance metadata service cloud-init reads, and the WireServer
    # the VM agent reports to (learn.microsoft.com/azure/virtual-network/service-tags-overview).
    "AllowAzurePlatformDns" = {
      priority                   = 110
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "53"
      source_address_prefix      = "*"
      destination_address_prefix = "AzurePlatformDNS"
      description                = "Name resolution, the private DNS zone among it."
    }
    "AllowAzurePlatformImds" = {
      priority                   = 120
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "80"
      source_address_prefix      = "*"
      destination_address_prefix = "AzurePlatformIMDS"
      description                = "The instance metadata service, which cloud-init reads."
    }
    "AllowWireServer" = {
      priority                   = 130
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = ["80", "32526"]
      source_address_prefix      = "*"
      destination_address_prefix = "168.63.129.16/32"
      description                = "The WireServer, which the VM agent reports provisioning and health to."
    }
    "DenyAllOtherOutbound" = {
      priority                   = 4096
      direction                  = "Outbound"
      access                     = "Deny"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = "*"
      destination_address_prefix = "*"
      description                = "No route out: Katello is the host's only source."
    }
  }
  subnet_associations = { (local.subnet_test) = module.network.subnet_ids[local.subnet_test] }
}

# The standing VM's way out, for foremanctl's containers, Katello's syncs and the downloads. The test
# host's subnet has none, and the network module's subnets have no default outbound access.
module "nat_public_ip" {
  source  = "libre-devops/public-ip/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  public_ips = {
    "pip-${local.suffix}-ng" = {}
  }
}

module "nat_gateway" {
  source  = "libre-devops/nat-gateway/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  name                   = "ng-${local.suffix}-001"
  public_ip_associations = { nat = module.nat_public_ip.public_ip_ids["pip-${local.suffix}-ng"] }
  subnet_associations    = { standing = module.network.subnet_ids[local.subnet_standing] }
}

# The VMs register their computer names in the zone; the OpenVox server is an alias of the standing VM.
module "private_dns" {
  source  = "libre-devops/private-dns-zone/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  private_dns_zones = {
    (var.domain) = {
      vnet_links = {
        (local.vnet_name) = {
          virtual_network_id   = module.network.vnet_id
          registration_enabled = true
        }
      }
    }
  }
}

resource "azurerm_private_dns_cname_record" "openvox" {
  name                = "openvox"
  private_dns_zone_id = module.private_dns.private_dns_zone_ids_zipmap[var.domain].id
  ttl                 = 300
  record              = "${var.standing.name}.${var.domain}"
  tags                = module.tags.tags
}

# The vault for the SSH key: deny by default, with the machine running Terraform let in through
# key_vault_ip_rules for the length of the run. Azure RBAC; purge protection off and purged on
# destroy, so infra-down frees the name.
module "keyvault" {
  source  = "libre-devops/keyvault/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  key_vaults = {
    (local.kv_name) = {
      purge_protection_enabled   = false
      soft_delete_retention_days = 7
      network_acls = {
        default_action = "Deny"
        bypass         = "AzureServices"
        ip_rules       = var.key_vault_ip_rules
      }
    }
  }
}

# The identity running Terraform gets Key Vault Secrets Officer on this vault alone, to write the key
# and the demo's secrets, and read them back. It therefore needs rights to create role assignments.
module "keyvault_rbac" {
  source  = "libre-devops/role-assignment/azurerm"
  version = "~> 5.0"

  role_assignments = {
    deployer = {
      scope         = module.keyvault.ids[local.kv_name]
      principal_ids = [data.azurerm_client_config.current.object_id]
      role_names    = ["Key Vault Secrets Officer"]
      description   = "The demo writes and reads its SSH key and secrets"
    }
  }
}

# A new role assignment takes a while to reach Key Vault's data plane, and the key is written in this
# same apply. Only the first apply waits.
resource "time_sleep" "keyvault_rbac" {
  create_duration = "180s"
  depends_on      = [module.keyvault_rbac]
}

module "ssh_key" {
  source  = "libre-devops/ssh-key/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  key_vault_id = module.keyvault.ids[local.kv_name]
  ssh_keys = {
    (local.ssh_key_name) = {}
  }

  depends_on = [time_sleep.keyvault_rbac]
}

module "vms" {
  source  = "libre-devops/linux-vm/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  linux_virtual_machines = merge(
    {
      (local.vm_standing) = merge(local.vm_common, {
        size          = var.standing.size
        computer_name = var.standing.name
        subnet_id     = module.network.subnet_ids[local.subnet_standing]
        os_disk       = { disk_size_gb = var.standing.disk_gb }
        cloud_init    = var.standing.cloud_init
      })
    },
    var.test_host_enabled ? {
      (local.vm_test) = merge(local.vm_common, {
        size          = var.test_host.size
        computer_name = var.test_host.name
        subnet_id     = module.network.subnet_ids[local.subnet_test]
        os_disk       = { disk_size_gb = var.test_host.disk_gb }
        cloud_init    = var.test_host.cloud_init
      })
    } : {},
  )

  depends_on = [module.nat_gateway, module.nsg_standing, module.nsg_test, module.private_dns]
}

# A safety net for a forgotten demo: both VMs stop (deallocated) every evening.
resource "azurerm_dev_test_global_vm_shutdown_schedule" "vms" {
  for_each = module.vms.ids

  virtual_machine_id    = each.value
  location              = var.location
  enabled               = true
  daily_recurrence_time = var.shutdown.time
  timezone              = var.shutdown.timezone
  tags                  = module.tags.tags

  notification_settings {
    enabled = false
  }
}

# The bastion everything is reached through, while bastion_enabled: Standard, for native client
# tunnelling (the free Developer SKU cannot tunnel).
module "bastion_public_ip" {
  source  = "libre-devops/public-ip/azurerm"
  version = "~> 5.0"
  count   = var.bastion_enabled ? 1 : 0

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  public_ips = {
    "pip-${local.suffix}-bas" = {}
  }
}

module "bastion" {
  source  = "libre-devops/bastion/azurerm"
  version = "~> 5.0"
  count   = var.bastion_enabled ? 1 : 0

  resource_group_id = module.rg.ids[local.rg_name]
  location          = var.location
  tags              = module.tags.tags

  bastion_hosts = {
    "bas-${local.suffix}-001" = {
      sku               = "Standard"
      tunneling_enabled = true
      ip_configuration = {
        subnet_id            = module.network.subnet_ids["AzureBastionSubnet"]
        public_ip_address_id = module.bastion_public_ip[0].public_ip_ids["pip-${local.suffix}-bas"]
      }
    }
  }
}
