#!/bin/bash
set -euo pipefail

# All of it is one function, and the last line starts that. So nothing happens before bash has read
# everything: a download that broke off does nothing, and a word inside the quotes of bash -c "…" is
# one more word for main.
main() {
# It has no options. One that goes unnoticed would install where somebody only wanted to look.
if [[ "$#" -gt 0 ]]; then
    echo "[ERROR] The installer has no options, and doesn't know this: '$*'. Nothing was changed." >&2; exit 2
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
# Its own, and those of bootstrap-tailarr.sh, which would stop only when half of it is done.
settings_like TAILARR_
for name in TS_API_CLIENT_ID TS_API_CLIENT_SECRET PODS_DIR PUBLIC_PORT HOMEPOD_IMAGE WAIT; do setting "$name"; done

echo "[INFO] Installing and launching Tailarr..."

# The engine scripts below are only needed to bootstrap the controller — the
# published image already carries its own copies at /app, and nothing on the
# host reads them after install. Stage them in a throwaway temp dir (never the
# invocation directory or $HOME, which is how earlier installs littered
# scripts across people's home folders) and delete it on exit, so a finished
# install leaves nothing behind but $PODS_DIR and the boot units.
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/tailarr-install.XXXXXX")"
trap 'rm -rf "$WORKDIR"' EXIT
cd "$WORKDIR"
REPO_BASE_URL="https://raw.githubusercontent.com/scs32/tailarr-server/main"

# The whole install must run as root, not just the package steps: the
# bootstrap manages the SYSTEM podman API socket (/run/podman, root-owned
# — sudo-ing apt alone gets you a Permission denied there minutes in),
# writes /root/start-pods.sh, and installs systemd boot units. We don't
# sudo-elevate ourselves; a clean re-run as root is simpler.
if [[ "$(id -u)" -ne 0 ]]; then
    echo "[ERROR] Tailarr must be installed as root (the controller drives the system podman socket and installs boot units)." >&2
    echo "        Re-run the whole command under sudo:" >&2
    echo "          sudo bash -c \"\$(curl -fsSL $REPO_BASE_URL/install.sh)\"" >&2
    echo "        (plain sudo, NOT 'sudo -i' — -i re-quotes the inline script and silently runs nothing)" >&2
    exit 1
fi

# --- Preflight: fail on anything checkable BEFORE touching the system -------
# The principle: every requirement that can be verified up front, is. Nothing
# below installs or modifies anything; a failure here leaves the host clean.
fail() { echo "[ERROR] $*" >&2; exit 1; }
warn() { echo "[WARN] $*"; }

# --- The Tailscale prep the installer can't do for you --------------------
# Three things must exist in the Tailscale admin console before Tailarr can
# install: the access policy (a.k.a. the ACL / policy file — the thing
# everyone loses), MagicDNS + HTTPS Certificates, and the OAuth client. The
# admin URLs and a printer for the canonical policy live here so BOTH the
# up-front walkthrough and the later preflight failures can point at (and
# hand you) exactly the right thing.
ADMIN_ACLS="https://console.tailscale.com/admin/acls"
ADMIN_DNS="https://console.tailscale.com/admin/dns"
ADMIN_OAUTH="https://console.tailscale.com/admin/settings/trust-credentials"
TAILSCALE_START="https://login.tailscale.com/start"
# The starting policy has ONE source of truth — docs/tailnet-policy.hujson in
# the repo. Fetch + print it so nobody has to hunt for "the ACL"; fall back to
# the web copy if the fetch fails (egress to raw.githubusercontent.com is a
# preflight requirement, so this normally succeeds).
POLICY_URL="$REPO_BASE_URL/docs/tailnet-policy.hujson"
POLICY_WEB_URL="https://github.com/scs32/tailarr-server/blob/main/docs/tailnet-policy.hujson"
print_policy() {
    local body rule="------------------------------------------------------------------------"
    if body="$(curl -fsSL --max-time 15 "$POLICY_URL" 2>/dev/null)" && [[ -n "$body" ]]; then
        printf '%s\n%s\n%s\n' "$rule" "$body" "$rule"
    else
        echo "  (couldn't fetch it just now — copy it from $POLICY_WEB_URL)"
    fi
}
# For a tailnet that already has rules, only the two names out of that same
# file: Tailscale offers a tag for the OAuth client only when it's in there.
print_tags() {
    local body
    body="$(curl -fsSL --max-time 15 "$POLICY_URL" 2>/dev/null \
        | sed -n '/>>> tailarr-managed:tagowners/,/<<< tailarr-managed:tagowners/p' \
        | grep 'tailarr-managed\|^ *"tag:')" || body=""
    if [[ -z "$body" ]]; then
        echo "   (couldn't fetch the lines just now. They're the part from \">>> tailarr-managed:tagowners\""
        echo "   to \"<<< tailarr-managed:tagowners\" in $POLICY_WEB_URL)"
        return
    fi
    cat <<EOF
   Look for a line that says  "tagOwners": {  without // in front of it.
   If there is one, paste this right below it:

$body

   If there isn't, paste this right below the first  {  in the file:

    "tagOwners": {
$body
    },

   Leave everything else as it is, and save. These are only names for
   Tailarr's own devices. They don't let anyone connect to anything.
EOF
}

# A first install needs three things done in Tailscale before it can start.
# Rather than fail a preflight ten seconds later, walk through them. Many people
# already have a tailnet with their own devices and rules in it, so ask first
# which one to use. The two ways are equally good, and each one is explained
# without the other's steps (#1236).
guided_tailscale_setup() {
    local way
    cat <<EOF

============================ Tailscale =============================
Tailarr puts your apps on a tailnet. That's a private Tailscale network
that your devices are in, so they reach your apps from anywhere.

  1  Use the tailnet you have
     Your devices are in it already, and your rules stay as they are.
     Tailarr shows you what it wants to add, and asks first. If you invite
     people, you may have to change one of your rules. Tailarr shows you which.

  2  Make a new one just for Tailarr
     It's free, and nothing else is in it. Each device that should reach
     your apps signs in there. A device uses one tailnet at a time.

  3  Skip this. I've done it before and have the client ID and secret.

EOF
    while true; do
        read -rp "Which one? (1, 2 or 3) " way
        case "$way" in 1|2) break ;; 3) echo ""; return ;; esac
    done
    if [[ "$way" == 1 ]]; then
        cat <<EOF

-- Step 1 of 3: add two names to your rules ------------------------------------
   Open:  $ADMIN_ACLS
   Choose JSON editor at the top. If tag:tailarr-ctrl isn't in there yet:
EOF
        print_tags
        echo ""
        read -rp "   Press Enter once you've saved it... " _
    else
        cat <<EOF

-- Step 1 of 3: make the tailnet and give it rules -----------------------------
   Sign up with an account that you don't use for Tailscale yet:
     $TAILSCALE_START
   Then open:  $ADMIN_ACLS
   Check at the top that it's the new tailnet, because this replaces all of
   its rules. Choose JSON editor, and replace the ENTIRE file with this:
EOF
        echo ""
        print_policy
        echo ""
        read -rp "   Press Enter once you've saved it... " _
    fi
    cat <<EOF

-- Step 2 of 3: turn on addresses for your apps --------------------------------
   Open:  $ADMIN_DNS
   Turn on both, if they aren't on yet:
     - MagicDNS             gives each app its own address
     - HTTPS Certificates   browsers trust these addresses then. The
                            installer can't check this one.
EOF
    read -rp "   Press Enter once both are on... " _
    cat <<EOF

-- Step 3 of 3: let Tailarr into your tailnet ----------------------------------
   Tailarr needs its own way in. Tailscale calls it an OAuth client.
   With it, Tailarr can:
     - make keys for new devices: its apps, and the people you invite
     - see all devices in the tailnet, change their tags, and remove them
     - read and change all of your Tailscale rules
   Tailscale has no setting that limits this to Tailarr's own part. Tailarr
   limits itself: it changes only its own devices and the ones you add to a
   person, and in your rules only the lines between its own markers.
   It's stored on this server. You can revoke it in Tailscale at any time.

   Open:  $ADMIN_OAUTH
     - Choose Credential, then OAuth
     - Turn on Write for:  Devices (Core), Auth Keys, Policy File
       If it asks for Posture Attributes, turn that on, too: Policy File
       needs it.
     - When it asks for a tag, choose  tag:tailarr-ctrl
       If it isn't in the list, the lines from step 1 aren't saved yet.
   Copy the client ID and the secret. Tailscale shows the secret only once.
EOF
    read -rp "   Press Enter when you have both... " _
    echo ""
}

