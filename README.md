[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE.md)

# grocery-deploy

| Path | Content |
|---|---|
| `compose.yml` | The services started by `docker compose up` |
| `.env.example` | Template of the service configuration (copy it to `.env`) |
| `database/init/01_schema.sql` | PostgreSQL schema, run automatically the first time the database starts |
| `databasequeries_reference.sql` | Reference SQL for the backend developers (not run automatically) |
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
| `grocery-telegram-adapter` | `ghcr.io/sdegrocerylistmanager/grocery-telegram-adapter` | - | Sends messages with the Telegram bot (internal, port 8005 only inside Docker, no authentication) |
| `grocery-orchestrator` | `ghcr.io/sdegrocerylistmanager/grocery-orchestrator` | HTTPS via nginx | Entry point of the frontend: composes SSO, backend, categorizer and Telegram adapter |
| `grocery-frontend` | `ghcr.io/sdegrocerylistmanager/grocery-frontend` | HTTPS via nginx | Web UI |
| `healthcheck` | `ghcr.io/radix54/healthcheck-myserver` | - | Sends heartbeats to healthchecks.io (needs `HC_UUID`) |
| `homer` | `b4bz/homer` | 6767 | Development tool: page with the links to all the services |
| `portainer` | `portainer/portainer-ce` | 9444 | Development tool: state and logs of the containers |

Each of our services has its own repository with its own CI, which publishes the image for
`linux/amd64` and `linux/arm64` (Apple Silicon).

## Quick start

Requirements: Git, Docker with Docker Compose, and Make. On Windows, the Makefile uses
PowerShell for host filesystem operations; PowerShell is included with current Windows versions.

```
git clone --recurse-submodules https://github.com/SDEgrocerylistmanager/grocery-deploy.git
cd grocery-deploy
make init                    # Docker creates .env and TLS files, then copies them here
docker compose up -d
docker compose ps           # wait until the containers are "healthy"
```

`make init` only requires Docker (and Make). It runs `Dockerfile.init` in a temporary
container, so secret and certificate generation behaves the same with Docker Desktop on
Windows, Linux, Intel macOS, and Apple Silicon macOS. The existing `.env` and TLS files
are replaced by newly generated files; run it only when reinitializing the deployment.

Then open <https://localhost/grolim/> and press **Log in**. The first browser visit requires trusting the local CA generated below.

- **users** press **Sign up** on the login page and create their own account (username, name,
  email, password of any length). They are ordinary users, with no access to the
  Authentik admin interface;
