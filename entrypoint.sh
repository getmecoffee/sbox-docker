#!/usr/bin/env bash
# s&box dedicated server container entrypoint.
#
#   1. link the Steam client SDK into ~/.steam/sdk64 (required by sbox-server)
#   2. install/update the dedicated server with SteamCMD (with retries)
#   3. launch sbox-server
#
# Configuration comes from environment variables (see .env.example).

set -euo pipefail

# ----- configuration ----------------------------------------------------------
SBOX_DIR="${SBOX_DIR:-/data/server}"
SBOX_APP_ID="${SBOX_APP_ID:-1892930}"
SBOX_GAME="${SBOX_GAME:-facepunch.sandbox}"
SBOX_MAP="${SBOX_MAP:-facepunch.flatgrass}"
SBOX_HOSTNAME="${SBOX_HOSTNAME:-s&box Dedicated Server}"
SBOX_PORT="${SBOX_PORT:-27015}"
SBOX_QUERY_PORT="${SBOX_QUERY_PORT:-27016}"
SBOX_GSLT="${SBOX_GSLT:-}"
SBOX_BETA="${SBOX_BETA:-}"
SBOX_STEAM_USER="${SBOX_STEAM_USER:-}"
SBOX_STEAM_PASSWORD="${SBOX_STEAM_PASSWORD:-}"
SBOX_SKIP_UPDATE="${SBOX_SKIP_UPDATE:-0}"
SBOX_UPDATE_RETRIES="${SBOX_UPDATE_RETRIES:-3}"
SBOX_ALLOW_LOCAL="${SBOX_ALLOW_LOCAL:-0}"
SBOX_EXTRA_ARGS="${SBOX_EXTRA_ARGS:-}"
# Steam Workshop collection ID for addons/maps/games (passed to the server as
# +host_workshop_collection). Empty = no collection.
SBOX_WORKSHOP_COLLECTION="${SBOX_WORKSHOP_COLLECTION:-}"

# The Ubuntu SteamCMD package keeps its files under $HOME/.local/share/Steam.
STEAMROOT="${XDG_DATA_HOME:-$HOME/.local/share}/Steam"
STEAMCMD_DIR="$STEAMROOT/steamcmd"
STEAMCLIENT="$STEAMCMD_DIR/linux64/steamclient.so"
SDK64="$HOME/.steam/sdk64"

log() { printf '[sbox] %s\n' "$*" >&2; }

# ----- Steam client SDK -------------------------------------------------------
# The base image already maps ~/.steam/sdk64 -> $STEAMROOT/steamcmd/linux64
# (and root/steam -> $STEAMROOT). Once SteamCMD has populated linux64, the
# server finds steamclient.so at ~/.steam/sdk64/steamclient.so, which is what
# the Facepunch docs require. This only verifies that, and repairs the link if
# the layout differs. It must never abort the container start.
setup_steam_links() {
  if [ -e "$SDK64/steamclient.so" ]; then
    log "Steam client ready: $SDK64/steamclient.so"
    return 0
  fi

  if [ ! -f "$STEAMCLIENT" ]; then
    log "Steam client not present yet ($STEAMCLIENT); will check again after update"
    return 0
  fi

  # steamclient.so exists but ~/.steam/sdk64 does not resolve to it: repair.
  if [ -L "$SDK64" ]; then
    ln -sfn "$(dirname "$STEAMCLIENT")" "$SDK64" 2>/dev/null || true
  else
    mkdir -p "$SDK64" 2>/dev/null || true
    ln -sfn "$STEAMCLIENT" "$SDK64/steamclient.so" 2>/dev/null || true
  fi

  if [ -e "$SDK64/steamclient.so" ]; then
    log "Steam client linked: $SDK64/steamclient.so"
  else
    log "WARNING: could not link Steam client at $SDK64/steamclient.so"
  fi
}

# ----- SteamCMD update --------------------------------------------------------
run_steamcmd_update() {
  local args=(+force_install_dir "$SBOX_DIR")

  if [ -n "$SBOX_BETA" ]; then
    args+=(-beta "$SBOX_BETA")
  fi

  if [ -n "$SBOX_STEAM_USER" ]; then
    args+=(+login "$SBOX_STEAM_USER" "$SBOX_STEAM_PASSWORD")
  else
    args+=(+login anonymous)
  fi

  args+=(+app_update "$SBOX_APP_ID" validate +quit)
  steamcmd "${args[@]}"
}

