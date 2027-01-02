#!/bin/bash
set -euo pipefail

# Tailarr uninstaller. Reverses the install manifest ($PODS_DIR/.manifest.json)
# the controller writes: stops and removes the pods, unmounts the libraries that
# it mounted (nothing in a library is touched), removes every podman named
# volume carrying Tailarr's ownership label, undoes the boot wiring and host
# files it recorded, and deletes what Tailarr made in the data root (ALL config
# and secrets). Works even when the controller is already gone — it reads the
# manifest file directly and falls back to Tailarr's known locations if there
# is none.
#
# DRY-RUN BY DEFAULT: prints the exact plan and changes nothing. With --yes it
# first says what exists nowhere else, and goes on only when you type the word
# that it asks for. So it needs a terminal (with ssh: ssh -t). Run it the same way
# as the installer:
#   sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/scs32/tailarr-server/main/uninstall.sh)"
# Its last lines are the commands that do it, one that keeps the data root, and one that doesn't.
# The word -- in them is what bash takes as the name of the script. Up to 0.264.0 an option in
# that place got lost, and with --keep-data that deleted the data.
#
# ⚠️ THE RULE: it never deletes a file that exists nowhere else without naming it
# and asking, and it stops before the first step that can't be undone.
#
# All of it is one function, and the last line starts that. So nothing happens before bash has read
# everything: a download that broke off does nothing, and a word inside the quotes of bash -c "…"
# is one more word for main, an option like any other. Up to 0.264.0 bash read that word when all
# was deleted.
main() {
words="${1:-}"; shift || true       # how many the last line has. It can break off there, too
if [[ ! "$words" =~ ^[0-9]+$ || "$#" -lt "$words" ]]; then
    echo "[ERROR] The end of this script is missing, so the download broke off. Nothing was changed. Start it again." >&2; exit 2
fi

# >>> tailarr:settings >>> the same in uninstall.sh, install.sh and bootstrap-tailarr.sh
# ⚠️ Every setting from outside is read with setting(), and nowhere else. sudo, doas and su - don't pass
# on what was set before them, and without PODS_DIR this would work in another folder than the one that
# somebody named. They themselves still have it. tests/own_tailnet_install.py finds a name that is read
# without it.
IN_FRONT=" "; pid="$PPID"    # " sudo:PODS_DIR su:PODS_DIR ", the next one above first
while [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 && -r "/proc/$pid/comm" ]]; do
    name=""; read -r name < "/proc/$pid/comm" || true
    case "$name" in sudo*) via=sudo ;; doas|su) via="$name" ;; *) via="" ;; esac
    if [[ -n "$via" ]] && true 2>/dev/null < "/proc/$pid/environ"; then
        while IFS= read -r -d '' one; do
            # ⚠️ Bash runs what stands in brackets in a name: ${!name} with A[$(...)]. Such a name isn't one of ours.
            case "${one%%=*}" in *[!A-Za-z0-9_]*) ;; *) IN_FRONT+="$via:${one%%=*} " ;; esac
        done < "/proc/$pid/environ"
    elif [[ -n "$via" && "$(id -u)" -eq 0 ]]; then
        echo "[ERROR] This system doesn't show which settings were set before $via, so one could get lost. Nothing was changed." >&2
        echo "        Docker does that, for example. Start it as root without $via, with the settings right in front of bash." >&2; exit 2
    fi
    above=""; while read -r name one; do [[ "$name" != PPid: ]] || above="$one"; done < "/proc/$pid/status" || true
    pid="$above"
done
setting() {  # $1 = its name, $2 = what it is when nobody says
    local lost="${IN_FRONT%%":$1 "*}" how
    if [[ -z "${!1+set}" && "$lost" != "$IN_FRONT" ]]; then
        lost="${lost##* }"; how="Name it behind $lost: $lost env $1=... bash"
        [[ "$lost" != su ]] || how="Name it inside the quotes: su - -c 'env $1=... bash ...'"
        echo "[ERROR] $1 was set before $lost, and $lost doesn't pass it on. Nothing was changed." >&2
        echo "        $how" >&2
        echo "        In a shell that $lost opened, name it, too: env $1=... bash. To unset it there doesn't help." >&2; exit 2
    fi
    [[ -n "${!1:-}" ]] || printf -v "$1" %s "${2:-}"
}
settings_like() {  # $1 = how their names begin
    local all one; read -r -a all <<< "$IN_FRONT"
    for one in ${all[@]+"${all[@]}"}; do one="${one#*:}"; [[ ! "$one" =~ ^$1[A-Za-z0-9_]*$ ]] || setting "$one"; done
}
# <<< tailarr:settings <<<

settings_like UNINSTALL_
setting PODS_DIR /root/Pods
PODS_DIR="${PODS_DIR%/}"
MANIFEST="$PODS_DIR/.manifest.json"
PURGE_PACKAGES=0

# ⚠️ An option that goes unnoticed deletes what somebody wants to keep. So whatever isn't
# understood stops here, before anything is looked at.
OPTIONS_ARE="The options are --dry-run, --yes, --keep-data (the files in $PODS_DIR stay) and --purge-packages."
SETTINGS_ARE="The same as settings in front of bash, each 1 or 0: DRY_RUN, UNINSTALL_YES and KEEP_DATA."
not_understood() { printf '%s\n' "[ERROR] $1. Nothing was changed." "        $OPTIONS_ARE" "        $SETTINGS_ARE" >&2; exit 2; }
# Behind a ; or in a next line it isn't a word for main, and bash would read it when all is deleted.
# Behind a # bash doesn't read it at all.
behind="${BASH_EXECUTION_STRING:-}"
case "${behind##*'main "$#" "$@"'}" in
    *[\;\&\|\#$'\n']*) not_understood "there is more behind the script than options" ;;
esac
# A setting: is it on?
on() {
    [[ -z "${!1+set}" || -n "${!1}" ]] || not_understood "$1 has to be 1 or 0, and it is empty"
    setting "$1" 0
    case "${!1}" in 0) return 1 ;; 1) return 0 ;; *) not_understood "$1 has to be 1 or 0, and it is: ${!1}" ;; esac
}
for name in "${!UNINSTALL_@}"; do
    case "$name" in UNINSTALL_YES|UNINSTALL_KEEP_DATA) ;; *) not_understood "unknown setting: $name" ;; esac
done
DO_IT=0; keep=0; only_look=0
if on UNINSTALL_YES; then DO_IT=1; fi
if on KEEP_DATA; then keep=1; fi
if on UNINSTALL_KEEP_DATA; then keep=1; fi
if on DRY_RUN; then only_look=1; fi
KEEP_DATA="$keep"
for arg in "$@"; do
    case "$arg" in
        --yes|-y) DO_IT=1 ;;
        --dry-run) only_look=1 ;;
        --keep-data) KEEP_DATA=1 ;;
        --purge-packages) PURGE_PACKAGES=1 ;;
        --) ;;
        -h|--help) echo "This removes Tailarr from this computer. Without --yes it only shows what it would do."
            printf '%s\n' "$OPTIONS_ARE" "$SETTINGS_ARE"; exit 0 ;;
        *) not_understood "unknown option: '$arg'" ;;
    esac
done
[[ "$only_look" -eq 0 ]] || DO_IT=0        # also with --yes, wherever it stands

# The whole command, to be typed as it stands there. $1 = 1 keeps the data root, $2 = 1 does it.
the_command() {
    local line='bash -c "$(curl -fsSL https://raw.githubusercontent.com/scs32/tailarr-server/main/uninstall.sh)"' with=""
    [[ "$1" -eq 0 ]] || with+=" --keep-data"
    [[ "$PURGE_PACKAGES" -eq 0 ]] || with+=" --purge-packages"
    [[ "$2" -eq 0 ]] || with+=" --yes"
    if [[ "$FROM_FILE" -eq 1 ]]; then line="bash $(printf %q "$0")"
    elif [[ -n "$with" ]]; then line+=" --"; fi
    [[ "$PODS_DIR" == /root/Pods ]] || line="env PODS_DIR=$(printf %q "$PODS_DIR") $line"
    echo "    sudo $line$with"
}

if [[ "$PODS_DIR" != /?* ]]; then
    echo "[ERROR] PODS_DIR has to be the full path of a folder." >&2; exit 2
fi
if [[ "$(id -u)" -ne 0 ]]; then
    echo "[ERROR] Run as root — it removes root-owned pods, boot units, and $PODS_DIR." >&2
    the_command "$KEEP_DATA" "$DO_IT" >&2
    exit 1
fi

NEED_RELOAD=0
NEED_EXPORTFS=0
UNSWEPT_VOLUMES=0   # set when podman could not be asked about named volumes
LEFT_VOLUMES=""     # those of Tailarr's that are there after podman should have removed them
WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tailarr-uninstall-XXXXXX")"
trap 'rm -rf "$WORK_TMP"' EXIT
SEP=$'\037'   # unit separator: a non-whitespace field delimiter, so EMPTY
              # fields survive `read` (tab, being IFS-whitespace, collapses them)

