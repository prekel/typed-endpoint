open! Base
open Model

let pp = Stdlib.Format.fprintf
let pp_text = Stdlib.Format.pp_print_string

let pp_list ~sep print fmt values =
  Stdlib.Format.pp_print_list ~pp_sep:(fun fmt () -> pp fmt sep) print fmt values
;;

let pp_strings fmt values =
  pp fmt "@[<hov 1>[%a]@]" (pp_list ~sep:";@ " (fun fmt s -> pp fmt "%S" s)) values
;;

let pp_doc fmt doc = pp fmt "(** %s *)@," doc

let pp_module ?doc ~signature fmt name body =
  if signature then
    Option.iter doc ~f:(pp_doc fmt);
  pp
    fmt
    "@[<v 2>module %s %s@,%t@]@,end"
    name
    (if signature then
       ": sig"
     else
       "= struct")
    body
;;

let pp_type fmt (n : node) = pp fmt "%s.t" n.name
let pp_codec fmt (n : node) = pp fmt "%s.codec" n.name
let pp_dto_type fmt (n : node) = pp fmt "Dto.%a" pp_type n
let pp_schema fmt (n : node) = pp fmt "Dto.%s.t_jsonschema" n.name
let fn o = String.uncapitalize o.name
let errors_name o status = Stdlib.Printf.sprintf "%s_%d" (fn o) status

let constructors values =
  List.map values ~f:(fun value ->
    let base = module_name value in
    let name =
      if List.count values ~f:(fun other -> String.equal (module_name other) base) > 1
      then
        Stdlib.Printf.sprintf "%s__%s" base (String.prefix (digest value) 8)
      else
        base
    in
    value, name)
;;

let pp_known fmt props = pp_strings fmt (List.map props ~f:(fun (p : property) -> p.wire))

let pp_property_type fmt (p : property) =
  pp_type fmt p.node;
  if not p.required then
    pp
      fmt
      "%s"
      (match p.node.kind with
       | Nullable _ -> " Support.presence"
       | _ -> " option")
;;

let pp_declaration_default fmt (n : node) =
  match n.kind with
  | String -> pp fmt "string"
  | Integer -> pp fmt "int64"
  | Number -> pp fmt "float"
  | Bool -> pp fmt "bool"
  | Any -> pp fmt "Yojson.Safe.t"
  | Null -> pp fmt "unit"
  | Array item -> pp fmt "%a list" pp_type item
  | Nullable item -> pp fmt "%a option" pp_type item
  | Enum values ->
    pp_list ~sep:"@," (fun fmt (_, name) -> pp fmt "| %s" name) fmt (constructors values)
  | Union branches ->
    pp_list
      ~sep:"@,"
      (fun fmt (i, n) -> pp fmt "| Case_%d of %a" i pp_type n)
      fmt
      (List.mapi branches ~f:(fun i n -> i + 1, n))
  | One_of (_, cases) ->
    pp_list
      ~sep:"@,"
      (fun fmt (tag, name) ->
         pp
           fmt
           "| %s of %a"
           name
           pp_type
           (List.Assoc.find_exn cases tag ~equal:String.equal))
      fmt
      (constructors (List.map cases ~f:fst))
  | Object ([], None) -> pp fmt "unit"
  | Object (props, extra) ->
    let field fmt (p : property) =
      pp fmt "%s : %a" p.field pp_property_type p;
      if not (String.equal p.field p.wire) then
        pp fmt " [@key %S]" p.wire
    in
    pp fmt "@[<hov 2>{ %a" (pp_list ~sep:";@ " field) props;
    Option.iter extra ~f:(fun n ->
      if not (List.is_empty props) then
        pp fmt ";@ ";
      pp fmt "additional_properties : (string * %a) list" pp_type n);
    pp fmt " }@]"
;;

let pp_declaration fmt (n : node) =
  match n.external_type with
  | Some rule -> pp fmt "%s.t" rule.target
  | None -> pp_declaration_default fmt n
;;

