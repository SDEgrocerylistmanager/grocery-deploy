#!/bin/sh

set -eo pipefail

echo "AUTHENTIK_SECRET_KEY"
openssl rand -base64 32 | tr -d '\n'
echo ""
echo "AUTHENTIK_OIDC_CLIENT_SECRET"
openssl rand -hex 32