# Podman can wait forever, for a lock or for a disk. When it ran out of time once, it isn't asked
# again: from then on everything counts as "no answer", and nothing as gone.
podman() {
    local rc=0 limit=60
    [[ ! -e "$WORK_TMP/podman-is-away" ]] || return 124
    case "$1 ${2:-}" in stop\ *|rm\ *|"volume rm") limit=300 ;; esac
    # --foreground: otherwise Ctrl-C ends neither podman nor this script.
    timeout --foreground -k 5 "$limit" podman "$@" || rc=$?
    case "$rc" in 124|137) : > "$WORK_TMP/podman-is-away"; echo "    podman didn't come back in $limit seconds" >&2 ;; esac
    return "$rc"
}
have_podman() { type -P podman >/dev/null; }

# Echo every step; run it only when not a dry-run. A failure never aborts the
# rest — a half-installed host should still get as clean as possible.
step() {
    echo "  \$ $*"
    if [[ "$DO_IT" -eq 1 ]]; then
        "$@" || echo "    (failed, continuing)"
    fi
}

if [[ "$DO_IT" -eq 1 ]]; then
    echo "=== Tailarr uninstall — EXECUTING ==="
else
    echo "=== Tailarr uninstall — DRY RUN (nothing will change) ==="
fi
echo "Data root: $PODS_DIR"
echo ""

# Stop here, with everything still there that can't be made again.
stop_here() {
    echo ""
    echo "[STOPPED] $1"; shift
    printf '          %s\n' "$@"
    exit 1
}

