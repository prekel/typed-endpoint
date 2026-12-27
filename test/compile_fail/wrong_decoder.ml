open! Base
open Typed_endpoint
module E = Make (Typed_endpoint_testing)

let mix (a : string Decoder.t) (b : int Decoder.t) = E.Request.one_of a [ b ]
