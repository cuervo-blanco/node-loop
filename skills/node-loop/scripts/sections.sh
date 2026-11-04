# sections.sh: the one markdown section parser of node-loop (docs/CONTRACT.md "Scripts"); sourced, never executed.
#
# Usage: . "$SCRIPT_DIR/sections.sh", then
#   section <file> <heading>      the lines after `## <heading>` up to the next `## ` (heading line excluded)
#   first_line <file> <heading>   first non-blank line of a section outside HTML comments, trimmed, backticks stripped
#   items <file> <heading>        full text of each `- ` item of a section outside HTML comments, `- ` stripped, trimmed
#   uncomment                     stdin to stdout with HTML comments removed (one-line or spanning lines), one output line per input line
# Sections are parsed with awk as in fence-check: a section is the lines after `## <Heading>` up to the next `## `.

# section <file> <heading>: the lines of one `## <heading>` section (heading line excluded).
# A `## ` line that starts inside an HTML comment is content, not a heading; lines are printed unchanged.
section() {
  awk -v want="$2" '
    { heading = 0 }
    !incomment && /^## / {
      h = $0
      sub(/^##[[:space:]]+/, "", h)
      sub(/[[:space:]]+$/, "", h)
      inside = (h == want)
      heading = 1
    }
    inside && !heading { print }
    {
      line = $0
      while (line != "") {
        if (incomment) {
          i = index(line, "-->")
          if (!i) break
          line = substr(line, i + 3)
          incomment = 0
        } else {
          i = index(line, "<!--")
          if (!i) break
          line = substr(line, i + 4)
          incomment = 1
        }
      }
    }
  ' "$1"
}

# uncomment: remove HTML comments from stdin; a line wholly inside a comment becomes empty.
# skills/node-spec/template.md opens `## Specialist` with a comment, and it must not be read as the specialist name.
uncomment() {
  awk '
    {
      line = $0
      out = ""
      while (line != "") {
        if (incomment) {
          i = index(line, "-->")
          if (!i) break
          line = substr(line, i + 3)
          incomment = 0
        } else {
          i = index(line, "<!--")
          if (!i) { out = out line; break }
          out = out substr(line, 1, i - 1)
          line = substr(line, i + 4)
          incomment = 1
        }
      }
      print out
    }
  '
}

# first_line <file> <heading>: first non-blank line of a section outside HTML comments, trimmed, backticks stripped.
first_line() {
  section "$1" "$2" | uncomment | awk '
    $0 ~ /[^[:space:]]/ {
      out = $0
      gsub(/`/, "", out)
      sub(/^[[:space:]]+/, "", out)
      sub(/[[:space:]]+$/, "", out)
      print out
      exit
    }
  '
}

# items <file> <heading>: the text of each `- ` item of a section outside HTML comments, one per line, `- ` stripped, trimmed.
items() {
  section "$1" "$2" | uncomment | awk '
    /^[[:space:]]*- / {
      sub(/^[[:space:]]*- [[:space:]]*/, "")
      sub(/[[:space:]]+$/, "")
      print
    }
  '
}
