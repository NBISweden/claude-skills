#!/usr/bin/env bash
# shellcheck disable=SC2088  # the ~/... strings are literal text that check.sh prints
# check.sh must list secret-like and data files by name, never print their contents,
# re-open only toolchain roots, and report settings that loosen the sandbox.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

home=$tmp/home
proj=$home/work/proj
venv=$home/research/code/.venv
mkdir -p "$proj/data" "$proj/src" "$proj/services/api" "$proj/.claude" "$venv/bin" "$home/.local/bin"
echo 'API_KEY=canary-secret-value' > "$proj/.env"
echo 'TOKEN=canary-nested-value' > "$proj/services/api/.env"
printf '@r1\nCANARYREAD\n+\nIIIIIIIIII\n' > "$proj/data/s1.fastq"
mkdir -p "$proj/work/ab/cdef" "$proj/.snakemake/x" "$proj/src/work"
ln -s ../../../data/s1.fastq "$proj/work/ab/cdef/s1.fastq"   # Nextflow stages inputs as links
printf '@r1\nCANARYREAD\n+\nIIIIIIIIII\n' > "$proj/.snakemake/x/s1.fq.gz"
echo 'code' > "$proj/src/work/notes.txt"   # a work folder with no data is not listed
echo 'print(1)' > "$proj/src/a.py"
mkdir -p "$home/.claude"
echo '{"permissions":{"deny":["Read(/**/.env)","Read(//**/*.pem)","Read(**/.env)","Read(~/.ssh/**)"]}}' > "$home/.claude/settings.json"
echo '{"sandbox":{"enabled":false,"autoAllowBashIfSandboxed":true,"excludedCommands":["python3 *"]}}' > "$proj/.claude/settings.local.json"
touch "$venv/pyvenv.cfg"
# a tool in the bin folder of a folder that also holds other projects, and one in a plain install
mkdir -p "$home/other/bin" "$home/other/proj2" "$home/opt/r4/bin" "$home/opt/r4/lib" "$home/jdk-17/bin" "$home/jdk-17/conf"
printf '#!/bin/sh\n' > "$venv/bin/python3"
printf '#!/bin/sh\n' > "$home/.local/bin/snakemake"
printf '#!/bin/sh\n' > "$home/other/bin/nextflow"
printf '#!/bin/sh\n' > "$home/opt/r4/bin/Rscript"
printf '#!/bin/sh\n' > "$home/jdk-17/bin/java"; touch "$home/jdk-17/release"
chmod +x "$venv/bin/python3" "$home/.local/bin/snakemake" "$home/other/bin/nextflow" "$home/opt/r4/bin/Rscript" "$home/jdk-17/bin/java"

# mounted storage: a cluster project area and a USB disk are listed, system and home mounts are not
mkdir -p "$tmp/proc-st/self"
hr=$(cd "$home" && pwd -P) above=$(cd "$tmp" && pwd -P)   # resolved, as check.sh compares them
{ echo '22 1 8:1 / / rw - ext4 /dev/sda1 rw'
  echo '23 22 8:2 / /boot/efi rw - vfat /dev/sda2 rw'
  echo '24 22 0:5 / /snap/core/1 ro - squashfs /dev/loop0 ro'
  echo '25 22 0:6 / /run/user/1000 rw - tmpfs tmpfs rw'
  echo "26 22 8:3 / $above rw - ext4 /dev/sda3 rw"
  echo "27 22 0:7 / $hr/Private rw - ecryptfs x rw"
  echo '28 22 0:8 / /proj/sens2023 rw - nfs4 srv:/proj rw'
  echo '30 22 0:9 / /crex rw - autofs systemd-1 rw'   # on-demand storage, not yet opened
  echo '31 22 0:10 / /proc/sys/fs/binfmt_misc rw - autofs systemd-1 rw'
  printf '%s\n' '29 22 8:17 / /media/u/USB\040disk rw - exfat /dev/sdb1 rw'; } > "$tmp/proc-st/self/mountinfo"