echo "[CHECK] Host preflight..."

# OS: the auto-install path is Debian-family only. A host that already has
# podman gets a pass regardless of distro.
if [[ ! -f /etc/debian_version ]] && ! command -v podman >/dev/null 2>&1; then
    fail "Unsupported OS: not Debian-family and podman is not installed. Install podman manually, then re-run."
fi

# Architecture: the controller image is published for amd64 + arm64 only.
ARCH="$(uname -m)"
case "$ARCH" in
    x86_64|aarch64|arm64) : ;;
    *) fail "Unsupported architecture '$ARCH' — the Tailarr controller image ships for amd64 and arm64 only." ;;
esac

# Disk: podman's image/container storage lives under /var/lib/containers.
# The controller + tailscale images alone want a few GB; pods want more.
DISK_AVAIL_KB="$(df -Pk /var/lib 2>/dev/null | awk 'NR==2 {print $4}')"
if [[ -n "$DISK_AVAIL_KB" ]]; then
    if (( DISK_AVAIL_KB < 3 * 1024 * 1024 )); then
        fail "Only $(( DISK_AVAIL_KB / 1024 / 1024 ))GB free on the filesystem holding /var/lib (podman storage). Tailarr needs at least 3GB free to install, and pods will want more."
    elif (( DISK_AVAIL_KB < 10 * 1024 * 1024 )); then
        warn "Only $(( DISK_AVAIL_KB / 1024 / 1024 ))GB free on the filesystem holding /var/lib. The install fits, but service images and downloads fill disks fast — consider growing it."
    fi
