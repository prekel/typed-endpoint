(** Backend-independent endpoint DSL re-exported by [Typed_endpoint]. Typed
    declarations carry codecs, documentation, and handler capabilities through
    compilation into one runtime and OpenAPI contract. *)

open! Base

(** Typed JSON Schema constructors shared by endpoint codecs and OpenAPI. *)
module Json_schema : module type of Json_schema

(** OpenAPI security schemes and requirements. A list of requirements denotes
    alternatives (OR); use {!Security.all} inside one requirement for AND. *)
module Security : sig
  (** A reusable security scheme registered in [components/securitySchemes]. *)
  module Scheme : sig
    (** The request location of an API key. *)
    type api_key_location =
      [ `Header
      | `Query
      | `Cookie
      ]

    (** Supported OpenAPI security scheme kinds. OAuth 2 implicit scopes pair a
        machine-readable scope name with its human-readable description. *)
    type kind =
      | Api_key of
          { parameter : string
          ; location : api_key_location
          }
      | Http_bearer of { bearer_format : string option }
      | Oauth2_implicit of
          { authorization_url : string
          ; scopes : (string * string) list
          }

    (** Scheme [name] is its OpenAPI component key. Definitions that reuse a
        name must be structurally identical or compilation fails. *)
    type t = private
      { name : string
      ; description : string
      ; kind : kind
      }

    (** Declares an API key read from [parameter] at [location]. [description]
        defaults to the empty string. *)
    val api_key
      :  name:string
      -> parameter:string
      -> location:api_key_location
      -> ?description:string
      -> unit
      -> t

    (** Declares an HTTP Bearer authentication scheme. [bearer_format] is only
        a documentation hint and does not enforce a token representation.
        [description] defaults to the empty string. *)
    val http_bearer
      :  name:string
      -> ?bearer_format:string
      -> ?description:string
      -> unit
      -> t

    (** Declares the implicit OAuth 2 flow and the complete set of scopes that
        operation requirements may reference. [description] defaults to the
        empty string. *)
    val oauth2_implicit
      :  name:string
      -> authorization_url:string
      -> scopes:(string * string) list
      -> ?description:string
      -> unit
      -> t
  end

  (** Schemes in one requirement must all be satisfied (AND). Scope lists are
      valid only for OAuth 2 schemes and are validated during compilation. *)
  type requirement = (Scheme.t * string list) list

  (** Creates a one-scheme requirement. [scopes] defaults to the empty list. *)
  val require : ?scopes:string list -> Scheme.t -> requirement

  (** Conjoins requirements, merging repeated identical schemes and
      deduplicating their scopes. *)
  val all : requirement list -> requirement
end

(** An authenticated identity together with the scopes granted for the current
    request. The identity type belongs to the application; the HTTP core only
    carries it and never performs runtime type lookup. *)
module Principal : sig
  (** Opaque identity paired with request-scoped authorization scopes. *)
  type 'identity t

  (** Creates a principal with a deterministic, duplicate-free scope list. *)
  val v : ?scopes:string list -> identity:'identity -> unit -> 'identity t

  (** Extracts the application-defined identity. *)
  val identity : 'identity t -> 'identity

  (** Returns scopes in their stored order without duplicates. *)
  val scopes : _ t -> string list

  (** Tests whether the principal carries [scope]. *)
  val has_scope : _ t -> string -> bool
end

(** Stable, low-cardinality metadata for one matched runtime route.
    [path_template] uses OpenAPI-style captures such as [/pet/{petId}], never
    the raw request target. *)
module Route_info : sig
  (** Stable route metadata passed to runtime interceptors. *)
  type t = private
    { operation_id : string option
    ; method_ : string
    ; path_template : string
    ; tags : string list
    ; security : Security.requirement list
    }
end

(** OpenAPI document configuration shared by all backends. *)
module Openapi : sig
  (** Supported output dialects; independent of the application [info.version]. *)
  module Spec_version : sig
    (** OpenAPI dialect selected when exporting a compiled contract. *)
    type t =
      | V3_0_3
      | V3_1_0
      | V3_2_1
  end

  (** Diagnostic for a schema construct that the target dialect cannot represent. *)
  module Export_error : sig
    (** The JSON Pointer identifies the unsupported schema position. *)
    type t =
      { path : string
      ; message : string
      }

    (** Formats the JSON Pointer and diagnostic together. *)
    val to_string : t -> string
  end

  (** A design-time link to an operation in the same OpenAPI document. *)
  module Link : sig
    (** Sources for values of the linked operation's parameters. A response
        body pointer is a list of unescaped JSON Pointer tokens. The empty
        list refers to the whole body. *)
    type value =
      | Literal of Yojson.Safe.t
      | Request_path of string
      | Request_query of string
      | Response_body of string list
      | Response_header of string

    (** Target operation and optional parameter bindings and description. *)
    type t

    (** [operation_id] names the target operation. Prefix a parameter name with
        [path.], [query.] or [header.] to disambiguate its location. The link
        can supply a subset of the target operation's parameters. Strings in
        [Literal] must be distinguishable from OpenAPI runtime expressions. *)
    val v
      :  operation_id:string
      -> ?parameters:(string * value) list
      -> ?description:string
      -> unit
      -> t
  end

  (** A server on which the described API is available. *)
  module Server : sig
    (** [url] is emitted verbatim and may contain OpenAPI server variables. *)
    type t =
      { url : string
      ; description : string option
      }

    (** Creates a server entry with an optional human-readable description. *)
    val v : url:string -> ?description:string -> unit -> t
  end

  (** Top-level OpenAPI [info] and server configuration. *)
  module Config : sig
    (** [title] and [version] are required OpenAPI info fields. [version]
        describes the application API, not the OpenAPI specification version. *)
    type t =
      { title : string
      ; version : string
      ; description : string option
      ; servers : Server.t list
      }

    (** Creates document configuration. [servers] defaults to the empty list. *)
    val v
      :  title:string
      -> version:string
      -> ?description:string
      -> ?servers:Server.t list
      -> unit
      -> t
  end
end

(** HTTP methods accepted by typed and runtime-only routes. [`Other] preserves
    extension methods without coupling the core to a backend library. *)
module Method : sig
  (** Supported methods, including extension methods. Compilation rejects typed
      routes whose method OpenAPI 3.1 cannot represent; backend-specific methods
      can instead be registered as runtime-only unsafe routes. *)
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

