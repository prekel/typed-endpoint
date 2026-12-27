open! Base
open Typed_endpoint
module E = Make (Typed_endpoint_testing)

let mix (a : string Encoder.t) (b : int Encoder.t) = E.Response.negotiate ~default:a [ b ]
