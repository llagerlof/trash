#!/bin/bash
set -euo pipefail

trash_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/trash"

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

assert_file() {
    [ -f "$1" ] || fail "Expected file: $1"
}

assert_dir() {
    [ -d "$1" ] || fail "Expected directory: $1"
}

assert_symlink() {
    [ -L "$1" ] || fail "Expected symlink: $1"
}

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

# Version output
version_output="$($trash_script --version)"
[ "$version_output" = "Trash 2.0.0" ] || fail "Expected version output to be 'Trash 2.0.0'"

# Bash completion output should be compatible with bash-completion fallback loaders
completion_output="$($trash_script --print-completion bash)"
case "$completion_output" in
    *"complete -o filenames -F _trash_complete trash"*) ;;
    *) fail "Expected bash completion output to define trash completion" ;;
esac

completion_spec="$(bash -lc 'eval -- "$("$1" --print-completion bash)"; complete -p trash' bash "$trash_script")"
[ "$completion_spec" = "complete -o filenames -F _trash_complete trash" ] || fail "Expected completion spec to be registered for trash"

# File conflict with extension handling
src_dir="$workdir/src"
dest_dir="$workdir/dest"
mkdir -p "$src_dir" "$dest_dir"

echo "hello" > "$dest_dir/report.tar.gz"
echo "data" > "$src_dir/report.tar.gz"
"$trash_script" "$src_dir/report.tar.gz" -d "$dest_dir" >/dev/null
assert_file "$dest_dir/report.tar-2.gz"

# File conflict should continue escalating suffixes
echo "hello again" > "$dest_dir/report.tar-2.gz"
echo "data again" > "$src_dir/report.tar.gz"
"$trash_script" "$src_dir/report.tar.gz" -d "$dest_dir" >/dev/null
assert_file "$dest_dir/report.tar-3.gz"

# Dotfile conflict should preserve the leading dot
echo "original" > "$dest_dir/.bashrc"
echo "replacement" > "$src_dir/.bashrc"
"$trash_script" "$src_dir/.bashrc" -d "$dest_dir" >/dev/null
assert_file "$dest_dir/.bashrc-2"

# Directory conflict
mkdir -p "$src_dir/project"
mkdir -p "$dest_dir/project"
"$trash_script" "$src_dir/project" -d "$dest_dir" >/dev/null
assert_dir "$dest_dir/project-2"

# Symlink handling
ln -s "$dest_dir/project-2" "$src_dir/link"
"$trash_script" "$src_dir/link" -d "$dest_dir" >/dev/null
assert_symlink "$dest_dir/link"

# Symlink collisions should use the same suffix behavior
ln -s "$dest_dir/project" "$dest_dir/.env"
ln -s "$dest_dir/project-2" "$src_dir/.env"
"$trash_script" "$src_dir/.env" -d "$dest_dir" >/dev/null
assert_symlink "$dest_dir/.env-2"

# Multi-source with destination
echo "x" > "$src_dir/a.txt"
echo "y" > "$src_dir/b.txt"
"$trash_script" "$src_dir/a.txt" "$src_dir/b.txt" -d "$dest_dir" >/dev/null
assert_file "$dest_dir/a.txt"
assert_file "$dest_dir/b.txt"

# Single directory with no destination should use default trash
single_dir="$src_dir/single-dir"
mkdir -p "$single_dir"
HOME="$workdir/home" "$trash_script" "$single_dir" >/dev/null
assert_dir "$workdir/home/.trash/single-dir"

# A trailing existing directory is a source, not a destination (use -d)
echo "z" > "$src_dir/c.txt"
mkdir -p "$src_dir/last-dir"
HOME="$workdir/home" "$trash_script" "$src_dir/c.txt" "$src_dir/last-dir" >/dev/null
assert_file "$workdir/home/.trash/c.txt"
assert_dir "$workdir/home/.trash/last-dir"
[ ! -e "$src_dir/last-dir" ] || fail "Expected trailing directory to be trashed"

# Missing source should fail
if "$trash_script" "$src_dir/does-not-exist" -d "$dest_dir" >/dev/null 2>&1; then
    fail "Expected missing source to fail"
fi

# Symlink target missing (broken symlink) should still move as link
ln -s "$src_dir/missing-target" "$src_dir/broken"
"$trash_script" "$src_dir/broken" -d "$dest_dir" >/dev/null
assert_symlink "$dest_dir/broken"

