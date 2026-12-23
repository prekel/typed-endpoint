open! Base
open Typed_endpoint
module E = Make (Typed_endpoint_testing)
open E

module A = struct
  type t = { id : int }
end

module B = struct
  type t = string
end

let field = Json_field.Deriver.field "id" (fun (a : A.t) -> a.id)
let id = Relation.Param.path (arg "id" (Parameter.int ()))
let operation = Operation.v ~operation_id:"get" ()

let link =
  Relation.v
    ~name:"next"
    ~target:operation
    [ Relation.parameter ~target:id (Relation.Source.response_body field) ]
;;

let wrong (response : B.t Response.t) = Response.with_relation link response
