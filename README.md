[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE.md)

# grocery-deploy

| Path | Content |
|---|---|
| `compose.yml` | The services started by `docker compose up` |
| `compose.nvidia.yml`, `compose.amd.yml`, `compose.vulkan.yml` | Optional GPU acceleration overlays; never loaded automatically |
| `.env.example` | Template of the service configuration (copy it to `.env`) |
| `database/` | Submodule with the `database` repository: `database/init/` (schema and seed) runs automatically the first time PostgreSQL starts |
| `tools/setup_env.sh` | Creates `.env` from `.env.example` with random secrets and the public host name |
| `tools/create_tls_certificates.sh` | Creates the local CA and the server certificates used by nginx |
| `Dockerfile.init` | Container that runs the two scripts above for `make init`, on any OS |
| `nginx/` | HTTPS reverse proxy: configuration, and the generated certificates in `nginx/certs/` |
| `homer/config.yml` | Links shown by the Homer dashboard |
| `Makefile` | `make init` creates `.env` and the certificates, and enables the commit message hook |
| `authentik/blueprints/grocery-oidc.yaml` | Authentik blueprint: creates the OIDC provider and application |
| `authentik/blueprints/grocery-enrollment.yaml` | Authentik blueprint: the *Sign up* flow, so users create their own account |

## Services started today

| Service | Image | Port | Role |
|---|---|---|---|
| `postgres` | `postgres:16` | 5432 | Database of the application (schema from `database/init/`) |
| `authentik-server` | `ghcr.io/goauthentik/server` | HTTPS via nginx | SSO provider: login pages and OIDC endpoints |
| `authentik-worker` | `ghcr.io/goauthentik/server` | - | Authentik background tasks, applies the blueprint |
| `grocery-sso-service` | `ghcr.io/sdegrocerylistmanager/grocery-sso-service` | HTTPS via nginx | OIDC login with Authentik and JWT validation |
| `db-backend` | `ghcr.io/sdegrocerylistmanager/db-backend` | HTTPS via nginx | REST API over the application database |
| `grocery-categorizer` | `ghcr.io/sdegrocerylistmanager/grocery-categorizer` | - | Assigns items to supermarket departments (internal, port 8003 only inside Docker) |
| `ollama` | `ollama/ollama` | - | Local language model server for the categorizer (internal, port 11434 only inside Docker) |
| `grocery-telegram-adapter` | `ghcr.io/sdegrocerylistmanager/grocery-telegram-adapter` | - | Sends messages with the Telegram bot (internal, port 8005 only inside Docker, no authentication) |
| `grocery-orchestrator` | `ghcr.io/sdegrocerylistmanager/grocery-orchestrator` | HTTPS via nginx | Entry point of the frontend: composes SSO, backend, categorizer and Telegram adapter |
| `grocery-frontend` | `ghcr.io/sdegrocerylistmanager/grocery-frontend` | HTTPS via nginx | Web UI |
| `healthcheck` | `ghcr.io/radix54/healthcheck-myserver` | - | Sends heartbeats to healthchecks.io (needs `HC_UUID`) |
| `homer` | `b4bz/homer` | HTTPS via nginx | Development tool: page with the links to all the services |
| `portainer` | `portainer/portainer-ce` | HTTPS via nginx | Development tool: state and logs of the containers |
| `https-proxy` | `nginx` | 443, 80 | The only web entry point: terminates TLS, routes by path; port 80 redirects to HTTPS |

Each of our services has its own repository with its own CI, which publishes the image for
`linux/amd64` and `linux/arm64` (Apple Silicon).

## Quick start

Requirements:

