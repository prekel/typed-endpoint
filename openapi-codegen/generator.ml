open! Base
open Model

let scalar (n : node) =
  match n.kind with
  | String | Integer | Number | Bool | Enum _ -> true
  | _ -> false
;;

let parameter_encoding ~config ~warn p json location (node : node) =
  let query = String.equal location "query" in
  let style =
    str
      json
      "style"
      (if query then
         "form"
       else
         "simple")
  in
  let explode = boolean json "explode" true in
  match node.kind with
  | Object _ when query && Poly.equal config.Config.object_query `Json ->
    warn
      p
      "serialization"
      "object_query=json changes the parameter to application/json content";
    `Json
  | Object (props, extra) when query ->
    let valid (n : node) =
      match n.kind with
      | Any -> true
      | _ -> scalar n
    in
    if
      not
        (List.for_all props ~f:(fun prop -> valid prop.node)
         && Option.for_all extra ~f:valid)
    then
      fail p "parameter" "object query fields must be scalar or use JSON content";
    let keys () =
      let names = List.map props ~f:(fun prop -> prop.wire) in
      match property_names node.schema, extra with
      | Some (_ :: _ as keys), _ -> keys
      | None, (None | Some { kind = Any; _ }) when not (List.is_empty names) -> names
      | _ ->
        fail p "parameter" "exploded query objects require a finite nonempty set of keys"
    in
    (match style, explode with
     | "form", false -> `Form
     | "form", true -> `Exploded (keys ())
     | "deepObject", true -> `Deep_object (keys ())
     | _ -> fail p "parameter" "expected form or exploded deepObject")
  | _ ->
    if query && not (String.equal style "form") then
      fail
        p
        "parameter"
        "scalar and array queries require style=form; objects also support deepObject with explode=true";
    if not (query || String.equal style "simple") then
      fail
        p
        "parameter"
        (Stdlib.Printf.sprintf "only simple %s serialization is supported" location);
    (match node.kind with
     | Array item when query && scalar item -> `Array explode
     | Nullable item when query && scalar item ->
       (match config.nullable_query with
        | `Reject ->
          fail
            p
            "parameter"
            "nullable scalar query requires JSON content or nullable_query=literal_null"
        | `Literal_null ->
          (match item.kind with
           | Enum values when List.mem values "null" ~equal:String.equal ->
             fail
               p
               "parameter"
               "literal null collides with an enum value; use JSON content"
           | String ->
             warn p "serialization" "literal null is reserved for the null value"
           | _ -> ());
          `Scalar)
     | _ when scalar node -> `Scalar
     | _ -> fail p "parameter" "unsupported parameter representation")
;;

let check_query_keys p params =
  let keys =
    List.concat_map params ~f:(fun (param : parameter) ->
      if not (String.equal param.location "query") then
        []
      else (
        match
          param.encoding
        with
        | `Exploded keys -> keys
        | `Deep_object keys ->
          List.map keys ~f:(fun key -> Stdlib.Printf.sprintf "%s[%s]" param.wire key)
        | _ -> [ param.wire ]))
  in
  if List.contains_dup keys ~compare:String.compare then
    fail p "parameter" "overlapping query parameter keys"
;;

let extension_literal p meta (rule : Config.extension) =
  let path = child p rule.key in
  let value =
    match get meta rule.key, rule.typ with
    | None, _ when not rule.required -> None
    | None, _ -> fail path "extension" "missing required extension"
    | Some (`String s), `String -> Some (Printf.sprintf "%S" s)
    | Some (`Bool b), `Boolean -> Some (Bool.to_string b)
    | Some ((`Int _ | `Intlit _) as number), `Integer ->
      (match Int64.of_string_opt (Yojson.Safe.to_string number) with
       | Some n -> Some (Printf.sprintf "(%LdL)" n)
       | None -> fail path "extension" "integer outside int64 range")
    | _ -> fail path "extension" "unexpected extension type"
  in
  ( rule.label
  , match value with
    | None -> "None"
    | Some v when rule.required -> v
    | Some v -> "Some " ^ v )
;;

let external_type config resolver p json =
  let matches (rule : Config.external_type) =
    match rule.matcher with
    | `Format (typ, format) ->
      Poly.equal (get json "type") (Some (`String typ))
      && Poly.equal (get json "format") (Some (`String format))
    | `Select (path, s) ->
      (try
         let matches x = Poly.equal (select x path) (Some (`String s)) in
         matches json || Option.exists (Resolver.original resolver p) ~f:matches
       with
       | Invalid _ -> false)
  in
  match List.filter config.Config.external_types ~f:matches with
  | [] -> None
  | [ rule ] -> Some rule
  | rules ->
    fail
      p
      "external_type"
      ("multiple matching rules: "
       ^ String.concat ~sep:", " (List.map rules ~f:(fun r -> r.Config.path)))
;;

