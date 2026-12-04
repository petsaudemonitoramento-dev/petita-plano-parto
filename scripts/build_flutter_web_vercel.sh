#!/usr/bin/env bash
# Build da demonstracao Web da Petita, sem interferir no GitHub Pages nem no APK.
set -euo pipefail

FLUTTER_SDK_DIR="${TMPDIR:-/tmp}/petita-flutter-3.44.0"
if [ ! -x "$FLUTTER_SDK_DIR/bin/flutter" ]; then
  git clone --quiet --depth 1 --branch 3.44.0 \
    https://github.com/flutter/flutter.git "$FLUTTER_SDK_DIR"
fi
export PATH="$FLUTTER_SDK_DIR/bin:$PATH"
export PUB_CACHE="${PUB_CACHE:-$HOME/.pub-cache}"
flutter --version
# The preview uses only the reviewed homologation endpoints. The bridge is
# bundled locally with locked dependencies, never loaded from a CDN.
test -s config/homologacao.json
npm ci --prefix backend --no-audit --no-fund
npm --prefix backend run build:flutter-auth
test -s web/neon_auth_bridge.js
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub test/chat_responsive_test.dart test/chat_flow_test.dart test/consultation_offline_test.dart --reporter expanded
flutter build web --release --base-href "/" --pwa-strategy=none \
  --no-wasm-dry-run --dart-define=PETITA_INTERNAL_TEST=true \
  --dart-define-from-file=config/homologacao.json --no-pub
test -s build/web/index.html
test -s build/web/neon_auth_bridge.js
echo "PREVIEW_WEB_OK: build/web/index.html"
