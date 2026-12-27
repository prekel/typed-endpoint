(** Domain fixtures shared by the mapper deriver's signature tests. *)

open! Base

(** An opaque identifier converted explicitly at the DTO boundary. *)
module Id : sig
  (** Identifier backed by an integer. *)
  type t

  (** Wraps an integer as a fixture ID. *)
  val of_int : int -> t

  (** Renders the ID as a decimal string. *)
  val to_string : t -> string
end

(** Domain statuses mapped to each test DTO's representation. *)
module Status : sig
  (** The two statuses recognized by the fixture converters. *)
  type t =
    | Draft
    | Active
end

(** Source for the read DTOs, with an internal field omitted by the mappings. *)
type t =
  { id : Id.t
  ; title : string
  ; status : Status.t
  ; revision : int
  ; internal_note : string
  }

(** Domain input for the bidirectional request mapping. *)
module Input : sig
  (** The normalized input after ID and status conversion. *)
  type t =
    { project_id : Id.t
    ; title : string
    ; priority : int
    ; statuses : Status.t list
    }
end
