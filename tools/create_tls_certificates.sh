#!/usr/bin/env bash
set -Eeuo pipefail

# Create a local CA and a multi-SAN certificate set for the nginx reverse proxy.
# The ECDSA pair keeps ordinary browsers compatible. The ML-DSA pair is selected
# by PQ-capable TLS 1.3 clients. The session key exchange is configured in nginx
# with the hybrid X25519MLKEM768 group.

base_hostname="${1:-grolim-server}"
output_dir="${2:-nginx/certs}"

if [[ "${3:-}" != "--force" && -e "$output_dir/ca.key" ]]; then
    printf 'Refusing to overwrite existing keys in %s. Use --force as the third argument.\n' "$output_dir" >&2
    exit 1
fi

mkdir -p "$output_dir"
chmod 700 "$output_dir"

if ! openssl list -public-key-algorithms 2>/dev/null | grep -q 'ML-DSA-65'; then
    printf 'This script requires OpenSSL 3.5 or newer with ML-DSA-65 support.\n' >&2
    openssl version >&2
    exit 1
fi

config_file="$(mktemp)"
serial_file="${output_dir}/ca.srl"
cleanup() {
    rm -f "$config_file" "$serial_file"
}
trap cleanup EXIT

cat > "$config_file" <<EOF
[ req ]
distinguished_name = req_distinguished_name
req_extensions = v3_req
prompt = no

[ req_distinguished_name ]
CN = ${base_hostname}

[ v3_req ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[ alt_names ]
DNS.1 = ${base_hostname}
DNS.2 = localhost
DNS.3 = homer.${base_hostname}
DNS.4 = homer.localhost
DNS.5 = app.${base_hostname}
DNS.6 = app.localhost
DNS.7 = orchestrator.${base_hostname}
DNS.8 = orchestrator.localhost
DNS.9 = sso.${base_hostname}
DNS.10 = sso.localhost
DNS.11 = api.${base_hostname}
DNS.12 = api.localhost
DNS.13 = auth.${base_hostname}
DNS.14 = auth.localhost
DNS.15 = portainer.${base_hostname}
DNS.16 = portainer.localhost
IP.1 = 127.0.0.1
IP.2 = ::1
EOF

openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 \
    -out "$output_dir/ca.key"
chmod 600 "$output_dir/ca.key"
openssl req -x509 -new -sha256 -days 3650 \
    -key "$output_dir/ca.key" \
    -subj "/CN=${base_hostname} local TLS CA" \
    -addext 'basicConstraints=critical,CA:true,pathlen:1' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -out "$output_dir/ca.crt"

openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 \
    -out "$output_dir/server.key"
chmod 600 "$output_dir/server.key"
openssl req -new -sha256 -key "$output_dir/server.key" \
    -config "$config_file" -out "$output_dir/server.csr"
openssl x509 -req -sha256 -days 825 \
    -in "$output_dir/server.csr" \
    -CA "$output_dir/ca.crt" -CAkey "$output_dir/ca.key" \
    -CAcreateserial -extfile "$config_file" -extensions v3_req \
    -out "$output_dir/server.crt"

openssl genpkey -algorithm ML-DSA-65 -out "$output_dir/server-mldsa65.key"
chmod 600 "$output_dir/server-mldsa65.key"
openssl req -new -key "$output_dir/server-mldsa65.key" \
    -config "$config_file" -out "$output_dir/server-mldsa65.csr"
openssl x509 -req -days 825 \
    -in "$output_dir/server-mldsa65.csr" \
    -CA "$output_dir/ca.crt" -CAkey "$output_dir/ca.key" \
    -CAcreateserial -extfile "$config_file" -extensions v3_req \
    -out "$output_dir/server-mldsa65.crt"

rm -f "$output_dir"/*.csr "$output_dir"/*.srl
chmod 644 "$output_dir"/*.crt

printf '\nCreated certificates in %s\n' "$output_dir"
printf 'CA certificate: %s/ca.crt\n' "$output_dir"
printf 'Install ca.crt in the clients trust store before using the HTTPS URLs.\n'
printf 'Hostnames include %s and its service subdomains, plus *.localhost aliases.\n' "$base_hostname"
