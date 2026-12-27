open! Base
open Typed_endpoint
module S = Json_schema
module E = Make (Typed_endpoint_testing)

type status =
  | Pending
  | Running
  | Done
[@@deriving yojson, jsonschema { qualified = false }]

type item =
  { id : int
  ; status : status
  }
[@@deriving yojson, jsonschema { qualified = false }]

type state = status [@@deriving yojson, jsonschema { qualified = false }]

module Store = struct
  module Stock = struct
    type t =
      { item : item
      ; source : Schema_dependency.Inventory.t
      }
    [@@deriving yojson, jsonschema { qualified = false }]
  end
end

module Other = struct
  module Stock = struct
    type t = int [@@deriving yojson, jsonschema { qualified = false }]
  end
end

type 'a box = { data : 'a } [@@deriving yojson, jsonschema { qualified = false }]

type tree_node =
  { children : tree_node list
  ; state : state
  }
[@@deriving yojson, jsonschema { qualified = false }]

type left = { right : right option }

and right = { left : left option }
[@@jsonschema.schema_name "Peer"] [@@deriving yojson, jsonschema { qualified = false }]

let member = Yojson.Safe.Util.member
let print value = Stdlib.print_endline (Yojson.Safe.to_string value)
let property name schema = schema |> member "properties" |> member name
let definition name schema = schema |> member "$defs" |> member name
let name schema = S.schema_name schema |> Option.value_exn

let%expect_test "short names preserve variant references" =
  assert (String.equal (name item_jsonschema) "Item");
  assert (String.equal (name status_jsonschema) "Status");
  let schema = S.to_yojson item_jsonschema in
  print (property "status" schema);
  [%expect {| {"$ref":"#/$defs/Status"} |}];
  assert (Yojson.Safe.equal (definition "Status" schema) (S.to_yojson status_jsonschema));
  assert (Yojson.Safe.equal (member "$id" schema) `Null)
;;

let%expect_test "nested modules and external manifests keep their names transitively" =
  assert (String.equal (name Other.Stock.t_jsonschema) "OtherStock");
  assert (String.equal (name Store.Stock.t_jsonschema) "StoreStock");
  let schema = S.to_yojson Store.Stock.t_jsonschema in
  print (property "source" schema);
  [%expect {| {"$ref":"#/$defs/Inventory"} |}];
  print (definition "Inventory" schema);
  [%expect {| {"type":"string"} |}];
  print (definition "Item" schema |> property "status");
  [%expect {| {"$ref":"#/$defs/Status"} |}];
  assert (Yojson.Safe.equal (definition "Status" schema) (S.to_yojson status_jsonschema))
;;

let%test_unit "generic names do not specialize erased parameters" =
  let a : int box S.t = box_jsonschema in
  let b : string box S.t = box_jsonschema in
  assert (String.equal (name a) "Box");
  assert (S.equal a b);
  assert (Yojson.Safe.equal (property "data" (S.to_yojson a)) (`Bool true))
;;

let%expect_test "recursive groups use public names including overrides" =
  let tree = S.to_yojson tree_node_jsonschema in
  assert (String.equal (name state_jsonschema) "State");
  print (member "$ref" tree);
  [%expect {| "#/$defs/TreeNode" |}];
  print (definition "TreeNode" tree |> property "children" |> member "items");
  [%expect {| {"$ref":"#/$defs/TreeNode"} |}];
  print (definition "State" tree);
  [%expect {| {"$ref":"#/$defs/Status"} |}];
  assert (String.equal (name right_jsonschema) "Peer");
  print (definition "Left" (S.to_yojson right_jsonschema) |> property "right");
  [%expect {| {"anyOf":[{"$ref":"#/$defs/Peer"},{"type":"null"}]} |}];
  print (definition "Peer" (S.to_yojson left_jsonschema) |> property "left");
  [%expect {| {"anyOf":[{"$ref":"#/$defs/Left"},{"type":"null"}]} |}]
;;

type operation =
  | Change of { values : (item list, state array) Result.t option }
  | Snapshot of Store.Stock.t
[@@deriving jsonschema { no_yojson = true }]