update_server() {
  local attempt=1
  while [ "$attempt" -le "$SBOX_UPDATE_RETRIES" ]; do
    log "SteamCMD update attempt $attempt/$SBOX_UPDATE_RETRIES (app $SBOX_APP_ID)"
    if run_steamcmd_update; then
      return 0
    fi
    log "update attempt $attempt failed"

    # "Failed to install app ... (Missing configuration)" is frequently fixed by
    # dropping the cached app info and retrying.
    rm -rf "$STEAMCMD_DIR/appcache" 2>/dev/null || true

    if [ "$attempt" -lt "$SBOX_UPDATE_RETRIES" ]; then
      sleep $((attempt * 5))
    fi
    attempt=$((attempt + 1))
  done
  return 1
}

# ----- launch -----------------------------------------------------------------
fix_crlf() {
  # Some depots ship the launcher with CRLF line endings; a "#!/...\r" shebang
  # makes the kernel fail with "bad interpreter". Only touch text launchers.
  local launcher="$SBOX_DIR/sbox-server"
  if [ -f "$launcher" ] \
     && [ "$(head -c 2 "$launcher")" = "#!" ] \
     && head -c 256 "$launcher" | grep -q $'\r'; then
    log "normalising CRLF line endings in $launcher"
    sed -i 's/\r$//' "$launcher"
  fi
}

launch_server() {
  local args=(+game "$SBOX_GAME")
  local extra=()
  local gslt_state="unset"

  if [ -n "$SBOX_GSLT" ]; then
    gslt_state="set"
  fi

  if [ -n "$SBOX_MAP" ]; then
    args+=("$SBOX_MAP")
  fi
  args+=(+hostname "$SBOX_HOSTNAME")
  args+=(+port "$SBOX_PORT")
  args+=(+net_query_port "$SBOX_QUERY_PORT")

  if [ -n "$SBOX_GSLT" ]; then
    args+=(+net_game_server_token "$SBOX_GSLT")
  fi
  if [ "$SBOX_ALLOW_LOCAL" = "1" ]; then
    args+=(+net_allow_local 1)
  fi
  if [ -n "$SBOX_WORKSHOP_COLLECTION" ]; then
    args+=(+host_workshop_collection "$SBOX_WORKSHOP_COLLECTION")
  fi
  if [ -n "$SBOX_EXTRA_ARGS" ]; then
    read -r -a extra <<< "$SBOX_EXTRA_ARGS"
    args+=("${extra[@]}")
  fi

  cd "$SBOX_DIR"
  fix_crlf

  log "starting sbox-server (game=$SBOX_GAME map=$SBOX_MAP port=$SBOX_PORT query=$SBOX_QUERY_PORT gslt=$gslt_state workshop=${SBOX_WORKSHOP_COLLECTION:-none} hostname='$SBOX_HOSTNAME')"
  exec ./sbox-server "${args[@]}"
}

main() {
  local gslt_state="unset"
  if [ -n "$SBOX_GSLT" ]; then
    gslt_state="set"
  fi

  log "config: dir=$SBOX_DIR app=$SBOX_APP_ID game=$SBOX_GAME map=$SBOX_MAP port=$SBOX_PORT query=$SBOX_QUERY_PORT"
  log "        beta='${SBOX_BETA}' gslt=$gslt_state steam_login='${SBOX_STEAM_USER:-anonymous}' skip_update=$SBOX_SKIP_UPDATE"

  setup_steam_links

  if [ "$SBOX_SKIP_UPDATE" = "1" ]; then
    log "SBOX_SKIP_UPDATE=1; skipping SteamCMD update"
  elif ! update_server; then
    if [ -x "$SBOX_DIR/sbox-server" ]; then
      log "WARNING: SteamCMD update failed but an existing server was found; starting it anyway"
    else
      log "ERROR: SteamCMD update failed and no server is installed in $SBOX_DIR"
      exit 1
    fi
  fi

  setup_steam_links   # link steamclient.so now that the update created it
  launch_server
}

main "$@"
