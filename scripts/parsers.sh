#!/usr/bin/env bash
# Compila en .tests/site los parsers que usan las pruebas.
set -euo pipefail
cd "$(dirname "$0")/.."
out=.tests/site/parser
mkdir -p "$out" .tests/src

fetch() {
  local repo=$1 tag=$2 src=.tests/src/$1
  [ -d "$src" ] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" \
    "https://github.com/tree-sitter/tree-sitter-$repo" "$src"
}

compile() {
  local lang=$1 src=$2
  cc -O1 -shared -fPIC -I "$src" "$src"/*.c -o "$out/$lang.so"
  echo "$lang"
}

build() {
  fetch "$1" "$2"
  compile "$1" ".tests/src/$1/src"
}

typescript() {
  fetch typescript v0.23.2
  compile typescript .tests/src/typescript/typescript/src
  compile tsx .tests/src/typescript/tsx/src
}

build rust v0.24.0 &
build go v0.25.0 &
build java v0.23.5 &
build python v0.25.0 &
build javascript v0.25.0 &
typescript &
for job in $(jobs -p); do wait "$job"; done
