#!/usr/bin/env bash
set -e

echo "=== 1. Zig compileren naar WebAssembly ==="
mkdir -p web/public/wasm
$HOME/zig/zig build-exe engine/src/main.zig \
  -target wasm32-freestanding \
  -fno-entry \
  -rdynamic \
  -O ReleaseFast \
  -femit-bin=web/public/wasm/netemu.wasm

echo "=== 2. TypeScript dependencies installeren ==="
cd web
npm install
