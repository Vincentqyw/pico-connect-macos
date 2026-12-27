#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="PICO Connect Local Dev"
BUNDLE_ID="com.vincentqyw.pico-connect-macos"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOGIN_KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

echo "==> Checking for existing '${CERT_NAME}' code signing certificate..."
if security find-identity -v -p codesigning "${LOGIN_KEYCHAIN}" 2>/dev/null | grep -q "\"${CERT_NAME}\""; then
  echo "    Found existing valid '${CERT_NAME}' certificate."
else
  echo "==> Generating self-signed Code Signing certificate '${CERT_NAME}' (valid 10 years)..."
  WORK_DIR="$(mktemp -d)"
  trap 'rm -rf "${WORK_DIR}"' EXIT

  cat > "${WORK_DIR}/cert.cfg" << EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = codesign_ext
prompt             = no

[ req_dn ]
CN = ${CERT_NAME}

[ codesign_ext ]
basicConstraints       = critical, CA:FALSE
keyUsage               = critical, digitalSignature
extendedKeyUsage       = critical, codeSigning
subjectKeyIdentifier   = hash
EOF

  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "${WORK_DIR}/key.pem" \
    -out "${WORK_DIR}/cert.pem" \
    -days 3650 \
    -config "${WORK_DIR}/cert.cfg" 2>/dev/null

  openssl pkcs12 -export \
    -inkey "${WORK_DIR}/key.pem" \
    -in "${WORK_DIR}/cert.pem" \
    -out "${WORK_DIR}/cert.p12" \
    -passout pass:pico-local-cert \
    -legacy 2>/dev/null || \
  openssl pkcs12 -export \
    -inkey "${WORK_DIR}/key.pem" \
    -in "${WORK_DIR}/cert.pem" \
    -out "${WORK_DIR}/cert.p12" \
    -passout pass:pico-local-cert

  echo "==> Importing certificate into login keychain (may prompt for macOS login password)..."
  security import "${WORK_DIR}/cert.p12" \
    -k "${LOGIN_KEYCHAIN}" \
    -P "pico-local-cert" \
    -T /usr/bin/codesign \
    -T /usr/bin/security

  echo "==> Marking '${CERT_NAME}' as trusted for Code Signing (macOS will ask for password / Touch ID)..."
  security add-trusted-cert -r trustRoot -p codeSign -k "${LOGIN_KEYCHAIN}" "${WORK_DIR}/cert.pem"
fi

echo "==> Verifying signing identity:"
security find-identity -v -p codesigning "${LOGIN_KEYCHAIN}" | grep "${CERT_NAME}"

echo "==> Stopping any running PICO Connect instance..."
pkill -x PicoConnectMenuBar 2>/dev/null || true

echo "==> Resetting stale ad-hoc TCC entries for ${BUNDLE_ID}..."
tccutil reset ScreenCapture "${BUNDLE_ID}" || true
tccutil reset Accessibility "${BUNDLE_ID}" || true

echo "==> Rebuilding and signing PICO Connect.app with '${CERT_NAME}'..."
cd "${ROOT_DIR}"
CODESIGN_IDENTITY="${CERT_NAME}" make app

echo "==> Verifying app Designated Requirement (must NOT be ad-hoc cdhash):"
codesign -dr - "dist/PICO Connect.app"

echo ""
echo "Done! Launch the app now and grant Screen Recording + Accessibility ONCE:"
echo "  open \"${ROOT_DIR}/dist/PICO Connect.app\""
