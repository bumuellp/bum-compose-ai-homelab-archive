#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

if [[ ! -f "$ENV_FILE" ]]; then
    echo "Error: Missing $ENV_FILE" >&2
    echo "Create scripts/.env with jwt_secret and jwt_iss." >&2
    exit 1
fi

set -a
# shellcheck disable=SC1090
source <(sed 's/\r$//' "$ENV_FILE")
set +a

JWT_SECRET="${jwt_secret:-${JWT_SECRET:-}}"
JWT_ISS="${jwt_iss:-${JWT_ISS:-}}"
JWT_EXP_SECONDS="${jwt_exp_seconds:-${JWT_EXP_SECONDS:-3600}}"
JWT_MAX_EXP_SECONDS=31536000

if [[ ! "$JWT_EXP_SECONDS" =~ ^[0-9]+$ ]] || ((JWT_EXP_SECONDS < 1)); then
    echo "Error: jwt_exp_seconds must be a positive integer" >&2
    exit 1
fi

if ((JWT_EXP_SECONDS > JWT_MAX_EXP_SECONDS)); then
    echo "Error: jwt_exp_seconds must not exceed $JWT_MAX_EXP_SECONDS seconds" >&2
    exit 1
fi

if [[ -z "$JWT_SECRET" ]]; then
    echo "Error: jwt_secret (or JWT_SECRET) is missing in $ENV_FILE" >&2
    exit 1
fi

if [[ -z "$JWT_ISS" ]]; then
    echo "Error: jwt_iss (or JWT_ISS) is missing in $ENV_FILE" >&2
    exit 1
fi

JWT_TOKEN="$({
    JWT_SECRET="$JWT_SECRET" JWT_ISS="$JWT_ISS" JWT_EXP_SECONDS="$JWT_EXP_SECONDS" python3 - <<'PY'
import base64
import hashlib
import hmac
import json
import os
import time

def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode('ascii')

secret = os.environ['JWT_SECRET'].encode('utf-8')
iss = os.environ['JWT_ISS']
exp_seconds = int(os.environ['JWT_EXP_SECONDS'])
now = int(time.time())

header = {'alg': 'HS512', 'typ': 'JWT'}
payload = {
    'iss': iss,
    'iat': now,
    'exp': now + exp_seconds,
}

h = b64url(json.dumps(header, separators=(',', ':')).encode('utf-8'))
p = b64url(json.dumps(payload, separators=(',', ':')).encode('utf-8'))
sig = b64url(hmac.new(secret, f'{h}.{p}'.encode('ascii'), hashlib.sha512).digest())

print(f'{h}.{p}.{sig}')
PY
})"

echo "$JWT_TOKEN"
