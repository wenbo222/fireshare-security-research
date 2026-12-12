#!/usr/bin/env bash
# Create LDAP role boundaries, seeds GameMetadata, and generates TLS certs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -f ".env.dev" || ! -f "venv/bin/activate" ]]; then
  echo "Error: .env.dev or venv/bin/activate not found. Run this script from /workspaces/fireshare." >&2
  exit 1
fi

if ! command -v ldapadd >/dev/null 2>&1 || ! command -v ldapsearch >/dev/null 2>&1; then
  sudo apt-get update && sudo apt-get install -y ldap-utils
fi

# Replace any existing test LDAP container to prevent port 389 collisions.
docker rm -f ldap-harness local-ldap-test 2>/dev/null || true
docker run -d \
  --name local-ldap-test \
  -p 389:389 \
  -e LDAP_ORGANISATION="Example Corp" \
  -e LDAP_DOMAIN="example.org" \
  -e LDAP_ADMIN_PASSWORD="admin" \
  -e LDAP_CONFIG_PASSWORD="admin" \
  osixia/openldap:1.5.0

# Poll both cn=config and dc=example,dc=org binds so slapd is ready for overlay and data imports.
echo "Waiting for slapd to accept connections..."
for i in $(seq 1 30); do
  if ldapsearch -x -H ldap://localhost:389 \
    -b "cn=config" -D "cn=admin,cn=config" -w admin \
    "(objectClass=*)" >/dev/null 2>&1 \
    && ldapsearch -x -H ldap://localhost:389 \
    -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
    "(objectClass=*)" >/dev/null 2>&1; then
    break
  fi
  if [[ "$i" -eq 30 ]]; then
    echo "Error: slapd did not become ready within 30s." >&2
    docker logs --tail 30 local-ldap-test >&2 || true
    exit 1
  fi
  sleep 1
done

# Assign testuser2 to a non-admin group (special-users) vs. testuser (special-admins) to prove 
# unprivileged but authenticated SSRF.
ldapadd -x -H ldap://localhost:389 -D "cn=admin,cn=config" -w admin -f "${SCRIPT_DIR}/ldif/01_memberof.ldif"
ldapadd -x -H ldap://localhost:389 -D "cn=admin,dc=example,dc=org" -w admin -f "${SCRIPT_DIR}/ldif/02_structure.ldif"
ldapadd -x -H ldap://localhost:389 -D "cn=admin,dc=example,dc=org" -w admin -f "${SCRIPT_DIR}/ldif/03_group.ldif"

# Configure STEAMGRIDDB_API_KEY (enables the asset endpoint) and REQUESTS_CA_BUNDLE (allows
# Fireshare's requests client to verify the lab's self-signed TLS listener on 127.0.0.1:8000).
set_env_var() {
  local key="$1"
  local line="$2"
  if grep -qE "^export ${key}=" .env.dev; then
    sed -i.bak -E "/^export ${key}=.*/d" .env.dev && rm -f .env.dev.bak
  fi
  printf '\n%s\n' "${line}" >> .env.dev
}

set_env_var "STEAMGRIDDB_API_KEY" 'export STEAMGRIDDB_API_KEY="test_api_key"'
set_env_var "REQUESTS_CA_BUNDLE" "export REQUESTS_CA_BUNDLE=\"${SCRIPT_DIR}/cert.pem\""

set +u
source .env.dev
source venv/bin/activate
set -u

# Create a GameMetadata row (ID 1234) so PUT /api/games/1234/assets is a valid URL.
python3 -c "
from app.server.fireshare import create_app, db
from app.server.fireshare.models import GameMetadata

app = create_app()
with app.app_context():
    game = GameMetadata.query.filter_by(steamgriddb_id=1234).first()
    if not game:
        game = GameMetadata(steamgriddb_id=1234, name='Test Game')
        db.session.add(game)
        db.session.commit()
        print('Successfully created GameMetadata record for ID 1234')
    else:
        print('GameMetadata record already exists for ID 1234')
"

openssl req -x509 -newkey rsa:4000 -keyout "${SCRIPT_DIR}/key.pem" -out "${SCRIPT_DIR}/cert.pem" -days 365 -nodes \
  -subj "/CN=127.0.0.1" \
  -addext "subjectAltName = IP:127.0.0.1"

echo
echo "Setup complete. Start the local HTTPS server in a separate terminal:"
echo "  python3 ${SCRIPT_DIR}/secure_server.py"
