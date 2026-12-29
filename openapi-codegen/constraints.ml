open! Base
open Model

(* Keep the exported schema intact. A skipped test under negation or an
   if-condition would invert the result, so drop the entire construct. *)
let prepare ~(config : Config.t) ~warn path schema =
  let skipped = ref 0 in
  let unsupported p message =
    match config.schema_constraints with
    | `Strict -> fail p "constraint" message
    | `Warn ->
      Int.incr skipped;
      warn p "constraint" (message ^ "; retained in OpenAPI only")
  in
  let rec visit ~conditional p json =
    match json with
    | `Bool _ -> json
    | `Assoc fs ->
      let skip_if = ref false in
      let pattern_map = get json "patternProperties" in
      let bad_map =
        Option.exists pattern_map ~f:(fun m -> not (List.is_empty (fields m)))
        && Option.is_none (dictionary_patterns json)
      in
      if bad_map then
        if conditional then
          unsupported (child p "patternProperties") "unsupported patternProperties"
        else
          Int.incr skipped;
      let entries =
        List.filter_map fs ~f:(fun (key, v) ->
          let at = child p key in
          let reject why =
            unsupported at why;
            None
          in
          let keep value = Some (key, value) in
          let malformed () = fail at "constraint" ("invalid " ^ key) in
          match key, v with
          | "required", `List xs
            when List.for_all xs ~f:(function
                   | `String _ -> true
                   | _ -> false) -> keep v
          | "required", _ -> malformed ()
          | ( ("properties" | "patternProperties")
            , (`List _ | `Int _ | `Intlit _ | `Float _ | `String _ | `Null | `Bool _) ) ->
            malformed ()
          | ( ("oneOf" | "allOf" | "anyOf" | "enum")
            , ( `List []
              | `Assoc _ | `Int _ | `Intlit _ | `Float _ | `String _ | `Null | `Bool _ ) )
            -> malformed ()
          | "unevaluatedProperties", _ when conditional ->
            reject "unevaluatedProperties in a condition is not supported"
          | ("patternProperties" | "additionalProperties"), _ when bad_map -> None
          | ("properties" | "patternProperties"), `Assoc xs ->
            keep
              (`Assoc
                  (List.map xs ~f:(fun (name, x) ->
                     name, visit ~conditional (child at name) x)))
          | ("allOf" | "oneOf" | "anyOf"), `List xs ->
            keep
              (`List
                  (List.mapi xs ~f:(fun i ->
                     visit ~conditional (child at (Int.to_string i)))))
          | ("if" | "then" | "else" | "not"), _ ->
            let before = !skipped in
            let value = visit ~conditional:true at v in
            if !skipped = before then
              keep value
            else (
              if not (String.equal key "not") then
                skip_if := true;
              warn at "constraint" "skipping enclosing conditional constraint";
              None)
          | ("propertyNames" | "items" | "additionalProperties"), _ ->
            keep (visit ~conditional at v)
          | "pattern", `String pat ->
            if Option.is_some (literal_pattern pat) then
              keep v
            else
              reject
                "unsupported pattern; use a literal with optional ^ and $ anchors or .*"
          | "multipleOf", `Int n when n > 0 -> keep v
          | "multipleOf", `Intlit x
            when Option.exists (Int64.of_string_opt x) ~f:(fun n -> Int64.(n > 0L)) ->
            keep v
          | "multipleOf", `Float x when Float.(x > 0.) ->
            reject "multipleOf requires a positive int64 divisor"
          | ( ("minimum" | "maximum" | "exclusiveMinimum" | "exclusiveMaximum")
            , (`Int _ | `Float _) ) -> keep v
          | ("minimum" | "maximum" | "exclusiveMinimum" | "exclusiveMaximum"), `Intlit x
            ->
            if Option.is_some (Int64.of_string_opt x) then
              keep v
            else
              reject "bound outside int64 range"
          | ( ( "minLength"
              | "maxLength"
              | "minItems"
              | "maxItems"
              | "minProperties"
              | "maxProperties" )
            , `Int n )
            when n >= 0 -> keep v
          | "uniqueItems", `Bool _ -> keep v
          | "dependentRequired", `Assoc deps ->
            List.iter deps ~f:(fun (_, values) ->
              match values with
              | `List xs
                when List.for_all xs ~f:(function
                       | `String _ -> true
                       | _ -> false) -> ()
              | _ -> malformed ());
            keep v
          | ( ( "dependentRequired"
              | "minLength"
              | "maxLength"
              | "minItems"
              | "maxItems"
              | "minProperties"
              | "maxProperties"
              | "uniqueItems"
              | "pattern"
              | "minimum"
              | "maximum"
              | "exclusiveMinimum"
              | "exclusiveMaximum"
              | "multipleOf" )
            , _ ) -> malformed ()
          | _
            when conditional
                 && not
                      (is_schema_field ~modern:true key
                       || String.is_prefix key ~prefix:"x-") ->
            reject ("unsupported conditional keyword " ^ key)
          | _ -> keep v)
      in
      `Assoc
        (List.filter entries ~f:(fun (key, _) ->
           not (!skip_if && List.mem [ "if"; "then"; "else" ] key ~equal:String.equal)))
    | _ -> fail p "constraint" "expected a schema"
  in
  visit ~conditional:false path schema
;;
