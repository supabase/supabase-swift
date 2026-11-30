#!/usr/bin/env bash
# Writes a JWK Set for a local Auth server that signs access tokens with a fresh Ed25519 key.
#
#   scripts/gen-eddsa-signing-key.sh Tests/IntegrationTests/supabase-eddsa/supabase/signing_keys.json
#
# The set holds two keys:
# - An ES256 key with `key_ops: ["verify"]`, first. The CLI reads the first key to mint the local
#   anon and service role keys, and it cannot read an OKP key.
# - An Ed25519 key with `key_ops: ["sign", "verify"]`. Auth signs with the one key whose `key_ops`
#   holds `sign`.
#
# `supabase gen signing-key` makes only ES256 and RS256 keys, so this script uses openssl. Run it
# before `supabase start` in Tests/IntegrationTests/supabase-eddsa. The output is gitignored.
set -euo pipefail

out="${1:?usage: gen-eddsa-signing-key.sh <output path>}"

base64url() {
  base64 | tr '+/' '-_' | tr -d '=\n'
}

# SEC1 DER of a P-256 key: the 32-byte private scalar starts at byte 8, and the encoding ends with
# the 64-byte x || y of the public point.
ec_der="$(mktemp)"
trap 'rm -f "$ec_der"' EXIT
openssl ecparam -name prime256v1 -genkey -noout | openssl ec -outform DER -out "$ec_der" 2>/dev/null
ec_d="$(head -c 39 "$ec_der" | tail -c 32 | base64url)"
ec_x="$(tail -c 64 "$ec_der" | head -c 32 | base64url)"
ec_y="$(tail -c 32 "$ec_der" | base64url)"

# PKCS#8 and SPKI DER of an Ed25519 key end with the raw 32-byte seed and public key.
ed_pem="$(openssl genpkey -algorithm ed25519)"
ed_d="$(openssl pkey -outform DER <<<"$ed_pem" | tail -c 32 | base64url)"
ed_x="$(openssl pkey -pubout -outform DER <<<"$ed_pem" | tail -c 32 | base64url)"

cat >"$out" <<EOF
[
  {
    "kty": "EC",
    "crv": "P-256",
    "alg": "ES256",
    "use": "sig",
    "key_ops": ["verify"],
    "kid": "$(openssl rand -hex 16)",
    "d": "$ec_d",
    "x": "$ec_x",
    "y": "$ec_y"
  },
  {
    "kty": "OKP",
    "crv": "Ed25519",
    "alg": "EdDSA",
    "use": "sig",
    "key_ops": ["sign", "verify"],
    "kid": "$(openssl rand -hex 16)",
    "d": "$ed_d",
    "x": "$ed_x"
  }
]
EOF
