open! Base
open Typed_endpoint
module S = Json_schema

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

module Warehouse = struct
  module Part = struct
    type t = string [@@deriving yojson, jsonschema { qualified = false }]
  end
end

type shipment =
  { item : item
  ; state : state
  ; parts : Warehouse.Part.t list
  ; previous : status [@jsonschema.description "Previous state"] [@default Pending]
  }
[@@deriving yojson, jsonschema { qualified = false }]

type branch = { leaves : leaf list }

and leaf = { parent : branch option }
[@@deriving yojson, jsonschema { qualified = false }]

type chain = { next : chain option } [@@deriving yojson, jsonschema { qualified = false }]
type 'a box = { payload : 'a } [@@deriving yojson, jsonschema { qualified = false }]
type parcel = int box [@@deriving yojson, jsonschema { qualified = false }]

module Code = struct
  type t = string [@@deriving yojson, jsonschema]

  let t_jsonschema = S.string ~min_length:1 () |> S.named "PublicCode"
end

type config = { code : Code.t } [@@deriving yojson, jsonschema]

module Enum = struct
  type t =
    | A
    | B
  [@@jsonschema.schema_name "Nullary"] [@@deriving yojson, jsonschema]
end

module Payload = struct
  type t =
    | Empty [@name "empty"]
    | Value of int
    | Pair of string * bool
    | Row of
        { name : string
        ; count : int
        }
  [@@deriving yojson, jsonschema { qualified = false }]
end

module Poly = struct
  type base =
    [ `A
    | `Value of int
    ]
  [@@deriving yojson, jsonschema { qualified = false }]

  type t =
    [ base
    | `Pair of string * bool
    ]
  [@@deriving yojson, jsonschema { qualified = false }]
end

module Tuple = struct
  type t = int * string [@@deriving yojson, jsonschema { qualified = false }]
end

module Result_payload = struct
  type ('a, 'b) result = ('a, 'b) Result.t =
    | Ok of 'a
    | Error of 'b
  [@@deriving yojson]

  type t = (int, string) result
  [@@jsonschema.schema_name "Result"] [@@deriving yojson, jsonschema]
end

module Fields = struct
  type t =
    { count : int
    ; nullable : string option
    ; optional : string option [@default None]
    ; renamed : string [@key "wire"]
    ; wide : int64 [@encoding `string]
    ; values : bool array
    }
  [@@deriving yojson, jsonschema { qualified = false }]
end

module Primitives = struct
  type t =
    { small : int32
    ; wide : int64
    ; number : float
    ; letter : char
    ; data : bytes
    ; empty : unit
    }
  [@@deriving yojson, jsonschema { qualified = false }]
end

module Recursive = struct
  type t =
    { value : int
    ; next : t option
    }
  [@@deriving yojson, jsonschema { qualified = false }]
end

module String_recursive = struct
  type t =
    { value : string
    ; next : t option
    }
  [@@deriving yojson, jsonschema { qualified = false }]
end

module Nested = struct
  type t =
    { left : Recursive.t
    ; right : String_recursive.t
    }
  [@@deriving yojson, jsonschema { qualified = false }]
end

module Mutual = struct
  type a = { next : b option }
  and b = { previous : a option } [@@deriving yojson, jsonschema { qualified = false }]

  type t = a [@@deriving yojson, jsonschema { qualified = false }]
end

module Generic = struct
  type 'a box = { value : 'a } [@@deriving yojson, jsonschema { qualified = false }]
  type t = int box [@@deriving yojson, jsonschema { qualified = false }]
end

module Open_record = struct
  type t = { value : int }
  [@@deriving yojson { strict = false }, jsonschema { qualified = false }]
end

let fixture name schema ~accept ~reject =
  let exported = S.to_yojson_for_typescript schema |> Result.ok_or_failwith in
  `Assoc
    [ "name", `String name
    ; "original", S.to_yojson schema
    ; "exported", exported
    ; "accept", `List accept
    ; "reject", `List reject
    ]
;;

let wire name schema encode decode values ~reject =
  let accept = List.map values ~f:encode in
  List.iter accept ~f:(fun value -> assert (Result.is_ok (decode value)));
  fixture name schema ~accept ~reject
;;

