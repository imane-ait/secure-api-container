#!/usr/bin/env bash
# Health check for the FleetOps stack (through Nginx, over HTTPS).
# Exit code: 0 = all healthy, 1 = at least one endpoint failed, 2 = bad setup.
set -euo pipefail

BASE_URL="${BASE_URL:-https://localhost:8443}"
CA_CERT="${CA_CERT:-certs/root-ca.crt}"
ENDPOINTS=("/health" "/ready" "/vehicles/")
RETRIES=5
DELAY=2

check() {
  local url="$1" code attempt
  for attempt in $(seq 1 "$RETRIES"); do
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 --cacert "$CA_CERT" "$url" || true)
    if [[ "$code" == "200" ]]; then
      echo "OK    $code  $url"
      return 0
    fi
    sleep "$DELAY"
  done
  echo "FAIL  $code  $url (after $RETRIES attempts)" >&2
  return 1
}

[[ -f "$CA_CERT" ]] || { echo "CA certificate not found: $CA_CERT" >&2; exit 2; }

failed=0
for path in "${ENDPOINTS[@]}"; do
  check "${BASE_URL}${path}" || failed=1
done

if (( failed )); then
  echo "Health check FAILED" >&2
  exit 1
fi
echo "All endpoints healthy"
