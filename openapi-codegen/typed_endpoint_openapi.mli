(** OCaml source generation and validation for OpenAPI JSON documents.

    Generation returns filenames and source text. Callers choose where and how
    to write the files. *)

open! Base

(** Structured errors and warnings from validation or generation. *)
module Diagnostic : sig
  (** [path] locates the problem using a JSON Pointer into the input or
      configuration. [code] identifies the kind of issue and [message]
      describes it for the caller. *)
  type t =
    { path : string
    ; code : string
    ; message : string
    }

  (** Formats the location, code, and message for human-readable output. *)
  val to_string : t -> string
end

(** Options for names, shared schema identities, and supported wire formats. *)
module Config : sig
  (** Generator options built from defaults or a JSON configuration object. *)
  type t

  (** No metadata selectors. Names and identities come from local references
      or operation locations. Requests enforce constraints, responses use manual validation. *)
  val default : t

  (** Parses a JSON configuration object. Missing options use {!default}.

      [decode_errors] defaults to ["strict"], requiring all reachable error
      responses. ["auto"] uses the built-in JSON case for omitted statuses
      and keeps typed mappings for explicitly declared responses.
      [nullable_query="literal_null"] reserves a query value for null.
      [object_query="json"] switches object parameters to JSON content.
      [unions="variants"] permits provably disjoint untagged branches.
      [closed_all_of="merge"] extends closed object branches with sibling
      properties. [schema_constraints="warn"] preserves unsupported conditional
      constraints in OpenAPI without enforcing them. [runtime_validation] selects
      [enforce] or [manual] independently for requests and responses.
      [operation_extensions] declares typed catalogue fields. [external_types]
      binds JSON schemas to application modules implementing [Json_payload.S]. Use [on_warning] to
      collect diagnostics about changed semantics.

      [naming.invalid_name] defaults to ["fallback"] for unusable type names.
      [naming.fallback] chooses ["path"], ["operation_id"] or ["tag"].
      [naming.renames] maps raw names to replacements before normalization. *)
  val of_yojson : Yojson.Safe.t -> (t, Diagnostic.t list) Result.t
end

(** Named input to generation from one or more related documents. *)
module Source : sig
  (** [name] identifies a document in diagnostics and scopes anonymous schemas.
      Use stable, unique names. [group] overrides grouping by URL segment without
      changing routes. Schema identities selected by [Config] are shared across
      documents; anonymous schemas remain local to each document. *)
  type t =
    { name : string
    ; group : string option
    ; document : Yojson.Safe.t
    }
end

(** One generated OCaml implementation or interface. *)
module Generated_file : sig
  (** [path] is a fixed filename relative to the output directory and
      [contents] holds the complete source text. *)
  type t =
    { path : string
    ; contents : string
    }
end

(** Filters are evaluated before traversing operation schemas. Includes
    intersect across categories. Exclusions win. Targets include dependencies. *)
module Selection : sig
  type t =
    { include_tags : string list
    ; exclude_tags : string list
    ; include_operations : string list
    ; exclude_operations : string list
    ; group_by : [ `Path | `Tag ]
    ; emit : [ `Dto | `Operations | `Server ] list
    }

  val default : t
end

(** Generates from OpenAPI 3.0.3, 3.1.2 or 3.2.1. Other patch
    versions use the rules of their minor version. Later 3.x versions use
    3.2.1 rules. Both fallbacks call [on_warning] once per document (ignored
    by default). Document-local JSON Pointer references are resolved before
    generation. Cycles and external resources produce diagnostics.
    [collect_errors] gathers independent failures as in [validate] when true.
    By default the first error stops generation. [source_name] identifies
    the document in generated validation errors, without changing DTO names. *)
val generate
  :  ?source_name:string
  -> ?selection:Selection.t
  -> ?config:Config.t
  -> ?on_warning:(Diagnostic.t -> unit)
  -> ?collect_errors:bool
  -> Yojson.Safe.t
  -> (Generated_file.t list, Diagnostic.t list) Result.t

(** Generates one shared DTO graph and server from all documents. Repeated
    identities must have compatible schemas. Duplicate routes and operation IDs
    are rejected across documents. Sources are sorted by name for reproducibility;
    [Server.openapi_config] uses the first source's document metadata. Each
    generated group also exposes [openapi_config] from its first source.
    Version warnings follow [generate] and include the source name in [path]. *)
val generate_sources
  :  ?selection:Selection.t
  -> ?config:Config.t
  -> ?on_warning:(Diagnostic.t -> unit)
  -> ?collect_errors:bool
  -> Source.t list
  -> (Generated_file.t list, Diagnostic.t list) Result.t

(** Checks whether [generate] can handle the document, collecting independent
    diagnostics in traversal order. Invalid prerequisites can prevent some
    dependent checks. Warnings use the same callback as [generate]. *)
val validate
  :  ?selection:Selection.t
  -> ?config:Config.t
  -> ?on_warning:(Diagnostic.t -> unit)
  -> Yojson.Safe.t
  -> (unit, Diagnostic.t list) Result.t

(** Like [validate], including the shared checks performed by [generate_sources].
    A diagnostic for a path parameter shared by several operations appears once. *)
val validate_sources
  :  ?selection:Selection.t
  -> ?config:Config.t
  -> ?on_warning:(Diagnostic.t -> unit)
  -> Source.t list
  -> (unit, Diagnostic.t list) Result.t

(** Selected operation with its final OCaml name and original extensions. *)
module Operation : sig
  type t

  val name : t -> string
  val operation_id : t -> string
  val meth : t -> string
  val path : t -> string
  val group : t -> string
  val source : t -> string
  val pointer : t -> string
  val extensions : t -> (string * Yojson.Safe.t) list
  val extension : t -> name:string -> Yojson.Safe.t option
end

(** One schema use. [pointer] locates the use and [origin] the local reference
    target, when available. [json] preserves the original annotations. *)
module Schema : sig
  type t

  val name : t -> string
  val identity : t -> string
  val source : t -> string
  val pointer : t -> string
  val origin : t -> string option
  val json : t -> Yojson.Safe.t

  (** Includes inherited annotations from referenced definitions. *)
  val resolved : t -> Yojson.Safe.t

  val extensions : t -> (string * Yojson.Safe.t) list
  val extension : t -> name:string -> Yojson.Safe.t option
end

(** Read-only model shared by generators. *)
module Contract : sig
  type t

  val parse
    :  ?selection:Selection.t
    -> ?config:Config.t
    -> ?on_warning:(Diagnostic.t -> unit)
    -> Source.t list
    -> (t, Diagnostic.t list) Result.t

  val schemas : t -> Schema.t list
  val operations : t -> Operation.t list
end

val generate_contract : Contract.t -> (Generated_file.t list, Diagnostic.t list) Result.t

(** Compose pure generators in order, rejecting invalid or duplicate paths. *)
module Generator : sig
  module type S = sig
    val generate : Contract.t -> (Generated_file.t list, Diagnostic.t list) Result.t
  end

  val run
    :  (module S) list
    -> Contract.t
    -> (Generated_file.t list, Diagnostic.t list) Result.t
end

module Server_codegen : Generator.S
