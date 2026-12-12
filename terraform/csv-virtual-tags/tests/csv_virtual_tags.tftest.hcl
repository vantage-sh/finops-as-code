# Runs without a Vantage account: terraform test
mock_provider "vantage" {}

variables {
  users_file   = "users.csv"
  user_columns = { identity = "user_email", join = "cost_center_id" }
  user_tags    = { cost_center_id = "Cost Center", office = "Office" }
  lookup_file  = "cost_centers.csv"
  lookup_key   = "cost_center_id"
  lookup_tags = {
    department_name = "Department"
    budget_owner    = "Budget Owner"
    finance_partner = "Finance Partner"
    division        = "Division"
  }
  identity_sources = { anthropic = "vntg:ai:user_email", github = "vntg:ai:user_email" }
  backfill_until   = "2026-12-01"
}

run "example_files" {
  command = plan

  # 09999 has no row in cost_centers.csv, which is a warning, not an error.
  expect_failures = [check.lookup_rows]

  assert {
    condition     = keys(vantage_virtual_tag_config.tag) == ["Budget Owner", "Cost Center", "Department", "Division", "Finance Partner", "Office"]
    error_message = "Each selected column should become one tag."
  }
  assert {
    condition     = length(vantage_virtual_tag_config.part) == 0
    error_message = "No column here has more than 100 values, so nothing should be split."
  }
  assert {
    condition     = nonsensitive(vantage_virtual_tag_config.tag["Budget Owner"].values[0].filter) == "(costs.provider = 'anthropic' AND tags.name = 'vntg:ai:user_email' AND tags.value IN ('ada@example.com', 'lin@example.com', 'max@example.com', 'sam@example.com')) OR (costs.provider = 'github' AND tags.name = 'vntg:ai:user_email' AND tags.value IN ('ada@example.com', 'lin@example.com', 'max@example.com', 'sam@example.com'))"
    error_message = "An owner of two cost centers should get one rule listing the people of both, once per provider."
  }
  assert {
    condition     = [for v in vantage_virtual_tag_config.tag["Cost Center"].values : v.name] == ["00456", "01234", "07890", "09999"]
    error_message = "Values should be sorted, with leading zeros kept."
  }
  assert {
    condition     = [for v in vantage_virtual_tag_config.tag["Department"].values : v.name] == ["Data Core", "Platform", "Support"]
    error_message = "Characters Vantage rejects in a value should become spaces."
  }
  assert {
    condition     = output.renamed_values == { Department = { "Data (Core)" = "Data Core" } }
    error_message = "Cleaned values should be reported."
  }
  assert {
    condition     = output.summary.tags["Budget Owner"].without_a_value == 2 && output.summary.tags["Cost Center"].without_a_value == 0
    error_message = "A blank owner and a cost center missing from the lookup file should leave two people without a Budget Owner."
  }
  assert {
    condition     = output.people_per_value["Office"] == { Boston = 3, Remote = 1, Toronto = 2 }
    error_message = "people_per_value should count the people behind each value."
  }
  assert {
    condition     = alltrue([for t in vantage_virtual_tag_config.tag : t.backfill_until == "2026-12-01" && t.overridable])
    error_message = "Every tag should carry the backfill month and override setting."
  }
}

run "row_order_does_not_matter" {
  command         = plan
  expect_failures = [check.lookup_rows]

  variables {
    users_file = "tests/fixtures/users_shuffled.csv"
  }

  assert {
    condition     = output.fingerprint == run.example_files.fingerprint
    error_message = "Reordering rows must not change any rule."
  }
}

run "another_customer_one_file" {
  command = plan

  variables {
    users_file       = "tests/fixtures/people_excel_export.csv"
    user_columns     = { identity = "Email" }
    user_tags        = { Team = "team", Region = "region" }
    lookup_file      = null
    lookup_key       = null
    lookup_tags      = {}
    identity_sources = { cursor = "cursor:user", github = "vntg:ai:user_email", open_ai = "vntg:ai:user_email" }
  }

  assert {
    condition     = keys(vantage_virtual_tag_config.tag) == ["region", "team"]
    error_message = "A single file with its own headers should work without a lookup file."
  }
  assert {
    condition     = nonsensitive(vantage_virtual_tag_config.tag["team"].values[1].filter) == "(costs.provider = 'cursor' AND tags.name = 'cursor:user' AND tags.value IN ('ada.lovelace@example.com', 'o''brien@example.com')) OR (costs.provider = 'github' AND tags.name = 'vntg:ai:user_email' AND tags.value IN ('ada.lovelace@example.com', 'o''brien@example.com')) OR (costs.provider = 'open_ai' AND tags.name = 'vntg:ai:user_email' AND tags.value IN ('ada.lovelace@example.com', 'o''brien@example.com'))"
    error_message = "Emails should be lowercased, an apostrophe doubled, and each provider should use its own tag key. The file's byte order mark and Windows line endings must not matter."
  }
  assert {
    condition     = output.people_per_value["team"] == { Data = 1, Platform = 2 }
    error_message = "A person listed twice with the same values counts once, and a blank team gives no value."
  }
  assert {
    condition     = output.summary.people == 4
    error_message = "Four different people are in the file."
  }
}