# What is mounted, from the kernel's list: a look into a folder hangs when Storage doesn't
# answer. Fails when nobody can say, and that is never "nothing is mounted".
M_FROM=(); M_AT=(); M_TYPE=()
read_mounts() {
    local from at type rest
    M_FROM=(); M_AT=(); M_TYPE=()
    [[ -r /proc/self/mounts ]] || return 1
    while read -r from at type rest; do
        at="${at//\\040/ }"; at="${at//\\134/\\}"     # how a space and a backslash are written there
        M_FROM+=("$from"); M_AT+=("$at"); M_TYPE+=("$type")
    done < /proc/self/mounts
    [[ "${#M_AT[@]}" -gt 0 ]]
}
echo "Looking at what is in $PODS_DIR. This can take a moment."
echo ""
# Is $1 there? 0: yes, 1: no, 2: no answer. A look at a server that is away can last forever.
look() {
    local rc=0
    timeout -k 5 10 ls -dL "$1" >/dev/null 2>&1 || rc=$?
    case "$rc" in 0) return 0 ;; 1|2) [[ -L "$1" ]] ;; *) return 2 ;; esac
}
rc=0; look "$PODS_DIR" || rc=$?
[[ "$rc" -ne 2 ]] || stop_here "$PODS_DIR doesn't answer." "Nothing was changed."
PODS_REAL="$(cd "$PODS_DIR" 2>/dev/null && pwd -P)" || PODS_REAL="$PODS_DIR"
mounted_in() {  # is something mounted at $1 in the data root, or below it?
    local at
    for at in "${M_AT[@]}"; do
        [[ "$at/" == "$1"/* || "$at/" == "$PODS_REAL${1#"$PODS_DIR"}"/* ]] && return 0
    done
    return 1
}
read_mounts || stop_here "This machine doesn't say what is mounted (/proc/self/mounts)." "Nothing was changed."

# --- What Tailarr made in the data root -----------------------------------
# Only that is ever deleted. The data root can be a folder like /srv, with other things in it.
# tests/uninstall-volumes.sh compares this list with every name that the programs write. Two of
# them, .mediafolders.json and .quality-migration.json, are only from older versions.
STATE_FILES=(.accounts.json .acl-before-tailarr.hujson .acl-last-good.hujson .admin-token
    .ai-provider.json .ai-usage.json .airequests.json .assistant-deleting.json .backup-lock.json .backups .backups.json .catalogs.json .custompods.json
    .downloads-paused.json .exports .gateway.json .host.json .jellyfin.json .kuma.json .last-config.json .listener.json
    .look-again-state.json .look-again.json .managed.json .manifest.json .mcp.json .mediafolders.json
    .media-visibility.json .medialibs.json .messages.json .notify-state.json .ntfy.json .oauth.json .pairing.json
    .people.json .people.lock
    .person-tombstones.json .plex-edges.json .plex-state.json .plex.json .push.json .quality-migration.json
    .quality-migration.lock .quality-moves.json .quality.json .registries.json .registry-auth.json .relay.json
    .release.json .request-copies.json .request-libraries.json .require-default-applied .resources.db .seerr.json .server.json .setup.json
    .share-sizes.json .shares.json .sign-ins.json .sources.json .stacks.json .storage-edges.json .storage.json .title-moves.json .tokens.json
    .torn-down.json .tsapi.json .updates.json .upgrade .users.json .way-out.json)
made_state() {  # $1 = a name in the data root. Also while it is being written, and its lock.
    local one
    for one in "${STATE_FILES[@]}"; do
        case "$1" in "$one"|"$one".*|"$one"-wal|"$one"-shm|"$one"-journal|".$one".*) return 0 ;; esac
    done
    case "$1" in .restore-*|.ntfy-*.tmp|.seerr-*.tmp) return 0 ;; esac
    # The settings of a short job, with the keys of the apps. They stay when it's ended from outside.
    [[ ! "$1" =~ ^tailarr-job-tailarr-quality-sync-[0-9]+$ ]] || return 0
    return 1
}
made_app() {  # $1 = a folder. Tailarr writes these files into the folder of every app.
    local rc=0
    [[ -d "$1" ]] || return 1
    case "${1##*/}" in .*) return 1 ;; tailarr|tailarr-gate|tailarr-mcp|tailarr-storage) return 0 ;; esac
    timeout -k 5 10 grep -qs '"service"' "$1/.config.json" || rc=$?
    [[ "$rc" -eq 0 ]] || [[ "$rc" -lt 124 && -f "$1/run.sh" && -f "$1/stop.sh" && -f "$1/remove.sh" ]]
}
# Podman keeps its images and containers in there on a fresh install, and those of others, too.
# bootstrap-tailarr.sh writes that down twice: in the data root, and for the whole machine when
# it had no such file.
OUR_STORE=0; OUR_CONF=0
SYS_CONF=/etc/containers/storage.conf
conf_text() {  # $1 = the driver, or nothing: as 0.51.0 wrote it
    echo "# Managed by Tailarr — contains podman's image/container store inside the data"
    echo "# root so uninstall reclaims it with the rest of $PODS_DIR. runroot stays on"
    if [[ -n "$1" ]]; then
        echo "# tmpfs /run; driver + runroot are set explicitly (see bootstrap-tailarr.sh)."
        printf '[storage]\ndriver = "%s"\nrunroot = "/run/containers/storage"\n' "$1"
    else
        printf '%s\n[storage]\n' "# the default (/run); the driver is intentionally unset (podman auto-detects)."
    fi
    echo "graphroot = \"$PODS_DIR/storage\""
}
for n in overlay vfs ""; do
    [[ ! -f "$SYS_CONF" || "$(cat "$SYS_CONF")" != "$(conf_text "$n")" ]] || { OUR_CONF=1; OUR_STORE=1; }
done
if grep -qsF "graphroot = \"$PODS_DIR/storage\"" "$PODS_DIR/storage.conf"; then
    OUR_STORE=1
    export CONTAINERS_STORAGE_CONF="$PODS_DIR/storage.conf"
fi
# The owner's settings can point podman to another place than Tailarr's. Up to 0.265.0, some of
# Tailarr's containers went there then (#1276). They are known by the folders that they have mounted.
elsewhere() { (unset CONTAINERS_STORAGE_CONF; podman "$@"); }
ELSEWHERE=(); ELSEWHERE_UNKNOWN=0
look_elsewhere() {
    local have one folders
    ELSEWHERE=(); ELSEWHERE_UNKNOWN=0
    [[ "$OUR_STORE" -eq 1 && -f "$SYS_CONF" ]] && have_podman || return 0
    ! grep -qF "graphroot = \"$PODS_DIR/storage\"" "$SYS_CONF" || return 0
    have="$(elsewhere ps -a --format '{{.Names}}' 2>/dev/null)" || { ELSEWHERE_UNKNOWN=1; return 0; }
    # An app first, and then its tailscale container: the app uses its network.
    for one in $(grep -v '^tailscale-' <<< "$have") $(grep '^tailscale-' <<< "$have"); do
        folders="$(elsewhere container inspect --format '{{range .Mounts}}{{println .Source}}{{end}}' "$one" 2>/dev/null)" || { ELSEWHERE_UNKNOWN=1; continue; }
        [[ $'\n'"$folders" != *$'\n'"$PODS_DIR"/* ]] || ELSEWHERE+=("$one")
    done
}
all_elsewhere() {  # $1 = stop or rm, $2 = "storage" for only that one, "" for all others
    local one
    for one in "${ELSEWHERE[@]}"; do
        [[ "${2:-}" == storage ]] && [[ "$one" != *tailarr-storage ]] && continue
        [[ "${2:-}" != storage && "$one" == *tailarr-storage ]] && continue
        echo "  \$ podman $1$([[ "$1" != rm ]] || echo " -f") $one   (in the storage that $SYS_CONF names)"
        [[ "$DO_IT" -eq 1 ]] || continue
        elsewhere "$1" $([[ "$1" != rm ]] || echo "-f") "$one" >/dev/null || echo "    (failed, continuing)"
    done
    [[ "$DO_IT" -eq 1 && "$1" == stop && "${#ELSEWHERE[@]}" -gt 0 ]] || return 0
    have="$(elsewhere ps --format '{{.Names}}' 2>/dev/null)" || have="podman doesn't say which"
    for one in "${ELSEWHERE[@]}"; do
        [[ "${2:-}" == storage || "$one" != *tailarr-storage ]] || continue
        [[ $'\n'"$have"$'\n' != *$'\n'"$one"$'\n'* && "$have" != *" "* ]] || stop_here "A container of Tailarr's still runs in the storage that $SYS_CONF names: $one" \
            "Stop it with podman stop. Then start this script again. Nothing was deleted. $BACK"
    done
}
STORE_PARTS=" artifacts cache db.sql defaultNetworkBackend libpod mounts networks overlay
 overlay-containers overlay-images overlay-layers secrets storage.lock tmp userns.lock vfs
 vfs-containers vfs-images vfs-layers volumes "
APPS=(); STATES=(); OTHERS=()   # paths. OTHERS stay: "path<US>why"
APP_NAMES=()                    # of all apps, also of those whose folder stays
sort_data_root() {
    local entry name shared rc keep_shares=0
    APPS=(); STATES=(); OTHERS=(); APP_NAMES=()
    for entry in "$PODS_DIR"/* "$PODS_DIR"/.[!.]* "$PODS_DIR"/..?*; do
        name="${entry##*/}"
        [[ "$OUR_STORE" -eq 1 && ( "$name" == storage || "$name" == storage.conf ) ]] && continue
        rc=0; look "$entry" || rc=$?
        [[ "$rc" -ne 1 ]] || continue
        if [[ "$rc" -eq 2 ]]; then OTHERS+=("$entry${SEP}it doesn't answer"); keep_shares=1; continue; fi
        if made_app "$entry"; then APP_NAMES+=("$name")
        elif ! made_state "$name"; then
            if mounted_in "$entry"; then OTHERS+=("$entry${SEP}something is mounted there")
            else OTHERS+=("$entry${SEP}nothing says that Tailarr made it"); fi
            continue
        fi
        # A Shared Folder has files of the owner in it. If the list can't be read, it can be anywhere.
        shared=1
        [[ ! -e "$PODS_DIR/.shares.json" ]] ||
            { shared=0; grep -qF -e "\"$entry/" -e "\"$entry\"" -e "\"$PODS_REAL/$name/" \
                -e "\"$PODS_REAL/$name\"" "$PODS_DIR/.shares.json" || shared=$?; }
        if [[ "$name" != .shares.json && "$shared" -ne 1 && -d "$entry" ]]; then
            OTHERS+=("$entry${SEP}a library is in it"); keep_shares=1
        elif mounted_in "$entry"; then
            OTHERS+=("$entry${SEP}something is mounted in it")
        elif [[ "$name" == .backups && -n "$(find "$entry" -mindepth 3 2>&1
                find "$entry" -maxdepth 2 ! -type d ! -name '[0-9]*.tar*' ! -name '.tmp-*' 2>&1)" ]]; then
            OTHERS+=("$entry${SEP}files are in it that Tailarr didn't make")  # it makes <app>/<time>.tar
        elif [[ "$name" == .shares.json ]]; then
            :       # below, when it's clear whether a Shared Folder stays
        elif made_state "$name"; then
            STATES+=("$entry")
        else
            APPS+=("$entry")
        fi
    done
    # Without this list the next run would take the folder that this one leaves.
    if [[ ! -e "$PODS_DIR/.shares.json" ]]; then return 0
    elif [[ "$keep_shares" -eq 1 ]]; then OTHERS+=("$PODS_DIR/.shares.json${SEP}it says which folders are shared")
    else STATES+=("$PODS_DIR/.shares.json"); fi
}
sort_data_root

# --- The libraries, and what waits in them --------------------------------
# A new file goes to the disk of this server first, and from there to the storage place. Until
# then it exists only here (juicefs calls that rawstaging). Which pieces make which file is only
# in the index, which is on this server, too.
STORAGE="$PODS_DIR/tailarr-storage"
[[ "$(printf '%s\n' "${OTHERS[@]}")"$'\n' != *"$STORAGE${SEP}it doesn't answer"$'\n'* ]] || stop_here "$STORAGE doesn't answer." "Nothing was changed."
LIBS=(); WAITS=(); LIBS_UNKNOWN=0    # WAITS: bytes, or "?" when nobody can tell
storage_folder() {  # $1 = as Storage sees it, $2 = where it is unless its config says something else
    local dir=""
    dir="$(jq -r --arg at "$1" '.volumes[$at] // empty' "$STORAGE/.config.json" 2>/dev/null)" || dir=""
    echo "${dir:-$2}"
}
waiting() {  # the bytes that wait in the folder $1. Files come and go meanwhile, so it tries again.
    local try bytes
    for try in 1 2 3; do
        if bytes="$(find -H "$1" -path '*/rawstaging/*' -type f -exec ls -ln {} + 2>/dev/null |
                awk '{ sum += $5; n++ } END { printf "%.0f", sum ? sum : n }')"; then echo "$bytes"; return; fi
    done
    return 1
}
look_at_libraries() {
    local cache state copies listed="" names lib dir n
    LIBS=(); WAITS=(); LIBS_UNKNOWN=0
    [[ -d "$STORAGE" ]] || return 0
    cache="$(storage_folder /cache "$STORAGE/cache")"
    state="$(storage_folder /state "$STORAGE/state")"
    # A new Storage has no list yet. One that ever had a library has it, and a copy.
    copies=("$state"/.storage-state.json*)
    if [[ -e "${copies[0]}" || -L "${copies[0]}" ]] || ! ls "$state" >/dev/null 2>&1; then
        listed="$(jq -r '.volumes | keys[]' "$state/.storage-state.json" 2>/dev/null)" || LIBS_UNKNOWN=1
    fi
    names="$listed"
    [[ -d "$cache" ]] && ls "$cache" >/dev/null 2>&1 || LIBS_UNKNOWN=1
    for dir in "$cache"/*/; do
        [[ -d "$dir" ]] && names+=$'\n'"$(basename "$dir")"
    done
    while IFS= read -r lib; do
        [[ -n "$lib" ]] || continue
        n=0
        if [[ -d "$cache/$lib" ]]; then
            n="$(waiting "$cache/$lib")" || n="?"
        elif [[ "$LIBS_UNKNOWN" -eq 1 ]]; then
            n="?"
        fi
        # An empty folder of a library that isn't in the list anymore.
        [[ "$n" != 0 || $'\n'"$listed"$'\n' == *$'\n'"$lib"$'\n'* ]] || continue
        LIBS+=("$lib"); WAITS+=("$n")
    done < <(printf '%s\n' "$names" | awk '!seen[$0]++')
}
size() {
    awk -v n="$1" 'BEGIN { if (n >= 1e9) printf "%.1f GB", n / 1e9; else if (n >= 1e6) printf "%.0f MB", n / 1e6
                           else print "less than 1 MB" }'
}
tell_waiting() {
    local i them="They exist only here, and are lost." any="If there are any, they are lost."
    if [[ "$KEEP_DATA" -eq 1 ]]; then
        them="They stay in $PODS_DIR, and are uploaded only after Tailarr is installed again."; any="If there are any, they stay in $PODS_DIR."
    fi
    for i in "${!LIBS[@]}"; do
        case "${WAITS[$i]}" in
            0) echo "      ${LIBS[$i]}: no files wait to be uploaded." ;;
            "?") echo "      ${LIBS[$i]}: NOBODY CAN TELL whether files wait to be uploaded. $any" ;;
            *) echo "      ${LIBS[$i]}: $(size "${WAITS[$i]}") of files ARE NOT UPLOADED YET. $them" ;;
        esac
    done
    if [[ "$LIBS_UNKNOWN" -eq 1 ]]; then
        echo "      NOBODY CAN TELL which libraries there are, or whether files wait in them: the list or"
        echo "      the folder of Storage can't be read. $any"
    fi
}
# Files that wait are only safe when they are uploaded, so that is what to do instead.
UPLOAD_FIRST="To keep files that wait: leave this server on until they are uploaded, then start this again."
WORD=delete
ask() {  # $@ = what a "no" leaves behind. The answer comes from the terminal, never from a pipe.
    local said=""
    if ! (exec 3</dev/tty) 2>/dev/null; then
        stop_here "This has to be answered by a person at a terminal, and there is none here." \
            "Start it in a terminal (with ssh: ssh -t). --yes isn't an answer to this." "$@"
    fi
    printf 'Type the word %s to go on. Anything else stops here: ' "$WORD"
    IFS= read -r said < /dev/tty || true
    echo ""
    [[ "$said" == "$WORD" ]] || stop_here "You didn't type $WORD." "$@"
}

if have_podman; then
    rc=0; podman container exists tailarr-storage >/dev/null 2>&1 || rc=$?
    # 0 is yes, 1 is no. Anything else is no answer, and Storage could be at work.
    [[ "$rc" -le 1 ]] || stop_here "Podman doesn't say which containers there are (exit $rc)." "Nothing was changed."
    look_elsewhere
    [[ "$ELSEWHERE_UNKNOWN" -eq 0 ]] || stop_here "Podman doesn't say which containers there are in the storage that $SYS_CONF names." "Nothing was changed."
fi
look_at_libraries
VOLUME_SELECTOR="label=io.tailarr.managed=1"
OWN_VOLUMES=""; NAMELESS=0
names=(tailarr tailarr-upgrade tailarr-gate tailscale-tailarr)
for n in "${APP_NAMES[@]}"; do names+=("$n" "tailscale-$n"); done
mapfile -t names < <(printf '%s\n' "${names[@]}" | awk '!seen[$0]++')
# Containers that Tailarr starts for one job, and that go by themselves when it's done. Some have
# 8 random digits at the end. tests/uninstall-volumes.sh compares this with the programs.
# A container of somebody's can have such a name, too. But Tailarr starts its own with --rm.
short_job() {  # $1 = the name of a container. -> 0 yes (or it's over by now), 1 no, 2 podman doesn't say
    local auto rc=0
    [[ "$1" =~ ^tailarr-(nfs|mounts|storage-host|quality-sync)$ ||
        "$1" =~ ^tailarr-(share-gate|share-gate-dev|storage-host-remount|folders)-[0-9a-f]{8}$ ]] || return 1
    auto="$(podman container inspect --format '{{.HostConfig.AutoRemove}}' "$1" 2>/dev/null)" || auto=""
    case "$auto" in true) return 0 ;; false) return 1 ;; esac
    podman container exists "$1" 2>/dev/null || rc=$?
    [[ "$rc" -eq 1 ]] || return 2
}
# What else podman keeps in the data root. -> "" or why its storage has to stay
store_stays() {
    local have one mine rc others=""
    mine="$(printf '\n%s' "${names[@]}")"$'\n'
    have_podman || { echo "podman isn't there to say what is in it"; return; }
    have="$(podman ps -a --format '{{.Names}}' 2>/dev/null)" || { echo "podman doesn't say what is in it"; return; }
    while IFS= read -r one; do
        [[ -n "$one" && "$mine" != *$'\n'"$one"$'\n'* ]] || continue
        rc=0; short_job "$one" || rc=$?
        case "$rc" in 1) others+=" $one" ;; 2) echo "podman doesn't say what is in it"; return ;; esac
    done <<< "$have"
    have="$(podman volume ls --format '{{.Name}}' 2>/dev/null)" || { echo "podman doesn't say what is in it"; return; }
    while IFS= read -r one; do
        [[ -z "$one" || "$one" =~ ^[0-9a-f]{64}$ || $'\n'"$OWN_VOLUMES"$'\n' == *$'\n'"$one"$'\n'* ]] || others+=" $one"
    done <<< "$have"
    [[ -z "$others" ]] || echo "these containers or volumes in it aren't Tailarr's:$others"
}
if have_podman; then
    OWN_VOLUMES="$(podman volume ls --filter "$VOLUME_SELECTOR" --format '{{.Name}}' 2>/dev/null)" || OWN_VOLUMES=""
    NAMELESS="$(podman volume ls --format '{{.Name}}' 2>/dev/null | grep -cE '^[0-9a-f]{64}$')" || NAMELESS=0
fi

# The libraries that Tailarr mounted at /srv/<name> (#531). Each has a unit, which would try
# again at every start of this machine. No manifest has them, so they are found by what
# Tailarr writes into them. A unit without exactly that was changed by somebody, and stays. But
# what it mounted has to go before Storage does, so the kernel's list counts, too.
#
# ⚠️ Nothing here may delete what is IN a library. So the only thing that removes the folder is
# rmdir, which takes an empty one, and only when the library is no longer mounted there.
STORAGE_HOSTS=" "       # the addresses of Storage, as they are in front of what it exports
unit_says() { awk -v key="$2=" 'index($0, key) == 1 { print substr($0, length(key) + 1); exit }' "$1" 2>/dev/null || true; }
lib_units=(); lib_dirs=(); ODD_UNITS=()
for unit in /etc/systemd/system/*.mount; do
    [[ -f "$unit" ]] || continue
    lib="$(unit_says "$unit" Description)"; lib="${lib#Tailarr Storage volume }"
    from="$(unit_says "$unit" What)"
    if [[ "$lib" =~ ^[a-z0-9-]+$ && "$(unit_says "$unit" Where)" == "/srv/$lib" && "$from" =~ ^[0-9.]+:/"$lib"$ ]] &&
            grep -qxF "Description=Tailarr Storage volume $lib" "$unit"; then
        lib_units+=("$unit"); lib_dirs+=("/srv/$lib")
        [[ "$STORAGE_HOSTS" == *" ${from%%:/*} "* ]] || STORAGE_HOSTS+="${from%%:/*} "
    fi
done

# Podman's settings are shared, and somebody can have such a line, too. bootstrap-tailarr.sh
# writes exactly this one: with a remark below an "[engine]" that was there, and without it below
# an "[engine]" of its own. That one goes, too, when nothing else is below it.
MTU_LINE='^network_cmd_options=\["mtu=[0-9]*"\]'
mtu_lines() {  # $1 = the file. -> "number:text" of each line that goes
    LINE="$MTU_LINE" awk '
        { text[NR] = $0 }
        END {
            for (i = 1; i <= NR; i++) {
                if (text[i] ~ (ENVIRON["LINE"] "  # Tailarr$")) print i ":" text[i]
                if (text[i] !~ (ENVIRON["LINE"] "$") || text[i - 1] != "[engine]") continue
                n = i + 1; while (n <= NR && text[n] ~ /^[ \t\r]*$/) n++
                if (n > NR || text[n] ~ /^[ \t]*\[/) print (i - 1) ":" text[i - 1]
                print i ":" text[i]
            }
        }' "$1" 2>/dev/null || true
}

# --- What exists only here. The dry run says the same. --------------------
LOSES=0; STORE_TOLD=0
echo "WHAT IS LOST FOR GOOD. These things exist only on this server:"
if [[ "$KEEP_DATA" -eq 0 ]]; then
    if [[ "${#LIBS[@]}" -gt 0 || "$LIBS_UNKNOWN" -eq 1 ]]; then
        LOSES=1
        echo "  * The index of your libraries${LIBS[*]:+: ${LIBS[*]}}"
        echo "    Your storage place still has the pieces of all files. But only the index says which"
        echo "    pieces make which file. Without it nobody can open them, and a new Tailarr can't, either."
        tell_waiting
    fi
    if [[ "${#APPS[@]}" -gt 0 ]]; then
        LOSES=1
        echo "  * Everything in the folders of the apps: settings, history, and downloads that aren't in"
        echo "    a library yet"
        printf '      %s\n' "${APPS[@]}"
    fi
    if [[ "${#STATES[@]}" -gt 0 ]]; then
        LOSES=1
        echo "  * What Tailarr knows: people, requests, accounts, keys, and its backups of the apps' settings"
        echo "    In $PODS_DIR: ${STATES[*]##*/}"
        echo "    A file of your own in one of these folders goes with it"
    fi
    if [[ "$OUR_STORE" -eq 1 && -d "$PODS_DIR/storage" ]]; then
        why="$(store_stays)"
        if [[ -n "$why" ]]; then
            OTHERS+=("$PODS_DIR/storage${SEP}$why")
        else
            LOSES=1; STORE_TOLD=1
            echo "  * Podman's images in $PODS_DIR/storage$([[ "$NAMELESS" -eq 0 ]] || echo ", and $NAMELESS volumes without a name")"
        fi
    fi
fi
if [[ -n "$OWN_VOLUMES" ]]; then
    LOSES=1
    echo "  * These podman volumes of Tailarr's: $(echo $OWN_VOLUMES)"
fi
START_LINE="# Bring up the pod fleet after guest boot (see bootstrap-tailarr.sh)."      # in every version
if grep -qsxF "$START_LINE" /root/start-pods.sh; then
    LOSES=1
    echo "  * /root/start-pods.sh, which starts Tailarr's containers. Lines of your own in it go with it"
fi
[[ "$LOSES" -eq 1 ]] || echo "  (nothing)"
if [[ "$KEEP_DATA" -eq 1 ]]; then
    echo "The files in $PODS_DIR stay. Tailarr's containers go in any case."
    for n in "${WAITS[@]}" $([[ "$LIBS_UNKNOWN" -eq 0 ]] || echo "?"); do
        [[ "$n" == 0 ]] || { tell_waiting; break; }
    done
fi
if [[ "$KEEP_DATA" -eq 0 && "${#OTHERS[@]}" -gt 0 ]]; then
    echo "These stay in $PODS_DIR:"
    for entry in "${OTHERS[@]}"; do
        [[ " ${lib_dirs[*]} " == *" ${entry%%"$SEP"*} "* ]] || echo "  * ${entry%%"$SEP"*}: ${entry#*"$SEP"}"
    done
fi
[[ "${#lib_dirs[@]}" -eq 0 ]] || echo "These libraries are unmounted, and their folders go when they are empty then: ${lib_dirs[*]}"
mapfile -t mtu < <(mtu_lines /etc/containers/containers.conf)
if [[ "${#mtu[@]}" -gt 0 ]]; then
    echo "This goes from /etc/containers/containers.conf, because Tailarr writes it like this:"
    printf '    %s\n' "${mtu[@]#*:}"
fi
if [[ "$KEEP_DATA" -eq 0 && "$LOSES" -eq 1 ]]; then
    echo "This keeps the files in $PODS_DIR instead, also the index. Files that wait stay there, and are"
    echo "uploaded only after Tailarr is installed again:"
    the_command 1 1
    for n in "${WAITS[@]}" $([[ "$LIBS_UNKNOWN" -eq 0 ]] || echo "?"); do
        [[ "$n" == 0 ]] || { echo "$UPLOAD_FIRST"; break; }
    done
fi
echo ""
[[ "$DO_IT" -eq 0 || ! -e "$WORK_TMP/podman-is-away" ]] || stop_here "Podman doesn't answer." "Nothing was changed."
if [[ "$DO_IT" -eq 1 && "$LOSES" -eq 1 ]]; then
    ask "Nothing was changed."
fi
TOLD="$(printf '\n%s' "${APPS[@]}" "${STATES[@]}")"$'\n'
AGREED_LIBS=("${LIBS[@]}"); AGREED_WAITS=("${WAITS[@]}"); AGREED_UNKNOWN="$LIBS_UNKNOWN"

# --- 1. Stop and remove Tailarr's containers ------------------------------
# Until all libraries are unmounted, and Storage has written down everything, it can still stop
# here. So the containers are only stopped until then, and nothing is deleted: a start of the
# machine (start-pods.sh) starts every container that is there, and mounts the libraries.
# The controller (tailarr), the fixed infra pods, every service pod (a folder
# in the data root that Tailarr made), and each pod's tailscale-<svc> sidecar.
echo "[1/6] Containers"
have_apps=()
BACK="To use Tailarr again instead, restart this machine. That starts everything."
[[ -f /etc/systemd/system/tailarr-pods.service ]] || BACK="To use Tailarr again instead, run /root/start-pods.sh. That starts everything."
AGAIN="Then start this script again. Until then your apps are stopped, but nothing was deleted. $BACK"
there() {  # is there a container $1? When podman doesn't say it, there is.
    local rc=0
    have_podman || return 1
    podman container exists "$1" 2>/dev/null || rc=$?
    [[ "$rc" -ne 1 ]]
}
stopped_or_stop() {  # stop here when one of these containers runs, or when nobody can say that it doesn't
    local n state run=""
    [[ "$DO_IT" -eq 1 ]] || return 0
    if ! have_podman; then       # every container of podman has a conmon
        ! grep -qsx conmon /proc/[0-9]*/comm || stop_here "Containers run on this machine, but podman isn't there to stop them." "Nothing was deleted."
        return 0
    fi
    for n in "$@"; do
        there "$n" || continue
        state="$(podman container inspect --format '{{.State.Status}}' "$n" 2>/dev/null)" || state=""
        case "$state" in created|configured|exited|stopped) ;; *) run+=" $n" ;; esac
    done
    [[ -z "$run" ]] || stop_here "These containers still run, or podman doesn't say that they are stopped:$run" \
        "Stop them with podman stop. Then start this script again. Nothing was deleted. $BACK"
}
end_jobs() {  # They keep nothing, and as long as one is there, podman can't remove others.
    local n have rc unsure=""
    have="$(podman ps -a --format '{{.Names}}' 2>/dev/null)" || unsure="which containers there are"
    for n in $have; do
        rc=0; short_job "$n" || rc=$?
        [[ "$rc" -ne 2 ]] || unsure="whether $n is one of these"
        [[ "$rc" -eq 0 ]] && there "$n" || continue
        step podman rm -f "$n"
        [[ "$DO_IT" -eq 0 ]] || ! there "$n" || have_apps+=("$n")
    done
    # One of them can have full rights on this machine, and be at work.
    [[ -z "$unsure" || "$DO_IT" -eq 0 ]] || stop_here "A short job of Tailarr's could still run: podman doesn't say $unsure." \
        "Look with podman ps -a what is wrong. $AGAIN"
}
if have_podman; then
    if [[ -d "$STORAGE" ]]; then
        STORAGE_HOSTS+="$(timeout -k 5 20 podman exec tailscale-tailarr-storage tailscale ip -4 2>/dev/null | tr '\n' ' ')" || true
    fi
    for n in "${names[@]}"; do
        # Storage goes after the libraries are unmounted: without the server at the other
        # end, an unmount hangs.
        case "$n" in tailarr-storage|tailscale-tailarr-storage) continue ;; esac
        if there "$n"; then step podman stop "$n"; have_apps+=("$n"); fi
        [[ "$n" != tailarr ]] || end_jobs       # only the controller starts them
    done
    all_elsewhere stop
