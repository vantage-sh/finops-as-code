terraform {
  required_version = ">= 1.7.0"

  required_providers {
    vantage = {
      source  = "vantage-sh/vantage"
      version = "~> 0.4.8"
    }
  }
}