run "more_values_than_one_tag_holds" {
  command         = plan
  expect_failures = [check.lookup_rows]

  variables {
    max_values_per_tag = 2
  }

  assert {
    condition     = keys(vantage_virtual_tag_config.part) == ["Cost Center part 1", "Cost Center part 2", "Department part 1", "Department part 2", "Office part 1", "Office part 2"]
    error_message = "A column with more values than the limit should be split into parts."
  }
  assert {
    condition     = [for v in vantage_virtual_tag_config.part["Cost Center part 2"].values : v.name] == ["07890", "09999"]
    error_message = "Parts should hold the sorted values in order."
  }
  assert {
    condition = alltrue([
      for key, part in vantage_virtual_tag_config.part : alltrue([
        for value in part.values : nonsensitive(value.filter) == local.rules[local.parts[key].field][value.name]
      ])
    ])
    error_message = "Every value in a part should keep its own rule when a tag splits."
  }
  # Terraform 1.7 has no issensitive function. CI runs this check on 1.15.
  assert {
    condition = can(issensitive("")) ? alltrue([
      for tag in concat(values(vantage_virtual_tag_config.tag), values(vantage_virtual_tag_config.part)) :
      alltrue([for value in tag.values : issensitive(value.filter)])
    ]) : true
    error_message = "Both whole tags and parts should hide the identities in their filters."
  }
  assert {
    condition     = length(vantage_virtual_tag_config.tag["Cost Center"].values) == 0 && [for c in vantage_virtual_tag_config.tag["Cost Center"].collapsed_tag_keys : c.key] == ["Cost Center part 1", "Cost Center part 2"]
    error_message = "The tag itself should copy its parts and hold no values of its own."
  }
  assert {
    condition     = vantage_virtual_tag_config.tag["Cost Center"].collapsed_tag_keys[0].providers == tolist(["anthropic", "github"])
    error_message = "The copy should be scoped to the providers in identity_sources."
  }
  assert {
    condition     = length(vantage_virtual_tag_config.tag["Division"].values) == 2 && output.summary.virtual_tag_keys == 12
    error_message = "A column within the limit stays one tag, and the summary counts every key."
  }
  assert {
    condition     = alltrue([for t in values(vantage_virtual_tag_config.part) : t.backfill_until == "2026-12-01" && t.overridable])
    error_message = "Parts should carry the backfill month and override setting, like whole tags."
  }
}

run "an_empty_column_makes_no_tag" {
  command = plan

  variables {
    lookup_file = "tests/fixtures/cost_centers_empty_column.csv"
    lookup_tags = { budget_owner = "Budget Owner", ai_coordinator = "AI Coordinator" }
  }

  assert {
    condition     = !contains(keys(vantage_virtual_tag_config.tag), "AI Coordinator") && output.summary.not_created == ["AI Coordinator"]
    error_message = "A column with no values yet should make no tag and be listed as not created."
  }
  assert {
    condition     = output.people_per_value["Budget Owner"] == { "Alex Example" = 4, "Pat Example" = 1 }
    error_message = "The filled column next to it should still become a tag."
  }
}

run "spellings_merge_and_blank_rows_are_skipped" {
  command = plan

  variables {
    users_file = "tests/fixtures/users_spellings.csv"
  }

  # Both are warnings: the plan still goes ahead.
  expect_failures = [check.spellings, check.rows_without_an_identity]

  assert {
    condition     = output.people_per_value["Office"] == { Boston = 3, REMOTE = 2 }
    error_message = "Spellings that differ only by capitals should be one value, named by the most common spelling, or the first alphabetically on a tie."
  }
  assert {
    condition     = output.renamed_values == { Department = { "Data (Core)" = "Data Core" }, Office = { Remote = "REMOTE", boston = "Boston" } }
    error_message = "Merged spellings should be reported next to cleaned values."
  }
  assert {
    condition     = output.summary.people == 5 && local.blank_records == [7]
    error_message = "A row with no identity should be skipped and named by its CSV record number."
  }
}

