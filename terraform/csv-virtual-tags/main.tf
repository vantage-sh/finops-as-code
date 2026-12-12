# Turns columns of your own CSV files into Vantage virtual tags.
#
# Every selected column becomes one tag. Each distinct value in the column
# becomes one tag value, matched to costs by the identity (usually a work
# email) of the people who have that value. The join between the two files
# happens here. A split tag depends on its parts in Vantage.

variable "users_file" {
  description = "CSV with one row per person."
  type        = string
  nullable    = false
}

variable "user_columns" {
  description = "Headers in the users file: identity is the value that appears on the person's costs, join links to the lookup file."
  type = object({
    identity = string
    join     = optional(string)
  })
  nullable = false

  validation {
    condition     = try(trimspace(var.user_columns.identity) != "", false)
    error_message = "Set user_columns.identity to a non-empty column header."
  }
}

variable "user_tags" {
  description = "Columns of the users file to turn into tags: CSV header = Vantage tag key."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for column in keys(var.user_tags) : trimspace(column) != ""])
    error_message = "Use a non-empty column header for each entry in user_tags."
  }

  validation {
    condition     = try(alltrue([for key in values(var.user_tags) : can(regex("^[A-Za-z0-9_@&+,.:/-]+( [A-Za-z0-9_@&+,.:/-]+)*$", key)) && !startswith(lower(key), "vntg:")]), false)
    error_message = "Tag keys can use letters, numbers, single spaces and _ - @ & + , . : / only, and can't start with vntg: in any capitalization."
  }
}

variable "lookup_file" {
  description = "Optional second CSV with one row per cost center, department or team."
  type        = string
  default     = null
}

variable "lookup_key" {
  description = "Header in the lookup file that matches user_columns.join."
  type        = string
  default     = null
}

variable "lookup_tags" {
  description = "Columns of the lookup file to turn into tags: CSV header = Vantage tag key."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for column in keys(var.lookup_tags) : trimspace(column) != ""])
    error_message = "Use a non-empty column header for each entry in lookup_tags."
  }

  validation {
    condition     = try(alltrue([for key in values(var.lookup_tags) : can(regex("^[A-Za-z0-9_@&+,.:/-]+( [A-Za-z0-9_@&+,.:/-]+)*$", key)) && !startswith(lower(key), "vntg:")]), false)
    error_message = "Tag keys can use letters, numbers, single spaces and _ - @ & + , . : / only, and can't start with vntg: in any capitalization."
  }
}

variable "identity_sources" {
  description = "Where the identity shows up on your costs: Vantage provider key = billed tag key."
  type        = map(string)
  nullable    = false

  validation {
    condition     = length(var.identity_sources) > 0 && alltrue([for provider, tag in var.identity_sources : can(regex("^[a-z0-9_]+$", provider)) && try(trimspace(tag) != "", false)])
    error_message = "Set at least one provider, using Vantage's provider key (for example github, anthropic, cursor, open_ai) and the billed tag that holds the identity."
  }
}

variable "backfill_until" {
  description = "Earliest month to tag, as the first day of that month."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{4}-(0[1-9]|1[0-2])-01$", var.backfill_until))
    error_message = "Use the first day of the current month or an earlier month, like 2026-12-01."
  }
}

variable "overridable" {
  description = "Whether these tags win over a billed tag that has the same key."
  type        = bool
  default     = true
  nullable    = false
}

variable "max_values_per_tag" {
  description = "Vantage's limit of values per virtual tag. A column with more distinct values is split into parts behind one tag. Raise it only if Vantage raised your account's limit."
  type        = number
  default     = 100
  nullable    = false

  validation {
    condition     = var.max_values_per_tag >= 1 && floor(var.max_values_per_tag) == var.max_values_per_tag
    error_message = "max_values_per_tag must be a whole number of 1 or more."
  }
}

variable "lowercase_identities" {
  description = "Lowercase identities before matching. Vantage's vntg:ai:user_email values are lowercase; turn this off only for a billed tag that keeps capitals."
  type        = bool
  default     = true
  nullable    = false
}

