# s&box Dedicated Server - Docker

Runs the official s&box dedicated server (Steam App ID **1892930**) in a container.
The image is based on `steamcmd/steamcmd:ubuntu-24`; the server is installed and updated by SteamCMD at container start, so it is always current.

Based on the official docs: <https://sbox.game/dev/doc/networking/dedicated-servers/>

## Quick start

```bash
git clone https://github.com/getmecoffee/sbox-docker
cd sbox-docker
cp .env.example .env      # edit .env with your settings
# optional: add your Steam Game Server Login Token to .env (SBOX_GSLT)
docker compose up -d --build
```

Logs:

```bash
docker compose logs -f sbox-server
```

**First boot downloads ~9.5 GB** (Steam App 1892930) and takes a while - expect roughly 15-25 minutes and about 10 GB of free disk under `./data`. Later starts only *validate* the install, so they are fast.

## Configuration

Everything lives in `.env` (gitignored). See `.env.example` for the full list.

| Variable | Default | Purpose |
|---|---|---|
| `SBOX_GAME` | `facepunch.sandbox` | Game package to load |
| `SBOX_MAP` | `facepunch.flatgrass` | Map package |
| `SBOX_HOSTNAME` | `s&box Dedicated Server` | Server title |
| `SBOX_PORT` | `27015` | Game traffic port (UDP) |
| `SBOX_QUERY_PORT` | `27016` | Server query port (UDP) |
| `SBOX_GSLT` | *(empty)* | Steam Game Server Login Token -> persistent Steam ID |
| `SBOX_BETA` | *(empty)* | Set to `staging` to track the staging branch |
| `SBOX_STEAM_USER` / `SBOX_STEAM_PASSWORD` | *(empty)* | Authenticated SteamCMD login (fallback, see below) |
| `SBOX_SKIP_UPDATE` | `0` | `1` skips the SteamCMD update on start |
| `SBOX_ALLOW_LOCAL` | `0` | `1` opens loopback for local `connect local` testing |
| `SBOX_EXTRA_ARGS` | *(empty)* | Extra `sbox-server` flags |
| `SBOX_WORKSHOP_COLLECTION` | *(empty)* | Steam Workshop collection ID -> `+host_workshop_collection` |

### Workshop addons

