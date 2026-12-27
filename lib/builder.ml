open! Base
module Json_schema = Json_schema
module Operation_metadata = Contract.Operation_metadata
module Documentation = Contract.Documentation
module Security = Contract.Security
module Openapi_renderer = Openapi

module Openapi = struct
  include Contract.Openapi
  module Spec_version = Openapi_export.Spec_version
  module Export_error = Openapi_export.Export_error
end

module Principal = struct
  type 'identity t =
    { identity : 'identity
    ; scopes : string list
    }

  let v ?(scopes = []) ~identity () =
    { identity; scopes = List.dedup_and_sort scopes ~compare:String.compare }
  ;;

  let identity principal = principal.identity
  let scopes principal = principal.scopes
  let has_scope principal scope = List.mem principal.scopes scope ~equal:String.equal
end

module Route_info = struct
  type t =
    { operation_id : string option
    ; method_ : string
    ; path_template : string
    ; tags : string list
    ; security : Security.requirement list
    }
end

let contract_schema schema : Contract.Schema.t =
  Contract.Schema.v ?name:(Json_schema.schema_name schema) schema
;;

let documentation_of_schema schema : Documentation.t =
  Documentation.v
    ~description:(Json_schema.description schema)
    ~tags:(Json_schema.tags schema)
    ()
;;

module Method = struct
  type t =
    [ `GET
    | `POST
    | `HEAD
    | `DELETE
    | `PATCH
    | `PUT
    | `OPTIONS
    | `TRACE
    | `CONNECT
    | `Other of string
    ]
end

module Status = struct
  type client_error =
    [ `Bad_request
    | `Unauthorized
    | `Payment_required
    | `Forbidden
    | `Not_found
    | `Method_not_allowed
    | `Not_acceptable
    | `Proxy_authentication_required
    | `Request_timeout
    | `Conflict
    | `Gone
    | `Length_required
    | `Precondition_failed
    | `Request_entity_too_large
    | `Request_uri_too_long
    | `Unsupported_media_type
    | `Requested_range_not_satisfiable
    | `Expectation_failed
    | `I_m_a_teapot
    | `Enhance_your_calm
    | `Unprocessable_entity
    | `Locked
    | `Failed_dependency
    | `Upgrade_required
    | `Precondition_required
    | `Too_many_requests
    | `Request_header_fields_too_large
    | `No_response
    | `Retry_with
    | `Blocked_by_windows_parental_controls
    | `Wrong_exchange_server
    | `Client_closed_request
    ]

  type t =
    [ `Code of int
    | `Continue
    | `Switching_protocols
    | `Processing
    | `Checkpoint
    | `OK
    | `Created
    | `Accepted
    | `Non_authoritative_information
    | `No_content
    | `Reset_content
    | `Partial_content
    | `Multi_status
    | `Already_reported
    | `Im_used
    | `Multiple_choices
    | `Moved_permanently
    | `Found
    | `See_other
    | `Not_modified
    | `Use_proxy
    | `Switch_proxy
    | `Temporary_redirect
    | `Permanent_redirect
    | client_error
    | `Internal_server_error
    | `Not_implemented
    | `Bad_gateway
    | `Service_unavailable
    | `Gateway_timeout
    | `Http_version_not_supported
    | `Variant_also_negotiates
    | `Insufficient_storage
    | `Loop_detected
    | `Bandwidth_limit_exceeded
    | `Not_extended
    | `Network_authentication_required
    | `Network_read_timeout_error
    | `Network_connect_timeout_error
    ]

  let code : [< t ] -> int = function
    | `Continue -> 100
    | `Switching_protocols -> 101
    | `Processing -> 102
    | `Checkpoint -> 103
    | `OK -> 200
    | `Created -> 201
    | `Accepted -> 202
    | `Non_authoritative_information -> 203
    | `No_content -> 204
    | `Reset_content -> 205
    | `Partial_content -> 206
    | `Multi_status -> 207
    | `Already_reported -> 208
    | `Im_used -> 226
    | `Multiple_choices -> 300
    | `Moved_permanently -> 301
    | `Found -> 302
    | `See_other -> 303
    | `Not_modified -> 304
    | `Use_proxy -> 305
    | `Switch_proxy -> 306
    | `Temporary_redirect -> 307
    | `Permanent_redirect -> 308
    | `Bad_request -> 400
    | `Unauthorized -> 401
    | `Payment_required -> 402
    | `Forbidden -> 403
    | `Not_found -> 404
    | `Method_not_allowed -> 405
    | `Not_acceptable -> 406
    | `Proxy_authentication_required -> 407
    | `Request_timeout -> 408
    | `Conflict -> 409
    | `Gone -> 410
    | `Length_required -> 411
    | `Precondition_failed -> 412
    | `Request_entity_too_large -> 413
    | `Request_uri_too_long -> 414
    | `Unsupported_media_type -> 415
    | `Requested_range_not_satisfiable -> 416
    | `Expectation_failed -> 417
    | `I_m_a_teapot -> 418
    | `Enhance_your_calm -> 420
    | `Unprocessable_entity -> 422
    | `Locked -> 423
    | `Failed_dependency -> 424
    | `Upgrade_required -> 426
    | `Precondition_required -> 428
    | `Too_many_requests -> 429
    | `Request_header_fields_too_large -> 431
    | `No_response -> 444
    | `Retry_with -> 449
    | `Blocked_by_windows_parental_controls -> 450
    | `Wrong_exchange_server -> 451
    | `Client_closed_request -> 499
    | `Internal_server_error -> 500
    | `Not_implemented -> 501
    | `Bad_gateway -> 502
    | `Service_unavailable -> 503
    | `Gateway_timeout -> 504
    | `Http_version_not_supported -> 505
    | `Variant_also_negotiates -> 506
    | `Insufficient_storage -> 507
    | `Loop_detected -> 508
    | `Bandwidth_limit_exceeded -> 509
    | `Not_extended -> 510
    | `Network_authentication_required -> 511
    | `Network_read_timeout_error -> 598
    | `Network_connect_timeout_error -> 599
    | `Code code -> code
  ;;
end