fi

# Memory: the controller + sidecars run fine small, but sub-1GB hosts swap
# themselves to death once a couple of services join.
MEM_TOTAL_KB="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null)"
if [[ -n "$MEM_TOTAL_KB" ]] && (( MEM_TOTAL_KB < 1000000 )); then
    warn "This host has less than 1GB of RAM. The controller will run, but real services will struggle."
fi

# Boot persistence: without systemd the bootstrap skips the boot unit — pods
# must be started after a host reboot by whatever supervises this environment.
if [[ ! -d /run/systemd/system ]]; then
    warn "No systemd detected: pods will not auto-start at boot (run /root/start-pods.sh after a restart). Inside an apple/container guest this is expected."
fi

# Egress: every network dependency of the install, checked by name so a
# failure says exactly which one is blocked. Any HTTP response counts —
# we only care that TLS + routing work.
for host in raw.githubusercontent.com ghcr.io api.tailscale.com login.tailscale.com; do
    curl -sI --max-time 10 "https://$host/" >/dev/null 2>&1 \
        || fail "Cannot reach https://$host — the install needs it (check DNS, egress firewall, and the system clock: a badly wrong clock breaks TLS)."
done

# Clock skew: OAuth and cert issuance tolerate small drift; big drift causes
# confusing failures much later. Compare against tailscale's Date header.
REMOTE_DATE="$(curl -sI --max-time 10 https://api.tailscale.com/ 2>/dev/null | tr -d '\r' | sed -n 's/^[Dd]ate: //p')"
if [[ -n "$REMOTE_DATE" ]]; then
    REMOTE_EPOCH="$(date -d "$REMOTE_DATE" +%s 2>/dev/null || true)"
    if [[ -n "$REMOTE_EPOCH" ]]; then
        SKEW=$(( $(date -u +%s) - REMOTE_EPOCH )); SKEW=${SKEW#-}
        if (( SKEW > 120 )); then
            warn "System clock is ${SKEW}s off from api.tailscale.com — fix it (e.g. 'timedatectl set-ntp true') or expect TLS/auth weirdness."
        fi
    fi
fi

echo "[OK] Host preflight passed."

# The web controller is the only interface: it enrolls as its own tailnet
# node and manages the tailnet through ONE Tailscale OAuth client (see the
# README's "Tailscale credential" section — client tagged tag:tailarr-ctrl
# with auth_keys/devices/policy_file write scopes).
# On a second run the server is in its tailnet already, so there's no choice left.
EXISTING_STATE="${HOME:-/root}/Pods/tailarr/tailscale/tailscaled.state"
# Collected interactively when possible — the "$(curl ...)" install pattern
# leaves stdin on the terminal — so nobody has to paste secrets into the
# middle of a one-liner (or leave them in shell history). Env vars still
# win when set (automation, install-mac.sh forwarding into the guest).
prompt_credential() {
    while [[ -z "${TS_API_CLIENT_ID:-}" ]]; do
        read -rp "Tailscale OAuth client ID: " TS_API_CLIENT_ID
        TS_API_CLIENT_ID="${TS_API_CLIENT_ID//[[:space:]]/}"
        if [[ "$TS_API_CLIENT_ID" == tskey-client-* ]]; then
            echo "  That looks like the client SECRET — the ID is the short string shown above it."
            TS_API_CLIENT_ID=""
        fi
    done
    while [[ -z "${TS_API_CLIENT_SECRET:-}" ]]; do
        read -rsp "Tailscale OAuth client secret (hidden): " TS_API_CLIENT_SECRET
        echo ""
        TS_API_CLIENT_SECRET="${TS_API_CLIENT_SECRET//[[:space:]]/}"
        if [[ -n "$TS_API_CLIENT_SECRET" && "$TS_API_CLIENT_SECRET" != tskey-client-* ]]; then
            echo "  [WARN] Secrets normally start with 'tskey-client-' — continuing anyway."
        fi
    done
}

# The server's name = its tailnet hostname (and the URL you'll visit:
# https://<name>.<tailnet>.ts.net). Defaults to "tailarr". Ask interactively so
# nobody has to know the env var; TAILARR_HOSTNAME (env) still wins for
# automation. Only the tailnet hostname changes — the controller container is
# always "tailarr". Changing it also sidesteps the per-hostname Let's Encrypt
# cert limit (5 / exact hostname / 168h) across repeated rebuilds.
prompt_hostname() {
    [[ -n "${TAILARR_HOSTNAME:-}" ]] && return            # env override wins
    if [[ ! -t 0 ]]; then TAILARR_HOSTNAME="tailarr"; return; fi
    local name
    while true; do
        read -rp "Server name (its tailnet hostname + URL) [tailarr]: " name
        name="${name//[[:space:]]/}"
        [[ -z "$name" ]] && name="tailarr"
        if [[ "$name" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
            TAILARR_HOSTNAME="$name"
            echo "  Server will be at https://${name}.<your-tailnet>.ts.net"
            return
        fi
        echo "  Use 1-63 chars: lowercase letters, digits, and hyphens (not at the ends)."
    done
}

# Exchange the client for an access token — the definitive credential check,
# run BEFORE anything installs. Sets TS_OAUTH_TOKEN on success. Returns 1 on
# a rejected credential, 2 when the API itself couldn't be reached.
TS_OAUTH_TOKEN=""
mint_oauth_token() {
    local resp
    resp="$(curl -s --max-time 20 \
        -d "client_id=${TS_API_CLIENT_ID}" \
        -d "client_secret=${TS_API_CLIENT_SECRET}" \
        "https://api.tailscale.com/api/v2/oauth/token")" || return 2
    TS_OAUTH_TOKEN="$(printf '%s' "$resp" | sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    [[ -n "$TS_OAUTH_TOKEN" ]]
}

if [[ -z "${TS_API_CLIENT_ID:-}" || -z "${TS_API_CLIENT_SECRET:-}" ]]; then
    if [[ ! -t 0 ]]; then
        echo "[ERROR] A Tailscale OAuth client is required. Run interactively, or pass it via env:"
        echo ""
        echo "  sudo env TS_API_CLIENT_ID=... TS_API_CLIENT_SECRET=... bash -c \"\$(curl -fsSL $REPO_BASE_URL/install.sh)\""
        echo ""
        echo "It works with the tailnet you have and with a new one just for Tailarr. The"
        echo "steps for both are under 'Tailscale' here:"
        echo "https://github.com/scs32/tailarr-server#tailscale"
        exit 1
    fi
    # Opt out of the walkthrough entirely with TAILARR_SKIP_SETUP_GUIDE=1.
    if [[ -f "$EXISTING_STATE" ]]; then
        echo ""
        echo "Tailarr is on this server already and stays in its tailnet. Have its client ID"
        echo "and secret ready."
        echo ""
    elif [[ "${TAILARR_SKIP_SETUP_GUIDE:-}" != "1" ]]; then
        guided_tailscale_setup
    fi
    prompt_credential
fi

# Validate the credential live. Interactively, a rejected credential
# re-prompts instead of failing ten minutes into the install.
echo "[CHECK] Validating the OAuth client against api.tailscale.com..."
while true; do
    if mint_oauth_token; then
        echo "[OK] OAuth client accepted."
        break
    elif [[ $? -eq 2 ]]; then
        fail "Could not reach https://api.tailscale.com to validate the credential (it was reachable moments ago — transient network trouble?)."
    fi
    if [[ -t 0 ]]; then
        echo "[WARN] Tailscale rejected this client ID + secret. Re-check both (a revoked client fails the same way) and try again."
        TS_API_CLIENT_ID="" TS_API_CLIENT_SECRET=""
        prompt_credential
    else
        fail "Tailscale rejected the OAuth client ID + secret (revoked, mistyped, or from a different tailnet's account)."
    fi
done

# Probe each API scope the controller depends on, so a mis-scoped client is
# named precisely now instead of failing obscurely mid-bootstrap. The client
# needs WRITE on all three; these reads prove the scope is present at all.
api_status() {  # api_status <path> <bodyfile>
    curl -s --max-time 20 -o "$2" -w '%{http_code}' \
        -H "Authorization: Bearer $TS_OAUTH_TOKEN" \
        "https://api.tailscale.com/api/v2/$1" 2>/dev/null || echo 000
}
PREFLIGHT_TMP="$(mktemp -d)"
trap 'rm -rf "$WORKDIR" "$PREFLIGHT_TMP"' EXIT     # it replaces the first one

echo "[CHECK] What this client may do in Tailscale..."
for probe in "tailnet/-/keys:Auth Keys:auth_keys" \
             "tailnet/-/devices?fields=default:Devices:devices" \
             "tailnet/-/acl:Policy File:policy_file"; do
    path="${probe%%:*}"; rest="${probe#*:}"
    label="${rest%%:*}"; scope="${rest##*:}"
    body="$PREFLIGHT_TMP/${scope}.json"
    code="$(api_status "$path" "$body")"
    case "$code" in
        200) : ;;
        401|403) fail "This client can't read '$label' (Tailscale said $code). Make a new one at $ADMIN_OAUTH, with Write for Devices (Core), Auth Keys and Policy File, and the tag tag:tailarr-ctrl." ;;
        *) fail "Tailscale didn't show '$label' (it said $code). Try again. If it stays like that, look at https://status.tailscale.com." ;;
    esac