else
    echo "  (podman not found — skipping container removal)"
fi
stopped_or_stop "${have_apps[@]}"

from_storage() {  # does Storage export $1 (address:/name)? $2 = where it is mounted, or will be
    local host="${1%%:/*}" lib="${1##*:/}"
    [[ "$1" == *:/* ]] || return 1
    [[ "$STORAGE_HOSTS" == *" $host "* ]] && return 0
    [[ " ${LIBS[*]} " == *" $lib "* ]] || return 1
    [[ "$host" != tailarr-storage* ]] || return 0
    # An address in a tailnet and the name of a library: at the place of that library, or when
    # nobody knows the address of Storage.
    [[ "$host" =~ ^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\. ]] &&
        [[ "${2%/}" == "/srv/$lib" || "$STORAGE_HOSTS" == " " ]]
}
for unit in /etc/systemd/system/*.mount; do
    [[ -f "$unit" && " ${lib_units[*]} " != *" $unit "* ]] || continue
    from_storage "$(unit_says "$unit" What)" "$(unit_says "$unit" Where)" && ODD_UNITS+=("$unit")
done
SEEN_HOSTS=" "
still_mounted() {  # -> LEFT: where a library is mounted. Fails when nobody can say.
    local i
    LEFT=()
    read_mounts || return 1
    for i in "${!M_AT[@]}"; do
        if [[ " ${lib_dirs[*]} " == *" ${M_AT[$i]} "* ]] ||
                { [[ "${M_TYPE[$i]}" == nfs* ]] && from_storage "${M_FROM[$i]}" "${M_AT[$i]}"; }; then
            LEFT+=("${M_AT[$i]}")
            if [[ "${M_TYPE[$i]}" == nfs* ]]; then SEEN_HOSTS+="${M_FROM[$i]%%:/*} "; fi
        fi
    done
}
users_of() {  # the programs that have something open in the folder $1
    local link pid
    { find /proc/[0-9]*/cwd /proc/[0-9]*/root /proc/[0-9]*/fd -maxdepth 1 \( -lname "$1" -o -lname "$1/*" \) 2>/dev/null || true; } |
        while IFS= read -r link; do
            pid="${link#/proc/}"; pid="${pid%%/*}"
            echo "$(cat "/proc/$pid/comm" 2>/dev/null) ($pid)"
        done | sort -u
}
CANT_SAY="This machine doesn't say anymore what is mounted (/proc/self/mounts)."
still_mounted || stop_here "$CANT_SAY" "$AGAIN"
said=()
for dir in "${LEFT[@]}"; do     # systemd would unmount that, too, without a word
    for at in "${M_AT[@]}"; do [[ "$at" != "$dir"/* ]] || said+=("$at is mounted in $dir."); done
done
if [[ "${#said[@]}" -gt 0 && "$DO_IT" -eq 0 ]]; then
    printf '  It would stop here: %s Unmount it first.\n' "${said[@]}"
elif [[ "${#said[@]}" -gt 0 ]]; then
    stop_here "Something else is mounted in a library, so nothing is unmounted." "${said[@]}" "Unmount it. $AGAIN"
fi
for unit in "${lib_units[@]}"; do
    step systemctl disable --now "$(basename "$unit")"
    NEED_RELOAD=1
done
still_mounted || stop_here "$CANT_SAY" "$AGAIN"
for try in 1 2 3; do
    for dir in "${LEFT[@]}"; do
        # In the dry run the units above still have theirs.
        [[ "$DO_IT" -eq 0 && " ${lib_dirs[*]} " == *" $dir "* ]] || step timeout -k 5 60 umount "$dir"
    done
    [[ "$DO_IT" -eq 1 && "${#LEFT[@]}" -gt 0 ]] || break
    still_mounted || stop_here "$CANT_SAY" "$AGAIN"
done
if [[ "$DO_IT" -eq 1 && "${#LEFT[@]}" -gt 0 ]]; then
    said=(); how="Close that. $AGAIN"
    for dir in "${LEFT[@]}"; do
        who="$(users_of "$dir" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')"
        said+=("$dir is still in use${who:+ by: $who}")
        [[ -n "$who" ]] || how="No program was found that uses it. Restart this machine, and then start this script again. Until then your apps are stopped, but nothing was deleted. $BACK"
    done
    stop_here "A library can't be unmounted, so Storage and $PODS_DIR stay." "${said[@]}" "$how"
fi
# A container that isn't Tailarr's has a list of its own, and can still have a library in it.
if [[ "$DO_IT" -eq 1 ]]; then
    said=()
    for host in $(printf '%s\n' $STORAGE_HOSTS $SEEN_HOSTS | sort -u); do
        for list in /proc/[0-9]*/mounts; do
            pid="${list#/proc/}"; pid="${pid%%/*}"
            grep -qsF -- "$host:/" "$list" || continue
            # Its name, when podman knows it: somebody can stop that. Otherwise the program.
            id="$(grep -osE 'libpod-[0-9a-f]{64}' "/proc/$pid/cgroup" | awk 'NR == 1 { print substr($0, 8) }')" || id=""
            who="$([[ -z "$id" ]] || podman ps --no-trunc --format '{{.ID}} {{.Names}}' 2>/dev/null | awk -v id="$id" '$1 == id { print $2 }')" || who=""
            [[ -n "$who" ]] && who="The container $who" || who="$(cat "/proc/$pid/comm" 2>/dev/null) ($pid)"
            [[ "$(printf '%s\n' "${said[@]}")" == *"$who still has a library of $host "* ]] || said+=("$who still has a library of $host open.")
        done
    done
    [[ "${#said[@]}" -eq 0 ]] || stop_here "Another container still uses a library, so Storage and $PODS_DIR stay." \
        "${said[@]}" "Stop that container. $AGAIN"
fi

# Storage writes down everything when it stops. So only now it's certain what waits. If that is
# more than somebody agreed to, it asks again. Until here, all of it can be started again.
have_storage=()
if have_podman; then
    for n in tailarr-storage tailscale-tailarr-storage; do
        if there "$n"; then step podman stop "$n"; have_storage+=("$n"); fi
    done
    all_elsewhere stop storage
fi
stopped_or_stop "${have_apps[@]}" "${have_storage[@]}"
if [[ "$DO_IT" -eq 1 && "$KEEP_DATA" -eq 0 ]]; then
    look_at_libraries
    more=0
    [[ "$LIBS_UNKNOWN" -le "$AGREED_UNKNOWN" ]] || more=1
    for i in "${!LIBS[@]}"; do
        was=0
        for j in "${!AGREED_LIBS[@]}"; do [[ "${AGREED_LIBS[$j]}" != "${LIBS[$i]}" ]] || was="${AGREED_WAITS[$j]}"; done
        if [[ "$was" != "?" ]] && [[ "${WAITS[$i]}" == "?" || "${WAITS[$i]}" -gt "$was" ]]; then more=1; fi
    done
    if [[ "$more" -eq 1 ]]; then
        echo ""
        echo "  MORE IS LOST than it said before. The apps saved the rest of their files:"
        tell_waiting
        ask "Your apps and Storage are stopped, but nothing was deleted." \
            "To upload the files that wait, start only Storage, and give it time:" \
            "  podman start tailscale-tailarr-storage tailarr-storage" "Then start this script again." "$BACK"
    fi
fi
KEPT=()         # what is named at the end
LEFT_HERE=()    # what should be gone, and isn't
for n in "${have_apps[@]}" "${have_storage[@]}"; do
    step podman rm -f "$n"
    [[ "$DO_IT" -eq 0 ]] || ! there "$n" || LEFT_HERE+=("the container $n")
done
all_elsewhere rm; all_elsewhere rm storage
if [[ "$DO_IT" -eq 1 && "${#ELSEWHERE[@]}" -gt 0 ]]; then
    look_elsewhere
    [[ "$ELSEWHERE_UNKNOWN" -eq 0 ]] || LEFT_HERE+=("Tailarr's containers in the storage that $SYS_CONF names: podman doesn't say if they are gone")
    for n in "${ELSEWHERE[@]}"; do LEFT_HERE+=("the container $n, in the storage that $SYS_CONF names"); done
fi
still_there() { [[ "$(printf '%s\n' "${LEFT_HERE[@]}")"$'\n' == *"the container $1"$'\n'* ]]; }
for i in "${!lib_units[@]}"; do
    step rm -f "${lib_units[$i]}"
    step rmdir --ignore-fail-on-non-empty "${lib_dirs[$i]}"
    if [[ "$DO_IT" -eq 1 && -d "${lib_dirs[$i]}" ]]; then
        KEPT+=("${lib_dirs[$i]}: files are in it that were saved while the library wasn't mounted there")
    fi
done
for unit in "${ODD_UNITS[@]}"; do
    KEPT+=("$unit: somebody changed it, so it stays. It mounted a library that is gone now")
done
echo ""

# --- 2. Podman named volumes (DERIVED, and UNCONDITIONAL) -----------------
# Every volume Tailarr owns carries one ownership label, and this asks podman
# which volumes carry it. Two properties, both deliberate:
#
#   DERIVED — no volume name appears here, so a volume introduced by a later
#   release is removed by this same line with no edit to this script.
#
#   UNCONDITIONAL — it does NOT read the manifest. The volume is created by the
#   Go controller, which never writes $PODS_DIR/.manifest.json, and a host
#   upgraded from a release predating the receipt has a manifest that lacks it
#   entirely. Driving the sweep off the receipt therefore left the volume behind
#   on precisely the hosts that already exist, while the dry-run told the
#   operator the host was clean. Running it always is safe: on a host with no
#   such volumes it prints one line and does nothing.
#
# On an older install they live OUTSIDE the data root, so step 6 never reaches them.
echo "[2/6] Podman named volumes ($VOLUME_SELECTOR)"
if have_podman; then
    # ⚠️ CAPTURE THE EXIT CODE. "There are none" and "I could not ask" are
    # different facts and must never print the same way — a locked bolt DB or a
    # broken storage.conf (both plausible right after step 1 tore the containers
    # down) makes `volume ls` fail, and swallowing that reported the host CLEAN
    # while tailarr-recyclarr-state leaked. The read-side code already refuses to
    # collapse these (podvol.List, collect_volumes); the DESTRUCTIVE consumer is
    # the one that must not.
    vol_err="$WORK_TMP/volume-ls.err"
    # ⚠️ `cmd || var=$?` is the one form that gets BOTH of these right:
    #   * the left side of || is exempt from errexit, so a failure is not fatal
    #     (a bare `vols="$(...)"` capture kills the whole script under `set -e`);
    #     A bare capture would abort the uninstall at step 2 with only the step
    #     header printed, leaving the boot wiring, the NFS export and the data
    #     root all in place — strictly worse than the swallow this replaced.
    #   * $? on the right is the LEFT command's status. Inside `if ! cmd; then`
    #     it would instead be the NEGATION's status, i.e. 0 — which reads as
    #     success and re-collapses the failure into "there are none".
    # Both mistakes were made here in turn. Gated by tests/uninstall-volumes.sh
    # §6, which asserts the run still COMPLETES and reaches [6/6].
    vol_rc=0
    vols="$(podman volume ls --filter "$VOLUME_SELECTOR" --format '{{.Name}}' 2>"$vol_err")" || vol_rc=$?
    if [[ "$vol_rc" -ne 0 ]]; then
        echo "  [WARNING] \`podman volume ls\` FAILED (exit $vol_rc) — Tailarr's named"
        echo "            volumes were NOT swept and may still exist on this host."
        if [[ -s "$vol_err" ]]; then
            # A read loop rather than `sed`: one fewer external command in the
            # destructive path, and podman's own reason must reach the operator
            # even on a host where sed is odd.
            while IFS= read -r line; do echo "            $line"; done < "$vol_err"
        fi
        echo "            Re-run this script, or remove them by hand:"
        echo "              podman volume ls --filter $VOLUME_SELECTOR"
        echo "              podman volume rm -f <name>"
        # A partial stdout before the failure is NOT a partial sweep: removing
        # some of them would leave the operator believing the step succeeded.
        UNSWEPT_VOLUMES=1
    elif [[ -z "$vols" ]]; then
        echo "  (no podman volumes carry $VOLUME_SELECTOR)"
    else
        while IFS= read -r vol; do
            [[ -n "$vol" ]] || continue
            if [[ $'\n'"$OWN_VOLUMES"$'\n' != *$'\n'"$vol"$'\n'* ]]; then
                echo "  ($vol wasn't in the list above, so it stays. Start this script again.)"
                UNSWEPT_VOLUMES=1; continue
            fi
            step podman volume rm -f "$vol"
        done <<< "$vols"
        # Did it? Podman can't remove one that something still uses.
        if [[ "$DO_IT" -eq 1 ]]; then
            LEFT_VOLUMES="$(podman volume ls --filter "$VOLUME_SELECTOR" --format '{{.Name}}' 2>/dev/null)" || { LEFT_VOLUMES=""; UNSWEPT_VOLUMES=1; }
        fi
    fi
else
    echo "  (podman not found — named volumes matching $VOLUME_SELECTOR left in place)"
    UNSWEPT_VOLUMES=1
fi
echo ""

# --- 3. Reverse the recorded host mutations -------------------------------
echo "[3/6] Boot wiring + host files"
DONE=$'\n'       # what it had already, and WRITTEN: files that have to be gone at the end
WRITTEN=()
reverse_manifest() {
    # kind SEP target SEP marker SEP installed_by, one entry per line.
    while IFS="$SEP" read -r kind target marker installed_by; do
        [[ "$DONE" != *$'\n'"$kind $target"$'\n'* ]] || continue
        DONE+="$kind $target"$'\n'
        case "$kind" in systemd-unit|systemd-dropin|nfs-export) WRITTEN+=("$target") ;; esac
        case "$kind" in
            systemd-unit)
                step systemctl disable --now "$(basename "$target")"
                step rm -f "$target"; NEED_RELOAD=1 ;;
            systemd-dropin)
                step rm -f "$target"; NEED_RELOAD=1 ;;
            file)
                if [[ "$target" == */start-pods.sh && -e "$target" ]] && ! grep -qsxF "$START_LINE" "$target"; then
                    KEPT+=("$target: Tailarr's line isn't in it, so it stays")
                else
                    step rm -f "$target"; WRITTEN+=("$target")
                fi ;;
            nfs-export)
                step rm -f "$target"; NEED_EXPORTFS=1 ;;
            file-line)
                # Strip only Tailarr's appended line(s) — never remove the
                # shared file, and never a line that is somebody's own.
                #
                # ⚠️ RESTORED. Moving the volume sweep out of this loop deleted
                # this case as collateral: the old sweep body sat immediately
                # above it, and removing the pair left `file-line` falling to the
                # `*)` catch-all. The manifest records one — the appended
                # `network_cmd_options` MTU line — so an uninstall printed
                # "unknown manifest entry" and left Tailarr's line in the SHARED
                # /etc/containers/containers.conf forever, after saying
                # "Uninstall complete."
                mapfile -t mtu < <(mtu_lines "$target")
                if [[ "$marker" == network_cmd_options && "${#mtu[@]}" -gt 0 ]]; then
                    step sed -i --follow-symlinks "$(printf '%sd;' "${mtu[@]%%:*}")" "$target"
                    [[ "$DO_IT" -eq 0 || -z "$(mtu_lines "$target")" ]] || LEFT_HERE+=("Tailarr's line in $target")
                fi ;;
            podman-storage) : ;;    # with podman's storage, in step 6
            podman-volumes)
                # Acknowledged, deliberately NOT acted on here. The volume sweep
                # runs UNCONDITIONALLY in step 2 below, because correctness must
                # not depend on this receipt existing: the volume is created by
                # the Go controller, which never writes the manifest, and a box
                # upgraded from a release that predates this entry has a manifest
                # WITHOUT it. Acting only here left the volume on exactly the
                # boxes that already exist. Kept as a case so the entry does not
                # print as "unknown".
                : ;;
            package)
                if [[ "$installed_by" == "tailarr" && "$PURGE_PACKAGES" -eq 1 ]]; then
                    step apt-get -y remove "$target"
                else
                    echo "  (package '$target' left in place — installed_by=${installed_by:-unknown};" \
                         "remove by hand if nothing else needs it)"
                fi ;;
            data-root) : ;;  # handled in step 5
            *) echo "  (unknown manifest entry '$kind $target' — skipped)" ;;
        esac
    done
}

