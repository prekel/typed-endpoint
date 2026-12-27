open! Base

type node =
  { value : int
  ; next : node option
  }
[@@deriving jsonschema { no_yojson = true; named = false }]

module Inventory = struct
  type t = string [@@deriving yojson, jsonschema { qualified = false }]
end

type config = { enabled : bool } [@@deriving yojson, jsonschema]
type settings = string [@@deriving yojson, jsonschema { qualified = false }]
