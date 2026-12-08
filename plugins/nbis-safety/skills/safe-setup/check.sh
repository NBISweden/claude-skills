#!/usr/bin/env bash
# Read-only check of a project before /nbis-safety:safe-setup writes anything.
# Prints file names and settings keys only, never file contents. The one exception is the
# sandbox and permission-mode keys listed under "Existing sandbox settings": paths, hosts and
# command patterns the user must review.
# Usage: check.sh [project-dir]   (default: current directory)
#        check.sh --verify [project-dir]   what is configured, tested and not tested, one line each;
#        exit 1 if a line says NO or NOT BLOCKED. Uses only bash builtins, jq and curl.
# shellcheck disable=SC2154  # $home is set in lib-project.sh, which shellcheck does not follow here
# shellcheck disable=SC2016  # the many jq programs: $x in them is jq's
set -u
verify=
[ "${1:-}" = --verify ] && { verify=1; shift; }
[ -z "$verify" ] && here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "${1:-.}" || exit 1
project=$(pwd -P)

# --verify runs from the lone copy in .nbis-safety/, so it needs nothing from lib-project.sh
if [ -n "$verify" ]; then
  say() { printf '%s\n' "$*"; }
  status=0 notblocked=
  line() { say "$*"; case $* in *": NO "*) status=1 ;; *": NOT BLOCKED "*) status=1 notblocked=1 ;; esac; }
  p=.claude/settings.json l=.claude/settings.local.json u=~/.claude/settings.json
  pbad='' ubad='' pj='' uj='' aj=''
  # Claude Code's merge: a later file overrides single values, lists from every file add up
  merge='def m($a; $b): if ($a|type) == "object" and ($b|type) == "object" then reduce ($b|keys_unsorted[]) as $k ($a; .[$k] = m($a[$k]; $b[$k]))
    elif ($a|type) == "array" and ($b|type) == "array" then $a + $b elif $b == null then $a else $b end;'
  if ! command -v jq >/dev/null; then pbad="jq is not installed" ubad=$pbad
  else
    # -f -s: inside the sandbox a missing local file can show up as an empty placeholder
    files=("$p"); [ -f "$l" ] && [ -s "$l" ] && files+=("$l")
    pj=$(jq -e -s "$merge"' if length > 0 and all(.[]; type == "object") then reduce .[] as $x ({}; m(.; $x))
      | . + {denyRead: (.sandbox.filesystem.denyRead // []), deny: (.permissions.deny // [])} else empty end' \
      "${files[@]}" 2>/dev/null) || pbad="cannot read $p${files[1]:+ or $l}"
    # jq 1.6 exits 0 on an empty file
    uj=$(jq -e 'if type == "object" then . else empty end' "$u" 2>/dev/null) && [ -n "$uj" ] || ubad="cannot read ~/.claude/settings.json"
    # user, project and local together, for the protections a user setting can undo
    [ -z "$pbad$ubad" ] && aj=$(jq -n --argjson u "$uj" --argjson p "$pj" "$merge"' m($u; $p)')
  fi
  mi=${CHECK_PROC:-/proc}/self/mountinfo
  last_mount() {   # $1: absolute path; prints "<type> <options>" of the last mount on it (Linux)
    D=$1 awk '{ p = $5; gsub(/\\040/, " ", p) } p == ENVIRON["D"] { for (i = 7; $i != "-"; i++) ; m = $(i + 1) " " $6 }
      END { if (m == "") exit 1; print m }' "$mi"
  }
  masked() {   # $1: absolute path of a folder; true when the sandbox visibly hides it
    # Linux: the last mount on it is the sandbox's empty tmpfs. allowRead puts a bind mount on top,
    # and a folder can refuse entry for other reasons (chmod 000), so neither counts.
    # macOS has no mountinfo: there the sandbox refuses entering or listing the folder.
    if [ -r "$mi" ]; then case $(last_mount "$1") in "tmpfs "*) ;; *) return 1 ;; esac
    else ! (cd "$1" 2>/dev/null && ls . >/dev/null 2>&1)
    fi
  }
  tested() {   # $1: absolute path of a folder, $2: what. Run only inside the sandbox.
    if [ ! -e "$1" ]; then line "not tested: $2 (the folder does not exist)"
    elif masked "$1"; then line "tested: blocked  $2"
    elif [ -r "$mi" ]; then line "tested: NOT BLOCKED  $2 (the sandbox does not hide it)"
    else line "not tested: $2 (nothing shows the sandbox hid it)"
    fi
  }
  conf() {   # $1: jq test, $2: what, $3: settings JSON, $4: why it is unknown, if it is
    if [ -n "$4" ]; then line "configured: unknown  $2 ($4)"
    elif jq -e "$1" <<<"$3" >/dev/null 2>&1; then line "configured: yes  $2"
    else line "configured: NO  $2"; fi
  }
  both() {   # conf on user and project settings together; when the sandbox hides the user file,
    # the project alone can still break the rule, but never make it pass
    if [ -z "$pbad" ] && [ -n "$ubad" ] && ! jq -e "$1" <<<"$pj" >/dev/null 2>&1; then line "configured: NO  $2"
    else conf "$1" "$2" "$aj" "${pbad:-$ubad}"; fi
  }

  # Read block: a harmless file with known content that safe-setup placed in a folder it blocks.
  what="reading a blocked project folder"
  if [ -n "$pbad" ]; then read_line="not tested: $what ($pbad)"
  elif ! jq -e 'any(.denyRead[]; rtrimstr("/") == "./.nbis-safety/blocked")' <<<"$pj" >/dev/null; then
    read_line="not tested: $what (safe-setup has not placed the test file; run it again)"
  else
    # A read that fails proves nothing by itself. It counts as blocked only when the sandbox's hand shows:
    # on Linux the folder is covered by a mount of its own, on macOS listing it is refused.
    c=
    { IFS= read -r c < .nbis-safety/blocked/canary; } 2>/dev/null
    if [ "$c" = "nbis-safety canary: this file holds nothing secret" ]; then read_line="tested: NOT BLOCKED  $what"
    elif [ -n "$c" ]; then read_line="not tested: $what (the test file has changed; run safe-setup again)"
    elif [ ! -d .nbis-safety/blocked ]; then read_line="not tested: $what (the test file is missing; run safe-setup again)"
    elif masked "$project/.nbis-safety/blocked"; then read_line="tested: blocked  $what"
    elif [ -r . ]; then read_line="not tested: $what (the test file is missing or empty, and nothing shows the sandbox hid it; run this in a Claude session, or run safe-setup again)"
    else read_line="not tested: $what (cannot read the project folder)"
    fi
  fi
  outside='' inside=''
  case $read_line in
    *"NOT BLOCKED"*)
      outside=1
      say "note: the test file was readable, so this ran outside the sandbox (typed with ! or in a terminal) or the sandbox is off. Ask Claude to run it in a session to test the sandbox." ;;
    "tested: blocked"*) inside=1 ;;   # in the sandbox, and its hand shows: the folders below can be tested the same way
  esac
  line "$read_line"

  conf '.sandbox.enabled == true' "sandbox on in this project" "$pj" "$pbad"
  conf '.sandbox.failIfUnavailable == true' "Claude Code stops if the sandbox cannot start" "$pj" "$pbad"
  conf '.sandbox.allowUnsandboxedCommands == false' "a failed command is not retried outside the sandbox" "$pj" "$pbad"
  both '(.sandbox.excludedCommands // []) | length == 0' "no command is excluded from the sandbox"
  both '[.sandbox.filesystem.disabled, .sandbox.enableWeakerNestedSandbox, .sandbox.enableWeakerNetworkIsolation] | any(. == true) | not' "no setting weakens the sandbox"
  both '.permissions.defaultMode != "bypassPermissions"' "permission checks are not bypassed"
  if [ -n "$pbad" ] || jq -e '.sandbox.autoAllowBashIfSandboxed == false' <<<"$pj" >/dev/null; then
    conf '.autoMemoryEnabled == false' "memory off" "$pj" "$pbad"
  else line "not tested: memory off (NBIS's own open code keeps memory)"
  fi
  conf '(.sandbox.filesystem.denyWrite // [] | map(rtrimstr("/"))) as $w | .deny as $d
    | all("./.claude", "./.nbis-safety", "./AGENTS.md", "./CLAUDE.md"; IN($w[]))
    and all("Edit(/.claude/**)", "Edit(/.nbis-safety/**)", "Edit(/AGENTS.md)", "Edit(/CLAUDE.md)"; IN($d[]))' \
    "the agent cannot change its settings, this check or AGENTS.md" "$pj" "$pbad"
  if [ -n "$inside" ] && [ -r "$mi" ]; then   # denyWrite shows as a read-only mount on each
    ro=1
    for f in .claude .nbis-safety AGENTS.md CLAUDE.md; do
      [ -e "$project/$f" ] || continue   # safe-setup adds CLAUDE.md only to a project that has one
      case $(last_mount "$project/$f") in *" ro,"*|*" ro") ;; *) ro='' ;; esac
    done
    if [ -n "$ro" ]; then line "tested: blocked  shell commands changing the settings, this check or AGENTS.md"
    else line "tested: NOT BLOCKED  shell commands changing the settings, this check or AGENTS.md"; fi
  fi
  # allowRead with the same path re-opens a folder (the narrower path wins, so "." does not)
  conf '[.sandbox.filesystem.allowRead // [] | .[] | rtrimstr("/") | select(. == "~" or . == env.HOME)] as $open
    | any(.denyRead[]; . == "~/" or . == "~") and ($open | length == 0)' "home is blocked for shell commands" "$pj" "$pbad"
  [ -n "$inside" ] && tested "$(cd ~ 2>/dev/null && pwd -P)" "home"
  # Data folders by number, never by path: a path can carry an identifier.
  # The matching Read() deny rule is what keeps Claude's own file tools out.
  [ -z "$pbad" ] && while IFS=$'\t' read -r n ok d; do
    line "configured: $ok  data folder $n out of reach of shell commands and Claude's file tools"
    [ -n "$inside" ] && tested "$(cd "$d" 2>/dev/null && pwd -P || printf '%s' "$d")" "data folder $n"
  done < <(P=$project jq -r 'def abs: rtrimstr("/") | if . == "." then $ENV.P elif startswith("./") then $ENV.P + .[1:]
      elif startswith("~/") then $ENV.HOME + .[1:] elif startswith("/") then . else $ENV.P + "/" + . end;
    .deny as $deny | [.sandbox.filesystem.allowRead // [] | .[] | abs] as $allow
    | [.denyRead[] | rtrimstr("/") | select(. != "~" and . != "./.nbis-safety/blocked")] | to_entries[]
    | (.value | if startswith("./") then "Read(/" + .[2:] + "/**)" elif startswith("/") then "Read(/" + . + "/**)"
               else "Read(" + . + "/**)" end) as $rule
    | (.value | abs) as $v
    | [.key + 1, (if any($deny[]; . == $rule) and all($allow[]; . != $v and (startswith($v + "/") | not)) then "yes" else "NO" end), $v]
    | @tsv' <<<"$pj")
  conf '.sandbox.network.strictAllowlist == true' "network list is a hard limit" "$uj" "$ubad"
  # strictAllowlist ignores a list in the project (VERIFICATION.md): without one beside it, every host is refused
  [ -z "$ubad" ] && jq -e '.sandbox.network.strictAllowlist == true' <<<"$uj" >/dev/null 2>&1 &&
    conf '(.sandbox.network.allowedDomains // []) | length > 0' "hosts listed next to strictAllowlist in ~/.claude/settings.json" "$uj" ""
  conf '.autoMode.classifyAllShell == true' "every shell command goes through the classifier" "$uj" "$ubad"

  # Network: a host that is not on the list. Only the proxy's own refusal counts, so no online check is needed first.
  what="a host outside the network list"
  if jq -e -n --argjson p "${pj:-null}" --argjson u "${uj:-null}" '[$p, $u | .sandbox?.network?.allowedDomains[]?] | any(. == "example.com" or . == "*.com" or . == "*")' >/dev/null 2>&1; then
    line "not tested: network (the test host example.com is on a network list)"
  elif ! command -v curl >/dev/null; then line "not tested: network (curl is not installed)"
  elif hdr=$(curl -q -s -o /dev/null -D - -w 'connect=%{http_connect}' --max-time 5 https://example.com); then line "tested: NOT BLOCKED  $what"
  elif [ -n "$outside" ]; then line "not tested: network (a host outside the list was refused, but this run is outside the sandbox)"
  else
    # Only the sandbox proxy's own refusal counts, read as Claude Code reads it; DNS, TLS and timeouts prove nothing
    shopt -s nocasematch
    case $hdr in
      *"x-proxy-error: blocked-by-allowlist"*connect=403|*"x-deny-reason: host_not_allowed"*connect=403)
        line "tested: blocked  $what, for a plain command"
        # tested 2.1.332: without strictAllowlist, an agent's per-command allowed_domains connected in auto mode, unasked
        { [ -z "$ubad" ] && jq -e '.sandbox.network.strictAllowlist == true' <<<"$uj" >/dev/null 2>&1; } ||
          say "note: unless strictAllowlist is on, the agent can list a host for a single command, and in auto mode nothing asks first." ;;
      *) line "not tested: network (example.com failed, but not with the sandbox's refusal: DNS, TLS, a timeout or another proxy)" ;;
    esac
  fi
  [ -n "$notblocked" ] && say "note: the configured lines read only the project's settings files and ~/.claude/settings.json. A --settings argument or managed settings can override them: where a tested line says NOT BLOCKED, that is what holds."
  exit "$status"
fi

# shellcheck source=lib-project.sh disable=SC1091  # lib-project.sh is checked on its own
. "$here/lib-project.sh"

check_claude_version

check_endpoint

say "== Sandbox dependencies"
case "$(uname -s)" in
  Linux)
    for t in bwrap socat; do
      if command -v "$t" >/dev/null; then say "ok: $t"; else say "MISSING: $t (sudo apt-get install bubblewrap socat)"; fi
    done
    if command -v bwrap >/dev/null; then
      ctx=$(bwrap --ro-bind / / --dev /dev --proc /proc cat /proc/self/attr/current 2>/dev/null | tr -d '\0')
      case "$ctx" in
        *unpriv_bwrap*) say "BLOCKED: AppArmor confines bwrap as unpriv_bwrap; sandboxed commands will fail (Ubuntu's bwrap-userns-restrict profile)" ;;
        "") say "could not test bwrap (already inside a sandbox, or blocked)" ;;
        *) say "ok: bwrap runs as: $ctx" ;;
      esac
    fi ;;
  Darwin) say "ok: macOS uses Seatbelt" ;;
  *) say "UNSUPPORTED: $(uname -s) has no Claude Code sandbox" ;;
