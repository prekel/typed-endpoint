open! Base

let ml =
  {|type 'a presence = Absent | Present of 'a
type 'a codec = { decode : Yojson.Safe.t -> ('a, string) Result.t; encode : 'a -> Yojson.Safe.t }
let string = { decode = (function `String x -> Ok x | _ -> Error "expected string"); encode = (fun x -> `String x) }
let int64 = {
  decode = (function
    | `Int x -> Ok (Int64.of_int x)
    | `Intlit x -> (try Ok (Int64.of_string x) with _ -> Error "integer outside int64 range")
    | _ -> Error "expected integer");
  encode = (fun x -> `Intlit (Int64.to_string x)) }
let number = {
  decode = (fun json ->
    let value = match json with
      | `Int x -> Some (Float.of_int x)
      | `Intlit x -> (try Some (Float.of_string x) with _ -> None)
      | `Float x -> Some x | _ -> None in
    match value with Some x when Float.is_finite x -> Ok x | _ -> Error "expected finite number");
  encode = (fun x -> if Float.is_finite x then `Float x else invalid_arg "non-finite JSON number") }
let bool = { decode = (function `Bool x -> Ok x | _ -> Error "expected boolean"); encode = (fun x -> `Bool x) }
let null = { decode = (function `Null -> Ok () | _ -> Error "expected null"); encode = (fun () -> `Null) }
let any = { decode = (fun x -> Ok x); encode = Fn.id }
let nullable codec = {
  decode = (function `Null -> Ok None | value -> Result.map (codec.decode value) ~f:Option.some);
  encode = (function None -> `Null | Some x -> codec.encode x) }
let list codec = {
  decode = (function `List xs -> Result.all (List.map xs ~f:codec.decode) | _ -> Error "expected array");
  encode = (fun xs -> `List (List.map xs ~f:codec.encode)) }
let restrict_keys ?(matches = fun _ -> true) ?allowed ?(excluded = []) codec =
  let valid = function
    | `Assoc fields ->
      List.for_all fields ~f:(fun (key,_) ->
        matches key && not (List.mem excluded key ~equal:String.equal)
        && Option.for_all allowed ~f:(fun names -> List.mem names key ~equal:String.equal))
    | _ -> true
  in
  { decode = (fun json -> if valid json then codec.decode json else Error "invalid object property name")
  ; encode = (fun value ->
      let json = codec.encode value in
      if valid json then json else invalid_arg "invalid object property name") }
let object_fields = function
  | `Assoc fields ->
    let keys = List.map fields ~f:fst in
    if List.contains_dup keys ~compare:String.compare then Error "duplicate object property" else Ok fields
  | _ -> Error "expected object"
let required fields name codec =
  match List.Assoc.find fields name ~equal:String.equal with
  | None -> Error (Stdlib.Printf.sprintf "missing property %s" name)
  | Some x -> Result.map_error (codec.decode x) ~f:(fun e -> Stdlib.Printf.sprintf "%s: %s" name e)
let optional fields name codec =
  match List.Assoc.find fields name ~equal:String.equal with
  | None -> Ok None
  | Some x -> Result.map (codec.decode x) ~f:Option.some
let presence fields name codec =
  match List.Assoc.find fields name ~equal:String.equal with
  | None -> Ok Absent
  | Some x -> Result.map (codec.decode x) ~f:(fun x -> Present x)
let extras fields known codec =
  List.filter fields ~f:(fun (key,_) -> not (List.mem known key ~equal:String.equal))
  |> List.map ~f:(fun (key,value) -> Result.map (codec.decode value) ~f:(fun value -> key,value))
  |> Result.all
let closed fields known =
  if List.exists fields ~f:(fun (key,_) -> not (List.mem known key ~equal:String.equal)) then Error "unknown object property" else Ok ()
let field name codec x = [name, codec.encode x]
let optional_field name codec = function None -> [] | Some x -> field name codec x
let presence_field name codec = function Absent -> [] | Present x -> field name codec x
let encode_extras known codec xs =
  let names = List.map xs ~f:fst in
  if List.contains_dup names ~compare:String.compare || List.exists names ~f:(fun k -> List.mem known k ~equal:String.equal) then
    invalid_arg "additional properties duplicate declared fields";
  List.map xs ~f:(fun (k,v) -> k, codec.encode v)
let scalar codec ~string raw =
  if string then codec.decode (`String raw)
  else try codec.decode (Yojson.Safe.from_string raw) with Yojson.Json_error _ -> Error "invalid scalar"
let nullable_scalar codec ~string raw =
  if String.equal raw "null" then codec.decode `Null else scalar codec ~string raw
let query_object codec ~fields ~additional values =
  let open Result.Let_syntax in
  let%bind properties =
    values
    |> List.map ~f:(fun (key, raw) ->
      let kind = Option.value (List.Assoc.find fields key ~equal:String.equal) ~default:additional in
      let%map value = scalar any ~string:(match kind with `String -> true | `Json -> false) raw in
      key, value)
    |> Result.all
  in
  codec.decode (`Assoc properties)
