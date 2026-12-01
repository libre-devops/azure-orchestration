# The mdatp release demo's Azure target (mde-release-demo/): the standing VM for Katello and the
# OpenVox server, the test host, and the bastion everything is reached through. Ansible applies it
# (mde-release-demo/ansible/vms-azure.yml) with its settings from mde-release-demo/settings.yml.
terraform {
  # 1.11 floor: the ssh-key module generates the key ephemerally and vaults it write-only.
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.12.0, < 1.0.0"
    }
  }

  backend "azurerm" {}
}
