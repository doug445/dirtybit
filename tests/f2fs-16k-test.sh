#!/usr/bin/env bash
# 16K-block F2FS: which checker dirtybit uses, and when it offers asahi-f2fs-tools.
# No root, no network, nothing installed: a copy of the program runs against
# stand-ins for fsck.f2fs, dnf, curl and the asahi-f2fs-tools installer.
# Needs python3 for a terminal to answer the questions on. Usage: tests/f2fs-16k-test.sh
set -u
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
W=$(mktemp -d); trap 'rm -rf -- "$W"' EXIT
fail=0
pass() { echo "PASS: $*"; }
bad()  { echo "FAIL: $*"; fail=1; }

# the superblock is all that blkid and dirtybit read: magic, and log2 of the block size
sb() { # file log2(blocksize)
    truncate -s 4M "$1"
    printf '\x10\x20\xf5\xf2' | dd of="$1" bs=1 seek=1024 conv=notrunc status=none
    printf "\\x$(printf %02x "$2")" | dd of="$1" bs=1 seek=1040 conv=notrunc status=none
}
sb "$W/16k.img" 14; sb "$W/4k.img" 12
[[ $(blkid -p -o value -s TYPE "$W/16k.img") == f2fs ]] || { echo "FAIL: blkid does not take the test image for F2FS"; exit 1; }

tools() { # dir version — an f2fs-tools of that version
    mkdir -p "$1"
    printf '#!/bin/sh\n[ "$1" = -V ] && { echo "fsck.f2fs %s (2026-01-01)"; exit 0; }\necho "Info: checkpoint state = 185 :  unmount"\necho "CHECKED-BY-%s"\n' "$2" "$2" >"$1/fsck.f2fs"
    chmod +x "$1/fsck.f2fs"; ln -sf fsck.f2fs "$1/dump.f2fs"
}
mkdir -p "$W/bin" "$W/usr" "$W/pkg/asahi-f2fs-tools-main"
# every program of this system but its real f2fs-tools, whatever version that is
find /usr/bin/ -maxdepth 1 ! -type d ! -name '*f2fs*' ! -name dnf ! -name curl -exec ln -s -t "$W/usr" {} +
cat >"$W/answer.py" <<'PY'
import os, pty, sys                 # answer.py ANSWERS PROGRAM ARGS…: a letter for each question
answers = list(sys.argv[1]); seen = b""; asked = 0
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[2], sys.argv[2:])
while True:
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    seen += data
    while seen.count(b"[y/N] ") > asked:
        asked += 1
        os.write(fd, (answers.pop(0) if answers else "n").encode() + b"\n")
sys.stdout.buffer.write(seen.replace(b"\r", b"")); sys.stdout.flush()
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
# shellcheck disable=SC2016 # for the stand-in to expand
printf '#!/bin/sh\necho "$REPO_F2FS"\n' >"$W/bin/dnf"
printf '#!/bin/sh\ncat "%s"\n' "$W/pkg.tar.gz" >"$W/bin/curl"
{ declare -f tools; echo "id -u >'$W/installed'; tools '$W/opt' 1.17.0"; } | sed '1i #!/usr/bin/env bash' >"$W/pkg/asahi-f2fs-tools-main/install.sh"
chmod +x "$W"/bin/* "$W/pkg/asahi-f2fs-tools-main/install.sh"
tar czf "$W/pkg.tar.gz" -C "$W/pkg" asahi-f2fs-tools-main
sed -e "s|^export PATH=.*|export PATH=$W/sys:$W/bin:$W/usr|" -e "s|^ASAHI_F2FS=.*|ASAHI_F2FS=$W/opt|" \
    -e 's|/run/ostree-booted|/nonexistent|' "$HERE/../usb-dirtybit" >"$W/dirtybit"
chmod +x "$W/dirtybit"

run() { # system-version|- asahi-version|- repo-version answers args… → output in $out, status in $rc
    local s=$1 a=$2 r=$3 ans=$4; shift 4
    rm -rf -- "$W/sys" "$W/opt" "$W/installed"
    [[ $s == - ]] || tools "$W/sys" "$s"
    [[ $a == - ]] || tools "$W/opt" "$a"
    out=$(REPO_F2FS=$r timeout 60 python3 "$W/answer.py" "$ans" "$W/dirtybit" --no-color "$@" 2>&1); rc=$?
}
expect() { # what status pattern [pattern that must not appear]
    if [[ $rc == "$2" ]] && grep -q -- "$3" <<<"$out" && { [[ -z ${4:-} ]] || ! grep -q -- "$4" <<<"$out"; }; then pass "$1"
    else bad "$1 (exit $rc)"; sed 's/^/    /' <<<"$out"; fi
}
OFFER='install asahi-f2fs-tools now' I16=$W/16k.img

for v in 1.17.0 1.17.1 1.18.0 1.20 2.0.0 10.3; do
    run "$v" - 1.16.0 y "$I16"
    expect "the system's f2fs-tools $v is used, and nothing is offered" 0 "CHECKED-BY-$v" asahi-f2fs
done
run 1.18.0 1.17.0 1.18.0 y "$I16"; expect "the system's 1.18.0 goes before asahi-f2fs-tools" 0 CHECKED-BY-1.18.0 "$W/opt"
for v in 1.17.0 1.19.2; do
    run 1.16.0 "$v" 1.16.0 y "$I16"; expect "system 1.16.0: the $v of asahi-f2fs-tools is used, no offer" 0 "CHECKED-BY-$v" "$OFFER"
done
run - 1.17.0 1.16.0 y "$I16";      expect "no system f2fs-tools: that of asahi-f2fs-tools is used" 0 CHECKED-BY-1.17.0 "$OFFER"
run 1.16.0 1.16.0 1.16.0 ny "$I16"; expect "an old one in both places is not used" 4 "$OFFER" CHECKED
for v in 1.16.0 1.9.0; do
    run "$v" - 1.16.0 yy "$I16"; expect "system $v: offered, accepted, installed and used" 0 CHECKED-BY-1.17.0
    [[ -s $W/installed ]] && pass "  the installer ran" || bad "  the installer did not run"
done
compgen -G '/tmp/asahi-f2fs-tools.*' >/dev/null && bad "the download was left in /tmp" || pass "the download was removed"
run 1.16.0 - 1.16.0 ny "$I16";   expect "declined: skipped, exit 4" 4 "$OFFER" CHECKED
[[ -e $W/installed ]] && bad "  installed although declined" || pass "  nothing was installed"
run 1.16.0 - 1.18.0 y "$I16";      expect "the packages have a new one: points there, no offer" 4 'dnf upgrade f2fs-tools' "$OFFER"
for o in -y -n -l; do
    run 1.16.0 - 1.16.0 '' "$o" "$I16"; [[ $o == -l ]] && want=0 || want=4
    expect "$o never offers, but says where to get it" "$want" github.com/doug445/asahi-f2fs-tools "$OFFER"
    [[ -e $W/installed ]] && bad "  $o installed something"
done
run 1.16.0 - 1.16.0 y "$W/4k.img"; expect "4K F2FS: 1.16.0 does it, no offer" 0 CHECKED-BY-1.16.0 "$OFFER"
exit $fail
