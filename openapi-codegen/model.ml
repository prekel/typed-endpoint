open! Base

module Diagnostic = struct
  type t =
    { path : string
    ; code : string
    ; message : string
    }

  let to_string t = Stdlib.Printf.sprintf "%s [%s]: %s" t.path t.code t.message
end

exception Invalid of Diagnostic.t

let fail path code message = raise (Invalid { path; code; message })

let escape x =
  x
  |> String.substr_replace_all ~pattern:"~" ~with_:"~0"
  |> String.substr_replace_all ~pattern:"/" ~with_:"~1"
;;

let child p x = Stdlib.Printf.sprintf "%s/%s" p (escape x)

let fields = function
  | `Assoc f -> f
  | _ -> []
;;

let get x k = List.Assoc.find (fields x) k ~equal:String.equal

let string p = function
  | `String s -> s
  | _ -> fail p "type" "expected string"
;;

let str x k default =
  match get x k with
  | None -> default
  | Some v -> string (child "#" k) v
;;

let boolean x k default =
  match get x k with
  | None -> default
  | Some (`Bool b) -> b
  | Some _ -> fail (child "#" k) "type" "expected boolean"
;;

let list = function
  | `List xs -> xs
  | _ -> []
;;

let sorted f = List.sort f ~compare:(fun (a, _) (b, _) -> String.compare a b)

let rec canonical = function
  | `Assoc f -> `Assoc (List.map (sorted f) ~f:(fun (k, v) -> k, canonical v))
  | `List xs -> `List (List.map xs ~f:canonical)
  | x -> x
;;

let same a b = Yojson.Safe.equal (canonical a) (canonical b)
let digest x = Stdlib.Digest.to_hex (Stdlib.Digest.string x)

let decode_token p s =
  let b = Buffer.create (String.length s) in
  let rec loop i =
    if i < String.length s then
      if Char.equal s.[i] '~' then (
        if i + 1 >= String.length s then
          fail p "selector" "invalid JSON Pointer escape";
        let c =
          match s.[i + 1] with
          | '0' -> '~'
          | '1' -> '/'
          | _ -> fail p "selector" "invalid JSON Pointer escape"
        in
        Buffer.add_char b c;
        loop (i + 2))
      else (
        Buffer.add_char b s.[i];
        loop (i + 1))
  in
  loop 0;
  Buffer.contents b
;;

let parts p value =
  if String.is_empty value then
    []
  else if String.is_prefix value ~prefix:"/" then
    List.map (String.split (String.drop_prefix value 1) ~on:'/') ~f:(decode_token p)
  else
    fail p "selector" "expected JSON Pointer"
;;

let select json path =
  List.fold (parts "#/config" path) ~init:(Some json) ~f:(fun value key ->
    Option.bind value ~f:(function
      | `Assoc f -> List.Assoc.find f key ~equal:String.equal
      | `List xs ->
        if
          not
            (String.equal key "0"
             || ((not (String.is_empty key))
                 && Char.is_digit key.[0]
                 && (not (Char.equal key.[0] '0'))
                 && String.for_all key ~f:Char.is_digit))
        then
          fail "#/config" "selector" "invalid array index";
        (match Int.of_string_opt key with
         | Some n when n >= 0 -> List.nth xs n
         | _ -> None)
      | _ -> None))
;;

let fragment p text =
  let text =
    if String.is_prefix text ~prefix:"#" then
      String.drop_prefix text 1
    else
      text
  in
  (* URI fragment percent escapes are decoded before JSON Pointer tokens. *)
  let b = Buffer.create (String.length text) in
  let rec loop i =
    if i < String.length text then
      if Char.equal text.[i] '%' then (
        if i + 2 >= String.length text then
          fail p "transform" "invalid percent escape";
        let hex = String.sub text ~pos:(i + 1) ~len:2 in
        if not (String.for_all hex ~f:Char.is_hex_digit) then
          fail p "transform" "invalid percent escape";
        let n = Int.of_string ("0x" ^ hex) in
        Buffer.add_char b (Char.of_int_exn n);
        loop (i + 3))
      else (
        Buffer.add_char b text.[i];
        loop (i + 1))
  in
  loop 0;
  Buffer.contents b
;;

let last_segment p text =
  match List.last (parts p (fragment p text)) with
  | Some x when not (String.is_empty x) -> x
  | _ -> fail p "transform" "expected non-empty final segment"
;;

let words text =
  let b = Buffer.create (String.length text * 2) in
  String.iteri text ~f:(fun i c ->
    if Char.is_alphanum c then (
      if Char.is_uppercase c && i > 0 && Char.is_lowercase text.[i - 1] then
        Buffer.add_char b '_';
      Buffer.add_char b (Char.lowercase c))
    else
      Buffer.add_char b '_');
  String.split (Buffer.contents b) ~on:'_' |> List.filter ~f:(Fn.non String.is_empty)
;;

let ident text =
  let name = String.concat ~sep:"_" (words text) in
  let name =
    if String.is_empty name then
      "value"
    else
      name
  in
  let name =
    if Char.is_digit name.[0] then
      "value_" ^ name
    else
      name
  in
  if
    List.mem
      [ "type"
      ; "module"
      ; "open"
      ; "let"
      ; "in"
      ; "match"
      ; "with"
      ; "and"
      ; "rec"
      ; "object"
      ; "method"
      ; "class"
      ; "val"
      ; "external"
      ; "include"
      ; "end"
      ; "begin"
      ; "fun"
      ; "function"
      ; "functor"
      ; "try"
      ; "exception"
      ; "if"
      ; "then"
      ; "else"
      ; "true"
      ; "false"
      ; "mutable"
      ; "private"
      ; "virtual"
      ; "inherit"
      ; "initializer"
      ; "constraint"
      ; "new"
      ; "as"
      ; "assert"
      ; "lazy"
      ; "of"
      ; "or"
      ; "to"
      ; "downto"
      ; "for"
      ; "while"
      ; "do"
      ; "done"
      ; "sig"
      ; "struct"
      ; "when"
      ; "nonrec"
      ; "asr"
      ; "land"
      ; "lor"
      ; "lsl"
      ; "lsr"
      ; "lxor"
      ; "mod"
      ]
      name
      ~equal:String.equal
  then
    name ^ "_"
  else
    name
;;

let module_name x = String.capitalize (ident x)

module Selection = struct
  type t =
    { include_tags : string list
    ; exclude_tags : string list
    ; include_operations : string list
    ; exclude_operations : string list
    ; group_by : [ `Path | `Tag ]
    ; emit : [ `Dto | `Operations | `Server ] list
    }

  let default =
    { include_tags = []
    ; exclude_tags = []
    ; include_operations = []
    ; exclude_operations = []
    ; group_by = `Path
    ; emit = [ `Server ]
    }
  ;;

  let server t = List.mem t.emit `Server ~equal:Poly.equal
  let operations t = server t || List.mem t.emit `Operations ~equal:Poly.equal

  let matches t id tags =
    let has_tag xs = List.exists xs ~f:(List.mem tags ~equal:String.equal) in
    let has_id xs = List.mem xs id ~equal:String.equal in
    (List.is_empty t.include_tags || has_tag t.include_tags)
    && (List.is_empty t.include_operations || has_id t.include_operations)
    && not (has_tag t.exclude_tags || has_id t.exclude_operations)
  ;;
end

module Config = struct
  type external_type =
    { path : string
    ; target : string
    ; matcher : [ `Format of string * string | `Select of string * string ]
    }

  type extension =
    { key : string
    ; label : string
    ; typ : [ `String | `Boolean | `Integer ]
    ; required : bool
    }

  type selector =
    { select : string
    ; transform : string option
    }

  type t =
    { type_name : selector option
    ; schema_identity : selector option
    ; decode_errors : [ `Strict | `Auto ]
    ; nullable_query : [ `Reject | `Literal_null ]
    ; object_query : [ `Schema | `Json ]
    ; schema_constraints : [ `Strict | `Warn ]
    ; closed_all_of : [ `Strict | `Merge ]
    ; unions : [ `Strict | `Variants ]
    ; invalid_name : [ `Strict | `Fallback ]
    ; fallback : [ `Path | `Operation_id | `Tag ]
    ; external_types : external_type list
    ; operation_extensions : extension list
    ; requests : bool
    ; responses : bool
    ; renames : (string * string) list
    }

  let default =
    { type_name = None
    ; schema_identity = None
    ; decode_errors = `Strict
    ; nullable_query = `Reject
    ; object_query = `Schema
    ; schema_constraints = `Strict
    ; closed_all_of = `Strict
    ; unions = `Strict
    ; invalid_name = `Fallback
    ; fallback = `Path
    ; external_types = []
    ; operation_extensions = []
    ; requests = true
    ; responses = false
    ; renames = []
    }
  ;;

  let of_yojson json =
    try
      (match json with
       | `Assoc _ -> ()
       | _ -> fail "#/config" "config" "expected configuration object");
      List.iter (fields json) ~f:(fun (k, _) ->
        if
          not
            (List.mem
               [ "naming"
               ; "external_types"
               ; "operation_extensions"
               ; "runtime_validation"
               ; "decode_errors"
               ; "nullable_query"
               ; "object_query"
               ; "schema_constraints"
               ; "closed_all_of"
               ; "unions"
               ]
               k
               ~equal:String.equal)
        then
          fail (child "#/config" k) "config" "unknown configuration field");
      let naming = Option.value (get json "naming") ~default:(`Assoc []) in
      (match naming with
       | `Assoc _ -> ()
       | _ -> fail "#/config/naming" "config" "expected naming object");
      List.iter (fields naming) ~f:(fun (k, _) ->
        if
          not
            (List.mem
               [ "type_name"; "schema_identity"; "invalid_name"; "fallback"; "renames" ]
               k
               ~equal:String.equal)
        then
          fail (child "#/config/naming" k) "config" "unknown naming field");
      let parse name =
        Option.map (get naming name) ~f:(fun x ->
          List.iter (fields x) ~f:(fun (k, _) ->
            if not (List.mem [ "select"; "transform" ] k ~equal:String.equal) then
              fail "#/config/naming" "config" "unknown selector field");
          let pointer =
            match get x "select" with
            | Some x -> string "#/config/naming" x
            | None -> fail "#/config/naming" "config" "missing select"
          in
          ignore (parts "#/config/naming" pointer : string list);
          let transform = Option.map (get x "transform") ~f:(string "#/config/naming") in
          Option.iter transform ~f:(fun x ->
            if not (String.equal x "json_pointer_last_segment") then
              fail "#/config/naming" "transform" "unknown transform");
          { select = pointer; transform })
      in
      let choice parent p key default choices =
        match get parent key with
        | None -> default
        | value ->
          (match
             Option.bind value ~f:(function
               | `String name -> List.Assoc.find choices name ~equal:String.equal
               | _ -> None)
           with
           | Some result -> result
           | None ->
             fail
               (child p key)
               "config"
               ("expected " ^ String.concat ~sep:" or " (List.map choices ~f:fst)))
      in
      let option key = choice json "#/config" key in
      let name_option key = choice naming "#/config/naming" key in
      let renames =
        let p = "#/config/naming/renames" in
        match get naming "renames" with
        | None -> []
        | Some (`Assoc entries) ->
          List.map entries ~f:(fun (key, value) ->
            let name = string (child p key) value in
            if String.is_empty name then
              fail (child p key) "config" "empty replacement name";
            key, name)
        | _ -> fail p "config" "expected an object of replacement names"
      in
      let check p keys value =
        (match value with
         | `Assoc _ -> ()
         | _ -> fail p "config" "expected an object");
        List.iter (fields value) ~f:(fun (k, _) ->
          if not (List.mem keys k ~equal:String.equal) then
            fail (child p k) "config" "unknown field")
      in
      let required p obj k =
        match get obj k with
        | None -> fail (child p k) "config" "missing field"
        | Some v -> v
      in
      let text p obj k = string (child p k) (required p obj k) in
      let rules name f =
        let p = child "#/config" name in
        match get json name with
        | None -> []
        | Some (`List xs) -> List.mapi xs ~f:(fun i -> f (child p (Int.to_string i)))
        | _ -> fail p "config" "expected an array"
      in
      let external_types =
        rules "external_types" (fun path obj ->
          check path [ "match"; "module" ] obj;
          let target = text path obj "module" in
          if
            not
              (List.for_all (String.split target ~on:'.') ~f:(fun part ->
                 (not (String.is_empty part))
                 && Char.is_uppercase part.[0]
                 && String.for_all part ~f:(fun c ->
                   Char.is_alphanum c || Char.equal c '_')))
          then
            fail (child path "module") "external_type" "expected an OCaml module path";
          let m = required path obj "match"
          and mp = child path "match" in
          let matcher =
            if Option.is_some (get m "select") then (
              check mp [ "select"; "equals" ] m;
              let pointer = text mp m "select" in
              ignore (parts mp pointer : string list);
              `Select (pointer, text mp m "equals"))
            else (
              check mp [ "type"; "format" ] m;
              `Format (text mp m "type", text mp m "format"))
          in
          { path; target; matcher })
      in
      let operation_extensions =
        rules "operation_extensions" (fun p obj ->
          check p [ "key"; "name"; "type"; "required" ] obj;
          let key = text p obj "key"
          and label = text p obj "name" in
          if not (String.is_prefix key ~prefix:"x-" && String.length key > 2) then
            fail (child p "key") "extension" "expected an x- key";
          if not (String.equal (ident label) label) then
            fail (child p "name") "extension" "expected a snake_case OCaml field";
          let typ =
            match text p obj "type" with
            | "string" -> `String
            | "boolean" -> `Boolean
            | "integer" -> `Integer
            | _ -> fail (child p "type") "extension" "expected string, boolean or integer"
          in
          let required =
            match get obj "required" with
            | None -> false
            | Some (`Bool b) -> b
            | _ -> fail (child p "required") "extension" "expected boolean"
          in
          { key; label; typ; required })
      in
      List.iter
        [ (fun e -> e.key); (fun e -> e.label) ]
        ~f:(fun f ->
          if List.contains_dup (List.map operation_extensions ~f) ~compare:String.compare
          then
            fail "#/config/operation_extensions" "extension" "duplicate key or field name");
      let p = "#/config/runtime_validation" in
      let runtime = Option.value (get json "runtime_validation") ~default:(`Assoc []) in
      check p [ "requests"; "responses" ] runtime;
      let enforce k default =
        choice runtime p k default [ "manual", false; "enforce", true ]
      in
      Ok
        { external_types
        ; operation_extensions
        ; requests = enforce "requests" default.requests
        ; responses = enforce "responses" default.responses
        ; type_name = parse "type_name"
        ; schema_identity = parse "schema_identity"
        ; decode_errors =
            option
              "decode_errors"
              default.decode_errors
              [ "strict", `Strict; "auto", `Auto ]
        ; nullable_query =
            option
              "nullable_query"
              default.nullable_query
              [ "reject", `Reject; "literal_null", `Literal_null ]
        ; object_query =
            option
              "object_query"
              default.object_query
              [ "schema", `Schema; "json", `Json ]
        ; schema_constraints =
            option
              "schema_constraints"
              default.schema_constraints
              [ "strict", `Strict; "warn", `Warn ]
        ; closed_all_of =
            option
              "closed_all_of"
              default.closed_all_of
              [ "strict", `Strict; "merge", `Merge ]
        ; unions =
            option "unions" default.unions [ "strict", `Strict; "variants", `Variants ]
        ; invalid_name =
            name_option
              "invalid_name"
              default.invalid_name
              [ "strict", `Strict; "fallback", `Fallback ]
        ; fallback =
            name_option
              "fallback"
              default.fallback
              [ "path", `Path; "operation_id", `Operation_id; "tag", `Tag ]
        ; renames
        }
    with
    | Invalid e -> Error [ e ]
  ;;
end

module Source = struct
  type t =
    { name : string
    ; group : string option
    ; document : Yojson.Safe.t
    }
end

module Generated_file = struct
  type t =
    { path : string
    ; contents : string
    }
end

let extract selector p schema =
  Option.bind selector ~f:(fun (s : Config.selector) ->
    Option.map (select schema s.select) ~f:(fun value ->
      let value = string p value in
      if String.is_empty value then
        fail p "naming" "empty selected value";
      match s.transform with
      | None -> value
      | Some _ -> last_segment p value))
;;

type node =
  { id : string
  ; base : string
  ; mutable name : string
  ; schema : Yojson.Safe.t
  ; external_type : Config.external_type option
  ; pointer : string
  ; source : string
  ; references : (string * string) list
  ; validation : Yojson.Safe.t
  ; source_schema : Yojson.Safe.t
  ; response : bool
  ; kind : kind
  }

and kind =
  | String
  | Integer
  | Number
  | Bool
  | Any
  | Null
  | Enum of string list
  | Array of node
  | Nullable of node
  | Object of property list * node option
  | One_of of string * (string * node) list
  | Union of node list

and property =
  { wire : string
  ; field : string
  ; node : node
  ; required : bool
  }

type parameter =
  { wire : string
  ; location : string
  ; field : string
  ; node : node
  ; required : bool
  ; encoding :
      [ `Scalar
      | `Array of bool
      | `Json
      | `Form
      | `Exploded of string list
      | `Deep_object of string list
      ]
  ; description : string option
  }

type response =
  { status : int
  ; node : node option
  ; headers : parameter list
  ; description : string
  }

type operation =
  { path : string
  ; meth : string
  ; id : string
  ; mutable name : string
  ; group : string
  ; metadata : Yojson.Safe.t
  ; operation_id : string
  ; source : string
  ; pointer : string
  ; extensions : (string * string) list
  ; source_document : Yojson.Safe.t
  ; params : parameter list
  ; body : node option
  ; responses : response list
  ; errors : int list
  }

let route_parts o =
  let path_parts =
    String.split o.path ~on:'/' |> List.filter ~f:(Fn.non String.is_empty)
  in
  let path_params =
    List.filter_map path_parts ~f:(fun segment ->
      if String.is_prefix segment ~prefix:"{" && String.is_suffix segment ~suffix:"}" then (
        let wire = String.sub segment ~pos:1 ~len:(String.length segment - 2) in
        match
          List.find o.params ~f:(fun p ->
            String.equal p.location "path" && String.equal p.wire wire)
        with
        | Some p -> Some p
        | None -> fail o.id "path" (Stdlib.Printf.sprintf "missing parameter %s" wire))
      else
        None)
  in
  if
    List.length path_params
    <> List.count o.params ~f:(fun p -> String.equal p.location "path")
  then
    fail o.id "path" "path parameters do not match template";
  let query = List.filter o.params ~f:(fun p -> String.equal p.location "query")
  and headers = List.filter o.params ~f:(fun p -> String.equal p.location "header") in
  path_parts, path_params, query, headers
;;

type schema_use =
  { dto : node
  ; source_name : string
  ; at : string
  ; origin : string option
  ; json : Yojson.Safe.t
  ; resolved : Yojson.Safe.t
  }

type contract =
  { config : Config.t
  ; selection : Selection.t
  ; root : Yojson.Safe.t
  ; ordered : node list
  ; operations : operation list
  ; schemas : schema_use list
  }

let schema_fields =
  [ "type"
  ; "format"
  ; "title"
  ; "description"
  ; "default"
  ; "example"
  ; "deprecated"
  ; "readOnly"
  ; "writeOnly"
  ; "nullable"
  ; "enum"
  ; "required"
  ; "properties"
  ; "items"
  ; "additionalProperties"
  ; "allOf"
  ; "oneOf"
  ; "anyOf"
  ; "not"
  ; "minimum"
  ; "maximum"
  ; "exclusiveMinimum"
  ; "exclusiveMaximum"
  ; "multipleOf"
  ; "minLength"
  ; "maxLength"
  ; "pattern"
  ; "minItems"
  ; "maxItems"
  ; "uniqueItems"
  ; "minProperties"
  ; "maxProperties"
  ; "discriminator"
  ; "xml"
  ; "externalDocs"
  ]
;;

let metadata_keys config =
  List.filter_map [ config.Config.type_name; config.schema_identity ] ~f:(fun selector ->
    Option.bind selector ~f:(fun x -> List.hd (parts "#/config" x.select)))
;;

module Version = struct
  type t =
    | V3_0
    | V3_1
    | V3_2

  let of_string value =
    let numeric s =
      (not (String.is_empty s))
      && (String.length s = 1 || not (Char.equal s.[0] '0'))
      && String.for_all s ~f:Char.is_digit
    in
    match String.split value ~on:'.' with
    | [ "3"; minor; patch ] when numeric minor && numeric patch ->
      (match minor with
       | "0" -> V3_0
       | "1" -> V3_1
       | _ -> V3_2)
    | _ -> fail "#/openapi" "version" "expected OpenAPI 3.<minor>.<patch>"
  ;;

  let baseline = function
    | V3_0 -> "3.0.3"
    | V3_1 -> "3.1.2"
    | V3_2 -> "3.2.1"
  ;;

  let modern = function
    | V3_0 -> false
    | V3_1 | V3_2 -> true
  ;;

  let dialect version p value =
    match version, value with
    | V3_0, _ -> fail p "dialect" "requires OpenAPI 3.1 or later"
    | V3_1, `String "https://spec.openapis.org/oas/3.1/dialect/base"
    | V3_1, `String "https://spec.openapis.org/oas/3.1/dialect/2024-10-25"
    | V3_1, `String "https://spec.openapis.org/oas/3.1/dialect/2024-11-10"
    | V3_2, `String "https://spec.openapis.org/oas/3.2/dialect/2025-09-17"
    | V3_2, `String "https://spec.openapis.org/oas/3.2/dialect/2026-02-26"
    | _, `String "https://json-schema.org/draft/2020-12/schema" -> ()
    | _ -> fail p "dialect" "unsupported JSON Schema dialect"
  ;;
end

let is_schema_field ~modern k =
  List.mem schema_fields k ~equal:String.equal
  || (modern
      && List.mem
           [ "const"
           ; "examples"
           ; "$schema"
           ; "$id"
           ; "$comment"
           ; "propertyNames"
           ; "dependentRequired"
           ; "if"
           ; "then"
           ; "else"
           ; "patternProperties"
           ; "unevaluatedProperties"
           ]
           k
           ~equal:String.equal)
;;

let schema_key ~response id =
  (if response then
     "response:"
   else
     "request:")
  ^ id
;;

let hidden_properties ~response schema =
  let key =
    if response then
      "writeOnly"
    else
      "readOnly"
  in
  let branches = list (Option.value (get schema "allOf") ~default:(`List [])) in
  List.concat_map (schema :: branches) ~f:(fun branch ->
    fields (Option.value (get branch "properties") ~default:(`Assoc []))
    |> List.filter_map ~f:(fun (name, value) ->
      if boolean value key false then
        Some name
      else
        None))
;;

(* Project the entire imported schema, including nested schemas that are emitted
   inline. An open object must not accept an excluded field through its extras. *)
let project ~response json =
  let directional = ref false in
  let rec visit ?(excluded = []) schema =
    let excluded = hidden_properties ~response schema @ excluded in
    match schema with
    | `Assoc fs ->
      `Assoc
        (List.map fs ~f:(function
           | "properties", `Assoc props ->
             let closed =
               Yojson.Safe.equal
                 (Option.value (get schema "additionalProperties") ~default:`Null)
                 (`Bool false)
             in
             let props =
               List.filter_map props ~f:(fun (name, value) ->
                 if boolean value "readOnly" false || boolean value "writeOnly" false then
                   directional := true;
                 if List.mem excluded name ~equal:String.equal then
                   if closed then
                     None
                   else
                     Some (name, `Bool false)
                 else
                   Some (name, visit value))
             in
             "properties", `Assoc props
           | "patternProperties", `Assoc patterns ->
             ( "patternProperties"
             , `Assoc
                 (List.map patterns ~f:(fun (pattern, value) -> pattern, visit value)) )
           | "dependentRequired", `Assoc entries ->
             ( "dependentRequired"
             , `Assoc
                 (List.filter_map entries ~f:(fun (key, values) ->
                    let keep name = not (List.mem excluded name ~equal:String.equal) in
                    if keep key then
                      Some
                        ( key
                        , match values with
                          | `List xs ->
                            `List
                              (List.filter xs ~f:(function
                                 | `String v -> keep v
                                 | _ -> true))
                          | _ -> values )
                    else
                      None)) )
           | "required", `List names ->
             ( "required"
             , `List
                 (List.filter names ~f:(function
                    | `String name -> not (List.mem excluded name ~equal:String.equal)
                    | _ -> true)) )
           | "allOf", `List branches ->
             "allOf", `List (List.map branches ~f:(visit ~excluded))
           | (("anyOf" | "oneOf") as key), `List branches ->
             key, `List (List.map branches ~f:(fun value -> visit value))
           | ( (("items" | "additionalProperties" | "if" | "then" | "else" | "not") as key)
             , value ) -> key, visit value
           | field -> field))
    | value -> value
  in
  let schema = visit json in
  schema, !directional
;;

let property_names schema =
  let intersect left right =
    match left, right with
    | Some a, Some b -> Some (List.filter a ~f:(List.mem b ~equal:String.equal))
    | None, v | v, None -> v
  in
  let names schema =
    match get schema "propertyNames" with
    | Some (`Bool false) -> Some []
    | Some value ->
      let enum =
        Option.map (get value "enum") ~f:(fun values ->
          List.map (list values) ~f:(string "#/propertyNames/enum"))
      in
      let const =
        Option.map (get value "const") ~f:(fun v -> [ string "#/propertyNames/const" v ])
      in
      intersect enum const
    | None -> None
  in
  let branches = list (Option.value (get schema "allOf") ~default:(`List [])) in
  List.fold branches ~init:(names schema) ~f:(fun acc b -> intersect acc (names b))
;;

(* Closed, homogeneous dictionaries can enforce literal key patterns without
   requiring an additional regular expression engine in generated servers. *)
let literal_pattern pattern =
  let start = String.is_prefix pattern ~prefix:"^" in
  let value =
    if start then
      String.drop_prefix pattern 1
    else
      pattern
  in
  let stop = String.is_suffix value ~suffix:"$" in
  let value =
    if stop then
      String.drop_suffix value 1
    else
      value
  in
  if String.equal pattern ".*" then
    Some (`Prefix, "")
  else if String.exists value ~f:(String.mem {p|.^$*+?()[]{}|\|p}) then
    None
  else
    Some
      ( (match start, stop with
         | true, true -> `Equal
         | true, false -> `Prefix
         | false, true -> `Suffix
         | false, false -> `Contains)
      , value )
;;

let dictionary_patterns schema =
  match
    ( get schema "patternProperties"
    , get schema "additionalProperties"
    , get schema "properties" )
  with
  | ( Some (`Assoc ((_, first) :: _ as entries))
    , Some (`Bool false)
    , (None | Some (`Assoc [])) )
    when List.for_all entries ~f:(fun (_, value) -> same first value) ->
    Option.map
      (Option.all (List.map entries ~f:(fun (key, _) -> literal_pattern key)))
      ~f:(fun patterns -> first, patterns)
  | _ -> None
;;

let check_property_names p = function
  | `Bool _ -> ()
  | `Assoc _ as value ->
    (match get value "type" with
     | None | Some (`String "string") -> ()
     | _ -> fail (child p "type") "propertyNames" "expected string keys");
    Option.iter (get value "enum") ~f:(fun v ->
      let values = List.map (list v) ~f:(string (child p "enum")) in
      if List.is_empty values || List.contains_dup values ~compare:String.compare then
        fail (child p "enum") "propertyNames" "expected distinct nonempty key enum");
    Option.iter (get value "const") ~f:(fun v ->
      ignore (string (child p "const") v : string));
    List.iter [ "oneOf"; "anyOf"; "allOf"; "not" ] ~f:(fun key ->
      if Option.is_some (get value key) then
        fail (child p key) "propertyNames" "unsupported key composition")
  | _ -> fail p "propertyNames" "expected key schema"
;;

(* Only a two-branch union with an explicit null branch has a unique option
   representation. Do not lose sibling constraints when unwrapping it. *)
let nullable_any_of p ~source_schema schema =
  let annotation = function
    | "title"
    | "description"
    | "default"
    | "example"
    | "examples"
    | "deprecated"
    | "readOnly"
    | "writeOnly"
    | "$id"
    | "$schema"
    | "$comment" -> true
    | key -> String.is_prefix key ~prefix:"x-"
  in
  let null_branch branch =
    match List.filter (fields branch) ~f:(fun (key, _) -> not (annotation key)) with
    | [ ("type", `String "null") ] | [ ("const", `Null) ] | [ ("enum", `List [ `Null ]) ]
      -> true
    | _ -> false
  in
  let unsupported () = fail p "composition" "unsupported composition" in
  if
    List.exists (fields source_schema) ~f:(fun (key, _) ->
      not (String.equal key "anyOf" || annotation key))
  then
    unsupported ();
  (* Preserve naming metadata from the original non-null branch. *)
  match get source_schema "anyOf", get schema "anyOf" with
  | Some (`List [ a; b ]), Some (`List [ first; second ]) ->
    (match null_branch a, null_branch b with
     | true, false -> "1", second
     | false, true -> "0", first
     | _ -> unsupported ())
  | _ -> unsupported ()
;;

(* Validation can inspect sibling properties independently, but must never
   register a partial object under a shared schema identity. *)
exception Invalid_children

let map_children ~report xs ~f =
  let results =
    List.map xs ~f:(fun x ->
      try Some (f x) with
      | Invalid e ->
        report e.path e.code e.message;
        None
      | Invalid_children -> None)
  in
  match Option.all results with
  | Some values -> values
  | None -> raise Invalid_children
;;

let rec clean ~version ~report config p json =
  let modern = Version.modern version in
  match json with
  | `Assoc f ->
    let access key =
      match get json key with
      | None -> false
      | Some (`Bool b) -> b
      | Some _ -> fail (child p key) "type" "expected boolean"
    in
    let read_only = access "readOnly" in
    let write_only = access "writeOnly" in
    if read_only && write_only then
      fail p "projection" "a property cannot be both readOnly and writeOnly";
    if modern then (
      Option.iter (get json "$schema") ~f:(Version.dialect version (child p "$schema"));
      if Option.is_some (get json "nullable") then
        fail
          (child p "nullable")
          "schema"
          (Stdlib.Printf.sprintf
             "use a null type union in OpenAPI %s"
             (Version.baseline version));
      List.iter [ "exclusiveMinimum"; "exclusiveMaximum" ] ~f:(fun key ->
        match get json key with
        | None | Some (`Int _ | `Intlit _ | `Float _) -> ()
        | Some _ -> fail (child p key) "schema" "expected numeric exclusive bound"));
    `Assoc
      (List.filter_map f ~f:(fun (k, v) ->
         if
           List.mem (metadata_keys config) k ~equal:String.equal
           && not (is_schema_field ~modern k)
         then
           None
         else if modern && String.equal k "propertyNames" then (
           check_property_names (child p k) v;
           match v with
           | `Bool _ -> Some (k, v)
           | _ -> Some (k, clean ~version ~report config (child p k) v))
         else if
           String.equal k "properties" || (modern && String.equal k "patternProperties")
         then (
           (match v with
            | `Assoc _ -> ()
            | _ -> fail (child p k) "schema" "expected an object of schemas");
           Some
             ( k
             , `Assoc
                 (map_children ~report (fields v) ~f:(fun (name, v) ->
                    name, clean ~version ~report config (child (child p k) name) v)) ))
         else if
           List.mem [ "items"; "additionalProperties" ] k ~equal:String.equal
           &&
           match v with
           | `Assoc _ -> true
           | _ -> false
         then
           Some (k, clean ~version ~report config (child p k) v)
         else if List.mem [ "allOf"; "oneOf"; "anyOf" ] k ~equal:String.equal then
           Some
             ( k
             , `List
                 (List.mapi (list v) ~f:(fun i v ->
                    clean ~version ~report config (child (child p k) (Int.to_string i)) v))
             )
         else if not (is_schema_field ~modern k || String.is_prefix k ~prefix:"x-") then
           fail
             (child p k)
             "schema"
             (Stdlib.Printf.sprintf "unsupported schema keyword %s" k)
         else
           Some (k, v)))
  | `Bool true when modern -> `Assoc []
  | `Bool false when modern -> fail p "schema" "false schema has no generated value type"
  | _ -> fail p "schema" "expected schema object"
;;

(* Canonical schema dialect shared by DTO identity checks and export. *)
let rec json_schema json =
  match json with
  | `Bool _ -> json
  | _ ->
    let exclusive k =
      Yojson.Safe.equal (Option.value (get json k) ~default:`Null) (`Bool true)
    in
    let fs =
      List.filter_map (fields json) ~f:(fun (k, v) ->
        if
          String.equal k "nullable"
          || (String.equal k "minimum" && exclusive "exclusiveMinimum")
          || (String.equal k "maximum" && exclusive "exclusiveMaximum")
          || (List.mem [ "exclusiveMinimum"; "exclusiveMaximum" ] k ~equal:String.equal
              && Yojson.Safe.equal v (`Bool false))
        then
          None
        else (
          let v =
            if String.equal k "type" && boolean json "nullable" false then (
              match
                v
              with
              | `String t -> `List [ `String t; `String "null" ]
              | _ -> v)
            else if
              List.mem [ "exclusiveMinimum"; "exclusiveMaximum" ] k ~equal:String.equal
              && exclusive k
            then
              Option.value
                (get
                   json
                   (if String.equal k "exclusiveMinimum" then
                      "minimum"
                    else
                      "maximum"))
                ~default:v
            else if List.mem [ "properties"; "patternProperties" ] k ~equal:String.equal
            then
              `Assoc (List.map (fields v) ~f:(fun (name, s) -> name, json_schema s))
            else if List.mem [ "oneOf"; "allOf"; "anyOf" ] k ~equal:String.equal then
              `List (List.map (list v) ~f:json_schema)
            else if
              List.mem
                [ "items"
                ; "additionalProperties"
                ; "propertyNames"
                ; "if"
                ; "then"
                ; "else"
                ; "not"
                ]
                k
                ~equal:String.equal
            then
              json_schema v
            else
              v
          in
          Some (k, v)))
    in
    `Assoc fs
;;
