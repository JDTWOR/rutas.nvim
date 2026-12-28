#!/usr/bin/env bash
# Compila en .tests/site los parsers que usan las pruebas.
set -euo pipefail
cd "$(dirname "$0")/.."
out=.tests/site/parser
mkdir -p "$out" .tests/src

build() {
  local lang=$1 tag=$2 src=.tests/src/$1
  [ -d "$src" ] || git clone -q --depth 1 --branch "$tag" "https://github.com/tree-sitter/tree-sitter-$lang" "$src"
  cc -O2 -shared -fPIC -I "$src/src" "$src"/src/*.c -o "$out/$lang.so"
  echo "$lang $tag"
}

build rust v0.24.0 &
build go v0.25.0 &
build java v0.23.5 &
build python v0.25.0 &
for job in $(jobs -p); do wait "$job"; done
