#!/usr/bin/env bash
set -euo pipefail

BIN="/usr/local/bin/tsubasa-tun"
RUN_DIR="/run/tsubasa"

log() {
    printf '[tsubasa-entrypoint] %s\n' "$*" >&2
}

die() {
    log "ERROR: $*"
    exit 1
}

# Allow direct passthrough commands, e.g.:
#   docker run --rm <image> -version
#   docker run --rm <image> -h
#   docker run --rm -it <image> bash
if [[ $# -gt 0 ]]; then
    if [[ "$1" == -* ]]; then
        exec "$BIN" "$@"
    fi
    exec "$@"
fi

is_bool_true() {
    case "${1,,}" in
        1|true|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

normalize_bool() {
    local var_name="$1"
    local val="$2"
    case "${val,,}" in
        1|true|yes|on) printf 'true' ;;
        0|false|no|off) printf 'false' ;;
        *) die "Invalid boolean value for ${var_name}: '${val}' (expected true/false, 1/0, yes/no, on/off)" ;;
    esac
}

args=()

add_str_if_set() {
    local flag_name="$1"
    local var_name="$2"
    local val="${!var_name-}"
    if [[ -n "$val" ]]; then
        args+=("-${flag_name}=${val}")
    fi
}

add_bool_if_set() {
    local flag_name="$1"
    local var_name="$2"
    local val="${!var_name-}"
    if [[ -n "$val" ]]; then
        local norm
        norm="$(normalize_bool "$var_name" "$val")"
        args+=("-${flag_name}=${norm}")
    fi
}

# Optional iptables backend selector: auto | nft | legacy
configure_iptables_backend() {
    local backend="${IPTABLES_BACKEND:-auto}"
    case "${backend,,}" in
        auto|"")
            return 0
            ;;
        nft)
            mkdir -p "${RUN_DIR}/bin" || die "Cannot create ${RUN_DIR}/bin for IPTABLES_BACKEND=nft"
            ln -sf "$(command -v iptables-nft)" "${RUN_DIR}/bin/iptables"
            ln -sf "$(command -v ip6tables-nft)" "${RUN_DIR}/bin/ip6tables"
            export PATH="${RUN_DIR}/bin:${PATH}"
            log "Using iptables-nft backend"
            ;;
        legacy)
            mkdir -p "${RUN_DIR}/bin" || die "Cannot create ${RUN_DIR}/bin for IPTABLES_BACKEND=legacy"
            ln -sf "$(command -v iptables-legacy)" "${RUN_DIR}/bin/iptables"
            ln -sf "$(command -v ip6tables-legacy)" "${RUN_DIR}/bin/ip6tables"
            export PATH="${RUN_DIR}/bin:${PATH}"
            log "Using iptables-legacy backend"
            ;;
        *)
            die "Invalid IPTABLES_BACKEND: '${backend}' (expected auto, nft, or legacy)"
            ;;
    esac
}

