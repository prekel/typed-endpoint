open! Base
open Typed_endpoint
module E = Make (Typed_endpoint_testing)
open E

let header = Header.required "Location" (Header.string ())
let operation = Operation.v ~operation_id:"get" ()
let link = Relation.v ~name:"next" ~target:operation [] |> Relation.under_header header

let wrong scope (response : (_, string * int) Response.case) =
  Relation.href scope ~case:response ~response:1 link
;;
