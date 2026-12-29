open! Base
open Model

(* Origins are kept outside the JSON so selectors and exported schemas never see
   a synthetic field. A pointer is scoped to the source by the generator. *)
type t =
  { root : Yojson.Safe.t
  ; config : Config.t
  ; modern : bool
  ; references : (string, string) Hashtbl.t
  ; originals : (string, Yojson.Safe.t) Hashtbl.t
  ; origins : (string, string) Hashtbl.t
  ; warn : string -> string -> string -> unit
  }

let create ~root ~config ~modern ~warn =
  { root
  ; config
  ; modern
  ; warn
  ; references = Hashtbl.create (module String)
  ; originals = Hashtbl.create (module String)
  ; origins = Hashtbl.create (module String)
  }
;;

let original t path = Hashtbl.find t.originals path
let origin t path = Hashtbl.find t.origins path

let pointer path ref_ =
  if not (String.is_prefix ref_ ~prefix:"#/") then
    fail path "reference" "expected a local JSON Pointer starting with #/";
  try
    let decoded = fragment path ref_ in
    ignore (parts path decoded : string list);
    decoded
  with
  | Invalid _ -> fail path "reference" "invalid local JSON Pointer"
;;

let lookup t path ref_ =
  let key = pointer path ref_ in
  match
    try select t.root key with
    | Invalid _ -> None
  with
  | Some value -> "#" ^ key, value
  | None -> fail path "reference" ("unresolved reference " ^ ref_)
;;

let rec follow t ~schema path seen value =
  match get value "$ref" with
  | None -> seen, value
  | Some raw ->
    let p = child path "$ref" in
    let target, next = lookup t p (string p raw) in
    if List.mem seen target ~equal:String.equal then
      fail p "reference" ("cyclic reference " ^ target);
    let siblings =
      List.filter (fields value) ~f:(fun (k, _) -> not (String.equal k "$ref"))
    in
    let seen, resolved = follow t ~schema path (target :: seen) next in
    if List.is_empty siblings then
      seen, resolved
    else (
      if not t.modern then
        fail p "reference" "reference siblings require OpenAPI 3.1 or later";
      List.iter siblings ~f:(fun (key, _) ->
        if
          not
            (List.mem [ "description"; "summary" ] key ~equal:String.equal
             || (schema
                 && (List.mem
                       [ "title"
                       ; "readOnly"
                       ; "writeOnly"
                       ; "deprecated"
                       ; "default"
                       ; "examples"
                       ]
                       key
                       ~equal:String.equal
                     || String.is_prefix key ~prefix:"x-")))
        then
          fail
            (child path key)
            "reference"
            "use allOf for constraints alongside a reference");
      match resolved with
      | `Assoc fs ->
        ( seen
        , `Assoc
            (siblings
             @ List.filter fs ~f:(fun (k, _) ->
               not (List.Assoc.mem siblings k ~equal:String.equal))) )
      | _ -> fail p "reference" "cannot apply annotations to a boolean schema")
;;

let remember t path seen = function
  | target :: _ as chain when List.length chain > List.length seen ->
    Hashtbl.set t.references ~key:path ~data:target
  | _ -> ()
;;

let locations t path =
  let rec base p suffix =
    match Hashtbl.find t.references p with
    | Some ref_ -> ref_ ^ suffix
    | None ->
      (match String.rsplit2 p ~on:'/' with
       | None -> path
       | Some (parent, key) -> base parent ("/" ^ key ^ suffix))
  in
  let refs =
    Hashtbl.to_alist t.references
    |> List.filter_map ~f:(fun (k, v) ->
      if String.is_prefix k ~prefix:(path ^ "/") then
        Some (String.drop_prefix k (String.length path), v)
      else
        None)
    |> List.sort ~compare:(fun (a, _) (b, _) -> String.compare b a)
  in
  base path "", refs
;;

