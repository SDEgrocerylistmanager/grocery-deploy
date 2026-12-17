[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE.md)

# grocery-deploy

| Path | Content |
|---|---|
| `compose.yml` | The services started by `docker compose up` |
| `compose.nvidia.yml`, `compose.amd.yml`, `compose.vulkan.yml` | Optional GPU acceleration overlays; never loaded automatically |
| `.env.example` | Template of the service configuration (copy it to `.env`) |
| `database/` | Submodule with the `database` repository: `database/init/` (schema and seed) runs automatically the first time PostgreSQL starts |
| `tools/setup_env.sh` | Creates `.env` from `.env.example` with random secrets |
| `tools/gen_auth_secrets.sh` | Prints new Authentik secrets, for editing `.env` by hand |
| `homer/config.yml` | Links shown by the Homer dashboard |
| `Makefile` | `make init` enables the commit message hook |
| `authentik/blueprints/grocery-oidc.yaml` | Authentik blueprint: creates the OIDC provider and application |
| `authentik/blueprints/grocery-enrollment.yaml` | Authentik blueprint: the *Sign up* flow, so users create their own account |

## Services started today

| Service | Image | Port | Role |
|---|---|---|---|
| `postgres` | `postgres:16` | 5432 | Database of the application (schema from `database/init/`) |
| `authentik-server` | `ghcr.io/goauthentik/server` | 9000, 9443 | SSO provider: login pages and OIDC endpoints |
| `authentik-worker` | `ghcr.io/goauthentik/server` | - | Authentik background tasks, applies the blueprint |
| `grocery-sso-service` | `ghcr.io/sdegrocerylistmanager/grocery-sso-service` | 8002 | OIDC login with Authentik and JWT validation |
| `db-backend` | `ghcr.io/sdegrocerylistmanager/db-backend` | 8080 | REST API over the application database |
| `grocery-categorizer` | `ghcr.io/sdegrocerylistmanager/grocery-categorizer` | - | Assigns items to supermarket departments (internal, port 8003 only inside Docker) |
| `ollama` | `ollama/ollama` | - | Local language model server for the categorizer (internal, port 11434 only inside Docker) |
| `grocery-telegram-adapter` | `ghcr.io/sdegrocerylistmanager/grocery-telegram-adapter` | - | Sends messages with the Telegram bot (internal, port 8005 only inside Docker, no authentication) |
| `grocery-orchestrator` | `ghcr.io/sdegrocerylistmanager/grocery-orchestrator` | 8004 | Entry point of the frontend: composes SSO, backend, categorizer and Telegram adapter |
| `grocery-frontend` | `ghcr.io/sdegrocerylistmanager/grocery-frontend` | 8000 | Web UI: open <http://localhost:8000> and log in |
| `healthcheck` | `ghcr.io/radix54/healthcheck-myserver` | - | Sends heartbeats to healthchecks.io (needs `HC_UUID`) |
| `homer` | `b4bz/homer` | 6767 | Development tool: page with the links to all the services |
| `portainer` | `portainer/portainer-ce` | 9444 | Development tool: state and logs of the containers |

Each of our services has its own repository with its own CI, which publishes the image for
`linux/amd64` and `linux/arm64` (Apple Silicon).

## Quick start

Requirements: Git, Docker with Docker Compose, `openssl`.

```
git clone --recurse-submodules https://github.com/SDEgrocerylistmanager/grocery-deploy.git
cd grocery-deploy
./tools/setup_env.sh        # creates .env with random secrets
docker compose up -d
docker compose ps           # wait until the containers are "healthy"
```

Then open <http://localhost:8000> and press **Log in**:

- **users** press **Sign up** on the login page and create their own account (username, name,
  email, password of any length). They are ordinary users, with no access to the
  Authentik admin interface;
- **the administrator** creates the user `akadmin` once, at
  <http://localhost:9000/if/flow/initial-setup/> (see [Authentik](#authentik-sso)). Use it only to
  manage Authentik (<http://localhost:9000/if/admin/>), not as an everyday account.

If you cloned without `--recurse-submodules`, the folder `database/` is empty:
run `git submodule update --init`.

**Local language model:** Compose starts Ollama and downloads the model named by `OLLAMA_MODEL`
on the first run. The model is stored in the `ollamadata` volume. The categorizer asks it about
items that USDA and its keyword rules do not know; without a usable model those items go to
`Other`. At startup the categorizer loads the model into memory and it stays there
(`OLLAMA_KEEP_ALIVE=-1`), so the first *Categorize* does not wait for it. It takes about 3 GB of
RAM: give Docker Desktop at least 6 GB (Settings → Resources). On Apple Silicon also set
`OLLAMA_NUM_THREAD` to the number of performance cores (4 on an M1/M2): with the efficiency
cores too the model is about 3 times slower.

`./tools/setup_env.sh` refuses to overwrite an existing `.env`. With `--force` it does, but then
run `docker compose down -v` too: the database keeps the password it was created with.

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
| `FRONTEND_URL` | SSO service: where the browser goes after login, `http://localhost:8000/` (the frontend) |
| `PUBLIC_ORCHESTRATOR_URL`, `PUBLIC_SSO_URL` | Optional, frontend: orchestrator and SSO service as the **browser** reaches them (defaults `http://localhost:8004`, `http://localhost:8002`). They are separate from `SSO_URL`, the internal address used by the orchestrator |
| `TELEGRAM_BOT_USERNAME` | Optional, frontend: username of the bot, adds an *Open the bot* link to the Telegram pop-up |

`.env` is ignored by git: never commit it. Compose refuses to start if a required secret is missing.

## Authentik (SSO)

1. Open <http://localhost:9000/if/flow/initial-setup/> and create the admin user (`akadmin`).
   This is done once per database and is stored only in the local Authentik database.
2. Nothing else to click: at startup Authentik applies the blueprint
   `authentik/blueprints/grocery-oidc.yaml`, which creates:
   - the OAuth2/OIDC provider `grocery-sso-provider` (client id `grocery-sso`, confidential client,
     scopes `openid profile email`, RS256 signatures);
   - the application `Grocery List Manager` (slug `grocery`);
   - the only allowed redirect URI: `http://localhost:8002/auth/callback`.

   It also applies `authentik/blueprints/grocery-enrollment.yaml`, which adds **Sign up** to the
   login page: the flow `grocery-enrollment` asks for username, name, email and password (any
   length, for the demo) and creates an *external* user, who can use the app but not the Authentik admin
   interface. Only `akadmin` is an administrator.
3. Check that it works: the discovery document must answer.

```
curl http://localhost:9000/application/o/grocery/.well-known/openid-configuration
```

Useful addresses for the services that use it:

| Purpose | URL |
|---|---|
| Issuer (the `iss` claim of the tokens) | `http://localhost:9000/application/o/grocery/` |
| Authorization (opened by the browser) | `http://localhost:9000/application/o/authorize/` |
| Token (called by services) | `http://localhost:9000/application/o/token/` |
| Public keys (JWKS) | `http://localhost:9000/application/o/grocery/jwks/` |

Inside the Compose network services reach Authentik as `http://authentik-server:9000`, while the
browser and the `iss` claim use `localhost:9000`. See the README of `grocery-sso-service` for how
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

- The `change-me` values in `.env.example` are placeholders: `./tools/setup_env.sh` replaces all of
  them. `./tools/gen_auth_secrets.sh` only prints two new Authentik secrets, for whoever edits `.env` by hand.
- Ports 5432, 9000 and 9443 are published on the host for development. Internal services
  (Ollama, categorizer, adapters) will not be exposed.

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
