(** Internal, effect-free representation of endpoint contracts. Compilation
    validates and normalizes declarations before runtime assembly and OpenAPI
    rendering consume them. This module is private to the core library. *)

open! Base

(** Human-readable documentation attached to a parameter, body, or response.
    These values affect the generated OpenAPI document and have no runtime
    decoding semantics. *)
module Documentation : sig
  (** [description] explains the value at its point of use. [tags] are retained
      with the contract for consumers that want to classify the value. *)
  type t =
    { description : string
    ; tags : string list
    }

  (** [v ~description ()] creates documentation with no tags unless [tags] is
      supplied. *)
  val v : ?tags:string list -> description:string -> unit -> t
end

(** Documentation that describes an OpenAPI operation or a route group. *)
module Operation_metadata : sig
  (** [operation_id], when present, must be unique in the compiled API.
      Endpoint metadata replaces the group's description, summary, deprecation
      flag, and operation id; group and endpoint tags are combined. *)
  type t =
    { description : string
    ; summary : string option
    ; tags : string list
    ; deprecated : bool
    ; operation_id : string option
    }

  (** Creates operation metadata. [deprecated] defaults to [false], and [tags]
      defaults to the empty list. *)
  val v
    :  ?summary:string
    -> ?tags:string list
    -> ?deprecated:bool
    -> ?operation_id:string
    -> description:string
    -> unit
    -> t
end

(** A JSON Schema together with its optional OpenAPI component identity. *)
module Schema : sig
  (** A named schema is emitted under [components/schemas] and referenced from
      its uses. Component names must be non-empty and contain only letters,
      digits, dots, underscores, or hyphens. Reusing a name with a different
      schema is rejected by {!compile}. An unnamed schema is rendered inline. *)
  type t =
    { value : Json_schema.packed
    ; name : string option
    }

  (** Associates an optional component [name] with a JSON Schema value. *)
  val v : ?name:string -> 'a Json_schema.t -> t

  (** Structural equality of both the optional name and JSON Schema value. *)
  val equal : t -> t -> bool
end

(** OpenAPI authentication schemes and operation security requirements.

    A {!requirement} is a conjunction (AND) of schemes. The [security] field of
    an endpoint is a list of alternatives (OR), matching OpenAPI's security
    requirement semantics. *)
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
    type t =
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

    (** Structural equality of the component name, description, and kind. *)
    val equal : t -> t -> bool
  end

  (** Schemes in one requirement must all be satisfied (AND). Scope lists are
      valid only for OAuth 2 schemes and are validated during compilation. *)
  type requirement = (Scheme.t * string list) list

  (** Creates a one-scheme requirement. [scopes] defaults to the empty list. *)
  val require : ?scopes:string list -> Scheme.t -> requirement

  (** Conjoins requirements, merging repeated identical schemes and
      deduplicating their scopes. *)
  val all : requirement list -> requirement

  (** Conjoins two sets of alternatives by taking their Cartesian product.
      An empty argument acts as the identity, which makes this suitable for
      adding optional group-level requirements. *)
  val combine_alternatives : requirement list -> requirement list -> requirement list
end

(** Settings used while rendering the OpenAPI document. *)
module Openapi : sig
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

    (** Target operation, parameter assignments, and optional description. *)
    type t =
      { operation_id : string
      ; parameters : (string * value) list
      ; description : string option
      }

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

    (** Minimal configuration with title ["API"] and version ["0.1.0"]. *)
    val default : t
  end
end

(** The source from which a textual route parameter is decoded. *)
type param_kind =
  [ `Path
  | `Query
  | `Header
  ]

(** Serialization of an object query argument. Exploded and deep-object
    encodings list the property names the backend can look up individually. *)
type query_object_encoding =
  [ `Form
  | `Exploded of string list
  | `Deep_object of string list
  ]

(** Explicit serialization for a non-scalar parameter or a JSON value. *)
type parameter_encoding =
  [ `Csv
  | `Repeated
  | `Json
  | `Object of query_object_encoding
  ]

(** Pairs each declared member with the name consumed on the wire. A form
    object has no individual wire names because it occupies one occurrence. *)
val query_members : string -> query_object_encoding -> (string * string) list

(** The documentation contract for a path, query, or header parameter. Path
    parameters are required by construction; query and header parameters may
    be optional. [schema] describes the value after decoding. *)
type param =
  { name : string
  ; kind : param_kind
  ; required : bool
  ; schema : Schema.t
  ; parameter_encoding : parameter_encoding option
  ; metadata : Documentation.t
  }

(** Wire schema and normalized media types for one decoder. [json] identifies
    the built-in JSON codec, which adds JSON-specific media type constraints. *)
type decoder =
  { schema : Schema.t
  ; media_types : string list
  ; json : bool
  }

(** A declared body is required in OpenAPI. [max_body_bytes] bounds buffering
    on the first runtime read and must be positive. *)