done
echo "[OK] The client can read all three. Whether it may also write shows when Tailarr adds its part."

# The rules must already have the two names, between their markers: Tailscale
# rejects any write with a tag that isn't declared, and without the markers
# Tailarr would add the names a second time.
echo "[CHECK] Looking for Tailarr's two names in your Tailscale rules..."
ACL_BODY="$PREFLIGHT_TMP/policy_file.json"
seed_tags_present() {  # <aclfile> — both seed tags declared?
    grep -q '"tag:tailarr-ctrl"' "$1" && grep -q '"tag:tailarr"' "$1"
}
looked=""
while ! seed_tags_present "$ACL_BODY" || ! grep -q "tailarr-managed:tagowners" "$ACL_BODY"; do
    if seed_tags_present "$ACL_BODY"; then
        echo "[ERROR] Your Tailscale rules have Tailarr's two names, but not the lines above and" >&2
        echo "        below them that start with //. Delete the two names, and paste all four." >&2
    else
        echo "[ERROR] Your Tailscale rules don't have Tailarr's two names yet" >&2
        echo "        (tag:tailarr-ctrl and tag:tailarr)." >&2
        [[ -z "$looked" ]] \
            || echo "        If you do see them there, the client belongs to another tailnet." >&2
    fi
    echo "   Open:  $ADMIN_ACLS" >&2
    echo "   Choose JSON editor at the top." >&2
    print_tags >&2
    if [[ -t 0 ]]; then
        read -rp "   Press Enter once you've saved it, to look again... " _
        looked=1
        api_status "tailnet/-/acl" "$ACL_BODY" >/dev/null
    else
        fail "Add the lines above at $ADMIN_ACLS, then re-run."
    fi
