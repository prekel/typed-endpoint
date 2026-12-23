open! Base
open Typed_endpoint
module E = Make (Typed_endpoint_testing)
open E

let id = Relation.Param.path (arg "id" (Parameter.int ()))
let slug = Relation.Param.path (arg "slug" (Parameter.string ()))
let wrong = Relation.parameter ~target:id (Relation.Source.request slug)