if command -v jq >/dev/null 2>&1 && [[ -f "$MANIFEST" ]]; then
    echo "  (from the manifest: $MANIFEST)"
    reverse_manifest < <(jq -r \
        ".entries[] | [.kind, .target, (.detail.marker // \"\"), (.detail.installed_by // \"\")] | join(\"$SEP\")" \
        "$MANIFEST")
else
    echo "  (no manifest)"
fi
# Then what Tailarr writes on every machine, whatever the manifest says: up to 0.261.0 it had
# nothing of this on a new installation.
DROP_INS=/etc/systemd/system/tailarr-pods.service.d
ENABLED=/etc/systemd/system/multi-user.target.wants/tailarr-pods.service
reverse_manifest < <(
    for n in "systemd-unit${SEP}/etc/systemd/system/tailarr-pods.service" "systemd-dropin${SEP}$DROP_INS/50-tailarr-mounts.conf" \
            "file${SEP}/root/start-pods.sh" "nfs-export${SEP}/etc/exports.d/tailarr.exports"; do
        [[ ! -e "${n#*"$SEP"}" && ! -L "${n#*"$SEP"}" ]] || echo "$n$SEP$SEP"
    done
    if [[ -n "$(mtu_lines /etc/containers/containers.conf)" ]]; then
        echo "file-line${SEP}/etc/containers/containers.conf${SEP}network_cmd_options${SEP}"
    fi)
