# Lab state stays local by default. To share it, switch to the azurerm
# backend (see environments/prod/backend.tf) with a lab state account.
terraform {
  backend "local" {
    path = "terraform.tfstate"
  }
}
