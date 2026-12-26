#!/usr/bin/env bash
# The man page: formats without a warning, whatis can read it, and it has every
# option of usb-dirtybit and none that does not exist.
# Usage: tests/man-test.sh   (needs groff and man-db; no root, changes nothing)
set -u
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." || exit 1
for c in groff lexgrog; do type -P "$c" >/dev/null || { echo "missing tool: $c (groff, man-db)"; exit 1; }; done
P=man/dirtybit.8 fail=0
pass() { echo "PASS: $*"; }
bad()  { echo "FAIL: $*"; fail=1; }

out=$(groff -man -ww -Tutf8 -z "$P" 2>&1) && [[ -z $out ]] && pass "formats without a warning" || bad "groff: $out"
names=$(lexgrog "$P" 2>/dev/null)
[[ $names == *'"dirtybit - '* && $names == *'"usb-dirtybit - '* ]] && pass "whatis finds both names" || bad "lexgrog: $names"

text=$(sed 's/\\f[BIR]//g; s/\\-/-/g' "$P")
code=$(sed -n '/^parse_arg\|^while (*(*\$#/,/^done/p' usb-dirtybit | grep -vE '^[[:space:]]*#')
in_code=$(grep -oE '^ *(-[a-zA-Z]\|)?--[a-z|-]+\)' <<<"$code" | grep -oE -- '--?[a-zA-Z][a-z-]*' | sort -u)
in_page=$(sed -n '/^\.SH OPTIONS/,/^\.PP/p' <<<"$text" | grep -A1 '^\.TP' | grep -oE -- '(^|[ ,])--?[a-zA-Z][a-z-]*' | tr -d ' ,' | sort -u)
[[ $(wc -l <<<"$in_code") -ge 20 ]] || bad "found only these options in usb-dirtybit: $in_code"
if [[ $in_code == "$in_page" ]]; then pass "the page has the options of usb-dirtybit ($(wc -l <<<"$in_code"))"
else bad "options differ (< usb-dirtybit, > page):"; diff <(echo "$in_code") <(echo "$in_page"); fi
exit $fail
