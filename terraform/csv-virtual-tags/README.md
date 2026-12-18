# Turn CSV Columns into Virtual Tags

Use your people spreadsheet to report AI spend by cost center, office or budget owner in Vantage. Choose a column and Terraform creates a virtual tag for it. For example, this row gives charges billed to `ada@example.com` the tag `Cost Center = 01234` when you select the `cost_center_id` column.

```csv
user_email,cost_center_id,office
ada@example.com,01234,Boston
```

If you also keep a sheet of cost centers and their owners, Terraform matches the cost center across the two files. Everyone in a cost center then gets its owner's tag on their costs. When someone moves, update the sheet and run Terraform again.

## Prerequisites

- Install Terraform 1.7 or later, or use Docker with the one-liner below. The shell commands work in Bash on macOS or Linux. [Install Terraform](https://developer.hashicorp.com/terraform/install)
- For your own tags, create a token under **Settings > API Access Tokens**. Select both **Read** and **Write** so Terraform can check existing tags and update them. Assign a service token to the **Everyone** team. For a personal token, you need the **Organization Owner** or **Integration Owner** role. You can try the sample without a token. [API authentication](https://docs.vantage.sh/api/authentication) · [Virtual tag permissions](https://docs.vantage.sh/rbac_permissions#administration)
- Connect at least one provider whose costs carry a work email in `vntg:ai:user_email`. Check which charges carry it for each provider you use. [Managed AI Tags](https://docs.vantage.sh/managed_ai_tags)

If you use Docker, paste this line once in your terminal. It runs each `terraform` command below in a container using the files in your current folder.

```bash
terraform() { docker run --rm -i -e VANTAGE_API_TOKEN -v "$PWD:/work" -w /work hashicorp/terraform:1.15.8 "$@"; }
```

## Try the Sample Files

Download and extract the [repository ZIP](https://github.com/vantage-sh/finops-as-code/archive/refs/heads/main.zip) or use your existing checkout. Open a terminal in the repository's top-level folder. Start with a fresh copy of the example so it has no Terraform state.

```bash
cd terraform/csv-virtual-tags
cp terraform.tfvars.example terraform.tfvars
terraform init
VANTAGE_API_TOKEN=placeholder terraform plan
```

`init` downloads the Vantage provider. A plan with no state and these files makes no Vantage API call, so any non-empty token works. Look for `Plan: 6 to add, 0 to change, 0 to destroy`. The sample has six people. One warning names cost center `09999`, which has no row in `cost_centers.csv`. That person still gets the tags from `users.csv`.

Stop at the plan with the samples. Applying them would create six real tags for fictional people.

## Prepare Your Files

1. In your people sheet, put the column names in the first row. Give each person one row with their work email and any fields you want to report on. Format IDs such as `01234` as text before entering them. A leading zero lost in the sheet will also be missing from the CSV.
2. If some fields live in a second sheet, give it one row per cost center, team or other group. Include a column whose values match the group IDs in the people sheet. The two column names can differ.
3. In Excel, select the sheet and choose **File > Save As > CSV UTF-8 (Comma delimited)**. In Google Sheets, select its tab and choose **File > Download > Comma Separated Values (.csv)**. Repeat for the second sheet if you have one.
4. Save your exports next to `main.tf`, for example as `my_people.csv` and `my_cost_centers.csv`. Keep these files private.

## Fill In Your Settings

Open the `terraform.tfvars` you copied above in a text editor. Replace the sample filenames, column names, tag keys, providers and month with yours. Use the exact spelling and capitalization from your header row. In `user_tags` and `lookup_tags`, put a header in quotes if it has a space or punctuation, like `"Cost Center" = "Cost Center"`. Remove unused mappings instead of leaving a header blank. If you only have a people file, remove `lookup_file`, `lookup_key`, `lookup_tags` and the `join` line.

| Setting | What to enter |
| --- | --- |
| `users_file` | Your people CSV, for example `"my_people.csv"`. |
| `user_columns` | Set `identity` to the email header. With a second file, set `join` to the group ID header in the people file. |
| `user_tags` | Map each people column to its tag key, for example `{ cost_center_id = "Cost Center", office = "Office" }`. |
| `lookup_file`, `lookup_key` | Your optional second CSV and its group ID header. |
| `lookup_tags` | Map columns of the second file to tag keys, for example `{ budget_owner = "Budget Owner" }`. Select at least one column across the two files. |
| `identity_sources` | Map each Vantage provider key to the billed tag that holds the identity, for example `{ github = "vntg:ai:user_email", anthropic = "vntg:ai:user_email" }`. |
| `backfill_until` | Earliest month to tag, as a quoted first-of-month date such as `"2026-12-01"`. Use the current month or choose an earlier month to apply today's assignments to past spend. Vantage skips locked billing months. |
| `lowercase_identities` | Defaults to `true`. Use `false` for a billed field that keeps capitals. |
| `overridable` | Defaults to `true`. A matching virtual tag can replace a provider's value for the same key in Vantage. Choose unused keys to keep the two separate. |
| `max_values_per_tag` | Defaults to `100`, Vantage's standard limit of values per virtual tag. A column with more distinct values splits into parts. Terraform can't see your account's limit, so if Vantage has raised it, set this to the new limit to keep each column one tag. Never set it above your limit. [Limits](#limits) |

Emails are trimmed and lowercased to match `vntg:ai:user_email`. To match GitHub logins, use your login column as `identity`, set `github = "vntg:ai:user_name"` in `identity_sources`, and set `lowercase_identities = false` to keep capitals.

## Apply Your Files and Open a Cost Report

With your own files and settings in place, run these lines. Paste your real token when the terminal waits for input and press Enter. Your token stays hidden as you type.

```bash
export VANTAGE_API_TOKEN
read -rs VANTAGE_API_TOKEN
```

Choose where to keep the state. If you configure a remote backend, run `terraform init` again. Run `terraform plan` and compare the counts with your sheets before you apply. [Keep the State](#keep-the-state)

```bash
terraform apply
```

Review the plan again and type `yes` to create your tags. Vantage then reprocesses your costs, which usually takes under an hour. The processing status shows at the top of the **Virtual Tags** tab under **Settings > Tags**. [Tag management and processing](https://docs.vantage.sh/tagging)

Open a Cost Report, choose **Group By > Tag**, and select your new key, such as `Cost Center`. Each value now has its own spend total. Click **Save**, or **Save as New** on a new report, to keep the grouping. [Cost Reports](https://docs.vantage.sh/cost_reports)

## Read the Plan Before Every Apply

Terraform hides the rules as sensitive. When a person's rows disagree, the warning shows their identity, so keep terminal output and pipeline logs private. Look for these counts under **Changes to Outputs**.

| Output | What to check |
| --- | --- |
| `summary` | Compare the number of people with your sheet. For each tag, check its values, parts and people `without_a_value`. An empty column appears under `not_created`. `virtual_tag_keys` counts the tags and their parts. |
| `people_per_value` | Compare counts before and after. If one person moves, the old cost center should lose one and the new one should gain one. |
| `renamed_values` | Review changes to spelling or punctuation, such as `Data (Core)` becoming `Data Core`. |

If you see `to destroy`, stop and check the named resource. A whole tag disappears when its column loses every usable value or leaves your settings. A part can disappear when a tag fits into fewer parts. Apply only when each deletion is one you intend. A plan that ends in an error changes nothing in Vantage, even when it lists tags to destroy above the error. If an apply fails partway through, earlier changes can remain. Check the next plan before retrying.

## Keep the State

Terraform records the tags it created in a state file, normally `terraform.tfstate` in this folder. Keep that file between runs. Without it, Terraform tries to create the tags again and Vantage refuses the duplicate keys. Keep a private backup. State and saved plans contain the emails even though plan output hides the rules.

Local state works on one machine. If a team or pipeline runs Terraform, set up a remote backend with locking before the first apply. Locking keeps two runs from writing the same state at once. Keep state, plans, tokens and real CSVs out of public repositories. [Terraform backends](https://developer.hashicorp.com/terraform/language/backend)

## Update When People Move

Change the sheet, export it under the same filename, run `terraform plan` and review the counts. Run `terraform apply` when they match. Vantage applies today's assignments to unlocked billing months from `backfill_until` forward. If someone moves in March and you include January, their January spend moves too unless January is locked for that provider. [Lock processed billing months](https://docs.vantage.sh/tagging#lock-processed-billing-months)

## Change Your Tags

| Change | What to do |
| --- | --- |
| Add a column | Add it to the sheet, export the CSV and map its header in `user_tags` or `lookup_tags`. The tag appears on the first apply with a usable value. |
| Add a provider | Connect it in Vantage and add its provider key and billed identity field to `identity_sources`. |
| Rename a key | Change the key in your settings and add a `moved` block to a file such as `moves.tf` next to `main.tf`. Terraform then updates the tag in place, and it keeps its Vantage token. If the tag is split, add one move per existing part as well. Check reports that use the old key. |
| Remove a column | Remove its entry from your settings, then remove the CSV column if you wish. The next apply deletes its tag and any parts in Vantage. |

These blocks rename `Cost Center` to `Department Code`.

```hcl
moved {
  from = vantage_virtual_tag_config.tag["Cost Center"]
  to   = vantage_virtual_tag_config.tag["Department Code"]
}

# Include this only for an existing part. Repeat for part 2 and any others.
moved {
  from = vantage_virtual_tag_config.part["Cost Center part 1"]
  to   = vantage_virtual_tag_config.part["Department Code part 1"]
}
```

If you call the example as a module, prefix both addresses in every move with the module name. For example, the old tag address becomes `module.people_tags.vantage_virtual_tag_config.tag["Cost Center"]`. Use the same prefix for its parts.

## Import Existing Tags or Recover Lost State

If a virtual tag already exists, tell Terraform which tag to manage. In **Settings > Tags > Virtual Tags**, open it and copy its token from the end of the page URL, such as `https://console.vantage.sh/settings/virtual_tags/vtag_...`. Add a block to `imports.tf` alongside your root configuration. Replace the example token with the real one. [Virtual Tags](https://docs.vantage.sh/tagging)

```hcl
import {
  to = vantage_virtual_tag_config.tag["Cost Center"]
  id = "vtag_REPLACE_WITH_YOUR_TOKEN"
}
```

Use one block per existing tag, including each part. Match the address to the way you run this configuration.

| Where the tag lives | Address for the import |
| --- | --- |
| Whole tag | `vantage_virtual_tag_config.tag["Cost Center"]` |
| A part | `vantage_virtual_tag_config.part["Cost Center part 1"]` |
| Called as a module named `people_tags` | `module.people_tags.vantage_virtual_tag_config.tag["Cost Center"]` (prefix a part the same way) |

With lost state, import every tag and part that this configuration manages. Review the imports and updates in `terraform plan` before applying. Terraform marks rules as sensitive, so imported tags and parts with rules can show an in-place update even when the value is unchanged. A tag that only combines parts has no rules to mark. For example, recovering the unchanged sample with `max_values_per_tag = 2` shows 12 imports and 9 updates.

## What the Checks Tell You

A problem in one record affects only that record, and a warning names it, so everyone else is still tagged. The plan stops on file, header and settings errors, or when no record is usable, since applying would then delete tags. Warnings count CSV records with the header as record 1. Blank lines don't count, and a quoted field that spans several lines is still one record. Vantage checks provider keys and account limits when you apply.

| Type | Message | What to do |
| --- | --- | --- |
| Error | file “wasn't found” | Put the CSV next to `main.tf`, or set `users_file` or `lookup_file` to its path. Point to the file itself. |
| Error | file “isn't saved as UTF-8” | In Excel, export the sheet again as **CSV UTF-8 (Comma delimited)**. |
| Error | file “couldn't be read as a CSV” | Check that the file isn't empty, give each header a unique name, and look for an unclosed quote or a row with the wrong number of fields. Export again. |
| Error | “has no rows under its header” | Add at least one data row or omit the optional second file and its settings. |
| Error | “has no column” or “non-empty column header” | Enter the exact header from your CSV. Remove unused mappings. A required header can't be blank or `null`. |
| Error | “lookup_tags is set, but lookup_file isn't” | Supply the second CSV or remove its tag mappings. |
| Error | “lookup_file needs both user_columns.join and lookup_key” | Set the matching group ID header for each file. |
| Error | “Nothing to tag yet” | Map at least one column in `user_tags` or `lookup_tags`. |
| Error | “used for more than one column” | Give each selected column its own tag key. |
| Error | “needed for a split tag” | Rename your own key so it doesn't take a generated name such as `Cost Center part 1`. |
| Error | “Tag keys can use” only certain characters | Use letters A to Z, digits, single spaces, or `_ @ & + , . : / -`. Remove leading or trailing spaces. Vantage reserves the `vntg:` prefix in any capitalization, including `VNTG:`. |
| Error | “Set at least one provider” | Use a Vantage provider key with lowercase letters, digits or underscores and a non-empty billed tag key. |
| Error | “Use the first day of the current month or an earlier month” | Enter a quoted date like `"2026-12-01"`. |
| Error | “max_values_per_tag must be a whole number” | Enter an integer of at least 1 within your account's limit. |
| Error | “Quota exceeded” when you apply | `max_values_per_tag` is above your account's limit. Set it to your limit, 100 unless Vantage raised it, and apply again to refill the split tags. |
| Error | “No row of” the people file “has a usable” identity | Check that `user_columns.identity` names the column with the emails, and that the column is filled in. |
| Error | no group ID “has a usable row in” the second file | Check that both files write the IDs the same way, including leading zeros. |
| Warning | group IDs “have no row in” the second file | Add each missing ID to the second file or correct the ID in the people file. Those people still get the tags from the people file. |
| Warning | people have no group ID in the listed CSV records | Fill in the group ID in the people file. Until then, those people get only the tags from the people file. |
| Warning | records without an identity “are skipped” | Fill in the missing identity or remove that record. |
| Warning | identities “are on several rows” with different values | Keep one row per person. Until then, those people get no tags. |
| Warning | “has several different rows for” a group ID | Keep one row per group ID in the second file. Until then, its people get no tags from that file. Columns you don't map don't count. |
| Warning | “Some spellings differ only by capitals” | Use one spelling to choose the tag value yourself. Otherwise the spelling with the most people wins, with alphabetical order breaking a tie. |

Characters outside the allowed set become spaces in values. Adjacent spaces collapse and leading or trailing spaces disappear. Check `renamed_values` for the resulting names. A blank value leaves that person's costs without that tag.

## Find Who Is Missing

1. Open a Cost Report and select a provider from `identity_sources` under **Filters**. Choose **New Rule > Not Tagged** (**Not Labeled** for providers that use labels), then choose your key, such as `Cost Center`. Use **+ Add a Filter** to repeat this for each provider you want to include. [Cost Report filters](https://docs.vantage.sh/cost_reports) · [Untagged costs](https://docs.vantage.sh/vql_cost_report#filter-for-untagged-resources)
2. Under **Group By > Tag**, select `vntg:ai:user_email`. The rows show the emails to look up in your files. Charges without any email, such as a flat provider fee, stay in the untagged group. [Grouping by email](https://docs.vantage.sh/managed_ai_tags)
3. Add missing people or fill in their group IDs, then plan and apply again.

## Use It as a Module

To keep your files in your own Terraform project, put this code in its `main.tf`. Install Git so Terraform can fetch the example. Replace `COMMIT_SHA` with the full commit hash of the version you reviewed. Keep `?ref=` pinned to that commit until you choose to upgrade. Put your CSVs next to the root file, adjust the settings, and run `terraform init`. The three root outputs make the counts and name changes visible when you plan.

```hcl
module "people_tags" {
  source = "github.com/vantage-sh/finops-as-code//terraform/csv-virtual-tags?ref=COMMIT_SHA"

  users_file       = "${path.root}/users.csv"
  user_columns     = { identity = "user_email", join = "cost_center_id" }
  user_tags        = { cost_center_id = "Cost Center" }
  lookup_file      = "${path.root}/cost_centers.csv"
  lookup_key       = "cost_center_id"
  lookup_tags      = { budget_owner = "Budget Owner" }
  identity_sources = { github = "vntg:ai:user_email" }
  backfill_until   = "2026-12-01"

  # Defaults to 100. Set it to your account's limit if Vantage raised it.
  max_values_per_tag = 100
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
```

## Limits

| Limit | What it means for your reports |
| --- | --- |
| Two files | Keep one row per person and, optionally, one row per group. Put another level, such as division, in a column of the second file. |
| A snapshot of today's assignments | Vantage applies the same assignments to every month it reprocesses. Locked billing months keep their previous assignments. Start with the current month to leave earlier reports alone. |
| Missing people or charges without an identity | Only matching charges get tags. Use the missing-person report above to find gaps. |
| 100 values per virtual tag by default | Above the limit, sorted values go into `Cost Center part 1`, `Cost Center part 2` and so on. Vantage processes the parts, then combines them under `Cost Center`. Keep grouping by the original key. After Vantage raises your limit, set `max_values_per_tag` to it. The next plan deletes the parts and changes each split tag in place, so reports that group by the key keep working. Terraform deletes the parts before it updates the tags, so a number above your limit leaves those tags empty until you apply one within it. |
| 50 virtual tags per account by default | Each part uses another key. Add `summary.virtual_tag_keys` to the number of other virtual tags in your account before applying. |
| Larger files | Tested with 20,000 people across three providers. Plans took about 10 seconds in that test. Test your own files and provider count if you go beyond it. |

## Test It

From this example folder, run the tests against the included fictional files. They use a mock provider and need no Vantage token.

```bash
terraform init
terraform test
```

## Reference

- [Vantage virtual tags, limits and processing](https://docs.vantage.sh/tagging)
- [Vantage Terraform provider](https://registry.terraform.io/providers/vantage-sh/vantage/latest/docs)
- [Managed AI Tags by provider](https://docs.vantage.sh/managed_ai_tags)
- [Vantage Query Language for virtual tags](https://docs.vantage.sh/vql_virtual_tags)
