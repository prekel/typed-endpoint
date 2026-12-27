open! Base

type status =
  | Pending
  | Running
  | Done
[@@deriving yojson, jsonschema]

type item =
  { id : int
  ; status : status
  }
[@@deriving yojson, jsonschema]