# Self-move guard
mkdir -p "$src_dir/tree/sub"
if "$trash_script" "$src_dir/tree" -d "$src_dir/tree/sub" >/dev/null 2>&1; then
    fail "Expected self-move guard to fail"
fi

# ---- Restore history ----
rhome="$workdir/rhome"
rtrash="$rhome/.trash"
rindex="$rtrash/.restore-index"
rsrc="$workdir/rsrc"
mkdir -p "$rhome" "$rsrc"

run_trash() {
    HOME="$rhome" "$trash_script" "$@"
}

record_count() {
    local n=0 f
    for f in "$rindex"/*; do
        [ -e "$f" ] && n=$((n + 1))
    done
    echo "$n"
}

# Custom destination is not recorded
echo "x" > "$rsrc/custom.txt"
run_trash "$rsrc/custom.txt" -d "$dest_dir" >/dev/null
[ ! -d "$rindex" ] || [ "$(record_count)" -eq 0 ] || fail "Expected custom destination not to be recorded"

# Default trash records absolute original paths (relative source resolved)
echo "one" > "$rsrc/one.txt"
(cd "$rsrc" && HOME="$rhome" "$trash_script" one.txt >/dev/null)
[ "$(record_count)" -eq 1 ] || fail "Expected one restore record"
grep -qF "$rsrc/one.txt"$'\t'"one.txt" "$rindex"/* || fail "Expected record with absolute original path"

# Restore single file to its original place (default answer)
echo "" | TRASH_FZF='grep -F one.txt' run_trash --restore >/dev/null
assert_file "$rsrc/one.txt"
[ ! -e "$rtrash/one.txt" ] || fail "Expected one.txt to leave the trash"
[ "$(record_count)" -eq 0 ] || fail "Expected record removed after restore"

# Multi-source run is one entry; restore recreates missing parent directory
mkdir -p "$rsrc/books" "$rsrc/dir1/sub"
echo "a" > "$rsrc/books/a.mobi"
echo "b" > "$rsrc/books/b.mobi"
echo "c" > "$rsrc/books/c.mobi"
run_trash "$rsrc/dir1" "$rsrc/books/"*.mobi >/dev/null
[ "$(record_count)" -eq 1 ] || fail "Expected a single record for a multi-source run"
rmdir "$rsrc/books"
listing="$(echo "" | TRASH_FZF='tee "'"$workdir"'/menu" | head -n1' run_trash --restore)"
grep -qF "dir1" "$workdir/menu" || fail "Expected menu to list the run"
assert_dir "$rsrc/dir1/sub"
assert_file "$rsrc/books/a.mobi"
assert_file "$rsrc/books/c.mobi"
[ "$(record_count)" -eq 0 ] || fail "Expected multi-source record removed"
case "$listing" in *"4 items restored"*) ;; *) fail "Expected 4 restored items" ;; esac

# Glob label groups files under the same parent
run_trash "$rsrc/books/"*.mobi >/dev/null
echo "" | TRASH_FZF='cat > "'"$workdir"'/menu"' run_trash --restore >/dev/null
grep -qF "$rsrc/books/{a.mobi, b.mobi, +1 more}" "$workdir/menu" || fail "Expected grouped label"
echo "" | TRASH_FZF='head -n1' run_trash --restore >/dev/null

# Restore to current directory
echo "cwd" > "$rsrc/cwd.txt"
run_trash "$rsrc/cwd.txt" >/dev/null
mkdir -p "$workdir/here"
(cd "$workdir/here" && echo "c" | TRASH_FZF='head -n1' HOME="$rhome" "$trash_script" --restore >/dev/null)
assert_file "$workdir/here/cwd.txt"
[ ! -e "$rsrc/cwd.txt" ] || fail "Expected cwd restore not to touch the original place"

# Conflict: default answer aborts
echo "old" > "$rsrc/conf.txt"
run_trash "$rsrc/conf.txt" >/dev/null
echo "new" > "$rsrc/conf.txt"
if printf '\n\n' | TRASH_FZF='head -n1' run_trash --restore >/dev/null; then
    fail "Expected aborted restore to fail"
fi
[ "$(cat "$rsrc/conf.txt")" = "new" ] || fail "Expected abort to keep the existing file"
assert_file "$rtrash/conf.txt"

# Conflict: overwrite moves the existing file to the trash with its own record
printf '\no\n' | TRASH_FZF='head -n1' run_trash --restore >/dev/null
[ "$(cat "$rsrc/conf.txt")" = "old" ] || fail "Expected overwrite to restore the trashed file"
[ "$(cat "$rtrash/conf-2.txt")" = "new" ] || fail "Expected replaced file to be in the trash"
[ "$(record_count)" -eq 1 ] || fail "Expected replaced file to have its own record"
rm -f "$rsrc/conf.txt"
echo "" | TRASH_FZF='head -n1' run_trash --restore >/dev/null
[ "$(cat "$rsrc/conf.txt")" = "new" ] || fail "Expected replaced file to be restorable"

# Stale record is pruned
echo "stale" > "$rsrc/stale.txt"
run_trash "$rsrc/stale.txt" >/dev/null
rm "$rtrash/stale.txt"
out="$(TRASH_FZF='cat' run_trash --restore </dev/null)"
case "$out" in *"Nothing to restore"*) ;; *) fail "Expected nothing to restore" ;; esac
[ "$(record_count)" -eq 0 ] || fail "Expected stale record to be pruned"

# Legacy items: option shown first, control dir hidden, restored to cwd
echo "legacy" > "$rtrash/legacy.txt"
echo "new" > "$rsrc/fresh.txt"
run_trash "$rsrc/fresh.txt" >/dev/null
mkdir -p "$workdir/legacy-here"
(cd "$workdir/legacy-here" && TRASH_FZF='tee -a "'"$workdir"'/legacy-menu" | head -n1' HOME="$rhome" "$trash_script" --restore </dev/null >/dev/null)
head -n1 "$workdir/legacy-menu" | grep -qF "[Legacy items without history (1)]" || fail "Expected legacy option first"
grep -qF ".restore-index" "$workdir/legacy-menu" && fail "Control directory must not be listed"
assert_file "$workdir/legacy-here/legacy.txt"
assert_file "$rtrash/fresh.txt"

# Cancelling the legacy picker returns to the main list
echo "legacy2" > "$rtrash/legacy2.txt"
cat > "$workdir/stub.sh" <<'STUB'
n=$(cat "$STUB_COUNT" 2>/dev/null || echo 0)
echo $((n + 1)) > "$STUB_COUNT"
case $n in
    0) head -n1 ;;
    *) cat >/dev/null ;;
esac
STUB
export STUB_COUNT="$workdir/stub-count"
TRASH_FZF="bash $workdir/stub.sh" run_trash --restore </dev/null >/dev/null
[ "$(cat "$STUB_COUNT")" -eq 3 ] || fail "Expected main list to be shown again after cancelling legacy picker"
assert_file "$rtrash/legacy2.txt"
rm "$rtrash/legacy2.txt"
unset STUB_COUNT

# No legacy option without legacy items
TRASH_FZF='cat > "'"$workdir"'/menu2"' run_trash --restore </dev/null >/dev/null
grep -qF "Legacy items" "$workdir/menu2" && fail "Did not expect a legacy option"

# Numbered menu (no fzf) restores the selected entry; needs a terminal
if script_bin=$(command -v script); then
    nofzf="$workdir/nofzf-bin"
    mkdir -p "$nofzf"
    for c in bash stat mv mkdir dirname basename date mktemp rm chmod chown cat tail cut; do
        ln -s "$(command -v "$c")" "$nofzf/$c"
    done
    echo "menu" > "$rsrc/menu.txt"
    run_trash "$rsrc/menu.txt" >/dev/null
    printf '1\n\n' | HOME="$rhome" PATH="$nofzf" "$script_bin" -qec "$trash_script --restore" /dev/null >/dev/null
    assert_file "$rsrc/menu.txt"
else
    echo "SKIP: numbered menu test (requires 'script')"
fi

# ---- Owner and mode preservation ----
mhome="$workdir/mhome"
mtrash="$mhome/.trash"
mindex="$mtrash/.restore-index"
m="$workdir/meta"
mkdir -p "$mhome" "$m"

run_mtrash() {
    HOME="$mhome" "$trash_script" "$@"
}

mode_of() {
    stat -c '%a' -- "$1"
}

# Item mode changed while in the trash is restored
echo "x" > "$m/mode.txt"
chmod 640 "$m/mode.txt"
run_mtrash "$m/mode.txt" >/dev/null
grep -qP "^\Q$m/mode.txt\E\tmode.txt\t\d+:\d+:640\t" "$mindex"/* || fail "Expected item metadata in the record"
chmod 600 "$mtrash/mode.txt"
echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null
[ "$(mode_of "$m/mode.txt")" = "640" ] || fail "Expected file mode 640 after restore"

# Special bits: sticky kept, setgid added in the trash is cleared
mkdir "$m/sticky" "$m/plain"
chmod 1750 "$m/sticky"
chmod 750 "$m/plain"
run_mtrash "$m/sticky" "$m/plain" -d "$mtrash" >/dev/null
chmod 750 "$mtrash/sticky"
chmod g+s "$mtrash/plain"
echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null
[ "$(mode_of "$m/sticky")" = "1750" ] || fail "Expected sticky directory mode 1750"
[ "$(mode_of "$m/plain")" = "750" ] || fail "Expected setgid bit to be cleared (750)"

# Recreated parents get their original modes
mkdir -p "$m/p1/p2"
echo "deep" > "$m/p1/p2/deep.txt"
chmod 711 "$m/p1/p2"
chmod 750 "$m/p1"
run_mtrash "$m/p1/p2/deep.txt" >/dev/null
chmod 755 "$m/p1" "$m/p1/p2"
rm -r "$m/p1"
echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null
assert_file "$m/p1/p2/deep.txt"
[ "$(mode_of "$m/p1")" = "750" ] || fail "Expected recreated parent mode 750"
[ "$(mode_of "$m/p1/p2")" = "711" ] || fail "Expected recreated parent mode 711"

# Existing parents are left untouched
mkdir -p "$m/keep"
chmod 755 "$m/keep"
echo "k" > "$m/keep/k.txt"
run_mtrash "$m/keep/k.txt" >/dev/null
chmod 700 "$m/keep"
echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null
assert_file "$m/keep/k.txt"
[ "$(mode_of "$m/keep")" = "700" ] || fail "Expected existing parent mode to stay 700"

# Symlinks restore without errors
ln -s /nonexistent-target "$m/link"
run_mtrash "$m/link" >/dev/null
echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null
assert_symlink "$m/link"
[ "$(readlink "$m/link")" = "/nonexistent-target" ] || fail "Expected symlink target to be kept"

# Records without metadata (older format) still restore
echo "old" > "$mtrash/oldfmt.txt"
mkdir -p "$mindex"
printf '# 2020-01-01 00:00:00\n%s\t%s\n' "$m/oldfmt.txt" "oldfmt.txt" > "$mindex/20200101T000000000000000-abcdef"
echo "" | TRASH_FZF='grep -F 20200101' run_mtrash --restore >/dev/null
assert_file "$m/oldfmt.txt"

# Items that fail to restore keep their metadata in the record
mkdir -p "$m/blocked"
echo "a" > "$m/blocked/a.txt"
echo "b" > "$m/b.txt"
run_mtrash "$m/blocked/a.txt" "$m/b.txt" >/dev/null
rmdir "$m/blocked"
echo "file" > "$m/blocked"
if echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null 2>&1; then
    fail "Expected restore with a blocked parent to fail"
fi
assert_file "$m/b.txt"
grep -qP "^\Q$m/blocked/a.txt\E\ta.txt\t\d+:\d+:\d+\t" "$mindex"/* || fail "Expected remaining entry to keep its metadata"
rm "$m/blocked"
echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null
assert_file "$m/blocked/a.txt"

# Owner is restored (requires root)
if [ "$(id -u)" -eq 0 ]; then
    mkdir -p "$m/owned"
    echo "o" > "$m/owned/o.txt"
    chown 1234:1234 "$m/owned" "$m/owned/o.txt"
    run_mtrash "$m/owned/o.txt" >/dev/null
    chown 0:0 "$mtrash/o.txt"
    rmdir "$m/owned"
    echo "" | TRASH_FZF='head -n1' run_mtrash --restore >/dev/null
    [ "$(stat -c '%u:%g' "$m/owned/o.txt")" = "1234:1234" ] || fail "Expected owner 1234:1234 on restored file"
    [ "$(stat -c '%u:%g' "$m/owned")" = "1234:1234" ] || fail "Expected owner 1234:1234 on recreated parent"
else
    echo "SKIP: owner restore test (requires root)"
fi

echo "OK"
