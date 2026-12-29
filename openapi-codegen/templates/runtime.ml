open! Base

module Validation = struct
  type error =
    { source : string
    ; schema_pointer : string
    ; instance_pointer : string
    ; keyword : string
    ; message : string
    ; operation_id : string option
    ; direction : [ `Request | `Response ] option
    ; location : string option
    ; status : int option
    }

  type result = (unit, error list) Result.t

  exception Invalid_response of string * int * error list

  let child p name =
    p
    ^ "/"
    ^ (name
       |> String.substr_replace_all ~pattern:"~" ~with_:"~0"
       |> String.substr_replace_all ~pattern:"/" ~with_:"~1")
  ;;

  let fields = function
    | `Assoc xs -> xs
    | _ -> []
  ;;

  let get json key = List.Assoc.find (fields json) key ~equal:String.equal

  let strings = function
    | `List xs ->
      List.filter_map xs ~f:(function
        | `String s -> Some s
        | _ -> None)
    | _ -> []
  ;;

  let matches pattern value =
    let start = String.is_prefix pattern ~prefix:"^" in
    let pattern =
      if start then
        String.drop_prefix pattern 1
      else
        pattern
    in
    let stop = String.is_suffix pattern ~suffix:"$" in
    let pattern =
      if stop then
        String.drop_suffix pattern 1
      else
        pattern
    in
    String.equal pattern ".*"
    ||
    match start, stop with
    | true, true -> String.equal value pattern
    | true, false -> String.is_prefix value ~prefix:pattern
    | false, true -> String.is_suffix value ~suffix:pattern
    | false, false -> String.is_substring value ~substring:pattern
  ;;

  let integer = function
    | `Int n -> Some (Int64.of_int n)
    | `Intlit s -> Int64.of_string_opt s
    | `Float f
      when Float.is_integer f
           && Float.(f >= -9223372036854775808. && f < 9223372036854775808.) ->
      Some (Int64.of_float f)
    | _ -> None
  ;;

  let number = function
    | `Float f -> f
    | `Int n -> Float.of_int n
    | `Intlit s -> Float.of_string s
    | _ -> Float.nan
  ;;

  let compare_number x y =
    match integer x, integer y with
    | Some a, Some b -> Int64.compare a b
    | _ -> Float.compare (number x) (number y)
  ;;

  let rec canonical (value : Yojson.Safe.t) : Yojson.Safe.t =
    match value with
    | `Assoc xs ->
      `Assoc
        (List.map xs ~f:(fun (k, v) -> k, canonical v)
         |> List.sort ~compare:(fun (a, _) (b, _) -> String.compare a b))
    | `List xs -> `List (List.map xs ~f:canonical)
    | `Int _ | `Intlit _ | `Float _ ->
      (match integer value with
       | Some n -> `Intlit (Int64.to_string n)
       | None -> value)
    | _ -> value
  ;;

  let equal x y = Yojson.Safe.equal (canonical x) (canonical y)

  let has_type json typ =
    match typ, json with
    | "integer", (`Int _ | `Intlit _) -> true
    | "integer", `Float f -> Float.is_integer f
    | "number", (`Int _ | `Intlit _ | `Float _)
    | "boolean", `Bool _
    | "string", `String _
    | "object", `Assoc _
    | "array", `List _
    | "null", `Null -> true
    | _ -> false
  ;;

  let limit = 32

  let error source schema_pointer instance_pointer keyword message =
    { source
    ; schema_pointer
    ; instance_pointer
    ; keyword
    ; message
    ; operation_id = None
    ; direction = None
    ; location = None
    ; status = None
    }
  ;;

  let truncate e =
    { e with keyword = "truncated"; message = "additional validation errors omitted" }
  ;;

  let check ?(references = []) ~source ~pointer schema value =
    let locate path =
      let suffix = String.drop_prefix path (String.length pointer) in
      List.find_map references ~f:(fun (prefix, origin) ->
        if String.equal suffix prefix || String.is_prefix suffix ~prefix:(prefix ^ "/")
        then
          Some (origin ^ String.drop_prefix suffix (String.length prefix))
        else
          None)
      |> Option.value ~default:path
    in
    let errors = ref []
    and count = ref 0 in
    let rec visit ~report path instance schema value =
      let valid = ref true in
      let fail_at at ip keyword =
        valid := false;
        if report && !count <= limit then (
          let e =
            error source (locate at) ip keyword ("failed " ^ keyword ^ " constraint")
          in
          errors
          := (if !count = limit then
                truncate e
              else
                e)
             :: !errors;
          Int.incr count)
      in
      let fail key = fail_at (child path key) instance key in
      let test key ok =
        if not ok then
          fail key
      in
      let descend at ip sub x =
        if not (visit ~report at ip sub x) then
          valid := false
      in
      let accepts sub = visit ~report:false path instance sub value in
      let run key =
        Option.iter (get schema key) ~f:(fun sub ->
          descend (child path key) instance sub value)
      in
      let size low high n =
        List.iter [ low; high ] ~f:(fun key ->
          match get schema key with
          | Some (`Int bound) ->
            test
              key
              (if String.equal key low then
                 n >= bound
               else
                 n <= bound)
          | _ -> ())
      in
      (match schema with
       | `Bool false -> fail_at path instance "false"
       | _ -> ());
      (match get schema "type" with
       | Some (`String t) -> test "type" (has_type value t)
       | Some types -> test "type" (List.exists (strings types) ~f:(has_type value))
       | None -> ());
      Option.iter (get schema "const") ~f:(fun x -> test "const" (equal value x));
      (match get schema "enum" with
       | Some (`List xs) -> test "enum" (List.exists xs ~f:(equal value))
       | _ -> ());
      (match value with
       | `String s ->
         size
           "minLength"
           "maxLength"
           (String.count s ~f:(fun c -> Char.to_int c land 0xc0 <> 0x80));
         (match get schema "pattern" with
          | Some (`String pat) -> test "pattern" (matches pat s)
          | _ -> ())
       | `Int _ | `Intlit _ | `Float _ ->
         List.iter
           [ "minimum"; "maximum"; "exclusiveMinimum"; "exclusiveMaximum"; "multipleOf" ]
           ~f:(fun key ->
             Option.iter (get schema key) ~f:(fun bound ->
               let n = compare_number value bound in
               test
                 key
                 (match key with
                  | "minimum" -> n >= 0
                  | "maximum" -> n <= 0
                  | "exclusiveMinimum" -> n > 0
                  | "exclusiveMaximum" -> n < 0
                  | _ ->
                    (match integer value, integer bound with
                     | Some a, Some b -> Int64.equal (Int64.rem a b) 0L
                     | _ -> Float.equal (Float.mod_float (number value) (number bound)) 0.))))
       | `List xs ->
         size "minItems" "maxItems" (List.length xs);
         (match get schema "uniqueItems" with
          | Some (`Bool true) ->
            test
              "uniqueItems"
              (not (List.contains_dup (List.map xs ~f:canonical) ~compare:Poly.compare))
          | _ -> ());
         Option.iter (get schema "items") ~f:(fun item ->
           List.iteri xs ~f:(fun i x ->
             descend (child path "items") (child instance (Int.to_string i)) item x))
       | `Assoc xs ->
         size "minProperties" "maxProperties" (List.length xs);
         let members s k = Option.value_map (get s k) ~default:[] ~f:fields in
         let props = members schema "properties"
         and patterns = members schema "patternProperties" in
         let present name = List.Assoc.mem xs name ~equal:String.equal in
         let require at key names =
           List.iter (strings names) ~f:(fun k ->
             if not (present k) then
               fail_at at (child instance k) key)
         in
         Option.iter
           (get schema "required")
           ~f:(require (child path "required") "required");
         List.iter (members schema "dependentRequired") ~f:(fun (k, names) ->
           if present k then
             require (child (child path "dependentRequired") k) "dependentRequired" names);
         let evaluated name =
           match get schema "allOf" with
           | Some (`List branches) ->
             List.exists branches ~f:(fun b ->
               List.Assoc.mem (members b "properties") name ~equal:String.equal
               || Option.is_some (get b "additionalProperties"))
           | _ -> false
         in
         let seen = Hash_set.create (module String) in
         List.iter xs ~f:(fun (name, x) ->
           let ip = child instance name in
           if Hash_set.mem seen name then
             fail_at path ip "duplicate"
           else
             Hash_set.add seen name;
           Option.iter (get schema "propertyNames") ~f:(fun sub ->
             descend (child path "propertyNames") ip sub (`String name));
           let property = List.Assoc.find props name ~equal:String.equal in
           Option.iter property ~f:(fun sub ->
             descend (child (child path "properties") name) ip sub x);
           let matching = List.filter patterns ~f:(fun (pat, _) -> matches pat name) in
           List.iter matching ~f:(fun (pat, sub) ->
             descend (child (child path "patternProperties") pat) ip sub x);
           if Option.is_none property && List.is_empty matching then (
             match
               get schema "additionalProperties"
             with
             | Some (`Bool false) ->
               fail_at (child path "additionalProperties") ip "additionalProperties"
             | Some sub -> descend (child path "additionalProperties") ip sub x
             | None ->
               if
                 Poly.equal (get schema "unevaluatedProperties") (Some (`Bool false))
                 && not (evaluated name)
               then
                 fail_at (child path "unevaluatedProperties") ip "unevaluatedProperties"))
       | `Null | `Bool _ -> ());
      List.iter [ "allOf"; "oneOf"; "anyOf" ] ~f:(fun key ->
        match get schema key with
        | Some (`List xs) when String.equal key "allOf" ->
          List.iteri xs ~f:(fun i sub ->
            descend (child (child path key) (Int.to_string i)) instance sub value)
        | Some (`List xs) ->
          test
            key
            (if String.equal key "oneOf" then
               List.count xs ~f:accepts = 1
             else
               List.exists xs ~f:accepts)
        | _ -> ());
      Option.iter (get schema "if") ~f:(fun condition ->
        run
          (if accepts condition then
             "then"
           else
             "else"));
      Option.iter (get schema "not") ~f:(fun sub -> test "not" (not (accepts sub)));
      !valid
    in
    if visit ~report:true pointer "" schema value then
      Ok ()
    else
      Error (List.rev !errors)
  ;;

  let encoded ~source ~pointer encode value =
    try Ok (encode value) with
    | Invalid_argument _ ->
      Error [ error source pointer "" "encoding" "invalid wire representation" ]
  ;;

  let validate ~source ~pointer check encode value =
    Result.bind (encoded ~source ~pointer encode value) ~f:check
  ;;

  let combine operation_id status checks =
    let direction =
      Some
        (if Option.is_some status then
           `Response
         else
           `Request)
    in
    let errors =
      List.concat_map checks ~f:(function
        | _, Ok () -> []
        | location, Error errors ->
          List.map errors ~f:(fun e ->
            { e with
              direction
            ; operation_id = Some operation_id
            ; location = Some location
            ; status
            }))
    in
    match errors with
    | [] -> Ok ()
    | e :: _ ->
      Error
        (if List.length errors > limit then
           List.take errors limit @ [ truncate e ]
         else
           errors)
  ;;

  let input check codec =
    { codec with
      decode =
        (fun json ->
          match check json with
          | Ok () -> codec.decode json
          | Error (e :: _) -> Error e.message
          | Error [] -> Error "invalid request")
    }
  ;;

  let output id status location source pointer check codec =
    let encode_checked_exn value =
      let json = encoded ~source ~pointer codec.encode value in
      match combine id (Some status) [ location, Result.bind json ~f:check ], json with
      | Ok (), Ok value -> value
      | Error errors, _ | _, Error errors -> raise (Invalid_response (id, status, errors))
    in
    { codec with encode = encode_checked_exn }
  ;;
end

module Href = struct
  open Typed_endpoint.Request_target

  type error = Typed_endpoint.Request_target.error

  let scalar = function
    | `String v -> v
    | json -> Yojson.Safe.to_string json
  ;;

  let capture name json codec x =
    try
      let v = codec.encode x in
      if Result.is_error (codec.decode v) then
        Error (Invalid_path_value name)
      else
        capture_string
          name
          (if json then
             Yojson.Safe.to_string v
           else
             scalar v)
    with
    | Invalid_argument _ -> Error (Invalid_path_value name)
  ;;

  let query name kind codec value =
    let invalid () = Error (Invalid_query_collection name) in
    match value with
    | None -> Ok []
    | Some x ->
      (try
         let v = codec.encode x in
         if Result.is_error (codec.decode v) then
           invalid ()
         else (
           match
             kind, v
           with
           | `Json, v -> query_fields name (Some `Json) (Scalar (Yojson.Safe.to_string v))
           | `Nullable, `String "null" -> invalid ()
           | (`Scalar | `Nullable), v -> query_fields name None (Scalar (scalar v))
           | ((`Csv | `Repeated) as mode), `List vs ->
             query_fields name (Some mode) (Collection (List.map vs ~f:scalar))
           | `Object (mode, decode_fields), `Assoc entries ->
             let entries =
               List.sort entries ~compare:(fun (a, _) (b, _) -> String.compare a b)
             in
             let fields = List.map entries ~f:(fun (k, v) -> k, scalar v) in
             (* An open object can carry arbitrary JSON, but form encoding
                decodes undeclared members as strings. Reject lossy links. *)
             (match decode_fields fields with
              | Ok decoded when Validation.equal decoded v ->
                query_fields name (Some (`Object mode)) (Fields fields)
              | _ -> invalid ())
           | _ -> invalid ())
       with
       | Invalid_argument _ -> invalid ())
  ;;

  let render path query =
    let open Result.Let_syntax in
    let%bind path = Result.all path in
    let%map query = Result.all query in
    render_target path (List.concat query)
  ;;
end
