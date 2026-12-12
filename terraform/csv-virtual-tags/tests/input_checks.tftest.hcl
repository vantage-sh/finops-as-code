mock_provider "vantage" {}

variables {
  users_file       = "tests/module/users.csv"
  user_columns     = { identity = "user_email", join = "cost_center_id" }
  user_tags        = { cost_center_id = "Cost Center" }
  lookup_file      = "tests/module/cost_centers.csv"
  lookup_key       = "cost_center_id"
  lookup_tags      = { budget_owner = "Budget Owner" }
  identity_sources = { github = "vntg:ai:user_email" }
  backfill_until   = "2026-12-01"
}

run "empty_identity_header" {
  command = plan
  variables {
    user_columns = { identity = "", join = "cost_center_id" }
  }
  expect_failures = [var.user_columns]
}

run "null_identity_header" {
  command = plan
  variables {
    user_columns = { identity = null, join = "cost_center_id" }
  }
  expect_failures = [var.user_columns]
}

run "empty_people_header" {
  command = plan
  variables {
    user_tags = { "" = "Cost Center" }
  }
  expect_failures = [var.user_tags]
}

run "empty_lookup_header" {
  command = plan
  variables {
    lookup_tags = { "" = "Budget Owner" }
  }
  expect_failures = [var.lookup_tags]
}

run "reserved_people_key_in_uppercase" {
  command = plan
  variables {
    user_tags = { cost_center_id = "VNTG:Cost Center" }
  }
  expect_failures = [var.user_tags]
}

run "reserved_lookup_key_in_mixed_case" {
  command = plan
  variables {
    lookup_tags = { budget_owner = "Vntg:Budget Owner" }
  }
  expect_failures = [var.lookup_tags]
}

run "no_identity_sources" {
  command = plan
  variables {
    identity_sources = {}
  }
  expect_failures = [var.identity_sources]
}

run "zero_values_per_tag" {
  command = plan
  variables {
    max_values_per_tag = 0
  }
  expect_failures = [var.max_values_per_tag]
}

run "future_month" {
  command = plan
  variables {
    backfill_until = "9999-01-01"
  }
  expect_failures = [output.summary]
}

run "header_only_file" {
  command = plan
  variables {
    users_file = "tests/fixtures/header_only.csv"
  }
  expect_failures = [output.summary]
}

run "lookup_tags_without_lookup_file" {
  command = plan
  variables {
    lookup_file = null
  }
  expect_failures = [output.summary]
}

run "lookup_file_without_lookup_key" {
  command = plan
  variables {
    lookup_key = null
  }
  expect_failures = [output.summary]
}

run "nothing_to_tag" {
  command = plan
  variables {
    user_tags   = {}
    lookup_tags = {}
  }
  expect_failures = [output.summary]
}

run "one_key_for_two_columns" {
  command = plan
  variables {
    lookup_tags = { budget_owner = "Cost Center" }
  }
  expect_failures = [output.summary]
}

run "key_taken_by_a_split_part" {
  command = plan
  variables {
    max_values_per_tag = 1
    lookup_tags        = { budget_owner = "Cost Center part 1" }
  }
  expect_failures = [output.summary]
}

run "wrong_lookup_header_does_not_report_missing_ids" {
  command = plan
  variables {
    lookup_key = "wrong_header"
  }
  expect_failures = [output.summary]

  assert {
    condition     = length(local.problems) == 1 && length(local.missing_keys) == 0
    error_message = "Check the lookup header before reporting any IDs as missing."
  }
}

run "blank_fields_use_csv_record_numbers" {
  command = plan
  variables {
    users_file = "tests/fixtures/users_incomplete.csv"
    user_tags  = { office = "Office" }
  }
  expect_failures = [check.rows_without_an_identity, check.rows_without_a_group_id]

  assert {
    condition     = local.blank_records == [3] && local.blank_join_records == tolist([4])
    error_message = "Empty lines and newlines inside quoted fields should not add CSV records."
  }
  assert {
    condition     = output.summary.people == 2 && output.people_per_value["Office"] == { "New York" = 1, Toronto = 1 } && output.people_per_value["Budget Owner"] == { "Lee Example" = 1 }
    error_message = "A missing email skips the person. A missing group ID only skips the lookup."
  }
}
