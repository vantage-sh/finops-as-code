terraform {
  required_providers {
    vantage = {
      source  = "vantage-sh/vantage"
      version = "~> 0.4.8"
    }
  }
}

module "people_tags" {
  source = "../.."

  users_file       = "${path.root}/users.csv"
  user_columns     = { identity = "user_email", join = "cost_center_id" }
  user_tags        = { cost_center_id = "Cost Center" }
  lookup_file      = "${path.root}/cost_centers.csv"
  lookup_key       = "cost_center_id"
  lookup_tags      = { budget_owner = "Budget Owner" }
  identity_sources = { github = "vntg:ai:user_email" }
  backfill_until   = "2026-12-01"
}

output "summary" {
  value = module.people_tags.summary
}

output "people_per_value" {
  value = module.people_tags.people_per_value
}

output "renamed_values" {
  value = module.people_tags.renamed_values
}
