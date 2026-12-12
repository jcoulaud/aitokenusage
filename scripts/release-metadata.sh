#!/usr/bin/env bash

plist_value() { sed -n "/<key>$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}"; }

valid_version() {
  local n='(0|[1-9][0-9]*)'
  [[ $1 =~ ^$n\.$n\.$n$ ]]
}

check_version() {
  if ! valid_version "$1" || ! valid_version "$2" || [ "$1" = "$2" ] ||
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" != "$1" ]; then
    echo "$1 must be a version above $2." >&2
    return 1
  fi
}

release_notes() {
  if [ "$1" != Unreleased ]; then valid_version "$1" || return 1; fi
  awk -v heading="## $1" '
    /^## / {
      selected = ($0 == heading)
      if (heading != "## Unreleased" && index($0, heading " - ") == 1 && NF == 4)
        selected = ($NF == "Pending" || $NF ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/)
      if (selected) count++
      next
    }
    selected { print; if (/^- [^[:space:]]/) bullet = 1 }
    END { if (count != 1 || !bullet) exit 1 }
  ' "$2" || { echo "Expected one section with changes under ## $1 in $2." >&2; return 1; }
}

prepare_changelog() {
  valid_version "$1" || return 1
  release_notes Unreleased "$2" >/dev/null || return 1
  if grep -Fq "## $1 - " "$2"; then
    echo "The changelog already has a section for $1." >&2
    return 1
  fi
  awk -v heading="## $1 - Pending" '{print} $0 == "## Unreleased" {print ""; print heading}' "$2"
}

check_build() {
  local published
  published="$(sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' "$2" | sort -n | tail -1)"
  if ! [[ $1 =~ ^[0-9]+$ ]] || [ -z "$published" ] || [ "$1" -le "$published" ]; then
    echo "CFBundleVersion $1 must exceed the highest build in $2 ($published)." >&2
    return 1
  fi
}