- **the administrator** creates the user `akadmin` once, at
  <https://localhost/auth/if/flow/initial-setup/> (see [Authentik](#authentik-sso)). Use it only to
  manage Authentik (<https://localhost/auth/if/admin/>), not as an everyday account.

If you cloned without `--recurse-submodules`, the folder `database/` is empty:
run `git submodule update --init`.

**Optional, local language model:** with [Ollama](https://ollama.com/download) installed and
running, `./tools/setup_env.sh --ollama` downloads a small model (about 2 GB) and enables it in
`.env`, also when `.env` already exists (nothing else is changed). The categorizer then asks it
about the items that USDA and its keyword rules do not know. Without it those items go to `Other`.
On Linux, Ollama must also listen on an address the containers can reach (`OLLAMA_HOST=0.0.0.0`;
keep port 11434 closed to the outside).

`./tools/setup_env.sh` refuses to overwrite an existing `.env`. With `--force` it does, but then
run `docker compose down -v` too: the database keeps the password it was created with.

## HTTPS reverse proxy

The nginx container is the only published web entrypoint. Port 80 serves Homer; HTTPS uses one
origin with path-based routing:

| Service | URL |
|---|---|
| Homer | `http://localhost/` or `https://localhost/` |
| Frontend | `https://localhost/grolim/` |
| Orchestrator | `https://localhost/orchestrator/` |
| SSO | `https://localhost/sso/` |
| API | `https://localhost/api/docs` |
| Authentik | `https://localhost/auth/` |
| Portainer | `https://localhost/portainer/` |

Generate the local CA and server certificates before starting Compose:

```
./tools/create_tls_certificates.sh
docker compose up -d
```

The script enables the hybrid `X25519MLKEM768` post-quantum key exchange when the nginx image
uses OpenSSL 3.5 or newer, and also creates an ML-DSA-65 server certificate. Install
`nginx/certs/ca.crt` in the client trust store. Path-based routing avoids service-specific DNS
records; clients only need to resolve the one host used for the deployment.

The PostgreSQL port remains `5432` for non-HTTP database access. The application web ports are
not published on the host; nginx reaches them over the Compose network.

The first start takes about 30 seconds more: until Authentik has applied the blueprint, the
discovery document below answers `404`.

### Configuration (`.env`)

| Variable | Meaning |
|---|---|
| `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_HOST` | Database, shared by the application and Authentik |
| `AUTHENTIK_POSTGRESQL__HOST`, `AUTHENTIK_POSTGRESQL__NAME`, `AUTHENTIK_POSTGRESQL__USER`, `AUTHENTIK_POSTGRESQL__PASSWORD` | Authentik connection to the same database: must match the four `POSTGRES_*` values (the script keeps them in sync) |
| `LOCAL_JWT_SECRET` | `db-backend`: signs its local tokens (`POST /auth/login`), at least 32 bytes. Generate it with `openssl rand -hex 32` |
| `AUTHENTIK_SECRET_KEY` | Secret used by Authentik to sign its own data. Generate it with `openssl rand -base64 60 \| tr -d "\n"` |
| `AUTHENTIK_OIDC_CLIENT_SECRET` | Secret of the OIDC client used by `grocery-sso-service`. Generate it with `openssl rand -hex 32` |
| `AUTHENTIK_TAG` | Authentik version (default `2025.10.0`) |
| `USDA_API_KEY` | Optional, categorizer: USDA FoodData Central key |
| `OLLAMA_URL`, `OLLAMA_MODEL` | Optional, categorizer: local language model (empty URL = not used), set by `setup_env.sh --ollama` |
| `TELEGRAM_BOT_TOKEN` | Optional, Telegram adapter: token of the bot from @BotFather (without it sharing answers `503`) |
| `FRONTEND_URL` | SSO service: where the browser goes after login, `https://grolim-server/grolim/` (the frontend) |
| `PUBLIC_ORCHESTRATOR_URL`, `PUBLIC_SSO_URL` | Optional, frontend: browser-facing paths (defaults to `https://grolim-server/orchestrator` and `https://grolim-server/sso`). They are separate from `SSO_URL`, the internal address used by the orchestrator |
| `TELEGRAM_BOT_USERNAME` | Optional, frontend: username of the bot, adds an *Open the bot* link to the Telegram pop-up |

`.env` is ignored by git: never commit it. Compose refuses to start if a required secret is missing.

## Authentik (SSO)

1. Open <https://localhost/auth/if/flow/initial-setup/> and create the admin user (`akadmin`).
   This is done once per database and is stored only in the local Authentik database.
2. Nothing else to click: at startup Authentik applies the blueprint
   `authentik/blueprints/grocery-oidc.yaml`, which creates:
   - the OAuth2/OIDC provider `grocery-sso-provider` (client id `grocery-sso`, confidential client,
     scopes `openid profile email`, RS256 signatures);
   - the application `Grocery List Manager` (slug `grocery`);
   - the only allowed redirect URI: `https://grolim-server/sso/auth/callback`.

   It also applies `authentik/blueprints/grocery-enrollment.yaml`, which adds **Sign up** to the
   login page: the flow `grocery-enrollment` asks for username, name, email and password (any
   length, for the demo) and creates an *external* user, who can use the app but not the Authentik admin
   interface. Only `akadmin` is an administrator.
3. Check that it works: the discovery document must answer.

```
curl --cacert nginx/certs/ca.crt https://localhost/auth/application/o/grocery/.well-known/openid-configuration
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

- The `change-me` values in `.env.example` are placeholders: `./tools/setup_env.sh` replaces all of
  them. `./tools/gen_auth_secrets.sh` only prints two new Authentik secrets, for whoever edits `.env` by hand.
- Ports 5432, 9000 and 9443 are published on the host for development. Internal services
  (categorizer, adapters) will not be exposed.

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