let pp_codec_definition_default fmt (n : node) =
  match n.kind with
  | String -> pp fmt "Support.string"
  | Integer -> pp fmt "Support.int64"
  | Number -> pp fmt "Support.number"
  | Bool -> pp fmt "Support.bool"
  | Any -> pp fmt "Support.any"
  | Null -> pp fmt "Support.null"
  | Array item -> pp fmt "Support.list %a" pp_codec item
  | Nullable item -> pp fmt "Support.nullable %a" pp_codec item
  | Enum values ->
    let cases = constructors values in
    pp fmt "@[<v 2>{ Support.decode = (function@,";
    List.iter cases ~f:(fun (value, name) ->
      pp fmt "| `String %S -> Result.Ok %s@," value name);
    pp fmt "| _ -> Result.Error \"invalid enum\");@,encode = (function@,";
    pp_list
      ~sep:"@,"
      (fun fmt (value, name) -> pp fmt "| %s -> `String %S" name value)
      fmt
      cases;
    pp fmt ")@]@,}"
  | Union branches ->
    let indexed = List.mapi branches ~f:(fun i n -> i + 1, n) in
    pp fmt "@[<v 2>{ Support.decode = (fun json ->@,";
    List.iter indexed ~f:(fun (i, n) ->
      pp
        fmt
        "match %a.decode json with@,| Ok x -> Ok (Case_%d x)@,| Error _ ->@,"
        pp_codec
        n
        i);
    pp fmt "Error \"no matching union branch\");@,encode = (function@,";
    pp_list
      ~sep:"@,"
      (fun fmt (i, n) -> pp fmt "| Case_%d x -> %a.encode x" i pp_codec n)
      fmt
      indexed;
    pp fmt ")@]@,}"
  | One_of (disc, cases) ->
    let constructors = constructors (List.map cases ~f:fst) in
    pp fmt "@[<v 2>{ Support.decode = (fun json ->@,";
    pp fmt "let open Result.Let_syntax in@,";
    pp fmt "let%%bind fields = Support.object_fields json in@,";
    pp fmt "match List.Assoc.find fields %S ~equal:String.equal with@," disc;
    List.iter constructors ~f:(fun (tag, name) ->
      let node = List.Assoc.find_exn cases tag ~equal:String.equal in
      pp
        fmt
        "| Some (`String %S) -> Result.map (%a.decode json) ~f:(fun x -> %s x)@,"
        tag
        pp_codec
        node
        name);
    pp fmt "| _ -> Result.Error \"unknown discriminator\");@,encode = (function@,";
    pp_list
      ~sep:"@,"
      (fun fmt (tag, name) ->
         let node = List.Assoc.find_exn cases tag ~equal:String.equal in
         pp fmt "| %s x -> %a.encode x" name pp_codec node)
      fmt
      constructors;
    pp fmt ")@]@,}"
  | Object (props, extra) ->
    let allowed = property_names n.schema in
    let patterns = dictionary_patterns n.schema in
    let excluded = hidden_properties ~response:n.response n.source_schema in
    if
      Option.is_some patterns
      || Option.is_some allowed
      || (Option.is_some extra && not (List.is_empty excluded))
    then (
      pp fmt "Support.restrict_keys ";
      Option.iter patterns ~f:(fun (_, patterns) ->
        let pattern fmt (kind, literal) =
          match kind with
          | `Equal -> pp fmt "String.equal key %S" literal
          | `Prefix -> pp fmt "String.is_prefix key ~prefix:%S" literal
          | `Suffix -> pp fmt "String.is_suffix key ~suffix:%S" literal
          | `Contains -> pp fmt "String.is_substring key ~substring:%S" literal
        in
        pp fmt "~matches:(fun key -> %a) " (pp_list ~sep:" || " pattern) patterns);
      Option.iter allowed ~f:(fun keys -> pp fmt "~allowed:%a " pp_strings keys);
      if not (List.is_empty excluded) then
        pp fmt "~excluded:%a " pp_strings excluded);
    pp fmt "@[<v 2>{ Support.decode = (fun json ->@,";
    pp fmt "let open Result.Let_syntax in@,";
    pp fmt "let%%bind fields = Support.object_fields json in@,";
    List.iteri props ~f:(fun i (p : property) ->
      let reader =
        if p.required then
          "required"
        else (
          match
            p.node.kind
          with
          | Nullable _ -> "presence"
          | _ -> "optional")
      in
      pp
        fmt
        "let%%bind v%d = Support.%s fields %S %a in@,"
        i
        reader
        p.wire
        pp_codec
        p.node);
    (match extra with
     | None -> pp fmt "let%%bind () = Support.closed fields %a in@," pp_known props
     | Some node ->
       pp
         fmt
         "let%%bind additional_properties = Support.extras fields %a %a in@,"
         pp_known
         props
         pp_codec
         node);
    (match props, extra with
     | [], None -> pp fmt "Ok ()"
     | _ ->
       pp fmt "@[<hov 2>Ok { ";
       pp_list
         ~sep:";@ "
         (fun fmt (i, (p : property)) -> pp fmt "%s = v%d" p.field i)
         fmt
         (List.mapi props ~f:(fun i p -> i, p));
       if Option.is_some extra then (
         if not (List.is_empty props) then
           pp fmt ";@ ";
         pp fmt "additional_properties");
       pp fmt " }@]");
    pp
      fmt
      ");@,encode = (fun %s ->@,"
      (if List.is_empty props && Option.is_none extra then
         "()"
       else
         "value");
    pp fmt "@[<hov 2>`Assoc (List.concat [";
    let field fmt (p : property) =
      let writer =
        if p.required then
          "field"
        else (
          match
            p.node.kind
          with
          | Nullable _ -> "presence_field"
          | _ -> "optional_field")
      in
      pp fmt "Support.%s %S %a value.%s" writer p.wire pp_codec p.node p.field
    in
    pp_list ~sep:";@ " field fmt props;
    Option.iter extra ~f:(fun node ->
      if not (List.is_empty props) then
        pp fmt ";@ ";
      pp
        fmt
        "Support.encode_extras %a %a value.additional_properties"
        pp_known
        props
        pp_codec
        node);
    pp fmt "]))@]@]@,}"
;;

let pp_codec_definition fmt (n : node) =
  match n.external_type with
  | Some _ -> pp fmt "{Support.decode=External.of_yojson; encode=External.to_yojson}"
  | None -> pp_codec_definition_default fmt n
;;

let plain_scalar (n : node) =
  match n.kind with
  | String | Integer | Bool ->
    let kind =
      match n.kind with
      | String -> "string"
      | Integer -> "integer"
      | _ -> "boolean"
    in
    same n.schema (`Assoc [ "type", `String kind ])
  | Object (props, None) ->
    List.for_all props ~f:(fun p -> p.required)
    && (not (Resolver.has_mapping n.schema))
    && (not (List.is_empty props))
    && List.for_all (fields n.schema) ~f:(fun (key, _) ->
      List.mem
        [ "type"; "properties"; "required"; "additionalProperties" ]
        key
        ~equal:String.equal)
  | _ -> false