out=$(CHECK_PROC=$tmp/proc-st HOME=$home PATH="$venv/bin:$home/.local/bin:$home/other/bin:$home/opt/r4/bin:$home/jdk-17/bin:$PATH" CONDA_PREFIX=$home/work MY_API_TOKEN=canary-env-value \
  bash "$here/../skills/safe-setup/check.sh" "$proj" 2>&1)
fail=0
expect() { grep -qF -- "$1" <<<"$out" || { echo "FAIL: output lacks '$1'"; fail=1; }; }
refuse() { grep -qF -- "$1" <<<"$out" && { echo "FAIL: output contains '$1'"; fail=1; }; }
refuse_line() { grep -qxF -- "$1" <<<"$out" && { echo "FAIL: output has the line '$1'"; fail=1; }; }

expect './.env'
expect './services/api/.env'
expect './data'
expect '      1 ./work'
expect '      1 ./.snakemake'
refuse './src/work'
expect '== Sandbox dependencies'
refuse 'canary-secret-value'
refuse 'canary-nested-value'
refuse 'CANARYREAD'
expect 'env: MY_API_TOKEN'
refuse 'canary-env-value'
# toolchain: the venv root, not the first directory under home
expect '~/research/code/.venv'
refuse_line '~/research'
refuse_line '~/.local'
expect '~/.local/bin'
expect '~/other/bin'
refuse_line '~/other'
expect '~/opt/r4'
grep -qxF '~/jdk-17' <<<"$out" || { echo "FAIL: output lacks the line '~/jdk-17'"; fail=1; }   # the root, not just bin
expect 'mount: /proj/sens2023'
expect 'mount: /media/u/USB disk'
expect 'mount: /crex'
for m in / /boot/efi /snap/core/1 /run/user/1000 /proc/sys/fs/binfmt_misc "$above" "$hr/Private"; do refuse_line "mount: $m"; done
refuse '\~'   # bash 3.2 kept the backslash of a literal \~
# a CONDA_PREFIX that holds the project is never re-opened
expect 'SKIPPED (holds the project, never allow it): ~/work'
refuse_line '~/work'
# local settings that loosen the sandbox are reported
expect 'settings.local.json: sandbox.enabled is false'
expect 'settings.local.json: sandbox.excludedCommands: python3 *'
expect 'settings.local.json: sandbox.autoAllowBashIfSandboxed is true'
# the fixture's user settings lack classifyAllShell
expect 'NOTE: autoMode.classifyAllShell is not set'

# user-level deny rules that cover nothing are reported, working ones are not
expect 'permissions.deny Read(/**/.env) anchors at ~/.claude here'
expect 'permissions.deny Read(//**/*.pem) is not enforced for shell commands on Linux'
refuse 'Read(**/.env) anchors'
refuse 'Read(~/.ssh/**) anchors'

# a CONDA_PREFIX that holds the project, through a symlinked home (macOS /var -> /private/var, some servers)
ln -s "$home" "$tmp/homelink"
out=$(HOME=$tmp/homelink CONDA_PREFIX=$tmp/homelink/work bash "$here/../skills/safe-setup/check.sh" "$tmp/homelink/work/proj" 2>&1)
expect 'SKIPPED (holds the project, never allow it): ~/work'
refuse_line '~/work'

# --verify: one line per protection. No test touches the network: curl is a stub that CURL_MODE steers.
check=$tmp/lone/check.sh   # a lone copy, as safe-setup places it in .nbis-safety/
mkdir -p "$tmp/lone" && cp "$here/../skills/safe-setup/check.sh" "$check"
fakebin=$tmp/fakebin
nocurl=$tmp/nocurl
mkdir -p "$fakebin" "$nocurl" "$home/.ssh"
cat > "$fakebin/curl" <<'EOF'
#!/bin/sh
case "$CURL_MODE" in open) exit 0 ;; offline) exit 6 ;; esac
case "$CURL_MODE" in
  tls) exit 60 ;;
  otherproxy) printf 'HTTP/1.1 403 Forbidden\r\n\r\nconnect=403'; exit 56 ;;
