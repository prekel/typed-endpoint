(** Cross-compilation-unit fixture for recursive schema derivation. The
    generated [node_jsonschema] must preserve recursive definitions when another
    DTO embeds this type. *)

open! Base

(** Anonymous recursive schema for testing local resource scopes across files. *)
type node =
  { value : int
  ; next : node option
  }
[@@deriving jsonschema { no_yojson = true; named = false }]

(** The schema carries its export name across a compilation unit boundary. *)
module Inventory : sig
  type t = string [@@deriving yojson, jsonschema { qualified = false }]
end

(** This name is qualified by the compilation unit. *)
type config = { enabled : bool } [@@deriving yojson, jsonschema]

(** A short name shared with a different declaration in another file. *)
type settings = string [@@deriving yojson, jsonschema { qualified = false }]