# Extract top-level `mode = "..."` from a TOML/INI config file without altering it.
extract_config_mode() {
    local file="$1"
    awk '
        BEGIN { section = "" }
        {
            sub(/\r$/, "")
            line = $0
            sub(/^[ \t]+/, "", line)
            if (line == "" || line ~ /^#/) next
            if (line ~ /^\[/) {
                section = line
                next
            }
            if (section != "") next
            # Strip trailing comment outside double quotes
            in_q = 0
            esc = 0
            clean = ""
            for (i = 1; i <= length(line); i++) {
                c = substr(line, i, 1)
                if (esc) {
                    clean = clean c
                    esc = 0
                    continue
                }
                if (c == "\\" && in_q) {
                    clean = clean c
                    esc = 1
                    continue
                }
                if (c == "\"") {
                    in_q = !in_q
                } else if (c == "#" && !in_q) {
                    break
                }
                clean = clean c
            }
            if (clean ~ /^mode[ \t]*=/) {
                sub(/^mode[ \t]*=[ \t]*/, "", clean)
                sub(/[ \t]+$/, "", clean)
                if (clean ~ /^".*"$/) {
                    clean = substr(clean, 2, length(clean) - 2)
                }
                print clean
                exit
            }
        }
    ' "$file"
}

write_secret_file() {
    local dest="$1"
    local content="$2"
    mkdir -p "$(dirname "$dest")" || die "Cannot create directory for ${dest}"
    (
        umask 077
        printf '%s\n' "$content" > "$dest"
    )
    chmod 600 "$dest"
}

configure_iptables_backend

# ---- Config file (mounted file OR inline content) ----
config_file=""
has_config=false
if [[ -n "${TSUBASA_CONFIG_CONTENT-}" && -n "${TSUBASA_CONFIG_FILE-}" ]]; then
    die "Set only one of TSUBASA_CONFIG_CONTENT or TSUBASA_CONFIG_FILE"
elif [[ -n "${TSUBASA_CONFIG_CONTENT-}" ]]; then
    config_file="${RUN_DIR}/config.toml"
    write_secret_file "$config_file" "$TSUBASA_CONFIG_CONTENT"
    has_config=true
    args+=("-config=${config_file}")
    log "Loaded inline config from TSUBASA_CONFIG_CONTENT -> ${config_file}"
elif [[ -n "${TSUBASA_CONFIG_FILE-}" ]]; then
    [[ -r "$TSUBASA_CONFIG_FILE" ]] || die "TSUBASA_CONFIG_FILE not readable: ${TSUBASA_CONFIG_FILE}"
    config_file="$TSUBASA_CONFIG_FILE"
    has_config=true
    args+=("-config=${config_file}")
    log "Using config file: ${config_file}"
fi

# ---- Mode resolution ----
if [[ -n "${TSUBASA_MODE-}" ]]; then
    mode="${TSUBASA_MODE,,}"
    args+=("-mode=${mode}")
elif [[ "$has_config" == true ]]; then
    mode="$(extract_config_mode "$config_file" | tr '[:upper:]' '[:lower:]')"
    if [[ -z "$mode" ]]; then
        mode="server"
    fi
else
    mode="server"
    args+=("-mode=${mode}")
fi

case "$mode" in
    server|client) ;;
    *) die "Invalid mode: '${mode}' (expected server or client)" ;;
esac

# Validate mutually exclusive obfs + look before launching.
if [[ -n "${TSUBASA_OBFS-}" && -n "${TSUBASA_LOOK-}" ]]; then
    if is_bool_true "$(normalize_bool TSUBASA_OBFS "$TSUBASA_OBFS")"; then
        die "TSUBASA_OBFS=true and TSUBASA_LOOK='${TSUBASA_LOOK}' cannot be set together (a look replaces obfs)"
    fi
fi

# ---- Common flags (valid in both modes) ----
add_str_if_set "tun" "TSUBASA_TUN"
if [[ -n "${TSUBASA_TUN_ADDR-}" ]]; then
    args+=("-tun-addr=${TSUBASA_TUN_ADDR}")
elif [[ "$has_config" == false ]]; then
    if [[ "$mode" == "server" ]]; then
        args+=("-tun-addr=10.9.0.1/24")
    else
        args+=("-tun-addr=10.9.0.2/24")
    fi
fi
add_str_if_set "tun-mtu" "TSUBASA_TUN_MTU"
add_str_if_set "window" "TSUBASA_WINDOW"
if [[ -n "${TSUBASA_FEC-}" ]]; then
    add_bool_if_set "fec" "TSUBASA_FEC"
elif [[ "$has_config" == false ]]; then
    args+=("-fec=true")
