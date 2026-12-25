open! Base
open Model

(* Prove that at most one decoder accepts a value using only checks that the
   generated codecs actually perform. Bounds and patterns are documentation. *)
let rec disjoint left right =
  match left, right with
  | Any, _ | _, Any -> false
  | Union xs, other | other, Union xs ->
    List.for_all xs ~f:(fun n -> disjoint n.kind other)
  | One_of (_, xs), other | other, One_of (_, xs) ->
    List.for_all xs ~f:(fun (_, n) -> disjoint n.kind other)
  | Nullable _, Nullable _ | Nullable _, Null | Null, Nullable _ -> false
  | Nullable n, other | other, Nullable n -> disjoint n.kind other
  | Enum xs, Enum ys -> not (List.exists xs ~f:(List.mem ys ~equal:String.equal))
  | Object (xs, xe), Object (ys, ye) ->
    let conflicts props others extra =
      List.exists props ~f:(fun (p : property) ->
        p.required
        &&
        match List.find others ~f:(fun (q : property) -> String.equal p.wire q.wire) with
        | None ->
          Option.value_map extra ~default:true ~f:(fun n -> disjoint p.node.kind n.kind)
        | Some q -> disjoint p.node.kind q.node.kind)
    in
    conflicts xs ys ye || conflicts ys xs xe
  | (Integer | Number), (Integer | Number)
  | String, (Enum _ | String)
  | Enum _, String
  | Array _, Array _
  | Bool, Bool
  | Null, Null -> false
  | _ -> true
;;

let union p key nodes =
  if List.is_empty nodes then
    fail p key "expected at least one branch";
  let rec check = function
    | [] -> ()
    | n :: rest ->
      if List.exists rest ~f:(fun other -> not (disjoint n.kind other.kind)) then
        fail p key "branches overlap at decode time; use distinct types or required tags";
      check rest
  in
  check nodes;
  Union nodes
;;

let scalar_all_of p branches =
  let invalid () =
    fail p "allOf" "expected compatible scalar branches with one common type"
  in
  let types =
    List.filter_map branches ~f:(fun b ->
      match get b "type" with
      | Some (`String (("string" | "number" | "integer" | "boolean") as name)) ->
        Some name
      | None -> None
      | _ -> invalid ())
    |> List.dedup_and_sort ~compare:String.compare
  in
  List.iter branches ~f:(fun b ->
    if
      List.exists
        [ "properties"
        ; "additionalProperties"
        ; "items"
        ; "oneOf"
        ; "allOf"
        ; "anyOf"
        ; "nullable"
        ; "patternProperties"
        ]
        ~f:(fun k -> Option.is_some (get b k))
    then
      invalid ());
  let enums =
    List.concat_map branches ~f:(fun b ->
      let enum =
        match get b "enum" with
        | None -> []
        | Some (`List xs) -> [ List.map xs ~f:(string (child p "enum")) ]
        | _ -> invalid ()
      in
      match get b "const" with
      | None -> enum
      | Some (`String value) -> [ value ] :: enum
      | _ -> invalid ())
  in
  match types, enums with
  | ([] | [ "string" ]), first :: rest ->
    let xs =
      List.filter first ~f:(fun x ->
        List.for_all rest ~f:(fun ys -> List.mem ys x ~equal:String.equal))
    in
    if List.is_empty xs || List.contains_dup xs ~compare:String.compare then
      invalid ();
    `Assoc
      [ "type", `String "string"; "enum", `List (List.map xs ~f:(fun x -> `String x)) ]
  | [ "integer"; "number" ], [] -> `Assoc [ "type", `String "integer" ]
  | [ name ], [] -> `Assoc [ "type", `String name ]
  | _ -> invalid ()
;;

let object_all_of p ~close branches =
  let props b = fields (Option.value (get b "properties") ~default:(`Assoc [])) in
  let merged = List.concat_map branches ~f:props in
  let names = List.dedup_and_sort (List.map merged ~f:fst) ~compare:String.compare in
  List.iter branches ~f:(fun b ->
    if
      (not (String.equal (str b "type" "object") "object"))
      || List.exists
           [ "allOf"
           ; "oneOf"
           ; "anyOf"
           ; "const"
           ; "enum"
           ; "items"
           ; "patternProperties"
           ; "unevaluatedProperties"
           ]
           ~f:(fun k -> Option.is_some (get b k))
    then
      fail p "allOf" "only flat object allOf is supported";
    if
      (not (boolean b "additionalProperties" true))
      && List.exists names ~f:(fun name ->
        not (List.Assoc.mem (props b) name ~equal:String.equal))
    then
      fail p "allOf" "closed branches forbid properties from other branches");
  let properties =
    List.map names ~f:(fun name ->
      let defs =
        List.filter_map merged ~f:(fun (k, v) ->
          if String.equal k name then
            Some v
          else
            None)
      in
      let first = List.hd_exn defs in
      if not (List.for_all defs ~f:(same first)) then
        fail p "allOf" ("incompatible property " ^ name);
      name, first)
  in
  let required =
    List.concat_map branches ~f:(fun b ->
      list (Option.value (get b "required") ~default:(`List [])))
    |> List.dedup_and_sort ~compare:Poly.compare
  in
  let evaluated =
    List.exists branches ~f:(fun b -> Option.is_some (get b "additionalProperties"))
  in
  let open_object =
    ((not close) || evaluated)
    && List.for_all branches ~f:(fun b -> boolean b "additionalProperties" true)
  in
  `Assoc
    [ "type", `String "object"
    ; "properties", `Assoc properties
    ; "required", `List required
    ; "additionalProperties", `Bool open_object
    ]
;;

let all_of p ~close ~warn schema branches =
  if List.is_empty branches then
    fail p "allOf" "expected non-empty branch array";
  let own =
    List.filter (fields schema) ~f:(fun (k, _) ->
      not (String.equal k "allOf" || String.equal k "unevaluatedProperties"))
  in
  let warn_bounds () =
    let check path fields =
      List.iter fields ~f:(fun (key, _) ->
        if
          List.mem
            [ "minimum"
            ; "maximum"
            ; "exclusiveMinimum"
            ; "exclusiveMaximum"
            ; "multipleOf"
            ; "minLength"
            ; "maxLength"
            ; "pattern"
            ]
            key
            ~equal:String.equal
        then
          warn
            (child path key)
            "constraint"
            (key ^ " is retained in OpenAPI but not enforced by the generated codec"))
    in
    check p own;
    List.iteri branches ~f:(fun i b ->
      check (child (child p "allOf") (Int.to_string i)) (fields b))
  in
  let branches =
    if List.is_empty own then
      branches
    else
      `Assoc own :: branches
  in
  let branches =
    List.map branches ~f:(function
      | `Assoc fs ->
        `Assoc
          (List.filter fs ~f:(fun (key, _) ->
             not (List.mem [ "if"; "then"; "else"; "not" ] key ~equal:String.equal)))
      | branch -> branch)
  in
  if
    List.exists branches ~f:(fun b ->
      String.equal (str b "type" "") "object" || Option.is_some (get b "properties"))
  then
    object_all_of p ~close branches
  else if close then
    fail p "allOf" "unevaluatedProperties requires object branches"
  else (
    let scalar = scalar_all_of p branches in
    warn_bounds ();
    scalar)
;;