esac

say "== Toolchain under home (needs allowRead when home is denied)"
dirs=()   # paths relative to $home
skipped=()
keep() {   # $1: directory to re-open for reading
  local r
  r=$(cd "$1" 2>/dev/null && pwd -P) || return   # resolved, as $project and $home are
  case "$r" in "$home"/*) ;; *) return ;; esac
  case "$r/" in "$project"/*) return ;; esac   # inside the project: readable already
  case "$project/" in "$r"/*) skipped+=("${r#"$home"/}"); return ;; esac
  dirs+=("${r#"$home"/}")
}
is_install() {   # $1: folder; true when it holds an install and nothing else
  # conda, venv, a JDK (release) and R (library/base) mark their root;
  # pyenv, nvm, sdkman and the like keep versions under a dot folder
  [ -e "$1/conda-meta" ] || [ -e "$1/pyvenv.cfg" ] || [ -e "$1/release" ] || [ -d "$1/library/base" ] && return 0
  case "$1" in "$home"/.*) return 0 ;; esac
  local d
  for d in "$1"/*/; do
    case $(basename "$d") in bin|lib|lib32|lib64|libexec|include|share|man|etc|ssl) ;; *) return 1 ;; esac
  done
}
root_of() {   # $1: executable path; prints the folders to re-open: the install root (the part before
  # the last /bin/) when it holds only an install, otherwise just the bin folder: ~/work/bin must not
  # re-open the other projects in ~/work
  local r=${1%/bin/*}
  [ "$r" = "$1" ] && r=$(dirname "$1")
  case "$r" in
    "$home") echo "$home/bin" ;;
    "$home/.local") echo "$home/.local/bin"; echo "$home/.local/lib" ;;   # not ~/.local/share
    *) if [ "$r" = "$(dirname "$1")" ] || is_install "$r"; then echo "$r"; else echo "$r/bin"; fi ;;
  esac
}
for t in python python3 R Rscript conda mamba micromamba node nextflow snakemake java; do
  p=$(command -v "$t" 2>/dev/null) || continue
  while read -r r; do keep "$r"; done < <(root_of "$(readlink -f "$p")")
done
for p in "${CONDA_PREFIX:-}" "$(conda info --base 2>/dev/null)"; do
  [ -n "$p" ] && keep "$p"
done
[ -d ~/R ] && keep "$HOME/R"
# PATH entries under home, exactly (hooks such as rtk run from there inside the sandbox)
IFS=: read -ra path_dirs <<<"$PATH"
for p in "${path_dirs[@]}"; do
  [ -d "$p" ] && keep "$p"
done
# From a variable: bash 3.2 (macOS's /bin/bash) keeps the backslash of a literal \~ here
# shellcheck disable=SC2088  # a label for the user, not a path to expand
tilde='~/'
if [ "${#dirs[@]}" -gt 0 ]; then printf '%s\n' "${dirs[@]/#/$tilde}" | sort -u; else say "(none)"; fi
[ "${#skipped[@]}" -gt 0 ] && printf 'SKIPPED (holds the project, never allow it): %s\n' "${skipped[@]/#/$tilde}" | sort -u

say "== Storage outside home (readable by shell commands unless blocked like a data folder)"
mi=${CHECK_PROC:-/proc}/self/mountinfo
if [ -r "$mi" ]; then
  # Not the system's own or pseudo file systems, and not home or a folder above it: denyRead covers home
  awk -v home="$home" '{ for (i = 7; $i != "-"; i++) ; t = $(i + 1); m = $5; gsub(/\\040/, " ", m) }
    t ~ /^(proc|sysfs|tmpfs|devpts|devtmpfs|cgroup2?|mqueue|overlay|securityfs|debugfs|tracefs|pstore|bpf|autofs|hugetlbfs|configfs|fusectl|binfmt_misc|squashfs|efivarfs|ramfs|nsfs|rpc_pipefs|fuse\.portal|fuse\.gvfsd-fuse|nfsd)$/ { next }
    m == "/" || m ~ /^\/(boot|snap|usr|etc|proc|sys|dev|var\/lib|var\/snap|run\/snapd)(\/|$)/ { next }
    m == home || index(home "/", m "/") == 1 || index(m, home "/") == 1 { next }
    !seen[m]++ { print "mount: " m }' "$mi" | head -20
elif [ -d /Volumes ]; then   # macOS: the system disk is a link to /
  for v in /Volumes/*; do [ -e "$v" ] && [ ! -L "$v" ] && say "mount: $v"; done
fi
say "(done)"

say "== Existing sandbox settings (merged with what safe-setup writes; review each)"
if command -v jq >/dev/null; then
  for f in ~/.claude/settings.json .claude/settings.json .claude/settings.local.json; do
    [ -f "$f" ] || continue
    jq -r --arg f "$f" '
      (.sandbox // {}) as $s |
      [ ($s.enabled == false | select(.) | "sandbox.enabled is false"),
        ($s.failIfUnavailable == false | select(.) | "sandbox.failIfUnavailable is false"),
        ($s.allowUnsandboxedCommands == true | select(.) | "sandbox.allowUnsandboxedCommands is true"),
        ($s.autoAllowBashIfSandboxed == true | select(.) | "sandbox.autoAllowBashIfSandboxed is true"),
        ($s.filesystem.disabled == true | select(.) | "sandbox.filesystem.disabled is true"),
        ($s.enableWeakerNestedSandbox == true | select(.) | "sandbox.enableWeakerNestedSandbox is true"),
        ($s.enableWeakerNetworkIsolation == true | select(.) | "sandbox.enableWeakerNetworkIsolation is true"),
        ($s.excludedCommands[]? | "sandbox.excludedCommands: \(.)"),
        ($s.filesystem.allowRead[]? | "sandbox.filesystem.allowRead: \(.)"),
        ($s.filesystem.allowWrite[]? | "sandbox.filesystem.allowWrite: \(.)"),
        ($s.network.allowedDomains[]? | "sandbox.network.allowedDomains: \(.)"),
        ($s.network.strictAllowlist == true | select(.) | "sandbox.network.strictAllowlist is true"),
        (.autoMode.classifyAllShell == true | select(.) | "autoMode.classifyAllShell is true"),
        (.permissions.defaultMode // empty | select(. == "bypassPermissions") | "permissions.defaultMode is \(.)"),
        (.permissions.deny[]? | select(test("^[A-Za-z]+\\(//\\*\\*")) | "permissions.deny \(.) is not enforced for shell commands on Linux"),
        (select($f | startswith("/")) | .permissions.deny[]? | select(test("^[A-Za-z]+\\(/[^/]")) | "permissions.deny \(.) anchors at ~/.claude here, so it covers no project")
      ] | .[] | "\($f): \(.)"' "$f" 2>/dev/null || say "$f: not valid JSON"
  done
  jq -e '.autoMode.classifyAllShell == true' ~/.claude/settings.json >/dev/null 2>&1 \
    || say "NOTE: autoMode.classifyAllShell is not set in ~/.claude/settings.json"
  say "(done)"
else say "jq not installed, skipped: check these files by hand"
fi

say "== Environment variable names matching TOKEN|KEY|SECRET|PASSWORD (names only; every command sees them, sandbox or not)"
scan_env

say "== Project: $project"
case "$project" in "$home") say "WARNING: this is your home directory, run from a project folder" ;; esac
scan_project

say "== MCP servers (names only)"
scan_mcp

say "== gitleaks"
scan_gitleaks