let object_ t path value =
  match follow t ~schema:false path [] value with
  | chain, (`Assoc _ as resolved) ->
    remember t path [] chain;
    resolved
  | _ -> fail path "type" "expected an OpenAPI object"
;;

let schema_map json ~f =
  match json with
  | `Assoc entries ->
    `Assoc
      (List.map entries ~f:(fun (k, v) ->
         let value =
           match k, v with
           | ("properties" | "patternProperties"), `Assoc props ->
             `Assoc
               (List.map props ~f:(fun (name, value) -> name, f (child k name) value))
           | ("oneOf" | "allOf" | "anyOf"), `List branches ->
             `List (List.mapi branches ~f:(fun i -> f (child k (Int.to_string i))))
           | ( ( "items"
               | "additionalProperties"
               | "propertyNames"
               | "if"
               | "then"
               | "else"
               | "not" )
             , _ ) -> f k v
           | _ -> v
         in
         k, value))
  | _ -> json
;;

(* Map discriminator targets to the branch actually present in this schema.
   A generated branch may have no standalone OpenAPI component. *)
let discriminator t path value =
  match get value "discriminator", get value "oneOf" with
  | Some (`Assoc disc), Some (`List branches) ->
    let mp = child (child path "discriminator") "mapping" in
    let resolve tag raw =
      let p = child mp tag in
      let target = string p raw in
      let matches =
        List.filter_mapi branches ~f:(fun i branch ->
          let bp = child (child path "oneOf") (Int.to_string i) in
          let _, resolved = follow t ~schema:true bp [] branch in
          let explicit = extract t.config.schema_identity bp resolved in
          let matches =
            Option.exists explicit ~f:(String.equal target)
            || (match get branch "$ref" with
                | Some (`String ref_) -> String.equal ref_ target
                | _ -> false)
            ||
            let ref_ =
              if String.is_prefix target ~prefix:"#/" then
                target
              else
                child "#/components/schemas" target
            in
            match
              try Some (lookup t p ref_) with
              | Invalid _ -> None
            with
            | None -> false
            | Some (_, mapped) -> same resolved (snd (follow t ~schema:true p [] mapped))
          in
          if matches then
            Some i
          else
            None)
      in
      match matches with
      | [ i ] -> `Int i
      | [] -> fail p "mapping" ("unknown discriminator target " ^ target)
      | _ -> fail p "mapping" ("ambiguous discriminator target " ^ target)
    in
    let disc =
      List.map disc ~f:(function
        | "mapping", `Assoc entries ->
          "mapping", `Assoc (List.map entries ~f:(fun (tag, raw) -> tag, resolve tag raw))
        | "mapping", _ -> fail mp "mapping" "expected a mapping object"
        | field -> field)
    in
    `Assoc
      (List.map (fields value) ~f:(function
         | "discriminator", _ -> "discriminator", `Assoc disc
         | entry -> entry))
  | _ -> value
;;

(* Some producers close one branch of an inheritance hierarchy instead of
   closing the combined object. In compatibility mode the *exported* schema
   must accept exactly the same additional names as the generated codec. *)
let expand_closed_branches t path schema =
  match t.config.closed_all_of, get schema "allOf" with
  | `Merge, Some (`List branches) ->
    let properties branch =
      fields (Option.value (get branch "properties") ~default:(`Assoc []))
    in
    let props =
      List.concat_map (schema :: branches) ~f:properties
      |> List.stable_dedup ~compare:(fun (a, _) (b, _) -> String.compare a b)
    in
    let expand path branch =
      match get branch "additionalProperties" with
      | Some (`Bool false) when List.length (properties branch) < List.length props ->
        t.warn
          (child path "additionalProperties")
          "allOf"
          "closed_all_of=merge permits sibling properties in this closed branch";
        let existing = properties branch in
        let missing =
          List.filter props ~f:(fun (name, _) ->
            not (List.Assoc.mem existing name ~equal:String.equal))
        in
        `Assoc
          (("properties", `Assoc (existing @ missing))
           :: List.filter (fields branch) ~f:(fun (key, _) ->
             not (String.equal key "properties")))
      | _ -> branch
    in
    let branches =
      List.mapi branches ~f:(fun i ->
        expand (child (child path "allOf") (Int.to_string i)))
    in
    `Assoc
      (List.map
         (fields (expand path schema))
         ~f:(function
           | "allOf", _ -> "allOf", `List branches
           | field -> field))
  | _ -> schema
;;

let schema t ~report path value =
  let rec visit seen path value =
    Hashtbl.set t.originals ~key:path ~data:value;
    let chain, resolved = follow t ~schema:true path seen value in
    remember t path seen chain;
    (match fields value, chain with
     | [ ("$ref", _) ], target :: _ -> Hashtbl.set t.origins ~key:path ~data:target
     | _ -> ());
    let resolved = discriminator t path resolved in
    let invalid = ref false in
    let result =
      schema_map resolved ~f:(fun suffix json ->
        try visit chain (path ^ "/" ^ suffix) json with
        | Invalid e ->
          report e.path e.code e.message;
          invalid := true;
          json
        | Invalid_children ->
          invalid := true;
          json)
    in
    if !invalid then
      raise Invalid_children;
    expand_closed_branches t path result
  in
  visit [] path value
;;

(* PPX-derived records inline the schemas of their fields. A discriminator
   mapping in a child needs a pointer relative to the enclosing component. *)
let rec has_mapping schema =
  match schema with
  | `Assoc fields ->
    List.exists fields ~f:(fun (key, value) ->
      (String.equal key "discriminator" && Option.is_some (get value "mapping"))
      || has_mapping value)
  | `List values -> List.exists values ~f:has_mapping
  | _ -> false
;;

let uri_path path =
  let encoded = Buffer.create (String.length path) in
  String.iter path ~f:(function
    | ('a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.' | '~' | '/') as c ->
      Buffer.add_char encoded c
    | c -> Buffer.add_string encoded (Stdlib.Printf.sprintf "%%%02X" (Char.to_int c)));
  Buffer.contents encoded
;;

let exported_schema ~name value =
  let rec visit path schema =
    let schema =
      schema_map schema ~f:(fun suffix -> visit (path ^ "/" ^ uri_path suffix))
    in
    match schema with
    | `Assoc fs ->
      `Assoc
        (List.map fs ~f:(function
           | "discriminator", `Assoc disc ->
             ( "discriminator"
             , `Assoc
                 (List.map disc ~f:(function
                    | "mapping", `Assoc entries ->
                      ( "mapping"
                      , `Assoc
                          (List.map entries ~f:(function
                             | tag, `Int index ->
                               ( tag
                               , `String
                                   (child (child path "oneOf") (Int.to_string index)) )
                             | tag, _ ->
                               fail path "mapping" ("invalid discriminator mapping " ^ tag)))
                      )
                    | entry -> entry)) )
           | entry -> entry))
    | _ -> schema
  in
  visit (child "#/components/schemas" name) value
;;
