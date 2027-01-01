#!/usr/bin/env bash
# The clipboard helper with fake wl-paste, wl-copy, cliphist and pgrep.
set -euo pipefail

HELPER="$(dirname "$0")/../scripts/cliphist-helper.sh"
TMP_DIR="$(mktemp -d)"
trap 'kill "${helper:-}" 2>/dev/null || true; rm -rf "$TMP_DIR"' EXIT

fail() {
  echo "$*" >&2
  exit 1
}

export XDG_CACHE_HOME="$TMP_DIR/cache" XDG_RUNTIME_DIR="$TMP_DIR"
export TYPES="$TMP_DIR/types" STORED="$TMP_DIR/stored" ENTRIES="$TMP_DIR/entries" WATCHERS="$TMP_DIR/watchers"
export PROCESSES="$TMP_DIR/processes" UNPACKED_NOW=/dev/null
mkdir "$TMP_DIR/bin"
cat > "$TMP_DIR/bin/wl-paste" <<'FAKE'
#!/bin/bash
if [[ "$1" == --list-types ]]; then
  cat "$TYPES" 2>/dev/null
  exit
fi
# A watcher that takes a moment to end.
sleep 60 &
trap 'kill $!; sleep 0.3; exit' TERM
echo "$$ $*" >> "$WATCHERS"
wait
FAKE
cat > "$TMP_DIR/bin/cliphist" <<'FAKE'
#!/bin/bash
case "$1" in
  store) echo "${CLIPBOARD_STATE:-unset} $(cat)" >> "$STORED" ;;
  list) cat "$ENTRIES"; echo picture > "$UNPACKED_NOW" ;;
  decode) echo picture ;;
esac
FAKE
printf '#!/bin/bash\n' > "$TMP_DIR/bin/wl-copy"
# The machine the test runs on may have watchers of its own.
cat > "$TMP_DIR/bin/pgrep" <<'FAKE'
#!/bin/bash
grep -qE -e "${@: -1}" "$PROCESSES"
FAKE
chmod +x "$TMP_DIR"/bin/*
export PATH="$TMP_DIR/bin:$PATH"
: > "$ENTRIES"
: > "$WATCHERS"
: > "$PROCESSES"

# stores <state> <expected> [offered types...]: what cliphist gets of a copy, nothing without types.
stores() {
  : > "$STORED"
  rm -f "$TYPES"
  (($# == 2)) || printf '%s\n' "${@:3}" > "$TYPES"
  echo copy | CLIPBOARD_STATE="$1" bash "$HELPER" store || fail "store failed with the state $1 and ${*:3}"
  [[ "$(cat "$STORED")" == "$2" ]] || fail "cliphist got \"$(cat "$STORED")\", not \"$2\", with the state $1 and ${*:3}"
}

stores data "data copy" text/plain "text/plain;charset=utf-8"
stores data "data copy" image/png
stores data "" text/plain x-kde-passwordManagerHint "text/plain;charset=utf-8"
stores data "" text/x-flotsam-secret text/plain
stores data ""
for state in sensitive clear nil; do
  stores "$state" "$state copy"
done

# A picture goes with its entry, after a store and after a list. So does what an interrupted unpacking left.
pictures="$XDG_CACHE_HOME/flotsam/cliphist-imgs"
printf '7\t[[ binary data 1 KiB png 1x1 ]]\n17\ttext\n' > "$ENTRIES"
echo text/plain > "$TYPES"
true &
ended=$!
wait "$ended"
for action in store list; do
  touch "$pictures/5.png" "$pictures/1.png" "$pictures/6.tmp.$ended" "$pictures/8.tmp.$$"
  echo picture > "$pictures/7.png"
  output="$(bash "$HELPER" "$action" < /dev/null | tr -d '\0')"
  [[ "$(cd "$pictures" && echo *)" == "7.png 8.tmp.$$" ]] || fail "after $action the pictures are $(cd "$pictures" && echo *)"
done
[[ "$output" == *"$pictures/7.png"* ]] || fail "list doesn't name the picture: $output"

# One that is unpacked while the entries are read stays.
UNPACKED_NOW="$pictures/9.png" bash "$HELPER" store < /dev/null
[[ -e "$pictures/9.png" ]] || fail "a picture went while it was unpacked"

# starts <expected watchers>: the helper in the background, with its pid in $helper.
starts() {
  : > "$WATCHERS"
  bash "$HELPER" watch &
  helper=$!
  for _ in {1..100}; do
    [[ "$(wc -l < "$WATCHERS")" != "$1" ]] || break
    sleep 0.05
  done
  sleep 0.2
  [[ "$(grep -c -e "--type text " -e "--type image " "$WATCHERS")" == "$1" ]] || fail "not $1 watchers: $(cat "$WATCHERS")"
}

# Ended. In a container whose first process collects nothing, an ended orphan stays as a zombie.
gone() {
  ! grep -qs '^State:.[^ZX]' "/proc/$1/status"
}

# The clipboard history that is turned off and on again at once finds the lock free and no old watcher.
starts 2
! flock -n "$TMP_DIR/flotsam-clipboard.lock" true || fail "the running helper holds no lock"
kill "$helper"
wait "$helper" || fail "the helper failed when it was ended"
flock -n "$TMP_DIR/flotsam-clipboard.lock" true || fail "the lock is still held after the helper ended"
while read -r pid _; do
  gone "$pid" || fail "a watcher outlived the helper"
done < "$WATCHERS"

# A killed helper takes its watchers along, and the next one doesn't take them for the user's own.
echo "wl-paste --type text --watch bash /usr/share/flotsam/scripts/cliphist-helper.sh store" > "$PROCESSES"
starts 2
kill -9 "$helper"
wait "$helper" || true
sleep 1
while read -r pid _; do
  gone "$pid" || fail "a watcher outlived the killed helper"
done < "$WATCHERS"

# What the user's own watcher records isn't recorded twice.
echo "wl-paste --type text --watch cliphist store" > "$PROCESSES"
starts 1
kill "$helper"
wait "$helper" || true
printf 'wl-paste --type %s --watch cliphist -max-items 100 store\n' text image > "$PROCESSES"
starts 0
kill "$helper"
wait "$helper" || true

echo "Clipboard helper tests passed."