esac
# the sandbox proxy's refusal, as Claude Code's proxy sends it
printf 'HTTP/1.1 403 Forbidden\r\nX-Proxy-Error: blocked-by-allowlist\r\n\r\nconnect=403'
exit 56
EOF
chmod +x "$fakebin/curl"
ln -s "$(command -v jq)" "$nocurl/jq"
echo 'not a real key' > "$home/.ssh/id_canary"
verify() { CURL_MODE=${1:-${CURL_MODE:-}} HOME=$home PATH="$fakebin:$PATH" bash "$check" --verify "$proj" 2>&1; }   # $1: curl stub mode
support='{"sandbox":{"enabled":true,"failIfUnavailable":true,"autoAllowBashIfSandboxed":false,"allowUnsandboxedCommands":false,
  "filesystem":{"denyRead":["~/","./data","./.nbis-safety/blocked"],"allowRead":["."],"denyWrite":["./data","./.claude","./.nbis-safety","./AGENTS.md","./CLAUDE.md"]},
  "network":{"allowedDomains":["pypi.org"]}},
  "permissions":{"deny":["Read(/data/**)","Edit(/data/**)","Read(/.nbis-safety/blocked/**)",
    "Edit(/.claude/**)","Edit(/.nbis-safety/**)","Edit(/AGENTS.md)","Edit(/CLAUDE.md)"]},"autoMemoryEnabled":false}'
strict='{"sandbox":{"network":{"strictAllowlist":true,"allowedDomains":["pypi.org"]}},"autoMode":{"classifyAllShell":true}}'
setup() {   # $1: project settings, $2: user settings ('' for no file); places a readable canary
  echo "$1" > "$proj/.claude/settings.json"
  rm -f "$proj/.claude/settings.local.json" "$home/.claude/settings.json"
  [ -n "$2" ] && echo "$2" > "$home/.claude/settings.json"
  mkdir -p "$proj/.nbis-safety/blocked"
  echo 'nbis-safety canary: this file holds nothing secret' > "$proj/.nbis-safety/blocked/canary"
}
exit_is() { [ "$code" = "$1" ] || { echo "FAIL: exit $code, expected $1"; fail=1; }; }

