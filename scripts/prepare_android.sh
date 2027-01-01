#!/usr/bin/env bash
set -euo pipefail
# Generate a reproducible platform template with the pinned SDK, without touching app sources.
test ! -e android || { echo 'android/ already exists; refuse to overwrite'; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
flutter create --platforms=android --android-language java --org br.com.miau --project-name miau_carro --no-pub "$tmp/template"
cp -a "$tmp/template/android" android
rm -rf android/app/src/main/java android/app/src/main/kotlin
cp -a android-overlay/. android/
# Template uses its own namespace only in generated MainActivity, removed above.