let%test_unit "nested containers and variant payloads share one definitions map" =
  let schema = S.to_yojson operation_jsonschema in
  let defs = member "$defs" schema |> Yojson.Safe.Util.to_assoc in
  assert (List.length defs = 5);
  List.iter [ "Item"; "State"; "StoreStock"; "Inventory"; "Status" ] ~f:(fun key ->
    assert (List.Assoc.mem defs key ~equal:String.equal));
  let branch index json = member "anyOf" json |> Yojson.Safe.Util.index index in
  let argument json = member "prefixItems" json |> Yojson.Safe.Util.index 1 in
  let result = schema |> branch 0 |> argument |> property "values" |> branch 0 in
  let target index =
    result |> branch index |> argument |> member "items" |> member "$ref"
  in
  assert (Yojson.Safe.equal (target 0) (`String "#/$defs/State"));
  assert (Yojson.Safe.equal (target 1) (`String "#/$defs/Item"))
;;

type plain = string [@@deriving yojson, jsonschema { named = false }]
type disabled = { value : plain } [@@deriving yojson, jsonschema { named = false }]

let%expect_test "disabling names on both types retains inline schemas" =
  assert (Option.is_none (S.schema_name plain_jsonschema));
  assert (Option.is_none (S.schema_name disabled_jsonschema));
  print (property "value" (S.to_yojson disabled_jsonschema));
  [%expect {| {"type":"string"} |}]
;;