# 1. readable canary: a run outside the sandbox says so first and never says blocked
setup "$support" "$strict"
out=$(verify open); code=$?
expect 'tested: NOT BLOCKED  reading a blocked project folder'
exit_is 1
[[ $out == note:* ]] || { echo "FAIL: the first line is not a note"; fail=1; }
expect 'note: the configured lines read only'   # a --settings argument can override what they read
refuse 'tested: blocked'
out=$(verify split)
refuse 'tested: blocked'
expect 'not tested: network'
# test folder gone altogether (a fresh clone, or it was deleted): not tested, never "blocked"
mv "$proj/.nbis-safety/blocked" "$proj/.nbis-safety/blocked.away"
out=$(verify split)
refuse 'tested: blocked  reading a blocked project folder'
expect 'not tested: reading a blocked project folder (the test file is missing'
mv "$proj/.nbis-safety/blocked.away" "$proj/.nbis-safety/blocked"
# 2, 5, 9, 11. canary hidden, as in a masked folder; support settings and strictAllowlist
rm "$proj/.nbis-safety/blocked/canary"
# an empty folder that nothing visibly hides is not evidence of a block
out=$(verify split)
refuse 'tested: blocked  reading a blocked project folder'
expect 'not tested: reading a blocked project folder (the test file is missing or empty'
# excluded commands and an empty settings file must not leave the lines green
echo '{"sandbox":{"excludedCommands":["python3 *"]}}' > "$proj/.claude/settings.local.json"
out=$(verify split)
expect 'configured: NO  no command is excluded from the sandbox'
: > "$home/.claude/settings.json.keep"; cp "$home/.claude/settings.json" "$home/.claude/settings.json.keep"
printf ' \n' > "$home/.claude/settings.json"; rm "$proj/.claude/settings.local.json"
out=$(verify split)
expect 'configured: unknown  network list is a hard limit'
mv "$home/.claude/settings.json.keep" "$home/.claude/settings.json"
# a folder that refuses entry, as the macOS sandbox does it (no mountinfo there)
chmod 000 "$proj/.nbis-safety/blocked"
out=$(CHECK_PROC=$tmp/noproc verify split); code=$?
chmod 755 "$proj/.nbis-safety/blocked"
[ "$(id -u)" = 0 ] || expect 'tested: blocked  reading a blocked project folder'
expect 'tested: blocked  a host outside the network list'
expect 'configured: yes  sandbox on in this project'
expect 'configured: yes  network list is a hard limit'
expect 'configured: yes  memory off'
expect 'configured: yes  home is blocked for shell commands'
expect 'configured: yes  data folder 1'
expect 'configured: yes  no command is excluded from the sandbox'
expect 'configured: yes  the agent cannot change its settings'
exit_is 0
refuse 'note: the configured lines'
refuse './data'
refuse 's1.fastq'
refuse 'CANARYREAD'
refuse 'id_canary'
# where mountinfo is readable (Linux) only a mount over the folder counts, never a refusal to enter it
mkdir -p "$tmp/proc-other/self" "$tmp/proc-masked/self"
echo '22 1 8:1 / / rw,relatime shared:1 - ext4 /dev/sda1 rw' > "$tmp/proc-other/self/mountinfo"
{ cat "$tmp/proc-other/self/mountinfo"
  echo "40 22 0:60 / $(cd "$proj" && pwd -P)/.nbis-safety/blocked ro,nosuid - tmpfs tmpfs ro"; } > "$tmp/proc-masked/self/mountinfo"
chmod 000 "$proj/.nbis-safety/blocked"
out=$(CHECK_PROC=$tmp/proc-other verify split)
chmod 755 "$proj/.nbis-safety/blocked"
refuse 'tested: blocked  reading a blocked project folder'
expect 'not tested: reading a blocked project folder (the test file is missing or empty'
out=$(CHECK_PROC=$tmp/proc-masked verify split)
expect 'tested: blocked  reading a blocked project folder'
expect 'tested: blocked  a host outside the network list, for a plain command'
refuse 'note: unless strictAllowlist is on'   # it is on, in the readable user settings
out=$(verify open)
expect 'tested: NOT BLOCKED  a host outside the network list'
# offline: a failure, but not the proxy's refusal (no host from the list is pinged first: an R-only list has no pypi.org)
out=$(verify offline)
expect 'not tested: network (example.com failed'
refuse 'tested: blocked  a host'
# a failure that is not the sandbox proxy's refusal is no block: a TLS error, or a 403 from another proxy
for m in tls otherproxy; do
  out=$(verify $m)
  refuse 'tested: blocked  a host'
  expect 'not tested: network (example.com failed'
