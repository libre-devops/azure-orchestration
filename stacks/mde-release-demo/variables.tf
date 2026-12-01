# Ansible passes every value from mde-release-demo/settings.yml, so the defaults here only keep the
# stack valid on its own (terraform validate, tflint).

variable "workspace" {
  description = "The environment, in every name (dev by default)."
  type        = string
  default     = "dev"
}

variable "location" {
  description = "The Azure region."
  type        = string
  default     = "uksouth"
}

variable "location_short" {
  description = "The region's short form, in names."
  type        = string
  default     = "uks"
}

variable "short_name" {
  description = "The demo's short name, in names: rg-<short_name>-ldo-<location_short>-<workspace>-001."
  type        = string
  default     = "mrd"
}

variable "tags" {
  description = "Tags on every resource, merged over the tags module's."
  type        = map(string)
  default     = {}
}

variable "domain" {
  description = "The private DNS zone the VMs register their names in."
  type        = string
  default     = "internal.libredevops.org"
}

variable "network" {
  description = "The virtual network's address space, and the prefix length of each subnet the subnet calculator carves from it."
  type = object({
    address_space = string
    sizes = object({
      standing = number
      test     = number
      bastion  = number
    })
  })
  default = {
    address_space = "10.70.0.0/24"
    sizes = {
      standing = 27
      test     = 27
      bastion  = 26
    }
  }
}

variable "image" {
  description = "The marketplace image both VMs start from, pinned to a version."
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  default = {
    publisher = "almalinux"
    offer     = "almalinux-x86_64"
    sku       = "9-gen2"
    version   = "9.9.2026111601"
  }
}

variable "admin_username" {
  description = "The account Ansible signs in as, with the vaulted SSH key."
  type        = string
  default     = "demo"
}

variable "standing" {
  description = "The standing VM, for Katello and the OpenVox server: computer name, size, OS disk size and cloud-init."
  type = object({
    name       = string
    size       = string
    disk_gb    = number
    cloud_init = string
  })
  default = {
    name       = "katello"
    size       = "Standard_D4s_v5"
    disk_gb    = 128
    cloud_init = "#cloud-config\n{}\n"
  }
}

variable "test_host" {
  description = "The test host: computer name, size, OS disk size and cloud-init."
  type = object({
    name       = string
    size       = string
    disk_gb    = number
    cloud_init = string
  })
  default = {
    name       = "mde-test"
    size       = "Standard_D2s_v5"
    disk_gb    = 32
    cloud_init = "#cloud-config\n{}\n"
  }
}

variable "test_host_enabled" {
  description = "Whether the test host exists: steps 1 and 7 turn it on and off."
  type        = bool
  default     = false
}

variable "bastion_enabled" {
  description = "Whether the Standard bastion (native client tunnelling) exists: it bills by the hour, so bastion-close turns it off between demos."
  type        = bool
  default     = false
}

variable "shutdown" {
  description = "The daily auto-shutdown of both VMs, a safety net for a forgotten demo."
  type = object({
    time     = string
    timezone = string
  })
  default = {
    time     = "1900"
    timezone = "GMT Standard Time"
  }
}

variable "key_vault_ip_rules" {
  description = <<DESC
IPs or CIDRs Terraform keeps open on the key vault's firewall for the length of the run: the machine
running it, so a first apply can write the SSH key into the vault it creates, and later applies do not
close the vault on themselves. Ansible passes its own egress IP, and removes the rule after the run.
DESC
  type        = list(string)
  default     = []
}
