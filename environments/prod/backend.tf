# Remote state in a private, CMK-encrypted storage account (spec 10.4).
# Values come from backend.hcl (see backend.hcl.example):
#   terraform init -backend-config=backend.hcl
terraform {
  backend "azurerm" {
    use_azuread_auth = true
  }
}
