open! Base

(** Validation errors omit input values. Pointers use escaped JSON keys.
    At most 32 errors are kept, followed by a truncation marker if needed. *)
module Validation : sig
  type error =
    { source : string
    ; schema_pointer : string
    ; instance_pointer : string
    ; keyword : string
    ; message : string
    ; operation_id : string option
    ; direction : [ `Request | `Response ] option
    ; location : string option
    ; status : int option
    }

  type result = (unit, error list) Result.t

  exception Invalid_response of string * int * error list

  val check
    :  ?references:(string * string) list
    -> source:string
    -> pointer:string
    -> Yojson.Safe.t
    -> Yojson.Safe.t
    -> result

  val validate
    :  source:string
    -> pointer:string
    -> (Yojson.Safe.t -> result)
    -> ('a -> Yojson.Safe.t)
    -> 'a
    -> result

  val combine : string -> int option -> (string * result) list -> result
  val input : (Yojson.Safe.t -> result) -> 'a codec -> 'a codec

  val output
    :  string
    -> int
    -> string
    -> string
    -> string
    -> (Yojson.Safe.t -> result)
    -> 'a codec
    -> 'a codec
end

(** URL encoders accept values before percent-encoding. *)
module Href : sig
  type error = Typed_endpoint.Request_target.error

  val capture : string -> bool -> 'a codec -> 'a -> (string, error) Result.t

  val query
    :  string
    -> [ `Json
       | `Scalar
       | `Nullable
       | `Csv
       | `Repeated
       | `Object of
           [ `Form | `Exploded of string list | `Deep_object of string list ]
           * ((string * string) list -> (Yojson.Safe.t, string) Result.t)
       ]
    -> 'a codec
    -> 'a option
    -> (string list, error) Result.t

  val render
    :  (string, error) Result.t list
    -> (string list, error) Result.t list
    -> (string, error) Result.t
end