if [[ -d "$DROP_INS" ]]; then
    step rmdir --ignore-fail-on-non-empty "$DROP_INS"
    for n in "$DROP_INS"/*; do
        [[ "$DO_IT" -eq 0 || ! -e "$n" || "$n" == */50-tailarr-mounts.conf ]] || { KEPT+=("$DROP_INS: other files are in it"); break; }
    done
fi
WRITTEN+=("$ENABLED")
if [[ "$NEED_RELOAD" -eq 1 ]] && command -v systemctl >/dev/null 2>&1; then
    step systemctl daemon-reload
fi
if [[ "$NEED_EXPORTFS" -eq 1 ]] && command -v exportfs >/dev/null 2>&1; then
    step exportfs -ra
fi
echo ""

# --- 4. Packages ----------------------------------------------------------
echo "[4/6] Packages: only removed with --purge-packages AND when Tailarr"
echo "      recorded that IT installed them (see notes above)."
echo ""

# --- 5. Tailnet (manual — the honest limit) -------------------------------
echo "[5/6] Tailscale"
if [[ "$KEEP_DATA" -eq 1 ]]; then
echo "  Leave Tailarr's devices (their tags start with tag:tailarr), its part of your rules and"
echo "  its client there. The apps that you keep have the keys of these devices, and need them"
echo "  when you install Tailarr again."
else
echo "  Tailarr's devices (their tags start with tag:tailarr) and its part of your"
echo "  rules stay in Tailscale. Delete both there, also when you want to install"
echo "  Tailarr on this tailnet again. Its part of the rules is what's between"
echo "  // >>> tailarr-managed  and  // <<< tailarr-managed, three times."
echo "  If one of your own rules names something you delete, take it out there, too."
echo "  If this machine is one of the devices, deleting it ends its Tailscale connection."
echo "  Then revoke Tailarr's client under Trust credentials."
fi
echo ""

