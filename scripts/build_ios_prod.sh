#!/bin/bash

cd "$(dirname "$0")/.." || exit

fvm flutter build ipa --release --obfuscate --split-debug-info=./build/prod_dysm_ios --flavor prod -t lib/main.dart
