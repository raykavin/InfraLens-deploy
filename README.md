# infra-lens in containers (Docker Compose)

Three services, in the layout of `/var/containers`:

| Service | What it runs | Data |
|---|---|---|
| `api` | the Go API with the built-in collector (SSH), alerts, notifications and retention; applies the SQL migrations at startup | `services/api/config/config.yml`; its state lives in PostgreSQL |
| `web` | nginx serving the SPA and proxying `/api` (SSE included) to the `api` | none |
| `postgres` | PostgreSQL 18: servers, credentials (encrypted), metrics, alerts, incidents, sessions, settings and notifications | `services/postgres/data` |

Run a single `api`: the collector must be a single instance.

## Layout

```none
deploy/docker/                      → becomes /var/containers/infra-lens on the server
├── docker-compose.yml
├── build.sh                        # builds the images (from the repository)
├── rebuild.sh                      # asks which images to rebuild and whether to recreate the compose
├── install.sh                      # installs into /var/containers/infra-lens
└── services/
    ├── api/
    │   ├── .env                    # created by install.sh from .env.example
    │   └── config/config.yml
    ├── web/
    │   └── .env
    └── postgres/
        ├── .env
        └── data/
```

The images are built from `backend/Dockerfile` (context `backend/`) and
`frontend/Dockerfile` (context `frontend/`); `deploy/docker` has no
Dockerfile of its own.

## 1. Build the images

```bash
deploy/docker/build.sh              # both; or: build.sh api | build.sh web
```

The tags come from `docker-compose.yml` (`infra-lens-api:1.0.0` and
`infra-lens-web:1.0.0`); `postgres` uses the official
`postgres:18.6-alpine3.24`. For a new version, change the tag there and run
`build.sh` again. The web image is built with an empty `VITE_API_BASE_URL`:
the SPA calls `/api` on its own origin, through nginx.

To update a server already installed, `rebuild.sh` (or `make docker-rebuild`)
does both steps, asking before each:

```bash
deploy/docker/rebuild.sh            # or: rebuild.sh /another/directory; --dry-run only prints the commands
```

1. Shows the branch and commit of the repository (and warns about
   uncommitted changes, which also go into the images) and asks which
   images to rebuild: `1` api, `2` web, `3` both or `0` none.
2. Asks whether to recreate the installed compose with
   `docker compose up -d --force-recreate` (default: no). The collection
   pauses while the `api` restarts, and it applies the new migrations.

## 2. Install into `/var/containers/infra-lens`

```bash
deploy/docker/install.sh            # or: install.sh /another/directory (sudo when the user can't write there)
```

The script:
- creates the layout;
- copies the compose and `config.yml` (an existing `config.yml` is kept; a
  different compose is kept as `docker-compose.yml.bak`);
- creates the `.env` of each service from its `.env.example` (mode 600);
- generates once, and writes where each is used:
  - the database password (`POSTGRES_PASSWORD` of `postgres` and
    `INFRALENS_DB_PASSWORD` of `api`);
  - the master key `INFRALENS_MASTER_KEY` (of `api`). **Keep a copy**:
    without it the stored private keys, passphrases and notification
    secrets have to be registered again.

Running it again keeps the `.env`, the data and the existing configuration.

## 3. Review the `.env`

- **`services/api/.env`:** `INFRALENS_PUBLIC_URL` is the address the browser
  uses (default `http://127.0.0.1:8083`, the published port). Behind an
  HTTPS proxy or tunnel, set it to that address and
  `INFRALENS_COOKIE_SECURE=true`.
- **`services/postgres/.env`** and **`services/web/.env`:** nothing to fill
  in besides `TZ`.

### Sign-in

Users sign in with local accounts. **Right after the first start, open the
web:** while no account has a password, the first access asks for a username
and a password and makes that account the administrator (only once; the
API log warns while it is pending). The administrator then creates the other
accounts and chooses each one's profile in Acessos; everyone changes their
own password in Minha conta. Wrong passwords in a row lock an account for a
while (`auth` section of `services/api/config/config.yml`); an
administrator's password reset unlocks it.

No administrator can sign in any more (forgotten password, no other
administrator): clear every password, which opens the first access again,
then open the web. The oldest administrator account becomes the one created
there, keeping its data; give the others new passwords in Acessos.

```bash
docker compose exec postgres psql -U infralens infralens -c "UPDATE users SET password_hash = ''"
```

