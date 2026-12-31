#!/usr/bin/env bash
set -e

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/flotsam/cliphist-imgs"
mkdir -p "$CACHE_DIR"

ACTION="${1:-list}"

# Removes the unpacked pictures whose entry is gone, and what an interrupted unpacking left.
prune() {
    shopt -s nullglob
    # The files before the entries, so a picture that is unpacked in between stays.
    local files=("$CACHE_DIR"/*.png "$CACHE_DIR"/*.tmp.*) ids file name
    ((${#files[@]})) || return 0
    ids="$(set -o pipefail; cliphist list 2>/dev/null | cut -f1)" || return 0
    for file in "${files[@]}"; do
        name="${file##*/}"
        if [[ "$name" == *.tmp.* ]]; then
            kill -0 "${name##*.}" 2>/dev/null || rm -f "$file"
        elif [[ $'\n'"$ids"$'\n' != *$'\n'"${name%.png}"$'\n'* ]]; then
            rm -f "$file"
        fi
    done
}

case "$ACTION" in
    watch)
        command -v cliphist >/dev/null 2>&1 || exit 127
        command -v wl-paste >/dev/null 2>&1 || exit 127

        LOCK_FILE="${XDG_RUNTIME_DIR:-$CACHE_DIR}/flotsam-clipboard.lock"
        exec 9>"$LOCK_FILE"
        flock -n 9 || exit 0

        PIDS=()

        # Ends with this helper, also when that is killed.
        start_watcher() {
            setpriv --pdeathsig TERM wl-paste --type "$1" --watch bash "$0" store 9>&- &
            PIDS+=($!)
        }

        # A watcher of the user's own, for example from the compositor's autostart.
        others_watch() {
            pgrep -u "$(id -u)" -f "wl-paste.*--type.*$1.*cliphist .*store" >/dev/null 2>&1
        }

        cleanup() {
            kill "${PIDS[@]}" 2>/dev/null || true
            # The lock is held until both watchers are gone, so the next helper finds none of them.
            wait
            exit 0
        }
        trap cleanup EXIT INT TERM HUP

        others_watch text || start_watcher text
        others_watch image || start_watcher image

        # Others do both: stay, so that the lock is held
        if ((${#PIDS[@]} == 0)); then
            setpriv --pdeathsig TERM sleep infinity 9>&- &
            PIDS+=($!)
        fi
        wait
        ;;
    store)
        # Run by wl-paste, which names a secret copy "sensitive" only since 2.3.
        if [[ "${CLIPBOARD_STATE:-data}" == "data" ]]; then
            types="$(wl-paste --list-types 2>/dev/null)" || exit 0
            if grep -qxF -e x-kde-passwordManagerHint -e text/x-flotsam-secret <<< "$types"; then
                exit 0
            fi
        fi
        cliphist store
        prune
        ;;
    list)
        if ! command -v cliphist >/dev/null 2>&1 || ! command -v wl-paste >/dev/null 2>&1 || ! command -v wl-copy >/dev/null 2>&1; then
            exit 127
        fi

        LIMIT="${2:-200}"
        DECODE_COUNT=0

        prune

        cliphist list 2>/dev/null | head -n "$LIMIT" | while IFS=$'\t' read -r id rest; do
            if [[ "$rest" == *"[[ binary data"* ]]; then
                img_path="$CACHE_DIR/$id.png"
                if [[ ! -s "$img_path" && $DECODE_COUNT -lt 8 ]]; then
                    tmp_path="$CACHE_DIR/$id.tmp.$$"
                    if cliphist decode "$id" > "$tmp_path" 2>/dev/null && [[ -s "$tmp_path" ]]; then
                        mv -f "$tmp_path" "$img_path"
                        DECODE_COUNT=$((DECODE_COUNT + 1))
                    else
                        rm -f "$tmp_path"
                    fi
                fi
                if [[ -s "$img_path" ]]; then
                    printf "%s\t%s\000icon\x1f%s\n" "$id" "$rest" "$img_path"
                else
                    printf "%s\t%s\000icon\x1f\n" "$id" "$rest"
                fi
            else
                printf "%s\t%s\n" "$id" "$rest"
            fi
        done
        ;;
    decode-missing)
        if ! command -v cliphist >/dev/null 2>&1; then
            exit 127
        fi

        LIMIT="${2:-200}"

        cliphist list 2>/dev/null | head -n "$LIMIT" | while IFS=$'\t' read -r id rest; do
            if [[ "$rest" == *"[[ binary data"* ]]; then
                img_path="$CACHE_DIR/$id.png"
                if [[ ! -s "$img_path" ]]; then
                    tmp_path="$CACHE_DIR/$id.tmp.$$"
                    if cliphist decode "$id" > "$tmp_path" 2>/dev/null && [[ -s "$tmp_path" ]]; then
                        mv -f "$tmp_path" "$img_path"
                        printf "%s\t%s\n" "$id" "$img_path"
                    else
                        rm -f "$tmp_path"
                    fi
                fi
            fi
        done
        ;;
    decode-img)
        id="$2"
        if [[ -n "$id" ]]; then
            img_path="$CACHE_DIR/$id.png"
            if [[ ! -s "$img_path" ]]; then
                tmp_path="$CACHE_DIR/$id.tmp.$$"
                if cliphist decode "$id" > "$tmp_path" 2>/dev/null && [[ -s "$tmp_path" ]]; then
                    mv -f "$tmp_path" "$img_path"
                else
                    rm -f "$tmp_path"
                fi
            fi
            if [[ -s "$img_path" ]]; then
                printf "%s\t%s\n" "$id" "$img_path"
            fi
        fi
        ;;
    copy)
        id="$2"
        if [[ -n "$id" ]]; then
            cliphist decode "$id" 2>/dev/null | wl-copy
        fi
        ;;
    delete)
        id="$2"
        delete_cache="${3:-true}"
        cache_img="$CACHE_DIR/$id.png"

        if [[ -n "$id" ]]; then
            cliphist list 2>/dev/null | grep -a "^${id}"$'\t' | cliphist delete 2>/dev/null || true
            if [[ "$delete_cache" == "true" && -f "$cache_img" ]]; then
                rm -f "$cache_img"
            fi
        fi
        ;;
    wipe|clear)
        cliphist wipe 2>/dev/null || true
        rm -rf "${CACHE_DIR:?}"/* 2>/dev/null || true
        ;;
    count)
        cliphist list 2>/dev/null | wc -l
        ;;
    *)
        if [[ -n "$1" ]]; then
            cliphist decode "$1" 2>/dev/null | wl-copy
        fi
        ;;
esac