;;

let pp_dto_ml (config : Config.t) fmt (n : node) =
  pp_module ~signature:false fmt n.name (fun fmt ->
    let simple = Option.is_none n.external_type && plain_scalar n in
    pp fmt "@[<v>type t = %a" pp_declaration n;
    if simple then (
      (match n.kind with
       | Integer -> pp fmt " [@encoding `number]"
       | _ -> ());
      pp fmt " [@@@@deriving yojson, jsonschema]");
    pp fmt "@]@,@,";
    let exported = Resolver.exported_schema ~name:n.name n.schema in
    if simple then
      pp
        fmt
        "let t_jsonschema = Typed_endpoint.Json_schema.with_openapi ~schema_name:%S t_jsonschema@,@,"
        n.name
    else (
      pp
        fmt
        "(* Imported contract schema, tied to the generated OCaml representation. *)@,";
      pp
        fmt
        "let contract_json = Yojson.Safe.from_string %S@,"
        (Yojson.Safe.to_string (canonical exported));
      pp
        fmt
        "let contract_schema : t Typed_endpoint.Json_schema.t =@,  Typed_endpoint.Json_schema.Unsafe.of_yojson contract_json@,@,";
      pp
        fmt
        "let t_jsonschema = Typed_endpoint.Json_schema.with_openapi ~schema_name:%S contract_schema@,@,"
        n.name);
    Option.iter n.external_type ~f:(fun rule ->
      pp
        fmt
        "module External : Typed_endpoint.Json_payload.S with type t = t = %s@,@,"
        rule.target);
    pp fmt "let codec : t Support.codec = %a" pp_codec_definition n;
    if not simple then
      pp fmt "@,@,let of_yojson = codec.decode@,let to_yojson = codec.encode";
    pp
      fmt
      "@,@,let validate_json = Support.Validation.check ~references:[%a] ~source:%S ~pointer:%S %s@,"
      (pp_list ~sep:"; " (fun fmt (suffix, target) -> pp fmt "(%S,%S)" suffix target))
      n.references
      n.source
      n.pointer
      (if (not simple) && same exported n.validation then
         "contract_json"
       else
         Printf.sprintf
           "(Yojson.Safe.from_string %S)"
           (Yojson.Safe.to_string (canonical n.validation)));
    pp
      fmt
      "let validate = Support.Validation.validate ~source:%S ~pointer:%S validate_json to_yojson@,"
      n.source
      n.pointer;
    pp
      fmt
      "let input = %s@,"
      (if config.requests then
         "Support.Validation.input validate_json codec"
       else
         "codec");
    pp
      fmt
      "let output %s = "
      (if config.responses then
         "id status location"
       else
         "_ _ _");
    if config.responses then
      pp
        fmt
        "Support.Validation.output id status location %S %S validate_json codec"
        n.source
        n.pointer
    else
      pp fmt "codec")
;;

let pp_dto_mli fmt (n : node) =
  pp_module
    ~doc:"Wire type and JSON serialization for one schema in the input contract."
    ~signature:true
    fmt
    n.name
    (fun fmt ->
       pp_doc fmt "OCaml representation shared by the codec and the exported schema.";
       pp fmt "@[<v>type t = %a@]@,@," pp_declaration n;
       pp_doc fmt "JSON decoder and encoder used by the generated server.";
       pp fmt "val codec : t Support.codec@,@,";
       pp fmt "include Typed_endpoint.Json_payload.S with type t := t@,@,";
       pp
         fmt
         "val validate_json : Yojson.Safe.t -> Support.Validation.result@,val validate : t -> Support.Validation.result@,val input : t Support.codec@,val output : string -> int -> string -> t Support.codec")
;;

let pp_parameter_type fmt (p : parameter) =
  pp_dto_type fmt p.node;
  if not p.required then
    pp fmt " option"
;;

let pp_parameter_field fmt (p : parameter) = pp fmt "%s : %a" p.field pp_parameter_type p

let pp_response_type fmt r =
  let body fmt () =
    match r.node with
    | None -> pp fmt "unit"
    | Some node -> pp_dto_type fmt node
  in
  if List.is_empty r.headers then
    body fmt ()
  else
    pp
      fmt
      "@[<hov 2>{ body : %a;@ %a }@]"
      body
      ()
      (pp_list ~sep:";@ " pp_parameter_field)
      r.headers
;;

let pp_object_mode fmt = function
  | `Form -> pp fmt "`Form"
  | `Exploded keys -> pp fmt "(`Exploded %a)" pp_strings keys
  | `Deep_object keys -> pp fmt "(`Deep_object %a)" pp_strings keys
;;

let pp_field_types fmt (props, extra) =
  let value_type (n : node) =
    match n.kind with
    | Integer | Number | Bool -> "`Json"
    | _ -> "`String"
  in
  let field fmt (prop : property) = pp fmt "(%S, %s)" prop.wire (value_type prop.node) in
  pp
    fmt
    "~fields:[%a]@ ~additional:%s"
    (pp_list ~sep:";@ " field)
    props
    (Option.value_map extra ~default:"`String" ~f:value_type)
;;

