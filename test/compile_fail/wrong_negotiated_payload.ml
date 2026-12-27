open! Base
open Typed_endpoint
module E = Make (Typed_endpoint_testing)
open E

let route =
  get / "negotiated"
  |> documented
  |> accepts Request.empty
  |> returns
       (case `OK (Response.negotiate ~default:(Encoder.text ~encode:Int.to_string ()) []))
  ==> fun ok () () -> respond ok "wrong"
;;
