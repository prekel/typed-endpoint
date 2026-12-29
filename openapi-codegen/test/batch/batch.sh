set -eu
cli=$1
tmp=$(mktemp -d)
trap 'find "$tmp" -delete' EXIT
mkdir -p "$tmp/out/bad"
echo previous > "$tmp/out/bad/dto.ml"
echo '{}' > "$tmp/config.json"
echo '{' > "$tmp/broken.json"
cat > "$tmp/bad.json" <<'JSON'
{"openapi":"3.1.2","info":{"title":"Bad","version":"1"},"paths":{
  "/a":{"get":{"responses":{"200":{"description":"OK","content":{"application/json":{"schema":{"type":"array"}}}}}}},
  "/b":{"get":{"responses":{"200":{"description":"OK","content":{"application/json":{"schema":{"type":"oops"}}}}}}}
}}
JSON
cat > "$tmp/good.json" <<'JSON'
{"openapi":"3.1.0","info":{"title":"Good","version":"1"},"paths":{
  "/c":{"get":{"responses":{"200":{"description":"OK"}}}}
}}
JSON

expect_error() {
  result=0
  "$cli" "$@" 2>"$tmp/errors" || result=$?
  test "$result" = 1 || { cat "$tmp/errors"; exit 1; }
}

run_batch() {
  expect_error generate-batch --input-dir "$tmp" --config "$tmp/./config.json" \
    --output-dir "$tmp/out" --report "$tmp/report.json" "$@"
  grep -Fq 'bad.json: #/paths/~1a/get/' "$tmp/errors"
  grep -Fq 'bad.json: #/paths/~1b/get/' "$tmp/errors"
  grep -qx previous "$tmp/out/bad/dto.ml"
}

run_batch
test ! -e "$tmp/out/good"
run_batch --keep-going
grep -Fq 'broken.json: # [json]' "$tmp/errors"
grep -Fq 'good.json: warning: #/openapi [version]' "$tmp/errors"
for file in support dto operations server; do
  test -s "$tmp/out/good/$file.ml"
  test -s "$tmp/out/good/$file.mli"
done
test "$(grep -c '"input"' "$tmp/report.json")" = 3
grep -q '"ok": true' "$tmp/report.json"
grep -q '"code": "version"' "$tmp/report.json"
cp "$tmp/report.json" "$tmp/previous"
run_batch --keep-going
cmp "$tmp/report.json" "$tmp/previous"
expect_error generate-batch --input "$tmp/good.json" --output-dir "$tmp/out" --report "$tmp/./good.json"
grep -q 'report must not overwrite' "$tmp/errors"
expect_error generate --input "$tmp/bad.json" --output-dir "$tmp/out"
grep -Fq 'bad.json: #/paths/~1a/get/' "$tmp/errors"
grep -Fq 'bad.json: #/paths/~1b/get/' "$tmp/errors"
test ! -e "$tmp/out/dto.ml"

mkdir "$tmp/partial"
"$cli" generate --input "$tmp/good.json" --include-operation get_c --emit dto,operations --group-by tag --output-dir "$tmp/partial"
test -s "$tmp/partial/operations.mli"
test ! -e "$tmp/partial/server.ml"
"$cli" generate-batch --input "$tmp/good.json" --emit dto --output-dir "$tmp/dto"
test -s "$tmp/dto/good/dto.ml"
test ! -e "$tmp/dto/good/operations.ml"
expect_error validate --input "$tmp/good.json" --exclude-operation get_c
grep -Fq 'no operations selected' "$tmp/errors"
result=0
"$cli" generate --input "$tmp/good.json" --emit wrong --output-dir "$tmp/partial" 2>"$tmp/errors" || result=$?
test "$result" = 2
grep -Fq 'unknown --emit target' "$tmp/errors"
