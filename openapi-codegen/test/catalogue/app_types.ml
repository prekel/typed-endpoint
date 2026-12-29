open! Base

module Label = struct
  type t = Label of string

  let reads = ref 0
  let writes = ref 0

  let of_yojson json =
    Int.incr reads;
    match json with
    | `String x -> Ok (Label x)
    | _ -> Error "expected label"
  ;;

  let to_yojson (Label x) =
    Int.incr writes;
    `String x
  ;;

  (* An intentionally less constrained schema must never replace the contract. *)
  let t_jsonschema : t Typed_endpoint.Json_schema.t =
    Typed_endpoint.Json_schema.Unsafe.of_yojson (`Assoc [ "type", `String "string" ])
  ;;
end
