(** Conversions between the generated pet DTO and the domain read model. *)

open! Base

(** Emits an absent note because the domain model does not carry one. *)
val of_domain : Domain.t -> Generated_api.Dto.Pet.t

(** Projects the ID and name into the domain model. *)
val to_domain : Generated_api.Dto.Pet.t -> Domain.t
