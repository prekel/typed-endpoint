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
      or operation locations. Runtime and serialization overrides are disabled. *)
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
      constraints in OpenAPI without enforcing them. Use [on_warning] to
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

(** Generates from OpenAPI 3.0.3, 3.1.2 or 3.2.1. Other patch
    versions use the rules of their minor version. Later 3.x versions use
    3.2.1 rules. Both fallbacks call [on_warning] once per document (ignored
    by default). Document-local JSON Pointer references are resolved before
    generation. Cycles and external resources produce diagnostics.
    [collect_errors] gathers independent failures as in [validate] when true.
    By default the first error stops generation. *)
val generate
  :  ?config:Config.t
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
  :  ?config:Config.t
  -> ?on_warning:(Diagnostic.t -> unit)
  -> ?collect_errors:bool
  -> Source.t list
  -> (Generated_file.t list, Diagnostic.t list) Result.t

(** Checks whether [generate] can handle the document, collecting independent
    diagnostics in traversal order. Invalid prerequisites can prevent some
    dependent checks. Warnings use the same callback as [generate]. *)
val validate
  :  ?config:Config.t
  -> ?on_warning:(Diagnostic.t -> unit)
  -> Yojson.Safe.t
  -> (unit, Diagnostic.t list) Result.t

(** Like [validate], including the shared checks performed by [generate_sources].
    A diagnostic for a path parameter shared by several operations appears once. *)
val validate_sources
  :  ?config:Config.t
  -> ?on_warning:(Diagnostic.t -> unit)
  -> Source.t list
  -> (unit, Diagnostic.t list) Result.t
