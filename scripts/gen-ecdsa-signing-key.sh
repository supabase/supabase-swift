#!/usr/bin/env bash
# Writes a JWK Set for a local Auth server that signs access tokens with a fresh ECDSA key on
# P-384 (ES384) or P-521 (ES512).
#
#   scripts/gen-ecdsa-signing-key.sh ES384 Tests/IntegrationTests/supabase-variants/supabase/signing_keys.es384.json
#   scripts/gen-ecdsa-signing-key.sh ES512 Tests/IntegrationTests/supabase-variants/supabase/signing_keys.es512.json
#
# The set holds two keys:
# - An ES256 key with `key_ops: ["verify"]`, first. The CLI reads the first key to mint the local
#   anon and service role keys.
# - The P-384 or P-521 key with `key_ops: ["sign", "verify"]`. Auth signs with the one key whose
#   `key_ops` holds `sign`.
#
# `supabase gen signing-key` makes only ES256 and RS256 keys, so this script uses openssl. Run it
# before `supabase start` (the es384 and es512 variants' SETUP does). The output is gitignored.
set -euo pipefail

alg="${1:?usage: gen-ecdsa-signing-key.sh <ES384|ES512> <output path>}"
out="${2:?usage: gen-ecdsa-signing-key.sh <ES384|ES512> <output path>}"

case "$alg" in
  ES384) curve="secp384r1" crv="P-384" size=48 ;;
  ES512) curve="secp521r1" crv="P-521" size=66 ;;
  *)
    echo "gen-ecdsa-signing-key.sh: unsupported algorithm '$alg' (use ES384 or ES512)." >&2
    exit 1
    ;;
esac

base64url() {
  base64 | tr '+/' '-_' | tr -d '=\n'
}

p256_der="$(mktemp)"
signing_der="$(mktemp)"
trap 'rm -f "$p256_der" "$signing_der"' EXIT

# SEC1 DER of a P-256 key: the 32-byte private scalar starts at byte 7, and the encoding ends with
# the 64-byte x || y of the public point.
openssl ecparam -name prime256v1 -genkey -noout | openssl ec -outform DER -out "$p256_der" 2>/dev/null
p256_d="$(head -c 39 "$p256_der" | tail -c 32 | base64url)"
p256_x="$(tail -c 64 "$p256_der" | head -c 32 | base64url)"
p256_y="$(tail -c 32 "$p256_der" | base64url)"

# For P-384 and P-521 the SEQUENCE length takes two bytes, so the scalar starts at byte 8.
openssl ecparam -name "$curve" -genkey -noout | openssl ec -outform DER -out "$signing_der" 2>/dev/null
signing_d="$(head -c $((8 + size)) "$signing_der" | tail -c "$size" | base64url)"
signing_x="$(tail -c $((2 * size)) "$signing_der" | head -c "$size" | base64url)"
signing_y="$(tail -c "$size" "$signing_der" | base64url)"

cat >"$out" <<EOF
[
  {
    "kty": "EC",
    "crv": "P-256",
    "alg": "ES256",
    "use": "sig",
    "key_ops": ["verify"],
    "kid": "$(openssl rand -hex 16)",
    "d": "$p256_d",
    "x": "$p256_x",
    "y": "$p256_y"
  },
  {
    "kty": "EC",
    "crv": "$crv",
    "alg": "$alg",
    "use": "sig",
    "key_ops": ["sign", "verify"],
    "kid": "$(openssl rand -hex 16)",
    "d": "$signing_d",
    "x": "$signing_x",
    "y": "$signing_y"
  }
]
EOF