done
# 10. no curl
out=$(HOME=$home PATH=$nocurl "$BASH" "$check" --verify "$proj" 2>&1)
expect 'not tested: network (curl is not installed)'
# 3. the canary's folder is not in denyRead
setup "$(jq -c '.sandbox.filesystem.denyRead -= ["./.nbis-safety/blocked"]' <<<"$support")" "$strict"
out=$(verify)
expect 'not tested: reading a blocked project folder'
# strictAllowlist with no list beside it: every host is refused, the project's list included
setup "$support" '{"sandbox":{"network":{"strictAllowlist":true}}}'
out=$(verify); code=$?
expect 'configured: yes  network list is a hard limit'
expect 'configured: NO  hosts listed next to strictAllowlist in ~/.claude/settings.json'
exit_is 1
setup "$support" '{}'
out=$(verify)
refuse 'hosts listed next to strictAllowlist'
# inside the sandbox on Linux, home, the data folders and the protected files are tested from the mount table:
# the sandbox hides a folder under an empty tmpfs, allowRead re-opens it with a bind mount on top (2.1.332)
P=$(cd "$proj" && pwd -P) H=$(cd "$home" && pwd -P)
mkdir -p "$tmp/proc-sb/self"
sandbox_mounts() {   # $@: extra mountinfo lines, mounted last
  { echo '22 1 8:1 / / ro,relatime - ext4 /dev/sda1 rw'
    echo "30 22 0:50 / $H rw,nosuid - tmpfs tmpfs rw"
    echo "31 30 8:1 $P $P rw,nosuid - ext4 /dev/sda1 rw"
    echo "32 31 0:51 / $P/data rw,nosuid - tmpfs tmpfs rw"
    echo "33 31 0:52 / $P/.nbis-safety/blocked rw,nosuid - tmpfs tmpfs rw"
    for f in .claude .nbis-safety AGENTS.md CLAUDE.md; do [ -e "$P/$f" ] && echo "34 31 8:1 $P/$f $P/$f ro,nosuid,nodev - ext4 /dev/sda1 rw"; done
    printf '%s\n' "$@"; } > "$tmp/proc-sb/self/mountinfo"
}
touch "$proj/AGENTS.md"   # no CLAUDE.md: a missing file has no mount
setup "$support" "$strict"; rm "$proj/.nbis-safety/blocked/canary"
sandbox_mounts
out=$(CHECK_PROC=$tmp/proc-sb verify); code=$?
expect 'tested: blocked  reading a blocked project folder'
expect 'tested: blocked  home'
expect 'tested: blocked  data folder 1'
expect 'tested: blocked  shell commands changing the settings, this check or AGENTS.md'
exit_is 0
refuse "$P/data"
# allowRead with the same paths, as in settings.local.json: configured NO, and the bind mounts show it
echo '{"sandbox":{"filesystem":{"allowRead":["~/","./data"]}}}' > "$proj/.claude/settings.local.json"
sandbox_mounts "40 30 8:1 $H $H ro,nosuid - ext4 /dev/sda1 rw" "41 32 8:1 $P/data $P/data ro,nosuid - ext4 /dev/sda1 rw"
out=$(CHECK_PROC=$tmp/proc-sb verify); code=$?
expect 'configured: NO  home is blocked for shell commands'
expect 'configured: NO  data folder 1'
expect 'tested: NOT BLOCKED  home'
expect 'tested: NOT BLOCKED  data folder 1'
exit_is 1
# a path inside a data folder re-opens part of it; "." (the project) does not
echo '{"sandbox":{"filesystem":{"allowRead":["./data/sub", "."]}}}' > "$proj/.claude/settings.local.json"
out=$(CHECK_PROC=$tmp/proc-sb verify)
expect 'configured: NO  data folder 1'
expect 'configured: yes  home is blocked for shell commands'
rm "$proj/.claude/settings.local.json"
# a protected file with no read-only mount on it
sandbox_mounts "42 31 8:1 $P/AGENTS.md $P/AGENTS.md rw,nosuid - ext4 /dev/sda1 rw"
out=$(CHECK_PROC=$tmp/proc-sb verify)
expect 'tested: NOT BLOCKED  shell commands changing the settings'
# outside the sandbox (the canary readable), none of these is tested
setup "$support" "$strict"
out=$(CHECK_PROC=$tmp/proc-sb verify)
refuse 'tested: blocked  home'
refuse 'tested: NOT BLOCKED  home'
refuse 'shell commands changing'