let route path schema =
  let module Payload = struct
    type t = Yojson.Safe.t

    let t_jsonschema = S.as_json schema
    let to_yojson = Fn.id
  end
  in
  let open E in
  get / path
  |> documented
  |> accepts Request.empty
  |> returns (case `OK (Response.json (module Payload)))
  ==> fun ok () () -> respond ok `Null
;;

let group routes = E.Group.make_with_context ~context:(E.Context.return ()) routes

let response doc path =
  doc
  |> member "paths"
  |> member path
  |> member "get"
  |> member "responses"
  |> member "200"
  |> member "content"
  |> member "application/json"
  |> member "schema"
;;

let%expect_test "OpenAPI registers transitive components and resolves cycles" =
  let list = S.list ~items:(S.nullable item_jsonschema) () in
  let compiled =
    E.compile_exn
      [ group
          [ route "stock" Store.Stock.t_jsonschema
          ; route "items" list
          ; route "tree" tree_node_jsonschema
          ; route "left" left_jsonschema
          ; route "right" right_jsonschema
          ]
      ]
  in
  let doc = E.Compiled.openapi compiled in
  let schemas = doc |> member "components" |> member "schemas" in
  print (response doc "/stock");
  [%expect {| {"$ref":"#/components/schemas/StoreStock"} |}];
  print (response doc "/items" |> member "items");
  [%expect {| {"anyOf":[{"$ref":"#/components/schemas/Item"},{"type":"null"}]} |}];
  print (member "Item" schemas |> property "status");
  [%expect {| {"$ref":"#/components/schemas/Status"} |}];
  print (member "State" schemas);
  [%expect {| {"$ref":"#/components/schemas/Status"} |}];
  print (member "TreeNode" schemas |> property "children" |> member "items");
  [%expect {| {"$ref":"#/components/schemas/TreeNode"} |}];
  print (member "Peer" schemas |> property "left");
  [%expect {| {"anyOf":[{"$ref":"#/components/schemas/Left"},{"type":"null"}]} |}];
  assert (not (Yojson.Safe.equal (member "Status" schemas) `Null));
  assert (not (String.is_substring (Yojson.Safe.to_string doc) ~substring:"#/$defs/"))
;;

module Conflict = struct
  type t = int [@@jsonschema.schema_name "Status"] [@@deriving yojson, jsonschema]
  type container = { value : t } [@@deriving yojson, jsonschema]
end

let%test_unit
    "incompatible transitive names are rejected across endpoints and in one document"
  =
  (match
     E.compile
       [ group [ route "a" item_jsonschema; route "b" Conflict.container_jsonschema ] ]
   with
   | Error [ E.Compile_error.Conflicting_schema "Status" ] -> ()
   | _ -> assert false);
  match
    S.object_
      ~properties:
        [ "item", S.pack item_jsonschema; "other", S.pack Conflict.container_jsonschema ]
      ()
  with
  | exception S.Invalid_schema "conflicting named schema Status" -> ()
  | _ -> assert false
;;

module External = struct
  type t = string [@@deriving yojson]

  let t_jsonschema = S.with_openapi ~schema_name:"Identifier" (S.string ())
end

type manual =
  { key : External.t
  ; state : status [@default Running] [@jsonschema.description "Current state"]
  }
[@@deriving yojson, jsonschema]

type mixed =
  { key : External.t
  ; item : item
  }
[@@deriving yojson, jsonschema { named = false }]

let%expect_test "default parents import manual names and annotations remain local" =
  let schema = S.to_yojson manual_jsonschema in
  print (property "key" schema);
  [%expect {| {"$ref":"#/$defs/Identifier"} |}];
  print (property "state" schema);
  [%expect
    {| {"default":["Running"],"description":"Current state","$ref":"#/$defs/Status"} |}];
  assert (Yojson.Safe.equal (definition "Status" schema) (S.to_yojson status_jsonschema));
  let mixed = S.to_yojson mixed_jsonschema in
  print (property "key" mixed);
  [%expect {| {"type":"string"} |}];
  print (property "item" mixed);
  [%expect {| {"$ref":"#/$defs/Item"} |}];
  assert (Option.is_none (S.schema_name mixed_jsonschema))
;;

let%test_unit "OpenAPI overrides and schema-shaped examples do not alter local references"
  =
  let example = `Assoc [ "$ref", `String "#/$defs/Status" ] in
  let tree = S.with_examples ~encode:Fn.id [ example ] (S.as_json tree_node_jsonschema) in
  let renamed = S.with_openapi ~schema_name:"PublicTree" tree in
  assert (S.equal tree renamed);
  assert (
    Yojson.Safe.equal
      (S.to_yojson tree |> definition "TreeNode" |> member "examples")
      (`List [ example ]));
  let components =
    E.compile_exn [ group [ route "tree" renamed ] ]
    |> E.Compiled.openapi
    |> member "components"
    |> member "schemas"
  in
  let root = member "PublicTree" components in
  assert (Yojson.Safe.equal (member "examples" root) (`List [ example ]));
  assert (Yojson.Safe.equal (member "TreeNode" components) root)
;;

let%test_unit "local definitions share the root namespace with named DTOs" =
  let local name =
    S.Deriver.root_ref ~root:name ~definitions:[ name, S.pack (S.string ()) ]
  in
  let combine name =
    S.object_ ~properties:[ "id", S.pack (local name); "item", S.pack item_jsonschema ] ()
  in
  let schema = S.to_yojson (combine "Id") in
  assert (Yojson.Safe.equal (definition "Id" schema) (S.to_yojson (S.string ())));
  assert (Yojson.Safe.equal (definition "Status" schema) (S.to_yojson status_jsonschema));
  let imported =
    S.Deriver.with_definitions
      [ "Item", S.pack item_jsonschema ]
      (S.Deriver.type_ref "Item")
    |> S.to_yojson
  in
  assert (Yojson.Safe.equal (definition "Item" imported) (definition "Item" schema));
  match combine "Status" with
  | exception S.Invalid_schema "conflicting named schema Status" -> ()
  | _ -> assert false
;;

type config = { retries : int } [@@deriving yojson, jsonschema]
type settings = int [@@deriving yojson, jsonschema { qualified = false }]
type t = string [@@deriving yojson, jsonschema { qualified = false }]

let%test_unit "top-level t uses the file name exactly once in both modes" =
  assert (String.equal (name Typed_schema_signature.int_schema) "TypedSchemaSignature");
  assert (String.equal (name t_jsonschema) "NamedSchemaTest")
;;

module Qualified = struct
  type t = { next : t option } [@@deriving yojson, jsonschema]
  type id = int [@@deriving yojson, jsonschema { named = true }]

  type public = string
  [@@jsonschema.schema_name "ExternalId"]
  [@@deriving yojson, jsonschema { named = true; qualified = true }]

  type hidden = string [@@deriving yojson, jsonschema { named = false; qualified = true }]
end

let%expect_test "default names distinguish top-level config types from two files" =
  let doc =
    E.compile_exn
      [ group
          [ route "local" config_jsonschema
          ; route "external" Schema_dependency.config_jsonschema
          ]
      ]
    |> E.Compiled.openapi
  in
  print (response doc "/local");
  [%expect {| {"$ref":"#/components/schemas/NamedSchemaTestConfig"} |}];
  print (response doc "/external");
  [%expect {| {"$ref":"#/components/schemas/SchemaDependencyConfig"} |}];
  let schemas = doc |> member "components" |> member "schemas" in
  print (member "NamedSchemaTestConfig" schemas |> property "retries");
  [%expect {| {"type":"integer"} |}];
  print (member "SchemaDependencyConfig" schemas |> property "enabled");
  [%expect {| {"type":"boolean"} |}]
;;

let%test_unit "qualification respects recursion, overrides and opt-out" =
  let schema = Qualified.t_jsonschema in
  assert (String.equal (name schema) "NamedSchemaTestQualified");
  assert (String.equal (name Qualified.id_jsonschema) "NamedSchemaTestQualifiedId");
  assert (
    Yojson.Safe.equal
      (S.to_yojson schema |> member "$ref")
      (`String "#/$defs/NamedSchemaTestQualified"));
  assert (String.equal (name Qualified.public_jsonschema) "ExternalId");
  assert (Option.is_none (S.schema_name Qualified.hidden_jsonschema))
;;

let%test_unit "short names from different files still reject incompatible definitions" =
  match
    E.compile
      [ group
          [ route "local" settings_jsonschema
          ; route "external" Schema_dependency.settings_jsonschema
          ]
      ]
  with
  | Error [ E.Compile_error.Conflicting_schema "Settings" ] -> ()
  | _ -> assert false
;;

module String_status = struct
  type t =
    | Pending
    | Done

  let encode = function
    | Pending -> "Pending"
    | Done -> "Done"
  ;;

  let to_yojson value = `String (encode value)

  let t_jsonschema =
    S.string ~enum:[ "Pending"; "Done" ] () |> S.contramap ~f:encode |> S.named "StatusT"
  ;;
end

module Shadowed = struct
  type t = string [@@deriving yojson, jsonschema]

  let t_jsonschema = S.string ~min_length:1 () |> S.named "Label"
end

type job =
  { state : String_status.t
  ; label : Shadowed.t
  }
[@@deriving to_yojson, jsonschema]

let%expect_test "handwritten enums and replacement schemas keep their JSON codecs" =
  assert (String.equal (name String_status.t_jsonschema) "StatusT");
  print (job_to_yojson { state = Pending; label = "ready" });
  [%expect {| {"state":"Pending","label":"ready"} |}];
  let schema = S.to_yojson job_jsonschema in
  print (property "state" schema);
  [%expect {| {"$ref":"#/$defs/StatusT"} |}];
  print (definition "StatusT" schema);
  [%expect {| {"type":"string","enum":["Pending","Done"]} |}];
  print (property "label" schema);
  [%expect {| {"$ref":"#/$defs/Label"} |}];
  print (definition "Label" schema);
  [%expect {| {"type":"string","minLength":1} |}];
  assert (Yojson.Safe.equal (definition "NamedSchemaTestShadowed" schema) `Null)
;;

let%expect_test "one hand-written schema supports two independent component names" =
  let original = String_status.t_jsonschema in
  let alternate = S.named "TaskStatus" original in
  let doc =
    E.compile_exn
      [ group
          [ route "job" job_jsonschema; route "state" original; route "task" alternate ]
      ]
    |> E.Compiled.openapi
  in
  let schemas = doc |> member "components" |> member "schemas" in
  print (response doc "/state");
  [%expect {| {"$ref":"#/components/schemas/StatusT"} |}];
  print (response doc "/task");
  [%expect {| {"$ref":"#/components/schemas/TaskStatus"} |}];
  print (member "NamedSchemaTestJob" schemas |> property "state");
  [%expect {| {"$ref":"#/components/schemas/StatusT"} |}];
  assert (Yojson.Safe.equal (member "StatusT" schemas) (S.to_yojson original));
  assert (Yojson.Safe.equal (member "TaskStatus" schemas) (S.to_yojson original));
  assert (Yojson.Safe.equal (member "Label" schemas) (S.to_yojson Shadowed.t_jsonschema));
  assert (Yojson.Safe.equal (member "StatusT_2" schemas) `Null)
;;

let%expect_test "naming a manual root promotes its existing local definitions" =
  let local : string S.t =
    S.Deriver.root_ref ~root:"Key" ~definitions:[ "Key", S.pack (S.string ()) ]
  in
  let schema = S.named "PublicKey" local in
  assert (S.equal local schema);
  let components =
    E.compile_exn [ group [ route "key" schema ] ]
    |> E.Compiled.openapi
    |> member "components"
    |> member "schemas"
  in
  print (member "PublicKey" components);
  [%expect {| {"$ref":"#/components/schemas/Key"} |}];
  print (member "Key" components);
  [%expect {| {"type":"string"} |}]
;;

let%test_unit "manual names validate identifiers and prevent shadowing dependencies" =
  let reject f =
    match f () with
    | exception S.Invalid_schema _ -> ()
    | _ -> assert false
  in
  List.iter [ ""; "lower"; "Invalid/Key"; "Bad~Key" ] ~f:(fun name ->
    reject (fun () -> S.named name (S.string ())));
  reject (fun () -> S.named "StatusT" job_jsonschema);
  assert (S.equal tree_node_jsonschema (S.named "TreeNode" tree_node_jsonschema))
;;
