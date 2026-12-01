# Signs in as `az login` locally, and with the workflow's OIDC token in CI. The subscription is
# ARM_SUBSCRIPTION_ID.
provider "azurerm" {
  features {
    # The demo's vault comes and goes with infra-up and infra-down: purge it on destroy, so its name
    # can be used again at once.
    key_vault {
      purge_soft_delete_on_destroy    = true
      recover_soft_deleted_key_vaults = false
    }
  }

  # azurerm 5 registers no resource providers by default.
  resource_providers_to_register = [
    "Microsoft.Compute",
    "Microsoft.DevTestLab",
    "Microsoft.KeyVault",
    "Microsoft.Network",
  ]

  storage_use_azuread = true
}