let pp_url ~signature fmt o =
  let segments, paths, query, _ = route_parts o in
  let args = paths @ query in
  let empty = List.is_empty args in
  pp_module ~signature fmt "Url" (fun fmt ->
    if empty then
      pp fmt "type t = unit@,"
    else
      pp fmt "type t = { %a }@," (pp_list ~sep:";@ " pp_parameter_field) args;
    if signature then
      pp fmt "val of_request : Request.t -> t"
    else if empty then
      pp fmt "let of_request (_ : Request.t) = ()"
    else
      pp
        fmt
        "let of_request (r : Request.t) : t = { %a }"
        (pp_list ~sep:";@ " (fun fmt p -> pp fmt "%s = r.%s" p.field p.field))
        args);
  if signature then
    pp fmt "@,val href : Url.t -> (string, Support.Href.error) Result.t"
  else (
    pp
      fmt
      "@,let href (%s : Url.t) =@,  Support.Href.render ["
      (if empty then
         "()"
       else
         "u");
    List.iter segments ~f:(fun segment ->
      if String.is_prefix segment ~prefix:"{" then (
        let p =
          List.find_exn paths ~f:(fun p -> String.equal segment ("{" ^ p.wire ^ "}"))
        in
        pp
          fmt
          "Support.Href.capture %S %b Dto.%s.input u.%s;@ "
          p.wire
          (Poly.equal p.encoding `Json)
          p.node.name
          p.field)
      else
        pp fmt "Typed_endpoint.Request_target.static_segment %S;@ " segment);
    pp fmt "] [";
    List.iter query ~f:(fun p ->
      pp fmt "Support.Href.query %S " p.wire;
      (match p.encoding with
       | `Array true -> pp fmt "`Repeated"
       | `Array false -> pp fmt "`Csv"
       | `Scalar ->
         pp
           fmt
           "%s"
           (match p.node.kind with
            | Nullable _ -> "`Nullable"
            | _ -> "`Scalar")
       | `Json -> pp fmt "`Json"
       | (`Form | `Exploded _ | `Deep_object _) as mode ->
         (match p.node.kind with
          | Object (props, extra) ->
            pp
              fmt
              "(`Object (%a, Support.query_object Support.any %a))"
              pp_object_mode
              mode
              pp_field_types
              (props, extra)
          | _ -> fail o.id "parameter" "inconsistent object encoding"));
      pp
        fmt
        " Dto.%s.input (%su.%s);@ "
        p.node.name
        (if p.required then
           "Some "
         else
           "")
        p.field);
    pp fmt "]")
;;

let pp_validation ~signature fmt ~status body params =
  if signature then
    pp fmt "@,val validate : t -> Support.Validation.result"
  else (
    pp
      fmt
      "@,let validate (%s : t) = Support.Validation.combine operation_id "
      (if Option.is_none body && List.is_empty params then
         "_"
       else
         "v");
    (match status with
     | None -> pp fmt "None"
     | Some n -> pp fmt "(Some %d)" n);
    pp fmt " [";
    List.iter params ~f:(fun p ->
      pp fmt "(%S, " (p.location ^ ":" ^ p.wire);
      if p.required then
        pp fmt "Dto.%s.validate v.%s" p.node.name p.field
      else
        pp
          fmt
          "Option.value_map v.%s ~default:(Ok ()) ~f:Dto.%s.validate"
          p.field
          p.node.name;
      pp fmt ");@ ");
    Option.iter body ~f:(fun (n : node) ->
      pp
        fmt
        "(\"body\", Dto.%s.validate %s)"
        n.name
        (if Option.is_some status && List.is_empty params then
           "v"
         else
           "v.body"));
    pp fmt "]")
;;

let pp_option fmt = function
  | None -> pp fmt "None"
  | Some s -> pp fmt "Some %S" s
;;

let pp_statuses fmt statuses =
  pp fmt "[%a]" (pp_list ~sep:"; " Stdlib.Format.pp_print_int) statuses
;;