To load addons/maps/games from the Steam Workshop, set a collection ID (the number at the end of the collection's URL, `...?id=<ID>`; the collection must be public):

```
SBOX_WORKSHOP_COLLECTION=3842887665
```

The server installs and updates the collection's items on every start. You can also list individual item IDs in `/data/server/config/workshop.json` instead (persisted in `./data/server/config/workshop.json`).

### Server token (recommended)

Without a token the server gets a **new Steam ID on every restart**, so it drops out of players' favorites and history. Create a token at <https://steamcommunity.com/dev/managegameservers> (App ID **590830**) and put it in `.env`:

```
SBOX_GSLT=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
```

Keep it in `.env` only - do not paste it into scripts or the repo.

## Ports and firewall

Both ports are UDP and must be reachable inbound:

- `27015/udp` - game traffic (`+port`)
- `27016/udp` - server queries / A2S_INFO (`+net_query_port`)

```bash
# Ubuntu/Debian host
sudo ufw allow 27015:27016/udp
```

Also allow outbound HTTPS (TCP 443) and Steam's UDP ports for package downloads and Steam sign-in.

## Connecting

By default the server uses Steam's relay, so players join by **lobby ID**, not IP. In the dedicated server console run `status` to get the lobby ID, then in game:

```
connect <lobbyId>
```

Do not include the `steamid:` prefix. The lobby only exists once your game code creates one (see the networking docs); otherwise you get "Not Connected".

For local testing on one machine, set `SBOX_ALLOW_LOCAL=1` and use `connect local`.

## Accessing the server console

The default `docker-compose.yml` runs the server detached (no TTY), so `docker attach` / `podman attach` will not work. To get an interactive console:

1. **Enable TTY in `docker-compose.yml`** (then recreate):
   ```yaml
   services:
     sbox-server:
       # ... existing config ...
       tty: true
       stdin_open: true
   ```
   Then run `docker compose up -d --force-recreate` and `docker attach sbox-server` (or `podman attach`).

2. **Query the lobby ID without attaching** — the server logs it on startup (look for `Server started! (SteamID: ...)`), or probe the A2S_INFO query port (UDP 27016):
   ```bash
   echo -ne '\xff\xff\xff\xffTSource Engine Query\0' | nc -u -w 2 <host> 27016
   ```

3. **Run `status` in the server console** — once attached, type `status` to print the current lobby ID and connection info.

## Updating

The container runs `steamcmd +app_update 1892930 validate` on every start, so `docker compose up -d` is enough to update. To update without restarting the service, or to update on a schedule, run SteamCMD against the persisted volume:

```bash
docker compose run --rm --entrypoint steamcmd sbox-server \
  +force_install_dir /data/server +login anonymous +app_update 1892930 validate +quit
```

Then restart: `docker compose restart`.

## Troubleshooting

### `Failed to install app '1892930' (Missing configuration)`

Anonymous SteamCMD installs of App 1892930 can fail intermittently (tracked in <https://github.com/Facepunch/sbox-public/issues/12426>). The entrypoint retries up to 3 times and clears SteamCMD's `appcache` between attempts, which fixes many occurrences. If it keeps failing:

1. Set an authenticated login in `.env`:
   ```
   SBOX_STEAM_USER=your_steam_username
   SBOX_STEAM_PASSWORD=***
   ```
   Credentials are cached under `./data/steam`, so Steam Guard is only needed once. Use a throwaway account, not your main one.
2. Or set `SBOX_SKIP_UPDATE=1` to run an already-installed server without updating.

### `bad interpreter` / launcher fails to start

Some depots ship `sbox-server` with CRLF line endings, which breaks the shebang. The entrypoint normalises a text launcher automatically; if you see this error, check the container logs for the `normalising CRLF line endings` message.

### Steamworks fails to initialise

The server no longer ships `steamclient.so`; it must be reachable at `~/.steam/sdk64/steamclient.so`. The base image already maps `~/.steam/sdk64 -> ~/.local/share/Steam/steamcmd/linux64`, and the entrypoint verifies (and repairs) that link. If the logs show `Steam client not present yet` or `could not link Steam client`, make sure the `./data/steam` volume is present and writable, then restart.

### SELinux / permission denied writing to `./data`

The bind mounts use `:Z` (SELinux relabeling), which is required when SELinux is enforcing (e.g., Fedora) and is a no-op elsewhere. If you removed `:Z` and hit `Permission denied`, put it back. On SELinux hosts the container label restricts direct host reads of `./data`; use `docker compose logs` / `docker compose exec` to inspect instead.

### Container stops immediately

Check `docker compose logs sbox-server`. Common causes: the update failed and no server is installed yet (first run needs to download the ~9.5 GB app), or a missing library. The image installs `libicu74`, `libfontconfig1`, `libssl3t64` and `libuuid1` because the bundled .NET runtime needs them.

## How it works

- `Dockerfile` - Ubuntu 24.04 + SteamCMD, installs the runtime libraries (`libicu74`, `libfontconfig1`, `libssl3t64`, `libuuid1`, `tini`) and the entrypoint. `tini` is PID 1 so SIGTERM is forwarded to the server.
- `entrypoint.sh` - verifies the Steam client SDK link, installs/updates the server with retries, then `exec`s `sbox-server` with the configured flags.
- `docker-compose.yml` - publishes the two UDP ports and persists two volumes:
  - `./data/server` -> `/data/server` (the installed server)
  - `./data/steam` -> `/root/.local/share/Steam` (SteamCMD client + cached login)
- `stop_grace_period: 30s` lets the server save player data and leave the Steam master server list before SIGKILL.

The container runs as root **inside** the container. Under rootless podman that maps to your own user on the host, so `./data` stays owned by you. For rootful Docker on a VPS, add a `user:` if you want to drop privileges further.

## References

- s&box dedicated servers: <https://sbox.game/dev/doc/networking/dedicated-servers/>
- SteamCMD: <https://developer.valvesoftware.com/wiki/SteamCMD>
- Game server tokens: <https://steamcommunity.com/dev/managegameservers>
- Anonymous-login issue: <https://github.com/Facepunch/sbox-public/issues/12426>