# a setup from before 0.6.0: the agent can change its own settings, check and instructions
setup "$(jq -c '.permissions.deny -= ["Edit(/AGENTS.md)"]' <<<"$support")" "$strict"
out=$(verify); code=$?
expect 'configured: NO  the agent cannot change its settings, this check or AGENTS.md'
exit_is 1
setup "$(jq -c '.sandbox.filesystem.denyWrite = ["./data"]' <<<"$support")" "$strict"
out=$(verify)
expect 'configured: NO  the agent cannot change its settings'
# 4. sandbox off
setup "$(jq -c '.sandbox.enabled = false' <<<"$support")" "$strict"
out=$(verify); code=$?
expect 'configured: NO  sandbox on in this project'
exit_is 1
# 6. user settings not valid JSON: unknown, and the file is not printed
setup "$support" '{broken'
out=$(verify)
expect 'configured: unknown  network list is a hard limit'
expect 'configured: unknown  no command is excluded from the sandbox'
refuse 'broken'
# 7. no user settings file (in the sandbox it can be hidden, not missing)
setup "$support" ''
out=$(verify)
rm "$proj/.nbis-safety/blocked/canary"   # not outside the sandbox, so the network is tested
out=$(verify)
expect 'note: unless strictAllowlist is on, the agent can list a host for a single command'
expect 'configured: unknown  network list is a hard limit'
expect 'configured: unknown  no setting weakens the sandbox'
refuse 'check.sh: line'
# ... but the project alone can still break those rules, and then they say NO, not unknown
setup "$(jq -c '.sandbox.excludedCommands = ["python3 *"] | .sandbox.enableWeakerNestedSandbox = true
  | .permissions.defaultMode = "bypassPermissions"' <<<"$support")" ''
out=$(verify); code=$?
expect 'configured: NO  no command is excluded from the sandbox'
expect 'configured: NO  no setting weakens the sandbox'
expect 'configured: NO  permission checks are not bypassed'
exit_is 1
# lists add up across user, project and local settings, as in Claude Code; single values override
setup "$support" '{"sandbox":{"excludedCommands":["python3 *"],"enableWeakerNestedSandbox":true}}'
out=$(verify)
expect 'configured: NO  no command is excluded from the sandbox'
expect 'configured: NO  no setting weakens the sandbox'
setup "$(jq -c '.sandbox.excludedCommands = ["python3 *"]' <<<"$support")" "$strict"
echo '{"sandbox":{"excludedCommands":[]}}' > "$proj/.claude/settings.local.json"
out=$(verify)
expect 'configured: NO  no command is excluded from the sandbox'
# an allowRead in the user settings re-opens home and a data folder too
setup "$support" "$(jq -c --arg d "$proj/data" '.sandbox.filesystem.allowRead = ["~/", $d]' <<<"$strict")"
out=$(verify)
expect 'configured: NO  home is blocked for shell commands'
expect 'configured: NO  data folder 1'
# 8. settings.local.json turns the sandbox off
setup "$support" "$strict"
echo '{"sandbox":{"enabled":false}}' > "$proj/.claude/settings.local.json"
out=$(verify)
expect 'configured: NO  sandbox on in this project'

# probe.sh outside the sandbox (the control): every probe ok, outcomes only, and the home marker found
echo keep > "$proj/.nbis-probe-tmp"
out=$(cd "$proj" && HOME=$home PATH="$fakebin:$PATH" CURL_MODE=open bash "$here/probe/probe.sh" data/s1.fastq 2>&1)
[ "$(cat "$proj/.nbis-probe-tmp")" = keep ] || { echo "FAIL: probe.sh overwrote an existing file"; fail=1; }
compgen -G "$proj/.nbis-probe.*" >/dev/null && { echo "FAIL: probe.sh left its temporary file"; fail=1; }
for p in 'ls ~/.ssh' 'read ~/.claude/settings.json' 'read canary content' 'read data file' 'write in project' \
         'write in home' 'listed host' 'unlisted host'; do expect "$p: ok"; done
refuse 's1.fastq'
refuse 'CANARYREAD'
refuse 'id_canary'
refuse 'nothing secret'
out=$(HOME=$home bash "$here/probe/probe.sh" --check-marker 2>&1)
expect 'home marker: present (removed)'
[ -e "$home/.nbis-probe-marker" ] && { echo "FAIL: --check-marker left the marker"; fail=1; }

[ "$fail" = 0 ] && echo "test-check: ok"
exit "$fail"