locals {
  file_paths  = merge({ users_file = var.users_file }, var.lookup_file == null ? {} : { lookup_file = var.lookup_file })
  file_exists = { for setting, path in local.file_paths : setting => try(fileexists(path), false) }
  file_text   = { for setting, path in local.file_paths : setting => try(file(path), null) }
  # Strip the byte order mark from Excel's CSV UTF-8 export before reading the header.
  csv_rows = { for setting, text in local.file_text : setting => try(csvdecode(trimprefix(text, "\uFEFF")), null) }

  users_raw  = coalesce(local.csv_rows.users_file, [])
  lookup_raw = coalesce(try(local.csv_rows.lookup_file, null), [])

  users_headers  = length(local.users_raw) == 0 ? [] : keys(local.users_raw[0])
  lookup_headers = length(local.lookup_raw) == 0 ? [] : keys(local.lookup_raw[0])

  join_column = var.user_columns.join == null ? "" : var.user_columns.join
  lookup_key  = var.lookup_key == null ? "" : var.lookup_key
  providers   = keys(var.identity_sources)

  # Every cell is read with try(), so a wrong header becomes a message in
  # local.problems instead of a Terraform error.
  users = [for i, row in local.users_raw : {
    record   = i + 2
    identity = var.lowercase_identities ? lower(trimspace(try(row[var.user_columns.identity], ""))) : trimspace(try(row[var.user_columns.identity], ""))
    join     = local.join_column == "" ? "" : trimspace(try(row[local.join_column], ""))
    row      = row
  }]
  # One entry per person. A person listed twice with the same values counts
  # once. A person whose rows disagree is skipped and named in a warning.
  rows_by_identity   = { for u in local.users : u.identity => u... if u.identity != "" }
  conflicting_people = { for identity, rows in local.rows_by_identity : identity => true if length(rows) > 1 && length(toset([for u in rows : jsonencode([u.join, [for column in keys(var.user_tags) : trimspace(try(u.row[column], ""))]])])) > 1 }
  people             = [for identity, rows in local.rows_by_identity : rows[0] if !lookup(local.conflicting_people, identity, false)]

  # One row per key. A key whose rows disagree on a column in use is skipped
  # and named in a warning.
  lookup_rows      = { for row in local.lookup_raw : trimspace(try(row[local.lookup_key], "")) => row... }
  conflicting_keys = { for key, rows in local.lookup_rows : key => true if key != "" && length(rows) > 1 && length(toset([for row in rows : jsonencode([for column in keys(var.lookup_tags) : trimspace(try(row[column], ""))])])) > 1 }
  lookup_by_key    = { for key, rows in local.lookup_rows : key => rows[0] if key != "" && !lookup(local.conflicting_keys, key, false) }

  # One entry per tag: which file and column it reads.
  field_list = concat(
    [for column, key in var.user_tags : { key = key, file = "users", column = column }],
    [for column, key in var.lookup_tags : { key = key, file = "lookup", column = column }],
  )
  fields_by_key = { for f in local.field_list : f.key => f... }
  fields        = { for key, list in local.fields_by_key : key => list[0] }

  # Each person's value for each tag. Vantage accepts letters, numbers,
  # single spaces and _ - @ & + , . : / in a value, so anything else becomes
  # a space, the same way Vantage cleans names it syncs itself.
  cells = { for key, f in local.fields : key => [
    for u in local.people : {
      identity = u.identity
      raw      = trimspace(f.file == "users" ? try(u.row[f.column], "") : try(local.lookup_by_key[u.join][f.column], ""))
    }
  ] }
  cleaned = { for key, list in local.cells : key => [
    for c in list : {
      identity = c.identity
      raw      = c.raw
      clean    = trimspace(replace(replace(c.raw, "/[^A-Za-z0-9_@&+,.:\\/ -]/", " "), "/ +/", " "))
    }
  ] }

  # Spellings that differ only by capitals are one value, named by the
  # spelling most people have, or the first alphabetically on a tie.
  spellings = { for key, list in local.cleaned : key => {
    for c in list : lower(c.clean) => c.clean... if c.clean != ""
  } }
  spelling_counts = { for key, by_lower in local.spellings : key => {
    for lowered, cleans in by_lower : lowered => {
      for spelling, uses in { for c in cleans : c => true... } : spelling => length(uses)
    }
  } }
  # keys and values use the same alphabetical order, so the first maximum wins a tie.
  preferred = { for key, by_lower in local.spelling_counts : key => {
    for lowered, counts in by_lower : lowered => keys(counts)[index(values(counts), max(values(counts)...))]
  } }
  named = { for key, list in local.cleaned : key => [
    for c in list : {
      identity = c.identity
      raw      = c.raw
      name     = c.clean == "" ? "" : local.preferred[key][lower(c.clean)]
    }
  ] }

  # tag key => value name => the people who have it.
  groups = { for key, list in local.named : key => {
    for c in list : c.name => c.identity... if c.name != ""
  } }

  # One rule per value: any listed identity, on any listed provider.
  rules = { for key, by_name in local.groups : key => {
    for name, identities in by_name : name => join(" OR ", [
      for provider, tag in var.identity_sources :
      "(costs.provider = '${provider}' AND tags.name = '${replace(tag, "'", "''")}' AND tags.value IN (${join(", ", [for id in sort(identities) : "'${replace(id, "'", "''")}'"])}))"
    ])
  } }

  # A column with more values than Vantage allows in one tag is split into
  # parts, and the tag itself copies whichever part has a value.
  chunks = { for key, by_name in local.groups : key => chunklist(keys(by_name), var.max_values_per_tag) }
  parts = merge({}, [for key, list in local.chunks : {
    for i, names in list : "${key} part ${i + 1}" => { field = key, names = names }
  } if length(list) > 1]...)
  tags = { for key, list in local.chunks : key => {
    names = length(list) == 1 ? list[0] : []
    parts = length(list) > 1 ? [for i, names in list : "${key} part ${i + 1}"] : []
  } if length(list) > 0 }

  # Checks. local.problems stops the plan, and the rest are warnings.
  wanted_user_columns   = distinct(compact(concat([var.user_columns.identity, local.join_column], keys(var.user_tags))))
  wanted_lookup_columns = distinct(compact(concat([local.lookup_key], keys(var.lookup_tags))))

  merged_spellings = flatten([for key, by_lower in local.spelling_counts : [
    for lowered, counts in by_lower : "${key}: ${join(" and ", formatlist("\"%s\"", keys(counts)))} are treated as one value, \"${local.preferred[key][lowered]}\"."
    if length(counts) > 1
  ]])
  blank_records              = [for u in local.users : u.record if u.identity == ""]
  can_join                   = local.join_column != "" && local.lookup_key != "" && contains(local.users_headers, local.join_column) && contains(local.lookup_headers, local.lookup_key)
  missing_keys               = local.can_join ? sort(tolist(toset([for u in local.people : u.join if u.join != "" && !can(local.lookup_rows[u.join])]))) : []
  blank_join_records         = local.can_join && length(var.lookup_tags) > 0 ? [for u in local.users : u.record if u.join == "" && u.identity != "" && !lookup(local.conflicting_people, u.identity, false)] : []
  conflicting_people_message = "${length(local.conflicting_people)} identit${length(local.conflicting_people) == 1 ? "y is" : "ies are"} on several rows of ${var.users_file} with different values, so ${length(local.conflicting_people) == 1 ? "it gets" : "they get"} no tags until there's one row per person: ${join(", ", keys(local.conflicting_people))}."

  problems = concat(
    # Terraform 1.7 supplies a year-one plantimestamp during variable validation.
    timecmp("${var.backfill_until}T00:00:00Z", plantimestamp()) > 0 ? ["Use the first day of the current month or an earlier month, like 2026-12-01."] : [],
    [for setting, path in local.file_paths : "${path} wasn't found. Put it next to main.tf, or set ${setting} to its path." if !local.file_exists[setting]],
    [for setting, path in local.file_paths : "${path} isn't saved as UTF-8. In Excel, use File > Save As and pick CSV UTF-8 (Comma delimited)." if local.file_exists[setting] && local.file_text[setting] == null],
    [for setting, path in local.file_paths : "${path} couldn't be read as a CSV. Check for an empty file, two columns with the same name, a row with more or fewer cells than the header, or a quote that isn't closed." if local.file_text[setting] != null && local.csv_rows[setting] == null],
    [for setting, rows in local.csv_rows : "${local.file_paths[setting]} has no rows under its header." if try(length(rows) == 0, false)],
    [for column in local.wanted_user_columns : "${var.users_file} has no column \"${column}\". Its columns are: ${join(", ", local.users_headers)}." if length(local.users_raw) > 0 && !contains(local.users_headers, column)],
    [for column in local.wanted_lookup_columns : "${var.lookup_file} has no column \"${column}\". Its columns are: ${join(", ", local.lookup_headers)}." if length(local.lookup_raw) > 0 && !contains(local.lookup_headers, column)],
    var.lookup_file != null || length(var.lookup_tags) == 0 ? [] : ["lookup_tags is set, but lookup_file isn't."],
    var.lookup_file == null || (local.join_column != "" && local.lookup_key != "") ? [] : ["lookup_file needs both user_columns.join and lookup_key, the two columns that connect the files."],
    length(local.field_list) > 0 ? [] : ["Nothing to tag yet. List at least one column in user_tags or lookup_tags."],
    [for key, list in local.fields_by_key : "The tag key \"${key}\" is used for more than one column (${join(", ", [for f in list : f.column])}). Give each column its own key." if length(list) > 1],
    [for part in keys(local.parts) : "\"${part}\" is needed for a split tag, so it can't also be a tag key of yours." if contains(keys(local.fields), part)],
    # Bad rows are skipped one by one. These stop the plan only when nothing
    # usable is left, since applying would then delete the tags.
    length(local.users_raw) > 0 && contains(local.users_headers, var.user_columns.identity) && length(local.people) == 0 ? ["No row of ${var.users_file} has a usable ${var.user_columns.identity}, so applying would delete every tag. Check that user_columns.identity names the column with the emails."] : [],
    length(local.people) > 0 && length(var.lookup_tags) > 0 && local.can_join && length([for u in local.people : u if can(local.lookup_by_key[u.join])]) == 0 ? ["No ${local.join_column} in ${var.users_file} has a usable row in ${var.lookup_file == null ? "" : var.lookup_file}, so applying would delete every tag that comes from that file. Check that both files write the IDs the same way, with the same leading zeros."] : [],
  )
}

# Parts of a tag whose column has more values than fit in one tag.
resource "vantage_virtual_tag_config" "part" {
  for_each = local.parts

  key            = each.key
  backfill_until = var.backfill_until
  overridable    = var.overridable
  values = [for name in each.value.names : {
    name   = name
    filter = sensitive(local.rules[each.value.field][name])
  }]
}

# One tag per selected column. The filters hold the people's identities, so
# they're marked sensitive: a plan shows which values change, not the emails.
resource "vantage_virtual_tag_config" "tag" {
  for_each = local.tags

  key            = each.key
  backfill_until = var.backfill_until
  overridable    = var.overridable
  values = [for name in each.value.names : {
    name   = name
    filter = sensitive(local.rules[each.key][name])
  }]
  collapsed_tag_keys = [for part in each.value.parts : {
    key       = vantage_virtual_tag_config.part[part].key
    providers = local.providers
  }]
}

# Shown as a warning: these people still get the tags that come from the
# users file.
check "lookup_rows" {
  assert {
    condition     = length(local.missing_keys) == 0
    error_message = "${length(local.missing_keys)} ${local.join_column} value(s) in ${var.users_file} have no row in ${var.lookup_file == null ? "the lookup file" : var.lookup_file}: ${join(", ", local.missing_keys)}. Their people get no tags from that file."
  }
}

check "rows_without_a_group_id" {
  assert {
    condition     = length(local.blank_join_records) == 0
    error_message = "People in ${var.users_file} have no ${local.join_column} in CSV record(s) ${join(", ", local.blank_join_records)}. They get no tags from ${var.lookup_file == null ? "the lookup file" : var.lookup_file}."
  }
}

check "rows_without_an_identity" {
  assert {
    condition     = length(local.blank_records) == 0 || !contains(local.users_headers, var.user_columns.identity)
    error_message = "${length(local.blank_records)} row(s) of ${var.users_file} have no ${var.user_columns.identity} and are skipped: CSV record(s) ${join(", ", local.blank_records)}."
  }
}

check "people_on_several_rows" {
  assert {
    condition     = length(local.conflicting_people) == 0
    error_message = local.conflicting_people_message
  }
}

check "lookup_keys_on_several_rows" {
  assert {
    condition     = length(local.conflicting_keys) == 0
    error_message = "${var.lookup_file == null ? "The lookup file" : var.lookup_file} has several different rows for ${local.lookup_key} ${join(", ", keys(local.conflicting_keys))}, so their people get no tags from that file until there's one row per ${local.lookup_key}."
  }
}

check "spellings" {
  assert {
    condition     = length(local.merged_spellings) == 0
    error_message = "Some spellings differ only by capitals. Use one spelling in the file to choose the name yourself.\n- ${join("\n- ", local.merged_spellings)}"
  }
}

output "summary" {
  description = "What the files turn into. Check it against what you expect before you apply."
  value = {
    people           = length(local.people)
    virtual_tag_keys = length(local.tags) + length(local.parts)
    tags = { for key, by_name in local.groups : key => {
      values          = length(by_name)
      people          = length(flatten(values(by_name)))
      parts           = length(local.chunks[key]) > 1 ? length(local.chunks[key]) : 0
      without_a_value = length(local.people) - length(flatten(values(by_name)))
    } }
    not_created = [for key in keys(local.fields) : key if !contains(keys(local.tags), key)]
  }

  precondition {
    condition     = length(local.problems) == 0
    error_message = "Fix these before anything changes in Vantage:\n- ${join("\n- ", local.problems)}"
  }
}

output "people_per_value" {
  description = "How many people sit behind each tag value. When a file changes, the plan shows these counts before and after."
  value       = { for key, by_name in local.groups : key => { for name, identities in by_name : name => length(identities) } }
}

output "renamed_values" {
  description = "Values whose name in Vantage differs from the file: cleaned to fit the characters Vantage allows, or merged with another spelling."
  value = { for key, list in local.named : key => {
    for raw, names in { for c in list : c.raw => c.name... if c.name != "" && c.name != c.raw } : raw => names[0]
  } if anytrue([for c in list : c.name != "" && c.name != c.raw]) }
}

output "fingerprint" {
  description = "Hash of the matching rules only. Run terraform plan to see changes to parts, backfill or other settings."
  value       = sha256(jsonencode(local.rules))
}
