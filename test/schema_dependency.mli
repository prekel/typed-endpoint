(** Cross-compilation-unit fixture for recursive schema derivation. The
    generated [node_jsonschema] must preserve recursive definitions when another
    DTO embeds this type. *)

open! Base

(** Recursive schema used by tests that import definitions across compilation units. *)
type node =
  { value : int
  ; next : node option
  }
[@@deriving jsonschema { no_yojson = true }]

(** The schema carries its export name across a compilation unit boundary. *)
module Inventory : sig
  type t = string [@@deriving yojson, jsonschema { named = true }]
end

(** This name is qualified by the compilation unit. *)
type config = { enabled : bool } [@@deriving yojson, jsonschema { qualified = true }]

(** A short name shared with a different declaration in another file. *)
type settings = string [@@deriving yojson, jsonschema { named = true }]
