(** Signature fixtures for deriving total mappings from domain records. *)

open! Base

(** The DTO represents an active domain item as [Live]. *)
type status =
  | Draft
  | Live

(** Exercises renamed, converted, computed, and same-name fields. *)
type t =
  { id : string [@mapper.from.convert Deriver_domain.Id.to_string]
  ; name : string [@mapper.from.field "title"]
  ; status : status [@mapper.from.convert status_of_domain]
  ; revision : int
  ; display : string
        [@mapper.from.compute fun (entity : Deriver_domain.t) -> entity.title ^ "!"]
  }
[@@deriving mapper_from { source = [%type: Deriver_domain.t] }]

(** An independent projection deriving a mapping from the same source type. *)
type brief = { name : string [@mapper.from.field "title"] }
[@@deriving mapper_from { source = [%type: Deriver_domain.t] }]
