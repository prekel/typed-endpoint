(** Internal export of rendered OpenAPI documents to a selected dialect. *)

open! Base

(** Supported OpenAPI output dialects. *)
module Spec_version : sig
  (** Target of a document export. *)
  type t =
    | V3_0_3
    | V3_1_0
    | V3_2_1
end

(** Diagnostic for a schema construct that the requested dialect cannot represent. *)
module Export_error : sig
  (** [path] is a JSON Pointer into the input OpenAPI document. *)
  type t =
    { path : string
    ; message : string
    }

  (** Formats a location and its diagnostic for display. *)
  val to_string : t -> string
end

(** Exports an OpenAPI 3.1.0 renderer result. Version 3.0.3 lowers schemas
    only at recognized schema positions and reports constructs it cannot
    preserve. It resolves references within the supplied document. Version
    3.1.0 returns the input, and 3.2.1 updates the root [openapi] field. *)
val document
  :  spec_version:Spec_version.t
  -> Yojson.Safe.t
  -> (Yojson.Safe.t, Export_error.t list) Result.t
