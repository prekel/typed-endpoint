open! Base
module Api = Typed_endpoint_openapi
module Path = Stdlib.Filename

let bad message = raise (Stdlib.Arg.Bad message)

let stem path =
  let base = Path.basename path in
  if not (String.is_suffix base ~suffix:".json") then
    bad ("expected a .json file: " ^ path);
  let name = String.drop_suffix base 5 in
  if List.mem [ ""; "."; ".." ] name ~equal:String.equal then
    bad ("invalid filename: " ^ path);
  name
;;

let canonical path =
  if String.is_empty path then
    ""
  else if Stdlib.Sys.file_exists path then
    Unix.realpath path
  else
    Path.concat (Unix.realpath (Path.dirname path)) (Path.basename path)
;;

let inputs ~directory ~config_path ~report files =
  let config_path = canonical config_path in
  if
    (not (String.is_empty report))
    && (String.equal report config_path
        || List.exists files ~f:(fun p -> String.equal (canonical p) report))
  then
    bad "report must not overwrite an input or configuration";
  let paths =
    if String.is_empty directory then
      files
    else
      Stdlib.Sys.readdir directory
      |> Array.to_list
      |> List.filter_map ~f:(fun name ->
        let path = Path.concat directory name in
        if String.is_suffix name ~suffix:".json" && not (Stdlib.Sys.is_directory path)
        then (
          let absolute = canonical path in
          if String.equal absolute config_path then
            None
          else if String.equal absolute report then (
            match
              Yojson.Safe.from_file path
            with
            | `Assoc [ ("files", `List _) ] -> None
            | _ -> bad "report must not overwrite an input")
          else
            Some path)
        else
          None)
      |> List.append files
  in
  if List.is_empty paths then
    bad "no input JSON documents";
  if List.contains_dup (List.map paths ~f:stem) ~compare:String.compare then
    bad "batch inputs must have unique filenames";
  List.sort paths ~compare:String.compare
;;

let ensure_dir path =
  if Stdlib.Sys.file_exists path then (
    if not (Stdlib.Sys.is_directory path) then
      bad ("not a directory: " ^ path))
  else
    Stdlib.Sys.mkdir path 0o755
;;

let write path contents =
  let tmp, channel =
    Path.open_temp_file ~temp_dir:(Path.dirname path) ".openapi-" ".tmp"
  in
  Exn.protect
    ~f:(fun () ->
      Stdlib.output_string channel contents;
      Stdlib.close_out channel;
      Stdlib.Sys.rename tmp path)
    ~finally:(fun () ->
      Stdlib.close_out_noerr channel;
      if Stdlib.Sys.file_exists tmp then
        Stdlib.Sys.remove tmp)
;;

let diagnostic (d : Api.Diagnostic.t) =
  `Assoc [ "path", `String d.path; "code", `String d.code; "message", `String d.message ]
;;

let run
      ~selection
      ~read
      ~config
      ~config_path
      ~directory
      ~files
      ~output
      ~keep_going
      ~report
  =
  ensure_dir output;
  let paths = inputs ~directory ~config_path ~report:(canonical report) files in
  if String.is_suffix report ~suffix:".ml" || String.is_suffix report ~suffix:".mli" then
    bad "report must not overwrite OCaml sources";
  let generate path =
    let dir = Path.concat output (stem path) in
    let warnings = ref [] in
    let on_warning d = warnings := d :: !warnings in
    let result =
      try
        let doc = read path in
        Result.map
          (Api.generate
             ~source_name:(Path.basename path)
             ~selection
             ~config
             ~on_warning
             ~collect_errors:true
             doc)
          ~f:(fun generated ->
            if
              Stdlib.Sys.file_exists dir && Poly.equal (Unix.lstat dir).st_kind Unix.S_LNK
            then
              bad ("output subdirectory is a symbolic link: " ^ dir);
            ensure_dir dir;
            List.iter generated ~f:(fun (file : Api.Generated_file.t) ->
              write (Path.concat dir file.path) file.contents))
      with
      | Yojson.Json_error message ->
        Error [ { Api.Diagnostic.path = "#"; code = "json"; message } ]
      | Stdlib.Arg.Bad message | Stdlib.Sys_error message ->
        Error [ { Api.Diagnostic.path = "#"; code = "io"; message } ]
    in
    let errors =
      match result with
      | Ok () -> []
      | Error es -> es
    in
    let warnings = List.rev !warnings in
    let log prefix d =
      Stdlib.Printf.eprintf "%s: %s%s\n" path prefix (Api.Diagnostic.to_string d)
    in
    List.iter warnings ~f:(log "warning: ");
    List.iter errors ~f:(log "");
    let ok = Result.is_ok result in
    ( ok
    , `Assoc
        [ "input", `String path
        ; ( "output"
          , if ok then
              `String dir
            else
              `Null )
        ; "ok", `Bool ok
        ; "warnings", `List (List.map warnings ~f:diagnostic)
        ; "errors", `List (List.map errors ~f:diagnostic)
        ] )
  in
  let rec loop acc failed = function
    | [] -> List.rev acc, failed
    | path :: rest ->
      let ok, entry = generate path in
      let acc = entry :: acc in
      if (not ok) && not keep_going then
        List.rev acc, true
      else
        loop acc (failed || not ok) rest
  in
  let entries, failed = loop [] false paths in
  if not (String.is_empty report) then
    write report (Yojson.Safe.pretty_to_string (`Assoc [ "files", `List entries ]) ^ "\n");
  if failed then
    Stdlib.exit 1
;;
