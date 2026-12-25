#!/usr/bin/env bash

set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
compiler="$(opam exec -- ocamlc -version)"
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/typed-endpoint-production-install.XXXXXX")"
switches=()

cleanup() {
  local status=$?
  local switch
  for switch in "${switches[@]}"; do
    if [[ -d "$switch/_opam" ]]; then
      opam switch remove --yes "$switch" || status=1
    fi
  done
  rm -r -- "$work_dir" || status=1
  exit "$status"
}
trap cleanup EXIT

source_dir="$work_dir/source"
mkdir -p "$source_dir"
git ls-files --cached --others --exclude-standard -z \
  | while IFS= read -r -d '' source_path; do
      if [[ -e "$source_path" || -L "$source_path" ]]; then
        printf '%s\0' "$source_path"
      fi
    done \
  | tar --create --null --files-from - \
  | tar --extract --directory "$source_dir"

cd "$source_dir"
unset OCAMLPATH OPAMBUILDTEST OPAMBUILDDOC
export OPAMWITHTEST=false OPAMWITHDOC=false OPAMWITHDEVSETUP=false

check_install() {
  local package="$1"
  local dependency="$2"
  local switch="$work_dir/$package"
  local installed
  local opam_files=("./$dependency.opam" "./$package.opam")

  printf 'Checking installation of %s without test dependencies\n' "$package"
  switches+=("$switch")
  opam switch create "$switch" "ocaml-base-compiler.$compiler" --no-switch --yes
  opam install --switch "$switch" --yes --deps-only "${opam_files[@]}"

  installed="$(opam list --switch "$switch" --installed --short)"
  if grep -Eq '^(ppx_expect|typed-endpoint-ppx)$' <<< "$installed"; then
    printf 'Test PPX unexpectedly installed for %s\n' "$package" >&2
    return 1
  fi

  opam install --switch "$switch" --yes "${opam_files[@]}"
  printf 'Installation of %s without test dependencies passed\n' "$package"
}

check_install typed-endpoint-openapi typed-endpoint
check_install typed-endpoint-mapper-ppx typed-endpoint-mapper