## 4. Start

```bash
cd /var/containers/infra-lens
docker compose up -d
docker compose ps -a                       # postgres, api and web "healthy"
docker compose logs -f api
```

The order is `postgres` → `api` (migrations, then the collector) → `web`.
nginx resolves the `api` once, at its start: `docker compose restart api`
restarts the `web` too (`depends_on.restart`), and so does an `up -d` of the
whole project, but an `up -d api` that recreates only the `api` doesn't. If
the UI then answers 502 (the `api` got another address), run
`docker compose restart web`.

## Operation

| Action | Command |
|---|---|
| Logs (rotation of 10 MB x 3) | `docker compose logs -f api` (or `web`, `postgres`) |
| Restart the API | `docker compose restart api`, after a change of `config.yml` too (the directory is mounted). After a change of `services/api/.env`: `docker compose up -d api`, which recreates it with the new environment, then `docker compose restart web` |
| Stop everything | `docker compose down`. The API drains its servers within 15 s, under the `stop_grace_period` (30 s) of the compose. The `web` stops at once (`stop_signal: SIGTERM`): the graceful stop of nginx would wait for the SSE streams of the open pages until Docker killed it; the pages reconnect by themselves. |
| Update | `git pull && deploy/docker/rebuild.sh` (or `build.sh`, changing the tags in the compose for a new version, then `docker compose up -d`); back up the database first |
| Back up the database | `docker compose exec postgres pg_dump -U infralens -Fc infralens > infralens.dump` |
| Back up the files | `services/api/.env` (the master key, without which the backup's secrets don't open), `services/api/config` |

## Ports and security

- **Published ports**, on the loopback of the host only (`127.0.0.1`;
  different from the ones of `/var/containers/xtrader`, 8082, 5900 and 5432).
  Docker publishes them with NAT rules of its own, which bypass the host
  firewall (ufw): the compose never publishes on `0.0.0.0`. From the network
  none is reachable; from another machine, use an SSH tunnel (below).
  - **`127.0.0.1:8083`, the web UI.** Use `127.0.0.1` rather than
    `localhost`, which may resolve to the IPv6 `::1`, where nothing is
    published. An HTTPS proxy or tunnel of the host (eg: ngrok) points to
    this address.
  - **`127.0.0.1:5434`, PostgreSQL:** for `psql` and tools on the host, with
    the password of the user `infralens`. The backup doesn't use it: it runs
    through `docker compose exec`, on the `infra-lens` network.
- **Internal ports**, commented in the compose: the API (3000) and its
  health check (3001) stay on the `infra-lens` network, reached by the `web`.
- **Secrets:** the database password and the master key stay in the `.env`
  (mode 600, out of git); `config.yml` only references them (`${VAR}`).
- **User:** the `api` runs as a non-root user (uid 1001); `web` and
  `postgres` with the users of their official images.

### Access from another machine

```bash
ssh -N -L 8083:127.0.0.1:8083 <user>@<server>    # web: http://127.0.0.1:8083
ssh -N -L 5435:127.0.0.1:5434 <user>@<server>    # PostgreSQL: psql -h 127.0.0.1 -p 5435 -U infralens infralens
```

With the web reached through another address, set it in
`INFRALENS_PUBLIC_URL`.

### Under a path of another site

The same `web` image serves the app at the root or under a prefix of a
reverse proxy (eg: `https://example.com/infra/<prefix>/`). The proxy strips
the prefix and says which one it was in `X-Forwarded-Prefix`; the image's
nginx writes it into the page's `<base href>`, which every URL of the app
(assets, API, live updates, service worker) is relative to. Only plain path
segments are accepted (letters, digits, `-` and `_`).

```nginx
location = /infra/<prefix> { return 301 /infra/<prefix>/; }
location /infra/<prefix>/ {
    proxy_pass http://<host>:8083/;            # the trailing "/" strips the prefix
    proxy_http_version 1.1;
    proxy_set_header Connection "";
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Prefix /infra/<prefix>/;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_buffering off;                       # live updates (SSE)
    proxy_read_timeout 1h;
}
```

The proxy reaches port 8083, so the compose must publish it on an address
the proxy can reach (not only the loopback): prefer that one interface
(`"<address>:8083:80"`) to every one, since Docker's rules bypass the host
firewall. Push notifications work under the prefix too (HTTPS is required);
each origin is a separate browser registration.
