# Nushell config. Integrations that need Nix store paths (direnv, fzf,
# carapace, nix-your-shell) are generated into autoload/ by ./default.nix.
# Highlighting, history suggestions and emacs keys are built in.

$env.config.show_banner = false
$env.config.history.file_format = "sqlite"
$env.config.history.max_size = 1_000_000
$env.config.completions.algorithm = "prefix"
$env.config.completions.case_sensitive = false

# Aliases
alias grep = ^grep --color=auto
alias mv = mv --interactive
alias rm = rm --interactive-once --verbose
alias vi = vim

def --wrapped wget [...args] {
  ^wget $"--hsts-file=($nu.home-dir)/.cache/wget-hsts" ...$args
}

# Long listing with hidden files, directories first
def la [path: path = "."] {
  ls --all --long $path
  | sort-by type name
  | select mode user group size modified name target
}

# Search running processes (the pattern is a regex, case-insensitive)
def p [pattern: string] {
  ps --long | where command =~ $"\(?i\)($pattern)"
}

# Prompt
def prompt-segment [bg: string, fg: string, text: string] {
  $"(ansi --escape {bg: $bg, fg: $fg}) ($text) (ansi reset)"
}

$env.PROMPT_COMMAND = {||
  # am/pm by hand: %P comes out empty in locales such as es_ES
  let now = date now
  let suffix = if ($now | format date "%H" | into int) < 12 { "am" } else { "pm" }
  let time = $"($now | format date '%I:%M')($suffix)"
  let dir = if $env.PWD == $nu.home-dir {
    "~"
  } else {
    $env.PWD | str replace $"($nu.home-dir)/" "~/"
  }

  [
    "\n"
    (prompt-segment "#2E3440" "#E5E9F0" $time)
    (prompt-segment "#3B4252" "#ECEFF4" $env.USER)
    (prompt-segment "#4C566A" "#ECEFF4" $dir)
    "\n"
  ] | str join
}
$env.PROMPT_COMMAND_RIGHT = ""
# Nushell colours the indicators itself unless they bring their own colour
$env.PROMPT_INDICATOR = $"(ansi reset) ❯ "
$env.PROMPT_MULTILINE_INDICATOR = $"(ansi reset) ∙ "

# Startup banner
do {
    let host = sys host
    let version = match $nu.os-info.name {
        "macos" => ($host.os_version? | default $host.kernel_version)
        _ => $host.kernel_version
    }
    let minutes = $host.uptime // 1min
    let uptime = [
      [value unit];
      [($minutes // 1440) "days"]
      [($minutes mod 1440 // 60) "hours"]
      [($minutes mod 60) "minutes"]
    ]
    | where value > 0
    | each {|it| $"($it.value) ($it.unit)" }
    | str join " "
    | default "just booted"

    print ([
      "\n"
      (prompt-segment "#2E3440" "#D8DEE9" "nu")
      (prompt-segment "#3B4252" "#D8DEE9" $uptime)
      (prompt-segment "#4C566A" "#D8DEE9" $version)
    ] | str join)
}
