#!/usr/bin/env bash
# Creates an isolated OpenLDAP directory and a test account for PoC verification.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Replace any existing test LDAP container to prevent port 389 collisions.
docker rm -f ldap-harness local-ldap-test 2>/dev/null || true
docker run -d --name ldap-harness -p 389:389 \
  -e LDAP_DOMAIN="example.org" -e LDAP_ADMIN_PASSWORD="admin" \
  osixia/openldap:1.5.0

# Poll until slapd finishes bootstrapping dc=example,dc=org and accepts authenticated binds.
echo "Waiting for slapd to accept connections..."
for i in $(seq 1 30); do
  if docker exec ldap-harness ldapsearch -x -H ldap://localhost:389 \
    -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
    "(objectClass=*)" >/dev/null 2>&1; then
    break
  fi
  if [[ "$i" -eq 30 ]]; then
    echo "Error: slapd did not become ready within 30s." >&2
    docker logs --tail 30 ldap-harness >&2 || true
    exit 1
  fi
  sleep 1
done

docker exec -i ldap-harness ldapadd -x -D "cn=admin,dc=example,dc=org" -w admin < "${SCRIPT_DIR}/testuser.ldif"
