#!/usr/bin/env bash
# Đóng gói plugin thành file .rbz (cài trong SketchUp: Extensions > Extension Manager > Install Extension)
set -euo pipefail
cd "$(dirname "$0")"
ver=$(sed -n "s/^ *VERSION *= *'\([^']*\)'.*/\1/p" hp_ban_ve.rb)
mkdir -p dist
out="dist/hp_ban_ve_v${ver}.rbz"
rm -f "$out"
zip -r -X -D -q "$out" hp_ban_ve.rb hp_ban_ve
echo "$out"