done
echo "[OK] The two names are there."

# MagicDNS is required for ts.net hostnames and HTTPS certs. New tailnets
# have it on by default, so a 'false' here usually means an old tailnet.
DNS_BODY="$PREFLIGHT_TMP/dns.json"
DNS_CODE="$(api_status "tailnet/-/dns/preferences" "$DNS_BODY")"
if [[ "$DNS_CODE" == "200" ]]; then
    while grep -q '"magicDNS"[[:space:]]*:[[:space:]]*false' "$DNS_BODY"; do
        echo "[ERROR] MagicDNS is disabled on this tailnet — Tailarr's hostnames and" >&2
        echo "        HTTPS depend on it. Enable it (and HTTPS Certificates while" >&2
        echo "        you're on that page) at $ADMIN_DNS." >&2
        if [[ -t 0 ]]; then
            read -rp "   Press Enter after enabling MagicDNS and I'll re-check... " _
            DNS_CODE="$(api_status "tailnet/-/dns/preferences" "$DNS_BODY")"
            [[ "$DNS_CODE" == "200" ]] || { warn "Couldn't re-read DNS preferences (HTTP $DNS_CODE) — continuing."; break; }
        else
            fail "Enable MagicDNS at $ADMIN_DNS, then re-run."
        fi
    done
    echo "[OK] MagicDNS is enabled."