let () =
  let int value = `Int value in
  let str value = `String value in
  let list values = `List values in
  let obj values = `Assoc values in
  let literal = obj [ "kind", str "fixed"; "count", int 2 ] in
  let boolean_refs =
    S.object_
      ~properties:
        [ ( "anything"
          , S.pack (S.Deriver.root_ref ~root:"Any" ~definitions:[ "Any", S.pack S.any ]) )
        ; ( "nothing"
          , S.pack
              (S.Deriver.root_ref ~root:"Never" ~definitions:[ "Never", S.pack S.never ])
          )
        ]
      ~required:[ "anything" ]
      ~additional_properties:Deny
      ()
  in
  let item = { id = 1; status = Pending } in
  let status = S.string ~enum:[ "Pending"; "Done" ] () |> S.named "StatusT" in
  let job =
    S.object_
      ~properties:
        [ "state", S.pack status; "previous", S.pack (S.named "TaskStatus" status) ]
      ~required:[ "state"; "previous" ]
      ~additional_properties:Deny
      ()
    |> S.named "ManualJob"
  in
  [ fixture
      "StatusT"
      status
      ~accept:[ str "Pending"; str "Done" ]
      ~reject:[ list [ str "Pending" ]; str "Other" ]
  ; fixture
      "ManualJob"
      job
      ~accept:[ obj [ "state", str "Done"; "previous", str "Pending" ] ]
      ~reject:[ obj [ "state", list [ str "Done" ]; "previous", str "Pending" ] ]
  ; wire
      "TypescriptFixtureConfig"
      config_jsonschema
      config_to_yojson
      config_of_yojson
      [ { code = "x" } ]
      ~reject:[ obj [ "code", str "" ] ]
  ; wire
      "CatalogItem"
      Catalog.item_jsonschema
      Catalog.item_to_yojson
      Catalog.item_of_yojson
      [ { id = 1; status = Pending } ]
      ~reject:[ obj [ "id", int 1; "status", str "Pending" ] ]
  ; wire
      "Item"
      item_jsonschema
      item_to_yojson
      item_of_yojson
      [ item ]
      ~reject:[ obj [ "id", int 1; "status", str "Pending" ] ]
  ; wire
      "Shipment"
      shipment_jsonschema
      shipment_to_yojson
      shipment_of_yojson
      [ { item; state = Done; parts = [ "part" ]; previous = Running } ]
      ~reject:[ obj [] ]
  ; wire
      "Branch"
      branch_jsonschema
      branch_to_yojson
      branch_of_yojson
      [ { leaves = [ { parent = Some { leaves = [] } } ] } ]
      ~reject:[ obj [ "leaves", list [ obj [] ] ] ]
  ; wire
      "Chain"
      chain_jsonschema
      chain_to_yojson
      chain_of_yojson
      [ { next = Some { next = None } } ]
      ~reject:[ obj [ "next", int 1 ] ]
  ; wire
      "Parcel"
      parcel_jsonschema
      parcel_to_yojson
      parcel_of_yojson
      [ { payload = 4 } ]
      ~reject:[ obj [] ]
  ; wire
      "Nullary"
      Enum.t_jsonschema
      Enum.to_yojson
      Enum.of_yojson
      [ A; B ]
      ~reject:[ str "A"; list [ str "C" ]; list [ str "A"; int 1 ] ]
  ; wire
      "Payload"
      Payload.t_jsonschema
      Payload.to_yojson
      Payload.of_yojson
      [ Empty; Value 3; Pair ("x", true); Row { name = "r"; count = 2 } ]
      ~reject:[ list [ str "Value"; str "wrong" ]; list [ str "empty"; int 1 ] ]
  ; wire
      "Poly"
      Poly.t_jsonschema
      Poly.to_yojson
      Poly.of_yojson
      [ `A; `Value 2; `Pair ("x", false) ]
      ~reject:[ list [ str "Value"; str "wrong" ]; list [ str "Missing" ] ]
  ; wire
      "Tuple"
      Tuple.t_jsonschema
      Tuple.to_yojson
      Tuple.of_yojson
      [ 1, "x" ]
      ~reject:[ list [ int 1 ]; list [ str "x"; int 1 ]; list [ int 1; str "x"; int 2 ] ]
  ; wire
      "Result"
      Result_payload.t_jsonschema
      Result_payload.to_yojson
      Result_payload.of_yojson
      [ Ok 1; Error "failure" ]
      ~reject:[ list [ str "Ok"; str "wrong" ]; list [ str "Error"; int 2 ] ]
  ; wire
      "Fields"
      Fields.t_jsonschema
      Fields.to_yojson
      Fields.of_yojson
      [ { count = 1
        ; nullable = None
        ; optional = None
        ; renamed = "x"
        ; wide = 42L
        ; values = [| true |]
        }
      ; { count = 2
        ; nullable = Some "x"
        ; optional = Some "y"
        ; renamed = "z"
        ; wide = 43L
        ; values = [||]
        }
      ]
      ~reject:[ obj []; obj [ "count", str "wrong" ] ]
  ; wire
      "Recursive"
      Recursive.t_jsonschema
      Recursive.to_yojson
      Recursive.of_yojson
      [ { value = 1; next = Some { value = 2; next = None } } ]
      ~reject:[ obj [ "value", str "wrong"; "next", `Null ] ]
  ; wire
      "Primitives"
      Primitives.t_jsonschema
      Primitives.to_yojson
      Primitives.of_yojson
      [ { small = 1l
        ; wide = 2L
        ; number = 1.5
        ; letter = 'a'
        ; data = Bytes.of_string "x"
        ; empty = ()
        }
      ]
      ~reject:[ obj [] ]
  ; wire
      "Nested"
      Nested.t_jsonschema
      Nested.to_yojson
      Nested.of_yojson
      [ { left = { value = 1; next = None }
        ; right = { value = "x"; next = Some { value = "y"; next = None } }
        }
      ]
      ~reject:
        [ obj
            [ "left", obj [ "value", str "wrong"; "next", `Null ]
            ; "right", obj [ "value", str "x"; "next", `Null ]
            ]
        ]
  ; wire
      "Mutual"
      Mutual.t_jsonschema
      Mutual.to_yojson
      Mutual.of_yojson
      [ { next = Some { previous = Some { next = None } } } ]
      ~reject:[ obj [ "next", int 1 ] ]
  ; wire
      "Generic"
      Generic.t_jsonschema
      Generic.to_yojson
      Generic.of_yojson
      [ { value = 1 } ]
      ~reject:[ obj [] ]
  ; wire
      "OpenRecord"
      Open_record.t_jsonschema
      Open_record.to_yojson
      Open_record.of_yojson
      [ { value = 1 } ]
      ~reject:[ obj [ "value", str "wrong" ] ]
  ; fixture
      "Dictionary"
      (S.dictionary ~values:(S.integer ()))
      ~accept:[ obj [ "a", int 1; "b", int 2 ]; obj [] ]
      ~reject:[ obj [ "a", str "wrong" ] ]
  ; fixture
      "Collection"
      (S.list ~items:(S.string ()) ())
      ~accept:[ list []; list [ str "a"; str "b" ] ]
      ~reject:[ list [ int 1 ] ]
  ; fixture
      "Union"
      (S.one_of [ S.as_json (S.integer ()); S.as_json (S.string ()) ])
      ~accept:[ int 1; str "x" ]
      ~reject:[ `Null; obj [] ]
  ; fixture
      "Intersection"
      (S.all_of [ S.string ~min_length:1 (); S.string ~max_length:3 () ])
      ~accept:[ str "x"; str "abc" ]
      ~reject:[ str ""; str "abcd"; int 1 ]
  ; fixture
      "RootRecursive"
      (S.Unsafe.of_yojson
         (Yojson.Safe.from_string
            {|{"type":"object","properties":{"next":{"anyOf":[{"type":"null"},{"$ref":"#"}]}},"required":["next"],"additionalProperties":false}|}))
      ~accept:[ obj [ "next", `Null ]; obj [ "next", obj [ "next", `Null ] ] ]
      ~reject:[ obj [ "next", int 1 ]; obj [] ]
  ; fixture
      "StringEnum"
      (S.string ~enum:[ "red"; "blue" ] ())
      ~accept:[ str "red"; str "blue" ]
      ~reject:[ str "green"; int 1 ]
  ; fixture
      "Literal"
      (S.with_const ~encode:Fn.id literal S.any)
      ~accept:[ literal ]
      ~reject:[ obj [ "kind", str "other"; "count", int 2 ] ]
  ; fixture
      "CompositeEnum"
      (S.with_enum ~encode:Fn.id [ list [ str "a" ]; list [ str "b" ] ] S.any)
      ~accept:[ list [ str "a" ]; list [ str "b" ] ]
      ~reject:[ list [ str "c" ] ]
  ; fixture
      "TypedTail"
      (S.list
         ~prefix_items:[ S.as_json (S.integer ()) ]
         ~items:(S.as_json (S.string ()))
         ~min_items:1
         ())
      ~accept:[ list [ int 1 ]; list [ int 1; str "x"; str "y" ] ]
      ~reject:[ list []; list [ int 1; int 2 ] ]
  ; fixture "Any" S.any ~accept:[ `Null; int 1; str "x"; obj []; list [] ] ~reject:[]
  ; fixture "Never" S.never ~accept:[] ~reject:[ `Null; int 1; obj []; list [] ]
  ; fixture
      "BooleanRefs"
      boolean_refs
      ~accept:[ obj [ "anything", int 1 ]; obj [ "anything", `Null ] ]
      ~reject:[ obj []; obj [ "anything", int 1; "nothing", int 1 ] ]
  ]
  |> (fun fixtures -> `List fixtures)
  |> Yojson.Safe.to_string
  |> Stdlib.print_endline
;;