type request_body =
  | No_body (** The endpoint has no declared request entity. *)
  | Decoded_body of
      { decoders : decoder list
      ; metadata : Documentation.t
      ; max_body_bytes : int
      }
  (** A buffered body decoded by media type. Each decoder contributes its own
      schema, and the first contributes the request body's documentation. *)
  | Text_body of
      { metadata : Documentation.t
      ; max_body_bytes : int
      ; content_type : string
      } (** Text with a single declared media type. *)
  | Binary_body of
      { metadata : Documentation.t
      ; max_body_bytes : int
      ; content_type : string
      } (** Raw bytes with a single declared media type. *)

(** A response representation advertised for one status code. Structured schemas
    for the same media type are merged with [anyOf] because the schemas can
    overlap. *)
type response_content =
  | Text of string (** UTF-8 text with a plain string schema. *)
  | Binary of string (** Raw bytes with the given media type. *)
  | Structured of
      { content_type : string
      ; schemas : Schema.t list
      ; json : bool
      }
  (** An encoder's declared wire schemas. [json] indicates the built-in JSON
      codec and enables JSON media type validation during compilation. *)

(** One response header declared for a status. Header names are compared
    case-insensitively during validation, while [name] is retained for OpenAPI
    rendering. *)
type response_header =
  { name : string
  ; json : bool
  ; required : bool
  ; schema : Schema.t
  ; metadata : Documentation.t
  }

(** Documentation and all media representations for one response status. An
    empty [content] denotes a response without a body, as required for 204,
    205, and 304. [negotiated] flags an explicit Accept-based declaration,
    which causes compilation to add the operation's 406 and Vary contracts. *)
type response_payload =
  { metadata : Documentation.t
  ; negotiated : bool
  ; content : response_content list
  ; headers : response_header list
  ; links : (string * Openapi.Link.t) list
  }

(** A concrete HTTP status and its wire payload contract. A status may occur at
    most once in an endpoint's explicit [responses] list. *)
type response =
  { status : int
  ; payload : response_payload
  }

(** Complete backend-independent contract for a typed endpoint.

    [decode_error_responses] and [context_responses] are implicit failure
    responses. Compilation merges them into [responses] by status and media
    type. [security] is an OR-list of security requirements. *)
type endpoint =
  { meth : string
  ; path : string
  ; metadata : Operation_metadata.t option
  ; params : param list
  ; request_body : request_body
  ; responses : response list
  ; decode_error_responses : response list
  ; context_responses : response list
  ; security : Security.requirement list
  }

(** A route before group compilation. [path] does not yet include the group's
    prefix. [endpoint = None] represents an unsafe, runtime-only route; it still
    participates in duplicate-route validation but is omitted from OpenAPI. *)
type route =
  { meth : string
  ; path : string
  ; endpoint : endpoint option
  }

(** A collection of routes that share path-prefix segments and documentation.
    Group metadata is inherited by operations that do not provide their own
    metadata. *)
type group =
  { prefix : string list
  ; metadata : Operation_metadata.t
  ; routes : route list
  }

(** Static contract errors collected before a backend application or OpenAPI
    document is exposed. Compilation reports all detected errors, rather than
    stopping at the first one. *)
module Compile_error : sig
  (** One static validation error associated with an invalid contract. *)
  type t =
    | Duplicate_route of
        { meth : string
        ; path : string
        } (** Two routes use the same HTTP method and fully prefixed path. *)
    | Ambiguous_route of
        { meth : string
        ; path : string
        ; conflicts_with : string
        }
    (** Two routes use the same method and matching shape, but give a path
        capture different names. Such routes are indistinguishable at runtime
        and forbidden by OpenAPI. *)
    | Invalid_group_prefix_segment of string
    (** A group prefix contains an empty segment, a slash, a router capture or
        wildcard marker, or a dot-navigation segment. *)
    | Invalid_route_path of
        { meth : string
        ; path : string
        } (** A typed route is not canonical or contains router wildcard syntax. *)
    | Invalid_openapi_method of
        { meth : string
        ; path : string
        } (** A typed route uses a method that OpenAPI 3.1 cannot describe. *)
    | Mismatched_path_parameters of
        { meth : string
        ; path : string
        ; declared : string list
        ; captures : string list
        } (** The rendered capture names differ from the typed path parameters. *)
    | Duplicate_operation_id of string
    (** An explicit OpenAPI [operationId] is reused by another endpoint. *)
    | Conflicting_operation_id of
        { meth : string
        ; path : string
        }
    (** The endpoint declares both a typed operation reference and an explicit
        OpenAPI operation ID. *)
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
        ; kind : param_kind
        ; name : string
        }
    (** One endpoint declares the same parameter name more than once in the
        same location. Header names are compared case-insensitively. *)
    | Array_query_requires_codec of
        { meth : string
        ; path : string
        ; name : string
        }
    (** An array-valued query parameter lacks an explicit CSV or repeated
        collection codec and therefore has no declared wire serialization. *)
    | Duplicate_response_status of
        { meth : string
        ; path : string
        ; status : int
        } (** One endpoint explicitly declares the same status more than once. *)
    | Invalid_response_status of
        { meth : string
        ; path : string
        ; status : int
        }
    (** An explicit response status is outside the final HTTP range 200 through 599. *)
    | Invalid_no_content_response of
        { meth : string
        ; path : string
        ; status : int
        } (** A status that forbids content was associated with a response body. *)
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
    (** A JSON body has no allowed media types, or an entry is not a concrete
        application/json or application/subtype+json token without parameters. *)
    | Invalid_negotiation of
        { meth : string
        ; path : string
        ; reason : string
        }
    (** Negotiation is outside the sole explicit success response or conflicts
        with another response's use of status 406. *)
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
    (** Accept, Content-Type, and Authorization must be represented through body
        or security contracts rather than ordinary request-header parameters. *)
    | Invalid_header_name of
        { meth : string
        ; path : string
        ; name : string
        } (** A request or response header name is not an RFC token. *)
    | Reserved_response_header of
        { meth : string
        ; path : string
        ; status : int
        ; name : string
        } (** A response declares a payload or transport-owned header. *)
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
        } (** Explicit and implicit responses for one status disagree about a header. *)
    | Invalid_schema_name of string
    (** A schema component name is empty or contains an unsupported character. *)
    | Conflicting_schema of string
    (** The same schema component name denotes different JSON Schemas. *)
    | Invalid_security_scheme_name of string
    (** A security-scheme component name is empty or invalid. *)
    | Conflicting_security_scheme of string
    (** The same security-scheme name denotes different definitions. *)
    | Invalid_security_scope of
        { scheme : string
        ; scope : string
        }
    (** A requirement references an undeclared OAuth 2 scope, or attaches a
        scope to a scheme kind that does not support scopes. *)
    | Invalid_security_scheme_parameter of
        { scheme : string
        ; parameter : string
        } (** An API-key security scheme uses an invalid header field name. *)
    | Invalid_security_authorization_url of string
    (** An OAuth authorization URL is not a valid absolute HTTP(S) URI without
        a fragment. Host literals and percent escapes must follow RFC 3986. *)
    | Duplicate_oauth_scope of
        { scheme : string
        ; scope : string
        } (** An OAuth security scheme declares the same scope name more than once. *)

  (** Returns a stable, human-readable diagnostic for a compile error. *)
  val to_string : t -> string
end

(** A validated and normalized contract suitable for both OpenAPI rendering and
    backend application construction. *)
module Compiled : sig
  (** A route with its group prefix applied to [path]. Unsafe routes retain
      [endpoint = None]. *)
  type compiled_route =
    { meth : string
    ; path : string
    ; endpoint : endpoint option
    }

  (** Group documentation paired with its normalized routes. *)
  type compiled_group =
    { metadata : Operation_metadata.t
    ; routes : compiled_route list
    }

  (** The abstract result of successful compilation. It owns the normalized
    groups and the deduplicated named schema and security components. *)
  type t

  (** Returns groups in declaration order; routes also retain declaration
      order. *)
  val groups : t -> compiled_group list

  (** Returns named component schemas, sorted by component name. Unnamed schemas
      are rendered inline and are not included. *)
  val schemas : t -> Schema.t list

  (** Returns deduplicated security schemes, sorted by component name. *)
  val security_schemes : t -> Security.Scheme.t list
end

(** Checks one already encoded static group-prefix segment. Captures, wildcard
    segments, dot navigation, invalid escapes, and separators are rejected. *)
val valid_group_prefix_segment : string -> bool

(** Tests the URI unreserved set: ASCII letters, digits, hyphen, period,
    underscore, and tilde. *)
val uri_unreserved : char -> bool

(** Tests the URI sub-delimiter set used when serializing static segments. *)
val uri_sub_delimiter : char -> bool

(** Joins path-prefix segments with slashes. The empty prefix becomes [""], and
    a non-empty prefix receives one leading slash. Segments are not escaped or
    normalized. *)
val prefix_to_string : string list -> string

(** Joins an already rendered route [path] to [prefix]. A root path becomes the
    prefix itself, avoiding an adapter-dependent trailing slash. *)
val full_path : prefix:string -> string -> string

(** Validates groups, applies group prefixes, normalizes a prefixed root route,
    verifies rendered captures against typed path parameters, merges implicit
    responses, and registers named schema and security components. *)
val compile : group list -> (Compiled.t, Compile_error.t list) Result.t

(** Equivalent to {!compile}, raising [Failure] with all diagnostics joined by
    semicolons when validation fails. *)
val compile_exn : group list -> Compiled.t

(** Canonical OpenAPI-style path, with escaped static braces. *)
val path_to_template : string -> string