- Git, Docker with Docker Compose, and Make. Windows does not include Make: see
  [Make on Windows](#make-on-windows). The Makefile also uses PowerShell there, which is included
  with current Windows versions;
- at least 6 GB of RAM for Docker (Docker Desktop: Settings → Resources), for the language model
  (less is enough without it, see *Without the language model* below);
- ports 80, 443 and 5432 free on the host.

```
git clone --recurse-submodules https://github.com/SDEgrocerylistmanager/grocery-deploy.git
cd grocery-deploy
make init                    # Docker creates .env and TLS files, then copies them here
                             # (another host name: make init PUBLIC_HOST=myhost)
# optional: add your keys to .env now, see below
docker compose up -d
docker compose ps           # wait until the containers are "healthy"
```

`make init` only requires Docker (and Make). It runs `Dockerfile.init` in a temporary
container, so secret and certificate generation behaves the same with Docker Desktop on
Windows, Linux, Intel macOS, and Apple Silicon macOS. Its warning about the missing `database/`
submodule refers to that container: ignore it if your `database/` folder is not empty.

**Run `make init` only once.** It replaces `.env` (so also your keys) and the TLS files. On a stack
that already ran, the new database password does not match the existing database: run
`docker compose down -v` too, which deletes all the data, and trust the new CA.

**Optional keys**, to write in `.env` before `docker compose up -d` (if you add them later, run
that command again). The app also works without them:

| Variable | Where to get it | Without it |
|---|---|---|
| `USDA_API_KEY` | <https://fdc.nal.usda.gov/api-key-signup.html> | Items are sorted only by keyword rules and the language model |
| `TELEGRAM_BOT_TOKEN` | [@BotFather](https://t.me/BotFather) on Telegram | Sharing on Telegram answers `503` |
| `HC_UUID` | A check on <https://healthchecks.io/> | The `healthchecker` container stops with an error: this is expected |

Before the first visit:

1. **Make the host name resolve.** Every public URL uses `PUBLIC_HOST` from `.env`
   (default `grolim-server`). On each client, the name must point to the server: add it to DNS,
   or to the hosts file (`/etc/hosts`, `C:\Windows\System32\drivers\etc\hosts`), e.g.
   `127.0.0.1 grolim-server` on the server itself. Editing that file needs administrator rights;
   on macOS and Linux: `echo "127.0.0.1 grolim-server" | sudo tee -a /etc/hosts`. Use that name in the browser, not
   `localhost`: the login redirects and the page's security policy only accept `PUBLIC_HOST`.
2. **Trust the local CA**, or the browser shows a security warning: see
   [Trust the local CA](#trust-the-local-ca).

Then open <https://grolim-server/grolim/> and press **Log in**.

**On the first start, wait a minute or two before you log in.** Authentik still has to register the
app: until then **Log in** shows `502 Bad Gateway` or *Client ID Error*. Wait, then open
<https://grolim-server/grolim/> again.

- **users** press **Sign up** on the login page and create their own account (username, name,
  email, password of any length). They are ordinary users, with no access to the
  Authentik admin interface;
- **the administrator** creates the user `akadmin` once, at
  <https://grolim-server/auth/if/flow/initial-setup/> (see [Authentik](#authentik-sso)). Use it only to
  manage Authentik (<https://grolim-server/auth/if/admin/>), not as an everyday account.

If you cloned without `--recurse-submodules`, the folder `database/` is empty:
run `git submodule update --init`.

**Local language model:** Compose starts Ollama and downloads the model named by `OLLAMA_MODEL`
on the first run. The model is stored in the `ollamadata` volume. The categorizer asks it about
items that USDA and its keyword rules do not know; without a usable model those items go to
`Other`. At startup the categorizer loads the model into memory and it stays there
(`OLLAMA_KEEP_ALIVE=-1`), so the first *Categorize* does not wait for it. It takes about 3 GB of
RAM. On Apple Silicon also set
`OLLAMA_NUM_THREAD` to the number of performance cores (4 on an M1/M2): with the efficiency
cores too the model is about 3 times slower.

**Without the language model:** on a computer with little RAM, start the stack without Ollama. The
items it would have sorted stay in `Other`, everything else works. Use this command every time,
because a plain `docker compose up -d` starts Ollama again:

```
docker compose up -d --scale ollama=0 --scale ollama-model=0
```

`./tools/setup_env.sh` refuses to overwrite an existing `.env`. With `--force` it does, but then
run `docker compose down -v` too: the database keeps the password it was created with.

### Make on Windows

One way is [Chocolatey](https://chocolatey.org/install), a package manager for Windows. Install it
with the command on its page, then open a new PowerShell **as administrator** and run:

```
choco install make -y
```

Close it and open a **new, normal** PowerShell window: the ones already open do not find the new
command. `make --version` must print the version. Use this window for the steps above.

### Trust the local CA

The certificate is signed by a CA that `make init` creates on your machine, so browsers do not know
it. Import `nginx/certs/ca.crt` on every device that opens the app, then restart the browser.
From the `grocery-deploy` folder:

**macOS** (Safari, Chrome, Edge):

```
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain nginx/certs/ca.crt
```

**Windows** (Chrome, Edge), in a terminal opened as administrator:

```
certutil -addstore -f Root nginx\certs\ca.crt
```

**Linux** (Debian, Ubuntu), for `curl` and the other system tools:

```
sudo cp nginx/certs/ca.crt /usr/local/share/ca-certificates/grolim-ca.crt
sudo update-ca-certificates
```

**Firefox, and Chrome on Linux**, can use their own list of CAs. If the warning is still there,
import `ca.crt` in the certificate settings of the browser, under *Authorities*, and trust it to
identify websites.

Import only `ca.crt`, and never share `ca.key`: whoever has it can create certificates that your
devices trust. When you no longer need the app, remove the CA (named `grolim-server local TLS CA`)
from the trust store.

## HTTPS reverse proxy

The nginx container is the only published web entrypoint. Every web service is reached over
HTTPS on one origin, `https://PUBLIC_HOST/`, with path-based routing (default host
`grolim-server`). Port 80 only answers with a redirect to the same path over HTTPS.

| Service | Path | Page to open |
|---|---|---|
| Homer | `/` | <https://grolim-server/> |
| Frontend | `/grolim/` | <https://grolim-server/grolim/> |
| Orchestrator | `/orchestrator/` | <https://grolim-server/orchestrator/api/docs/> (API docs) |
| SSO | `/sso/` | <https://grolim-server/sso/docs> (API docs) |
| db-backend | `/api/` | <https://grolim-server/api/docs/> (API docs) |
| Authentik | `/auth/` | <https://grolim-server/auth/> |
| Portainer | `/portainer/` | <https://grolim-server/portainer/> |

The orchestrator and the SSO service have no home page: their bare path answers `404`.

TLS ends at nginx: inside the Compose network the services keep talking plain HTTP, and nginx
tells them the browser used HTTPS (`X-Forwarded-Proto`).

`make init` generates the local CA and the server certificates for `PUBLIC_HOST`. To create them
by hand (OpenSSL 3.5 or newer, `--force` replaces the existing ones):

```
./tools/create_tls_certificates.sh grolim-server nginx/certs --force
docker compose restart https-proxy      # nginx reads the certificates only when it starts
```

The CA is new too: [trust it](#trust-the-local-ca) again.

To change the host name later, run `make init PUBLIC_HOST=newname` (it also replaces `.env`, see
above), or set `PUBLIC_HOST` in `.env` and run
`./tools/create_tls_certificates.sh newname nginx/certs --force`, then `docker compose up -d` and
`docker compose restart https-proxy`.

The script enables the hybrid `X25519MLKEM768` post-quantum key exchange when the nginx image
uses OpenSSL 3.5 or newer, and also creates an ML-DSA-65 server certificate. The certificate is valid for `PUBLIC_HOST`,
`localhost`, `127.0.0.1` and `::1`. Path-based routing avoids service-specific DNS
records; clients only need to resolve the one host used for the deployment.

The PostgreSQL port remains `5432` for non-HTTP database access. The application web ports
(including the orchestrator's `8004`) are not published on the host; nginx reaches them over the
Compose network.

The first start takes about 30 seconds more: until Authentik has applied the blueprint, the
discovery document below answers `404`.

### Ollama CPU/GPU acceleration

The normal command is intentionally CPU-safe and portable: Docker automatically uses the host
CPU and selects the matching `ollama/ollama` image variant on `amd64` or `arm64`. Ollama's Vulkan
backend and memory/concurrency settings are enabled in the base file, but no GPU device is
reserved, so the stack does not fail on a machine without a GPU.

For an NVIDIA GPU on native Linux or Docker Desktop for Windows using the WSL2 backend, install
the NVIDIA Container Toolkit/driver support and opt in to the strict GPU reservation:

```
docker compose -f compose.yml -f compose.nvidia.yml up -d
```

For NVIDIA Jetson ARM64, also set `JETSON_JETPACK=5` or `JETSON_JETPACK=6` in `.env` before
starting the overlay.

For an AMD GPU on Linux with `/dev/kfd` and `/dev/dri`, use the AMD overlay:

```
docker compose -f compose.yml -f compose.amd.yml up -d
```

For an Intel GPU on Linux with a `/dev/dri` render device, use the Vulkan overlay:

```
docker compose -f compose.yml -f compose.vulkan.yml up -d
```

Do not include either overlay when its device is unavailable: Docker treats GPU/device
reservations as requirements and will refuse to create the service. The plain command above is
the fallback for CPU-only hosts, Docker Desktop/macOS, unsupported Windows GPU configurations,
and hosts where GPU setup is unavailable. Docker Desktop does not pass a Mac Metal GPU through
to an Ollama container, so macOS uses the CPU fallback in this Compose stack.

### Configuration (`.env`)

| Variable | Meaning |
|---|---|
| `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_HOST` | Database, shared by the application and Authentik |
| `AUTHENTIK_POSTGRESQL__HOST`, `AUTHENTIK_POSTGRESQL__NAME`, `AUTHENTIK_POSTGRESQL__USER`, `AUTHENTIK_POSTGRESQL__PASSWORD` | Authentik connection to the same database: must match the four `POSTGRES_*` values (the script keeps them in sync) |
| `LOCAL_JWT_SECRET` | `db-backend`: signs its local tokens (`POST /auth/login`), at least 32 bytes. Generate it with `openssl rand -hex 32` |
| `AUTHENTIK_SECRET_KEY` | Secret used by Authentik to sign its own data. Generate it with `openssl rand -base64 60 \| tr -d "\n"` |
| `AUTHENTIK_OIDC_CLIENT_SECRET` | Secret of the OIDC client used by `grocery-sso-service`. Generate it with `openssl rand -hex 32` |
| `AUTHENTIK_TAG` | Authentik version (default `2025.10.0`) |
| `OLLAMA_TAG` | Ollama image version (default `0.40.22`) |
| `USDA_API_KEY` | Optional, categorizer: USDA FoodData Central key |
| `OLLAMA_URL`, `OLLAMA_MODEL` | Categorizer's Ollama endpoint and model; Compose defaults to `http://ollama:11434` and `llama3.2:3b` |
| `OLLAMA_KEEP_ALIVE`, `OLLAMA_MAX_LOADED_MODELS`, `OLLAMA_NUM_PARALLEL`, `OLLAMA_CONTEXT_LENGTH` | Optional Ollama performance/memory tuning; Compose defaults are `-1` (never unload), `1`, `1` and `4096` |
| `OLLAMA_TIMEOUT`, `CATEGORIZER_TIMEOUT_MS` | Optional: seconds the categorizer waits for the model (default `60`) and milliseconds the orchestrator waits for the categorizer (default `90000`, keep it longer) |
| `OLLAMA_NUM_THREAD` | Optional, categorizer: CPU threads for the model (empty = all the cores Docker sees). On Apple Silicon use the number of performance cores, e.g. `4` on an M1/M2 |
| `OLLAMA_FLASH_ATTENTION`, `OLLAMA_KV_CACHE_TYPE`, `OLLAMA_MAX_TRANSFER_STREAMS` | Optional Ollama acceleration/tuning; defaults are Flash Attention enabled, `q8_0` KV cache and 4 transfer streams |
| `OLLAMA_CPU_SHARES`, `OLLAMA_SHM_SIZE` | Optional container CPU priority and shared-memory settings; defaults are `2048` and `1gb` |
| `HC_UUID`, `SLEEP_MINUTES`, `REQUEST_TIMEOUT` | Healthcheck: UUID of the healthchecks.io check, minutes between two pings (`30`) and timeout of each ping (`10`) |
| `TELEGRAM_BOT_TOKEN` | Optional, Telegram adapter: token of the bot from @BotFather (without it sharing answers `503`) |
| `PUBLIC_HOST` | Host name or IP address the browsers use (default `grolim-server`). The browser-facing URLs below are built from it as `https://${PUBLIC_HOST}/...`, and the TLS certificate is issued for it |
| `OIDC_AUTHORIZE_URL`, `OIDC_END_SESSION_URL`, `OIDC_REDIRECT_URI`, `SSO_PUBLIC_URL` | SSO service and Authentik blueprint: browser-facing login and logout URLs, all under `https://${PUBLIC_HOST}/` |
| `FRONTEND_URL` | SSO service: where the browser goes after login, `https://${PUBLIC_HOST}/grolim/` (the frontend) |
| `PUBLIC_ORCHESTRATOR_URL`, `PUBLIC_SSO_URL` | Optional, frontend and orchestrator API docs: browser-facing paths (defaults to `https://${PUBLIC_HOST}/orchestrator/` and `https://${PUBLIC_HOST}/sso`). Keep the trailing `/` on the orchestrator URL: it is also the page's CSP `connect-src`. They are separate from `SSO_URL`, the internal address used by the orchestrator |
| `TELEGRAM_BOT_USERNAME` | Optional, frontend: username of the bot, adds an *Open the bot* link to the Telegram pop-up |

`.env` is ignored by git: never commit it. Compose refuses to start only if the
whole file is missing: it does not check the single values, so replace every `change-me`
(`make init` does).

## Authentik (SSO)

1. Open <https://grolim-server/auth/if/flow/initial-setup/> and create the admin user (`akadmin`).
   This is done once per database and is stored only in the local Authentik database.

   **Finish it the first time you open the page:** Authentik then blocks it, so nobody else can
   change the administrator's password. From then on *Flow does not apply to current user* is
   normal: log in at <https://grolim-server/auth/if/admin/> instead. If you left the page without
   setting the password, or forgot it, set a new one with:

   ```
   docker compose exec authentik-worker ak changepassword akadmin
   ```
2. Nothing else to click: at startup Authentik applies the blueprint
   `authentik/blueprints/grocery-oidc.yaml`, which creates:
   - the OAuth2/OIDC provider `grocery-sso-provider` (client id `grocery-sso`, confidential client,
     scopes `openid profile email`, RS256 signatures);
   - the application `GroLiM` (slug `grocery`), also set as the default application:
     ordinary users who log in from Authentik's own pages are sent to the app;
   - the login flow `grolim-authentication` ("Welcome to GroLiM!"), the same steps as Authentik's
     default login, set with the title `GroLiM` on the default brand;
   - the only allowed redirect URI: `OIDC_REDIRECT_URI`, i.e. `https://${PUBLIC_HOST}/sso/auth/callback`.

   It also applies `authentik/blueprints/grocery-enrollment.yaml`, which adds **Sign up** to the
   login page: the flow `grocery-enrollment` asks for username, name, email and password (any
   length, for the demo) and creates an *external* user, who can use the app but not the Authentik admin
   interface. Only `akadmin` is an administrator.
3. Check that it works: the discovery document must answer.

```
curl --cacert nginx/certs/ca.crt https://grolim-server/auth/application/o/grocery/.well-known/openid-configuration
```

Useful addresses for the services that use it:

| Purpose | URL |
|---|---|
| Issuer (the `iss` claim of the tokens) | `http://authentik-server:9000/auth/application/o/grocery/` |
| Authorization (opened by the browser) | `https://grolim-server/auth/application/o/authorize/` |
| Token (called by services) | `http://authentik-server:9000/auth/application/o/token/` |
| Public keys (JWKS) | `http://authentik-server:9000/auth/application/o/grocery/jwks/` |

Inside the Compose network services reach Authentik as `http://authentik-server:9000/auth/`, while the
browser reaches it through `https://grolim-server/auth/`. See the README of `grocery-sso-service` for how
this is handled.

## Common operations

```
docker compose logs -f authentik-server     # follow the logs of one service
docker compose stop                          # stop, keep the data
docker compose down                          # remove containers, keep the data
docker compose down -v                       # remove containers AND all data (databases, admin user)
```

If you change `POSTGRES_PASSWORD` after the first start, the existing database keeps the old password:
run `docker compose down -v` to recreate it.

## Notes

- The `change-me` values in `.env.example` are placeholders: `make init` (or `./tools/setup_env.sh`)
  replaces all of them.
- Only ports 80, 443 (nginx) and 5432 (PostgreSQL, for development) are published on the host.
  Internal services (Ollama, categorizer, adapters) are not exposed.

## Authors
- Palmieri Filippo @FilizZPalm
- Radice Lorenzo @radix54

## License
Copyright (C) 2026 Palmieri Filippo, Radice Lorenzo

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.