run "a_person_on_rows_that_disagree_is_skipped" {
  command = plan

  variables {
    users_file = "tests/fixtures/users_bad.csv"
    user_tags  = { office = "Office" }
  }

  # Ada's rows disagree only on the join. Lin's disagree only on the office.
  expect_failures = [check.people_on_several_rows, check.rows_without_an_identity]

  assert {
    condition     = keys(local.conflicting_people) == ["ada@example.com", "lin@example.com"] && strcontains(local.conflicting_people_message, "ada@example.com, lin@example.com")
    error_message = "The warning should name everyone whose rows disagree."
  }
  assert {
    condition     = output.summary.people == 1 && output.people_per_value["Office"] == { boston = 1 } && output.people_per_value["Department"] == { Platform = 1 }
    error_message = "Sam should keep the office from the users file and the department from the lookup."
  }
  assert {
    condition = alltrue([
      for tag in vantage_virtual_tag_config.tag : alltrue([
        for value in tag.values : nonsensitive(value.filter) == join(" OR ", [
          for provider, key in var.identity_sources :
          "(costs.provider = '${provider}' AND tags.name = '${key}' AND tags.value IN ('sam@example.com'))"
        ])
      ])
    ])
    error_message = "Only Sam should appear in the rules from either file."
  }
}

run "a_cost_center_on_rows_that_disagree_is_skipped" {
  command = plan

  variables {
    lookup_file = "tests/fixtures/cost_centers_bad.csv"
  }

  # 01234 has two budget owners, so its people get no tags from that file.
  # 07890 and 09999 have no row there at all. Both are warnings.
  expect_failures = [check.lookup_keys_on_several_rows, check.lookup_rows]

  assert {
    condition     = keys(local.conflicting_keys) == ["01234"]
    error_message = "The cost center whose rows disagree should be named."
  }
  assert {
    condition     = output.people_per_value["Budget Owner"] == { "Alex Example" = 2 } && output.people_per_value["Department"] == { "Data Core" = 2 }
    error_message = "Only the people of 00456 should get tags from the lookup file."
  }
  assert {
    condition     = output.people_per_value["Cost Center"] == { "00456" = 2, "01234" = 2, "07890" = 1, "09999" = 1 }
    error_message = "Tags from the people file should not change."
  }
}

run "rows_that_differ_only_in_unused_columns_are_fine" {
  command = plan

  variables {
    lookup_file = "tests/fixtures/cost_centers_bad.csv"
    lookup_tags = { department_name = "Department" }
  }

  # The two rows for 01234 agree on department_name, the only column in use.
  expect_failures = [check.lookup_rows]

  assert {
    condition     = length(local.conflicting_keys) == 0 && output.people_per_value["Department"] == { "Data Core" = 2, Platform = 2 }
    error_message = "Rows that agree on every column in use are not a conflict."
  }
}

run "no_usable_identity_stops_the_plan" {
  command = plan

  variables {
    users_file = "tests/fixtures/users_no_emails.csv"
  }

  # Skipping every row would delete every tag.
  expect_failures = [output.summary, check.rows_without_an_identity]

  assert {
    condition     = join("\n", local.problems) == "No row of ${var.users_file} has a usable user_email, so applying would delete every tag. Check that user_columns.identity names the column with the emails."
    error_message = "A file with nobody to tag should stop the plan with one message."
  }
}

run "no_matching_id_stops_the_plan" {
  command = plan

  variables {
    lookup_file = "tests/fixtures/cost_centers_no_zeros.csv"
  }

  # The IDs lost their leading zeros, so nobody has a row in the lookup file.
  expect_failures = [output.summary, check.lookup_rows]

  assert {
    condition     = join("\n", local.problems) == "No cost_center_id in users.csv has a usable row in ${var.lookup_file}, so applying would delete every tag that comes from that file. Check that both files write the IDs the same way, with the same leading zeros."
    error_message = "Files that never connect should stop the plan with one message."
  }
}

run "wrong_header_stops_the_plan" {
  command = plan

  variables {
    user_columns = { identity = "email", join = "cost_center_id" }
  }

  expect_failures = [output.summary]
}

run "backfill_must_be_a_month_start" {
  command = plan

  variables {
    backfill_until = "2026-12-15"
  }

  expect_failures = [var.backfill_until, check.lookup_rows]
}

run "reserved_tag_key_is_refused" {
  command = plan

  variables {
    user_tags = { office = "vntg:office" }
  }

  # The refused key leaves the people unknown, so no other check reports.
  expect_failures = [var.user_tags]
}