(** Backend-independent HTTP response statuses. *)
module Status : sig
  (** Statuses suitable for authentication, authorization, and other guards. *)
  type client_error =
    [ `Bad_request (** 400 *)
    | `Unauthorized (** 401 *)
    | `Payment_required (** 402 *)
    | `Forbidden (** 403 *)
    | `Not_found (** 404 *)
    | `Method_not_allowed (** 405 *)
    | `Not_acceptable (** 406 *)
    | `Proxy_authentication_required (** 407 *)
    | `Request_timeout (** 408 *)
    | `Conflict (** 409 *)
    | `Gone (** 410 *)
    | `Length_required (** 411 *)
    | `Precondition_failed (** 412 *)
    | `Request_entity_too_large (** 413 *)
    | `Request_uri_too_long (** 414 *)
    | `Unsupported_media_type (** 415 *)
    | `Requested_range_not_satisfiable (** 416 *)
    | `Expectation_failed (** 417 *)
    | `I_m_a_teapot (** 418 *)
    | `Enhance_your_calm (** 420 *)
    | `Unprocessable_entity (** 422 *)
    | `Locked (** 423 *)
    | `Failed_dependency (** 424 *)
    | `Upgrade_required (** 426 *)
    | `Precondition_required (** 428 *)
    | `Too_many_requests (** 429 *)
    | `Request_header_fields_too_large (** 431 *)
    | `No_response (** 444 *)
    | `Retry_with (** 449 *)
    | `Blocked_by_windows_parental_controls (** 450 *)
    | `Wrong_exchange_server (** 451 *)
    | `Client_closed_request (** 499 *)
    ]

  (** Every named status supported by the library, plus arbitrary numeric
      extension statuses. Compilation rejects response declarations outside
      the final HTTP range 200 through 599; informational statuses cannot be
      declared as an endpoint's final response. *)
  type t =
    [ `Code of int (** Caller-supplied numeric status. *)
    | `Continue (** 100 *)
    | `Switching_protocols (** 101 *)
    | `Processing (** 102 *)
    | `Checkpoint (** 103 *)
    | `OK (** 200 *)
    | `Created (** 201 *)
    | `Accepted (** 202 *)
    | `Non_authoritative_information (** 203 *)
    | `No_content (** 204 *)
    | `Reset_content (** 205 *)
    | `Partial_content (** 206 *)
    | `Multi_status (** 207 *)
    | `Already_reported (** 208 *)
    | `Im_used (** 226 *)
    | `Multiple_choices (** 300 *)
    | `Moved_permanently (** 301 *)
    | `Found (** 302 *)
    | `See_other (** 303 *)
    | `Not_modified (** 304 *)
    | `Use_proxy (** 305 *)
    | `Switch_proxy (** 306 *)
    | `Temporary_redirect (** 307 *)
    | `Permanent_redirect (** 308 *)
    | client_error (* 4xx; see client_error above. *)
    | `Internal_server_error (** 500 *)
    | `Not_implemented (** 501 *)
    | `Bad_gateway (** 502 *)
    | `Service_unavailable (** 503 *)
    | `Gateway_timeout (** 504 *)
    | `Http_version_not_supported (** 505 *)
    | `Variant_also_negotiates (** 506 *)
    | `Insufficient_storage (** 507 *)
    | `Loop_detected (** 508 *)
    | `Bandwidth_limit_exceeded (** 509 *)
    | `Not_extended (** 510 *)
    | `Network_authentication_required (** 511 *)
    | `Network_read_timeout_error (** 598 *)
    | `Network_connect_timeout_error (** 599 *)
    ]

  (** Converts a supported status token to its numeric HTTP code. [`Code n]
      returns [n] unchanged; declaration validation happens during compilation. *)
  val code : [< t ] -> int
end

(** Capabilities every concrete HTTP server adapter must provide. *)
module Backend : sig
  (** Minimal capability contract implemented by each HTTP adapter. Application
      code normally consumes an existing backend rather than implementing this
      signature directly. *)
  module type S = sig
    (** Native request and response values owned by the HTTP framework. *)
    type req

    (** Native response value returned by the backend. *)
    type resp

    (** Backend effect. Lwt adapters use [type 'a io = 'a Lwt.t]; direct-style
        Eio uses the identity type. *)
    type 'a io

    (** Lawful sequencing operations for [io]. Besides [return], [bind], and
        [map], this exposes [Let_syntax] for backend-independent [let%bind] and
        [let%map]. Derived collection combinators execute sequentially. *)
    module Io : Base.Monad.S with type 'a t = 'a io

    (** A backend router value accumulated by {!combine}. *)
    type app_builder

    (** Registers one already-rendered backend path and handler. *)
    val route : Method.t -> string -> (req -> resp io) -> app_builder

    (** Retrieves a router-decoded path capture. *)
    val param : req -> string -> string

    (** Retrieves all values for one query name in wire order. The DSL uses
        the full list to reject unexpected duplicates and decode repeated
        collections in order. *)
    val query : req -> string -> string list

    (** Case-insensitive lookup. For Accept, combine all field lines in wire
        order using commas. Distinguish an absent field from [Some ""]. *)
    val header : req -> string -> string option

    (** Buffers at most [max_bytes] and returns [`Too_large] on overflow.
        A transport chunk may cross the boundary; the backend must reject it
        without accumulating it or first buffering the complete request body.
        Connection draining and transport limits remain the host's concern. *)
    val body_to_string : max_bytes:int -> req -> (string, [ `Too_large ]) Result.t io

    (** Creates one buffered response. The caller supplies the complete header
        list, including [Content-Type] when the body has a representation. An
        omitted status means HTTP 200. Duplicate header names are preserved. *)
    val respond
      :  ?status:Status.t
      -> headers:(string * string) list
      -> body:string
      -> unit
      -> resp io

    (** Convenience constructors with fixed representation semantics. Empty
        responses have no [Content-Type]; string, HTML, and JSON responses use
        their canonical media types. *)
    val respond_empty : ?status:Status.t -> unit -> resp io

    (** Emits a UTF-8 plain-text response. *)
    val respond_string : ?status:Status.t -> string -> resp io

    (** Emits an HTML response using the backend's canonical HTML media type. *)
    val respond_html : ?status:Status.t -> string -> resp io

    (** Emits a JSON response using the backend's canonical JSON media type.
        [pretty] defaults to [false]; [true] selects indented JSON without changing
        its value or media type. *)
    val respond_json : ?status:Status.t -> ?pretty:bool -> Yojson.Safe.t -> resp io

    (** Combines routers while preserving declaration order. For typed
        routes, dispatch selects the first matching path among routes of the
        requested method. Runtime assembly places static paths before otherwise
        overlapping captures. Split the request path into segments before
        percent-decoding each segment once. *)
    val combine : app_builder -> app_builder -> app_builder

    (** The identity router containing no routes. *)
    val empty : app_builder
  end
end

(** A response returned by a handler violates its declared status contract. *)
module Runtime_error : sig
  (** Runtime response-contract or response-header failure. *)
  type t =
    | Undeclared_response_case of
        { meth : string
        ; path : string
        ; status : int
        ; declared : int list
        }
    (** A returned capability belongs to another declaration, even if its status
        also occurs in [declared]. The list contains numeric statuses only. *)
    | Invalid_response_header of
        { name : string
        ; reason : string
        }
    (** A header codec emitted CR, LF, or a forbidden control byte. [reason]
        describes the failure without retaining the rejected header value. *)

  (** Produces a stable diagnostic without including a rejected header value. *)
  val to_string : t -> string
end

(** Raised when a handler returns an undeclared response capability or a typed
    response header codec emits an invalid value. These are handler-contract
    failures, separate from expected request decode errors. *)
exception Runtime_error of Runtime_error.t

(** Codecs shared by path and query parameters. A codec is the single source
    for runtime parsing and the parameter's OpenAPI schema. *)
module Parameter : sig
  (** Scalar query and path codec signature. *)
  module type S = sig
    (** OCaml value parsed from one request parameter. *)
    type t

    (** Parses one percent-decoded path or query value. [Error message] is
        available to a custom decode-error policy; the default response hides
        codec diagnostics and the rejected raw value. *)
    val of_string : string -> (t, string) Result.t

    (** Schema and description used to document the decoded value. *)
    val t_jsonschema : t Json_schema.t
  end

  (** Builds a first-class codec without requiring a named module. *)
  val v
    :  schema:'a Json_schema.t
    -> ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> of_string:(string -> ('a, string) Result.t)
    -> unit
    -> (module S with type t = 'a)

  (** Identity decoder for a string, including the empty string, with a matching
      primitive schema. Constraints added to a schema are documentation and do
      not add checks to this decoder. *)
  val string
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = string)

  (** Parses a decimal OCaml integer and documents an integer schema. *)
  val int
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = int)

  (** Parses a decimal 64-bit integer and documents an int64 schema. *)
  val int64
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = int64)

  (** Parses a finite floating-point value and documents a number schema. *)
  val float
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = float)

  (** Parses only lowercase true and false. *)
  val bool
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = bool)
end

(** Typed array and object query codecs. Requiredness belongs to the URI
    declaration. *)
module Query : sig
  (** CSV uses one query occurrence; repeated preserves occurrence order.
      CSV cannot escape commas inside an individual element. *)
  type encoding =
    [ `Csv
    | `Repeated
    ]

  (** A query decoder tied to its decoded OCaml value and schema. *)
  type 'a t

  (** [`Form] reads a single comma-separated sequence of alternating keys and
      values. Commas cannot appear inside keys or values. [`Exploded keys] reads
      separate query parameters by key. [`Deep_object keys] reads [name[key]].
      Both lists must enumerate every possible key because backends only expose
      named lookups. A key must belong to at most one query argument. *)
  type object_encoding =
    [ `Form
    | `Exploded of string list
    | `Deep_object of string list
    ]

  (** Receives unique keys and percent-decoded scalar values. For exploded
      representations, no matching keys means the argument is absent.
      The decoder is responsible for required fields and value conversions. *)
  val object_
    :  encoding:object_encoding
    -> schema:'a Json_schema.t
    -> of_fields:((string * string) list -> ('a, string) Result.t)
    -> unit
    -> 'a t

  (** Builds a custom collection decoder. [of_values] receives individual
      percent-decoded elements, split on commas for CSV. Missing parameters are handled by the URI declaration; duplicate CSV
      occurrences are rejected before this decoder runs. *)
  val v
    :  encoding:encoding
    -> schema:'a list Json_schema.t
    -> of_values:(string list -> ('a list, string) Result.t)
    -> unit
    -> 'a list t

  (** Decodes each comma-separated element with the supplied scalar codec. *)
  val csv
    :  ?schema_name:string
    -> ?description:string
    -> (module Parameter.S with type t = 'a)
    -> 'a list t

  (** Decodes repeated query occurrences with the supplied scalar codec.
      An element containing a comma remains a single element. *)
  val repeated
    :  ?schema_name:string
    -> ?description:string
    -> (module Parameter.S with type t = 'a)
    -> 'a list t
end

(** A reusable reference to a documented operation in a compiled application. *)
module Operation : sig
  (** An operation reference has its own identity. Two references created with
      the same OpenAPI ID are distinct. *)
  type t

  (** Use the same reference in [documented ~operation] and in relations that
      target that operation. The supplied ID must be unique within the compiled
      application and is published as its OpenAPI [operationId]. *)
  val v : operation_id:string -> unit -> t
end

(** A typed path through a JSON record encoded with Yojson. *)
module Json_field : sig
  (** A selector from the OCaml type of the JSON body to the OCaml type of a
      selected value. The [jsonschema { fields = true }] deriver generates
      selectors that use the same wire keys as Yojson. *)
  type ('record, 'field) t

  (** Selects the whole JSON value. *)
  val root : ('a, 'a) t

  (** [compose outer inner] selects [inner] within the value selected by
      [outer]. A missing step in the encoded JSON yields an absent value. *)
  val compose : ('a, 'b) t -> ('b, 'c) t -> ('a, 'c) t

  (** Constructors used by [jsonschema { fields = true }]. *)
  module Deriver : sig
    (** [field key get] uses [get] as evidence of the OCaml field type. At
        runtime the selector reads [key] from the encoded JSON. Supply the
        unescaped key emitted by the codec. The getter is never evaluated. *)
    val field : string -> ('record -> 'field) -> ('record, 'field) t
  end
end

(** Bidirectional JSON codec for parameters, headers and bodies. *)
module Json_payload : sig
  (** Codec signature implemented by DTOs used in both request and response
      bodies. *)
  module type S = sig
    (** OCaml representation used for both request and response bodies. *)
    type t

    (** Describes the wire shape of [t]. The value generated by [jsonschema] is
        sufficient; {!Typed_endpoint.Json_schema.with_openapi} adds optional
        documentation. *)
    val t_jsonschema : t Json_schema.t

    (** Decodes one JSON value into the DTO. *)
    val of_yojson : Yojson.Safe.t -> (t, string) Result.t

    (** Encodes the DTO using the same wire shape documented by [t_jsonschema]. *)
    val to_yojson : t -> Yojson.Safe.t
  end
end

(** Bidirectional codecs and declarations for scalar HTTP headers. Header names
    are validated during compilation; values emitted by responses are rejected
    at runtime if they contain CR, LF, or another forbidden control character. *)
module Header : sig
  (** Codec for one header value and the schema exposed in OpenAPI. *)
  module type S = sig
    (** OCaml value represented by one header field. *)
    type t

    (** Parses one incoming header value. *)
    val of_string : string -> (t, string) Result.t

    (** Formats a typed value for a response header. *)
    val to_string : t -> string

    (** Associates the header value type with its schema and documentation. *)
    val t_jsonschema : t Json_schema.t
  end

  (** Creates a first-class bidirectional codec for a header value. *)
  val v
    :  schema:'a Json_schema.t
    -> ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> of_string:(string -> ('a, string) Result.t)
    -> to_string:('a -> string)
    -> unit
    -> (module S with type t = 'a)

  (** Creates a string header codec. *)
  val string
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = string)

  (** Creates an integer header codec. *)
  val int
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = int)

  (** Creates an int64 header codec. *)
  val int64
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = int64)

  (** Creates a boolean header codec. *)
  val bool
    :  ?schema_name:string
    -> ?tags:string list
    -> ?description:string
    -> unit
    -> (module S with type t = bool)

  (** Typed declaration of a named header and its codec. *)
  type 'a t

  (** Creates a required header declaration, which contributes ['a] to the
      handler argument list when used as a request header. *)
  val required : string -> (module S with type t = 'a) -> 'a t

  (** An optional header contributes ['a option] to the handler argument list
      and is omitted from a response when its value is [None]. *)
  val optional : string -> (module S with type t = 'a) -> 'a option t

  (** Each header carries one JSON value, documented as [application/json] content. *)
  val required_json : string -> (module Json_payload.S with type t = 'a) -> 'a t

  (** An absent header is distinct from a present JSON [null]. *)
  val optional_json : string -> (module Json_payload.S with type t = 'a) -> 'a option t
end

(** JSON request-payload codec signature consumed by {!Make.Request.json}. *)
module Request_payload : sig
  (** Codec signature implemented by JSON request DTOs. Its decoder runs only
      after media type, body-size, and JSON syntax checks have succeeded. *)
  module type S = sig
    (** OCaml representation decoded from the JSON body. *)
    type t

    (** Describes the wire shape of [t]. The value generated by [jsonschema] is
        sufficient; {!Typed_endpoint.Json_schema.with_openapi} adds optional
        documentation. *)
    val t_jsonschema : t Json_schema.t

    (** Decodes one already-parsed JSON value into the request DTO. *)
    val of_yojson : Yojson.Safe.t -> (t, string) Result.t
  end
end

(** JSON response-payload codec signature consumed by {!Make.Response.json}. *)
module Response_payload : sig
  (** Codec signature implemented by JSON response DTOs. The declared schema
      must describe the value emitted by [to_yojson]. *)
  module type S = sig
    (** OCaml representation encoded in the JSON body. *)
    type t

    (** Describes the wire shape of [t]. The value generated by [jsonschema] is
        sufficient; {!Typed_endpoint.Json_schema.with_openapi} adds optional
        documentation. *)
    val t_jsonschema : t Json_schema.t

    (** Encodes the response DTO as its declared JSON wire shape. *)
    val to_yojson : t -> Yojson.Safe.t
  end
end

(** Failures from decoding request parameters and bodies. *)
module Decode_error : sig
  (** Parameter validation completes before the handler receives any
      arguments. Body validation runs on the handler's first call to
      {!Make.Request_body.read}. The constructor
      determines whether a rejection returns 400, 413, or 415. Applications
      configure its response payload through {!Make.Decode_error_response}. *)
  type t =
    | Invalid_parameter of
        { source : [ `Path | `Query | `Header ]
        ; name : string
        ; value : string
        ; error : string
        }
    (** A supplied parameter failed its codec; maps to HTTP 400. Raw values and
        diagnostics are retained for custom policies, not exposed by default. *)
    | Missing_parameter of
        { source : [ `Path | `Query | `Header ]
        ; name : string
        } (** A required parameter was absent; maps to HTTP 400. *)
    | Duplicate_parameter of
        { source : [ `Query ]
        ; name : string
        }
    (** A query name that expects one value occurred more than once. This
        includes the wire names of exploded or deep-object properties.
        Maps to HTTP 400. Repeated collections allow multiple occurrences. *)
    | Invalid_json of { error : string }
    (** The bounded request body is not syntactically valid JSON; HTTP 400. *)
    | Invalid_body of { error : string }
    (** The selected payload decoder rejected the body; HTTP 400. *)
    | Unsupported_media_type of
        { expected : string list
        ; actual : string option
        }
    (** Content-Type is absent or incompatible with the declaration; HTTP 415.
        Rejection happens before reading the body. *)
    | Body_too_large of { max_bytes : int }
    (** The body exceeded its configured byte limit; HTTP 413. *)
end

(** Backend-independent request decoders for use with [Request.one_of]. Their
    media types and wire schemas also describe the request body in OpenAPI. *)
module Decoder : sig
  (** Application-supplied decoder for a single media type. *)
  module type S = sig
    (** OCaml value produced by decoding the wire representation. *)
    type t

    (** Concrete media type without parameters or wildcards. Compilation
        validates the name and matching ignores case. *)
    val content_type : string

    (** Describes the wire representation consumed by [decode]. *)
    val schema : t Json_schema.t

    (** Decodes the original body bytes after media type and size validation.
        An [Error] is exposed to the decode-error policy as [Invalid_body]. *)
    val decode : string -> (t, string) Result.t
  end

  (** Buffered decoder indexed by its result type, with its wire contract. *)
  type 'a t

  (** Packages an application decoder with the media type and schema it declares. *)
  val custom : (module S with type t = 'a) -> 'a t

  (** Parses the body with Yojson and then invokes the DTO decoder.
      [media_types] defaults to [application/json]. An explicit list must
      be non-empty and contain concrete [application/json] or
      [application/subtype+json] types without parameters. [Request.one_of]
      rejects duplicates after lowercasing, including within one decoder. *)
  val json
    :  ?media_types:string list
    -> (module Request_payload.S with type t = 'a)
    -> 'a t

  (** Maps a successful value without changing the wire schema. *)
  val map : 'a t -> f:('a -> 'b) -> 'b t
end

(** Backend-independent encoders for [Response.negotiate]. Each encoder
    describes one representation in OpenAPI. Encoding functions should be pure. *)
module Encoder : sig
  (** Application-supplied encoder for a single media type. *)
  module type S = sig
    (** OCaml payload consumed by the encoder. *)
    type t

    (** Concrete media type without parameters or wildcards. Compilation
        validates the name and the response uses its lowercase form. *)
    val content_type : string

    (** Describes the wire representation emitted by [encode]. *)
    val schema : t Json_schema.t

    (** Serializes the payload to a buffered byte string for the response body. *)
    val encode : t -> string
  end

  (** Buffered encoder indexed by its input type, with its wire contract. *)
  type 'a t

  (** Uses the application encoder's bytes directly with its lowercase
      declared media type. *)
  val custom : (module S with type t = 'a) -> 'a t

  (** Encodes the DTO through Yojson. The media type defaults to
      [application/json] and can be a concrete [application/subtype+json] type. *)
  val json : ?content_type:string -> (module Response_payload.S with type t = 'a) -> 'a t

  (** Emits UTF-8 text with [charset=utf-8] and a string schema in OpenAPI.
      The media type defaults to [text/plain]. *)
  val text : ?content_type:string -> encode:('a -> string) -> unit -> 'a t

  (** Emits opaque bytes with a binary string schema in OpenAPI. The media
      type defaults to [application/octet-stream]. *)
  val binary : ?content_type:string -> encode:('a -> string) -> unit -> 'a t
end

(** Pure origin-relative URL primitives shared by generated and handwritten routes.
    Supply decoded capture and query values. Only literals may contain escapes. *)
module Request_target : sig
  type wire_value =
    | Absent
    | Scalar of string
    | Collection of string list
    | Fields of (string * string) list

  type error =
    | Invalid_static_segment of string
    | Missing_encoder of string
    | Invalid_path_value of string
    | Invalid_query_collection of string

  type target = (string, error) Result.t

  val static_segment : string -> target
  val capture_string : string -> string -> target

  val query_fields
    :  string
    -> [ `Json
       | `Csv
       | `Repeated
       | `Object of [ `Form | `Exploded of string list | `Deep_object of string list ]
       ]
         option
    -> wire_value
    -> (string list, error) Result.t

  val render_target : string list -> string list -> string
end

(** Specializes the endpoint DSL to a backend while preserving its native
    effect and application-builder types. *)
module Make (B : Backend.S) : sig
  (** Backend effect operations re-exported for handlers and injected
        services. Open [Io.Let_syntax] to use [ppx_let]. *)
  module Io : Base.Monad.S with type 'a t = 'a B.io

  (** Existential handler result retaining the exact case/payload pairing. *)
  type reply

  (** A request-scoped, memoized body decoder. [read] starts validation and
      bounded reading on its first call; later calls reuse the same result.
      [reject] applies the endpoint, group, or compile decode-error policy. *)
  module Request_body : sig
    (** A request-local handle. The underlying body is read at most once. *)
    type 'a t

    (** A body validation failure. Convert it to [Decode_error.t] when
        application logic needs to inspect the reason. *)
    type error

    (** Validates the media type, reads within the declared limit, and decodes
        on the first call. Subsequent calls return the same effect/result. *)
    val read : 'a t -> ('a, error) Result.t B.io

    (** Renders a failure with the route's resolved decode-error policy. *)
    val reject : error -> reply B.io

    (** Exposes the structured failure without including the raw body. *)
    val to_decode_error : error -> Decode_error.t
  end

  (** Request-body declarations and runtime decoding. All buffered
      bodies inherit the application limit from {!compile}, defaulting to
      1,048,576 bytes when neither limit is set. An explicit positive endpoint
      limit can tighten the application limit.
      Declaring a body is lazy: the handler must call {!Request_body.read} to
      perform media-type, size, and payload validation. *)
  module Request : sig
    (** Runtime request decoding paired with its OpenAPI request-body
            contract. *)
    type _ t

    (** A request without a body. The handler receives [()]. *)
    val empty : unit t

    (** On [Request_body.read], requires a JSON media type, buffers within
        [max_body_bytes], and invokes the DTO decoder. [media_types] defaults
        to [["application/json"]]. An explicit list is lowercased, sorted, and
        deduplicated for matching and OpenAPI rendering. Invalid media types
        are rejected by [compile]. *)
    val json
      :  ?max_body_bytes:int
      -> ?media_types:string list
      -> (module Request_payload.S with type t = 'a)
      -> 'a Request_body.t t

    (** A single raw-byte decoder. Its [Error] becomes [Invalid_body]. *)
    val custom
      :  ?max_body_bytes:int
      -> (module Decoder.S with type t = 'a)
      -> 'a Request_body.t t

    (** Selects exactly one decoder by Content-Type on the first read.
        Matching ignores case and Content-Type parameters. Missing or
        unsupported types yield 415 before buffering. Media types must be
        unique after normalization. OpenAPI uses the first decoder's
        description and each media type's own schema. *)
    val one_of
      :  ?max_body_bytes:int
      -> 'a Decoder.t
      -> 'a Decoder.t list
      -> 'a Request_body.t t

    (** A text body. [content_type] defaults to [text/plain] and must be a
        concrete media type without parameters. The incoming Content-Type
        is matched case-insensitively, ignoring parameters.
        [description] defaults to the empty string. *)
    val text
      :  ?max_body_bytes:int
      -> ?content_type:string
      -> ?description:string
      -> unit
      -> string Request_body.t t

    (** An opaque byte string. [content_type] defaults to [application/octet-stream]
        and must be a concrete media type without parameters. [Request_body.read]
        ignores parameters and case when checking the incoming Content-Type.
        [description] defaults to the empty string. *)
    val binary
      :  ?max_body_bytes:int
      -> ?content_type:string
      -> ?description:string
      -> unit
      -> string Request_body.t t
  end

  (** A relation indexed by the complete response value, including any
      header pairs. Construct it with {!Relation.v}. *)
  type 'response relation

  (** Response-body declarations and typed response cases. *)
  module Response : sig
    (** Runtime response encoding paired with its OpenAPI content contract. *)
    type 'a t

    (** A typed response capability passed positionally to the handler. Its
            first parameter carries the declared status variant and its second
            parameter carries the payload type. *)
    type (+'status, 'payload) case constraint 'status = [< Status.t ]

    (** Declares the exact JSON wire type returned by the handler. [description]
        overrides the DTO description for this response only, including an
        explicitly empty string. Omission preserves the schema description,
        which defaults to the empty string. The DTO schema, component name,
        and runtime encoder are unchanged. [content_type] defaults to
        [application/json] and also accepts concrete [application/subtype+json]
        media types without parameters. *)
    val json
      :  ?content_type:string
      -> ?description:string
      -> (module Response_payload.S with type t = 'a)
      -> 'a t

    (** Sends the encoder output as-is, independently of Accept. [description]
        defaults to the schema's description. *)
    val custom : ?description:string -> (module Encoder.S with type t = 'a) -> 'a t

    (** Selects the success representation from Accept after resolving the
        context and validating request parameters. The handler receives its
        first argument only after selection succeeds.
        The default is used when Accept is absent and leads the server's
        preference order for ties. Even an empty alternatives list enables
        negotiation. With no acceptable representation, the core responds with
        HTTP 406 and a JSON [available] list of media types in server order.

        Compilation requires distinct media types and permits negotiation
        on the sole explicit 2xx response. Guard and decode-error responses
        use fixed representations. Negotiation reserves status 406 and the
        Vary header. All core responses for the operation carry
        [Vary: Accept]. [description] defaults to the default encoder's
        description. *)
    val negotiate
      :  ?description:string
      -> default:'a Encoder.t
      -> 'a Encoder.t list
      -> 'a t

    (** Declares UTF-8 text. [content_type] defaults to [text/plain] and must
        be a concrete media type without parameters. The response header adds
        [charset=utf-8] to the declared media type. [description] defaults to
        the empty string. *)
    val text : ?content_type:string -> ?description:string -> unit -> string t

    (** Emits a fully buffered byte string unchanged, without adding a charset.
        [content_type] defaults to [application/octet-stream] and must be a
        concrete media type without parameters, e.g. [application/zip]. The
        header and OpenAPI use its lowercase form. [description] defaults to
        the empty string. *)
    val binary : ?content_type:string -> ?description:string -> unit -> string t

    (** Declares a body-less response, for example a [`No_content] case.
        [description] defaults to the empty string, which is retained in the
        required OpenAPI response field. *)
    val empty : ?description:string -> unit -> unit t

    (** Adds a named OpenAPI link to this response. The name must be unique
        within this status and contain only letters, digits, dots, underscores,
        or hyphens. This declaration affects the OpenAPI document. *)
    val with_link : name:string -> Openapi.Link.t -> 'a t -> 'a t

    (** Attaches a relation to an explicit response case and publishes its
        OpenAPI Link. Add the relation after declaring all response headers,
        lifting it over those same declarations with [Relation.under_header].
        The handler chooses where to place the resulting URL in its response. *)
    val with_relation : 'a relation -> 'a t -> 'a t

    (** Adds one required or optional typed header. The resulting response
            value is [(header, body)]; multiple calls nest pairs from the
            outside in and preserve declaration order on the wire. *)
    val with_header : 'header Header.t -> 'body t -> ('header * 'body) t
  end

  (** A response declaration chain. ['handler] is the handler before its
          positional response capabilities are supplied; ['terminal] is the
          remaining handler after all capabilities have been supplied. *)
  type ('handler, 'terminal) responses

  (** Associates one HTTP status with its payload codec and adds its typed
          capability as the next positional handler argument. *)
  val case
    :  ([< Status.t ] as 'status)
    -> 'a Response.t
    -> (('status, 'a) Response.case -> 'terminal, 'terminal) responses

  (** Combines declarations from left to right. The handler receives their
          capabilities in the same order. *)
  val ( <|> )
    :  ('handler, 'middle) responses
    -> ('middle, 'terminal) responses
    -> ('handler, 'terminal) responses

  (** Returns a response through [case]. Case membership is verified before
          rendering; the backend effect is returned directly for ergonomic
          handler branches. *)
  val respond : ('status, 'a) Response.case -> 'a -> reply B.io

  (** Typed values and guards resolved before request decoding. *)
  module Context : sig
    (** A typed computation performed once before parameter and body
            decoding. Contexts form an applicative: their complete structure is
            known before a request is handled, so runtime resolution and the
            corresponding OpenAPI responses and security requirements stay in
            sync.

            Binary combinators resolve from left to right and stop at the first
            rejection. Declared responses from every operand are retained, and
            their security alternatives are combined as logical AND. *)
    type 'a t

    (** Standard applicative operations. In particular, [return] injects an
            application value, [all] collects a homogeneous list of contexts,
            and [all_unit] sequences independent guards. This interface does not
            provide [bind], because request-dependent context structure could
            not be described completely in OpenAPI. *)
    include Base.Applicative.S with type 'a t := 'a t

    (** Syntax support for [let%map] and simultaneous [and] bindings from
            [ppx_let]. Bindings retain left-to-right resolution order. *)
    module Let_syntax : sig
      (** Injects a value without reading the request or declaring a rejection. *)
      val return : 'a -> 'a t

      (** Maps a successful context value without changing its declared failures
          or security requirements. *)
      val ( >>| ) : 'a t -> ('a -> 'b) -> 'b t

      (** Resolves the function context before its argument. The first rejection
          stops runtime resolution; both contracts remain documented. *)
      val ( <*> ) : ('a -> 'b) t -> 'a t -> 'b t

      (** Resolves a unit context before the value context and keeps the latter
          value. Rejection short-circuits from left to right. *)
      val ( *> ) : unit t -> 'a t -> 'a t

      (** Resolves a value context before a unit context and keeps the former
          value. Rejection short-circuits from left to right. *)
      val ( <* ) : 'a t -> unit t -> 'a t

      (** Nested syntax required by ppx_let for applicative contexts. *)
      module Let_syntax : sig
        (** Returns a context containing one value. *)
        val return : 'a -> 'a t

        (** Maps over the value produced by a context. *)
        val map : 'a t -> f:('a -> 'b) -> 'b t

        (** Resolves both contexts from left to right. *)
        val both : 'a t -> 'b t -> ('a * 'b) t

        (** Marker module used by ppx_let to open the right-hand side. *)
        module Open_on_rhs : sig end
      end
    end

    (** The raw backend request. Attach it with {!Group.make_with_context}
        when framework-neutral dependencies are insufficient. *)
    val request : B.req t
  end

  (** Constructors for application-wide and request-scoped dependencies. *)
  module Dependency : sig
    (** Injects an immutable application dependency into every request. *)
    val value : 'a -> 'a Context.t

    (** Resolves a request-scoped dependency before request decoding. *)
    val of_request : (B.req -> 'a B.io) -> 'a Context.t
  end

  (** Authentication and authorization checks represented in the route contract. *)
  module Guard : sig
    (** Builds a guard whose successful typed context is passed to the handler.
            Rejections are rendered with [response] and included in OpenAPI.
            Entries in [security] are OpenAPI alternatives (OR). Compose guards
            with {!Context.both} to require all of them (AND). *)
    val v
      :  ?security:Security.requirement list
      -> status:Status.client_error
      -> response:'error Response.t
      -> check:(B.req -> ('context, 'error) Result.t B.io)
      -> unit
      -> 'context Context.t

    (** Authentication-specific name for {!v}. A successful check returns
            a typed principal which can be combined with request-scoped
            dependencies through {!Context}. *)
    val authenticate
      :  ?security:Security.requirement list
      -> status:Status.client_error
      -> response:'error Response.t
      -> check:(B.req -> ('identity Principal.t, 'error) Result.t B.io)
      -> unit
      -> 'identity Principal.t Context.t
  end

  (** Policies for rendering failures produced during automatic request decoding. *)
  module Decode_error_response : sig
    (** Rendering policy for parameter failures and rejected request bodies. *)
    type t

    (** A payload and its typed mapping, paired without erasing their relationship. *)
    type case

    (** Maps a decode error to the payload required by a fixed [response].
        The error still determines the HTTP status. *)
    val case : response:'a Response.t -> map:(Decode_error.t -> 'a) -> case

    (** The sanitized built-in JSON response for use alongside custom cases. *)
    val default_case : case

    (** Selects the payload by the fixed decode-error status. Only reachable
        statuses are published. Existing endpoint/group/compile precedence applies. *)
    val by_status
      :  bad_request:case
      -> request_entity_too_large:case
      -> unsupported_media_type:case
      -> t

    (** Safe built-in policy used when no endpoint, group, or compile-level
            override is supplied. It returns a JSON object with a stable [code]
            category and sanitized [message], omits decoder diagnostics and
            rejected raw values, and uses the [TypedEndpointDecodeError]
            component schema. *)
    val default : t

    (** Defines one typed JSON shape for parameter, media type, size, and body
        decode failures. Runtime selects the fixed 400, 413, or 415 status.
        OpenAPI declares every status reachable by the endpoint. *)
    val json
      :  payload:(module Response_payload.S with type t = 'a)
      -> map:(Decode_error.t -> 'a)
      -> t

    (** Overrides OpenAPI descriptions for reachable automatic decode-error
        statuses. [None] preserves the policy's original description; [Some ""]
        preserves an explicit empty description. The function is used during
        compilation, never while rendering an HTTP response, and must be pure
        and deterministic. A subsequent call
        replaces the previous override. Explicit endpoint responses retain
        precedence when merged with automatic responses of the same status.
        Policy selection, statuses, mapping, and runtime bodies are unchanged. *)
    val with_description : (Status.client_error -> string option) -> t -> t
  end

  (** An existential route whose handler types remain checked at creation. *)
  type route

  (** A route-aware runtime wrapper. It runs only after a route has
          matched. The first interceptor in a compile list is the outermost
          wrapper. *)
  type interceptor =
    route_info:Route_info.t -> request:B.req -> next:(unit -> B.resp B.io) -> B.resp B.io

  (** A collection of routes sharing metadata and an optional context. *)
  module Group : sig
    (** Abstract route-group value consumed by {!compile}. *)
    type t

    (** Creates a group of runtime-only routes from {!Unsafe.route} with shared
        metadata. [prefix] contains static path segments. Raw handlers own
        request decoding, so [decode_error] has no effect on them.
        [description] defaults to the empty string. *)
    val make
      :  ?prefix:string list
      -> ?decode_error:Decode_error_response.t
      -> ?summary:string
      -> ?tags:string list
      -> ?deprecated:bool
      -> ?description:string
      -> route list
      -> t

    (** An endpoint declaration waiting for a group-owned context. The type
            parameter prevents attaching a context of another type. *)
    type 'context route

    (** Attaches one typed context to every route finalized with [==>]. The
        matched route resolves the context, and every attached OpenAPI
        operation includes its guard responses and security requirements.
        [prefix] contains static path segments. [decode_error] overrides the
        application policy unless the endpoint supplies its own policy.
        [description] defaults to the empty string. *)
    val make_with_context
      :  ?prefix:string list
      -> ?decode_error:Decode_error_response.t
      -> ?summary:string
      -> ?tags:string list
      -> ?deprecated:bool
      -> ?description:string
      -> context:'context Context.t
      -> 'context route list
      -> t
  end

  (** A named typed path or query argument. The URI-first DSL's abstract
          phase types enforce the declaration order path -> query -> headers ->
          documentation -> request -> responses -> handler. The operator
          determines an argument's location and whether it is optional. *)
  type ('a, 'kind) argument

  (** Associates a path or query name with a typed scalar codec. *)
  val arg : string -> (module Parameter.S with type t = 'a) -> ('a, [ `Scalar ]) argument

  (** One JSON value in a path segment or a query occurrence. OpenAPI describes
      it with [content] and the same codec supplies the encoder for {!Href.of_uri}. *)
  val json_arg
    :  string
    -> (module Json_payload.S with type t = 'a)
    -> ('a, [ `Scalar ]) argument

  (** Like {!arg}, with an encoder supplying the decoded wire value for {!Href.of_uri}.
      Its result should be accepted by the decoder. *)
  val arg_with_encoder
    :  to_string:('a -> string)
    -> string
    -> (module Parameter.S with type t = 'a)
    -> ('a, [ `Scalar ]) argument

  (** Associates a query name with a codec and its wire encoding.
      Use [/!] for required values or [/?] for optional values. Query-only
      arguments cannot be used with [/:]. *)
  val query_arg : string -> 'a Query.t -> ('a, [ `Query ]) argument

  (** Like {!query_arg}, with an encoder supplying individual decoded elements
      for {!Href.of_uri}. *)
  val query_arg_with_encoder
    :  to_values:('a list -> string list)
    -> string
    -> 'a list Query.t
    -> ('a list, [ `Query ]) argument

  (** URI under construction, indexed by its legal declaration phase. *)
  type ('phase, 'handler, 'terminal) uri

  (** URI closed with operation documentation. *)
  type ('handler, 'terminal) documented

  (** Documented URI with its request-body contract attached. *)
  type ('handler, 'terminal, 'request) requested

  (** Complete endpoint declaration ready to receive its handler. *)
  type ('handler, 'terminal, 'request) ready

  (** Starts a path for an arbitrary backend method. *)
  val meth : Method.t -> ([ `Path ], 'terminal, 'terminal) uri

  (** Starts a GET route. *)
  val get : ([ `Path ], 'terminal, 'terminal) uri

  (** Starts a POST route. *)
  val post : ([ `Path ], 'terminal, 'terminal) uri

  (** Starts a PUT route. *)
  val put : ([ `Path ], 'terminal, 'terminal) uri

  (** Starts a DELETE route. *)
  val delete : ([ `Path ], 'terminal, 'terminal) uri

  (** Starts a PATCH route. *)
  val patch : ([ `Path ], 'terminal, 'terminal) uri

  (** Appends a static segment. Static and captured segments are no
            longer accepted after the first query parameter. *)
  val ( / )
    :  ([ `Path ], 'handler, 'terminal) uri
    -> string
    -> ([ `Path ], 'handler, 'terminal) uri

  (** Appends a required captured path segment. *)
  val ( /: )
    :  ([ `Path ], 'handler, 'value -> 'terminal) uri
    -> ('value, [ `Scalar ]) argument
    -> ([ `Path ], 'handler, 'terminal) uri

  (** Appends an optional scalar or collection query parameter. Absence produces
      [None]; a present but empty value is passed to the codec. *)
  val ( /? )
    :  ([< `Path | `Query ], 'handler, 'value option -> 'terminal) uri
    -> ('value, [< `Scalar | `Query ]) argument
    -> ([ `Query ], 'handler, 'terminal) uri

  (** Appends a required scalar or collection query parameter. *)
  val ( /! )
    :  ([< `Path | `Query ], 'handler, 'value -> 'terminal) uri
    -> ('value, [< `Scalar | `Query ]) argument
    -> ([ `Query ], 'handler, 'terminal) uri

  (** Appends a required or optional typed request header. Path and query
            operators are no longer available after this stage. *)
  val header
    :  'value Header.t
    -> ([< `Path | `Query | `Header ], 'handler, 'value -> 'terminal) uri
    -> ([ `Header ], 'handler, 'terminal) uri

  (** Builds origin-relative HTTP targets from typed path and query arguments. *)
  module Href : sig
    (** Failures encoding a typed URI. The payload identifies the offending
        literal segment or names the relevant path or query parameter. *)
    type error =
      | Invalid_static_segment of string
      (** A literal or prefix segment is invalid in an origin-relative target. *)
      | Missing_encoder of string
      (** The argument declaration has no encoder for producing a URI. *)
      | Invalid_path_value of string
      (** The path value encodes as an empty segment, a dot segment, or [/]. *)
      | Invalid_query_collection of string
      (** The query value cannot be encoded with the declared collection format. *)

    (** An origin-relative HTTP request target or an encoding error. *)
    type target = (string, error) Result.t

    (** Returns a curried function taking the URI's path and query arguments in
        declaration order. With no arguments, it returns the target directly.
        Pass the same [prefix] as the destination group. Name a parameterized
        URI in a function such as [let pet () = get / "pets" /: id] to use it
        with both [of_uri] and [documented].

        Encoders supply decoded strings and this function percent-encodes them.
        An optional [None] is omitted. Captures cannot be empty or dot segments.
        A segment consisting solely of a slash is rejected, including a static
        [%2F], because URI normalization can turn it into a path separator.
        Present query collections must contain at least one element and CSV
        elements cannot contain commas. Static segments may contain existing
        percent escapes. *)
    val of_uri : ?prefix:string list -> ([< `Path | `Query ], 'args, target) uri -> 'args
  end

  (** Builds origin-relative URLs and OpenAPI Links from shared typed bindings.
      Attach a relation with {!Response.with_relation} and obtain a request
      scope with {!Relation.context} to resolve it in a handler. *)
  module Relation : sig
    (** Typed references to path and query declarations. *)
    module Param : sig
      (** The parameter's declaration identity, location, and requiredness.
          ['a] is the OCaml value type at that location. *)
      type 'a t

      (** An existential pair of a target parameter and a value of its type.
          Used to supply heterogeneous values to [Relation.build_response]. *)
      type packed_value

      (** Refers to a path capture declared with [/:]. Pass the same argument
          value that appears in the URI declaration. *)
      val path : ('a, [ `Scalar ]) argument -> 'a t

      (** Refers to a required query parameter declared with [/!]. *)
      val query : ('a, 'kind) argument -> 'a t

      (** Refers to an optional query parameter declared with [/?]. [None]
          represents omission of the query parameter. *)
      val optional_query : ('a, 'kind) argument -> 'a option t

      (** Supplies a known value of a response-sourced target parameter for
          [Relation.build_response]. Use the parameter reference from the
          binding. *)
      val value : 'a t -> 'a -> packed_value
    end

    (** Origins of parameter values shared by the URL and OpenAPI Link. *)
    module Source : sig
      (** A source indexed by the response value it can read and the OCaml type
          of the value it supplies. *)
      type ('response, 'value) t

      (** Reads the given path or query declaration from the current request.
          A query collection is split according to the source declaration
          before rendering it in the target query format. *)
      val request : 'value Param.t -> ('response, 'value) t

      (** Selects a value from a fixed {!Response.json} response and publishes
          its JSON Pointer in OpenAPI. An omitted field is absent. A present
          value must be a non-null scalar or an array of non-null scalars
          compatible with the target parameter. *)
      val response_body : ('response, 'value) Json_field.t -> ('response, 'value) t

      (** Reads the encoded value of the same header declaration used in the
          response case. An optional header with value [None] is absent. *)
      val response_header : 'value Header.t -> ('response, 'value) t

      (** Uses the codec's JSON encoding as a constant. Compilation rejects
          top-level string constants that could be interpreted as OpenAPI
          runtime expressions. *)
      val literal
        :  (module Response_payload.S with type t = 'value)
        -> 'value
        -> ('response, 'value) t

      (** Adapts a source to an optional target while preserving its wire
          value, absence, and OpenAPI expression. *)
      val some : ('response, 'value) t -> ('response, 'value option) t

      (** Adapts an optional source to a required target. Resolving the
          relation fails when the source is absent. *)
      val require : ('response, 'value option) t -> ('response, 'value) t
    end

    (** A typed assignment from a source to one target parameter. *)
    type 'p binding

    (** A named transition with bindings for the target operation. ['p] is
        the value accepted by the source response case. *)
    type 'p t = 'p relation

    (** The current request and the route catalogue of its compiled application. *)
    type scope

    (** Failures from resolving a relation or constructing a response. *)
    type error =
      | Foreign_case
      (** The response case is outside this request's declarations or the
          relation is attached to a different case. *)
      | Missing_response
      (** A binding reads the response body or headers and no response value
          was supplied. *)
      | Invalid_source of string
      (** The source could not supply a wire value. The string describes the
          problem, such as an unsupported JSON value. *)
      | Invalid_parameter of
          { name : string
          ; reason : string
          }
      (** The target parameter is missing a required value or rejected its
          representation. [name] is qualified with [path.] or [query.]. *)
      | Missing_encoder of string
      (** [build_response] needs an encoder for a supplied target value. *)
      | Invalid_values of string
      (** [build_response] received a missing, duplicate, or unexpected
          assignment for the named target parameter. *)
      | Invalid_href of Href.error
      (** The path or query value has no supported URL representation. *)
      | Shadowed of string
      (** Another typed route of the target method takes precedence for
          this URL path. *)
      | Response_mismatch of
          { expected : string
          ; actual : string
          }
      (** [build_response] constructed [expected] from the supplied values.
          Resolving the encoded response instead produced [actual]. *)

    (** A resolved origin-relative HTTP request target and its method. *)
    type resolved =
      { href : string
      ; method_ : Method.t
      }

    (** Supplies a target operation parameter from a source of the same OCaml type. *)
    val parameter : target:'a Param.t -> ('p, 'a) Source.t -> 'p binding

    (** [v ~name ~target bindings] declares a link to a registered operation.
        [name] follows {!Response.with_link}'s naming rules. Compilation checks
        that bindings refer to the original parameter declarations and supply
        exactly one value source for every required path or query parameter.
        Unbound optional parameters are omitted. *)
    val v : name:string -> target:Operation.t -> 'p binding list -> 'p t

    (** Lifts a relation over a response header, giving it the payload type
        produced by {!Response.with_header}. Lift over every declared header
        in the same order and use the same header declarations. Attach the
        final relation after adding those headers to the response. *)
    val under_header : 'h Header.t -> 'p t -> ('h * 'p) t

    (** Supplies a request's relation scope to a handler. Compose with other
        executable context dependencies using {!Context.both}. *)
    val context : scope Context.t

    (** Resolves the relation attached to [case] using this application's
        group prefixes and route order. When a binding reads the response,
        pass the complete [response] value as it would be passed to {!respond}.
        Absent optional query values are omitted. The target decoders check
        the supplied path and query values before rendering.

        Static segments that decode to a slash or start with a capture or
        wildcard marker are unsupported. Route selection checks cover typed
        routes. The caller supplies any request body, headers, and credentials
        needed to invoke the destination. *)
    val resolve
      :  scope
      -> case:('s, 'p) Response.case
      -> ?response:'p
      -> 'p t
      -> (resolved, error) Result.t

    (** Returns the URL component of {!resolve}. The same response and
        routing requirements apply. *)
    val href
      :  scope
      -> case:('s, 'p) Response.case
      -> ?response:'p
      -> 'p t
      -> (string, error) Result.t

    (** Constructs a response that needs its own link before it can be encoded.
        Supply one {!Param.value} in [values] per response-sourced binding,
        including [None] for an omitted optional query. Request and literal
        bindings are resolved directly. Present supplied values need target
        encoders from {!arg_with_encoder} or {!query_arg_with_encoder}.

        After a URL is successfully constructed, [make] is called once with
        that URL and returns the complete response value. The encoded response
        must resolve to the same URL. The handler places the URL in its body or
        headers and passes the resulting value to {!respond}. Use deterministic
        response codecs so that verification and sending see the same values. *)
    val build_response
      :  scope
      -> case:('s, 'p) Response.case
      -> 'p t
      -> values:Param.packed_value list
      -> make:(string -> 'p)
      -> ('p, error) Result.t
  end

  (** Closes URI construction and records endpoint metadata. [operation]
      registers an {!Operation.t} for use by relations and supplies the
      OpenAPI [operationId]. Set either [operation] or [operation_id] for an
      endpoint that declares an ID. *)
  val documented
    :  ?summary:string
    -> ?tags:string list
    -> ?deprecated:bool
    -> ?operation:Operation.t
    -> ?operation_id:string
    -> ?description:string
    -> ?decode_error:Decode_error_response.t
    -> ([< `Path | `Query | `Header ], 'handler, 'terminal) uri
    -> ('handler, 'terminal) documented

  (** Adds the only request-body declaration and advances to responses. *)
  val accepts
    :  'request Request.t
    -> ('handler, 'terminal) documented
    -> ('handler, 'terminal, 'request) requested

  (** Adds one or more typed response cases and advances to a
            handler-ready route. *)
  val returns
    :  ('response_handler, 'terminal) responses
    -> ('handler, 'response_handler, 'request) requested
    -> ('handler, 'terminal, 'request) ready

  (** Finalizes an endpoint whose handler receives its group context before
      the request body. Use {!Group.make_with_context} with [Context.return ()]
      when no dependencies are needed. *)
  val ( ==> )
    :  ('handler, 'context -> 'request -> reply B.io, 'request) ready
    -> 'handler
    -> 'context Group.route

  (** Escape hatch for backend-specific routes excluded from the contract. *)
  module Unsafe : sig
    (** Adds a runtime-only route that is deliberately absent from OpenAPI. *)
    val route : meth:Method.t -> path:string -> handler:(B.req -> B.resp B.io) -> route
  end

  (** Errors that prevent route compilation. *)
  module Compile_error : sig
    (** Static contract violations found before a backend application or
            OpenAPI document is exposed. Errors are accumulated when possible. *)
    type t =
      | Duplicate_route of
          { meth : string
          ; path : string
          }
      (** Two routes have the same method and fully prefixed path, including
          runtime-only routes. *)
      | Ambiguous_route of
          { meth : string
          ; path : string
          ; conflicts_with : string
          }
      (** A route has the same method and capture shape as another route,
              so neither a runtime router nor OpenAPI can distinguish them. *)
      | Invalid_group_prefix_segment of string
      (** A group prefix is not a single static URL segment. *)
      | Invalid_route_path of
          { meth : string
          ; path : string
          } (** A typed route is not canonical or contains wildcard syntax. *)
      | Invalid_openapi_method of
          { meth : string
          ; path : string
          } (** A typed route uses a method OpenAPI 3.1 cannot describe. *)
      | Mismatched_path_parameters of
          { meth : string
          ; path : string
          ; declared : string list
          ; captures : string list
          } (** The rendered capture names differ from the typed parameters. *)
      | Duplicate_operation_id of string
      (** An explicit OpenAPI operation ID is shared by multiple endpoints. *)
      | Conflicting_operation_id of
          { meth : string
          ; path : string
          } (** The endpoint declares both [operation] and [operation_id]. *)
      | Invalid_response_link of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          ; reason : string
          } (** A link has an invalid name, source, target, or parameter binding. *)
      | Duplicate_parameter of
          { meth : string
          ; path : string
          ; kind : [ `Path | `Query | `Header ]
          ; name : string
          } (** One endpoint repeats a parameter name in the same location. *)
      | Array_query_requires_codec of
          { meth : string
          ; path : string
          ; name : string
          } (** A scalar query codec exposes an array; use {!Query} instead. *)
      | Duplicate_response_status of
          { meth : string
          ; path : string
          ; status : int
          } (** One endpoint explicitly declares the same status more than once. *)
      | Invalid_response_status of
          { meth : string
          ; path : string
          ; status : int
          } (** A declared status is outside the final HTTP range 200 through 599. *)
      | Invalid_no_content_response of
          { meth : string
          ; path : string
          ; status : int
          } (** A declared 204, 205, or 304 response carries a body. *)
      | Invalid_application_body_limit of int
      (** The application-wide body limit is zero or negative. *)
      | Invalid_body_limit of
          { meth : string
          ; path : string
          ; max_body_bytes : int
          } (** A request-body limit is zero or negative. *)
      | Invalid_json_media_types of
          { meth : string
          ; path : string
          ; media_types : string list
          }
      (** JSON media types must be a non-empty list of concrete application/json
          or application/subtype+json tokens, without parameters or wildcards. *)
      | Invalid_negotiation of
          { meth : string
          ; path : string
          ; reason : string
          } (** A negotiated response is misplaced or conflicts with another status. *)
      | Invalid_content_type of
          { meth : string
          ; path : string
          ; status : int option
          ; content_type : string
          }
      (** A media type is invalid or duplicates another representation in the
          request body or response status. [status] is [None] for requests. *)
      | Reserved_request_header of
          { meth : string
          ; path : string
          ; name : string
          }
      (** Accept, Content-Type, and Authorization belong to body/security contracts. *)
      | Invalid_header_name of
          { meth : string
          ; path : string
          ; name : string
          } (** A request or response header name is not a valid HTTP field-name token. *)
      | Reserved_response_header of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          }
      (** A declaration uses a representation or transport header owned by the
          core or backend. Negotiated operations also reserve Vary. *)
      | Duplicate_response_header of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          } (** One response declares the same case-insensitive header name twice. *)
      | Conflicting_response_header of
          { meth : string
          ; path : string
          ; status : int
          ; name : string
          }
      (** Responses merged under one status disagree about a shared header's
          schema, requiredness, or documentation. *)
      | Invalid_schema_name of string
      (** A component name is empty or contains characters other than ASCII
          letters, digits, dots, underscores, and hyphens. *)
      | Conflicting_schema of string
      (** The same explicit component name denotes structurally different schemas. *)
      | Invalid_security_scheme_name of string
      (** A security component name fails the same syntax checks as a schema name. *)
      | Conflicting_security_scheme of string
      (** The same security component name denotes different scheme definitions. *)
      | Invalid_security_scope of
          { scheme : string
          ; scope : string
          }
      (** A requirement uses an undeclared OAuth scope or supplies a scope to a
          scheme that does not support scopes. *)
      | Invalid_security_scheme_parameter of
          { scheme : string
          ; parameter : string
          } (** An API-key scheme configured for a header uses an invalid field name. *)
      | Invalid_security_authorization_url of string
      (** The scheme declares an invalid absolute HTTP(S) authorization URI,
          including a malformed host literal, percent escape, or fragment. *)
      | Duplicate_oauth_scope of
          { scheme : string
          ; scope : string
          } (** An OAuth scheme repeats a scope name in its declaration. *)

    (** Stable human-readable diagnostic suitable for startup logs. *)
    val to_string : t -> string
  end

  (** Successfully validated routes ready for backend and OpenAPI rendering. *)
  module Compiled : sig
    (** Abstract compiled contract and runtime route collection. *)
    type t

    (** Builds the backend-specific runtime application. *)
    val app : t -> B.app_builder

    (** Renders the OpenAPI 3.1.0 document from the compiled contract. *)
    val openapi : ?config:Openapi.Config.t -> t -> Yojson.Safe.t

    (** Exports the contract in the selected dialect. Version 3.0.3 lowers
        compatible schema constructs and reports unsupported ones. Version
        3.1.0 matches {!openapi}. Version 3.2.1 updates the root OpenAPI
        version field. *)
    val export_openapi
      :  ?config:Openapi.Config.t
      -> spec_version:Openapi.Spec_version.t
      -> t
      -> (Yojson.Safe.t, Openapi.Export_error.t list) Result.t
  end

  (** Validates route declarations and produces their common contract.
      [max_body_bytes] is a positive ceiling for each {!Request_body.read}
      across all groups. The smaller of the application and endpoint limits
      applies. With neither set, the limit is 1,048,576 bytes. Raw backend
      reads and {!Unsafe.route} are outside this policy.

      Endpoint decode-error policies take precedence over group policies, which
      take precedence over [decode_error]. When none is supplied, the safe
      {!Decode_error_response.default} policy is used. Runtime routes are
      ordered by specificity, so a static segment takes precedence over a
      capture at the same position regardless of declaration order. *)
  val compile
    :  ?decode_error:Decode_error_response.t
    -> ?interceptors:interceptor list
    -> ?max_body_bytes:int
    -> Group.t list
    -> (Compiled.t, Compile_error.t list) Result.t

  (** Like [compile], but raises [Failure] with all validation errors. *)
  val compile_exn
    :  ?decode_error:Decode_error_response.t
    -> ?interceptors:interceptor list
    -> ?max_body_bytes:int
    -> Group.t list
    -> Compiled.t
end