fi
add_str_if_set "fec-gen" "TSUBASA_FEC_GEN"
add_str_if_set "fec-min" "TSUBASA_FEC_MIN"
add_str_if_set "fec-target" "TSUBASA_FEC_TARGET"
add_bool_if_set "harq" "TSUBASA_HARQ"
add_bool_if_set "cc" "TSUBASA_CC"
add_str_if_set "autotune" "TSUBASA_AUTOTUNE"
add_str_if_set "report" "TSUBASA_REPORT"
add_str_if_set "mtu" "TSUBASA_MTU"
add_str_if_set "policy" "TSUBASA_POLICY"
add_bool_if_set "obfs" "TSUBASA_OBFS"
add_str_if_set "look" "TSUBASA_LOOK"
add_str_if_set "obfs-prefix" "TSUBASA_OBFS_PREFIX"
add_bool_if_set "reorder" "TSUBASA_REORDER"
add_str_if_set "reorder-hold" "TSUBASA_REORDER_HOLD"
add_str_if_set "reorder-depth" "TSUBASA_REORDER_DEPTH"
add_str_if_set "transport" "TSUBASA_TRANSPORT"
add_bool_if_set "v" "TSUBASA_VERBOSE"

# ---- Mode-specific flags ----
has_peers=false
link_only=false
print_link=false

if [[ "$mode" == "server" ]]; then
    if [[ -n "${TSUBASA_LISTEN-}" ]]; then
        args+=("-listen=${TSUBASA_LISTEN}")
    elif [[ "$has_config" == false ]]; then
        args+=("-listen=:15300")
    fi
    add_str_if_set "idle" "TSUBASA_IDLE"

    if [[ -n "${TSUBASA_STREAMS-}" ]]; then
        add_bool_if_set "streams" "TSUBASA_STREAMS"
    elif [[ "$has_config" == false ]]; then
        args+=("-streams=true")
    fi

    add_bool_if_set "tail-repair" "TSUBASA_TAIL_REPAIR"
    add_str_if_set "max-rate" "TSUBASA_MAX_RATE"
    add_str_if_set "conn-window" "TSUBASA_CONN_WINDOW"

    if [[ -n "${TSUBASA_GATEWAY-}" ]]; then
        add_bool_if_set "gateway" "TSUBASA_GATEWAY"
    elif [[ "$has_config" == false ]]; then
        args+=("-gateway=true")
    fi

    if [[ -n "${TSUBASA_MULTI-}" ]]; then
        add_bool_if_set "multi" "TSUBASA_MULTI"
    elif [[ "$has_config" == false ]]; then
        args+=("-multi=true")
    fi

    add_bool_if_set "client-to-client" "TSUBASA_CLIENT_TO_CLIENT"
    add_str_if_set "look-site" "TSUBASA_LOOK_SITE"
    add_str_if_set "control" "TSUBASA_CONTROL"
    add_str_if_set "carry-listen" "TSUBASA_CARRY_LISTEN"
    # TSUBASA_CARRY_PASSWORD is read natively from env by tsubasa-tun.

    if [[ -n "${TSUBASA_PEERS-}" && -n "${TSUBASA_PEERS_FILE-}" ]]; then
        die "Set only one of TSUBASA_PEERS (inline TOML) or TSUBASA_PEERS_FILE (path)"
    elif [[ -n "${TSUBASA_PEERS-}" ]]; then
        peers_file="${RUN_DIR}/peers.toml"
        write_secret_file "$peers_file" "$TSUBASA_PEERS"
        args+=("-peers=${peers_file}")
        has_peers=true
        log "Loaded inline peers from TSUBASA_PEERS -> ${peers_file}"
    elif [[ -n "${TSUBASA_PEERS_FILE-}" ]]; then
        [[ -r "$TSUBASA_PEERS_FILE" ]] || die "TSUBASA_PEERS_FILE not readable: ${TSUBASA_PEERS_FILE}"
        args+=("-peers=${TSUBASA_PEERS_FILE}")
        has_peers=true
        log "Using peers file: ${TSUBASA_PEERS_FILE}"
    fi

    if [[ -n "${TSUBASA_LINK_ONLY-}" ]]; then
        if is_bool_true "$(normalize_bool TSUBASA_LINK_ONLY "$TSUBASA_LINK_ONLY")"; then
            link_only=true
        fi
    fi
    if [[ -n "${TSUBASA_PRINT_LINK-}" ]]; then
        if is_bool_true "$(normalize_bool TSUBASA_PRINT_LINK "$TSUBASA_PRINT_LINK")"; then
            print_link=true
        fi
    elif [[ -n "${TSUBASA_LINK-}" && "$link_only" == false ]]; then
        print_link=true
    fi
    if [[ "$link_only" == true && -z "${TSUBASA_LINK-}" ]]; then
        die "TSUBASA_LINK_ONLY=true requires TSUBASA_LINK to be set (e.g. server.example.com or server.example.com:15300)"
    fi

    if [[ "$has_config" == false && "$has_peers" == false && -z "${TSUBASA_PASSWORD-}" ]]; then
        die "No password configured. Set TSUBASA_PASSWORD (or TSUBASA_PEERS / TSUBASA_PEERS_FILE / TSUBASA_CONFIG_FILE)."
    fi