# Podman leaves a helper (conmon) behind for each command that ran in a container. After 300
# seconds that starts podman once more for the storage it knows, which makes the folder again.
# Somebody's own podman has such helpers, too: Tailarr's have this storage as a whole argument.
find_helpers() {  # -> HELPERS
    local dir name args i
    HELPERS=()
    for dir in /proc/[0-9]*; do
        name=""; { read -r name < "$dir/comm"; } 2>/dev/null || true
        [[ "$name" == conmon ]] || continue
        args=(); { mapfile -d '' -t args < "$dir/cmdline"; } 2>/dev/null || true
        for i in "${!args[@]}"; do
            [[ "${args[$i]}" == --exit-command-arg ]] || continue
            case "${args[$((i + 1))]:-}" in "$PODS_DIR/storage"|"$PODS_REAL/storage") HELPERS+=("${dir##*/}"); break ;; esac
        done
    done
}
end_helpers() {  # -> "why" says it when one is left
    local try
    for try in 1 2 3 4 5; do
        find_helpers
        [[ "${#HELPERS[@]}" -gt 0 ]] || return 0
        step kill -9 "${HELPERS[@]}"        # on any other signal they do it at once
        sleep 1
    done
    find_helpers
    [[ "${#HELPERS[@]}" -eq 0 ]] || why="helpers of podman still run, and would make its storage again: ${HELPERS[*]}"
}

# --- 6. What Tailarr made in the data root ----------------------------------
# One by one, and never the folder itself with all that is in it. The notes go last: they say
# which of the folders are shared, also when this is interrupted and started again.
echo "[6/6] Data root"
STORE_KEPT="$KEEP_DATA"
if [[ "$KEEP_DATA" -eq 1 ]]; then
    echo "  --keep-data: leaving $PODS_DIR in place."