let scalar_to_string codec value =
  match codec.encode value with `String x -> x | json -> Yojson.Safe.to_string json
|}
;;

let mli =
  {|(** Distinguishes a missing property from a present value, including JSON null. *)
type 'a presence = Absent | Present of 'a

(** Converts between the wire representation and its OCaml value. Decoders
    return an error message for values outside the supported representation. *)
type 'a codec = { decode : Yojson.Safe.t -> ('a, string) Result.t; encode : 'a -> Yojson.Safe.t }

(** Accepts JSON strings without interpreting their contents. *)
val string : string codec

(** Accepts JSON integers within the signed 64-bit range. *)
val int64 : int64 codec

(** Accepts finite JSON numbers. Encoding a non-finite float raises
    [Invalid_argument]. *)
val number : float codec

(** Accepts JSON booleans. *)
val bool : bool codec

(** Represents JSON null as [()]. *)
val null : unit codec

(** Passes through JSON values unchanged. *)
val any : Yojson.Safe.t codec

(** Represents JSON null as [None] and delegates other values to the codec. *)
val nullable : 'a codec -> 'a option codec

(** Converts the elements of a JSON array in order. *)
val list : 'a codec -> 'a list codec

(** Applies all supplied key constraints to JSON objects. Violations return
    a decoding error or raise [Invalid_argument] during encoding. *)
val restrict_keys : ?matches:(string -> bool) -> ?allowed:string list -> ?excluded:string list -> 'a codec -> 'a codec

(** Extracts an object's fields, rejecting duplicate property names. *)
val object_fields : Yojson.Safe.t -> ((string * Yojson.Safe.t) list, string) Result.t

(** Decodes a required property and includes its name in errors. *)
val required : (string * Yojson.Safe.t) list -> string -> 'a codec -> ('a,string) Result.t

(** Decodes a property when present and returns [None] when it is missing.
    An explicit null is passed to the codec. *)
val optional : (string * Yojson.Safe.t) list -> string -> 'a codec -> ('a option,string) Result.t

(** Uses [Absent] for a missing property and wraps a decoded value in [Present]. *)
val presence : (string * Yojson.Safe.t) list -> string -> 'a codec -> ('a presence,string) Result.t

(** Decodes properties outside the list of declared names, preserving their order. *)
val extras : (string * Yojson.Safe.t) list -> string list -> 'a codec -> ((string * 'a) list,string) Result.t

(** Checks that every property has a declared name. *)
val closed : (string * Yojson.Safe.t) list -> string list -> (unit,string) Result.t

(** Encodes a named property as a singleton field list. *)
val field : string -> 'a codec -> 'a -> (string * Yojson.Safe.t) list

(** Omits the property on [None] and encodes the value on [Some]. *)
val optional_field : string -> 'a codec -> 'a option -> (string * Yojson.Safe.t) list

(** Omits [Absent] and passes every [Present] value to the codec. *)
val presence_field : string -> 'a codec -> 'a presence -> (string * Yojson.Safe.t) list

(** Encodes additional properties. Duplicate names and collisions with declared
    fields raise [Invalid_argument]. *)
val encode_extras : string list -> 'a codec -> (string * 'a) list -> (string * Yojson.Safe.t) list

(** Decodes parameter text as a JSON string when [string] is true and parses
    it as JSON otherwise. *)
val scalar : 'a codec -> string:bool -> string -> ('a,string) Result.t

(** Like [scalar], with the literal ["null"] reserved for JSON null. *)
val nullable_scalar : 'a codec -> string:bool -> string -> ('a,string) Result.t

(** Converts query values using each field's declared representation. The
    [additional] representation applies to fields omitted from [fields]. The
    assembled JSON object is then decoded by the supplied codec. *)
val query_object : 'a codec -> fields:(string * [ `String | `Json ]) list -> additional:[ `String | `Json ] -> (string * string) list -> ('a,string) Result.t

(** Encodes parameter text as the raw value of a JSON string or the serialized
    JSON representation of any other value. *)
val scalar_to_string : 'a codec -> 'a -> string
|}
;;
