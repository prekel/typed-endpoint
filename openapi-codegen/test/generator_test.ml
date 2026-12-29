open! Base
module G = Typed_endpoint_openapi

let json = Yojson.Safe.from_string

let config raw =
  match G.Config.of_yojson (json raw) with
  | Ok x -> x
  | Error es ->
    Stdlib.failwith (String.concat ~sep:"; " (List.map es ~f:G.Diagnostic.to_string))
;;

let document schema =
  `Assoc
    [ "openapi", `String "3.0.3"
    ; "info", `Assoc [ "title", `String "Test"; "version", `String "1" ]
    ; ( "paths"
      , `Assoc
          [ ( "/pets"
            , `Assoc
                [ ( "get"
                  , `Assoc
                      [ ( "responses"
                        , `Assoc
                            [ ( "200"
                              , `Assoc
                                  [ "description", `String "OK"
                                  ; ( "content"
                                    , `Assoc
                                        [ "application/json", `Assoc [ "schema", schema ]
                                        ] )
                                  ] )
                            ] )
                      ] )
                ] )
          ] )
    ]
;;

let generate ?config schema = G.generate ?config (document schema)

let output files path =
  (List.find_exn files ~f:(fun (f : G.Generated_file.t) -> String.equal f.path path))
    .contents
;;

let require = function
  | Ok x -> x
  | Error es ->
    Stdlib.failwith (String.concat ~sep:"; " (List.map es ~f:G.Diagnostic.to_string))
;;

let print_error = function
  | Ok _ -> Stdlib.print_endline "unexpected success"
  | Error es -> List.iter es ~f:(fun e -> Stdlib.print_endline (G.Diagnostic.to_string e))
;;

let%expect_test "generated interfaces document the wire and handler contracts" =
  let files = generate (json {|{"type":"string"}|}) |> require in
  List.iter
    [ "support.mli", "(** Distinguishes a missing property"
    ; "dto.mli", "(** JSON decoder and encoder used by the generated server."
    ; "operations.mli", "(** One case per declared HTTP status"
    ; "server.mli", "(** Builds typed route groups"
    ]
    ~f:(fun (path, substring) ->
      assert (String.is_substring (output files path) ~substring))
;;

let%expect_test "an omitted operationId exposes the route's generated identifier" =
  let files = generate (json {|{"type":"string"}|}) |> require in
  assert (
    String.is_substring
      (output files "operations.ml")
      ~substring:{|let operation_id = "get_pets"|});
  assert (
    String.is_substring
      (output files "server.ml")
      ~substring:"~operation_id:Operations.Get_pets.operation_id")
;;

let%expect_test "declarative names and identities use arbitrary fields" =
  let c =
    config
      {|{"naming":{"type_name":{"select":"/origin/0","transform":"json_pointer_last_segment"},"schema_identity":{"select":"/origin/0"}}}|}
  in
  let result =
    generate ~config:c (json {|{"origin":["#/models/Pet"],"type":"string"}|}) |> require
  in
  let dto = output result "dto.mli" in
  assert (String.is_substring dto ~substring:"module Pet : sig");
  Stdlib.print_endline "Pet";
  [%expect {| Pet |}];
  let c = config {|{"naming":{"type_name":{"select":"/title"}}}|} in
  let dto =
    generate ~config:c (json {|{"title":"Named","type":"string"}|}) |> require
    |> fun fs -> output fs "dto.ml"
  in
  assert (String.is_substring dto ~substring:"Named");
  assert (String.is_substring dto ~substring:"module Named = struct");
  Stdlib.print_endline "Named";
  [%expect {| Named |}]
;;

let%expect_test "missing metadata falls back to operation location" =
  let c = config {|{"naming":{"type_name":{"select":"/absent"}}}|} in
  let dto =
    generate ~config:c (json {|{"type":"string"}|}) |> require |> fun fs ->
    output fs "dto.mli"
  in
  assert (String.is_substring dto ~substring:"module Get_pets_response_200 : sig");
  Stdlib.print_endline "Get_pets_response_200";
  [%expect {| Get_pets_response_200 |}]
;;

let%expect_test "selected malformed metadata is diagnosed" =
  let c =
    config {|{"naming":{"invalid_name":"strict","type_name":{"select":"/title"}}}|}
  in
  print_error (generate ~config:c (json {|{"title":3,"type":"string"}|}));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [type]: expected string |}];
  (match
     G.Config.of_yojson (json {|{"naming":{"type_name":{"select":"/bad~2escape"}}}|})
   with
   | Ok _ -> assert false
   | Error es ->
     List.iter es ~f:(fun e -> Stdlib.print_endline (G.Diagnostic.to_string e)));
  [%expect {| #/config/naming [selector]: invalid JSON Pointer escape |}]
;;

let%expect_test "remaining references and unsafe compositions fail" =
  print_error (generate (json {|{"$ref":"#/components/schemas/Pet"}|}));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/$ref [reference]: unresolved reference #/components/schemas/Pet |}];
  print_error
    (generate
       (json
          {|{"allOf":[{"type":"object","properties":{"a":{"type":"string"}},"additionalProperties":false},{"type":"object","properties":{"b":{"type":"string"}}}]}|}));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [allOf]: closed branches forbid properties from other branches |}]
;;

let%expect_test "names, collisions and output are independent of object order" =
  let c =
    config
      {|{"naming":{"type_name":{"select":"/x-name"},"schema_identity":{"select":"/x-id"}}}|}
  in
  let schema =
    json
      {|{"type":"object","properties":{"a":{"type":"string","x-name":"Value","x-id":"A"},"b":{"type":"integer","x-name":"Value","x-id":"B"}},"additionalProperties":false}|}
  in
  let rec reverse = function
    | `Assoc xs -> `Assoc (List.rev_map xs ~f:(fun (k, v) -> k, reverse v))
    | `List xs -> `List (List.map xs ~f:reverse)
    | x -> x
  in
  let a = generate ~config:c schema |> require
  and b = generate ~config:c (reverse schema) |> require in
  assert (
    List.equal
      (fun (a : G.Generated_file.t) b ->
         String.equal a.path b.path && String.equal a.contents b.contents)
      a
      b);
  let dto = output a "dto.mli" in
  assert (String.is_substring dto ~substring:"Value__7fc56270");
  assert (String.is_substring dto ~substring:"Value__9d5ed678");
  Stdlib.print_endline "stable";
  [%expect {| stable |}]
;;

let%expect_test "one identity cannot hide incompatible wire types" =
  let c = config {|{"naming":{"schema_identity":{"select":"/x-id"}}}|} in
  print_error
    (generate
       ~config:c
       (json
          {|{"type":"object","properties":{"a":{"type":"string","x-id":"same"},"b":{"type":"integer","x-id":"same"}}}|}));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/properties/b [identity]: incompatible definitions for same |}]
;;

let%expect_test "security is never silently removed" =
  let root = document (json {|{"type":"string"}|}) in
  let protected =
    match root with
    | `Assoc fields -> `Assoc (("security", json {|[{"bearer":[]}]|}) :: fields)
    | _ -> assert false
  in
  print_error (G.generate protected);
  [%expect {| #/paths/~1pets/get [security]: authorization generation is deferred |}];
  let malformed =
    match root with
    | `Assoc fields -> `Assoc (("security", `Null) :: fields)
    | _ -> assert false
  in
  print_error (G.generate malformed);
  [%expect {| #/paths/~1pets/get/security [security]: expected security array |}];
  let operation =
    Yojson.Safe.Util.(
      protected |> member "paths" |> member "/pets" |> member "get" |> to_assoc)
  in
  let paths =
    `Assoc [ "/pets", `Assoc [ "get", `Assoc (("security", `List []) :: operation) ] ]
  in
  let public =
    match protected with
    | `Assoc fs ->
      `Assoc
        (("paths", paths)
         :: List.filter fs ~f:(fun (k, _) -> not (String.equal k "paths")))
    | _ -> assert false
  in
  ignore (require (G.generate public) : G.Generated_file.t list);
  Stdlib.print_endline "explicit public operation";
  [%expect {| explicit public operation |}]
;;

let replace json key value =
  `Assoc
    ((key, value)
     :: List.filter (Yojson.Safe.Util.to_assoc json) ~f:(fun (k, _) ->
       not (String.equal k key)))
;;

let versioned version schema = replace (document schema) "openapi" (`String version)
let modern schema = versioned "3.2.1" schema
let source ?group name document : G.Source.t = { name; group; document }
let print_warning warning = Stdlib.print_endline (G.Diagnostic.to_string warning)

let%expect_test "3.1.2 accepts its dialect in the document and in schemas" =
  let schema =
    json
      {|{"$schema":"https://spec.openapis.org/oas/3.1/dialect/base","type":"object","properties":{"note":{"type":["string","null"]},"kind":{"const":"ok"},"score":{"type":"number","exclusiveMinimum":1}}}|}
  in
  let root =
    replace
      (versioned "3.1.2" schema)
      "jsonSchemaDialect"
      (`String "https://spec.openapis.org/oas/3.1/dialect/base")
  in
  let files = G.generate ~on_warning:print_warning root |> require in
  let dto = output files "dto.mli" in
  assert (String.is_substring dto ~substring:"Support.presence");
  assert (String.is_substring dto ~substring:"| Ok");
  [%expect {||}];
  print_error
    (G.generate (versioned "3.1.2" (json {|{"type":"string","nullable":true}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/nullable [schema]: use a null type union in OpenAPI 3.1.2 |}];
  print_error (G.generate (versioned "3.1.2" (json {|{"$schema":"urn:unknown"}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/$schema [dialect]: unsupported JSON Schema dialect |}]
;;

let%expect_test "version fallback warns once and preserves generated files" =
  let check declared baseline schema =
    let generate version =
      G.generate ~on_warning:print_warning (versioned version schema) |> require
    in
    let expected = generate baseline in
    let actual = generate declared in
    assert (
      List.equal
        (fun (a : G.Generated_file.t) b ->
           String.equal a.path b.path && String.equal a.contents b.contents)
        expected
        actual)
  in
  check "3.0.4" "3.0.3" (json {|{"type":"string","nullable":true}|});
  [%expect {| #/openapi [version]: OpenAPI 3.0.4: using OpenAPI 3.0.3 rules |}];
  let schema = json {|{"type":["string","null"]}|} in
  check "3.1.0" "3.1.2" schema;
  [%expect {| #/openapi [version]: OpenAPI 3.1.0: using OpenAPI 3.1.2 rules |}];
  check "3.2.0" "3.2.1" schema;
  [%expect {| #/openapi [version]: OpenAPI 3.2.0: using OpenAPI 3.2.1 rules |}];
  check "3.10.12" "3.2.1" schema;
  [%expect {| #/openapi [version]: OpenAPI 3.10.12: using OpenAPI 3.2.1 rules |}]
;;

let%expect_test "version warnings identify the source and preserve errors" =
  let bad = versioned "3.1.1" (json {|{"type":["string","integer"]}|}) in
  let result =
    G.generate_sources
      ~on_warning:print_warning
      [ source "a" (document (`Assoc [])); source "b/c" bad ]
  in
  [%expect
    {| #/sources/b~1c/openapi [version]: OpenAPI 3.1.1: using OpenAPI 3.1.2 rules |}];
  print_error result;
  [%expect
    {| #/sources/b~1c/paths/~1pets/get/responses/200/content/application~1json/schema/type [type]: multiple non-null types are not supported |}]
;;

let%expect_test "malformed versions and other major versions fail without warnings" =
  List.iter
    [ ""; "3.1"; "3.1."; "3.-1.0"; "3.01.2"; "3.1.2-rc"; "3.2.1.0"; "2.0.0"; "4.0.0" ]
    ~f:(fun version ->
      match G.generate ~on_warning:print_warning (versioned version (`Assoc [])) with
      | Error [ { path = "#/openapi"; code = "version"; _ } ] -> ()
      | _ -> Stdlib.failwith version);
  [%expect {||}]
;;

let%expect_test "multiple sources share explicit identities independent of input order" =
  let c =
    config
      {|{"naming":{"type_name":{"select":"/x-name"},"schema_identity":{"select":"/x-id"}}}|}
  in
  let shared = json {|{"type":"string","x-name":"Shared","x-id":"urn:shared"}|} in
  let a = source ~group:"Catalog" "catalog" (document shared) in
  let b =
    source
      ~group:"Admin"
      "admin"
      (replace
         (modern shared)
         "paths"
         (json
            {|{"/admin":{"get":{"responses":{"200":{"description":"OK","content":{"application/json":{"schema":{"type":"string","x-name":"Shared","x-id":"urn:shared"}}}}}}}}|}))
  in
  let files = G.generate_sources ~config:c [ a; b ] |> require in
  let reversed = G.generate_sources ~config:c [ b; a ] |> require in
  assert (
    List.equal
      (fun (a : G.Generated_file.t) b -> String.equal a.contents b.contents)
      files
      reversed);
  assert (
    String.is_substring (output files "server.mli") ~substring:"module Catalog : sig");
  assert (String.is_substring (output files "server.mli") ~substring:"module Admin : sig");
  assert (
    List.length
      (String.substr_index_all
         ~may_overlap:false
         (output files "dto.mli")
         ~pattern:"module Shared : sig")
    = 1);
  Stdlib.print_endline "one shared DTO, two groups, stable output";
  [%expect {| one shared DTO, two groups, stable output |}]
;;

let%expect_test "source-local fallback IDs cannot accidentally share incompatible schemas"
  =
  let a = source "a" (document (json {|{"type":"string"}|})) in
  let b = source "b" (document (json {|{"type":"integer"}|})) in
  print_error (G.generate_sources [ a; b ]);
  [%expect {| #/sources/a/paths/~1pets/get [route]: duplicate route GET /pets |}];
  let b =
    { b with
      document =
        replace
          b.document
          "paths"
          (json
             {|{"/pets":{"post":{"responses":{"200":{"description":"OK","content":{"application/json":{"schema":{"type":"integer"}}}}}}}}|})
    }
  in
  let files = G.generate_sources [ a; b ] |> require in
  assert (String.is_substring (output files "dto.mli") ~substring:"type t = string");
  assert (String.is_substring (output files "dto.mli") ~substring:"type t = int64");
  Stdlib.print_endline "local schemas remain distinct";
  [%expect {| local schemas remain distinct |}]
;;

let%expect_test "shared schema conflicts include the source name" =
  let c = config {|{"naming":{"schema_identity":{"select":"/x-id"}}}|} in
  print_error
    (G.generate_sources
       ~config:c
       [ source "a" (document (json {|{"type":"string","x-id":"shared"}|}))
       ; source "b" (modern (json {|{"type":"integer","x-id":"shared"}|}))
       ]);
  [%expect
    {| #/sources/b/paths/~1pets/get/responses/200/content/application~1json/schema [identity]: incompatible definitions for shared |}]
;;

let%expect_test "3.2.1 nullable type unions, string const and numeric exclusive bounds" =
  let schema =
    json
      {|{"type":"object","properties":{"note":{"type":["string","null"]},"kind":{"const":"ok"},"score":{"type":"number","exclusiveMinimum":1},"nothing":{"type":"null"},"anything":true},"additionalProperties":false}|}
  in
  let files = G.generate (modern schema) |> require in
  let dto = output files "dto.mli" in
  assert (String.is_substring dto ~substring:"Support.presence");
  assert (String.is_substring dto ~substring:"| Ok");
  assert (String.is_substring dto ~substring:"type t = unit");
  Stdlib.print_endline "generated";
  [%expect {| generated |}];
  print_error (G.generate (modern (json {|{"type":["string","integer"]}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/type [type]: multiple non-null types are not supported |}];
  print_error (G.generate (modern (json {|{"type":"string","nullable":true}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/nullable [schema]: use a null type union in OpenAPI 3.2.1 |}];
  print_error (G.generate (modern (json {|{"type":"number","exclusiveMinimum":true}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/exclusiveMinimum [schema]: expected numeric exclusive bound |}];
  print_error
    (G.generate
       (replace (modern (`Assoc [])) "jsonSchemaDialect" (`String "urn:unknown")));
  [%expect {| #/jsonSchemaDialect [dialect]: unsupported JSON Schema dialect |}]
;;

let%expect_test "3.2.1 string const selects discriminated object branches" =
  let schema =
    json
      {|{"oneOf":[{"type":"object","properties":{"kind":{"const":"cat"}},"required":["kind"]},{"type":"object","properties":{"kind":{"const":"dog"}},"required":["kind"]}],"discriminator":{"propertyName":"kind"}}|}
  in
  let files = G.generate (modern schema) |> require in
  assert (String.is_substring (output files "dto.mli") ~substring:"| Cat of");
  Stdlib.print_endline "discriminated union";
  [%expect {| discriminated union |}]
;;

let%expect_test "3.2.1 naming selectors preserve standard constraints" =
  let c = config {|{"naming":{"type_name":{"select":"/const"}}}|} in
  let files = G.generate ~config:c (modern (json {|{"const":"ok"}|})) |> require in
  assert (String.is_substring (output files "dto.mli") ~substring:"module Ok : sig");
  assert (String.is_substring (output files "dto.ml") ~substring:{|\"const\":\"ok\"|});
  Stdlib.print_endline "const retained";
  [%expect {| const retained |}];
  print_error (G.generate (modern (json {|{"const":"ok","type":"integer"}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [const]: const conflicts with type |}];
  print_error (G.generate (modern (json {|{"const":null,"type":"string"}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [const]: const conflicts with type |}]
;;

let%expect_test "unsupported 3.2.1 HTTP semantics are rejected" =
  let root = modern (json {|{"type":"string"}|}) in
  let paths value = G.generate (replace root "paths" (json value)) in
  print_error
    (paths
       {|{"/pets":{"get":{"parameters":[{"name":"q","in":"querystring","schema":{"type":"string"}}],"responses":{"200":{"description":"OK"}}}}}|});
  [%expect
    {| #/paths/~1pets/get/parameters/0 [parameter]: unsupported parameter location |}];
  print_error
    (paths
       {|{"/pets":{"additionalOperations":{"COPY":{"responses":{"200":{"description":"OK"}}}}}}|});
  [%expect {| #/paths/~1pets/additionalOperations [method]: unsupported HTTP method |}];
  print_error
    (paths
       {|{"/pets":{"get":{"responses":{"200":{"description":"OK","content":{"application/json":{"itemSchema":{"type":"string"}}}}}}}}|});
  [%expect
    {| #/paths/~1pets/get/responses/200 [content]: streaming itemSchema is not supported |}];
  print_error (G.generate (replace root "webhooks" (json {|{"event":{}}|})));
  [%expect {| #/webhooks [unsupported]: webhook generation is not supported |}]
;;

let%expect_test "source names are required to distinguish documents" =
  print_error (G.generate_sources []);
  [%expect {| #/sources [source]: at least one source is required |}];
  let root = document (json {|{"type":"string"}|}) in
  print_error (G.generate_sources [ source "same" root; source "same" root ]);
  [%expect {| #/sources [source]: source names must be unique |}]
;;

let%expect_test
    "validation collects independent failures and deduplicates inherited parameters"
  =
  let root =
    json
      {|{
        "openapi":"3.1.2",
        "paths":{"/trail":{
          "parameters":[{"in":"cookie","name":"id"}],
          "get":{
            "parameters":[{"in":"query","name":"n"}],
            "responses":{"200":{"description":"OK"},"400":{"description":"Bad"}}
          },
          "post":{
            "requestBody":{"required":true,"content":{"text/plain":{}}},
            "responses":{
              "202":{"description":"Enqueued","content":{"application/json":{"schema":{"type":"unknown"}}},"headers":{"X-Ack":{}}},
              "default":{"description":"Other"}
            }
          }
        }}
      }|}
  in
  print_error (G.validate root);
  [%expect
    {|
    #/paths/~1trail/parameters/0 [parameter]: unsupported parameter location
    #/paths/~1trail/get/parameters/0 [parameter]: missing schema
    #/paths/~1trail/post/requestBody [content]: v1 supports one application/json representation
    #/paths/~1trail/post/responses/202/content/application~1json/schema [type]: unsupported schema type unknown
    #/paths/~1trail/post/responses/202/headers/X-Ack [parameter]: missing schema
    #/paths/~1trail/post/responses/default [response]: expected concrete final status
    #/paths/~1trail/post [decode_error]: missing reachable response 400
    #/paths/~1trail/post [decode_error]: missing reachable response 413
    #/paths/~1trail/post [decode_error]: missing reachable response 415 |}];
  print_error (G.generate root);
  [%expect {| #/paths/~1trail/parameters/0 [parameter]: unsupported parameter location |}]
;;

let%expect_test "validation continues after invalid sources and paths in stable order" =
  let a = source "a/b" (json {|{"openapi":"2.0.0"}|}) in
  let b =
    source "b" (json {|{"openapi":"3.0.3","paths":{"bad":{},"/next":{"trace":{}}}}|})
  in
  print_error (G.validate_sources [ b; a ]);
  [%expect
    {|
    #/sources/a~1b/openapi [version]: expected OpenAPI 3.<minor>.<patch>
    #/sources/b/paths/~1next/trace [method]: unsupported HTTP method
    #/sources/b/paths/bad [path]: expected canonical absolute path |}]
;;

let%expect_test "validation accepts warnings and keeps generation checks" =
  require (G.validate ~on_warning:print_warning (versioned "3.1.1" (`Assoc [])));
  [%expect {| #/openapi [version]: OpenAPI 3.1.1: using OpenAPI 3.1.2 rules |}];
  let invalid = replace (document (`Assoc [])) "servers" (json {|[{"variables":{}}]|}) in
  print_error (G.validate invalid);
  [%expect {| #/servers [servers]: server variables are not supported |}]
;;

let%expect_test "dated dialects must match the OpenAPI branch" =
  let generate version uri =
    let dialect = `String ("https://spec.openapis.org/oas/" ^ uri) in
    let doc =
      versioned version (`Assoc [ "$schema", dialect; "type", `String "string" ])
    in
    G.generate (replace doc "jsonSchemaDialect" dialect)
  in
  List.iter
    [ "3.1.2", "3.1/dialect/2024-10-25"
    ; "3.1.2", "3.1/dialect/2024-11-10"
    ; "3.2.1", "3.2/dialect/2025-09-17"
    ; "3.2.1", "3.2/dialect/2026-02-26"
    ]
    ~f:(fun (version, uri) ->
      ignore (generate version uri |> require : G.Generated_file.t list));
  print_error (generate "3.1.2" "3.2/dialect/2026-02-26");
  [%expect {| #/jsonSchemaDialect [dialect]: unsupported JSON Schema dialect |}]
;;

let%expect_test "nullable anyOf accepts either order and keeps the selected identity" =
  let c = config {|{"naming":{"type_name":{"select":"/x-name"}}}|} in
  let value = json {|{"type":"string","x-name":"Caption"}|} in
  let null = json {|{"type":"null"}|} in
  List.iter
    [ [ value; null ]; [ null; value ] ]
    ~f:(fun branches ->
      let doc = versioned "3.1.2" (`Assoc [ "anyOf", `List branches ]) in
      let files = G.generate ~config:c doc |> require in
      assert (
        String.is_substring
          (output files "dto.mli")
          ~substring:"type t = Caption.t option");
      assert (String.is_substring (output files "dto.ml") ~substring:{|\"anyOf\"|}));
  print_error
    (G.generate (modern (json {|{"anyOf":[{"type":"string"},{"type":"integer"}]}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [composition]: unsupported composition |}];
  print_error
    (G.generate
       (modern (json {|{"type":"string","anyOf":[{"type":"string"},{"type":"null"}]}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [composition]: unsupported composition |}]
;;

let%expect_test
    "projected objects keep one identity per direction and block hidden extras"
  =
  let c =
    config
      {|{"naming":{"type_name":{"select":"/x-name"},"schema_identity":{"select":"/x-id"}}}|}
  in
  let schema =
    json
      {|{"x-id":"audit","x-name":"Audit","type":"object","properties":{"stamp":{"type":"integer","readOnly":true},"note":{"type":"string","writeOnly":true}},"required":["note","stamp"]}|}
  in
  let body =
    `Assoc
      [ "required", `Bool true
      ; "content", `Assoc [ "application/json", `Assoc [ "schema", schema ] ]
      ]
  in
  let responses =
    `Assoc
      [ "200", body; "201", body; "400", `Assoc []; "413", `Assoc []; "415", `Assoc [] ]
  in
  let operation = `Assoc [ "requestBody", body; "responses", responses ] in
  let paths = `Assoc [ "/audit", `Assoc [ "post", operation ] ] in
  let files = G.generate ~config:c (replace (modern schema) "paths" paths) |> require in
  let dto = output files "dto.ml" in
  List.iter
    [ "module Audit_request = struct"
    ; "module Audit_response = struct"
    ; {|~excluded:["stamp"]|}
    ; {|~excluded:["note"]|}
    ; {|\"required\":[\"stamp\"]|}
    ; {|\"required\":[\"note\"]|}
    ]
    ~f:(fun substring -> assert (String.is_substring dto ~substring));
  print_error
    (G.generate
       (modern (json {|{"properties":{"x":{"readOnly":true,"writeOnly":true}}}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/properties/x [projection]: a property cannot be both readOnly and writeOnly |}]
;;

let%expect_test "propertyNames enum is enforced and retained in the imported schema" =
  let schema =
    json
      {|{"type":"object","propertyNames":{"enum":["x","y"]},"additionalProperties":{"type":"number"}}|}
  in
  let files = G.generate (modern schema) |> require in
  let dto = output files "dto.ml" in
  assert (String.is_substring dto ~substring:{|Support.restrict_keys ~allowed:["x"; "y"]|});
  assert (String.is_substring dto ~substring:{|\"propertyNames\"|});
  print_error
    (G.generate (modern (replace schema "propertyNames" (json {|{"type":"number"}|}))));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/propertyNames/type [propertyNames]: expected string keys |}];
  print_error (G.generate (modern (replace schema "required" (json {|["z"]|}))));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/propertyNames [propertyNames]: required property is excluded by key constraints |}]
;;

let%expect_test "validation reports independent property failures" =
  let check schema =
    match G.validate (modern (json schema)) with
    | Ok () -> assert false
    | Error errors ->
      List.iter errors ~f:(fun (error : G.Diagnostic.t) ->
        Stdlib.print_endline error.path)
  in
  check {|{"type":"object","properties":{"a":{"type":"invalid"},"b":{"type":"array"}}}|};
  [%expect
    {|
    #/paths/~1pets/get/responses/200/content/application~1json/schema/properties/a
    #/paths/~1pets/get/responses/200/content/application~1json/schema/properties/b |}];
  check {|{"type":"object","properties":{"a":{"unknown":true},"b":{"nullable":true}}}|};
  [%expect
    {|
    #/paths/~1pets/get/responses/200/content/application~1json/schema/properties/a/unknown
    #/paths/~1pets/get/responses/200/content/application~1json/schema/properties/b/nullable |}]
;;

let query_document parameters =
  let operation =
    `Assoc
      [ "parameters", json parameters
      ; "responses", json {|{"200":{"description":"OK"}}|}
      ]
  in
  replace
    (modern (`Assoc []))
    "paths"
    (`Assoc [ "/catalog", `Assoc [ "get", operation ] ])
;;

let%expect_test "decode error policy is strict by default and auto is opt-in" =
  let root = query_document {|[{"name":"q","in":"query","schema":{"type":"string"}}]|} in
  print_error (G.generate root);
  [%expect {| #/paths/~1catalog/get [decode_error]: missing reachable response 400 |}];
  let auto = config {|{"decode_errors":"auto"}|} in
  require (G.validate ~config:auto root);
  let files = G.generate ~config:auto root |> require in
  assert (
    not (String.is_substring (output files "operations.mli") ~substring:"Status_400"));
  print_error (G.Config.of_yojson (json {|{"decode_errors":"skip"}|}));
  [%expect {| #/config/decode_errors [config]: expected strict or auto |}]
;;

let%expect_test "ambiguous and unrepresentable parameter encodings are rejected" =
  let check raw = print_error (G.generate (query_document raw)) in
  check
    {|[{"name":"q","in":"query","schema":{},"content":{"application/json":{"schema":{}}}}]|};
  [%expect
    {| #/paths/~1catalog/get/parameters/0 [parameter]: schema and content are mutually exclusive |}];
  check
    {|[{"name":"p","in":"query","schema":{"type":"object","additionalProperties":{"type":"integer"}}}]|};
  [%expect
    {| #/paths/~1catalog/get/parameters/0 [parameter]: exploded query objects require a finite nonempty set of keys |}];
  check
    {|[{"name":"p","in":"query","schema":{"type":"object","properties":{"q":{"type":"string"}}}},{"name":"q","in":"query","schema":{"type":"integer"}}]|};
  [%expect {| #/paths/~1catalog/get [parameter]: overlapping query parameter keys |}];
  check
    {|[{"name":"q","in":"query","style":"deepObject","explode":false,"schema":{"type":"object"}}]|};
  [%expect
    {| #/paths/~1catalog/get/parameters/0 [parameter]: expected form or exploded deepObject |}]
;;

let%expect_test "reference diagnostics include the use site" =
  let root = modern (json {|{"$ref":"#/definitions/A"}|}) in
  let defs =
    json
      {|{"A":{"$ref":"#/definitions/B"},"B":{"type":"array","items":{"$ref":"#/definitions/A"}}}|}
  in
  print_error (G.validate (replace root "definitions" defs));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/items/$ref [reference]: cyclic reference #/definitions/A |}];
  print_error (G.validate (modern (json {|{"$ref":"another.json#/definitions/A"}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/$ref [reference]: expected a local JSON Pointer starting with #/ |}];
  let doc = modern (json {|{"$ref":"#/definitions/A~1B%20C"}|}) in
  let doc = replace doc "definitions" (json {|{"A/B C":{"type":"boolean"}}|}) in
  let files = G.generate doc |> require in
  assert (String.is_substring (output files "dto.mli") ~substring:"module A_b_c : sig")
;;

let%expect_test "discriminator mapping must identify the corresponding branch" =
  let doc =
    modern
      (json
         {|{"oneOf":[{"$ref":"#/definitions/Box"}],"discriminator":{"propertyName":"kind","mapping":{"wrong":"#/definitions/Box"}}}|})
  in
  let doc =
    replace
      doc
      "definitions"
      (json
         {|{"Box":{"type":"object","properties":{"kind":{"const":"box"}},"required":["kind"]}}|})
  in
  print_error (G.validate doc);
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/discriminator/mapping/wrong [mapping]: target does not match discriminator tag |}]
;;

let%expect_test "a missing or malformed name can fall back without changing identity" =
  let doc = modern (json {|{"title":["first"],"type":"string"}|}) in
  let check c =
    let files = G.generate ~config:(config c) ~on_warning:print_warning doc |> require in
    assert (String.is_substring (output files "dto.mli") ~substring:"module Summary : sig")
  in
  check
    {|{"naming":{"type_name":{"select":"/title"},"renames":{"get_pets_response_200":"Summary"}}}|};
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [naming]: expected string; using fallback name |}];
  check
    {|{"naming":{"type_name":{"select":"/title/name"},"renames":{"get_pets_response_200":"Summary"}}}|};
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [naming]: invalid array index; using fallback name |}];
  let config = config {|{"naming":{"fallback":"tag"}}|} in
  let paths =
    json
      {|{"/v1/archive/index":{"get":{"tags":["search"],"responses":{"200":{"description":"OK","content":{"application/json":{"schema":{"type":"integer"}}}}}}}}|}
  in
  let files = G.generate ~config (replace doc "paths" paths) |> require in
  assert (
    String.is_substring
      (output files "dto.mli")
      ~substring:"module Search_get_response_200 : sig")
;;

let%expect_test "supported conditions are enforced and unsupported patterns need opt-in" =
  let doc =
    modern
      (json
         {|{"type":"string","if":{"minLength":1},"then":{"maxLength":5},"else":{"const":""},"not":{"const":"x"}}|})
  in
  let c = config {|{"schema_constraints":"warn"}|} in
  let files = G.generate ~on_warning:print_warning doc |> require in
  [%expect {||}];
  List.iter [ "if"; "then"; "else"; "not" ] ~f:(fun key ->
    assert (String.is_substring (output files "dto.ml") ~substring:("\\\"" ^ key ^ "\\\"")));
  let patterned =
    modern (json {|{"type":"object","patternProperties":{"[0-9]+":{"type":"string"}}}|})
  in
  print_error (G.validate patterned);
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/patternProperties [patternProperties]: expected a closed homogeneous dictionary with literal key patterns |}];
  require (G.validate ~config:c ~on_warning:print_warning patterned);
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/patternProperties [constraint]: patternProperties is retained in OpenAPI; additional values are decoded as JSON without key or value checks |}]
;;

let%expect_test "overlapping variants and incompatible scalar intersections fail" =
  let c = config {|{"unions":"variants"}|} in
  print_error
    (G.validate
       ~config:c
       (modern (json {|{"oneOf":[{"type":"integer"},{"type":"number"}]}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [oneOf]: branches overlap at decode time; use distinct types or required tags |}];
  print_error
    (G.validate
       ~config:c
       (modern (json {|{"allOf":[{"type":"integer"},{"type":"string"}]}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [allOf]: expected compatible scalar branches with one common type |}]
;;

let%expect_test "nullable enum guidance keeps the intersection of type and enum" =
  let doc = modern (json {|{"type":["string","null"],"enum":["a","b"]}|}) in
  let files = G.generate ~on_warning:print_warning doc |> require in
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/enum [enum]: enum excludes null; include null explicitly, for example ["a","b",null] |}];
  assert (not (String.is_substring (output files "dto.mli") ~substring:" option"));
  let nullable = modern (json {|{"type":["string","null"],"enum":["a","b",null]}|}) in
  let files = G.generate nullable |> require in
  assert (String.is_substring (output files "dto.mli") ~substring:" option");
  print_error
    (G.generate (modern (json {|{"type":["integer","null"],"enum":[1,2,null]}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/enum [enum]: expected a nonempty string enum; for nullable strings use type ["string","null"] and enum ["a","b",null] |}]
;;

let%expect_test "query wire format changes are explicit" =
  let doc =
    query_document {|[{"in":"query","name":"cap","schema":{"type":["string","null"]}}]|}
  in
  let c = config {|{"decode_errors":"auto"}|} in
  print_error (G.validate ~config:c doc);
  [%expect
    {| #/paths/~1catalog/get/parameters/0 [parameter]: nullable scalar query requires JSON content or nullable_query=literal_null |}];
  let c =
    config
      {|{"decode_errors":"auto","nullable_query":"literal_null","object_query":"json"}|}
  in
  require (G.validate ~on_warning:print_warning ~config:c doc);
  [%expect
    {| #/paths/~1catalog/get/parameters/0 [serialization]: literal null is reserved for the null value |}];
  let object_doc =
    query_document
      {|[{"in":"query","name":"criteria","schema":{"type":"object","additionalProperties":{"type":"string","enum":["yes","no"]}}}]|}
  in
  let files = G.generate ~on_warning:print_warning ~config:c object_doc |> require in
  [%expect
    {| #/paths/~1catalog/get/parameters/0 [serialization]: object_query=json changes the parameter to application/json content |}];
  assert (
    String.is_substring (output files "server.ml") ~substring:{|json_arg "criteria"|});
  let invalid =
    query_document
      {|[{"in":"query","name":"cap","style":"matrix","schema":{"type":"integer"}}]|}
  in
  print_error (G.validate ~config:c invalid);
  [%expect
    {| #/paths/~1catalog/get/parameters/0 [parameter]: scalar and array queries require style=form; objects also support deepObject with explode=true |}]
;;

let%expect_test "closing an inherited object is an explicit schema change" =
  let root =
    modern
      (json
         {|{"allOf":[{"$ref":"#/definitions/A"},{"properties":{"extra":{"type":"string"}}}]}|})
  in
  let root =
    replace
      root
      "definitions"
      (json
         {|{"A":{"$ref":"#/definitions/B"},"B":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"integer"}}}}|})
  in
  print_error (G.validate root);
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema [allOf]: closed branches forbid properties from other branches |}];
  let files =
    G.generate
      ~config:(config {|{"closed_all_of":"merge"}|})
      ~on_warning:print_warning
      root
    |> require
  in
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/allOf/0/additionalProperties [allOf]: closed_all_of=merge permits sibling properties in this closed branch |}];
  assert (String.is_substring (output files "dto.mli") ~substring:"extra :")
;;

let%expect_test "scalar intersections keep constraints visible and narrow enums" =
  let doc =
    modern
      (json
         {|{"allOf":[{"type":"string","enum":["a","b"]},{"enum":["b","c"],"minLength":1}]}|})
  in
  let files = G.generate ~on_warning:print_warning doc |> require in
  [%expect {||}];
  let dto = output files "dto.mli" in
  assert (String.is_substring dto ~substring:"| B");
  assert (not (String.is_substring dto ~substring:"| A"));
  assert (String.is_substring (output files "dto.ml") ~substring:"minLength")
;;

let%expect_test "local path items and response headers use operation names" =
  let doc =
    json
      {|{
    "openapi":"3.1.2","info":{"title":"Search","version":"1"},
    "paths":{"/catalog":{"$ref":"#/components/pathItems/List"}},
    "components":{
      "headers":{"Count":{"schema":{"type":"integer"}}},
      "pathItems":{"List":{"get":{"operationId":"browse","responses":{
        "200":{"description":"OK","headers":{"Count":{"$ref":"#/components/headers/Count"}},
        "content":{"application/json":{"schema":{"type":"boolean"}}}}
      }}}}
    }
  }|}
  in
  let files =
    G.generate ~config:(config {|{"naming":{"fallback":"operation_id"}}|}) doc |> require
  in
  assert (String.is_substring (output files "operations.mli") ~substring:"header_count");
  assert (
    String.is_substring
      (output files "dto.mli")
      ~substring:"module Browse_response_200 : sig")
;;

let selected =
  json
    {|{
 "openapi":"3.1.2","paths":{
 "/a":{"get":{"operationId":"readA","tags":["catalog","public"],"x-note":null,"responses":{"200":{"description":"OK","content":{"application/json":{"schema":{"type":"string","x-tag":"label"}}}}}}},
 "/b":{"get":{"operationId":"readB","tags":["internal","public"],"responses":{"200":{"description":"Broken","content":{"application/json":{"schema":{"$ref":"#/missing"}}}}}}},
 "/c":{"get":{"tags":["admin"],"security":[{"auth":[]}],"responses":{"204":{"description":"No content"}}}}
 }}|}
;;

let selection =
  { G.Selection.default with
    include_tags = [ "public" ]
  ; exclude_tags = [ "internal" ]
  ; group_by = `Tag
  }
;;

let%expect_test
    "selection precedes resolution, retains source metadata and controls targets"
  =
  let input = { G.Source.name = "api"; document = selected; group = None } in
  let contract = G.Contract.parse ~selection [ input ] |> require in
  let op = List.hd_exn (G.Contract.operations contract) in
  assert (String.equal (G.Operation.group op) "Catalog");
  assert (String.equal (G.Operation.operation_id op) "readA");
  assert (Poly.equal (G.Operation.extension op ~name:"x-note") (Some `Null));
  assert (Option.is_none (G.Operation.extension op ~name:"x-missing"));
  let use = List.hd_exn (G.Contract.schemas contract) in
  assert (Poly.equal (G.Schema.extension use ~name:"x-tag") (Some (`String "label")));
  let grouped =
    G.Contract.parse ~selection [ { input with group = Some "custom" } ] |> require
  in
  assert (
    String.equal
      (G.Operation.group (List.hd_exn (G.Contract.operations grouped)))
      "Custom");
  let files = G.Generator.run [ (module G.Server_codegen) ] contract |> require in
  assert (String.is_substring (output files "server.mli") ~substring:"module Catalog");
  List.iter
    [ [ `Dto ], 4; [ `Operations ], 6; [ `Dto; `Operations ], 6; [ `Server ], 8 ]
    ~f:(fun (emit, n) ->
      let files =
        G.generate
          ~selection:{ selection with emit; include_operations = [ "readA"; "readB" ] }
          selected
        |> require
      in
      assert (List.length files = n);
      assert (not (String.is_substring (output files "dto.ml") ~substring:"missing")));
  print_error
    (G.Generator.run [ (module G.Server_codegen); (module G.Server_codegen) ] contract);
  [%expect {| support.ml [file]: duplicate output path |}]
;;

let%expect_test "selection diagnostics and server-only authorization checks" =
  let check selection = G.validate ~selection selected in
  print_error (check { selection with include_operations = [ "readB" ] });
  [%expect {| #/paths [selection]: no operations selected |}];
  print_error (check { selection with include_operations = [ "unknown" ] });
  [%expect {| #/selection [operation_id]: unknown operationId unknown |}];
  let secured = { G.Selection.default with include_operations = [ "get_c" ] } in
  print_error (check secured);
  [%expect {| #/paths/~1c/get [security]: authorization generation is deferred |}];
  require
    (G.validate
       ~on_warning:print_warning
       ~selection:{ secured with emit = [ `Operations ] }
       selected);
  [%expect {| #/paths/~1c/get [security]: authorization generation is deferred |}];
  require
    (G.validate
       ~on_warning:print_warning
       ~selection:{ selection with exclude_tags = [ "unused"; "internal" ] }
       selected);
  [%expect {| #/selection [tag]: unknown tag unused |}]
;;

let%expect_test "computed IDs participate in uniqueness and reserved names are escaped" =
  let doc id =
    json
      (Stdlib.Printf.sprintf
         {|{"openapi":"3.1.2","paths":{"/a":{"get":{"responses":{"200":{}}}},"/b":{"get":{"operationId":"%s","responses":{"200":{}}}}}}|}
         id)
  in
  print_error (G.validate (doc "get_a"));
  [%expect
    {|
 #/paths/~1a/get [operation_id]: duplicate operationId get_a
 #/paths/~1b/get [operation_id]: duplicate operationId get_a |}];
  List.iter [ "Pack"; "Metadata"; "Extensions"; "getA" ] ~f:(fun id ->
    let ops = output (require (G.generate (doc id))) "operations.ml" in
    assert (String.is_substring ops ~substring:"__"));
  print_error (G.generate (doc ""));
  [%expect
    {| #/paths/~1b/get/operationId [operation_id]: expected a nonempty operationId |}]
;;

let%expect_test "extension type, external codec and validation rule diagnostics" =
  let check raw = print_error (G.validate ~selection ~config:(config raw) selected) in
  check {|{"operation_extensions":[{"key":"x-note","name":"note","type":"string"}]}|};
  [%expect {| #/paths/~1a/get/x-note [extension]: unexpected extension type |}];
  check
    {|{"operation_extensions":[{"key":"x-id","name":"id","type":"integer","required":true}]}|};
  [%expect {| #/paths/~1a/get/x-id [extension]: missing required extension |}];
  check
    {|{"external_types":[{"match":{"select":"/x-tag","equals":"label"},"module":"A"},{"match":{"select":"/x-tag","equals":"label"},"module":"B"}]}|};
  [%expect
    {| #/paths/~1a/get/responses/200/content/application~1json/schema [external_type]: multiple matching rules: #/config/external_types/0, #/config/external_types/1 |}];
  print_error
    (G.Config.of_yojson (json {|{"external_types":[{"match":{},"module":"Bad ()"}]}|}));
  [%expect
    {| #/config/external_types/0/module [external_type]: expected an OCaml module path |}];
  let doc = modern (json {|{"type":"string","pattern":"[a-z]+"}|}) in
  print_error (G.validate doc);
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/pattern [constraint]: unsupported pattern; use a literal with optional ^ and $ anchors or .* |}];
  require
    (G.validate
       ~config:(config {|{"schema_constraints":"warn"}|})
       ~on_warning:print_warning
       doc);
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/pattern [constraint]: unsupported pattern; use a literal with optional ^ and $ anchors or .*; retained in OpenAPI only |}]
;;

let%expect_test "external types apply to nullable payloads and fail on headers" =
  let config =
    config
      {|{"external_types":[{"match":{"select":"/x-domain/id","equals":"Label"},"module":"App.Label"}]}|}
  in
  let doc =
    modern
      (json {|{"anyOf":[{"type":"string"},{"type":"null"}],"x-domain":{"id":"Label"}}|})
  in
  let files = require (G.generate ~config doc) in
  let dto = output files "dto.mli" in
  assert (String.is_substring dto ~substring:"type t = App.Label.t");
  assert (String.is_substring dto ~substring:".t option");
  let header =
    replace
      doc
      "paths"
      (json
         {|{"/a":{"get":{"responses":{"200":{"headers":{"X-Label":{"schema":{"type":"string","x-domain":{"id":"Label"}}}}}}}}}|})
  in
  print_error (G.validate ~config header);
  [%expect
    {| #/paths/~1a/get/responses/200/headers/X-Label/schema [external_type]: #/config/external_types/0 cannot bind a parameter or header |}]
;;

let%test_unit "shared references preserve both uses and their extension metadata" =
  let doc =
    json
      {|{
  "openapi":"3.1.2","components":{"schemas":{"Row":{"type":"object","properties":{"value":{"type":"string","x-value":1}}}}},
  "paths":{"/a":{"get":{"responses":{
    "200":{"content":{"application/json":{"schema":{"$ref":"#/components/schemas/Row"}}}},
    "201":{"content":{"application/json":{"schema":{"$ref":"#/components/schemas/Row"}}}}
  }}}}
 }|}
  in
  let contract = G.Contract.parse [ source "rows" doc ] |> require in
  let schemas = G.Contract.schemas contract in
  let nested =
    List.filter schemas ~f:(fun s ->
      Poly.equal (G.Schema.extension s ~name:"x-value") (Some (`Int 1)))
  in
  assert (List.length nested = 2);
  assert (
    List.count schemas ~f:(fun s ->
      Poly.equal (G.Schema.origin s) (Some "#/components/schemas/Row"))
    = 2);
  assert (
    List.length
      (List.dedup_and_sort (List.map nested ~f:G.Schema.pointer) ~compare:String.compare)
    = 2)
;;

let%expect_test "extension overflow and fractional divisors are diagnosed" =
  let c =
    config {|{"operation_extensions":[{"key":"x-rank","name":"rank","type":"integer"}]}|}
  in
  let paths =
    json {|{"/a":{"get":{"x-rank":9223372036854775808,"responses":{"204":{}}}}}|}
  in
  print_error (G.validate ~config:c (replace selected "paths" paths));
  [%expect {| #/paths/~1a/get/x-rank [extension]: integer outside int64 range |}];
  print_error (G.validate (modern (json {|{"type":"number","multipleOf":0.01}|})));
  [%expect
    {| #/paths/~1pets/get/responses/200/content/application~1json/schema/multipleOf [constraint]: multipleOf requires a positive int64 divisor |}]
;;
