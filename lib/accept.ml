open! Base

type offer =
  { media_type : string
  ; utf8 : bool
  }

type range =
  { kind : string
  ; subtype : string
  ; charset : bool
  ; quality : int
  }

let trim =
  String.strip ~drop:(function
    | ' ' | '\t' -> true
    | _ -> false)
;;

(* Delimiters inside quoted parameter values do not separate field elements. *)
let split value ~on =
  let rec loop start pos quoted acc =
    let part () = String.sub value ~pos:start ~len:(pos - start) |> trim in
    if pos >= String.length value then
      List.rev (part () :: acc)
    else (
      match
        value.[pos]
      with
      | '\\' when quoted && pos + 1 < String.length value ->
        loop start (pos + 2) quoted acc
      | '"' -> loop start (pos + 1) (not quoted) acc
      | ch when Char.equal ch on && not quoted ->
        loop (pos + 1) (pos + 1) false (part () :: acc)
      | _ -> loop start (pos + 1) quoted acc)
  in
  loop 0 0 false []
;;

let quality value =
  let whole, fraction =
    match String.lsplit2 value ~on:'.' with
    | None -> value, ""
    | Some parts -> parts
  in
  if String.length fraction > 3 || not (String.for_all fraction ~f:Char.is_digit) then
    None
  else (
    match
      whole
    with
    | "0" ->
      Some (Int.of_string (fraction ^ String.make (3 - String.length fraction) '0'))
    | "1" when String.for_all fraction ~f:(Char.equal '0') -> Some 1000
    | _ -> None)
;;

let parameter_value value =
  match String.chop_prefix value ~prefix:"\"" with
  | None -> Some value
  | Some rest ->
    let open Option.Let_syntax in
    let%bind quoted = String.chop_suffix rest ~suffix:"\"" in
    let buffer = Buffer.create (String.length quoted) in
    let rec unescape pos =
      if pos = String.length quoted then
        Some (Buffer.contents buffer)
      else (
        match
          quoted.[pos]
        with
        | '"' -> None
        | '\\' when pos + 1 = String.length quoted -> None
        | '\\' ->
          Buffer.add_char buffer quoted.[pos + 1];
          unescape (pos + 2)
        | c ->
          Buffer.add_char buffer c;
          unescape (pos + 1))
    in
    unescape 0
;;

(* UTF-8 is the only parameter emitted by the encoders. Ranges requiring
   any other parameter cannot match an offer. *)
let range value =
  let open Option.Let_syntax in
  let rec parameters charset q = function
    | [] -> Some (charset, Option.value q ~default:1000)
    | "" :: rest -> parameters charset q rest
    | param :: rest ->
      let%bind name, value = String.lsplit2 param ~on:'=' in
      (match String.lowercase name with
       | "q" when Option.is_none q ->
         let%bind weight = quality value in
         parameters charset (Some weight) rest
       | "charset" when not charset ->
         let%bind value = parameter_value value in
         if String.Caseless.equal value "utf-8" then
           parameters true q rest
         else
           None
       | _ -> None)
  in
  match split value ~on:';' with
  | [] -> None
  | media :: params ->
    let%bind kind, subtype = String.lsplit2 (String.lowercase media) ~on:'/' in
    let%map charset, quality = parameters false None params in
    { kind; subtype; charset; quality }
;;

let weight ranges offer =
  let kind, subtype = String.lsplit2_exn offer.media_type ~on:'/' in
  let _, best =
    List.fold ranges ~init:(-1, 0) ~f:(fun ((priority, _) as best) range ->
      let specificity =
        if String.equal range.kind kind then
          if String.equal range.subtype subtype then
            2
          else if String.equal range.subtype "*" then
            1
          else
            -1
        else if String.equal range.kind "*" && String.equal range.subtype "*" then
          0
        else
          -1
      in
      (* Break ties within a level by parameter count, then keep the first range. *)
      let score = (2 * specificity) + Bool.to_int range.charset in
      if score > priority && ((not range.charset) || offer.utf8) then
        score, range.quality
      else
        best)
  in
  best
;;

let select offers = function
  | None -> Option.map (List.hd offers) ~f:(fun offer -> offer.media_type)
  | Some field ->
    let ranges = split field ~on:',' |> List.filter_map ~f:range in
    List.fold offers ~init:(0, None) ~f:(fun ((highest, _) as best) offer ->
      let q = weight ranges offer in
      if q > highest then
        q, Some offer.media_type
      else
        best)
    |> snd
;;

module Not_acceptable = struct
  type t = { available : string list } [@@deriving to_yojson]

  (* The schema DSL has no fixed-property object constructor. *)
  let t_jsonschema : t Json_schema.t =
    Json_schema.Unsafe.of_yojson
      (`Assoc
          [ "type", `String "object"
          ; ( "properties"
            , `Assoc
                [ ("available", Json_schema.(list ~items:(string ()) () |> to_yojson)) ] )
          ; "required", `List [ `String "available" ]
          ; "additionalProperties", `Bool false
          ])
    |> Json_schema.with_openapi ~schema_name:"TypedEndpointNotAcceptable"
  ;;
end