else
    add_str_if_set "server" "TSUBASA_SERVER"
    add_str_if_set "via" "TSUBASA_VIA"
    # TSUBASA_VIA_PASSWORD is read natively from env by tsubasa-tun.
    add_bool_if_set "calibrate" "TSUBASA_CALIBRATE"
    add_bool_if_set "pmtu" "TSUBASA_PMTU"
    add_str_if_set "paths" "TSUBASA_PATHS"
    add_str_if_set "keepalive" "TSUBASA_KEEPALIVE"
    add_str_if_set "hop" "TSUBASA_HOP"
    add_str_if_set "metrics" "TSUBASA_METRICS"
    add_str_if_set "routes" "TSUBASA_ROUTES"
    add_str_if_set "look-name" "TSUBASA_LOOK_NAME"

    if [[ "$has_config" == false ]]; then
        if [[ -z "${TSUBASA_PASSWORD-}" ]]; then
            die "No password configured. Set TSUBASA_PASSWORD."
        fi
        if [[ -z "${TSUBASA_SERVER-}" && -z "${TSUBASA_VIA-}" ]]; then
            die "Client mode requires TSUBASA_SERVER (e.g. server.example.com:15300) or TSUBASA_VIA."
        fi
    fi
fi

# Escape hatch for any future upstream flags (whitespace-separated, no eval).
if [[ -n "${TSUBASA_EXTRA_ARGS-}" ]]; then
    read -r -a extra_args <<< "$TSUBASA_EXTRA_ARGS"
    args+=("${extra_args[@]}")
fi

# Never log secret env values (TSUBASA_PASSWORD / TSUBASA_CARRY_PASSWORD / TSUBASA_VIA_PASSWORD).
version_str="$("$BIN" -version 2>/dev/null || echo 'tsubasa-tun')"
log "Starting ${version_str}"
log "Mode=${mode} Args: ${args[*]}"

if [[ "$link_only" == true ]]; then
    log "WARNING: Outputting yamabiko share link(s) containing secrets and exiting."
    exec "$BIN" "${args[@]}" "-link=${TSUBASA_LINK}"
fi

if [[ "$print_link" == true && -n "${TSUBASA_LINK-}" ]]; then
    log "WARNING: Printing yamabiko share link(s) containing secrets. Unset TSUBASA_LINK after importing."
    printf -- '----- BEGIN YAMABIKO SHARE LINK -----\n'
    "$BIN" "${args[@]}" "-link=${TSUBASA_LINK}"
    printf -- '----- END YAMABIKO SHARE LINK -----\n'
fi

if [[ ! -c /dev/net/tun ]]; then
    log "WARNING: /dev/net/tun is missing. Run container with '--device /dev/net/tun:/dev/net/tun --cap-add NET_ADMIN'."
fi

# Exec replaces shell so tsubasa-tun runs as PID 1 and handles SIGTERM/SIGHUP directly.
exec "$BIN" "${args[@]}"
