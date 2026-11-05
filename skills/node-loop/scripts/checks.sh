#!/usr/bin/env bash
# checks.sh: sourced helper (never executed) that collects the required check commands of a run, so `finish`
# (which runs them) and `complete done` (which recomputes from the log `finish` wrote) read the same list.
#
# Usage: . "$SCRIPT_DIR/checks.sh"; collect_checks <run-dir> <scripts-dir>
# Required commands, one per `- ` item (read with sections.sh `items`; the command rule is `item_command` below), in
# this order, a duplicate kept once:
#   1. <run-dir>/brief.md `## Checks`;
#   2. every <run-dir>/nodes/<id>.md `## Acceptance` item (items without a command, such as diff-judged ones, are skipped);
#   3. for each plan node where `specialists route` prints SPECIALIST=<file>, that file's `## Verify` items.
# Sets CMDS[i] (command), SRCS[i] (source label) and NCMDS. Returns 0 when found, 3 when brief.md is missing or holds
# no command under `## Checks` (CHECKS_ERR holds the message), 2 when a specialist cannot be routed (`specialists`
# has already printed why). Needs NODE_RE set by the caller; sources sections.sh itself.
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/sections.sh"

# item_command <whole>: read items on stdin, print the command of each (trimmed, non-empty). A leading `[ ] ` or `[x] `
# is dropped first. <whole> is 1 for a brief `## Checks` or specialist `## Verify` item, which is always a command:
# when it starts and ends with a backtick the command is the text between its first and last character, inner
# backticks kept (a double-backtick span drops two delimiter backticks on each side); else the separator rule below;
# else the whole item text. <whole> is 0 for a plan node `## Acceptance` item, which is judged from the diff (no
# command) unless it ends in a ` - ` + backtick separator.
# In both modes an item that ends with a backtick and holds such a separator (and is not taken whole) has as its
# command the text after the last separator, up to the final backtick (inner backticks kept).
item_command() {
  awk -v whole="$1" '
    {
      s = $0
      sub(/^\[[ x]\][[:space:]]+/, "", s)
      cmd = ""
      n = length(s)
      if (whole == 1 && n >= 2 && substr(s, 1, 1) == "`" && substr(s, n, 1) == "`") {
        if (n >= 5 && substr(s, 1, 2) == "``" && substr(s, n - 1, 2) == "``") cmd = substr(s, 3, n - 4)
        else cmd = substr(s, 2, n - 2)
      } else if (n >= 1 && substr(s, n, 1) == "`") {
        sep = " - `"
        pos = 0
        rest = s
        off = 0
        while ((k = index(rest, sep)) > 0) {
          pos = off + k
          off += k
          rest = substr(s, off + 1)
        }
        if (pos > 0 && pos + 3 < n) cmd = substr(s, pos + 4, n - pos - 4)
      }
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", cmd)
      if (cmd == "" && whole == 1) {
        cmd = s
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", cmd)
      }
      if (cmd != "") print cmd
    }
  '
}

# add_commands <source> <file> <heading> <whole>: append the commands of a section, skipping one already collected.
add_commands() {
  local src=$1 cmd i dup
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    dup=0
    i=0
    while [ "$i" -lt "$NCMDS" ]; do
      if [ "${CMDS[$i]}" = "$cmd" ]; then
        dup=1
        break
      fi
      i=$((i + 1))
    done
    [ "$dup" -eq 0 ] || continue
    CMDS[$NCMDS]=$cmd
    SRCS[$NCMDS]=$src
    NCMDS=$((NCMDS + 1))
  done <<EOF
$(items "$2" "$3" | item_command "$4")
EOF
}

# collect_checks <run-dir> <scripts-dir>: fill CMDS, SRCS and NCMDS (see the header).
collect_checks() {
  local run_dir=$1 scripts_dir=$2 f id node_ids="" route spec rc
  CMDS=()
  SRCS=()
  NCMDS=0
  CHECKS_ERR=""
  if [ ! -f "$run_dir/brief.md" ]; then
    CHECKS_ERR="missing $run_dir/brief.md"
    return 3
  fi
  add_commands brief "$run_dir/brief.md" Checks 1
  if [ "$NCMDS" -eq 0 ]; then
    CHECKS_ERR="brief.md has no command under ## Checks"
    return 3
  fi
  for f in "$run_dir"/nodes/*.md; do
    [ -e "$f" ] || continue
    id=$(basename "$f" .md)
    [[ "$id" =~ $NODE_RE ]] || continue
    node_ids="${node_ids:+$node_ids$'\n'}$id"
  done
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    add_commands "$id acceptance" "$run_dir/nodes/$id.md" Acceptance 0
  done <<EOF
$node_ids
EOF
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    rc=0
    route=$("$scripts_dir/specialists" route "$run_dir" "$id") || rc=$?
    [ "$rc" -eq 0 ] || return 2
    spec=$(printf '%s\n' "$route" | sed -n 's/^SPECIALIST=//p' | sed -n '1p')
    [ -n "$spec" ] || continue
    add_commands "$id verify" "$spec" Verify 1
  done <<EOF
$node_ids
EOF
  return 0
}
