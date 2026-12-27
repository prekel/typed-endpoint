open! Base

type node =
  { value : int
  ; next : node option
  }
[@@deriving jsonschema { no_yojson = true }]

module Inventory = struct
  type t = string [@@deriving yojson, jsonschema { named = true }]
end

type config = { enabled : bool } [@@deriving yojson, jsonschema { qualified = true }]
type settings = string [@@deriving yojson, jsonschema { named = true }]
