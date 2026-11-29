#!/bin/bash

cd "$(dirname "$0")/.." || exit

# Legacy filename retained for existing local build habits; this builds dev.
fvm flutter build apk --release --obfuscate --split-debug-info=./build/apk_dev_dysm_android --flavor dev -t lib/main.dart
