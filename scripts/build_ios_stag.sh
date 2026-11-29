#!/bin/bash

cd "$(dirname "$0")/.." || exit

# Legacy filename retained for existing local build habits; this builds dev.
fvm flutter build ipa --release --obfuscate --split-debug-info=./build/dev_dysm_ios --flavor dev -t lib/main.dart
