set -eu
compiler="$1"
objects="$2"
tmp=$(mktemp -d)
trap 'find "$tmp" -delete' EXIT

typecheck() {
  cat > "$tmp/check.ml" <<EOF
module O = Catalogue_api.Operations
let run : type a b. (a,b) O.operation -> a -> b = fun _ _ -> assert false
$1
EOF
  "$compiler" -I "$objects" -stop-after typing -w +8 -warn-error +8 "$tmp/check.ml"
}

reject() {
  if typecheck "$1" 2>"$tmp/error"; then
    echo "Unexpectedly typechecked $1" >&2
    exit 1
  fi
  grep -Fq "$2" "$tmp/error" || { cat "$tmp/error"; exit 1; }
}

typecheck 'let valid (r : O.Add_label.Request.t) : O.Add_label.Response.t = run O.Add_label r'
reject 'let wrong (r : O.Get_v1_by_slug.Request.t) = run O.Add_label r' 'Get_v1_by_slug.Request.t'
reject 'let wrong r : O.Get_v1_by_slug.Response.t = run O.Add_label r' 'Get_v1_by_slug.Response.t'
reject 'let missing = function O.Pack O.Add_label -> ()' 'partial-match'
