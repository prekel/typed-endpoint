open! Base
module Api = Typed_endpoint_openapi

let read path =
  let channel = Stdlib.open_in_bin path in
  Exn.protect
    ~f:(fun () -> Yojson.Safe.from_channel channel)
    ~finally:(fun () -> Stdlib.close_in channel)
;;

let () =
  let command = ref None
  and inputs = ref []
  and config = ref ""
  and directory = ref ""
  and report = ref ""
  and keep_going = ref false
  and output = ref "" in
  let flags =
    [ ( "--input"
      , Stdlib.Arg.String (fun path -> inputs := (None, path) :: !inputs)
      , "Input JSON (repeatable)" )
    ; ( "--group-input"
      , Stdlib.Arg.String
          (fun value ->
            match String.lsplit2 value ~on:'=' with
            | Some (group, path) when not (String.is_empty group || String.is_empty path)
              -> inputs := (Some group, path) :: !inputs
            | _ -> raise (Stdlib.Arg.Bad "--group-input expects GROUP=FILE"))
      , "Group and input JSON (repeatable)" )
    ; ( "--input-dir"
      , Stdlib.Arg.Set_string directory
      , "Directory of independent JSON inputs (generate-batch)" )
    ; ( "--keep-going"
      , Stdlib.Arg.Set keep_going
      , "Continue after invalid documents (generate-batch)" )
    ; "--report", Stdlib.Arg.Set_string report, "JSON results file (generate-batch)"
    ; "--config", Stdlib.Arg.Set_string config, "Configuration JSON"
    ; "--output-dir", Stdlib.Arg.Set_string output, "Existing output directory"
    ]
  in
  let run () =
    Stdlib.Arg.parse
      flags
      (fun arg ->
         match !command, arg with
         | None, "generate" -> command := Some `Generate
         | None, "generate-batch" -> command := Some `Batch
         | None, "validate" -> command := Some `Validate
         | _ ->
           raise (Stdlib.Arg.Bad (Stdlib.Printf.sprintf "unexpected argument %s" arg)))
      "typed-endpoint-openapi (generate | generate-batch | validate) [options]";
    let command = Option.value !command ~default:`Generate in
    if
      (not (Poly.equal command `Batch))
      && (!keep_going || not (String.is_empty !directory && String.is_empty !report))
    then
      raise
        (Stdlib.Arg.Bad "--input-dir, --keep-going and --report require generate-batch");
    if List.is_empty !inputs && String.is_empty !directory then
      raise (Stdlib.Arg.Bad "at least one --input or --group-input is required");
    (match command with
     | (`Generate | `Batch) when String.is_empty !output ->
       raise (Stdlib.Arg.Bad "generation requires --output-dir")
     | `Validate when not (String.is_empty !output) ->
       raise (Stdlib.Arg.Bad "validate takes no --output-dir")
     | _ -> ());
    let prefix =
      match command, !inputs with
      | `Generate, [ (None, path) ] -> path ^ ": "
      | _ -> ""
    in
    let checked ?(prefix = prefix) = function
      | Ok result -> result
      | Error errors ->
        List.iter errors ~f:(fun e ->
          Stdlib.prerr_endline (prefix ^ Api.Diagnostic.to_string e));
        Stdlib.exit 1
    in
    let config_path = !config in
    let config =
      if String.is_empty !config then
        Api.Config.default
      else
        checked ~prefix:(config_path ^ ": ") (Api.Config.of_yojson (read !config))
    in
    let on_warning diagnostic =
      Stdlib.prerr_endline (prefix ^ "warning: " ^ Api.Diagnostic.to_string diagnostic)
    in
    let single =
      match !inputs with
      | [ (None, _) ] -> true
      | _ -> false
    in
    let inputs = List.rev !inputs in
    let read_source (group, path) =
      let name =
        if single && Poly.equal command `Generate then
          ""
        else
          Option.value group ~default:(Stdlib.Filename.basename path)
      in
      { Api.Source.name; group; document = read path }
    in
    match command with
    | `Batch ->
      let files =
        List.map inputs ~f:(function
          | None, path -> path
          | Some _, _ ->
            raise (Stdlib.Arg.Bad "generate-batch does not accept --group-input"))
      in
      Batch.run
        ~read
        ~config
        ~config_path
        ~directory:!directory
        ~files
        ~output:!output
        ~keep_going:!keep_going
        ~report:!report
    | `Validate | `Generate ->
      let sources =
        List.filter_map inputs ~f:(fun ((_, path) as input) ->
          try Some (read_source input) with
          | Yojson.Json_error message ->
            Stdlib.prerr_endline (Stdlib.Printf.sprintf "%s: %s" path message);
            None
          | Stdlib.Sys_error message ->
            Stdlib.prerr_endline message;
            None)
      in
      if List.is_empty sources then
        Stdlib.exit 1;
      let files =
        checked (Api.generate_sources ~config ~on_warning ~collect_errors:true sources)
      in
      if List.length sources <> List.length inputs then
        Stdlib.exit 1;
      if Poly.equal command `Generate then
        List.iter files ~f:(fun (file : Api.Generated_file.t) ->
          Batch.write (Stdlib.Filename.concat !output file.path) file.contents)
  in
  try run () with
  | Unix.Unix_error (err, _, path) ->
    Stdlib.prerr_endline (path ^ ": " ^ Unix.error_message err);
    Stdlib.exit 1
  | Stdlib.Arg.Bad message | Yojson.Json_error message | Stdlib.Sys_error message ->
    Stdlib.prerr_endline message;
    Stdlib.exit 1
;;