let run
      ~collect
      ?(scoped = true)
      ?(selection = Selection.default)
      ?(config = Config.default)
      ?(on_warning = ignore)
      sources
  =
  let diagnostics = ref [] in
  let record (e : Diagnostic.t) =
    if collect then
      diagnostics := e :: !diagnostics
    else
      raise (Invalid e)
  in
  let errors () =
    (* A shared path parameter can fail in several operations. *)
    let compare =
      Comparable.lexicographic
        [ (fun (a : Diagnostic.t) b -> String.compare a.path b.path)
        ; (fun a b -> String.compare a.code b.code)
        ; (fun a b -> String.compare a.message b.message)
        ]
    in
    Error (List.stable_dedup (List.rev !diagnostics) ~compare)
  in
  try
    if List.is_empty sources then
      fail "#/sources" "source" "at least one source is required";
    let sources =
      List.sort sources ~compare:(fun (a : Source.t) b -> String.compare a.name b.name)
    in
    if
      List.contains_dup
        (List.map sources ~f:(fun (s : Source.t) -> s.name))
        ~compare:String.compare
    then
      fail "#/sources" "source" "source names must be unique";
    if
      List.length sources > 1
      && List.exists sources ~f:(fun s -> String.is_empty s.Source.name)
    then
      fail "#/sources" "source" "source names must not be empty";
    let nodes = Hashtbl.create (module String) in
    if List.is_empty selection.emit then
      fail "#/selection" "emit" "at least one target is required";
    let seen_ids = Hash_set.create (module String)
    and seen_tags = Hash_set.create (module String) in
    let uses = ref [] in
    let ordered = ref [] in
    let process (source : Source.t) =
      let root = source.document in
      let scope =
        if (not scoped) || String.is_empty source.name then
          ""
        else
          child "#/sources" source.name
      in
      let qualify p =
        if String.is_empty scope then
          p
        else
          scope ^ String.drop_prefix p 1
      in
      let warnings = Hash_set.create (module String) in
      let warn path code message =
        let key = path ^ "\000" ^ code ^ "\000" ^ message in
        if not (Hash_set.mem warnings key) then (
          Hash_set.add warnings key;
          on_warning { Diagnostic.path = qualify path; code; message })
      in
      let report path code message =
        if collect then
          record { Diagnostic.path = qualify path; code; message }
        else
          fail path code message
      in
      (* Partial results let validation visit independent siblings. A graph
         with diagnostics must never reach the emitter. *)
      let recover ~default f =
        try f () with
        | Invalid_children -> default
        | Invalid e when collect ->
          report e.path e.code e.message;
          default
      in
      let filter_valid xs ~f =
        List.filter_map xs ~f:(fun x -> recover ~default:None (fun () -> f x))
      in
      let map_valid xs ~f = filter_valid xs ~f:(fun x -> Some (f x)) in
      try
        let declared = str root "openapi" "" in
        let version = Version.of_string declared in
        let baseline = Version.baseline version in
        if not (String.equal declared baseline) then
          on_warning
            { Diagnostic.path = qualify "#/openapi"
            ; code = "version"
            ; message =
                Stdlib.Printf.sprintf
                  "OpenAPI %s: using OpenAPI %s rules"
                  declared
                  baseline
            };
        let modern = Version.modern version in
        Option.iter (get root "jsonSchemaDialect") ~f:(fun value ->
          recover ~default:() (fun () ->
            Version.dialect version "#/jsonSchemaDialect" value));
        if
          not
            (List.is_empty
               (fields (Option.value (get root "webhooks") ~default:(`Assoc []))))
        then
          report "#/webhooks" "unsupported" "webhook generation is not supported";
        Option.iter source.group ~f:(fun group ->
          if String.is_empty group then
            report "#/group" "group" "group name must not be empty");
        let resolver = Resolver.create ~root ~config ~modern ~warn in
        let fallback p base =
          match parts p (String.drop_prefix p 1) with
          | "paths" :: path :: meth :: rest ->
            let route =
              String.split path ~on:'/'
              |> List.filter ~f:(Fn.non String.is_empty)
              |> List.map ~f:(fun s ->
                if String.is_prefix s ~prefix:"{" then
                  "by_"
                  ^ String.strip s ~drop:(fun c -> Char.equal c '{' || Char.equal c '}')
                else
                  s)
            in
            let context =
              match rest with
              | "requestBody" :: "content" :: _ :: "schema" :: xs -> "request_body" :: xs
              | "responses" :: status :: "content" :: _ :: "schema" :: xs ->
                "response" :: status :: xs
              | _ -> [ base ]
            in
            let op =
              let pointer = child "#/paths" path in
              let item =
                Option.value
                  (select root (String.drop_prefix pointer 1))
                  ~default:(`Assoc [])
              in
              Option.value
                (get (Resolver.object_ resolver pointer item) meth)
                ~default:(`Assoc [])
            in
            let prefix =
              match config.fallback with
              | `Path -> meth :: route
              | `Operation_id ->
                [ str op "operationId" (String.concat ~sep:"_" (meth :: route)) ]
              | `Tag ->
                (match get op "tags" with
                 | Some (`List (`String tag :: _)) -> [ tag; meth ]
                 | _ -> meth :: route)
            in
            let prefix = String.concat ~sep:"_" prefix in
            let context =
              List.filter context ~f:(fun x ->
                not (List.mem [ "properties"; "schema" ] x ~equal:String.equal))
            in
            if
              String.is_prefix
                (String.lowercase base)
                ~prefix:(String.lowercase (prefix ^ "_"))
            then
              base
            else
              String.concat ~sep:"_" (prefix :: context)
          | _ -> base
        in
        let register p dto resolved =
          Option.iter (Resolver.original resolver p) ~f:(fun json ->
            uses
            := { dto
               ; source_name = source.name
               ; at = p
               ; origin = Resolver.origin resolver p
               ; json
               ; resolved
               }
               :: !uses)
        in
        let rec register_children ~parameter p (dto : node) resolved =
          let branch key i node = child (child p key) (Int.to_string i), node in
          let children =
            match dto.kind with
            | Object (props, extra) ->
              List.map props ~f:(fun prop ->
                child (child p "properties") prop.wire, prop.node)
              @ List.map (Option.to_list extra) ~f:(fun n ->
                child p "additionalProperties", n)
            | Array node -> [ child p "items", node ]
            | Union xs ->
              List.mapi
                xs
                ~f:
                  (branch
                     (if Option.is_some (get resolved "oneOf") then
                        "oneOf"
                      else
                        "anyOf"))
            | One_of (_, xs) -> List.mapi xs ~f:(fun i (_, n) -> branch "oneOf" i n)
            | Nullable n ->
              (match get resolved "anyOf" with
               | Some (`List xs) ->
                 List.filter_mapi xs ~f:(fun i x ->
                   if Poly.equal (get x "type") (Some (`String "null")) then
                     None
                   else
                     Some (branch "anyOf" i n))
               | _ ->
                 register_children ~parameter p n resolved;
                 [])
            | _ -> []
          in
          List.iter children ~f:(fun (at, n) ->
            Option.iter
              (select resolved (String.drop_prefix at (String.length p)))
              ~f:(fun json ->
                if parameter && Option.is_some n.external_type then
                  fail
                    at
                    "external_type"
                    "external types cannot bind a parameter or header";
                register at n json;
                register_children ~parameter at n json))
        in
        let rec parse ?binding ~parameter ~response p base json =
          let dto = build ~binding ~parameter ~response p base json in
          register p dto json;
          dto
        and build ~binding ~parameter ~response p base json =
          let origin = Resolver.origin resolver p in
          let id =
            Option.value
              (extract config.schema_identity p json)
              ~default:(qualify (Option.value origin ~default:p))
          in
          let selected_name =
            try extract config.type_name p json with
            | Invalid e when Poly.equal config.invalid_name `Fallback ->
              warn p "naming" (e.message ^ "; using fallback name");
              None
          in
          let name =
            match selected_name, origin with
            | Some name, _ -> name
            | None, Some target -> List.last_exn (parts p (String.drop_prefix target 1))
            | None, None -> fallback p base
          in
          let base =
            module_name
              (Option.value
                 (List.Assoc.find config.renames name ~equal:String.equal)
                 ~default:name)
          in
          let source_schema = json_schema (clean ~version ~report config p json) in
          let declared_schema, directional = project ~response source_schema in
          let pattern_value =
            match
              get source_schema "patternProperties", dictionary_patterns source_schema
            with
            | None, _ | Some (`Assoc []), _ -> None
            | Some (`Assoc _), Some (value, _) -> Some value
            | Some (`Assoc _), None ->
              let path = child p "patternProperties" in
              (match config.schema_constraints with
               | `Strict ->
                 fail
                   path
                   "patternProperties"
                   "expected a closed homogeneous dictionary with literal key patterns"
               | `Warn ->
                 warn
                   path
                   "constraint"
                   "patternProperties is retained in OpenAPI; additional values are decoded as JSON without key or value checks";
                 Some (`Assoc []))
            | _ -> fail (child p "patternProperties") "schema" "expected a pattern map"
          in
          let external_rule =
            match binding, external_type config resolver p json with
            | None, rule | rule, None -> rule
            | Some parent, Some own when String.equal parent.path own.path -> Some own
            | Some parent, Some own ->
              fail
                p
                "external_type"
                ("multiple matching rules: " ^ parent.path ^ ", " ^ own.path)
          in
          if parameter then
            Option.iter external_rule ~f:(fun rule ->
              fail p "external_type" (rule.path ^ " cannot bind a parameter or header"));
          let key = schema_key ~response id in
          let other = schema_key ~response:(not response) id in
          let check_identity (n : node) =
            let module_of rule = Option.map rule ~f:(fun r -> r.Config.target) in
            if
              (not (Poly.equal (module_of n.external_type) (module_of external_rule)))
              && ((not directional) || Bool.equal response n.response)
              &&
              match n.kind with
              | Nullable _ -> false
              | _ -> true
            then
              fail
                p
                "external_type"
                (Printf.sprintf
                   "conflicting bindings for %s; first use at %s%s"
                   id
                   n.source
                   n.pointer);
            if not (same n.source_schema source_schema) then
              fail
                p
                "identity"
                (Stdlib.Printf.sprintf "incompatible definitions for %s" id)
          in
          match Hashtbl.find nodes key with
          | Some n ->
            check_identity n;
            register_children ~parameter p n json;
            n
          | None ->
            Option.iter (Hashtbl.find nodes other) ~f:check_identity;
            let base =
              if not directional then
                base
              else if response then
                base ^ "_response"
              else
                base ^ "_request"
            in
            let parse = parse ~parameter ~response in
            let schema =
              match json with
              | `Assoc fs ->
                `Assoc
                  (List.filter fs ~f:(fun (key, _) ->
                     not
                       (List.mem [ "if"; "then"; "else"; "not" ] key ~equal:String.equal)))
              | `Bool true when modern -> `Assoc []
              | _ -> json
            in
            let schema =
              if modern then (
                match
                  get schema "const"
                with
                | Some (`String value) ->
                  (match get schema "enum" with
                   | Some (`List xs)
                     when not (List.mem xs (`String value) ~equal:Yojson.Safe.equal) ->
                     fail p "const" "const and enum have no common value"
                   | _ -> ());
                  `Assoc
                    (("enum", `List [ `String value ])
                     :: List.filter (fields schema) ~f:(fun (k, _) ->
                       not (String.equal k "enum")))
                | Some `Null ->
                  (match get schema "type" with
                   | None | Some (`String "null") -> ()
                   | Some (`List xs)
                     when List.mem xs (`String "null") ~equal:Yojson.Safe.equal -> ()
                   | _ -> fail p "const" "const conflicts with type");
                  (match get schema "enum" with
                   | Some (`List xs) when not (List.mem xs `Null ~equal:Yojson.Safe.equal)
                     -> fail p "const" "const and enum have no common value"
                   | _ -> ());
                  `Assoc
                    (("type", `String "null")
                     :: List.filter (fields schema) ~f:(fun (k, _) ->
                       not (String.equal k "type")))
                | Some _ ->
                  fail
                    (child p "const")
                    "const"
                    "only string and null constants are supported"
                | None -> schema)
              else
                schema
            in
            let type_names =
              match get schema "type" with
              | Some (`List xs) when modern ->
                let names = List.map xs ~f:(string (child p "type")) in
                if List.is_empty names || List.contains_dup names ~compare:String.compare
                then
                  fail (child p "type") "type" "expected distinct nonempty types";
                if
                  List.length
                    (List.filter names ~f:(fun x -> not (String.equal x "null")))
                  > 1
                then
                  fail (child p "type") "type" "multiple non-null types are not supported";
                names
              | Some (`String t) -> [ t ]
              | _ -> []
            in
            let enum_null =
              match get schema "enum" with
              | Some (`List xs) ->
                if
                  List.exists xs ~f:(function
                    | `String _ | `Null -> false
                    | _ -> true)
                then
                  fail
                    (child p "enum")
                    "enum"
                    {|expected a nonempty string enum; for nullable strings use type ["string","null"] and enum ["a","b",null]|};
                List.mem xs `Null ~equal:Yojson.Safe.equal
              | _ -> true
            in
            if modern && List.mem type_names "null" ~equal:String.equal && not enum_null
            then
              warn
                (child p "enum")
                "enum"
                {|enum excludes null; include null explicitly, for example ["a","b",null]|};
            if modern then (
              let allowed_type value =
                List.is_empty type_names || List.mem type_names value ~equal:String.equal
              in
              (match get schema "const" with
               | Some (`String _) when not (allowed_type "string") ->
                 fail p "const" "const conflicts with type"
               | Some `Null when not (allowed_type "null") ->
                 fail p "const" "const conflicts with type"
               | _ -> ());
              match get schema "enum" with
              | Some (`List xs)
                when List.exists xs ~f:(function
                       | `String _ -> true
                       | _ -> false)
                     && not (allowed_type "string") ->
                fail p "enum" "string enum conflicts with type"
              | Some (`List [ `Null ]) when not (allowed_type "null") ->
                fail p "enum" "null enum conflicts with type"
              | _ -> ());
            let nested key suffix value =
              parse (child p key) (Stdlib.Printf.sprintf "%s_%s" base suffix) value
            in
            let nullable =
              (if modern then
                 (List.mem type_names "null" ~equal:String.equal
                  && List.length type_names = 2)
                 || (List.is_empty type_names
                     && enum_null
                     && Option.is_some (get schema "enum"))
               else
                 boolean schema "nullable" false && not (List.is_empty type_names))
              && enum_null
            in
            if
              nullable
              && List.exists [ "oneOf"; "allOf"; "anyOf"; "not" ] ~f:(fun k ->
                Option.is_some (get schema k))
            then
              fail
                p
                "nullable"
                "nullable compositions require a supported explicit null branch";
            let plain =
              `Assoc
                (List.filter_map (fields schema) ~f:(fun (k, v) ->
                   if
                     String.equal k "nullable"
                     || (List.mem (metadata_keys config) k ~equal:String.equal
                         && not (is_schema_field ~modern k))
                   then
                     None
                   else if modern && String.equal k "type" then (
                     match
                       List.filter type_names ~f:(fun x -> not (String.equal x "null"))
                     with
                     | [ t ] -> Some (k, `String t)
                     | _ -> Some (k, v))
                   else if nullable && String.equal k "enum" then
                     Some
                       ( k
                       , `List
                           (List.filter (list v) ~f:(fun x ->
                              not (Yojson.Safe.equal x `Null))) )
                   else
                     Some (k, v)))
            in
            if modern then (
              (match get schema "enum" with
               | Some (`List []) -> fail p "enum" "empty enum has no generated value type"
               | _ -> ());
              if
                List.equal String.equal type_names [ "null" ]
                && List.exists [ "oneOf"; "allOf"; "anyOf"; "not" ] ~f:(fun key ->
                  Option.is_some (get schema key))
              then
                fail p "composition" "unsupported null-only composition");
            let close =
              match get schema "unevaluatedProperties", get schema "allOf" with
              | None, _ -> false
              | Some (`Bool false), Some (`List _) -> true
              | _ ->
                fail
                  (child p "unevaluatedProperties")
                  "schema"
                  "only false on object allOf is supported"
            in
            let union key branches =
              if
                List.exists
                  [ "type"
                  ; "allOf"
                  ; "properties"
                  ; "patternProperties"
                  ; "propertyNames"
                  ; "required"
                  ; "enum"
                  ; "const"
                  ; "additionalProperties"
                  ; "items"
                  ; "discriminator"
                  ; (if String.equal key "oneOf" then
                       "anyOf"
                     else
                       "oneOf")
                  ]
                  ~f:(fun k -> Option.is_some (get schema k))
              then
                fail p "composition" "unsupported composition";
              let nodes =
                map_children
                  ~report
                  (List.mapi branches ~f:(fun i b -> i, b))
                  ~f:(fun (i, b) ->
                    parse
                      (child (child p key) (Int.to_string i))
                      (Stdlib.Printf.sprintf "%s_case_%d" base i)
                      b)
              in
              Composition.union p key nodes
            in
            let kind =
              if
                modern
                && (List.equal String.equal type_names [ "null" ]
                    || same
                         (Option.value (get schema "enum") ~default:`Null)
                         (`List [ `Null ]))
              then
                Null
              else if Option.is_some (get schema "anyOf") then (
                match
                  ( (if modern then (
                       try
                         Some (nullable_any_of p ~source_schema schema)
                       with
                       | Invalid _ -> None)
                     else
                       None)
                  , config.unions
                  , get schema "anyOf" )
                with
                | None, `Variants, Some (`List branches) -> union "anyOf" branches
                | None, _, _ -> fail p "composition" "unsupported composition"
                | Some (index, branch), _, _ ->
                  let value =
                    parse
                      ?binding:external_rule
                      (child (child p "anyOf") index)
                      (Stdlib.Printf.sprintf "%s_value" base)
                      branch
                  in
                  (match value.kind with
                   | Null | Nullable _ | Any ->
                     fail p "composition" "expected a non-null value branch"
                   | _ -> Nullable value))
              else if nullable then
                Nullable
                  (parse
                     ?binding:external_rule
                     (child p "nullable_value")
                     (Stdlib.Printf.sprintf "%s_value" base)
                     plain)
              else (
                match
                  get schema "oneOf"
                with
                | Some (`List branches)
                  when Option.is_none (get schema "discriminator")
                       && Poly.equal config.unions `Variants -> union "oneOf" branches
                | Some (`List branches) ->
                  if not (String.equal (str plain "type" "object") "object") then
                    fail p "oneOf" "discriminated union requires an object type";
                  if
                    List.exists
                      [ "allOf"
                      ; "patternProperties"
                      ; "properties"
                      ; "propertyNames"
                      ; "required"
                      ; "additionalProperties"
                      ; "enum"
                      ; "const"
                      ]
                      ~f:(fun k -> Option.is_some (get schema k))
                  then
                    fail p "composition" "unsupported constraints alongside oneOf";
                  let disc =
                    match get schema "discriminator" with
                    | Some d -> str d "propertyName" ""
                    | None -> ""
                  in
                  Option.iter (get schema "discriminator") ~f:(fun d ->
                    if Option.is_some (get d "defaultMapping") then
                      fail
                        (child p "discriminator")
                        "oneOf"
                        "defaultMapping is not supported");
                  if String.is_empty disc then
                    fail p "oneOf" "oneOf requires discriminator";
                  let cases =
                    List.mapi branches ~f:(fun i b ->
                      let n =
                        parse
                          (child (child p "oneOf") (Int.to_string i))
                          (Stdlib.Printf.sprintf "%s_case_%d" base i)
                          b
                      in
                      let props =
                        match n.kind with
                        | Object (ps, _) -> ps
                        | _ -> fail p "oneOf" "discriminator branch must be an object"
                      in
                      let tag =
                        match List.find props ~f:(fun x -> String.equal x.wire disc) with
                        | Some { required = true; node = { kind = Enum [ tag ]; _ }; _ }
                          -> tag
                        | _ ->
                          fail
                            p
                            "oneOf"
                            "discriminator must be required and have a singleton string enum"
                      in
                      tag, n)
                  in
                  if
                    List.is_empty cases
                    || List.contains_dup (List.map cases ~f:fst) ~compare:String.compare
                  then
                    fail p "oneOf" "discriminator tags must be distinct";
                  Option.iter
                    (Option.bind (get schema "discriminator") ~f:(fun d ->
                       get d "mapping"))
                    ~f:(fun mapping ->
                      List.iter (fields mapping) ~f:(fun (tag, index) ->
                        match index with
                        | `Int i
                          when Option.exists (List.nth cases i) ~f:(fun (expected, _) ->
                                 String.equal expected tag) -> ()
                        | _ ->
                          fail
                            (child (child (child p "discriminator") "mapping") tag)
                            "mapping"
                            "target does not match discriminator tag"));
                  One_of (disc, cases)
                | Some _ -> fail p "oneOf" "expected branch array"
                | None ->
                  if
                    Option.is_some (get schema "anyOf")
                    || Option.is_some (get schema "not")
                  then
                    fail p "composition" "unsupported composition";
                  let schema =
                    if modern then
                      plain
                    else
                      schema
                  in
                  let schema =
                    match get schema "allOf" with
                    | None -> schema
                    | Some (`List branches) -> Composition.all_of p ~close schema branches
                    | Some _ -> fail p "allOf" "expected branch array"
                  in
                  (match get schema "enum" with
                   | Some (`List xs)
                     when List.for_all xs ~f:(function
                            | `String _ -> true
                            | _ -> false)
                          && not (List.is_empty xs) ->
                     let xs = List.map xs ~f:(string p) in
                     if List.contains_dup xs ~compare:String.compare then
                       fail p "enum" "duplicate enum value";
                     Enum xs
                   | Some _ ->
                     fail
                       (child p "enum")
                       "enum"
                       {|expected a nonempty string enum; for nullable strings use type ["string","null"] and enum ["a","b",null]|}
                   | None ->
                     (match
                        str
                          schema
                          "type"
                          (if
                             Option.is_some (get schema "properties")
                             || Option.is_some (get schema "propertyNames")
                             || Option.is_some (get schema "patternProperties")
                             || Option.is_some (get schema "additionalProperties")
                           then
                             "object"
                           else
                             "any")
                      with
                      | "string" -> String
                      | "integer" -> Integer
                      | "number" -> Number
                      | "boolean" -> Bool
                      | "array" ->
                        let item =
                          match get schema "items" with
                          | Some x -> x
                          | None -> fail p "array" "missing items"
                        in
                        Array (nested "items" "item" item)
                      | "object" ->
                        let hidden = hidden_properties ~response source_schema in
                        let visible name =
                          not (List.mem hidden name ~equal:String.equal)
                        in
                        let required =
                          List.map
                            (list
                               (Option.value (get schema "required") ~default:(`List [])))
                            ~f:(string p)
                          |> List.filter ~f:visible
                        in
                        Option.iter (property_names source_schema) ~f:(fun names ->
                          if
                            List.exists required ~f:(fun name ->
                              not (List.mem names name ~equal:String.equal))
                          then
                            fail
                              (child p "propertyNames")
                              "propertyNames"
                              "required property is excluded by key constraints");
                        let props =
                          map_children
                            ~report
                            (sorted
                               (fields
                                  (Option.value
                                     (get schema "properties")
                                     ~default:(`Assoc [])))
                             |> List.filter ~f:(fun (wire, _) -> visible wire))
                            ~f:(fun (wire, value) ->
                              { wire
                              ; field = ident wire
                              ; required = List.mem required wire ~equal:String.equal
                              ; node =
                                  parse
                                    (child (child p "properties") wire)
                                    (Stdlib.Printf.sprintf "%s_%s" base wire)
                                    value
                              })
                        in
                        let props =
                          List.map props ~f:(fun (prop : property) ->
                            if
                              List.count props ~f:(fun other ->
                                String.equal other.field prop.field)
                              > 1
                            then
                              { prop with
                                field =
                                  Stdlib.Printf.sprintf
                                    "%s__%s"
                                    prop.field
                                    (String.prefix (digest prop.wire) 8)
                              }
                            else
                              prop)
                        in
                        List.iter required ~f:(fun name ->
                          if
                            not (List.exists props ~f:(fun x -> String.equal x.wire name))
                          then
                            fail
                              p
                              "required"
                              (Stdlib.Printf.sprintf "unknown required property %s" name));
                        let extra =
                          match pattern_value with
                          | Some value -> Some (nested "patternProperties" "entry" value)
                          | None ->
                            (match get schema "additionalProperties" with
                             | Some (`Bool false) -> None
                             | Some (`Assoc _ as x) ->
                               Some (nested "additionalProperties" "additional" x)
                             | None | Some (`Bool true) ->
                               Some
                                 (nested "additionalProperties" "additional" (`Assoc []))
                             | _ -> fail p "object" "invalid additionalProperties")
                        in
                        if
                          Option.is_some extra
                          && List.exists props ~f:(fun x ->
                            String.equal x.field "additional_properties")
                        then
                          fail p "field" "additional_properties is reserved";
                        Object (props, extra)
                      | "any"
                        when List.is_empty
                               (List.filter (fields schema) ~f:(fun (k, _) ->
                                  (not (String.is_prefix k ~prefix:"x-"))
                                  && not
                                       (List.mem
                                          [ "$schema"
                                          ; "$id"
                                          ; "$comment"
                                          ; "title"
                                          ; "description"
                                          ; "examples"
                                          ; "readOnly"
                                          ; "writeOnly"
                                          ]
                                          k
                                          ~equal:String.equal))) -> Any
                      | other ->
                        fail
                          p
                          "type"
                          (Stdlib.Printf.sprintf "unsupported schema type %s" other))))
            in
            let location =
              if
                Option.is_none (Resolver.original resolver p)
                && String.is_suffix p ~suffix:"/nullable_value"
              then
                String.drop_suffix p (String.length "/nullable_value")
              else
                p
            in
            let pointer, references = Resolver.locations resolver location in
            let n =
              { id
              ; base
              ; name = base
              ; external_type =
                  (match kind with
                   | Nullable _ -> None
                   | _ -> external_rule)
              ; source = source.name
              ; pointer
              ; references
              ; validation = Constraints.prepare ~config ~warn p declared_schema
              ; schema = declared_schema
              ; source_schema
              ; response
              ; kind
              }
            in
            Hashtbl.set nodes ~key ~data:n;
            if not directional then
              Hashtbl.set nodes ~key:other ~data:n;
            ordered := n :: !ordered;
            n
        in
        let parse ?(parameter = false) ~response p base json =
          let json = Resolver.schema resolver ~report p json in
          parse ~parameter ~response p base json
        in
        let parameter ~response p json =
          let wire = str json "name" ""
          and location = str json "in" "" in
          if not (List.mem [ "path"; "query"; "header" ] location ~equal:String.equal)
          then
            fail p "parameter" "unsupported parameter location";
          let required = boolean json "required" false in
          if String.equal location "path" && not required then
            fail p "parameter" "path parameter must be required";
          if boolean json "allowReserved" false then
            fail p "parameter" "allowReserved is not supported";
          let schema_path, value, is_json =
            match get json "schema", get json "content" with
            | Some x, None -> child p "schema", x, false
            | None, None -> fail p "parameter" "missing schema"
            | Some _, Some _ ->
              fail p "parameter" "schema and content are mutually exclusive"
            | None, Some content ->
              if Option.is_some (get json "style") || Option.is_some (get json "explode")
              then
                fail p "parameter" "content cannot use style or explode";
              let cp = child p "content" in
              (match fields content with
               | [ ("application/json", media) ] ->
                 let mp = child cp "application/json" in
                 if Option.is_some (get media "itemSchema") then
                   fail mp "content" "streaming itemSchema is not supported";
                 (match get media "schema" with
                  | Some x -> child mp "schema", x, true
                  | None -> fail mp "content" "missing schema")
               | _ -> fail cp "content" "expected one application/json representation")
          in
          let node =
            parse
              ~parameter:true
              ~response
              schema_path
              (Stdlib.Printf.sprintf "%s_%s" location wire)
              value
          in
          let encoding =
            if is_json then
              `Json
            else
              parameter_encoding ~config ~warn p json location node
          in
          { wire
          ; location
          ; field = ident (Stdlib.Printf.sprintf "%s_%s" location wire)
          ; node
          ; required
          ; encoding
          ; description =
              Option.map (get json "description") ~f:(string (child p "description"))
          }
        in
        let content p json response =
          let media = fields (Option.value (get json "content") ~default:(`Assoc [])) in
          match media with
          | [] -> None
          | [ (media_type, body) ] when String.equal media_type "application/json" ->
            if Option.is_some (get body "itemSchema") then
              fail p "content" "streaming itemSchema is not supported";
            let schema =
              match get body "schema" with
              | Some x -> x
              | None -> fail p "content" "missing schema"
            in
            Some
              (parse
                 ~response
                 (child (child (child p "content") media_type) "schema")
                 (if response then
                    "response"
                  else
                    "request_body")
                 schema)
          | _ -> fail p "content" "v1 supports one application/json representation"
        in
        let paths = fields (Option.value (get root "paths") ~default:(`Assoc [])) in
        let operations =
          let visit_path (path, item) =
            let item = Resolver.object_ resolver (child "#/paths" path) item in
            let segments =
              String.split path ~on:'/' |> List.filter ~f:(Fn.non String.is_empty)
            in
            if
              (not (String.is_prefix path ~prefix:"/"))
              || ((not (String.equal path "/"))
                  && (String.is_suffix path ~suffix:"/"
                      || String.is_substring path ~substring:"//"))
            then
              fail (child "#/paths" path) "path" "expected canonical absolute path";
            List.iter segments ~f:(fun segment ->
              let has_brace =
                String.exists segment ~f:(fun c -> Char.equal c '{' || Char.equal c '}')
              in
              if
                has_brace
                && not
                     (String.length segment > 2
                      && String.is_prefix segment ~prefix:"{"
                      && String.is_suffix segment ~suffix:"}"
                      && not
                           (String.exists
                              (String.sub segment ~pos:1 ~len:(String.length segment - 2))
                              ~f:(fun c -> Char.equal c '{' || Char.equal c '}')))
              then
                fail
                  (child "#/paths" path)
                  "path"
                  "capture must occupy one complete segment");
            let group =
              Option.value
                source.group
                ~default:
                  (Option.value
                     (List.find segments ~f:(fun x ->
                        not (String.is_prefix x ~prefix:"{")))
                     ~default:"default")
            in
            filter_valid
              (sorted (fields item))
              ~f:(fun (meth, meta) ->
                if
                  List.mem
                    [ "parameters"; "summary"; "description"; "servers" ]
                    meth
                    ~equal:String.equal
                  || String.is_prefix meth ~prefix:"x-"
                then
                  None
                else (
                  let p = child (child "#/paths" path) meth in
                  let raw =
                    String.concat
                      ~sep:"_"
                      (String.uppercase meth
                       :: List.map segments ~f:(fun x ->
                         if String.is_prefix x ~prefix:"{" then
                           "by_"
                           ^ String.strip x ~drop:(fun c ->
                             Char.equal c '{' || Char.equal c '}')
                         else
                           x))
                  in
                  let operation_id =
                    match get meta "operationId" with
                    | None -> ident raw
                    | Some v -> string (child p "operationId") v
                  in
                  if String.is_empty operation_id then
                    fail
                      (child p "operationId")
                      "operation_id"
                      "expected a nonempty operationId";
                  let name = module_name operation_id in
                  let tags =
                    match get meta "tags" with
                    | None -> []
                    | Some (`List xs) -> List.map xs ~f:(string (child p "tags"))
                    | _ -> fail (child p "tags") "type" "expected an array of tags"
                  in
                  Hash_set.add seen_ids operation_id;
                  List.iter tags ~f:(Hash_set.add seen_tags);
                  if not (Selection.matches selection operation_id tags) then
                    None
                  else (
                    let group =
                      match source.group, selection.group_by, tags with
                      | None, `Tag, tag :: _ -> tag
                      | _ -> group
                    in
                    if Selection.server selection && Option.is_some (get item "servers")
                    then
                      report
                        (child "#/paths" path)
                        "servers"
                        "path-level servers are not supported";
                    List.iter [ "summary"; "description" ] ~f:(fun key ->
                      Option.iter (get meta key) ~f:(fun value ->
                        ignore (string (child p key) value : string)));
                    (match get meta "deprecated" with
                     | None | Some (`Bool _) -> ()
                     | _ -> fail (child p "deprecated") "type" "expected boolean");
                    let extensions =
                      map_valid config.operation_extensions ~f:(extension_literal p meta)
                    in
                    if
                      not
                        (List.mem
                           [ "get"; "post"; "put"; "patch"; "delete" ]
                           meth
                           ~equal:String.equal)
                    then
                      fail p "method" "unsupported HTTP method";
                    let security =
                      Option.value
                        (get meta "security")
                        ~default:(Option.value (get root "security") ~default:(`List []))
                    in
                    (match security with
                     | `List _ -> ()
                     | _ ->
                       report (child p "security") "security" "expected security array");
                    if
                      Option.is_some (get meta "servers")
                      || Option.is_some (get meta "callbacks")
                    then
                      report
                        p
                        "unsupported"
                        "operation servers and callbacks are not supported";
                    if not (List.is_empty (list security)) then
                      (if Selection.server selection then
                         report
                       else
                         warn)
                        p
                        "security"
                        "authorization generation is deferred";
                    let parameters json =
                      list (Option.value (get json "parameters") ~default:(`List []))
                    in
                    let inherited = parameters item
                    and local = parameters meta in
                    let has_params =
                      not (List.is_empty inherited && List.is_empty local)
                    in
                    let has_body = Option.is_some (get meta "requestBody") in
                    (* Resolve only the parameter identity before merging. Overridden
                       definitions cannot pull in unreachable DTOs or bindings. *)
                    let read_params parent values =
                      List.filter_mapi values ~f:(fun i x ->
                        let path = child (child parent "parameters") (Int.to_string i) in
                        recover ~default:None (fun () ->
                          let obj = Resolver.object_ resolver path x in
                          let key = str obj "name" "", str obj "in" "" in
                          Some (key, (path, obj))))
                    in
                    let inherited = read_params (child "#/paths" path) inherited in
                    let local = read_params p local in
                    let params =
                      List.filter inherited ~f:(fun (key, _) ->
                        not (List.Assoc.mem local key ~equal:Poly.equal))
                      @ local
                      |> map_valid ~f:(fun (_, (path, obj)) ->
                        parameter ~response:false path obj)
                    in
                    let params =
                      List.sort params ~compare:(fun a b ->
                        String.compare a.field b.field)
                    in
                    recover ~default:() (fun () -> check_query_keys p params);
                    if
                      List.contains_dup
                        (List.map params ~f:(fun p -> p.field))
                        ~compare:String.compare
                    then
                      report p "parameter" "duplicate normalized parameter name";
                    let body =
                      Option.bind (get meta "requestBody") ~f:(fun json ->
                        recover ~default:None (fun () ->
                          let bp = child p "requestBody" in
                          let json = Resolver.object_ resolver bp json in
                          if not (boolean json "required" false) then
                            report bp "body" "optional request bodies are not supported";
                          match content bp json false with
                          | None -> fail bp "body" "request body requires JSON content"
                          | Some n -> Some n))
                    in
                    let declared_responses =
                      fields (Option.value (get meta "responses") ~default:(`Assoc []))
                    in
                    let responses =
                      map_valid (sorted declared_responses) ~f:(fun (status, json) ->
                        let rp = child (child p "responses") status in
                        let json = Resolver.object_ resolver rp json in
                        let status =
                          match Int.of_string_opt status with
                          | Some n
                            when String.length status = 3
                                 && String.for_all status ~f:Char.is_digit
                                 && n >= 200
                                 && n <= 599 -> n
                          | _ -> fail rp "response" "expected concrete final status"
                        in
                        let node =
                          recover ~default:None (fun () -> content rp json true)
                        in
                        let headers =
                          map_valid
                            (sorted
                               (fields
                                  (Option.value (get json "headers") ~default:(`Assoc []))))
                            ~f:(fun (name, h) ->
                              let h =
                                Resolver.object_
                                  resolver
                                  (child (child rp "headers") name)
                                  h
                              in
                              parameter
                                ~response:true
                                (child (child rp "headers") name)
                                (`Assoc
                                    (("name", `String name)
                                     :: ("in", `String "header")
                                     :: fields h)))
                        in
                        let description =
                          recover ~default:"" (fun () ->
                            Option.value_map
                              (get json "description")
                              ~default:""
                              ~f:(string (child rp "description")))
                        in
                        { status; node; headers; description })
                    in
                    if List.is_empty declared_responses then
                      report p "response" "at least one response is required";
                    List.iter responses ~f:(fun r ->
                      if
                        List.mem [ 204; 205; 304 ] r.status ~equal:Int.equal
                        && Option.is_some r.node
                      then
                        report p "response" "body-less status must not declare content");
                    let reachable =
                      if has_body then
                        [ 400; 413; 415 ]
                      else if has_params then
                        [ 400 ]
                      else
                        []
                    in
                    let errors =
                      List.filter reachable ~f:(fun status ->
                        if List.exists responses ~f:(fun r -> r.status = status) then
                          true
                        else (
                          (match config.decode_errors with
                           | `Auto -> ()
                           | `Strict ->
                             (if Selection.server selection then
                                report
                              else
                                warn)
                               p
                               "decode_error"
                               (Stdlib.Printf.sprintf
                                  "missing reachable response %d"
                                  status));
                          false))
                    in
                    Some
                      { path
                      ; meth
                      ; id = qualify p
                      ; name
                      ; group
                      ; operation_id
                      ; source = source.name
                      ; pointer = p
                      ; extensions
                      ; metadata = meta
                      ; source_document = root
                      ; params
                      ; body
                      ; responses
                      ; errors
                      })))
          in
          List.concat_map (sorted paths) ~f:(fun path ->
            recover ~default:[] (fun () -> visit_path path))
        in
        operations
      with
      | Invalid e ->
        record { e with path = qualify e.path };
        []
    in
    let operations = List.concat_map sources ~f:process in
    if List.is_empty !diagnostics then (
      List.iter
        (List.dedup_and_sort
           (selection.include_operations @ selection.exclude_operations)
           ~compare:String.compare)
        ~f:(fun id ->
          if not (Hash_set.mem seen_ids id) then
            record
              { path = "#/selection"
              ; code = "operation_id"
              ; message = "unknown operationId " ^ id
              });
      List.iter
        (List.dedup_and_sort
           (selection.include_tags @ selection.exclude_tags)
           ~compare:String.compare)
        ~f:(fun tag ->
          if not (Hash_set.mem seen_tags tag) then
            on_warning
              { path = "#/selection"; code = "tag"; message = "unknown tag " ^ tag });
      if List.is_empty operations && List.is_empty !diagnostics then
        record
          { path = "#/paths"; code = "selection"; message = "no operations selected" });
    List.iter operations ~f:(fun o ->
      if
        List.count operations ~f:(fun other ->
          String.equal o.path other.path && String.equal o.meth other.meth)
        > 1
      then
        record
          { path = o.id
          ; code = "route"
          ; message =
              Stdlib.Printf.sprintf
                "duplicate route %s %s"
                (String.uppercase o.meth)
                o.path
          });
    if List.is_empty !diagnostics then
      List.iter operations ~f:(fun o ->
        try ignore (route_parts o : _ * _ * _ * _) with
        | Invalid e -> record e);
    let operation_ids = List.map operations ~f:(fun o -> o.operation_id, o.id) in
    List.iter operation_ids ~f:(fun (id, path) ->
      if List.count operation_ids ~f:(fun (other, _) -> String.equal id other) > 1 then
        record
          { path
          ; code = "operation_id"
          ; message =
              (if collect then
                 Stdlib.Printf.sprintf "duplicate operationId %s" id
               else (
                 let other =
                   List.find operation_ids ~f:(fun (key, p) ->
                     String.equal key id && not (String.equal path p))
                 in
                 Stdlib.Printf.sprintf
                   "duplicate operationId %s also at %s"
                   id
                   (Option.value_map other ~default:path ~f:snd)))
          });
    let dto_reserved =
      [ "Support"
      ; "Typed_endpoint"
      ; "Yojson"
      ; "Base"
      ; "Stdlib"
      ; "Result"
      ; "List"
      ; "String"
      ; "Option"
      ; "Int"
      ; "Int64"
      ; "Float"
      ; "Bool"
      ; "Let_syntax"
      ; "Ppx_deriving_yojson_runtime"
      ; "Ppx_deriving_runtime"
      ]
    in
    let group_reserved =
      [ "Endpoint"
      ; "Option"
      ; "B"
      ; "Dto"
      ; "Operations"
      ; "Support"
      ; "Typed_endpoint"
      ; "Parameter"
      ; "Header"
      ; "Query"
      ; "Response"
      ; "Request"
      ; "Request_body"
      ; "Group"
      ; "Decode_error_response"
      ; "Io"
      ; "Base"
      ; "Result"
      ; "List"
      ; "String"
      ; "Let_syntax"
      ]
    in
    let group_names =
      List.dedup_and_sort
        (List.map operations ~f:(fun o -> o.group))
        ~compare:String.compare
    in
    let operations =
      List.map operations ~f:(fun o ->
        let base = module_name o.group in
        let group =
          if
            List.count group_names ~f:(fun raw -> String.equal (module_name raw) base) > 1
            || List.mem group_reserved base ~equal:String.equal
          then
            Stdlib.Printf.sprintf "%s__%s" base (String.prefix (digest o.group) 8)
          else
            base
        in
        { o with group })
    in
    (* Renaming is computed from the complete graph, not traversal order. *)
    let rename ~reserved entries =
      List.iter entries ~f:(fun (base, id, set) ->
        if
          List.count entries ~f:(fun (b, _, _) -> String.equal base b) > 1
          || List.mem reserved base ~equal:String.equal
        then (
          let hash = digest id in
          let rec suffix length =
            let prefix = String.prefix hash length in
            if
              List.exists entries ~f:(fun (b, other, _) ->
                String.equal b base
                && (not (String.equal id other))
                && String.is_prefix (digest other) ~prefix)
            then
              if length = 32 then
                fail "#" "naming" "digest collision"
              else
                suffix (Int.min 32 (length + 4))
            else
              prefix
          in
          set (Stdlib.Printf.sprintf "%s__%s" base (suffix 8))))
    in
    rename
      ~reserved:
        (dto_reserved
         @ List.map config.external_types ~f:(fun r ->
           List.hd_exn (String.split r.Config.target ~on:'.')))
      (List.map !ordered ~f:(fun (n : node) -> n.base, n.id, fun s -> n.name <- s));
    rename
      ~reserved:
        ("Dto" :: "Extensions" :: "Metadata" :: "Map" :: "Pack" :: "Fn" :: dto_reserved)
      (List.map operations ~f:(fun o -> o.name, o.id, fun s -> o.name <- s));
    if List.is_empty !diagnostics then
      Ok
        { root = (List.hd_exn sources).document
        ; ordered = List.rev !ordered
        ; operations
        ; schemas = List.rev !uses
        ; selection
        ; config
        }
    else
      errors ()
  with
  | Invalid e ->
    diagnostics := e :: !diagnostics;
    errors ()
;;

let generate_contract c =
  try Ok (Emitter.emit c) with
  | Invalid e -> Error [ e ]
;;

let generate_sources ?selection ?config ?on_warning ?(collect_errors = false) sources =
  Result.bind
    (run ~collect:collect_errors ?selection ?config ?on_warning sources)
    ~f:generate_contract
;;

let generate
      ?(source_name = "")
      ?selection
      ?config
      ?on_warning
      ?(collect_errors = false)
      root
  =
  let open Result.Let_syntax in
  let%bind c =
    run
      ~collect:collect_errors
      ~scoped:false
      ?selection
      ?config
      ?on_warning
      [ { Source.name = source_name; group = None; document = root } ]
  in
  generate_contract c
;;

let validate_sources ?selection ?config ?on_warning sources =
  Result.map
    (generate_sources ~collect_errors:true ?selection ?config ?on_warning sources)
    ~f:ignore
;;

let validate ?selection ?config ?on_warning root =
  validate_sources
    ?selection
    ?config
    ?on_warning
    [ { Source.name = ""; group = None; document = root } ]
;;
