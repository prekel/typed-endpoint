(** Read operations over the example's explicitly supplied pet collection. *)

open! Base

(** Returns the first pet with the requested ID, if one exists. *)
val find : pets:Domain.t list -> int64 -> Domain.t option
