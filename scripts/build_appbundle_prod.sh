#!/bin/bash

cd "$(dirname "$0")/.." || exit

fvm flutter build appbundle --obfuscate --split-debug-info=./build/appbundle_prod_dysm_android --flavor prod -t lib/main.dart