module Backend = struct
  module type S = sig
    type req
    type resp
    type 'a io

    module Io : Base.Monad.S with type 'a t = 'a io

    type app_builder

    val route : Method.t -> string -> (req -> resp io) -> app_builder
    val param : req -> string -> string
    val query : req -> string -> string list
    val header : req -> string -> string option
    val body_to_string : max_bytes:int -> req -> (string, [ `Too_large ]) Result.t io

    val respond
      :  ?status:Status.t
      -> headers:(string * string) list
      -> body:string
      -> unit
      -> resp io

    val respond_empty : ?status:Status.t -> unit -> resp io
    val respond_string : ?status:Status.t -> string -> resp io
    val respond_html : ?status:Status.t -> string -> resp io
    val respond_json : ?status:Status.t -> ?pretty:bool -> Yojson.Safe.t -> resp io
    val combine : app_builder -> app_builder -> app_builder
    val empty : app_builder
  end
end

module Runtime_error = struct
  type t =
    | Undeclared_response_case of
        { meth : string
        ; path : string
        ; status : int
        ; declared : int list
        }
    | Invalid_response_header of
        { name : string
        ; reason : string
        }

  let to_string = function
    | Undeclared_response_case { meth; path; status; declared } ->
      let declared = declared |> List.map ~f:Int.to_string |> String.concat ~sep:", " in
      "handler returned undeclared response case for status "
      ^ Int.to_string status
      ^ " for "
      ^ meth
      ^ " "
      ^ path
      ^ "; declared: ["
      ^ declared
      ^ "]"
    | Invalid_response_header { name; reason } ->
      "invalid response header " ^ name ^ ": " ^ reason
  ;;
end

exception Runtime_error of Runtime_error.t

module Wire_number = struct
  let digit = function
    | '0' .. '9' -> true
    | _ -> false
  ;;

  let integer value =
    let start =
      if
        (not (String.is_empty value))
        && (Char.equal value.[0] '-' || Char.equal value.[0] '+')
      then
        1
      else
        0
    in
    start < String.length value
    && String.for_all (String.drop_prefix value start) ~f:digit
  ;;

  let number value =
    let length = String.length value in
    let index = ref 0 in
    let consume_digits () =
      let start = !index in
      while !index < length && digit value.[!index] do
        Int.incr index
      done;
      !index - start
    in
    if !index < length && (Char.equal value.[!index] '-' || Char.equal value.[!index] '+')
    then
      Int.incr index;
    let whole = consume_digits () in
    let fraction =
      if !index < length && Char.equal value.[!index] '.' then (
        Int.incr index;
        consume_digits ())
      else
        0
    in
    let mantissa = whole + fraction > 0 in
    let exponent =
      if
        !index < length && (Char.equal value.[!index] 'e' || Char.equal value.[!index] 'E')
      then (
        Int.incr index;
        if
          !index < length
          && (Char.equal value.[!index] '-' || Char.equal value.[!index] '+')
        then
          Int.incr index;
        consume_digits () > 0)
      else
        true
    in
    mantissa && exponent && !index = length
  ;;
end

module Parameter = struct
  module type S = sig
    type t

    val of_string : string -> (t, string) Result.t
    val t_jsonschema : t Json_schema.t
  end

  let v
        (type a)
        ~(schema : a Json_schema.t)
        ?schema_name
        ?tags
        ?description
        ~(of_string : string -> (a, string) Result.t)
        ()
    : (module S with type t = a)
    =
    (module struct
      type t = a

      let of_string = of_string
      let t_jsonschema = Json_schema.with_openapi ?schema_name ?tags ?description schema
    end)
  ;;

  let string ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.string ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(fun value -> Ok value)
      ()
  ;;

  let int ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.integer ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(fun value ->
        match
          if Wire_number.integer value then
            Int.of_string_opt value
          else
            None
        with
        | Some value -> Ok value
        | None -> Error "expected an integer")
      ()
  ;;

  let int64 ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.int64 ~format:`Int64 ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(fun value ->
        try
          if Wire_number.integer value then
            Ok (Int64.of_string value)
          else
            Error "expected a 64-bit integer"
        with
        | _ -> Error "expected a 64-bit integer")
      ()
  ;;

  let float ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.number ~format:`Double ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(fun value ->
        try
          let value =
            if Wire_number.number value then
              Float.of_string value
            else
              failwith "invalid decimal"
          in
          if Stdlib.Float.is_finite value then
            Ok value
          else
            Error "expected a finite number"
        with
        | _ -> Error "expected a number")
      ()
  ;;

  let bool ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.boolean ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(function
        | "true" -> Ok true
        | "false" -> Ok false
        | _ -> Error "expected true or false")
      ()
  ;;
end

module Query = struct
  type encoding =
    [ `Csv
    | `Repeated
    ]

  type object_encoding = Contract.query_object_encoding

  type 'a decoder =
    | Array of encoding * (string list -> ('a, string) Result.t)
    | Object of object_encoding * ((string * string) list -> ('a, string) Result.t)

  type 'a t =
    { schema : 'a Json_schema.t
    ; decoder : 'a decoder
    }

  let v ~encoding ~schema ~of_values () =
    { schema; decoder = Array (encoding, of_values) }
  ;;

  let object_ ~encoding ~schema ~of_fields () =
    { schema; decoder = Object (encoding, of_fields) }
  ;;

  let collection
        (type a)
        encoding
        ?schema_name
        ?description
        (module Item : Parameter.S with type t = a)
    =
    let schema =
      Json_schema.list ~items:Item.t_jsonschema ()
      |> Json_schema.with_openapi ?schema_name ?description
    in
    v
      ~encoding
      ~schema
      ~of_values:(fun values -> List.map values ~f:Item.of_string |> Result.all)
      ()
  ;;

  let csv ?schema_name ?description item = collection `Csv ?schema_name ?description item

  let repeated ?schema_name ?description item =
    collection `Repeated ?schema_name ?description item
  ;;
end

let fresh_declaration_id =
  let next = Stdlib.Atomic.make 0 in
  fun () -> Stdlib.Atomic.fetch_and_add next 1
;;

module Operation = struct
  type t =
    { id : int
    ; operation_id : string
    }

  let v ~operation_id () = { id = fresh_declaration_id (); operation_id }
end

module Json_field = struct
  type ('record, 'field) t = string list

  let root = []
  let compose outer inner = outer @ inner

  module Deriver = struct
    let field key _get = [ key ]
  end
end

module Json_payload = struct
  module type S = sig
    type t

    val t_jsonschema : t Json_schema.t
    val of_yojson : Yojson.Safe.t -> (t, string) Result.t
    val to_yojson : t -> Yojson.Safe.t
  end
end

let json_parameter (type a) (module D : Json_payload.S with type t = a) =
  let of_string value =
    match Yojson.Safe.from_string value with
    | json -> D.of_yojson json
    | exception Yojson.Json_error _ -> Error "invalid JSON parameter"
  in
  let to_string value = Yojson.Safe.to_string (D.to_yojson value) in
  D.t_jsonschema, of_string, to_string
;;

module Header = struct
  module type S = sig
    type t

    val of_string : string -> (t, string) Result.t
    val to_string : t -> string
    val t_jsonschema : t Json_schema.t
  end

  let v
        (type a)
        ~(schema : a Json_schema.t)
        ?schema_name
        ?tags
        ?description
        ~(of_string : string -> (a, string) Result.t)
        ~(to_string : a -> string)
        ()
    : (module S with type t = a)
    =
    (module struct
      type t = a

      let of_string = of_string
      let to_string = to_string
      let t_jsonschema = Json_schema.with_openapi ?schema_name ?tags ?description schema
    end)
  ;;

  let string ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.string ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(fun value -> Ok value)
      ~to_string:Fn.id
      ()
  ;;

  let int ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.integer ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(fun value ->
        match
          if Wire_number.integer value then
            Int.of_string_opt value
          else
            None
        with
        | Some value -> Ok value
        | None -> Error "expected an integer")
      ~to_string:Int.to_string
      ()
  ;;

  let int64 ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.int64 ~format:`Int64 ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(fun value ->
        try
          if Wire_number.integer value then
            Ok (Int64.of_string value)
          else
            Error "expected a 64-bit integer"
        with
        | _ -> Error "expected a 64-bit integer")
      ~to_string:Int64.to_string
      ()
  ;;

  let bool ?schema_name ?tags ?description () =
    v
      ~schema:(Json_schema.boolean ())
      ?schema_name
      ?tags
      ?description
      ~of_string:(function
        | "true" -> Ok true
        | "false" -> Ok false
        | _ -> Error "expected true or false")
      ~to_string:Bool.to_string
      ()
  ;;

  type 'a declaration =
    { id : int
    ; name : string
    ; codec : (module S with type t = 'a)
    ; json : bool
    }

  type _ t =
    | Required : 'a declaration -> 'a t
    | Optional : 'a declaration -> 'a option t

  let declaration ~json name codec = { id = fresh_declaration_id (); name; codec; json }
  let required name codec = Required (declaration ~json:false name codec)
  let optional name codec = Optional (declaration ~json:false name codec)

  let json_declaration name payload =
    let schema, of_string, to_string = json_parameter payload in
    declaration ~json:true name (v ~schema ~of_string ~to_string ())
  ;;

  let required_json name payload = Required (json_declaration name payload)
  let optional_json name payload = Optional (json_declaration name payload)

  let name : type a. a t -> string = function
    | Required { name; _ } | Optional { name; _ } -> name
  ;;

  let id : type a. a t -> int = function
    | Required { id; _ } | Optional { id; _ } -> id
  ;;

  let json : type a. a t -> bool = function
    | Required { json; _ } | Optional { json; _ } -> json
  ;;
end

module Request_payload = struct
  module type S = sig
    type t

    val t_jsonschema : t Json_schema.t
    val of_yojson : Yojson.Safe.t -> (t, string) Result.t
  end
end

module Response_payload = struct
  module type S = sig
    type t

    val t_jsonschema : t Json_schema.t
    val to_yojson : t -> Yojson.Safe.t
  end
end

module Decode_error = struct
  type t =
    | Invalid_parameter of
        { source : [ `Path | `Query | `Header ]
        ; name : string
        ; value : string
        ; error : string
        }
    | Missing_parameter of
        { source : [ `Path | `Query | `Header ]
        ; name : string
        }
    | Duplicate_parameter of
        { source : [ `Query ]
        ; name : string
        }
    | Invalid_json of { error : string }
    | Invalid_body of { error : string }
    | Unsupported_media_type of
        { expected : string list
        ; actual : string option
        }
    | Body_too_large of { max_bytes : int }
end

module Default_decode_error_payload = struct
  type t =
    { code : string
    ; message : string
    }
  [@@deriving to_yojson]

  let schema =
    (* The safe schema DSL has no fixed-property object constructor. Keep this
       schema aligned with the decoder-error record above. *)
    Json_schema.Unsafe.of_yojson
      (`Assoc
          [ "type", `String "object"
          ; ( "properties"
            , `Assoc
                [ "message", `Assoc [ "type", `String "string" ]
                ; "code", `Assoc [ "type", `String "string" ]
                ] )
          ; "required", `List [ `String "message"; `String "code" ]
          ; "additionalProperties", `Bool false
          ])
  ;;

  let t_jsonschema : t Json_schema.t =
    Json_schema.with_openapi
      ~schema_name:"TypedEndpointDecodeError"
      ~description:"A request rejected before the endpoint handler runs"
      schema
  ;;

  let source = function
    | `Path -> "path"
    | `Query -> "query"
    | `Header -> "header"
  ;;

  let of_decode_error : Decode_error.t -> t = function
    | Invalid_parameter { source = parameter_source; name; _ } ->
      { code = "invalid_parameter"
      ; message = "invalid " ^ source parameter_source ^ " parameter " ^ name
      }
    | Missing_parameter { source = parameter_source; name } ->
      { code = "missing_parameter"
      ; message = "missing " ^ source parameter_source ^ " parameter " ^ name
      }
    | Duplicate_parameter { source = parameter_source; name } ->
      { code = "duplicate_parameter"
      ; message = "duplicate " ^ source parameter_source ^ " parameter " ^ name
      }
    | Invalid_json _ ->
      { code = "invalid_json"; message = "request body is not valid JSON" }
    | Invalid_body _ ->
      { code = "invalid_body"
      ; message = "request body does not match the declared schema"
      }
    | Unsupported_media_type _ ->
      { code = "unsupported_media_type"
      ; message = "request content type is not supported"
      }
    | Body_too_large { max_bytes } ->
      { code = "body_too_large"
      ; message = "request body exceeds " ^ Int.to_string max_bytes ^ " bytes"
      }
  ;;
end

let default_json_content_type = "application/json"
let default_text_content_type = "text/plain"
let default_binary_content_type = "application/octet-stream"

module Decoder = struct
  module type S = sig
    type t

    val content_type : string
    val schema : t Json_schema.t
    val decode : string -> (t, string) Result.t
  end

  type 'a t =
    { contract : Contract.decoder
    ; metadata : Documentation.t
    ; decode : string -> ('a, Decode_error.t) Result.t
    }

  let invalid_body error = Decode_error.Invalid_body { error }

  let custom (type a) (module D : S with type t = a) =
    { contract =
        { schema = contract_schema D.schema
        ; media_types = [ String.lowercase D.content_type ]
        ; json = false
        }
    ; metadata = documentation_of_schema D.schema
    ; decode = (fun body -> Result.map_error (D.decode body) ~f:invalid_body)
    }
  ;;

  let json
        (type a)
        ?(media_types = [ default_json_content_type ])
        (module D : Request_payload.S with type t = a)
    =
    let decode body =
      match Yojson.Safe.from_string body with
      | exception Yojson.Json_error error -> Error (Decode_error.Invalid_json { error })
      | json -> Result.map_error (D.of_yojson json) ~f:invalid_body
    in
    { contract =
        { schema = contract_schema D.t_jsonschema
        ; media_types = List.map media_types ~f:String.lowercase
        ; json = true
        }
    ; metadata = documentation_of_schema D.t_jsonschema
    ; decode
    }
  ;;

  let map decoder ~f =
    { decoder with decode = (fun body -> Result.map (decoder.decode body) ~f) }
  ;;
end

module Encoder = struct
  module type S = sig
    type t

    val content_type : string
    val schema : t Json_schema.t
    val encode : t -> string
  end

  type 'a t =
    { content : Contract.response_content
    ; metadata : Documentation.t
    ; encode : 'a -> string
    }

  let structured
        (type a)
        ~json
        ~content_type
        ~(schema : a Json_schema.t)
        ~(encode : a -> string)
    =
    { content =
        Structured
          { content_type = String.lowercase content_type
          ; schemas = [ contract_schema schema ]
          ; json
          }
    ; metadata = documentation_of_schema schema
    ; encode
    }
  ;;

  let custom (type a) (module E : S with type t = a) =
    structured ~json:false ~content_type:E.content_type ~schema:E.schema ~encode:E.encode
  ;;

  let json
        (type a)
        ?(content_type = default_json_content_type)
        (module E : Response_payload.S with type t = a)
    =
    structured ~json:true ~content_type ~schema:E.t_jsonschema ~encode:(fun value ->
      E.to_yojson value |> Yojson.Safe.to_string)
  ;;

  let text ?(content_type = default_text_content_type) ~encode () =
    { content = Text (String.lowercase content_type)
    ; metadata = Documentation.v ~description:"" ()
    ; encode
    }
  ;;

  let binary ?(content_type = default_binary_content_type) ~encode () =
    { content = Binary (String.lowercase content_type)
    ; metadata = Documentation.v ~description:"" ()
    ; encode
    }
  ;;

  let offer encoder : Accept.offer =
    match encoder.content with
    | Text media_type -> { media_type; utf8 = true }
    | Binary media_type | Structured { content_type = media_type; _ } ->
      { media_type; utf8 = false }
  ;;

  let content_type encoder =
    let { Accept.media_type; utf8 } = offer encoder in
    if utf8 then
      media_type ^ "; charset=utf-8"
    else
      media_type
  ;;
end

module Make (B : Backend.S) = struct
  module Io = B.Io
  open Io.Let_syntax

  type 'a scalar_codec =
    { id : int
    ; decoder : (module Parameter.S with type t = 'a)
    ; json : bool
    ; to_string : ('a -> string) option
    }

  type 'a query_codec =
    | Scalar_query of 'a scalar_codec
    | Typed_query of int * 'a Query.t * ('a -> string list) option

  type (_, _) argument =
    | Scalar_argument : string * 'a scalar_codec -> ('a, [ `Scalar ]) argument
    | Query_argument :
        string * int * 'a Query.t * ('a -> string list) option
        -> ('a, [ `Query ]) argument

  let arg name decoder =
    Scalar_argument
      (name, { id = fresh_declaration_id (); decoder; json = false; to_string = None })
  ;;

  let arg_with_encoder ~to_string name decoder =
    Scalar_argument
      ( name
      , { id = fresh_declaration_id ()
        ; decoder
        ; json = false
        ; to_string = Some to_string
        } )
  ;;

  let json_arg name payload =
    let schema, of_string, to_string = json_parameter payload in
    let decoder = Parameter.v ~schema ~of_string () in
    Scalar_argument
      ( name
      , { id = fresh_declaration_id (); decoder; json = true; to_string = Some to_string }
      )
  ;;

  let query_arg name codec = Query_argument (name, fresh_declaration_id (), codec, None)

  let query_arg_with_encoder ~to_values name codec =
    Query_argument (name, fresh_declaration_id (), codec, Some to_values)
  ;;

  let query_argument : type a kind. (a, kind) argument -> string * a query_codec =
    function
    | Scalar_argument (name, codec) -> name, Scalar_query codec
    | Query_argument (name, id, codec, to_values) ->
      name, Typed_query (id, codec, to_values)
  ;;

  type wire_value =
    | Absent
    | Scalar of string
    | Collection of string list
    | Fields of (string * string) list

  type parameter_key =
    { id : int
    ; name : string
    ; location : [ `Path | `Query ]
    ; required : bool
    }

  let equal_parameter left right =
    left.id = right.id
    && String.equal left.name right.name
    && Poly.equal left.location right.location
    && Bool.equal left.required right.required
  ;;

  type 'a relation_parameter =
    { key : parameter_key
    ; encode : 'a -> wire_value option
    }

  type source =
    | From_request of parameter_key
    | From_body of string list
    | From_header of int * string
    | Constant of Yojson.Safe.t

  type binding =
    { target : parameter_key
    ; source : source
    ; require_source : bool
    }

  type relation_spec =
    { id : int
    ; name : string
    ; operation : Operation.t
    ; bindings : binding list
    ; lifted_headers : int list
    }

  type 'response relation = relation_spec

  type route_parameter =
    { key : parameter_key
    ; encoding : Contract.parameter_encoding option
    ; read : B.req -> (wire_value, string) Result.t
    ; prepare : wire_value -> (unit, string) Result.t
    }

  type destination =
    { operation : Operation.t option
    ; meth : Method.t
    ; path : string
    ; params : route_parameter list
    }

  type relation_scope =
    { request : B.req
    ; params : route_parameter list
    ; catalogue : destination list
    ; cases : int list
    }

  module Response = struct
    type _ payload =
      | Json : string * (module Response_payload.S with type t = 'a) -> 'a payload
      | Encoded : 'a Encoder.t -> 'a payload
      | Negotiated : 'a Encoder.t list -> 'a payload
      | Empty : unit payload

    type _ t =
      | Payload :
          { payload : 'a payload
          ; metadata : Documentation.t
          }
          -> 'a t
      | With_header : 'header Header.t * 'body t -> ('header * 'body) t
      | With_link : string * Openapi.Link.t * 'a t -> 'a t
      | With_relation : 'a relation * 'a t -> 'a t

    let json
          (type a)
          ?(content_type = default_json_content_type)
          ?description
          (module P : Response_payload.S with type t = a)
      : a t
      =
      let metadata = documentation_of_schema P.t_jsonschema in
      let metadata =
        { metadata with
          description = Option.value description ~default:metadata.description
        }
      in
      Payload { payload = Json (String.lowercase content_type, (module P)); metadata }
    ;;

    let encoded ?description (encoder : _ Encoder.t) payload =
      let metadata = encoder.metadata in
      let description = Option.value description ~default:metadata.description in
      Payload { payload; metadata = { metadata with description } }
    ;;

    let fixed ?description encoder = encoded ?description encoder (Encoded encoder)
    let custom ?description codec = fixed ?description (Encoder.custom codec)

    let negotiate ?description ~default others =
      encoded ?description default (Negotiated (default :: others))
    ;;

    let text ?content_type ?description () =
      fixed ?description (Encoder.text ?content_type ~encode:Fn.id ())
    ;;

    let binary ?content_type ?description () =
      fixed ?description (Encoder.binary ?content_type ~encode:Fn.id ())
    ;;

    let rec offers : type a. a t -> Accept.offer list option = function
      | With_header (_, response) -> offers response
      | With_link (_, _, response) | With_relation (_, response) -> offers response
      | Payload { payload = Negotiated encoders; _ } ->
        Some (List.map encoders ~f:Encoder.offer)
      | Payload _ -> None
    ;;

    let empty ?(description = "") () : unit t =
      Payload { payload = Empty; metadata = Documentation.v ~description () }
    ;;

    let with_link ~name link response = With_link (name, link, response)
    let with_header header response = With_header (header, response)
    let with_relation relation response = With_relation (relation, response)

    type (+'status, 'a) case_data =
      { id : int
      ; status : 'status
      ; response : 'a t
      }
      constraint 'status = [< Status.t ]

    type declared_case = Declared_case : ([< Status.t ], 'a) case_data -> declared_case

    type declarations =
      | One_case of declared_case
      | Both_cases of declarations * declarations

    type reply =
      | Reply : ([< Status.t ], 'a) case_data * 'a -> reply
      | Decode_error_reply of Decode_error.t

    type (+'status, 'a) case =
      { data : ('status, 'a) case_data
      ; make_reply : 'a -> reply
      }
      constraint 'status = [< Status.t ]

    type ('handler, 'terminal) cases =
      { declarations : declarations
      ; apply : 'handler -> 'terminal
      }

    let case status response =
      let data = { id = fresh_declaration_id (); status; response } in
      let responder = { data; make_reply = (fun value -> Reply (data, value)) } in
      { declarations = One_case (Declared_case data)
      ; apply = (fun handler -> handler responder)
      }
    ;;

    let combine
          (type handler middle terminal)
          (left : (handler, middle) cases)
          (right : (middle, terminal) cases)
      : (handler, terminal) cases
      =
      { declarations = Both_cases (left.declarations, right.declarations)
      ; apply = (fun handler -> right.apply (left.apply handler))
      }
    ;;
  end

  let case = Response.case

  type reply = Response.reply
  type ('handler, 'terminal) responses = ('handler, 'terminal) Response.cases
  type response_cases = Response.declarations

  module Request_body = struct
    type error = Decode_error.t

    type 'a t =
      { load : unit -> ('a, error) Result.t B.io
      ; mutable cached : ('a, error) Result.t B.io option
      }

    let create load = { load; cached = None }

    let read body =
      match body.cached with
      | Some result -> result
      | None ->
        let result = body.load () in
        body.cached <- Some result;
        result
    ;;

    let reject error = Io.return (Response.Decode_error_reply error)
    let to_decode_error error = error
  end

  module Request = struct
    let default_max_body_bytes = 1_048_576

    type _ spec =
      | Empty : unit spec
      | Decoded :
          { decoders : 'a Decoder.t list
          ; metadata : Documentation.t
          ; max_body_bytes : int
          }
          -> 'a Request_body.t spec
      | Text :
          { metadata : Documentation.t
          ; max_body_bytes : int
          ; content_type : string
          }
          -> string Request_body.t spec
      | Binary :
          { metadata : Documentation.t
          ; max_body_bytes : int
          ; content_type : string
          }
          -> string Request_body.t spec

    type 'a t = app_limit:int option -> 'a spec

    let body_limit ~app_limit ~max_body_bytes =
      match app_limit, max_body_bytes with
      | None, None -> default_max_body_bytes
      | Some limit, None | None, Some limit -> limit
      | Some app, Some endpoint -> Int.min app endpoint
    ;;

    let empty ~app_limit:_ = Empty

    let one_of ?max_body_bytes (first : _ Decoder.t) others ~app_limit =
      Decoded
        { decoders = first :: others
        ; metadata = first.metadata
        ; max_body_bytes = body_limit ~app_limit ~max_body_bytes
        }
    ;;

    let custom ?max_body_bytes codec = one_of ?max_body_bytes (Decoder.custom codec) []

    let json ?max_body_bytes ?media_types codec =
      (* Preserve the original set semantics of Request.json. *)
      let media_types =
        Option.map media_types ~f:(fun types ->
          List.dedup_and_sort (List.map types ~f:String.lowercase) ~compare:String.compare)
      in
      one_of ?max_body_bytes (Decoder.json ?media_types codec) []
    ;;

    let text
          ?max_body_bytes
          ?(content_type = default_text_content_type)
          ?(description = "")
          ()
          ~app_limit
      : string Request_body.t spec
      =
      Text
        { metadata = Documentation.v ~description ()
        ; max_body_bytes = body_limit ~app_limit ~max_body_bytes
        ; content_type = String.lowercase content_type
        }
    ;;

    let binary
          ?max_body_bytes
          ?(content_type = default_binary_content_type)
          ?(description = "")
          ()
          ~app_limit
      : string Request_body.t spec
      =
      Binary
        { metadata = Documentation.v ~description ()
        ; max_body_bytes = body_limit ~app_limit ~max_body_bytes
        ; content_type = String.lowercase content_type
        }
    ;;
  end

  let ( <|> ) = Response.combine
  let respond case value = Io.return (case.Response.make_reply value)

  module Context = struct
    type rejection =
      | Rejected :
          { status : Status.client_error
          ; response : 'error Response.t
          ; error : 'error
          }
          -> rejection

    type declared_response =
      | Declared_response :
          { status : Status.client_error
          ; response : 'error Response.t
          }
          -> declared_response

    type 'a t =
      { resolve : relation_scope -> ('a, rejection) Result.t B.io
      ; responses : declared_response list
      ; security : Security.requirement list
      }

    let request =
      { resolve = (fun scope -> return (Ok scope.request))
      ; responses = []
      ; security = []
      }
    ;;

    let return value =
      { resolve = (fun _request -> Io.return (Ok value)); responses = []; security = [] }
    ;;

    let map context ~f =
      { context with
        resolve =
          (fun request ->
            let%map result = context.resolve request in
            Result.map result ~f)
      }
    ;;

    let both left right =
      let resolve request =
        let%bind left_result = left.resolve request in
        match left_result with
        | Error rejection -> Io.return (Error rejection)
        | Ok left_value ->
          let%map right_result = right.resolve request in
          Result.map right_result ~f:(fun right_value -> left_value, right_value)
      in
      { resolve
      ; responses = left.responses @ right.responses
      ; security = Security.combine_alternatives left.security right.security
      }
    ;;

    let map2 left right ~f = map (both left right) ~f:(fun (left, right) -> f left right)

    module Applicative = Base.Applicative.Make_using_map2 (struct
        type nonrec 'a t = 'a t

        let return = return
        let map2 = map2
        let map = `Custom map
      end)

    include Applicative

    module Let_syntax = struct
      let return = return
      let ( >>| ) = ( >>| )
      let ( <*> ) = ( <*> )
      let ( *> ) = ( *> )
      let ( <* ) = ( <* )

      module Let_syntax = struct
        let return = return
        let map = map
        let both = both

        module Open_on_rhs = struct end
      end
    end
  end

  module Dependency = struct
    let value = Context.return

    let of_request resolve =
      { Context.resolve =
          (fun request ->
            let%map dependency = resolve request.request in
            Ok dependency)
      ; responses = []
      ; security = []
      }
    ;;
  end

  module Guard = struct
    let v ?(security = []) ~status ~response ~check () =
      let resolve request =
        let%map result = check request.request in
        Result.map_error result ~f:(fun error ->
          Context.Rejected { status; response; error })
      in
      { Context.resolve
      ; responses = [ Context.Declared_response { status; response } ]
      ; security
      }
    ;;

    let authenticate = v
  end

  module Decode_error_response = struct
    type case =
      | Case :
          { response : 'a Response.t
          ; map : Decode_error.t -> 'a
          }
          -> case

    type t =
      { select : Status.client_error -> case
      ; description : Status.client_error -> string option
      }

    let case ~response ~map = Case { response; map }

    let by_status ~bad_request ~request_entity_too_large ~unsupported_media_type =
      let select = function
        | `Request_entity_too_large -> request_entity_too_large
        | `Unsupported_media_type -> unsupported_media_type
        | _ -> bad_request
      in
      { select; description = (fun _ -> None) }
    ;;

    let json ~payload ~map =
      let response_case = case ~response:(Response.json payload) ~map in
      { select = (fun _ -> response_case); description = (fun _ -> None) }
    ;;

    let with_description description policy = { policy with description }

    let default_case =
      case
        ~response:(Response.json (module Default_decode_error_payload))
        ~map:Default_decode_error_payload.of_decode_error
    ;;

    let default = { select = (fun _ -> default_case); description = (fun _ -> None) }
  end

  let query_schema : type a. a query_codec -> a Json_schema.t = function
    | Scalar_query { decoder = (module P); _ } -> P.t_jsonschema
    | Typed_query (_, query, _) -> query.schema
  ;;

  let parameter_encoding : type a. a query_codec -> Contract.parameter_encoding option =
    function
    | Scalar_query codec ->
      if codec.json then
        Some `Json
      else
        None
    | Typed_query (_, query, _) ->
      Some
        (match query.decoder with
         | Array (encoding, _) -> (encoding :> Contract.parameter_encoding)
         | Object (encoding, _) -> `Object encoding)
  ;;

  let query_shape ~name codec req =
    let open Result.Let_syntax in
    let duplicate = Decode_error.Duplicate_parameter { source = `Query; name } in
    match parameter_encoding codec with
    | Some (`Object ((`Exploded _ | `Deep_object _) as encoding)) ->
      let%map fields =
        Contract.query_members name encoding
        |> List.map ~f:(fun (key, wire) ->
          match B.query req wire with
          | [] -> Ok None
          | [ value ] -> Ok (Some (key, value))
          | _ -> Error duplicate)
        |> Result.all
      in
      (match List.filter_opt fields with
       | [] -> Absent
       | fields -> Fields fields)
    | encoding ->
      (match encoding, B.query req name with
       | _, [] -> Ok Absent
       | (None | Some `Json), [ value ] -> Ok (Scalar value)
       | Some `Repeated, values -> Ok (Collection values)
       | Some `Csv, [ value ] -> Ok (Collection (String.split value ~on:','))
       | Some (`Object `Form), [ value ] ->
         let rec pairs acc = function
           | [] -> Ok (Fields (List.rev acc))
           | key :: data :: rest -> pairs ((key, data) :: acc) rest
           | [ _ ] ->
             Error
               (Decode_error.Invalid_parameter
                  { source = `Query; name; value; error = "expected key-value pairs" })
         in
         pairs [] (String.split value ~on:',')
       | _ -> Error duplicate)
  ;;

  let decode_query : type a. a query_codec -> wire_value -> (a option, string) Result.t =
    fun codec value ->
    match codec, value with
    | _, Absent -> Ok None
    | Scalar_query { decoder = (module P); _ }, Scalar value ->
      Result.map (P.of_string value) ~f:Option.some
    | Typed_query (_, query, _), wire ->
      let open Result.Let_syntax in
      let%map decoded =
        match query.decoder, wire with
        | Array (_, of_values), Collection values -> of_values values
        | Object (_, of_fields), Fields fields ->
          if List.contains_dup (List.map fields ~f:fst) ~compare:String.compare then
            Error "duplicate object property"
          else
            of_fields fields
        | _ -> Error "incompatible query representation"
      in
      Some decoded
    | _ -> Error "incompatible query representation"
  ;;

  let field_parts fields = List.concat_map fields ~f:(fun (k, v) -> [ k; v ])

  let parse_query ~name codec req =
    let open Result.Let_syntax in
    let%bind wire = query_shape ~name codec req in
    decode_query codec wire
    |> Result.map_error ~f:(fun error ->
      let value =
        match wire with
        | Scalar value -> value
        | Fields fields -> String.concat ~sep:"," (field_parts fields)
        | Collection (first :: _ as values) ->
          (match parameter_encoding codec with
           | Some `Csv -> String.concat ~sep:"," values
           | _ -> first)
        | Absent | Collection [] -> ""
      in
      Decode_error.Invalid_parameter { source = `Query; name; value; error })
  ;;

  let path_key name (codec : _ scalar_codec) =
    { id = codec.id; name; location = `Path; required = true }
  ;;

  let query_key name ~required (type a) (codec : a query_codec) =
    let id =
      match codec with
      | Scalar_query codec -> codec.id
      | Typed_query (id, _, _) -> id
    in
    { id; name; location = `Query; required }
  ;;

  let encode_scalar (codec : _ scalar_codec) =
    Option.map codec.to_string ~f:(fun encode value -> Scalar (encode value))
  ;;

  let encode_query : type a. a query_codec -> (a -> wire_value) option = function
    | Scalar_query codec -> encode_scalar codec
    | Typed_query (_, _, encode) ->
      Option.map encode ~f:(fun encode value -> Collection (encode value))
  ;;

  type (_, _) path =
    | End : ('f, 'f) path
    | Static : string * ('h, 'f) path -> ('h, 'f) path
    | Param : string * 'p scalar_codec * ('h, 'f) path -> ('p -> 'h, 'f) path
    | Query : string * 'q query_codec * ('h, 'f) path -> ('q option -> 'h, 'f) path
    | QueryReq : string * 'q query_codec * ('h, 'f) path -> ('q -> 'h, 'f) path
    | Request_header : 'header Header.t * ('h, 'f) path -> ('header -> 'h, 'f) path

  let absent_parameter key =
    if key.required then
      Error "required parameter has no value"
    else
      Ok ()
  ;;

  let rec route_parameters : type h f. (h, f) path -> route_parameter list = function
    | End -> []
    | Static (_, rest) -> route_parameters rest
    | Request_header (_, rest) -> route_parameters rest
    | Param (name, codec, rest) ->
      let key = path_key name codec in
      let (module P) = codec.decoder in
      let prepare = function
        | Scalar value -> Result.map (P.of_string value) ~f:ignore
        | Absent -> absent_parameter key
        | Collection _ | Fields _ -> Error "expected a scalar path value"
      in
      let read req = Ok (Scalar (B.param req name)) in
      { key; encoding = None; read; prepare } :: route_parameters rest
    | Query (name, codec, rest) ->
      route_query name ~required:false codec :: route_parameters rest
    | QueryReq (name, codec, rest) ->
      route_query name ~required:true codec :: route_parameters rest

  and route_query : type a. string -> required:bool -> a query_codec -> route_parameter =
    fun name ~required codec ->
    let key = query_key name ~required codec in
    let prepare = function
      | Absent -> absent_parameter key
      | value -> Result.map (decode_query codec value) ~f:ignore
    in
    let read req =
      query_shape ~name codec req
      |> Result.map_error ~f:(fun _ -> "invalid query representation")
    in
    { key; encoding = parameter_encoding codec; read; prepare }
  ;;

  let path_to_string : type h f. (h, f) path -> string =
    fun p ->
    let rec collect : type h f. (h, f) path -> string list -> string list =
      fun p acc ->
      match p with
      | End -> acc
      | Static (seg, rest) -> collect rest (seg :: acc)
      | Param (name, _, rest) -> collect rest ((":" ^ name) :: acc)
      | Query (_, _, rest) -> collect rest acc
      | QueryReq (_, _, rest) -> collect rest acc
      | Request_header (_, rest) -> collect rest acc
    in
    let segments = List.rev (collect p []) in
    match segments with
    | [] -> "/"
    | _ -> "/" ^ String.concat ~sep:"/" segments
  ;;

  let metadata_of_opts ?summary ?tags ?deprecated ?operation_id ?description ()
    : Operation_metadata.t option
    =
    match description, summary, tags, deprecated, operation_id with
    | None, None, None, None, None -> None
    | _ ->
      let description = Option.value description ~default:"" in
      let tags = Option.value tags ~default:[] in
      let deprecated = Option.value deprecated ~default:false in
      Some (Operation_metadata.v ?summary ~tags ~deprecated ?operation_id ~description ())
  ;;

  let meth_to_string : Method.t -> string = function
    | `GET -> "get"
    | `POST -> "post"
    | `HEAD -> "head"
    | `DELETE -> "delete"
    | `PATCH -> "patch"
    | `PUT -> "put"
    | `OPTIONS -> "options"
    | `TRACE -> "trace"
    | `CONNECT -> "connect"
    | `Other method_ -> String.uppercase method_
  ;;

  (* Even partial application may run user code. Decode in declaration order
     and defer all applications until the request passes negotiation. *)
  let rec decode_path
    : type h f. (h, f) path -> B.req -> (h -> f, Decode_error.t) Result.t
    =
    fun pattern req0 ->
    let open Result.Let_syntax in
    let with_argument value rest =
      let%map apply_rest = decode_path rest req0 in
      fun handler -> apply_rest (handler value)
    in
    match pattern with
    | End -> Ok Fn.id
    | Static (_seg, rest) -> decode_path rest req0
    | Param (name, { decoder = (module P); _ }, rest) ->
      let raw = B.param req0 name in
      (match P.of_string raw with
       | Error error ->
         Error
           (Decode_error.Invalid_parameter { source = `Path; name; value = raw; error })
       | Ok value -> with_argument value rest)
    | Query (name, codec, rest) ->
      let%bind value = parse_query ~name codec req0 in
      with_argument value rest
    | QueryReq (name, codec, rest) ->
      let%bind value = parse_query ~name codec req0 in
      (match value with
       | None -> Error (Decode_error.Missing_parameter { source = `Query; name })
       | Some value -> with_argument value rest)
    | Request_header (header, rest) ->
      let name = Header.name header in
      (match header with
       | Header.Required { codec = (module H); _ } ->
         (match B.header req0 name with
          | None -> Error (Decode_error.Missing_parameter { source = `Header; name })
          | Some raw ->
            (match H.of_string raw with
             | Error error ->
               Error
                 (Decode_error.Invalid_parameter
                    { source = `Header; name; value = raw; error })
             | Ok value -> with_argument value rest))
       | Header.Optional { codec = (module H); _ } ->
         (match B.header req0 name with
          | None -> with_argument None rest
          | Some raw ->
            (match H.of_string raw with
             | Error error ->
               Error
                 (Decode_error.Invalid_parameter
                    { source = `Header; name; value = raw; error })
             | Ok value -> with_argument (Some value) rest)))
  ;;

  let media_type request =
    B.header request "content-type"
    |> Option.map ~f:(fun value ->
      value
      |> String.lsplit2 ~on:';'
      |> Option.value_map ~default:value ~f:fst
      |> String.strip
      |> String.lowercase)
  ;;

  let string_request_body req0 ~max_body_bytes ~content_type =
    Request_body.create (fun () ->
      let actual = media_type req0 in
      if not (Option.value_map actual ~default:false ~f:(String.equal content_type)) then
        return
          (Error
             (Decode_error.Unsupported_media_type { expected = [ content_type ]; actual }))
      else (
        let%map body = B.body_to_string ~max_bytes:max_body_bytes req0 in
        Result.map_error body ~f:(fun `Too_large ->
          Decode_error.Body_too_large { max_bytes = max_body_bytes })))
  ;;

  let request_argument : type req. req Request.spec -> B.req -> req =
    fun spec req0 ->
    match spec with
    | Request.Empty -> ()
    | Request.Text { max_body_bytes; content_type; _ } ->
      string_request_body req0 ~max_body_bytes ~content_type
    | Request.Binary { max_body_bytes; content_type; _ } ->
      string_request_body req0 ~max_body_bytes ~content_type
    | Request.Decoded { decoders; max_body_bytes; _ } ->
      Request_body.create (fun () ->
        let actual = media_type req0 in
        let decoder =
          Option.bind actual ~f:(fun media_type ->
            List.find decoders ~f:(fun d ->
              List.mem d.contract.media_types media_type ~equal:String.equal))
        in
        match decoder with
        | None ->
          let expected = List.concat_map decoders ~f:(fun d -> d.contract.media_types) in
          return (Error (Decode_error.Unsupported_media_type { expected; actual }))
        | Some decoder ->
          let%map body = B.body_to_string ~max_bytes:max_body_bytes req0 in
          (match body with
           | Error `Too_large ->
             Error (Decode_error.Body_too_large { max_bytes = max_body_bytes })
           | Ok body -> decoder.decode body))
  ;;

  let validate_response_header name value =
    let reason =
      if String.mem value '\r' || String.mem value '\n' then
        Some "value contains a carriage return or line feed"
      else if
        String.exists value ~f:(fun char ->
          let code = Char.to_int char in
          (code < 0x20 && not (Char.equal char '\t')) || code = 0x7f)
      then
        Some "value contains a forbidden control character"
      else
        None
    in
    match reason with
    | Some reason -> raise (Runtime_error (Invalid_response_header { name; reason }))
    | None -> name, value
  ;;

  let encode_response_header : type a. a Header.t -> a -> (string * string) option =
    fun header value ->
    match header with
    | Header.Required { name; codec = (module H); _ } ->
      Some (validate_response_header name (H.to_string value))
    | Header.Optional { name; codec = (module H); _ } ->
      Option.map value ~f:(fun value -> validate_response_header name (H.to_string value))
  ;;

  let respond_ok_with_status
    : type a.
      headers:(string * string) list
      -> ?selected:string
      -> status:Status.t
      -> a Response.t
      -> a
      -> B.resp B.io
    =
    fun ~headers ?selected ~status spec value ->
    let rec render : type a. (string * string) list -> a Response.t -> a -> B.resp B.io =
      fun headers spec value ->
      match spec with
      | Response.With_link (_, _, response) | Response.With_relation (_, response) ->
        render headers response value
      | Response.With_header (header, response) ->
        let header = encode_response_header header (fst value) in
        let headers = Option.to_list header @ headers in
        render headers response (snd value)
      | Response.Payload { payload; _ } ->
        let send content_type body =
          B.respond ~status ~headers:(("content-type", content_type) :: headers) ~body ()
        in
        (match payload with
         | Response.Empty -> B.respond ~status ~headers ~body:"" ()
         | Response.Encoded encoder ->
           send (Encoder.content_type encoder) (encoder.encode value)
         | Response.Negotiated encoders ->
           (* Compilation permits exactly one negotiated case. The selection
              was made from its encoders before this request's handler ran. *)
           let media_type = Option.value_exn selected in
           let encoder =
             List.find_exn encoders ~f:(fun encoder ->
               String.equal (Encoder.offer encoder).media_type media_type)
           in
           send (Encoder.content_type encoder) (encoder.encode value)
         | Response.Json (content_type, (module P)) ->
           send content_type (P.to_yojson value |> Yojson.Safe.to_string))
    in
    render headers spec value
  ;;

  let status_of_decode_error : Decode_error.t -> Status.client_error = function
    | Invalid_parameter _
    | Missing_parameter _
    | Duplicate_parameter _
    | Invalid_json _
    | Invalid_body _ -> `Bad_request
    | Unsupported_media_type _ -> `Unsupported_media_type
    | Body_too_large _ -> `Request_entity_too_large
  ;;

  let render_decode_error_response ~headers (policy : Decode_error_response.t) error =
    let status = status_of_decode_error error in
    let (Decode_error_response.Case selected) = policy.select status in
    respond_ok_with_status
      ~headers
      ~status:(status :> Status.t)
      selected.response
      (selected.map error)
  ;;

  type ('h, 'terminal, 'context, 'req) builder =
    { meth : Method.t
    ; pattern : ('h, 'terminal) path
    ; invoke : 'terminal -> 'context -> 'req -> reply B.io
    ; context : 'context Context.t
    ; request : 'req Request.spec
    ; responses : response_cases
    ; metadata : Operation_metadata.t option
    ; decode_error : Decode_error_response.t option
    }

  let mk
        (type h terminal context req)
        (meth : Method.t)
        ?summary
        ?tags
        ?deprecated
        ?operation_id
        ?description
        ?decode_error
        ~(invoke : terminal -> context -> req -> reply B.io)
        ~(context : context Context.t)
        ~(request : req Request.spec)
        ~(path : (h, terminal) path)
        ~(responses : response_cases)
        ()
    : (h, terminal, context, req) builder
    =
    { meth
    ; pattern = path
    ; invoke
    ; context
    ; request
    ; responses
    ; metadata = metadata_of_opts ?summary ?tags ?deprecated ?operation_id ?description ()
    ; decode_error
    }
  ;;

  let rec response_case_list = function
    | Response.One_case declared -> [ declared ]
    | Response.Both_cases (left, right) ->
      response_case_list left @ response_case_list right
  ;;

  let render_reply b ~headers ~selected ~decode_error_policy = function
    | Response.Decode_error_reply error ->
      render_decode_error_response ~headers decode_error_policy error
    | Response.Reply (returned, value) ->
      let declared = response_case_list b.responses in
      let declared_ids, declared_statuses =
        List.fold_right declared ~init:([], []) ~f:(fun declared (ids, statuses) ->
          match declared with
          | Response.Declared_case data ->
            data.id :: ids, Status.code data.status :: statuses)
      in
      let status = Status.code returned.status in
      (match
         Runtime.ensure_declared_case
           ~meth:(meth_to_string b.meth)
           ~path:(path_to_string b.pattern)
           ~case_id:returned.id
           ~declared_case_ids:declared_ids
           ~status
           ~declared:declared_statuses
       with
       | Ok () -> ()
       | Error { Runtime.meth; path; status; declared } ->
         raise (Runtime_error (Undeclared_response_case { meth; path; status; declared })));
      respond_ok_with_status
        ~headers
        ?selected
        ~status:(returned.status :> Status.t)
        returned.response
        value
  ;;

  let render_context_rejection ~headers (Context.Rejected { status; response; error })
    : B.resp B.io
    =
    let status = (status :> Status.t) in
    respond_ok_with_status ~headers ~status response error
  ;;

  let parameter_name key =
    (match key.location with
     | `Path -> "path."
     | `Query -> "query.")
    ^ key.name
  ;;

  let openapi_relation relation =
    let parameters =
      List.map relation.bindings ~f:(fun { target; source; _ } ->
        let value : Openapi.Link.value =
          match source with
          | From_request { location = `Path; name; _ } -> Request_path name
          | From_request { location = `Query; name; _ } -> Request_query name
          | From_body tokens -> Response_body tokens
          | From_header (_, name) -> Response_header name
          | Constant json -> Literal json
        in
        parameter_name target, value)
    in
    Openapi.Link.v ~operation_id:relation.operation.operation_id ~parameters ()
  ;;

  let response_relations response =
    let rec loop : type a. bool -> a Response.t -> (relation_spec * bool) list =
      fun below_header -> function
        | Response.With_link (_, _, response) -> loop below_header response
        | Response.With_header (_, response) -> loop true response
        | Response.With_relation (relation, response) ->
          (relation, below_header) :: loop below_header response
        | Response.Payload _ -> []
    in
    loop false response
  ;;

  let rec response_sources : type a. a Response.t -> int list * bool = function
    | Response.With_link (_, _, response) | Response.With_relation (_, response) ->
      response_sources response
    | Response.With_header (header, response) ->
      let ids, json = response_sources response in
      Header.id header :: ids, json
    | Response.Payload { payload = Json _; _ } -> [], true
    | Response.Payload _ -> [], false
  ;;

  let expression_literal value =
    let expression s =
      List.mem [ "$url"; "$method"; "$statusCode" ] s ~equal:String.equal
      || List.exists [ "$request."; "$response." ] ~f:(fun prefix ->
        match String.chop_prefix s ~prefix with
        | None -> false
        | Some source ->
          String.equal source "body"
          || String.equal source "body#"
          || String.is_prefix source ~prefix:"body#/"
          || List.exists [ "path."; "query."; "header." ] ~f:(fun prefix ->
            String.is_prefix source ~prefix && String.length source > String.length prefix))
    in
    expression value
    || List.exists
         (List.tl_exn (String.split value ~on:'{'))
         ~f:(fun part ->
           match String.lsplit2 part ~on:'}' with
           | Some (candidate, _) -> expression candidate
           | None -> false)
  ;;

  let find_destination catalogue (operation : Operation.t) =
    List.find catalogue ~f:(fun (destination : destination) ->
      Option.exists destination.operation ~f:(fun declared -> declared.id = operation.id))
  ;;

  let find_parameter params key =
    List.find params ~f:(fun (param : route_parameter) -> equal_parameter param.key key)
  ;;

  let validate_relations ~catalogue ~params ~meth ~path ~status response =
    let headers, has_json = response_sources response in
    List.concat_map (response_relations response) ~f:(fun (relation, below_header) ->
      let errors = ref [] in
      let invalid reason =
        errors
        := Contract.Compile_error.Invalid_response_link
             { meth; path; status; name = relation.name; reason }
           :: !errors
      in
      if below_header || not (List.equal Int.equal headers relation.lifted_headers) then
        invalid "relation does not match the response header wrappers";
      List.iter relation.bindings ~f:(fun binding ->
        let invalid reason = invalid (parameter_name binding.target ^ ": " ^ reason) in
        match binding.source with
        | From_request key when Option.is_none (find_parameter params key) ->
          invalid ("foreign source parameter " ^ parameter_name key)
        | From_header (id, name) when not (List.mem headers id ~equal:Int.equal) ->
          invalid ("foreign response header " ^ name)
        | From_body _ when not has_json -> invalid "source requires a JSON response"
        | Constant (`String value) when expression_literal value ->
          invalid "string literal can be interpreted as a runtime expression"
        | _ -> ());
      (match find_destination catalogue relation.operation with
       | None -> invalid "target operation declaration is missing"
       | Some destination ->
         List.iter relation.bindings ~f:(fun binding ->
           if Option.is_none (find_parameter destination.params binding.target) then
             invalid ("foreign target parameter " ^ parameter_name binding.target));
         List.iter destination.params ~f:(fun param ->
           if
             param.key.required
             && not
                  (List.exists relation.bindings ~f:(fun binding ->
                     equal_parameter param.key binding.target))
           then
             invalid ("missing required binding for " ^ parameter_name param.key)));
      List.rev !errors)
  ;;

  module Openapi_adapter = struct
    let request_body_spec_of_request : type req. req Request.spec -> Contract.request_body
      =
      fun r ->
      match r with
      | Request.Empty -> Contract.No_body
      | Request.Text { metadata; max_body_bytes; content_type } ->
        Text_body { metadata; max_body_bytes; content_type }
      | Request.Binary { metadata; max_body_bytes; content_type } ->
        Binary_body { metadata; max_body_bytes; content_type }
      | Request.Decoded { decoders; max_body_bytes; metadata } ->
        Decoded_body
          { decoders = List.map decoders ~f:(fun d -> d.contract)
          ; metadata
          ; max_body_bytes
          }
    ;;

    let rec response_payload_spec_of_response
      : type a. a Response.t -> Contract.response_payload
      =
      fun r ->
      match r with
      | Response.With_relation (relation, response) ->
        let payload = response_payload_spec_of_response response in
        { payload with
          links = (relation.name, openapi_relation relation) :: payload.links
        }
      | Response.With_link (name, link, response) ->
        let payload = response_payload_spec_of_response response in
        { payload with links = (name, link) :: payload.links }
      | Response.With_header (header, response) ->
        let name, required, schema, metadata =
          match header with
          | Header.Required { name; codec = (module H); _ } ->
            ( name
            , true
            , contract_schema H.t_jsonschema
            , documentation_of_schema H.t_jsonschema )
          | Header.Optional { name; codec = (module H); _ } ->
            ( name
            , false
            , contract_schema H.t_jsonschema
            , documentation_of_schema H.t_jsonschema )
        in
        let payload = response_payload_spec_of_response response in
        { payload with
          headers =
            { Contract.name; required; schema; metadata; json = Header.json header }
            :: payload.headers
        }
      | Response.Payload { payload; metadata } ->
        let spec ?(negotiated = false) content =
          { Contract.metadata; negotiated; content; headers = []; links = [] }
        in
        (match payload with
         | Response.Empty -> spec []
         | Response.Encoded encoder -> spec [ encoder.content ]
         | Response.Negotiated encoders ->
           spec ~negotiated:true (List.map encoders ~f:(fun e -> e.content))
         | Response.Json (content_type, (module P)) ->
           spec [ (Encoder.json ~content_type (module P)).content ])
    ;;

    let response_specs_of_decode_error
          (policy : Decode_error_response.t)
          ~(statuses : Status.client_error list)
      =
      List.map statuses ~f:(fun status ->
        let (Decode_error_response.Case selected) = policy.select status in
        let payload = response_payload_spec_of_response selected.response in
        let payload =
          match policy.description status with
          | None -> payload
          | Some description ->
            { payload with metadata = { payload.metadata with description } }
        in
        { Contract.status = Status.code (status :> Status.t); payload })
    ;;

    let response_specs_of_context context =
      List.map context.Context.responses ~f:(fun (Context.Declared_response declared) ->
        { Contract.status = Status.code (declared.status :> Status.t)
        ; payload = response_payload_spec_of_response declared.response
        })
    ;;

    let rec path_params : type h f. (h, f) path -> Contract.param list =
      fun p ->
      match p with
      | End -> []
      | Static (_, rest) -> path_params rest
      | Param (name, { decoder = (module P); json; _ }, rest) ->
        { name
        ; kind = `Path
        ; parameter_encoding =
            (if json then
               Some `Json
             else
               None)
        ; required = true
        ; schema = contract_schema P.t_jsonschema
        ; metadata = documentation_of_schema P.t_jsonschema
        }
        :: path_params rest
      | Query (name, codec, rest) ->
        let schema = query_schema codec in
        { Contract.name
        ; kind = `Query
        ; required = false
        ; schema = contract_schema schema
        ; parameter_encoding = parameter_encoding codec
        ; metadata = documentation_of_schema schema
        }
        :: path_params rest
      | QueryReq (name, codec, rest) ->
        let schema = query_schema codec in
        { Contract.name
        ; kind = `Query
        ; required = true
        ; schema = contract_schema schema
        ; parameter_encoding = parameter_encoding codec
        ; metadata = documentation_of_schema schema
        }
        :: path_params rest
      | Request_header (header, rest) ->
        let name, required, schema, metadata =
          match header with
          | Header.Required { name; codec = (module H); _ } ->
            ( name
            , true
            , contract_schema H.t_jsonschema
            , documentation_of_schema H.t_jsonschema )
          | Header.Optional { name; codec = (module H); _ } ->
            ( name
            , false
            , contract_schema H.t_jsonschema
            , documentation_of_schema H.t_jsonschema )
        in
        { Contract.name
        ; kind = `Header
        ; required
        ; schema
        ; parameter_encoding =
            (if Header.json header then
               Some `Json
             else
               None)
        ; metadata
        }
        :: path_params rest
    ;;

    let collect_responses cases =
      response_case_list cases
      |> List.map ~f:(fun (Response.Declared_case data) ->
        { Contract.status = Status.code data.status
        ; payload = response_payload_spec_of_response data.response
        })
    ;;

    let rec path_has_parsers : type h f. (h, f) path -> bool = function
      | End -> false
      | Static (_, tail) -> path_has_parsers tail
      | Param _ | Query _ | QueryReq _ | Request_header _ -> true
    ;;

    let request_decode_statuses
      : type request. request Request.spec -> Status.client_error list
      = function
      | Request.Empty -> []
      | Request.Text _ -> [ `Request_entity_too_large; `Unsupported_media_type ]
      | Request.Binary _ -> [ `Request_entity_too_large; `Unsupported_media_type ]
      | Request.Decoded _ ->
        [ `Bad_request; `Request_entity_too_large; `Unsupported_media_type ]
    ;;

    let decode_statuses pattern request =
      let statuses = request_decode_statuses request in
      let statuses =
        if path_has_parsers pattern then
          `Bad_request :: statuses
        else
          statuses
      in
      List.dedup_and_sort statuses ~compare:(fun left right ->
        Int.compare (Status.code (left :> Status.t)) (Status.code (right :> Status.t)))
    ;;
  end

  type typed_route =
    { operation : Operation.t option
    ; operation_id_conflict : bool
    ; params : route_parameter list
    ; cases : Response.declared_case list
    ; check_automatic_responses :
        Decode_error_response.t -> string -> Contract.Compile_error.t list
    }

  type route =
    { meth : Method.t
    ; path : string
    ; metadata : Operation_metadata.t option
    ; security : Security.requirement list
    ; typed : typed_route option
    ; handler : Decode_error_response.t -> destination list -> B.req -> B.resp B.io
    ; contract : Decode_error_response.t -> Contract.route
    }

  type interceptor =
    route_info:Route_info.t -> request:B.req -> next:(unit -> B.resp B.io) -> B.resp B.io

  let apply_interceptors interceptors ~route_info ~request ~next =
    List.fold_right
      interceptors
      ~init:next
      ~f:(fun interceptor next () -> interceptor ~route_info ~request ~next)
      ()
  ;;

  module Unsafe = struct
    let route ~meth ~path ~handler =
      { meth
      ; path
      ; metadata = None
      ; security = []
      ; typed = None
      ; handler = (fun _decode_error _catalogue -> handler)
      ; contract =
          (fun _decode_error ->
            { Contract.meth = meth_to_string meth; path; endpoint = None })
      }
    ;;
  end

  type endpoint_route = route

  module Group = struct
    type resolved =
      { prefix : string list
      ; metadata : Operation_metadata.t
      ; routes : endpoint_route list
      ; decode_error : Decode_error_response.t option
      }

    type t = app_limit:int option -> resolved

    type 'context route =
      | Contextual_route of ('context Context.t -> app_limit:int option -> endpoint_route)

    let v ?(prefix = []) ?decode_error ~metadata routes =
      { prefix; metadata; routes; decode_error }
    ;;

    let make ?prefix ?decode_error ?summary ?tags ?deprecated ?(description = "") routes =
      let metadata = Operation_metadata.v ?summary ?tags ?deprecated ~description () in
      let group = v ?prefix ?decode_error ~metadata routes in
      fun ~app_limit:_ -> group
    ;;

    let v_with_context ?prefix ?decode_error ~metadata ~context routes ~app_limit =
      let routes =
        List.map routes ~f:(fun (Contextual_route attach) -> attach context ~app_limit)
      in
      v ?prefix ?decode_error ~metadata routes
    ;;

    let make_with_context
          ?prefix
          ?decode_error
          ?summary
          ?tags
          ?deprecated
          ?(description = "")
          ~context
          routes
      =
      v_with_context
        ?prefix
        ?decode_error
        ~metadata:(Operation_metadata.v ?summary ?tags ?deprecated ~description ())
        ~context
        routes
    ;;
  end

  let compare_path_specificity left right =
    let specificity path =
      String.split path ~on:'/'
      |> List.filter ~f:(Fn.non String.is_empty)
      |> List.map ~f:(fun segment ->
        if String.is_prefix segment ~prefix:":" then
          1
        else
          0)
    in
    List.compare Int.compare (specificity left) (specificity right)
  ;;

  let path_to_template = Contract.path_to_template

  let route_metadata ~(group : Operation_metadata.t) (route : Operation_metadata.t option)
    : Operation_metadata.t
    =
    match route with
    | None -> group
    | Some route ->
      { route with
        tags = List.dedup_and_sort (group.tags @ route.tags) ~compare:String.compare
      }
  ;;

  let ordered_routes ~decode_error (groups : Group.resolved list) =
    List.concat_map groups ~f:(fun group ->
      let prefix = Contract.prefix_to_string group.prefix in
      let decode_error = Option.value group.decode_error ~default:decode_error in
      List.map group.routes ~f:(fun route ->
        Contract.full_path ~prefix route.path, decode_error, group.metadata, route))
    |> List.stable_sort ~compare:(fun (left, _, _, _) (right, _, _, _) ->
      compare_path_specificity left right)
  ;;

  let catalogue routes =
    List.filter_map routes ~f:(fun (path, _, _, route) ->
      Option.map route.typed ~f:(fun typed ->
        { operation = typed.operation; meth = route.meth; path; params = typed.params }))
  ;;

  let build_app ~interceptors ~catalogue routes : B.app_builder =
    List.fold
      routes
      ~init:B.empty
      ~f:(fun app (path, decode_error, group_metadata, route) ->
        let metadata = route_metadata ~group:group_metadata route.metadata in
        let route_info : Route_info.t =
          { operation_id = metadata.operation_id
          ; method_ = meth_to_string route.meth |> String.uppercase
          ; path_template = path_to_template path
          ; tags = metadata.tags
          ; security = route.security
          }
        in
        let handler = route.handler decode_error catalogue in
        let registered =
          B.route route.meth path (fun request ->
            apply_interceptors interceptors ~route_info ~request ~next:(fun () ->
              handler request))
        in
        B.combine app registered)
  ;;

  module Compiled = struct
    type t =
      { contract : Contract.Compiled.t
      ; app : B.app_builder
      }

    let app compiled = compiled.app

    let openapi ?(config = Openapi.Config.default) compiled =
      Openapi_renderer.render ~config compiled.contract
    ;;

    let export_openapi ?config ~spec_version compiled =
      Openapi_export.document ~spec_version (openapi ?config compiled)
    ;;
  end

  module Compile_error = struct
    type t = Contract.Compile_error.t =
      | Duplicate_route of
          { meth : string
          ; path : string
          }
      | Ambiguous_route of
          { meth : string
          ; path : string
          ; conflicts_with : string
          }
      | Invalid_group_prefix_segment of string
      | Invalid_route_path of
          { meth : string
          ; path : string
          }
      | Invalid_openapi_method of
          { meth : string
          ; path : string
          }
      | Mismatched_path_parameters of
          { meth : string
          ; path : string
          ; declared : string list
          ; captures : string list
          }
      | Duplicate_operation_id of string
      | Conflicting_operation_id of
          { meth : string
          ; path : string
          }
      | Invalid_response_link of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          ; reason : string
          }
      | Duplicate_parameter of
          { meth : string
          ; path : string
          ; kind : Contract.param_kind
          ; name : string
          }
      | Array_query_requires_codec of
          { meth : string
          ; path : string
          ; name : string
          }
      | Duplicate_response_status of
          { meth : string
          ; path : string
          ; status : int
          }
      | Invalid_response_status of
          { meth : string
          ; path : string
          ; status : int
          }
      | Invalid_no_content_response of
          { meth : string
          ; path : string
          ; status : int
          }
      | Invalid_application_body_limit of int
      | Invalid_body_limit of
          { meth : string
          ; path : string
          ; max_body_bytes : int
          }
      | Invalid_json_media_types of
          { meth : string
          ; path : string
          ; media_types : string list
          }
      | Invalid_negotiation of
          { meth : string
          ; path : string
          ; reason : string
          }
      | Invalid_content_type of
          { meth : string
          ; path : string
          ; status : int option
          ; content_type : string
          }
      | Reserved_request_header of
          { meth : string
          ; path : string
          ; name : string
          }
      | Invalid_header_name of
          { meth : string
          ; path : string
          ; name : string
          }
      | Reserved_response_header of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          }
      | Duplicate_response_header of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          }
      | Conflicting_response_header of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          }
      | Invalid_schema_name of string
      | Conflicting_schema of string
      | Invalid_security_scheme_name of string
      | Conflicting_security_scheme of string
      | Invalid_security_scope of
          { scheme : string
          ; scope : string
          }
      | Invalid_security_scheme_parameter of
          { scheme : string
          ; parameter : string
          }
      | Invalid_security_authorization_url of string
      | Duplicate_oauth_scope of
          { scheme : string
          ; scope : string
          }

    let to_string = Contract.Compile_error.to_string
  end

  let compile
        ?(decode_error = Decode_error_response.default)
        ?(interceptors = [])
        ?max_body_bytes
        (groups : Group.t list)
    : (Compiled.t, Compile_error.t list) Result.t
    =
    let open Result.Let_syntax in
    let%bind () =
      match max_body_bytes with
      | Some limit when limit <= 0 ->
        Error [ Compile_error.Invalid_application_body_limit limit ]
      | _ -> Ok ()
    in
    let groups = List.map groups ~f:(fun resolve -> resolve ~app_limit:max_body_bytes) in
    let contract_groups =
      List.map groups ~f:(fun group ->
        let decode_error = Option.value group.decode_error ~default:decode_error in
        { Contract.prefix = group.prefix
        ; metadata = group.metadata
        ; routes = List.map group.routes ~f:(fun route -> route.contract decode_error)
        })
    in
    let%bind contract = Contract.compile contract_groups in
    let routes = ordered_routes ~decode_error groups in
    let catalogue = catalogue routes in
    let errors =
      List.concat_map routes ~f:(fun (path, policy, _, route) ->
        match route.typed with
        | None -> []
        | Some typed ->
          let meth = meth_to_string route.meth in
          let conflicts =
            if typed.operation_id_conflict then
              [ Contract.Compile_error.Conflicting_operation_id { meth; path } ]
            else
              []
          in
          let relations =
            List.concat_map typed.cases ~f:(fun (Response.Declared_case case) ->
              validate_relations
                ~catalogue
                ~params:typed.params
                ~meth
                ~path
                ~status:(Status.code case.status)
                case.response)
          in
          conflicts @ relations @ typed.check_automatic_responses policy path)
    in
    match errors with
    | [] -> Ok { Compiled.contract; app = build_app ~interceptors ~catalogue routes }
    | _ -> Error errors
  ;;

  let compile_exn ?decode_error ?interceptors ?max_body_bytes groups =
    match compile ?decode_error ?interceptors ?max_body_bytes groups with
    | Ok compiled -> compiled
    | Error errors ->
      errors
      |> List.map ~f:Contract.Compile_error.to_string
      |> String.concat ~sep:"; "
      |> failwith
  ;;

  let make_route
        ~context
        ~invoke
        ~meth
        ?summary
        ?tags
        ?deprecated
        ?operation
        ?operation_id
        ?description
        ?decode_error
        ~request
        ~path
        ~responses
        f
    : route
    =
    let operation_id_conflict = Option.is_some operation && Option.is_some operation_id in
    let operation_id =
      match operation with
      | None -> operation_id
      | Some (operation : Operation.t) -> Some operation.operation_id
    in
    let b =
      mk
        meth
        ?summary
        ?tags
        ?deprecated
        ?operation_id
        ?description
        ?decode_error
        ~invoke
        ~context
        ~request
        ~path
        ~responses
        ()
    in
    let path_str = path_to_string b.pattern in
    let resolve_decode_error inherited = Option.value b.decode_error ~default:inherited in
    let params = route_parameters b.pattern in
    let cases = response_case_list b.responses in
    let case_ids = List.map cases ~f:(fun (Response.Declared_case case) -> case.id) in
    let offers =
      List.find_map cases ~f:(fun (Response.Declared_case case) ->
        Response.offers case.response)
    in
    let headers =
      if Option.is_some offers then
        [ "Vary", "Accept" ]
      else
        []
    in
    let wrapped inherited catalogue (req0 : B.req) : B.resp B.io =
      let scope = { request = req0; params; catalogue; cases = case_ids } in
      let decode_error_policy = resolve_decode_error inherited in
      let%bind context_result = b.context.resolve scope in
      match context_result with
      | Error rejection -> render_context_rejection ~headers rejection
      | Ok context ->
        (match decode_path b.pattern req0 with
         | Error error -> render_decode_error_response ~headers decode_error_policy error
         | Ok apply_arguments ->
           let invoke selected =
             let body = request_argument b.request req0 in
             let%bind r = b.invoke (apply_arguments f) context body in
             render_reply b ~headers ~selected ~decode_error_policy r
           in
           (match offers with
            | None -> invoke None
            | Some offers ->
              (match Accept.select offers (B.header req0 "accept") with
               | Some _ as selected -> invoke selected
               | None ->
                 let available = List.map offers ~f:(fun offer -> offer.media_type) in
                 respond_ok_with_status
                   ~headers
                   ~status:`Not_acceptable
                   (Response.json (module Accept.Not_acceptable))
                   { available })))
    in
    let decode_statuses = Openapi_adapter.decode_statuses b.pattern b.request in
    let contract inherited =
      let decode_error_responses =
        Openapi_adapter.response_specs_of_decode_error
          (resolve_decode_error inherited)
          ~statuses:decode_statuses
      in
      let endpoint : Contract.endpoint =
        { meth = meth_to_string b.meth
        ; path = path_str
        ; metadata = b.metadata
        ; params = Openapi_adapter.path_params b.pattern
        ; request_body = Openapi_adapter.request_body_spec_of_request b.request
        ; responses = Openapi_adapter.collect_responses b.responses
        ; decode_error_responses
        ; context_responses = Openapi_adapter.response_specs_of_context b.context
        ; security = b.context.security
        }
      in
      { Contract.meth = meth_to_string b.meth; path = path_str; endpoint = Some endpoint }
    in
    let check_automatic_responses inherited path =
      let check : type a. int -> a Response.t -> Contract.Compile_error.t list =
        fun status response ->
        List.map (response_relations response) ~f:(fun (relation, _) ->
          Contract.Compile_error.Invalid_response_link
            { meth = meth_to_string b.meth
            ; path
            ; status
            ; name = relation.name
            ; reason = "typed relations require an explicit response case"
            })
      in
      let policy = resolve_decode_error inherited in
      let decode_errors =
        List.concat_map decode_statuses ~f:(fun status ->
          let (Decode_error_response.Case selected) = policy.select status in
          check (Status.code status) selected.response)
      in
      decode_errors
      @ List.concat_map
          b.context.responses
          ~f:(fun (Context.Declared_response declared) ->
            check (Status.code declared.status) declared.response)
    in
    { meth = b.meth
    ; path = path_str
    ; typed =
        Some
          { operation; operation_id_conflict; params; cases; check_automatic_responses }
    ; metadata = b.metadata
    ; security = b.context.security
    ; handler = wrapped
    ; contract
    }
  ;;

  type ('phase, 'handler, 'terminal) uri =
    { meth : Method.t
    ; path : ('handler, 'terminal) path
    }

  type (_, _) segment =
    | Static_segment : string -> ('a, 'a) segment
    | Path_segment : string * 'a scalar_codec -> ('a -> 'tail, 'tail) segment
    | Optional_query_segment :
        string * 'a query_codec
        -> ('a option -> 'tail, 'tail) segment
    | Required_query_segment : string * 'a query_codec -> ('a -> 'tail, 'tail) segment
    | Header_segment : 'a Header.t -> ('a -> 'tail, 'tail) segment

  let prepend_segment
    : type before after final.
      (before, after) segment -> (after, final) path -> (before, final) path
    =
    fun segment tail ->
    match segment with
    | Static_segment value -> Static (value, tail)
    | Path_segment (name, codec) -> Param (name, codec, tail)
    | Optional_query_segment (name, codec) -> Query (name, codec, tail)
    | Required_query_segment (name, codec) -> QueryReq (name, codec, tail)
    | Header_segment header -> Request_header (header, tail)
  ;;

  let rec append_segment
    : type handler before after.
      (handler, before) path -> (before, after) segment -> (handler, after) path
    =
    fun path segment ->
    match path with
    | End -> prepend_segment segment End
    | Static (value, tail) -> Static (value, append_segment tail segment)
    | Param (name, codec, tail) -> Param (name, codec, append_segment tail segment)
    | Query (name, codec, tail) -> Query (name, codec, append_segment tail segment)
    | QueryReq (name, codec, tail) -> QueryReq (name, codec, append_segment tail segment)
    | Request_header (header, tail) -> Request_header (header, append_segment tail segment)
  ;;

  let meth meth = { meth; path = End }
  let get : ([ `Path ], 'terminal, 'terminal) uri = { meth = `GET; path = End }
  let post : ([ `Path ], 'terminal, 'terminal) uri = { meth = `POST; path = End }
  let put : ([ `Path ], 'terminal, 'terminal) uri = { meth = `PUT; path = End }
  let delete : ([ `Path ], 'terminal, 'terminal) uri = { meth = `DELETE; path = End }
  let patch : ([ `Path ], 'terminal, 'terminal) uri = { meth = `PATCH; path = End }

  let ( / ) builder value =
    { meth = builder.meth; path = append_segment builder.path (Static_segment value) }
  ;;

  let ( /: )
        (type handler value terminal)
        (builder : ([ `Path ], handler, value -> terminal) uri)
        (Scalar_argument (name, codec) : (value, [ `Scalar ]) argument)
    : ([ `Path ], handler, terminal) uri
    =
    { meth = builder.meth
    ; path = append_segment builder.path (Path_segment (name, codec))
    }
  ;;

  let ( /? )
        (type phase handler value terminal kind)
        (builder : (phase, handler, value option -> terminal) uri)
        (argument : (value, kind) argument)
    : ([ `Query ], handler, terminal) uri
    =
    let name, codec = query_argument argument in
    { meth = builder.meth
    ; path = append_segment builder.path (Optional_query_segment (name, codec))
    }
  ;;

  let ( /! )
        (type phase handler value terminal kind)
        (builder : (phase, handler, value -> terminal) uri)
        (argument : (value, kind) argument)
    : ([ `Query ], handler, terminal) uri
    =
    let name, codec = query_argument argument in
    { meth = builder.meth
    ; path = append_segment builder.path (Required_query_segment (name, codec))
    }
  ;;

  let header
        (type phase handler value terminal)
        (declaration : value Header.t)
        (builder : (phase, handler, value -> terminal) uri)
    : ([ `Header ], handler, terminal) uri
    =
    { meth = builder.meth
    ; path = append_segment builder.path (Header_segment declaration)
    }
  ;;

  module Href = struct
    type error =
      | Invalid_static_segment of string
      | Missing_encoder of string
      | Invalid_path_value of string
      | Invalid_query_collection of string

    type target = (string, error) Result.t

    let escape ~allowed =
      String.concat_map ~f:(fun byte ->
        if allowed byte then
          String.of_char byte
        else
          Printf.sprintf "%%%02X" (Char.to_int byte))
    ;;

    let encode = escape ~allowed:Contract.uri_unreserved
    let is_dot_segment segment = String.equal segment "." || String.equal segment ".."

    let static_segment segment =
      let normalized =
        String.lowercase segment |> String.substr_replace_all ~pattern:"%2e" ~with_:"."
      in
      if Contract.valid_group_prefix_segment segment && not (is_dot_segment normalized)
      then
        Ok
          (escape
             ~allowed:(fun byte ->
               Contract.uri_unreserved byte
               || Contract.uri_sub_delimiter byte
               || String.mem "%:@" byte)
             segment)
      else
        Error (Invalid_static_segment segment)
    ;;

    let capture_string name value =
      (* Uri.path treats a decoded slash on its own as a segment separator. *)
      if String.is_empty value || is_dot_segment value || String.equal value "/" then
        Error (Invalid_path_value name)
      else
        Ok (encode value)
    ;;

    let capture name codec value =
      match codec.to_string with
      | None -> Error (Missing_encoder name)
      | Some to_string -> capture_string name (to_string value)
    ;;

    let query_fields name encoding wire =
      let field = encode name ^ "=" in
      let occurrence value = field ^ encode value in
      let csv values =
        if List.exists values ~f:(fun value -> String.mem value ',') then
          Error (Invalid_query_collection name)
        else
          Ok [ field ^ (List.map values ~f:encode |> String.concat ~sep:",") ]
      in
      match encoding, wire with
      | _, Absent -> Ok []
      | (None | Some `Json), Scalar value -> Ok [ occurrence value ]
      | Some `Repeated, Collection (_ :: _ as values) ->
        Ok (List.map values ~f:occurrence)
      | Some `Csv, Collection (_ :: _ as values) -> csv values
      | Some (`Object `Form), Fields (_ :: _ as fields) -> csv (field_parts fields)
      | Some (`Object encoding), Fields (_ :: _ as fields) ->
        let members = Contract.query_members name encoding in
        List.map fields ~f:(fun (key, value) ->
          match List.Assoc.find members key ~equal:String.equal with
          | None -> Error (Invalid_query_collection name)
          | Some wire -> Ok (encode wire ^ "=" ^ encode value))
        |> Result.all
      | _ -> Error (Invalid_query_collection name)
    ;;

    let query_values name codec value =
      match encode_query codec with
      | None -> Error (Missing_encoder name)
      | Some encode -> query_fields name (parameter_encoding codec) (encode value)
    ;;

    let render_target segments query =
      let path = "/" ^ String.concat ~sep:"/" segments in
      match query with
      | [] -> path
      | _ -> path ^ "?" ^ String.concat ~sep:"&" query
    ;;

    let of_uri ?(prefix = []) (type h) (uri : (_, h, target) uri) : h =
      let open Result.Let_syntax in
      let add_segment target encode =
        let%bind segments, query = target in
        let%map segment = encode () in
        segment :: segments, query
      in
      let add_query target name codec value =
        let%bind segments, query = target in
        let%map fields = query_values name codec value in
        segments, List.rev_append fields query
      in
      let rec render
        : type h. (h, target) path -> (string list * string list, error) Result.t -> h
        =
        fun path target ->
        match path with
        | End ->
          let%map segments, query = target in
          render_target (List.rev segments) (List.rev query)
        | Static (segment, rest) ->
          render rest (add_segment target (fun () -> static_segment segment))
        | Param (name, codec, rest) ->
          fun value ->
            render rest (add_segment target (fun () -> capture name codec value))
        | Query (name, codec, rest) ->
          fun value ->
            let target =
              Option.value_map value ~default:target ~f:(add_query target name codec)
            in
            render rest target
        | QueryReq (name, codec, rest) ->
          fun value -> render rest (add_query target name codec value)
        | Request_header (_, rest) -> fun _ -> render rest target
      in
      let target =
        List.fold
          prefix
          ~init:(Ok ([], []))
          ~f:(fun target segment -> add_segment target (fun () -> static_segment segment))
      in
      render uri.path target
    ;;
  end

  module Relation = struct
    module Param = struct
      type 'a t = 'a relation_parameter
      type packed_value = Value : 'a t * 'a -> packed_value

      let path (type a) (Scalar_argument (name, codec) : (a, [ `Scalar ]) argument) : a t =
        { key = path_key name codec
        ; encode =
            (fun value ->
              Option.map (encode_scalar codec) ~f:(fun encode -> encode value))
        }
      ;;

      let query argument =
        let name, codec = query_argument argument in
        { key = query_key name ~required:true codec
        ; encode =
            (fun value -> Option.map (encode_query codec) ~f:(fun encode -> encode value))
        }
      ;;

      let optional_query argument =
        let name, codec = query_argument argument in
        { key = query_key name ~required:false codec
        ; encode =
            (function
              | None -> Some Absent
              | Some value ->
                Option.map (encode_query codec) ~f:(fun encode -> encode value))
        }
      ;;

      let value param value = Value (param, value)
      let value_key (Value (param, _)) = param.key
    end

    module Source = struct
      type ('response, 'value) t =
        | Request : 'value Param.t -> ('response, 'value) t
        | Body : ('response, 'value) Json_field.t -> ('response, 'value) t
        | Header : 'value Header.t -> ('response, 'value) t
        | Literal :
            (module Response_payload.S with type t = 'value) * 'value
            -> ('response, 'value) t
        | Some_value : ('response, 'value) t -> ('response, 'value option) t
        | Require : ('response, 'value option) t -> ('response, 'value) t

      let request param = Request param
      let response_body field = Body field
      let response_header header = Header header
      let literal codec value = Literal (codec, value)
      let some source = Some_value source
      let require source = Require source

      let rec describe : type r a. (r, a) t -> source * bool = function
        | Request param -> From_request param.key, false
        | Body path -> From_body path, false
        | Header header -> From_header (Header.id header, Header.name header), false
        | Literal ((module P), value) -> Constant (P.to_yojson value), false
        | Some_value source -> describe source
        | Require source -> fst (describe source), true
      ;;
    end

    type nonrec 'p binding = binding
    type 'p t = 'p relation
    type scope = relation_scope

    type error =
      | Foreign_case
      | Missing_response
      | Invalid_source of string
      | Invalid_parameter of
          { name : string
          ; reason : string
          }
      | Missing_encoder of string
      | Invalid_values of string
      | Invalid_href of Href.error
      | Shadowed of string
      | Response_mismatch of
          { expected : string
          ; actual : string
          }

    type resolved =
      { href : string
      ; method_ : Method.t
      }

    let parameter (type p a) ~(target : a Param.t) (source : (p, a) Source.t) : p binding =
      let source, require_source = Source.describe source in
      { target = target.key; source; require_source }
    ;;

    let v ~name ~target (bindings : 'p binding list) : 'p t =
      { id = fresh_declaration_id ()
      ; name
      ; operation = target
      ; bindings
      ; lifted_headers = []
      }
    ;;

    let under_header (type h p) (header : h Header.t) (relation : p t) : (h * p) t =
      { relation with
        id = fresh_declaration_id ()
      ; lifted_headers = Header.id header :: relation.lifted_headers
      }
    ;;

    let context =
      { Context.resolve = (fun scope -> Io.return (Ok scope))
      ; responses = []
      ; security = []
      }
    ;;

    let rec attached : type a. int -> a Response.t -> bool =
      fun id -> function
      | Response.With_relation (relation, rest) -> relation.id = id || attached id rest
      | Response.With_link (_, _, rest) -> attached id rest
      | Response.With_header _ | Response.Payload _ -> false
    ;;

    let destination (scope : scope) (case : (_, _) Response.case) (relation : _ t) =
      if
        not
          (List.mem scope.cases case.data.id ~equal:Int.equal
           && attached relation.id case.data.response)
      then
        Error Foreign_case
      else
        Result.of_option
          (find_destination scope.catalogue relation.operation)
          ~error:(Invalid_source "target operation is unavailable")
    ;;

    let json_scalar : Yojson.Safe.t -> (string, error) Result.t = function
      | `String value -> Ok value
      | (`Int _ | `Float _ | `Intlit _ | `Bool _) as value ->
        Ok (Yojson.Safe.to_string value)
      | `Null -> Error (Invalid_source "JSON null cannot supply a URL parameter")
      | `List _ | `Assoc _ -> Error (Invalid_source "expected a JSON scalar")
    ;;

    let json_wire = function
      | None -> Ok Absent
      | Some (`List values) ->
        List.map values ~f:json_scalar
        |> Result.all
        |> Result.map ~f:(fun v -> Collection v)
      | Some json -> Result.map (json_scalar json) ~f:(fun v -> Scalar v)
    ;;

    let rec json_at tokens json =
      match tokens, json with
      | [], _ -> Some json
      | name :: rest, `Assoc fields ->
        Option.bind (List.Assoc.find fields name ~equal:String.equal) ~f:(json_at rest)
      | _ -> None
    ;;

    let rec body_json : type a. a Response.t -> a -> Yojson.Safe.t option =
      fun spec value ->
      match spec with
      | Response.With_relation (_, rest) -> body_json rest value
      | Response.With_link (_, _, rest) -> body_json rest value
      | Response.With_header (_, rest) -> body_json rest (snd value)
      | Response.Payload { payload = Json (_, (module P)); _ } -> Some (P.to_yojson value)
      | Response.Payload _ -> None
    ;;

    let rec response_header : type a. int -> a Response.t -> a -> wire_value =
      fun id spec value ->
      match spec with
      | Response.With_relation (_, rest) -> response_header id rest value
      | Response.With_link (_, _, rest) -> response_header id rest value
      | Response.With_header (header, rest) ->
        if Header.id header = id then (
          match
            encode_response_header header (fst value)
          with
          | None -> Absent
          | Some (_, value) -> Scalar value)
        else
          response_header id rest (snd value)
      | Response.Payload _ -> Absent
    ;;

    let lookup_source (scope : scope) spec response =
      let json = lazy (Option.bind response ~f:(body_json spec)) in
      function
      | From_request key ->
        (match find_parameter scope.params key with
         | None -> Error (Invalid_source ("foreign parameter " ^ parameter_name key))
         | Some param ->
           Result.map_error (param.read scope.request) ~f:(fun e -> Invalid_source e))
      | From_body tokens ->
        (match response with
         | None -> Error Missing_response
         | Some _ -> json_wire (Option.bind (Lazy.force json) ~f:(json_at tokens)))
      | From_header (id, _) ->
        (match response with
         | None -> Error Missing_response
         | Some value ->
           (try Ok (response_header id spec value) with
            | Runtime_error (Invalid_response_header { name; reason }) ->
              Error (Invalid_source (name ^ ": " ^ reason))))
      | Constant json -> json_wire (Some json)
    ;;

    let split_path path =
      List.filter (String.split path ~on:'/') ~f:(Fn.non String.is_empty)
    ;;

    let decode_segment value =
      let digit = function
        | '0' .. '9' as c -> Char.to_int c - Char.to_int '0'
        | 'a' .. 'f' as c -> 10 + Char.to_int c - Char.to_int 'a'
        | 'A' .. 'F' as c -> 10 + Char.to_int c - Char.to_int 'A'
        | _ -> -1
      in
      let len = String.length value in
      let buffer = Buffer.create len in
      let rec copy i =
        if i < len then (
          let c = value.[i] in
          let hi, lo =
            if Char.equal c '%' && i + 2 < len then
              digit value.[i + 1], digit value.[i + 2]
            else
              -1, -1
          in
          if hi >= 0 && lo >= 0 then (
            Buffer.add_char buffer (Char.of_int_exn ((16 * hi) + lo));
            copy (i + 3))
          else (
            Buffer.add_char buffer c;
            copy (i + 1)))
      in
      copy 0;
      Buffer.contents buffer
    ;;

    let matches_path path template =
      List.equal
        (fun pattern actual ->
           String.is_prefix pattern ~prefix:":"
           || String.equal (decode_segment pattern) actual)
        (split_path template)
        path
    ;;

    let render (scope : scope) (destination : destination) (relation : _ t) lookup =
      let open Result.Let_syntax in
      let prepare param =
        let binding =
          List.find relation.bindings ~f:(fun binding ->
            equal_parameter binding.target param.key)
        in
        let%bind wire =
          match binding with
          | None -> Ok Absent
          | Some binding ->
            let%bind wire = lookup binding in
            (match wire with
             | Absent when binding.require_source ->
               Error (Invalid_source ("missing source for " ^ parameter_name param.key))
             | _ -> Ok wire)
        in
        let%map () =
          Result.map_error (param.prepare wire) ~f:(fun reason ->
            Invalid_parameter { name = parameter_name param.key; reason })
        in
        param, wire
      in
      let%bind values = List.map destination.params ~f:prepare |> Result.all in
      let segment pattern =
        (match String.chop_prefix pattern ~prefix:":" with
         | None ->
           let decoded = decode_segment pattern in
           if
             String.mem decoded '/'
             || String.is_prefix decoded ~prefix:":"
             || String.is_prefix decoded ~prefix:"*"
           then
             Error (Href.Invalid_static_segment pattern)
           else
             Href.static_segment pattern
         | Some name ->
           (match
              List.find values ~f:(fun (param, _) ->
                Poly.equal param.key.location `Path && String.equal name param.key.name)
            with
            | Some (_, Scalar value) -> Href.capture_string name value
            | _ -> Error (Href.Invalid_path_value name)))
        |> Result.map_error ~f:(fun error -> Invalid_href error)
      in
      let%bind segments =
        List.map (split_path destination.path) ~f:segment |> Result.all
      in
      let%bind query =
        List.filter_map values ~f:(fun (param, wire) ->
          match param.key.location with
          | `Path -> None
          | `Query ->
            Some
              (Href.query_fields param.key.name param.encoding wire
               |> Result.map_error ~f:(fun error -> Invalid_href error)))
        |> Result.all
      in
      let path = List.map segments ~f:decode_segment in
      let matched =
        List.find scope.catalogue ~f:(fun candidate ->
          String.Caseless.equal
            (meth_to_string candidate.meth)
            (meth_to_string destination.meth)
          && matches_path path candidate.path)
      in
      match matched with
      | Some candidate when phys_equal candidate destination ->
        Ok
          { href = Href.render_target segments (List.concat query)
          ; method_ = destination.meth
          }
      | _ -> Error (Shadowed (Href.render_target segments []))
    ;;

    let resolve scope ~(case : (_, 'p) Response.case) ?response (relation : 'p t) =
      let open Result.Let_syntax in
      let%bind destination = destination scope case relation in
      let lookup = lookup_source scope case.data.response response in
      render scope destination relation (fun binding -> lookup binding.source)
    ;;

    let href scope ~case ?response relation =
      Result.map (resolve scope ~case ?response relation) ~f:(fun result -> result.href)
    ;;

    let build_response
          scope
          ~(case : (_, 'p) Response.case)
          (relation : 'p t)
          ~values
          ~make
      =
      let open Result.Let_syntax in
      let%bind destination = destination scope case relation in
      let future =
        List.filter relation.bindings ~f:(fun binding ->
          match binding.source with
          | From_body _ | From_header _ -> true
          | From_request _ | Constant _ -> false)
      in
      let%bind () =
        match
          List.find values ~f:(fun value ->
            not
              (List.exists future ~f:(fun binding ->
                 equal_parameter binding.target (Param.value_key value))))
        with
        | None -> Ok ()
        | Some value -> Error (Invalid_values (parameter_name (Param.value_key value)))
      in
      let lookup = lookup_source scope case.data.response None in
      let%bind expected =
        render scope destination relation (fun binding ->
          match binding.source with
          | From_request _ | Constant _ -> lookup binding.source
          | From_body _ | From_header _ ->
            let name = parameter_name binding.target in
            (match
               List.filter values ~f:(fun value ->
                 equal_parameter binding.target (Param.value_key value))
             with
             | [ Value (param, value) ] ->
               (match param.encode value with
                | Some wire -> Ok wire
                | None -> Error (Missing_encoder name))
             | _ -> Error (Invalid_values name)))
      in
      let response = make expected.href in
      let%bind actual = href scope ~case ~response relation in
      if String.equal expected.href actual then
        Ok response
      else
        Error (Response_mismatch { expected = expected.href; actual })
    ;;
  end

  type ('handler, 'terminal) documented =
    { meth : Method.t
    ; path : ('handler, 'terminal) path
    ; summary : string option
    ; tags : string list option
    ; deprecated : bool option
    ; operation : Operation.t option
    ; operation_id : string option
    ; description : string option
    ; decode_error : Decode_error_response.t option
    }

  let documented
        (type phase handler terminal)
        ?summary
        ?tags
        ?deprecated
        ?operation
        ?operation_id
        ?description
        ?decode_error
        (builder : (phase, handler, terminal) uri)
    : (handler, terminal) documented
    =
    { meth = builder.meth
    ; path = builder.path
    ; summary
    ; tags
    ; deprecated
    ; operation
    ; operation_id
    ; description
    ; decode_error
    }
  ;;

  type ('handler, 'terminal, 'request) requested =
    { documented : ('handler, 'terminal) documented
    ; request : 'request Request.t
    }

  let accepts request documented = { documented; request }

  type ('handler, 'terminal, 'request) ready =
    | Ready :
        { requested : ('handler, 'response_handler, 'request) requested
        ; responses : ('response_handler, 'terminal) responses
        }
        -> ('handler, 'terminal, 'request) ready

  let returns responses requested = Ready { requested; responses }

  let ( ==> ) ready handler =
    let (Ready { requested = { documented; request }; responses }) = ready in
    Group.Contextual_route
      (fun context ~app_limit ->
        make_route
          ~context
          ~invoke:(fun handler context body ->
            responses.Response.apply handler context body)
          ~meth:documented.meth
          ?summary:documented.summary
          ?tags:documented.tags
          ?deprecated:documented.deprecated
          ?operation:documented.operation
          ?operation_id:documented.operation_id
          ?description:documented.description
          ?decode_error:documented.decode_error
          ~request:(request ~app_limit)
          ~path:documented.path
          ~responses:responses.Response.declarations
          handler)
  ;;
end