elif [[ -d "$PODS_DIR" ]]; then
    if ! read_mounts; then
        stop_here "$CANT_SAY" "So $PODS_DIR stays. Start this script again."
    fi
    sort_data_root
    for entry in "${OTHERS[@]}"; do
        [[ " ${lib_dirs[*]} " == *" ${entry%%"$SEP"*} "* ]] || KEPT+=("${entry%%"$SEP"*}: ${entry#*"$SEP"}")
    done
    # One file system: whatever else is mounted somewhere below stays.
    # And only what somebody was asked about.
    for entry in "${APPS[@]}"; do
        if still_there "${entry##*/}" || still_there "tailscale-${entry##*/}"; then
            KEPT+=("$entry: its container is still there")
        elif [[ "$TOLD" == *$'\n'"$entry"$'\n'* ]]; then
            step rm -rf --one-file-system "$entry"; WRITTEN+=("$entry")
        else
            LEFT_HERE+=("$entry: it wasn't there before")
        fi
    done
    parts=0         # is something of podman's storage left?
    if [[ "$OUR_STORE" -eq 1 && -d "$PODS_DIR/storage" ]]; then
        why="$(store_stays)"
        [[ "$STORE_TOLD" -eq 1 || -n "$why" ]] || why="podman didn't say before what is in it. Start this script again"
        if [[ -z "$why" && "$DO_IT" -eq 1 ]]; then
            have="$(podman ps -a --format '{{.Names}}' 2>/dev/null)" || have="podman doesn't say which"
            [[ -z "$have" ]] || why="containers are still in it: $(echo $have)"
        fi
        [[ -n "$why" || "$DO_IT" -eq 0 ]] || end_helpers
        # Podman mounts this one onto itself.
        if [[ -z "$why" ]] && mounted_in "$PODS_DIR/storage/overlay"; then
            step umount "$PODS_DIR/storage/overlay"
        fi
        read_mounts || why="nobody can say what is mounted in it"
        if [[ -z "$why" && "$DO_IT" -eq 1 ]] && mounted_in "$PODS_DIR/storage"; then why="something is mounted in it"; fi
        if [[ -n "$why" ]]; then
            parts=1
            case "$DO_IT$why" in
                0*|*"aren't Tailarr's"*) KEPT+=("$PODS_DIR/storage: $why") ;;
                *) LEFT_HERE+=("$PODS_DIR/storage: $why") ;;
            esac
        else
            for entry in "$PODS_DIR"/storage/* "$PODS_DIR"/storage/.[!.]*; do
                [[ -e "$entry" || -L "$entry" ]] || continue
                if [[ "$STORE_PARTS" == *[[:space:]]"${entry##*/}"[[:space:]]* ]]; then
                    step rm -rf --one-file-system "$entry"
                    if [[ "$DO_IT" -eq 1 ]] && [[ -e "$entry" || -L "$entry" ]]; then LEFT_HERE+=("$entry"); parts=1; fi
                else
                    KEPT+=("$entry: podman didn't make it"); STORE_KEPT=1
                fi
            done
            step rmdir --ignore-fail-on-non-empty "$PODS_DIR/storage"
            if [[ "$DO_IT" -eq 1 && "$parts" -eq 0 && "$STORE_KEPT" -eq 0 && -d "$PODS_DIR/storage" ]]; then LEFT_HERE+=("$PODS_DIR/storage"); parts=1; fi
        fi
    fi
    # Podman, and this script when it is started again, find what is left by this.
    if [[ "$parts" -eq 1 ]]; then
        STORE_KEPT=1
    elif [[ "$OUR_STORE" -eq 1 && -e "$PODS_DIR/storage.conf" ]]; then
        step rm -f "$PODS_DIR/storage.conf"; WRITTEN+=("$PODS_DIR/storage.conf")
    fi
    # Podman finds its storage by this. It goes with it, and only as Tailarr wrote it.
    if [[ "$OUR_CONF" -eq 1 && "$STORE_KEPT" -eq 0 ]]; then step rm -f "$SYS_CONF"; WRITTEN+=("$SYS_CONF"); fi
    told=()
    for entry in "${STATES[@]}"; do
        if [[ "$TOLD" == *$'\n'"$entry"$'\n'* || "${entry##*/}" == tailarr-job-* ]]; then told+=("$entry")
        else LEFT_HERE+=("$entry: it wasn't there before"); fi
    done
    [[ "${#told[@]}" -eq 0 ]] || { step rm -rf --one-file-system "${told[@]}"; WRITTEN+=("${told[@]}"); }
    # A folder like /srv belongs to the system, also when it is empty now.
    if [[ "${PODS_DIR%/}" == /*/* && "${#KEPT[@]}" -eq 0 ]]; then
        step rmdir --ignore-fail-on-non-empty "$PODS_DIR"
    fi
else
    echo "  ($PODS_DIR already gone)"
    if [[ "$OUR_CONF" -eq 1 ]]; then step rm -f "$SYS_CONF"; WRITTEN+=("$SYS_CONF"); fi
fi
if [[ "$OUR_CONF" -eq 1 && "$STORE_KEPT" -eq 1 ]]; then
    KEPT+=("$SYS_CONF: it says where podman's storage is, and that stays")
elif [[ "$OUR_CONF" -eq 0 ]] && grep -qsF "$PODS_DIR/storage" "$SYS_CONF"; then
    KEPT+=("$SYS_CONF: somebody changed it, so it stays. It points podman to $PODS_DIR/storage")
fi
[[ ! -e /etc/tailarr/host-enrollment.json ]] ||
    KEPT+=("/etc/tailarr/host-enrollment.json: it says that Tailarr connected this machine to Tailscale. Delete it when you end that")
[[ ! -e /var/log/podman-api.log ]] || KEPT+=("/var/log/podman-api.log: the log of podman's service")
# Is all of it gone?
if [[ "$DO_IT" -eq 1 ]]; then
    if [[ "$OUR_STORE" -eq 1 && "$STORE_KEPT" -eq 0 ]]; then    # a helper would make it again
        why=""; end_helpers
        [[ -z "$why" ]] || LEFT_HERE+=("$why")
        WRITTEN+=("$PODS_DIR/storage")
    fi
    for entry in "${WRITTEN[@]}" "${lib_units[@]}"; do
        [[ ! -e "$entry" && ! -L "$entry" ]] || LEFT_HERE+=("$entry")
    done
    # A volume in podman's storage went with that.
    if [[ "$OUR_STORE" -eq 0 || -d "$PODS_DIR/storage" ]]; then
        for n in $LEFT_VOLUMES; do LEFT_HERE+=("the podman volume $n"); done
    fi
    [[ "$UNSWEPT_VOLUMES" -eq 0 ]] || LEFT_HERE+=("Tailarr's volumes in podman: nobody could look (see [2/6] above)")
fi
echo ""

if [[ "${#KEPT[@]}" -gt 0 ]]; then
    echo "These stay:"
    printf '  * %s\n' "${KEPT[@]}"
    echo ""
fi
if [[ "$UNSWEPT_VOLUMES" -eq 1 ]]; then
    echo "⚠️  Podman named volumes were NOT verified as removed (see [2/6] above)."
    echo "    Step 6 did not remove them, either."
    echo ""
fi
if [[ "${#LEFT_HERE[@]}" -gt 0 ]]; then
    echo "=== NOT complete. These should be gone, and are still there: ==="
    printf '  * %s\n' "${LEFT_HERE[@]}"
    echo "    Start this script again, or remove them yourself."
    exit 1
elif [[ "$DO_IT" -eq 1 ]]; then
    echo "=== Uninstall complete. ==="
else
    how="This does it"
    if [[ "$KEEP_DATA" -eq 1 ]]; then how+=", and keeps the files in $PODS_DIR"
    elif [[ "$LOSES" -eq 1 ]]; then how+=", and deletes the data"; fi
    [[ "$LOSES" -eq 0 ]] || how+=". It asks before it starts"
    echo "=== Dry run only — nothing changed. $how: ==="
    the_command "$KEEP_DATA" 1
    if [[ "$KEEP_DATA" -eq 0 && "$LOSES" -eq 1 ]]; then
        echo "=== And this does it, but keeps the files in $PODS_DIR: ==="
        the_command 1 1
    fi
fi
}
# ⚠️ Not in main: in a function, bash answers this with a word of its own ("environment", "main").
# Behind bash -c "…", bash takes the first word as the name of the script, so it isn't in "$@".
FROM_FILE=0         # can it be started again from the same file?
if [[ -z "${BASH_SOURCE[0]:-}" ]]; then
    case "$0" in bash|-bash|*/bash|sh|-sh|*/sh|--|_) ;; *) set -- "$0" "$@" ;; esac
elif [[ -f "$0" && "$0" != /dev/* ]]; then FROM_FILE=1; fi      # not with bash <(curl …)
main "$#" "$@"