else
    warn "Could not read the tailnet's DNS preferences (HTTP $DNS_CODE) — skipping the MagicDNS check."
fi

# HTTPS Certificates has no public API to read — the one prerequisite we
# cannot verify. Say so instead of pretending.
echo "[NOTE] One thing this script CANNOT check: 'HTTPS Certificates' must be"
echo "       enabled in the admin console (DNS tab, $ADMIN_DNS). If pod HTTPS"
echo "       fails later, check there first."

# Existing controller identity: the bootstrap silently reuses it. Fine for a
# re-run on the SAME tailnet; wrong-and-confusing if this credential belongs
# to a different one.
if [[ -f "$EXISTING_STATE" ]]; then
    warn "Existing controller identity found ($EXISTING_STATE) — the bootstrap will REUSE it. If this OAuth client belongs to a DIFFERENT tailnet than that identity, abort and remove ${HOME:-/root}/Pods first."
    if [[ -t 0 ]]; then
        read -rp "Press Enter to continue reusing it, or Ctrl-C to abort. "
    fi
fi

# Name the server (its tailnet hostname + URL). Last interactive question
# before the download.
prompt_hostname
if [[ -t 0 && ! -f "$EXISTING_STATE" ]]; then
    echo "  One more question comes after the download."
fi

# --- Check and install podman ---
echo "[CHECK] Looking for podman..."
if ! command -v podman >/dev/null 2>&1; then
  echo "[WARN] podman not found. Attempting to install..."

  if [[ -f /etc/debian_version ]]; then
    apt update
    apt install -y podman
    echo "[OK] podman successfully installed."
  else
    echo "[ERROR] Unsupported OS for auto-install of podman. Please install it manually."
    exit 1
  fi