run "users_missing" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    users_file = "tests/fixtures/missing.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.users_file} wasn't found. Put it next to main.tf, or set users_file to its path."
    error_message = "Show only the fix for the unreadable users_file."
  }
}

run "users_not_utf8" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    users_file = "tests/fixtures/not_utf8.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.users_file} isn't saved as UTF-8. In Excel, use File > Save As and pick CSV UTF-8 (Comma delimited)."
    error_message = "Show only the fix for the unreadable users_file."
  }
}

run "users_duplicate_header" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    users_file = "tests/fixtures/duplicate_header.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.users_file} couldn't be read as a CSV. Check for an empty file, two columns with the same name, a row with more or fewer cells than the header, or a quote that isn't closed."
    error_message = "Show only the fix for the unreadable users_file."
  }
}

run "users_unclosed_quote" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    users_file = "tests/fixtures/unclosed_quote.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.users_file} couldn't be read as a CSV. Check for an empty file, two columns with the same name, a row with more or fewer cells than the header, or a quote that isn't closed."
    error_message = "Show only the fix for the unreadable users_file."
  }
}

run "users_ragged_row" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    users_file = "tests/fixtures/ragged_row.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.users_file} couldn't be read as a CSV. Check for an empty file, two columns with the same name, a row with more or fewer cells than the header, or a quote that isn't closed."
    error_message = "A row with an extra cell should get the CSV message, which names that cause."
  }
}

run "users_empty" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    users_file = "tests/fixtures/empty.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.users_file} couldn't be read as a CSV. Check for an empty file, two columns with the same name, a row with more or fewer cells than the header, or a quote that isn't closed."
    error_message = "An empty file should get the CSV message, which names that cause."
  }
}

run "lookup_missing" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    lookup_file = "tests/fixtures/missing.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.lookup_file} wasn't found. Put it next to main.tf, or set lookup_file to its path."
    error_message = "Show only the fix for the unreadable lookup_file."
  }
}

run "lookup_not_utf8" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    lookup_file = "tests/fixtures/not_utf8.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.lookup_file} isn't saved as UTF-8. In Excel, use File > Save As and pick CSV UTF-8 (Comma delimited)."
    error_message = "Show only the fix for the unreadable lookup_file."
  }
}

run "lookup_duplicate_header" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    lookup_file = "tests/fixtures/duplicate_header.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.lookup_file} couldn't be read as a CSV. Check for an empty file, two columns with the same name, a row with more or fewer cells than the header, or a quote that isn't closed."
    error_message = "Show only the fix for the unreadable lookup_file."
  }
}

run "lookup_unclosed_quote" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    lookup_file = "tests/fixtures/unclosed_quote.csv"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.lookup_file} couldn't be read as a CSV. Check for an empty file, two columns with the same name, a row with more or fewer cells than the header, or a quote that isn't closed."
    error_message = "Show only the fix for the unreadable lookup_file."
  }
}

run "directory_path_has_a_file_error" {
  command         = plan
  expect_failures = [output.summary]

  variables {
    users_file = "tests/fixtures"
  }

  assert {
    condition     = join("\n", local.problems) == "${var.users_file} wasn't found. Put it next to main.tf, or set users_file to its path."
    error_message = "Show only the fix for the unreadable users_file."
  }
}

run "preserve_identity_case" {
  command = plan

  variables {
    users_file           = "tests/fixtures/github_logins.csv"
    user_columns         = { identity = "login" }
    user_tags            = { team = "Team" }
    lookup_file          = null
    lookup_key           = null
    lookup_tags          = {}
    lowercase_identities = false
    identity_sources     = { github = "vntg:ai:user_name" }
  }

  assert {
    condition     = nonsensitive(vantage_virtual_tag_config.tag["Team"].values[0].filter) == "(costs.provider = 'github' AND tags.name = 'vntg:ai:user_name' AND tags.value IN ('AveryExample', 'SamExample'))"
    error_message = "The rule should keep the supplied capitals when lowercase_identities is false."
  }
}

run "call_as_a_module" {
  command = plan

  module {
    source = "./tests/module"
  }

  assert {
    condition     = output.summary.people == 3 && output.summary.virtual_tag_keys == 2
    error_message = "The caller should see two tags for three people."
  }

  assert {
    condition     = output.people_per_value == { "Cost Center" = { "00100" = 2, "00200" = 1 }, "Budget Owner" = { "Lee Example" = 3 } }
    error_message = "The caller should see person counts from both the people file and the lookup file."
  }

  assert {
    condition     = output.renamed_values == { "Budget Owner" = { "Lee (Example)" = "Lee Example" } }
    error_message = "The caller should see the cleaned budget owner name."
  }
}
