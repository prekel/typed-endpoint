(** Handlers for the example's generated pet operations. *)

open! Base

(** Lifts controller results into the chosen backend effect. *)
module Make (B : Typed_endpoint.Backend.S) : sig
  (** Looks up the requested pet in the supplied collection and returns the
      generated 400 case when the ID is absent. *)
  val get
    :  Domain.t list
    -> Generated_api.Operations.Get_pet.Request.t
    -> Generated_api.Operations.Get_pet.Response.t B.io

  (** Round-trips the request body through the domain model. This example
      returns the mapped pet without persisting it. *)
  val create
    :  Domain.t list
    -> Generated_api.Operations.Create_pet.Request.t
    -> Generated_api.Operations.Create_pet.Response.t B.io
end