else
  echo "[OK] podman is already installed."
fi

# --- Check and install jq ---
echo "[CHECK] Looking for jq..."
if ! command -v jq >/dev/null 2>&1; then
  echo "[WARN] jq not found. Attempting to install..."

  if [[ -f /etc/debian_version ]]; then
    apt update
    apt install -y jq
    echo "[OK] jq successfully installed."
  else
    echo "[ERROR] Unsupported OS for auto-install of jq. Please install it manually."
    exit 1
  fi
else
  echo "[OK] jq is already installed."
fi

# --- Check and install nfs-common ---
# A library on this server is opened through it. There are no libraries on a Mac.
if ! grep -q 'init=/sbin/vminitd' /proc/cmdline 2>/dev/null; then
  echo "[CHECK] Looking for mount.nfs4..."
  if ! command -v mount.nfs4 >/dev/null 2>&1 && [[ ! -x /sbin/mount.nfs4 ]]; then
    echo "[WARN] mount.nfs4 not found. Attempting to install nfs-common..."

    if [[ -f /etc/debian_version ]]; then
      has_rpcbind() { command -v rpcbind >/dev/null 2>&1 || [[ -x /sbin/rpcbind ]]; }
      RPCBIND_BEFORE=""
      if has_rpcbind; then RPCBIND_BEFORE=1; fi
      apt update
      apt install -y nfs-common
      echo "[OK] nfs-common successfully installed."
      # It brings rpcbind, which listens on port 111 on every network. Tailarr uses NFS 4.1 and
      # doesn't need it. One that was here before belongs to somebody else.
      if [[ -z "$RPCBIND_BEFORE" ]] && has_rpcbind; then
        if systemctl disable --now rpcbind.socket rpcbind.service; then
          echo "[OK] rpcbind came with it. Tailarr doesn't need it, so it's switched off."
        else
          echo "[WARN] rpcbind came with it, and couldn't be switched off. Tailarr doesn't need it."
        fi
      fi
    else
      echo "[ERROR] Unsupported OS for auto-install of mount.nfs4. Please install it manually (often the package nfs-utils)."
      exit 1
    fi
  else
    echo "[OK] mount.nfs4 is already installed."
  fi
fi

# --- Download the engine + bootstrap ---
FILES=(
    # Service database
    "homelab.js"

    # Deployment engine (the controller renders pods through these)
    "create.sh"
    "error-handler.sh"
    "logging-utils.sh"
    "parse-service-config.sh"
    "setup-service-env.sh"
    "generate-scripts.sh"
    "generate-run-template.sh"
    "generate-diagnose-template.sh"
    "display-summary.sh"

    # Controller bootstrap (the web UI is the product)
    "bootstrap-tailarr.sh"
)

echo "[FETCH] Staging install scripts in a temp dir (removed when done)..."
for file in "${FILES[@]}"; do
    echo "  - Downloading $file..."
    curl -fsSL "$REPO_BASE_URL/$file" -o "$file"
done

# Make all scripts executable
chmod +x *.sh


echo "[START] Bootstrapping the Tailarr controller..."
TS_API_CLIENT_ID="$TS_API_CLIENT_ID" TS_API_CLIENT_SECRET="$TS_API_CLIENT_SECRET" \
TAILARR_HOSTNAME="${TAILARR_HOSTNAME:-tailarr}" \
./bootstrap-tailarr.sh
}
# ⚠️ Not in main: in a function, bash answers this with a word of its own ("environment", "main").
# Behind bash -c "…", bash takes the first word as the name of the script, so it isn't in "$@".
if [[ -z "${BASH_SOURCE[0]:-}" ]]; then
    case "$0" in bash|-bash|*/bash|sh|-sh|*/sh|--|_) ;; *) set -- "$0" "$@" ;; esac
fi
main "$@"
