#!/usr/bin/env bash
set -Eeuo pipefail

# Docker image tags cannot contain underscores; the repository directory name does.
export COMPOSE_PROJECT_NAME=smart-attachment-ci

: "\${POSTGRES_DB:=internship_db}"
: "\${POSTGRES_USER:=internship_user}"
: "\${POSTGRES_PASSWORD:=ci-only-db-password}"
: "\${SPRING_DATASOURCE_URL:=jdbc:postgresql://db:5432/internship_db}"
: "\${SPRING_DATASOURCE_USERNAME:=$POSTGRES_USER}"
: "\${SPRING_DATASOURCE_PASSWORD:=$POSTGRES_PASSWORD}"
: "\${KEYCLOAK_DB_NAME:=keycloak}"
: "\${KEYCLOAK_DB_USER:=keycloak}"
: "\${KEYCLOAK_DB_PASSWORD:=ci-only-keycloak-db-password}"
: "\${KEYCLOAK_ADMIN_USERNAME:=ci-admin}"
: "\${KEYCLOAK_ADMIN_PASSWORD:=ci-only-admin-password}"
: "\${KEYCLOAK_ISSUER_URI:=http://localhost:8180/realms/smart-attachment}"
: "\${KEYCLOAK_API_AUDIENCE:=smart-attachment-api}"
: "\${SPRING_MAIL_HOST:=localhost}"
: "\${SPRING_MAIL_PORT:=587}"
: "\${SPRING_MAIL_USERNAME:=}"
: "\${SPRING_MAIL_PASSWORD:=}"
: "\${AFRICASTALKING_API_KEY:=}"
: "\${AFRICASTALKING_USERNAME:=sandbox}"
: "\${SENTRY_DSN:=}"
: "\${SENTRY_ENVIRONMENT:=ci}"
: "\${SENTRY_RELEASE:=}"

cleanup() {
  docker compose down --volumes --remove-orphans
}
trap cleanup EXIT

fail() {
  echo "ERROR: $*" >&2
  docker compose ps >&2 || true
  docker compose logs --no-color --tail=120 keycloak keycloak-db app >&2 || true
  exit 1
}

wait_for_url() {
  local url="$1"
  local description="$2"
  local attempts="\${3:-60}"
  for ((i=1; i<=attempts; i++)); do
    if curl --fail --silent --show-error "$url" >/dev/null 2>&1; then
      echo "Ready: $description"
      return 0
    fi
    sleep 5
  done
  fail "Timed out waiting for $description ($url)"
}

echo "Starting isolated PostgreSQL, Keycloak and API stack..."
if ! docker compose up --build --detach; then
  echo "Compose startup failed; collecting service diagnostics before cleanup." >&2
  docker compose ps >&2 || true
  docker compose logs --no-color --tail=160 keycloak keycloak-db >&2 || true
  fail "Docker Compose stack failed to start"
fi

wait_for_url "http://localhost:8180/realms/smart-attachment/.well-known/openid-configuration" "Keycloak readiness and imported realm discovery" 90

discovery="$(curl --fail --silent --show-error \
  http://localhost:8180/realms/smart-attachment/.well-known/openid-configuration)"
issuer="$(jq -r '.issuer // empty' <<<"$discovery")"
jwks_uri="$(jq -r '.jwks_uri // empty' <<<"$discovery")"
token_endpoint="$(jq -r '.token_endpoint // empty' <<<"$discovery")"

[[ "$issuer" == "$KEYCLOAK_ISSUER_URI" ]] || fail "Unexpected issuer: $issuer"
[[ -n "$jwks_uri" && -n "$token_endpoint" ]] || fail "OIDC discovery omitted JWKS or token endpoint"

echo "OIDC issuer and discovery endpoints verified."

# Use Keycloak's admin CLI inside the container; credentials remain in the
# ephemeral workflow environment and are never printed or committed.
docker compose exec -T keycloak /opt/keycloak/bin/kcadm.sh config credentials \
  --server http://localhost:8080 \
  --realm master \
  --user "$KEYCLOAK_ADMIN_USERNAME" \
  --password "$KEYCLOAK_ADMIN_PASSWORD" >/dev/null

realm="$(docker compose exec -T keycloak /opt/keycloak/bin/kcadm.sh get realms/smart-attachment)"
[[ "$(jq -r '.enabled' <<<"$realm")" == "true" ]] || fail "Imported realm is disabled"

client="$(docker compose exec -T keycloak /opt/keycloak/bin/kcadm.sh get clients -r smart-attachment -q clientId=smart-attachment-frontend)"
[[ "$(jq 'length' <<<"$client")" -eq 1 ]] || fail "Expected exactly one SPA client"
[[ "$(jq -r '.[0].publicClient' <<<"$client")" == "true" ]] || fail "SPA client must be public"
[[ "$(jq -r '.[0].standardFlowEnabled' <<<"$client")" == "true" ]] || fail "SPA Authorization Code flow is disabled"
[[ "$(jq -r '.[0].directAccessGrantsEnabled' <<<"$client")" == "false" ]] || fail "SPA direct access grants must remain disabled"
[[ "$(jq -r '.[0].attributes["pkce.code.challenge.method"]' <<<"$client")" == "S256" ]] || fail "SPA PKCE method is not S256"

roles="$(docker compose exec -T keycloak /opt/keycloak/bin/kcadm.sh get roles -r smart-attachment)"
for role in STUDENT COMPANY SUPERVISOR ADMIN; do
  jq -e --arg role "$role" '.[] | select(.name == $role)' <<<"$roles" >/dev/null \
    || fail "Missing Keycloak realm role: $role"
done

echo "Realm, SPA client, PKCE policy and four platform roles verified."

# The API must reject absent and malformed credentials at its stateless
# security boundary. Do not log or persist bearer tokens in this smoke test.
wait_for_url "http://localhost:8080/actuator/health" "Spring Boot API health" 90
status="$(curl --silent --output /dev/null --write-out '%{http_code}' \
  http://localhost:8080/api/applications/mine)"
[[ "$status" == "401" ]] || fail "Unauthenticated API request returned $status, expected 401"

status="$(curl --silent --output /dev/null --write-out '%{http_code}' \
  --header 'Authorization: Bearer not-a-valid-jwt' \
  http://localhost:8080/api/applications/mine)"
[[ "$status" == "401" ]] || fail "Malformed bearer token returned $status, expected 401"

echo "API rejects missing and malformed bearer tokens with HTTP 401."
echo "Keycloak runtime smoke checks passed. Role-specific real-token authorization remains a separate local acceptance check."
