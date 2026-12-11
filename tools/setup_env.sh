#!/bin/sh
# Creates .env from .env.example and fills every secret with a random value.
#
#   ./tools/setup_env.sh           create .env (refuses if it already exists)
#   ./tools/setup_env.sh --force   overwrite an existing .env
#   ./tools/setup_env.sh --ollama  also download the local model (about 2 GB) and
#                                  enable it; if .env exists, change only that
#
# Overwriting .env on a stack that already ran is dangerous: the database keeps
# its old password and Authentik its old secret key. In that case also run
# "docker compose down -v" (it deletes all data, including the Authentik admin).

set -eu

cd "$(dirname "$0")/.."

FORCE=0
OLLAMA=0
for arg in "$@"; do
    case "$arg" in
        --force) FORCE=1 ;;
        --ollama) OLLAMA=1 ;;
        -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $arg (use --force, --ollama or --help)" >&2; exit 2 ;;
    esac
done

if [ ! -f .env.example ]; then
    echo "Error: .env.example not found in $(pwd)" >&2
    exit 1
fi

# Value of a key in a file
value_of() {
    grep -E "^$1=" "$2" | head -n 1 | cut -d= -f2-
}

# Sets a key in .env: replaces its line, or adds it if it is missing
set_env() {
    ENV_TMP=$(mktemp)
    KEY=$1 VALUE=$2 awk '
        index($0, ENVIRON["KEY"] "=") == 1 { if (!done) print ENVIRON["KEY"] "=" ENVIRON["VALUE"]; done = 1; next }
        { print }
        END { if (!done) print ENVIRON["KEY"] "=" ENVIRON["VALUE"] }
    ' .env > "$ENV_TMP"
    cat "$ENV_TMP" > .env # keeps the permissions of .env
    rm -f "$ENV_TMP"
}

enable_ollama() {
    set_env OLLAMA_MODEL "$OLLAMA_MODEL"
    # The address of this computer as seen from the containers
    set_env OLLAMA_URL http://host.docker.internal:11434
    echo "Enabled the local model $OLLAMA_MODEL in .env."
}

# Download the model first: if this fails, .env is not touched
if [ "$OLLAMA" -eq 1 ]; then
    if ! command -v ollama >/dev/null 2>&1; then
        echo "Error: Ollama is not installed. Get it from https://ollama.com/download" >&2
        exit 1
    fi
    OLLAMA_MODEL=
    if [ -f .env ]; then OLLAMA_MODEL=$(value_of OLLAMA_MODEL .env); fi
    OLLAMA_MODEL=${OLLAMA_MODEL:-$(value_of OLLAMA_MODEL .env.example)}
    if ! ollama pull "$OLLAMA_MODEL"; then
        echo "Error: could not download $OLLAMA_MODEL. Is Ollama running?" >&2
        exit 1
    fi
    if [ -f .env ] && [ "$FORCE" -ne 1 ]; then
        enable_ollama
        echo "Next: docker compose up -d"
        exit 0
    fi
fi

if [ -f .env ] && [ "$FORCE" -ne 1 ]; then
    echo "Error: .env already exists. Use --force to overwrite it" >&2
    echo "(then run 'docker compose down -v' if the stack already ran)." >&2
    exit 1
fi

if ! command -v openssl >/dev/null 2>&1; then
    echo "Error: openssl is required to generate the secrets" >&2
    exit 1
fi

# Hex only for the database password: it is also used inside connection URLs
POSTGRES_PASSWORD=$(openssl rand -hex 24)
AUTHENTIK_SECRET_KEY=$(openssl rand -base64 60 | tr -d '\n')
AUTHENTIK_OIDC_CLIENT_SECRET=$(openssl rand -hex 32)
LOCAL_JWT_SECRET=$(openssl rand -hex 32)

# Authentik shares the app database: copy the same host, name, user and password
AUTHENTIK_POSTGRESQL__HOST=$(value_of POSTGRES_HOST .env.example)
AUTHENTIK_POSTGRESQL__NAME=$(value_of POSTGRES_DB .env.example)
AUTHENTIK_POSTGRESQL__USER=$(value_of POSTGRES_USER .env.example)
AUTHENTIK_POSTGRESQL__PASSWORD=$POSTGRES_PASSWORD

export POSTGRES_PASSWORD AUTHENTIK_SECRET_KEY AUTHENTIK_OIDC_CLIENT_SECRET LOCAL_JWT_SECRET \
    AUTHENTIK_POSTGRESQL__HOST AUTHENTIK_POSTGRESQL__NAME AUTHENTIK_POSTGRESQL__USER \
    AUTHENTIK_POSTGRESQL__PASSWORD

# Rewrite only these keys, keep every other line (comments included) as it is.
# Values are passed through ENVIRON, so characters like / + = are safe.
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
awk '
BEGIN {
    n = split("POSTGRES_PASSWORD AUTHENTIK_SECRET_KEY AUTHENTIK_OIDC_CLIENT_SECRET LOCAL_JWT_SECRET AUTHENTIK_POSTGRESQL__HOST AUTHENTIK_POSTGRESQL__NAME AUTHENTIK_POSTGRESQL__USER AUTHENTIK_POSTGRESQL__PASSWORD", keys, " ")
    for (i = 1; i <= n; i++) set[keys[i]] = 1
}
{
    eq = index($0, "=")
    if ($0 !~ /^#/ && eq > 0) {
        key = substr($0, 1, eq - 1)
        if (key in set) { print key "=" ENVIRON[key]; next }
    }
    print
}
' .env.example > "$TMP"

if grep -q '=change-me$' "$TMP"; then
    echo "Error: some values are still 'change-me':" >&2
    grep '=change-me$' "$TMP" >&2
    exit 1
fi

mv "$TMP" .env
trap - EXIT
chmod 600 .env

echo "Created .env with new random secrets."
if [ "$OLLAMA" -eq 1 ]; then enable_ollama; fi
echo "Optional: add USDA_API_KEY and TELEGRAM_BOT_TOKEN to .env."

if [ ! -f database/init/init_tables.sql ]; then
    echo
    echo "Warning: the git submodule database/ is missing. Run:"
    echo "  git submodule update --init"
fi

echo
echo "Next: docker compose up -d"
