open! Base

let read_file filename =
  let channel = Stdlib.open_in_bin filename in
  let size = Stdlib.in_channel_length channel in
  let contents = Stdlib.really_input_string channel size in
  Stdlib.close_in channel;
  contents
;;

let run_compiler ~include_directories fixture =
  let output = Stdlib.Filename.temp_file "typed-endpoint-compile-fail" ".log" in
  let package = "base,uri,yojson,ppx_deriving_yojson.runtime,ppx_here.runtime-lib" in
  let arguments =
    [ "ocamlfind"; "ocamlc"; "-stop-after"; "typing"; "-package"; package ]
    @ List.concat_map include_directories ~f:(fun directory -> [ "-I"; directory ])
    @ [ "-c"; fixture ]
  in
  let command =
    String.concat ~sep:" " (List.map arguments ~f:Stdlib.Filename.quote)
    ^ " > "
    ^ Stdlib.Filename.quote output
    ^ " 2>&1"
  in
  let status = Stdlib.Sys.command command in
  let diagnostics = read_file output in
  Stdlib.Sys.remove output;
  status, diagnostics
;;

let require condition message =
  if not condition then
    Stdlib.failwith message
;;

let require_failure ~include_directories ~fixture ~expected =
  let status, diagnostics = run_compiler ~include_directories fixture in
  require (not (Int.equal status 0)) ("expected type checking to fail: " ^ fixture);
  require
    (String.is_substring diagnostics ~substring:"Error:")
    ("compiler did not report an error for " ^ fixture ^ ":\n" ^ diagnostics);
  require
    (String.is_substring diagnostics ~substring:expected)
    ("unexpected diagnostic for " ^ fixture ^ ":\n" ^ diagnostics)
;;

let () =
  match Stdlib.Array.to_list Stdlib.Sys.argv with
  | [ _
    ; core_interface
    ; testing_interface
    ; valid
    ; wrong_payload
    ; wrong_status
    ; wrong_handler
    ; wrong_stage
    ; wrong_collection_phase
    ; wrong_collection_handler
    ; wrong_collection_path
    ; wrong_schema_mapper
    ; wrong_relation_value
    ; wrong_relation_body
    ; wrong_decoder
    ; wrong_encoder
    ; wrong_negotiated_payload
    ; wrong_relation_snapshot
    ] ->
    let include_directories =
      List.map [ core_interface; testing_interface ] ~f:Stdlib.Filename.dirname
    in
    let status, diagnostics = run_compiler ~include_directories valid in
    require
      (Int.equal status 0)
      ("expected type checking to succeed from "
       ^ String.concat ~sep:", " include_directories
       ^ " while running in "
       ^ Stdlib.Sys.getcwd ()
       ^ ": "
       ^ valid
       ^ "\n"
       ^ diagnostics);
    require_failure
      ~include_directories
      ~fixture:wrong_payload
      ~expected:"expected of type";
    require_failure ~include_directories ~fixture:wrong_status ~expected:"Response.case";
    require_failure ~include_directories ~fixture:wrong_handler ~expected:"Response.case";
    require_failure
      ~include_directories
      ~fixture:wrong_stage
      ~expected:"This expression has type";
    require_failure ~include_directories ~fixture:wrong_collection_phase ~expected:"Query";
    require_failure
      ~include_directories
      ~fixture:wrong_collection_handler
      ~expected:"int list";
    require_failure ~include_directories ~fixture:wrong_collection_path ~expected:"Scalar";
    require_failure ~include_directories ~fixture:wrong_schema_mapper ~expected:"string";
    require_failure ~include_directories ~fixture:wrong_relation_value ~expected:"int";
    require_failure
      ~include_directories
      ~fixture:wrong_relation_body
      ~expected:"Response.t";
    require_failure
      ~include_directories
      ~fixture:wrong_decoder
      ~expected:"string Decoder.t";
    require_failure
      ~include_directories
      ~fixture:wrong_encoder
      ~expected:"string Encoder.t";
    require_failure ~include_directories ~fixture:wrong_negotiated_payload ~expected:"int";
    require_failure ~include_directories ~fixture:wrong_relation_snapshot ~expected:" * "
  | _ -> Stdlib.failwith "expected library interfaces and compile-fail fixtures"
;;
