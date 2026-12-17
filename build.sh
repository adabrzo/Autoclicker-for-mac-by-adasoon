#!/bin/bash
# Sestaví "AutoClicker (by Adasoon).app", podepíše stálým certifikátem a nainstaluje do Aplikací.
# Potřebuje Xcode Command Line Tools: xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="AutoClicker (by Adasoon)"
APP="${APP_NAME}.app"
BUNDLE_ID="com.adasoon.autoclicker"
IDENTITY="Adasoon Code Signing"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
ARCH="$(uname -m)"

# Pokud běží stará verze, ukonči ji.
pkill -x AutoClicker 2>/dev/null || true

echo "→ Kompiluju pro ${ARCH}..."
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
swiftc -O -target "${ARCH}-apple-macos13.0" -o "${APP}/Contents/MacOS/AutoClicker" Sources/main.swift
cp AppIcon.icns "${APP}/Contents/Resources/AppIcon.icns"

cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>AutoClicker</string>
  <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>AutoClicker</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHumanReadableCopyright</key><string>by Adasoon</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# --- Stálý podpisový certifikát (vytvoří se jen poprvé) ---------------------
# Díky němu macOS pozná, že nový build je pořád ta samá appka,
# a povolení Zpřístupnění zůstane platné.
NEW_IDENTITY=0
if ! security find-certificate -c "${IDENTITY}" "${KEYCHAIN}" >/dev/null 2>&1; then
  echo "→ Vytvářím podpisový certifikát '${IDENTITY}' (jen poprvé)..."
  TMP="$(mktemp -d)"
  cat > "${TMP}/cfg" <<CFG
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = ${IDENTITY}
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CFG
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "${TMP}/key.pem" -out "${TMP}/cert.pem" -config "${TMP}/cfg" >/dev/null 2>&1
  LEGACY=""
  /usr/bin/openssl version | grep -q "^OpenSSL 3" && LEGACY="-legacy"
  /usr/bin/openssl pkcs12 -export ${LEGACY} -inkey "${TMP}/key.pem" -in "${TMP}/cert.pem" \
    -name "${IDENTITY}" -out "${TMP}/id.p12" -passout pass:adasoon
  security import "${TMP}/id.p12" -k "${KEYCHAIN}" -P adasoon -T /usr/bin/codesign >/dev/null
  echo "  macOS se teď může zeptat na heslo, aby certifikátu důvěřoval – potvrď."
  security add-trusted-cert -r trustRoot -p codeSign -k "${KEYCHAIN}" "${TMP}/cert.pem" || true
  rm -rf "${TMP}"
  NEW_IDENTITY=1
fi

echo "→ Podepisuju..."
if codesign --force --deep --sign "${IDENTITY}" "${APP}" 2>/dev/null; then
  SIGNED_STABLE=1
else
  echo "  ! Stálý podpis selhal, používám dočasný (povolení bude po každém buildu potřeba znovu)."
  codesign --force --deep --sign - "${APP}"
  SIGNED_STABLE=0
fi

# Staré záznamy v Zpřístupnění (z dřívějších buildů) smažeme, ať tam nevisí neplatné.
tccutil reset Accessibility local.autoclicker >/dev/null 2>&1 || true
if [ "${NEW_IDENTITY}" = "1" ] || [ "${SIGNED_STABLE}" = "0" ]; then
  tccutil reset Accessibility "${BUNDLE_ID}" >/dev/null 2>&1 || true
fi

# --- Instalace do Aplikací ----------------------------------------------------
DEST="/Applications"
[ -w "${DEST}" ] || { DEST="${HOME}/Applications"; mkdir -p "${DEST}"; }
rm -rf "${DEST}/AutoClicker.app" "${DEST}/${APP}"
ditto "${APP}" "${DEST}/${APP}"
rm -rf "${APP}" AutoClicker.app          # ať Spotlight nenachází duplikáty na ploše
touch "${DEST}/${APP}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${DEST}/${APP}" >/dev/null 2>&1 || true
mdimport "${DEST}/${APP}" >/dev/null 2>&1 || true

echo "✓ Nainstalováno: ${DEST}/${APP}"
echo "  Spouštěj přes Spotlight (F4 / ⌘ Mezerník) → 'AutoClicker'."
open "${DEST}/${APP}"
