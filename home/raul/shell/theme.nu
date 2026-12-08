# Nord colours, matching the prompt segments in config.nu

const snow = "#D8DEE9"
const bright = "#ECEFF4"
const dim = "#616E88" # a lighter polar night, readable on dark backgrounds
const surface = "#4C566A"
const teal = "#8FBCBB"
const cyan = "#88C0D0"
const blue = "#81A1C1"
const red = "#BF616A"
const orange = "#D08770"
const yellow = "#EBCB8B"
const green = "#A3BE8C"
const purple = "#B48EAD"

# Values in tables and other output
$env.config.color_config = ($env.config.color_config | merge {
  separator: $surface
  header: {fg: $cyan, attr: b}
  row_index: {fg: $dim}
  empty: $blue
  leading_trailing_space_bg: {bg: $surface}
  bool: $orange
  int: $snow
  float: $snow
  filesize: $teal
  duration: $snow
  datetime: $blue
  range: $snow
  string: $snow
  glob: $snow
  nothing: $dim
  binary: $purple
  cell-path: $snow
  record: $snow
  list: $snow
  block: $snow
  closure: $teal
  semver: $purple
  semver-range: $purple
  hints: $dim
  search_result: {fg: $bright, bg: $surface}

  # Syntax highlighting of what you type
  shape_internalcall: {fg: $cyan, attr: b}
  shape_external: $cyan
  shape_external_resolved: {fg: $cyan, attr: b}
  shape_externalarg: $snow
  shape_keyword: {fg: $blue, attr: b}
  shape_operator: $blue
  shape_pipe: {fg: $blue, attr: b}
  shape_redirection: {fg: $blue, attr: b}
  shape_flag: $teal
  shape_string: $green
  shape_raw_string: $green
  shape_string_interpolation: $green
  shape_int: $purple
  shape_float: $purple
  shape_range: $purple
  shape_datetime: $purple
  shape_binary: $purple
  shape_bool: $orange
  shape_nothing: $orange
  shape_literal: $orange
  shape_variable: $snow
  shape_vardecl: $snow
  shape_signature: $teal
  shape_custom: $snow
  shape_filepath: $snow
  shape_directory: $snow
  shape_globpattern: $yellow
  shape_glob_interpolation: $yellow
  shape_match_pattern: $green
  shape_block: $snow
  shape_closure: $snow
  shape_list: $snow
  shape_record: $snow
  shape_table: $snow
  shape_matching_brackets: {attr: u}
  shape_garbage: {fg: $bright, bg: $red}
})

# Completion and history menus
const menu_style = {
  text: $snow
  selected_text: {fg: $bright, bg: $surface}
  description_text: $dim
  match_text: {fg: $cyan}
  selected_match_text: {fg: $cyan, bg: $surface}
}

$env.config.menus ++= [
  {
    name: completion_menu
    only_buffer_difference: false
    marker: $"(ansi reset) ❯ "
    type: {layout: columnar, columns: 4, col_width: 20, col_padding: 2}
    style: $menu_style
  }
  {
    name: history_menu
    only_buffer_difference: true
    marker: $"(ansi reset) ? "
    type: {layout: list, page_size: 10}
    style: $menu_style
  }
]

# File names in `ls` (24-bit colour codes for the values above)
$env.LS_COLORS = [
  "di=1;38;2;129;161;193" # directories: blue
  "ln=38;2;136;192;208" # links: cyan
  "ex=38;2;163;190;140" # executables: green
  "or=38;2;191;97;106" # broken links: red
  "fi=38;2;216;222;233" # files: snow
] | str join ":"

# fzf (ctrl-r, ctrl-t, alt-c)
$env.FZF_DEFAULT_OPTS = $"--color=fg:($snow),fg+:($bright),bg+:($surface),hl:($cyan),hl+:($cyan),prompt:($blue),pointer:($bright),marker:($green),spinner:($teal),info:($dim),header:($dim),border:($surface)"