let pp_metadata fmt o =
  let text k = Option.map (get o.metadata k) ~f:(string o.id) in
  let tags =
    List.map
      (list (Option.value (get o.metadata "tags") ~default:(`List [])))
      ~f:(string o.id)
  in
  let errors =
    if Option.is_some o.body then
      [ 400; 413; 415 ]
    else if List.is_empty o.params then
      []
    else
      [ 400 ]
  in
  pp
    fmt
    "let operation_id = %S@,let metadata : Metadata.t =@,  { operation_id; declared_operation_id = %a; method_ = `%s; path_template = %S;@,    tags = %a; summary = %a; description = %a; deprecated = %b; group = %S;@,    response_statuses = %a; decode_error_statuses = %a; extensions = "
    o.operation_id
    pp_option
    (text "operationId")
    (String.uppercase o.meth)
    o.path
    pp_strings
    tags
    pp_option
    (text "summary")
    pp_option
    (text "description")
    (boolean o.metadata "deprecated" false)
    o.group
    pp_statuses
    (List.map o.responses ~f:(fun r -> r.status))
    pp_statuses
    errors;
  if List.is_empty o.extensions then
    pp fmt "()"
  else
    pp
      fmt
      "{ %a }"
      (pp_list ~sep:"; " (fun fmt (k, v) -> pp fmt "%s = %s" k v))
      o.extensions;
  pp fmt " }@,@,"
;;

let pp_operation ~signature fmt o =
  pp_module
    ~doc:"Operation identifier and types used by the handler."
    ~signature
    fmt
    o.name
    (fun fmt ->
       if signature then (
         pp_doc
           fmt
           "OpenAPI [operationId] used by the route, derived from the method and path when omitted.";
         pp fmt "val operation_id : string@,val metadata : Metadata.t@,@,")
       else
         pp_metadata fmt o;
       pp_module
         ~doc:"Input available after successful decoding."
         ~signature
         fmt
         "Request"
         (fun fmt ->
            if signature then
              pp_doc
                fmt
                "Decoded parameters and body. Operations with no inputs use [unit].";
            pp fmt "type t = ";
            if List.is_empty o.params && Option.is_none o.body then
              pp fmt "unit"
            else (
              pp fmt "@[<hov 2>{ %a" (pp_list ~sep:";@ " pp_parameter_field) o.params;
              Option.iter o.body ~f:(fun n ->
                if not (List.is_empty o.params) then
                  pp fmt ";@ ";
                pp fmt "body : %a" pp_dto_type n);
              pp fmt " }@]");
            pp_validation ~signature fmt ~status:None o.body o.params);
       pp fmt "@,@,";
       pp_url ~signature fmt o;
       pp fmt "@,@,";
       List.iter o.responses ~f:(fun r ->
         pp_module
           ~doc:(Stdlib.Printf.sprintf "Payload for HTTP status %d." r.status)
           ~signature
           fmt
           (Stdlib.Printf.sprintf "Response_%d" r.status)
           (fun fmt ->
              if signature then
                pp_doc
                  fmt
                  "Response body and any declared headers. An absent body has type [unit].";
              pp fmt "type t = %a" pp_response_type r;
              pp_validation ~signature fmt ~status:(Some r.status) r.node r.headers);
         pp fmt "@,@,");
       pp_module
         ~doc:"Result returned by the operation handler."
         ~signature
         fmt
         "Response"
         (fun fmt ->
            if signature then
              pp_doc fmt "One case per declared HTTP status, carrying its typed payload.";
            pp fmt "@[<v>type t =@,";
            pp_list
              ~sep:"@,"
              (fun fmt r -> pp fmt "| Status_%d of Response_%d.t" r.status r.status)
              fmt
              o.responses;
            pp fmt "@]";
            if signature then
              pp fmt "@,val validate : t -> Support.Validation.result"
            else (
              pp fmt "@,let validate = function";
              List.iter o.responses ~f:(fun r ->
                pp
                  fmt
                  "@,| Status_%d value -> Response_%d.validate value"
                  r.status
                  r.status))))
;;

let pp_operations ~signature (config : Config.t) fmt ops =
  pp_module ~signature fmt "Extensions" (fun fmt ->
    if List.is_empty config.operation_extensions then
      pp fmt "type t = unit"
    else
      pp
        fmt
        "type t = { %a }"
        (pp_list ~sep:";@ " (fun fmt (e : Config.extension) ->
           pp
             fmt
             "%s : %s%s"
             e.label
             (match e.typ with
              | `String -> "string"
              | `Boolean -> "bool"
              | `Integer -> "int64")
             (if e.required then
                ""
              else
                " option")))
        config.operation_extensions);
  pp fmt "@,@,";
  pp_module ~signature fmt "Metadata" (fun fmt ->
    pp
      fmt
      "type t = { operation_id:string; declared_operation_id:string option;@,method_:Typed_endpoint.Method.t; path_template:string; tags:string list;@,summary:string option; description:string option; deprecated:bool; group:string;@,response_statuses:int list; decode_error_statuses:int list; extensions:Extensions.t }");
  let ops =
    List.sort ops ~compare:(fun a b -> String.compare a.operation_id b.operation_id)
  in
  List.iter ops ~f:(fun o -> pp fmt "@,@,%a" (pp_operation ~signature) o);
  pp fmt "@,@,type (_, _) operation =";
  List.iter ops ~f:(fun o ->
    pp fmt "@,  | %s : (%s.Request.t, %s.Response.t) operation" o.name o.name o.name);
  pp fmt "@,@,type t = Pack : ('request, 'response) operation -> t@,@,";
  if signature then
    pp
      fmt
      "val all : t list@,val of_operation_id : string -> t option@,val metadata : t -> Metadata.t@,val operation_id : t -> string"
  else (
    pp
      fmt
      "let all = [%a]@,@,let metadata = function"
      (pp_list ~sep:";@ " (fun fmt o -> pp fmt "Pack %s" o.name))
      ops;
    List.iter ops ~f:(fun o -> pp fmt "@,  | Pack %s -> %s.metadata" o.name o.name);
    pp
      fmt
      "@,@,let operation_id op = (metadata op).operation_id@,let by_id = Map.of_alist_exn (module String) (List.map all ~f:(fun op -> operation_id op,op))@,let of_operation_id = Map.find by_id")
;;

let pp_described_schema description fmt n =
  match description with
  | None -> pp_schema fmt n
  | Some description ->
    pp
      fmt
      "(Typed_endpoint.Json_schema.with_openapi ~description:%S %a)"
      description
      pp_schema
      n
;;

let pp_wire_codec response location fmt (n : node) =
  match response with
  | None -> pp fmt "Dto.%s.input" n.name
  | Some (o, status) ->
    pp
      fmt
      "(Dto.%s.output Operations.%s.operation_id %d %S)"
      n.name
      o.name
      status
      location
;;

let pp_parameter_codec ?response (p : parameter) fmt n =
  let string =
    match n.kind with
    | String | Enum _ | Nullable { kind = String | Enum _; _ } -> true
    | _ -> false
  in
  let decoder =
    match n.kind with
    | Nullable _ -> "nullable_scalar"
    | _ -> "scalar"
  in
  let header = String.equal p.location "header" in
  pp
    fmt
    "@[<hov 2>%s.v ~schema:%a@ ~of_string:(Support.%s Dto.%s.input ~string:%b)"
    (if header then
       "Header"
     else
       "Parameter")
    (pp_described_schema p.description)
    n
    decoder
    n.name
    string;
  if header then
    pp
      fmt
      "@ ~to_string:(Support.scalar_to_string %a)"
      (pp_wire_codec response ("header:" ^ p.wire))
      n;
  pp fmt " ()@]"
;;

let pp_json_payload ?response fmt (p : parameter) =
  pp
    fmt
    "@[<hov 2>(module struct@ type t = %a@ let t_jsonschema = %a@ let wire = %a@ let of_yojson = wire.decode@ let to_yojson = wire.encode@ end)@]"
    pp_dto_type
    p.node
    (pp_described_schema p.description)
    p.node
    (pp_wire_codec response (p.location ^ ":" ^ p.wire))
    p.node
;;

let pp_single_arg fmt (p : parameter) =
  match p.encoding with
  | `Json -> pp fmt "json_arg %S %a" p.wire (pp_json_payload ?response:None) p
  | _ -> pp fmt "arg %S (%a)" p.wire (pp_parameter_codec p) p.node
;;

let pp_header ?response fmt (p : parameter) =
  let mode =
    if p.required then
      "required"
    else
      "optional"
  in
  match p.encoding with
  | `Json ->
    pp fmt "@[<hov 2>Header.%s_json %S %a@]" mode p.wire (pp_json_payload ?response) p
  | _ ->
    pp
      fmt
      "@[<hov 2>Header.%s %S (%a)@]"
      mode
      p.wire
      (pp_parameter_codec ?response p)
      p.node
;;

let pp_response_spec o fmt r =
  let rec with_headers fmt = function
    | h :: rest ->
      pp
        fmt
        "@[<hov 2>Response.with_header (%a)@ (%a)@]"
        (pp_header ~response:(o, r.status))
        h
        with_headers
        rest
    | [] ->
      (match r.node with
       | None -> pp fmt "Response.empty ~description:%S ()" r.description
       | Some n ->
         pp fmt "@[<hov 2>Response.json ~description:%S@ (module struct@ " r.description;
         pp
           fmt
           "type t = %a@ let t_jsonschema = %a@ let to_yojson = %a.encode@ end)@]"
           pp_dto_type
           n
           pp_schema
           n
           (pp_wire_codec (Some (o, r.status)) "body")
           n)
  in
  with_headers fmt r.headers
;;

let pp_payload o r value fmt () =
  let rec tuple fmt = function
    | [] ->
      if List.is_empty r.headers then
        value fmt
      else
        pp fmt "%t.Operations.%s.Response_%d.body" value o.name r.status
    | h :: rest ->
      pp
        fmt
        "(%t.Operations.%s.Response_%d.%s, %a)"
        value
        o.name
        r.status
        h.field
        tuple
        rest
  in
  tuple fmt r.headers
;;

let pp_request fmt o =
  match o.body with
  | None -> pp fmt "Request.empty"
  | Some n ->
    let description =
      Option.bind (get o.metadata "requestBody") ~f:(fun body ->
        Option.map (get body "description") ~f:(string o.id))
    in
    pp fmt "@[<hov 2>Request.json (module struct@ type t = %a@ " pp_dto_type n;
    pp
      fmt
      "let t_jsonschema = %a@ let of_yojson = Dto.%s.input.decode@ end)@]"
      (pp_described_schema description)
      n
      n.name
;;

let pp_decode_policy fmt o =
  let case fmt status =
    if List.mem o.errors status ~equal:Int.equal then (
      let response = List.find_exn o.responses ~f:(fun r -> r.status = status) in
      let value fmt =
        pp fmt "(decode_errors.Decode_errors.%s error)" (errors_name o status)
      in
      pp
        fmt
        "@[<hov 2>Decode_error_response.case ~response:(%a)@ ~map:(fun error -> %a)@]"
        (pp_response_spec o)
        response
        (pp_payload o response value)
        ())
    else
      pp fmt "Decode_error_response.default_case"
  in
  if Option.is_some o.body || not (List.is_empty o.params) then (
    pp fmt "@[<hov 2>@ ~decode_error:(Decode_error_response.by_status@ ";
    pp
      fmt
      "~bad_request:(%a)@ ~request_entity_too_large:(%a)@ ~unsupported_media_type:(%a))@]"
      case
      400
      case
      413
      case
      415)
;;

let pp_query_object fmt (p : parameter) props extra mode =
  pp
    fmt
    "@[<hov 2>query_arg %S (Query.object_ ~encoding:%a@ ~schema:%a@ ~of_fields:(Support.query_object Dto.%s.input@ %a) ())@]"
    p.wire
    pp_object_mode
    mode
    (pp_described_schema p.description)
    p.node
    p.node.name
    pp_field_types
    (props, extra)
;;

let pp_query fmt (p : parameter) =
  pp
    fmt
    "@ %s "
    (if p.required then
       "/!"
     else
       "/?");
  match p.encoding, p.node.kind with
  | (`Json | `Scalar), _ -> pp_single_arg fmt p
  | ((`Form | `Exploded _ | `Deep_object _) as mode), Object (props, extra) ->
    pp_query_object fmt p props extra mode
  | `Array explode, Array item ->
    pp
      fmt
      "@[<hov 2>query_arg %S (Query.v ~encoding:`%s@ ~schema:%a@ "
      p.wire
      (if explode then
         "Repeated"
       else
         "Csv")
      (pp_described_schema p.description)
      p.node;
    pp
      fmt
      "~of_values:(fun values ->@ let open Result.Let_syntax in@ let%%bind items = Result.all (List.map values ~f:(Support.scalar Support.any ~string:%b)) in@ Dto.%s.input.decode (`List items)) ())@]"
      (match item.kind with
       | String | Enum _ -> true
       | _ -> false)
      p.node.name
  | _ -> fail "#" "parameter" "inconsistent query encoding"
;;

let pp_handler_request fmt o =
  if List.is_empty o.params && Option.is_none o.body then
    pp fmt "()"
  else (
    pp
      fmt
      "@[<hov 2>Operations.%s.Request.{ %a"
      o.name
      (pp_list ~sep:";@ " (fun fmt (p : parameter) -> pp fmt "%s = %s" p.field p.field))
      o.params;
    if Option.is_some o.body then (
      if not (List.is_empty o.params) then
        pp fmt ";@ ";
      pp fmt "body");
    pp fmt " }@]")
;;

let pp_handler_call fmt o =
  pp
    fmt
    "@[<v>let%%bind result = handlers.Handlers.%s context %a in@,match result with@,"
    (fn o)
    pp_handler_request
    o;
  pp_list
    ~sep:"@,"
    (fun fmt r ->
       pp
         fmt
         "@[<hov 2>| Operations.%s.Response.Status_%d value ->@ respond r%d %a@]"
         o.name
         r.status
         r.status
         (pp_payload o r (fun fmt -> pp fmt "value"))
         ())
    fmt
    o.responses;
  pp fmt "@]"
;;

let pp_route fmt o =
  let path_parts, path_params, query, headers = route_parts o in
  pp fmt "@[<v 2>let route_%s =@,@[<hov 2>%s" (fn o) o.meth;
  List.iter path_parts ~f:(fun segment ->
    if String.is_prefix segment ~prefix:"{" then (
      let wire = String.sub segment ~pos:1 ~len:(String.length segment - 2) in
      let p = List.find_exn path_params ~f:(fun p -> String.equal p.wire wire) in
      pp fmt " /: %a" pp_single_arg p)
    else
      pp fmt " / %S" segment);
  List.iter query ~f:(pp_query fmt);
  List.iter headers ~f:(fun p -> pp fmt "@ |> header (%a)" (pp_header ?response:None) p);
  pp
    fmt
    "@]@,@[<hov 2>|> documented ~operation_id:Operations.%s.operation_id@ ~description:(Option.value Operations.%s.metadata.description ~default:\"\")@ ?summary:Operations.%s.metadata.summary@ ~deprecated:Operations.%s.metadata.deprecated@ ~tags:Operations.%s.metadata.tags%a@]@,"
    o.name
    o.name
    o.name
    o.name
    o.name
    pp_decode_policy
    o;
  pp fmt "@[<hov 2>|> accepts (%a)@]@," pp_request o;
  pp
    fmt
    "@[<hov 2>|> returns (%a)@]@,"
    (pp_list ~sep:"@ <|> " (fun fmt r ->
       pp fmt "case (`Code %d) (%a)" r.status (pp_response_spec o) r))
    o.responses;
  let args =
    List.map (path_params @ query @ headers) ~f:(fun p -> p.field)
    @ List.map o.responses ~f:(fun r -> Stdlib.Printf.sprintf "r%d" r.status)
    @ [ "context"
      ; (if Option.is_some o.body then
           "body_handle"
         else
           "()")
      ]
  in
  pp fmt "@[<v 2>==> fun %a ->@," (pp_list ~sep:" " pp_text) args;
  if Option.is_some o.body then (
    pp fmt "let%%bind decoded = Request_body.read body_handle in@,match decoded with@,";
    pp fmt "| Error error -> Request_body.reject error@,| Ok body ->@,");
  pp_handler_call fmt o;
  pp fmt "@]@]@,in"
;;

let pp_config fmt root =
  let info = Option.value (get root "info") ~default:(`Assoc []) in
  let server fmt s =
    if Option.is_some (get s "variables") then
      fail "#/servers" "servers" "server variables are not supported";
    pp fmt "Typed_endpoint.Openapi.Server.v ~url:%S ()" (str s "url" "")
  in
  pp
    fmt
    "@[<hov 2>let openapi_config =@ Typed_endpoint.Openapi.Config.v ~title:%S@ ~version:%S@ ~description:%S@ ~servers:[%a] ()@]"
    (str info "title" "API")
    (str info "version" "1")
    (str info "description" "")
    (pp_list ~sep:";@ " server)
    (list (Option.value (get root "servers") ~default:(`List [])))
;;

let pp_group ~signature operations fmt group =
  let ops = List.filter operations ~f:(fun o -> String.equal o.group group) in
  pp_module
    ~doc:"Route bindings for one generated group."
    ~signature
    fmt
    group
    (fun fmt ->
       if signature then (
         pp_doc fmt "Document metadata from the first source in this group.";
         pp fmt "val openapi_config : Typed_endpoint.Openapi.Config.t")
       else
         pp_config fmt (List.hd_exn ops).source_document;
       pp fmt "@,@,";
       pp_module
         ~doc:"Application callbacks for operations in this group."
         ~signature
         fmt
         "Handlers"
         (fun fmt ->
            if signature then
              pp_doc
                fmt
                "Each callback receives the group context and the decoded operation request.";
            pp
              fmt
              "@[<hov 2>type 'context t = { %a }@]"
              (pp_list ~sep:";@ " (fun fmt o ->
                 pp
                   fmt
                   "%s : 'context -> Operations.%s.Request.t -> Operations.%s.Response.t B.io"
                   (fn o)
                   o.name
                   o.name))
              ops);
       pp fmt "@,@,";
       let hooks =
         List.concat_map ops ~f:(fun o -> List.map o.errors ~f:(fun status -> o, status))
       in
       pp_module
         ~doc:"Mappings for framework-independent request decoding failures."
         ~signature
         fmt
         "Decode_errors"
         (fun fmt ->
            if signature then
              pp_doc
                fmt
                "Each mapping builds the declared payload for a decode-error status. Use [()] when no mappings are required.";
            match hooks with
            | [] -> pp fmt "type t = unit"
            | _ ->
              pp
                fmt
                "@[<hov 2>type t = { %a }@]"
                (pp_list ~sep:";@ " (fun fmt (o, status) ->
                   pp
                     fmt
                     "%s : Typed_endpoint.Decode_error.t -> Operations.%s.Response_%d.t"
                     (errors_name o status)
                     o.name
                     status))
                hooks);
       pp fmt "@,@,";
       if signature then (
         pp_doc
           fmt
           "Builds typed route groups from the supplied context, error mappings, and handlers.";
         pp
           fmt
           "val groups : context:'context Endpoint.Context.t -> decode_errors:Decode_errors.t -> 'context Handlers.t -> Endpoint.Group.t list")
       else (
         pp
           fmt
           "@[<v 2>let groups ~context ~(decode_errors : Decode_errors.t) (handlers : 'context Handlers.t) =@,";
         if List.is_empty hooks then
           pp fmt "let _ = decode_errors in@,";
         pp_list ~sep:"@,@," pp_route fmt ops;
         pp
           fmt
           "@,@,@[<hov 2>[Group.make_with_context ~context [%a]]@]@]"
           (pp_list ~sep:";@ " (fun fmt o -> pp fmt "route_%s" (fn o)))
           ops))
;;

let pp_server ~signature root operations fmt () =
  let groups =
    List.dedup_and_sort
      (List.map operations ~f:(fun o -> o.group))
      ~compare:String.compare
  in
  pp fmt "@[<v>";
  if signature then (
    pp_doc fmt "Document metadata from the first source, ordered by source name.";
    pp fmt "val openapi_config : Typed_endpoint.Openapi.Config.t@,@,";
    pp_doc fmt "Specializes route bindings to the selected backend.")
  else
    pp fmt "open! Typed_endpoint@,@,%a@,@," pp_config root;
  pp
    fmt
    "@[<v 2>module Make (B : Typed_endpoint.Backend.S) %s@,"
    (if signature then
       ": sig"
     else
       "= struct");
  if signature then (
    pp_doc fmt "Endpoint instance owning the context and route group types below.";
    pp fmt "module Endpoint : module type of Typed_endpoint.Make (B)@,@,")
  else
    pp
      fmt
      "module Endpoint = Typed_endpoint.Make (B)@,open! Endpoint@,open! B.Io.Let_syntax@,@,";
  pp_list ~sep:"@,@," (pp_group ~signature operations) fmt groups;
  pp fmt "@]@,end@]"
;;

let emit { root; ordered; operations; config; selection; _ } =
  let file ?doc path print value : Generated_file.t =
    let contents =
      Stdlib.Format.asprintf
        "@[<v>(* Generated file. Do not edit. *)@,%topen! Base@,@,%a@]@."
        (fun fmt ->
           Option.iter doc ~f:(fun doc ->
             pp_doc fmt doc;
             pp fmt "@,"))
        print
        value
      |> String.split ~on:'\n'
      |> List.map ~f:String.rstrip
      |> String.concat ~sep:"\n"
    in
    { path; contents }
  in
  [ file "support.ml" pp_text (Support_source.ml ^ Runtime_source.ml)
  ; file
      ~doc:"Shared wire codecs and parameter conversions used by the generated API."
      "support.mli"
      pp_text
      (Support_source.mli ^ Runtime_source.mli)
  ; file "dto.ml" (pp_list ~sep:"@,@," (pp_dto_ml config)) ordered
  ; file
      ~doc:
        "Types and codecs for the contract schemas. Optional nullable properties preserve the difference between a missing field and JSON null."
      "dto.mli"
      (pp_list ~sep:"@,@," pp_dto_mli)
      ordered
  ]
  @ (if not (Selection.operations selection) then
       []
     else
       [ file "operations.ml" (pp_operations ~signature:false config) operations
       ; file
           ~doc:"Inputs and declared outcomes of the generated HTTP operations."
           "operations.mli"
           (pp_operations ~signature:true config)
           operations
       ])
  @
  if not (Selection.server selection) then
    []
  else
    [ file "server.ml" (pp_server ~signature:false root operations) ()
    ; file
        ~doc:"Backend-parametric bindings from application handlers to typed HTTP routes."
        "server.mli"
        (pp_server ~signature:true root operations)
        ()
    ]
;;
