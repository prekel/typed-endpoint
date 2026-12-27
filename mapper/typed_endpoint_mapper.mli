(** Fallible conversions with structured errors that locate invalid fields and
    collection elements. *)

open! Base

(** A mapping failure relative to the target value. *)
module Mapping_error : sig
  (** One step from the root of the target value to the failure. *)
  type segment =
    | Field of string (** Target field name. *)
    | Index of int (** Zero-based collection index. *)

  (** A diagnostic with a code, message, and path. *)
  type t

  (** Creates an error at the root. Keep sensitive input out of [message]. *)
  val make : code:string -> message:string -> t

  (** Returns the path from the root to the failing location. *)
  val path : t -> segment list

  (** Returns the machine-readable code supplied when the error was created. *)
  val code : t -> string

  (** Returns the human-readable diagnostic supplied when the error was created. *)
  val message : t -> string

  (** Prefixes the target field to an existing error path. *)
  val at_field : string -> ('a, t) Result.t -> ('a, t) Result.t

  (** Prefixes a zero-based index to an existing error path. *)
  val at_index : int -> ('a, t) Result.t -> ('a, t) Result.t

  (** Formats the code and message, preceded by the path when it is nonempty. *)
  val to_string : t -> string
end

(** Lifts conversions through common OCaml containers. *)
module Converter : sig
  (** A conversion from ['a] to ['b] that may fail at a target location. *)
  type ('a, 'b) t = 'a -> ('b, Mapping_error.t) Result.t

  (** Wraps the result of a total function in [Ok]. *)
  val of_total : ('a -> 'b) -> ('a, 'b) t

  (** Leaves [None] absent and applies the converter to present values. *)
  val option : ('a, 'b) t -> ('a option, 'b option) t

  (** Visits elements in order, stopping at the first error, prefixed by index. *)
  val list : ('a, 'b) t -> ('a list, 'b list) t

  (** Converts elements in index order, stopping at the first indexed error. *)
  val array : ('a, 'b) t -> ('a array, 'b array) t
end
