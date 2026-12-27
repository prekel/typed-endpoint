(** Response representation selection for negotiated endpoints. *)

open! Base

(** A normalized, concrete media type without parameters. [utf8] indicates
    that the response adds [charset=utf-8] to its Content-Type. *)
type offer =
  { media_type : string
  ; utf8 : bool
  }

(** Selects a media type from offers ordered by server preference. An absent
    field selects the first offer. A present field assigns each offer the
    weight of its most specific matching range. The highest positive weight
    wins, with server order breaking ties. Returns [None] when no offer is
    acceptable, including when the field is empty. *)
val select : offer list -> string option -> string option

(** Fixed JSON payload for an automatic HTTP 406 response. *)
module Not_acceptable : sig
  (** [available] lists the offered media types in server preference order. *)
  type t = { available : string list } [@@deriving to_yojson]

  (** Schema registered as the [TypedEndpointNotAcceptable] OpenAPI component. *)
  val t_jsonschema : t Json_schema.t
end
