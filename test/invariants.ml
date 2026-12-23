open! Base
open Typed_endpoint
module Endpoint = Make (Typed_endpoint_testing)
module Io = Endpoint.Io
open Io.Let_syntax
open Endpoint

module Testing_conformance = Typed_endpoint_testing.Backend_conformance.Make (struct
    module Backend = Typed_endpoint_testing

    let call app ?headers ?body meth target =
      Typed_endpoint_testing.Client.call app ?headers ?body meth target
    ;;

    let status = Typed_endpoint_testing.Response.status
    let header = Typed_endpoint_testing.Response.header
    let body response = Typed_endpoint_testing.Response.body response
  end)

let%test_unit "Status.code maps every named status" =
  let statuses : (Status.t * int) list =
    [ `Continue, 100
    ; `Switching_protocols, 101
    ; `Processing, 102
    ; `Checkpoint, 103
    ; `OK, 200
    ; `Created, 201
    ; `Accepted, 202
    ; `Non_authoritative_information, 203
    ; `No_content, 204
    ; `Reset_content, 205
    ; `Partial_content, 206
    ; `Multi_status, 207
    ; `Already_reported, 208
    ; `Im_used, 226
    ; `Multiple_choices, 300
    ; `Moved_permanently, 301
    ; `Found, 302
    ; `See_other, 303
    ; `Not_modified, 304
    ; `Use_proxy, 305
    ; `Switch_proxy, 306
    ; `Temporary_redirect, 307
    ; `Permanent_redirect, 308
    ; `Bad_request, 400
    ; `Unauthorized, 401
    ; `Payment_required, 402
    ; `Forbidden, 403
    ; `Not_found, 404
    ; `Method_not_allowed, 405
    ; `Not_acceptable, 406
    ; `Proxy_authentication_required, 407
    ; `Request_timeout, 408
    ; `Conflict, 409
    ; `Gone, 410
    ; `Length_required, 411
    ; `Precondition_failed, 412
    ; `Request_entity_too_large, 413
    ; `Request_uri_too_long, 414
    ; `Unsupported_media_type, 415
    ; `Requested_range_not_satisfiable, 416
    ; `Expectation_failed, 417
    ; `I_m_a_teapot, 418
    ; `Enhance_your_calm, 420
    ; `Unprocessable_entity, 422
    ; `Locked, 423
    ; `Failed_dependency, 424
    ; `Upgrade_required, 426
    ; `Precondition_required, 428
    ; `Too_many_requests, 429
    ; `Request_header_fields_too_large, 431
    ; `No_response, 444
    ; `Retry_with, 449
    ; `Blocked_by_windows_parental_controls, 450
    ; `Wrong_exchange_server, 451
    ; `Client_closed_request, 499
    ; `Internal_server_error, 500
    ; `Not_implemented, 501
    ; `Bad_gateway, 502
    ; `Service_unavailable, 503
    ; `Gateway_timeout, 504
    ; `Http_version_not_supported, 505
    ; `Variant_also_negotiates, 506
    ; `Insufficient_storage, 507
    ; `Loop_detected, 508
    ; `Bandwidth_limit_exceeded, 509
    ; `Not_extended, 510
    ; `Network_authentication_required, 511
    ; `Network_read_timeout_error, 598
    ; `Network_connect_timeout_error, 599
    ; `Code 799, 799
    ]
  in
  List.iter statuses ~f:(fun (status, expected) ->
    assert (Int.equal (Status.code status) expected))
;;

module Item = struct
  type t =
    { id : int
    ; name : string
    }
  [@@deriving yojson, jsonschema]

  let t_jsonschema : t Json_schema.t =
    Json_schema.with_openapi ~schema_name:"Item" ~description:"An item" t_jsonschema
  ;;

  let of_yojson = of_yojson
end

module Error_payload = struct
  type t =
    { kind : string
    ; message : string
    }
  [@@deriving yojson, jsonschema]

  let t_jsonschema : t Json_schema.t =
    Json_schema.with_openapi
      ~schema_name:"RequestError"
      ~description:"A request error"
      t_jsonschema
  ;;
end

let error_kind : Decode_error.t -> string = function
  | Invalid_parameter _ -> "invalid_parameter"
  | Missing_parameter _ -> "missing_parameter"
  | Duplicate_parameter _ -> "duplicate_parameter"
  | Invalid_json _ -> "invalid_json"
  | Invalid_body _ -> "invalid_body"
  | Unsupported_media_type _ -> "unsupported_media_type"
  | Body_too_large _ -> "body_too_large"
;;

let error_message : Decode_error.t -> string = function
  | Invalid_parameter { error; _ } | Invalid_json { error } | Invalid_body { error } ->
    error
  | Missing_parameter { name; _ } -> "missing " ^ name
  | Duplicate_parameter { name; _ } -> "duplicate " ^ name
  | Unsupported_media_type { actual; _ } -> Option.value actual ~default:"missing"
  | Body_too_large { max_bytes } -> Int.to_string max_bytes
;;

let decode_error =
  Decode_error_response.json
    ~payload:(module Error_payload)
    ~map:(fun error ->
      Error_payload.{ kind = error_kind error; message = error_message error })
;;

let group ?decode_error routes =
  Group.make_with_context
    ~context:(Context.return ())
    ?decode_error
    ~description:"Test API"
    routes
;;

let echo_route ?(max_body_bytes = 64) () =
  let ok = case `OK (Response.json (module Item)) in
  post / "items"
  |> documented ~operation_id:"echoItem"
  |> accepts
       (Request.json
          ~max_body_bytes
          ~media_types:[ "application/json"; "application/vnd.test+json" ]
          (module Item))
  |> returns ok
  ==> fun ok () body ->
  let%bind item = Request_body.read body in
  match item with
  | Ok item -> respond ok item
  | Error error -> Request_body.reject error
;;

let binary_route =
  let ok = case `OK (Response.text ~description:"Byte length" ()) in
  post / "binary"
  |> documented ~operation_id:"uploadBinary"
  |> accepts (Request.binary ~max_body_bytes:4 ~description:"Opaque bytes" ())
  |> returns ok
  ==> fun ok () body ->
  let%bind bytes = Request_body.read body in
  match bytes with
  | Ok bytes -> respond ok (Int.to_string (String.length bytes))
  | Error error -> Request_body.reject error
;;

let call = Typed_endpoint_testing.Client.call

let%test_unit "each compilation sets its own body ceiling across groups" =
  let text =
    post / "text"
    |> documented
    |> accepts (Request.text ())
    |> returns (case `OK (Response.empty ()))
    ==> fun ok () body ->
    let%bind result = Request_body.read body in
    match result with
    | Ok _ -> respond ok ()
    | Error error -> Request_body.reject error
  in
  let groups = [ group [ text ]; group ~decode_error [ echo_route (); binary_route ] ] in
  let small = compile_exn ~max_body_bytes:8 groups |> Compiled.app in
  let large = compile_exn ~max_body_bytes:1_048_577 groups |> Compiled.app in
  let default = compile_exn groups |> Compiled.app in
  let check app path media_type size expected =
    let response =
      call
        app
        ~headers:[ "content-type", media_type ]
        ~body:(String.make size 'x')
        `POST
        path
    in
    assert (Typed_endpoint_testing.Response.status response = expected)
  in
  check small "/text" "text/plain" 8 200;
  check small "/text" "text/plain" 9 413;
  check small "/binary" "application/octet-stream" 5 413;
  check large "/text" "text/plain" 1_048_577 200;
  check default "/text" "text/plain" 1_048_577 413
;;

let%expect_test "the application ceiling caps larger JSON limits before decoding" =
  let app =
    compile_exn ~max_body_bytes:8 [ group ~decode_error [ echo_route () ] ]
    |> Compiled.app
  in
  let response =
    call
      app
      ~headers:[ "content-type", "application/json" ]
      ~body:"123456789"
      `POST
      "/items"
  in
  Stdlib.Printf.printf
    "%d %s"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response);
  [%expect {| 413 {"kind":"body_too_large","message":"8"} |}]
;;

module Counting_backend = struct
  include Typed_endpoint_testing

  let reads = ref 0

  let body_to_string ~max_bytes request =
    Int.incr reads;
    Typed_endpoint_testing.body_to_string ~max_bytes request
  ;;
end

let%expect_test "request body stays unread until read and is read only once" =
  let module E = Make (Counting_backend) in
  let open E in
  let open Io.Let_syntax in
  let ignored =
    post / "ignored"
    |> documented
    |> accepts (Request.text ~description:"Body" ())
    |> returns (case `OK (Response.text ~description:"Result" ()))
    ==> fun ok () _body -> respond ok "ignored"
  in
  let repeated =
    post / "repeated"
    |> documented
    |> accepts (Request.text ~max_body_bytes:4 ~description:"Body" ())
    |> returns (case `OK (Response.text ~description:"Result" ()))
    ==> fun ok () body ->
    let%bind first = Request_body.read body in
    let%bind second = Request_body.read body in
    match first, second with
    | Ok first, Ok second -> respond ok (first ^ second)
    | Error error, Error _ -> Request_body.reject error
    | _ -> failwith "memoized body returned inconsistent results"
  in
  let app =
    compile_exn
      [ Group.make_with_context
          ~context:(Context.return ())
          ~description:"Body"
          [ ignored; repeated ]
      ]
    |> Compiled.app
  in
  Counting_backend.reads := 0;
  let ignored_response =
    call app ~headers:[ "content-type", "application/json" ] ~body:"data" `POST "/ignored"
  in
  Stdlib.Printf.printf
    "ignored=%d reads=%d\n"
    (Typed_endpoint_testing.Response.status ignored_response)
    !Counting_backend.reads;
  [%expect {| ignored=200 reads=0 |}];
  let repeated_response =
    call app ~headers:[ "content-type", "text/plain" ] ~body:"data" `POST "/repeated"
  in
  Stdlib.Printf.printf
    "repeated=%s reads=%d\n"
    (Typed_endpoint_testing.Response.body repeated_response)
    !Counting_backend.reads;
  [%expect {| repeated=datadata reads=1 |}];
  let too_large =
    call app ~headers:[ "content-type", "text/plain" ] ~body:"large" `POST "/repeated"
  in
  Stdlib.Printf.printf
    "too_large=%d reads=%d\n"
    (Typed_endpoint_testing.Response.status too_large)
    !Counting_backend.reads;
  [%expect {| too_large=413 reads=2 |}]
;;

let%expect_test "deferred rejection uses endpoint, group, then compile policy" =
  let policy kind =
    Decode_error_response.json
      ~payload:(module Error_payload)
      ~map:(fun _ -> Error_payload.{ kind; message = kind })
  in
  let route ?decode_error path =
    post / path
    |> documented ?decode_error
    |> accepts (Request.text ~description:"Body" ())
    |> returns (case `OK (Response.empty ~description:"OK" ()))
    ==> fun ok () body ->
    let%bind result = Request_body.read body in
    match result with
    | Ok _ -> respond ok ()
    | Error error -> Request_body.reject error
  in
  let compiled =
    compile_exn
      ~decode_error:(policy "compile")
      [ group
          ~decode_error:(policy "group")
          [ route ~decode_error:(policy "endpoint") "endpoint"; route "group" ]
      ; group [ route "compile" ]
      ]
  in
  let app = Compiled.app compiled in
  let print path =
    let response = call app ~headers:[ "content-type", "application/json" ] `POST path in
    Stdlib.Printf.printf
      "%d %s"
      (Typed_endpoint_testing.Response.status response)
      (Typed_endpoint_testing.Response.body response)
  in
  print "/endpoint";
  [%expect {| 415 {"kind":"endpoint","message":"endpoint"} |}];
  print "/group";
  [%expect {| 415 {"kind":"group","message":"group"} |}];
  print "/compile";
  [%expect {| 415 {"kind":"compile","message":"compile"} |}]
;;

let%test_unit "testing backend passes the shared conformance suite" =
  Testing_conformance.run ()
;;

let%expect_test "backend IO exposes Base monad syntax" =
  let open Io.Let_syntax in
  let computation =
    let%bind left = return 20 in
    let%map right = return 22 in
    left + right
  in
  Stdlib.Printf.printf "%d" computation;
  [%expect {| 42 |}]
;;

let%expect_test "request bodies enforce media type, decode errors, and size limit" =
  let compiled = compile_exn [ group ~decode_error [ echo_route () ] ] in
  let app = Compiled.app compiled in
  let request content_type body =
    call app ~headers:[ "content-type", content_type ] ~body `POST "/items"
  in
  let cases =
    [ request "application/vnd.test+json; charset=utf-8" {|{"id":1,"name":"ok"}|}
    ; request "text/plain" {|{"id":1,"name":"wrong"}|}
    ; request "application/json" "{"
    ; request "application/json" (String.make 65 'x')
    ]
  in
  List.iter cases ~f:(fun response ->
    Stdlib.Printf.printf
      "%d %s\n"
      (Typed_endpoint_testing.Response.status response)
      (Typed_endpoint_testing.Response.body response));
  [%expect
    {|
    200 {"id":1,"name":"ok"}
    415 {"kind":"unsupported_media_type","message":"text/plain"}
    400 {"kind":"invalid_json","message":"Line 1, bytes 0-1:\nUnexpected end of input"}
    413 {"kind":"body_too_large","message":"64"}
    |}]
;;

let%expect_test "binary bodies enforce media type and render their OpenAPI schema" =
  let compiled = compile_exn [ group ~decode_error [ binary_route ] ] in
  let app = Compiled.app compiled in
  let invoke content_type body =
    call app ~headers:[ "content-type", content_type ] ~body `POST "/binary"
  in
  let open Yojson.Safe.Util in
  let schema =
    Compiled.openapi compiled
    |> member "paths"
    |> member "/binary"
    |> member "post"
    |> member "requestBody"
    |> member "content"
    |> member "application/octet-stream"
    |> member "schema"
  in
  List.iter
    [ invoke "application/octet-stream" "data"
    ; invoke "text/plain" "data"
    ; invoke "application/octet-stream" "large"
    ]
    ~f:(fun response ->
      Stdlib.Printf.printf
        "%d:%s "
        (Typed_endpoint_testing.Response.status response)
        (Typed_endpoint_testing.Response.body response));
  Stdlib.Printf.printf
    "schema=%s/%s"
    (schema |> member "type" |> to_string)
    (schema |> member "format" |> to_string);
  [%expect
    {|
    200:4 415:{"kind":"unsupported_media_type","message":"text/plain"} 413:{"kind":"body_too_large","message":"4"} schema=string/binary |}]
;;

let%expect_test "named schemas are components and operations use references" =
  let document =
    compile_exn [ group ~decode_error [ echo_route () ] ] |> Compiled.openapi
  in
  let open Yojson.Safe.Util in
  let schema = document |> member "components" |> member "schemas" |> member "Item" in
  let request_ref =
    document
    |> member "paths"
    |> member "/items"
    |> member "post"
    |> member "requestBody"
    |> member "content"
    |> member "application/json"
    |> member "schema"
    |> member "$ref"
    |> to_string
  in
  Stdlib.Printf.printf
    "component=%b ref=%s"
    (not (Yojson.Safe.equal schema `Null))
    request_ref;
  [%expect {| component=true ref=#/components/schemas/Item |}]
;;

let%expect_test "OpenAPI declares every automatic body error status" =
  let document =
    compile_exn ~max_body_bytes:8 [ group ~decode_error [ echo_route () ] ]
    |> Compiled.openapi
  in
  let open Yojson.Safe.Util in
  let responses =
    document |> member "paths" |> member "/items" |> member "post" |> member "responses"
  in
  List.iter [ "400"; "413"; "415" ] ~f:(fun status ->
    Stdlib.Printf.printf
      "%s=%b "
      status
      (not (Yojson.Safe.equal (responses |> member status) `Null)));
  [%expect {| 400=true 413=true 415=true |}]
;;

let%expect_test "a safe decode-error policy is available by default" =
  let compiled = compile_exn [ group [ echo_route () ] ] in
  let app = Compiled.app compiled in
  let unsupported =
    call app ~headers:[ "content-type", "text/plain" ] ~body:"not json" `POST "/items"
  in
  let invalid_json =
    call app ~headers:[ "content-type", "application/json" ] ~body:"{" `POST "/items"
  in
  let invalid_body =
    call
      app
      ~headers:[ "content-type", "application/json" ]
      ~body:{|{"id":"secret","name":"hidden"}|}
      `POST
      "/items"
  in
  let open Yojson.Safe.Util in
  let document = Compiled.openapi compiled in
  let schema_ref =
    document
    |> member "paths"
    |> member "/items"
    |> member "post"
    |> member "responses"
    |> member "415"
    |> (fun response ->
    match member "$ref" response with
    | `String reference ->
      document
      |> member "components"
      |> member "responses"
      |> member (String.chop_prefix_exn reference ~prefix:"#/components/responses/")
    | _ -> response)
    |> member "content"
    |> member "application/json"
    |> member "schema"
    |> member "$ref"
    |> to_string
  in
  List.iter [ unsupported; invalid_json; invalid_body ] ~f:(fun response ->
    Stdlib.Printf.printf
      "%d %s\n"
      (Typed_endpoint_testing.Response.status response)
      (Typed_endpoint_testing.Response.body response));
  Stdlib.print_string schema_ref;
  [%expect
    {|
    415 {"code":"unsupported_media_type","message":"request content type is not supported"}
    400 {"code":"invalid_json","message":"request body is not valid JSON"}
    400 {"code":"invalid_body","message":"request body does not match the declared schema"}
    #/components/schemas/TypedEndpointDecodeError
    |}]
;;

let primitive_route =
  let ok = case `OK (Response.text ~description:"Decoded values" ()) in
  get
  / "primitive"
  /: arg "id" (Parameter.int ~description:"Integer identifier" ())
  /! arg "enabled" (Parameter.bool ~description:"Whether it is enabled" ())
  |> documented
  |> accepts Request.empty
  |> returns ok
  ==> fun id enabled ok () () ->
  respond ok (Int.to_string id ^ ":" ^ Bool.to_string enabled)
;;

let staged_route =
  let ok = case `OK (Response.text ~description:"Decoded values" ()) in
  get
  / "staged"
  /: arg "id" (Parameter.int ~description:"Identifier" ())
  /! arg "enabled" (Parameter.bool ~description:"Enabled" ())
  |> documented
       ~operation_id:"stagedRoute"
       ~summary:"Staged route"
       ~description:"Exercises the URI-first staged facade."
  |> accepts Request.empty
  |> returns ok
  ==> fun id enabled ok () () ->
  respond ok (Int.to_string id ^ ":" ^ Bool.to_string enabled)
;;

let%expect_test "staged URI DSL preserves handler order and OpenAPI" =
  let compiled = compile_exn [ group [ staged_route ] ] in
  let response = call (Compiled.app compiled) `GET "/staged/42?enabled=true" in
  let open Yojson.Safe.Util in
  let operation =
    Compiled.openapi compiled |> member "paths" |> member "/staged/{id}" |> member "get"
  in
  Stdlib.Printf.printf
    "%d %s operation=%s params=%d"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response)
    (operation |> member "operationId" |> to_string)
    (operation |> member "parameters" |> to_list |> List.length);
  [%expect {| 200 42:true operation=stagedRoute params=2 |}]
;;

let%expect_test "typed request and response headers drive runtime and OpenAPI" =
  let version =
    Header.required "X-Api-Version" (Header.int ~description:"API version" ())
  in
  let request_id =
    Header.optional "X-Request-Id" (Header.string ~description:"Request identifier" ())
  in
  let result =
    Header.required "X-Result" (Header.string ~description:"Result marker" ())
  in
  let route =
    let ok =
      case
        `OK
        (Response.text ~description:"Header result" () |> Response.with_header result)
    in
    get / "headers"
    |> header version
    |> header request_id
    |> documented ~operation_id:"typedHeaders"
    |> accepts Request.empty
    |> returns ok
    ==> fun version request_id ok () () ->
    let request_id = Option.value request_id ~default:"none" in
    respond ok ("ok", Int.to_string version ^ ":" ^ request_id)
  in
  let compiled = compile_exn [ group [ route ] ] in
  let response =
    call
      (Compiled.app compiled)
      ~headers:[ "x-api-version", "2"; "X-Request-ID", "req-1" ]
      `GET
      "/headers"
  in
  let missing = call (Compiled.app compiled) `GET "/headers" in
  let open Yojson.Safe.Util in
  let operation =
    Compiled.openapi compiled |> member "paths" |> member "/headers" |> member "get"
  in
  let parameters = operation |> member "parameters" |> to_list in
  let documented_header =
    operation
    |> member "responses"
    |> member "200"
    |> member "headers"
    |> member "X-Result"
  in
  Stdlib.Printf.printf
    "status=%d body=%s result=%s missing=%d params=%d required=%b"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response)
    (Typed_endpoint_testing.Response.header response "x-result"
     |> Option.value ~default:"none")
    (Typed_endpoint_testing.Response.status missing)
    (List.length parameters)
    (documented_header |> member "required" |> to_bool);
  [%expect {| status=200 body=2:req-1 result=ok missing=400 params=2 required=true |}]
;;

let%expect_test "response header values reject line breaks without echoing the value" =
  let unsafe =
    Header.required "X-Value" (Header.string ~description:"Validated value" ())
  in
  let route =
    let ok =
      case `OK (Response.text ~description:"Response" () |> Response.with_header unsafe)
    in
    get / "unsafe-header" |> documented |> accepts Request.empty |> returns ok
    ==> fun ok () () -> respond ok ("bad\r\nInjected: yes", "body")
  in
  let app = compile_exn [ group [ route ] ] |> Compiled.app in
  (try ignore (call app `GET "/unsafe-header" : Typed_endpoint_testing.response) with
   | Runtime_error error -> Stdlib.print_endline (Runtime_error.to_string error));
  [%expect
    {| invalid response header X-Value: value contains a carriage return or line feed |}]
;;

let%expect_test "response header values reject NUL and other forbidden controls" =
  let unsafe =
    Header.required "X-Value" (Header.string ~description:"Validated value" ())
  in
  let route =
    let ok =
      case `OK (Response.text ~description:"Response" () |> Response.with_header unsafe)
    in
    get / "nul-header" |> documented |> accepts Request.empty |> returns ok
    ==> fun ok () () -> respond ok ("value\000tail", "body")
  in
  let app = compile_exn [ group [ route ] ] |> Compiled.app in
  (try ignore (call app `GET "/nul-header" : Typed_endpoint_testing.response) with
   | Runtime_error error -> Stdlib.print_endline (Runtime_error.to_string error));
  [%expect
    {| invalid response header X-Value: value contains a forbidden control character |}]
;;

let empty_response_route =
  let ok = case `OK (Response.empty ~description:"No representation" ()) in
  get / "empty" |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
  respond ok ()
;;

let%expect_test "testing client exposes representation and routing headers" =
  let app =
    compile_exn [ group [ primitive_route; empty_response_route ] ] |> Compiled.app
  in
  let text = call app `GET "/primitive/42?enabled=true" in
  let empty = call app `GET "/empty" in
  let wrong_method = call app `POST "/primitive/42?enabled=true" in
  let header response name =
    Typed_endpoint_testing.Response.header response name |> Option.value ~default:"none"
  in
  Stdlib.Printf.printf
    "text=%s empty=%s allow=%s error=%s"
    (header text "Content-Type")
    (header empty "content-type")
    (header wrong_method "ALLOW")
    (header wrong_method "content-type");
  [%expect
    {|
    text=text/plain; charset=utf-8 empty=none allow=GET error=text/plain; charset=utf-8 |}]
;;

let%expect_test "static routes take precedence over path captures" =
  let captured =
    let ok = case `OK (Response.text ~description:"Captured" ()) in
    get / "priority" /: arg "value" (Parameter.string ~description:"Captured value" ())
    |> documented
    |> accepts Request.empty
    |> returns ok
    ==> fun value ok () () -> respond ok ("capture:" ^ value)
  in
  let fixed =
    let ok = case `OK (Response.text ~description:"Static" ()) in
    get / "priority" / "fixed" |> documented |> accepts Request.empty |> returns ok
    ==> fun ok () () -> respond ok "static"
  in
  let app = compile_exn [ group [ captured; fixed ] ] |> Compiled.app in
  let fixed = call app `GET "/priority/fixed" in
  let captured = call app `GET "/priority/other" in
  Stdlib.Printf.printf
    "%s %s"
    (Typed_endpoint_testing.Response.body fixed)
    (Typed_endpoint_testing.Response.body captured);
  [%expect {| static capture:other |}]
;;

let%expect_test "built-in parameter codecs drive runtime parsing and OpenAPI" =
  let module Float_parameter = (val Parameter.float ~description:"Finite number" ()) in
  let compiled = compile_exn [ group [ primitive_route ] ] in
  let app = Compiled.app compiled in
  let ok = call app `GET "/primitive/42?enabled=true" in
  let invalid = call app `GET "/primitive/nope?enabled=yes" in
  let open Yojson.Safe.Util in
  let parameters =
    Compiled.openapi compiled
    |> member "paths"
    |> member "/primitive/{id}"
    |> member "get"
    |> member "parameters"
    |> to_list
  in
  List.iter [ ok; invalid ] ~f:(fun response ->
    Stdlib.Printf.printf
      "%d %s\n"
      (Typed_endpoint_testing.Response.status response)
      (Typed_endpoint_testing.Response.body response));
  parameters
  |> List.map ~f:(fun parameter ->
    (parameter |> member "name" |> to_string)
    ^ ":"
    ^ (parameter |> member "schema" |> member "type" |> to_string))
  |> String.concat ~sep:" "
  |> Stdlib.print_string;
  Stdlib.Printf.printf
    "\nfloat:finite=%b,nan=%b,infinity=%b"
    (Result.is_ok (Float_parameter.of_string "1.5"))
    (Result.is_ok (Float_parameter.of_string "nan"))
    (Result.is_ok (Float_parameter.of_string "infinity"));
  [%expect
    {|
    200 42:true
    400 {"code":"invalid_parameter","message":"invalid path parameter id"}
    id:integer enabled:boolean
    float:finite=true,nan=false,infinity=false |}]
;;

let dependency_context =
  let open Context.Let_syntax in
  let%map values = Context.all [ Dependency.value 20; Dependency.value 21 ]
  and final_value = Context.return 1 in
  List.fold values ~init:final_value ~f:( + )
;;

let dependency_route =
  let ok = case `OK (Response.text ~description:"Injected value" ()) in
  get / "dependency" |> documented |> accepts Request.empty |> returns ok
  ==> fun ok value () -> respond ok (Int.to_string value)
;;

let%expect_test "Context applicative composes dependency injection" =
  let response =
    compile_exn
      [ Group.make_with_context
          ~context:dependency_context
          ~description:"Test API"
          [ dependency_route ]
      ]
    |> Compiled.app
    |> fun app -> call app `GET "/dependency"
  in
  Stdlib.Printf.printf
    "%d %s"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response);
  [%expect {| 200 42 |}]
;;

let bearer =
  Security.Scheme.http_bearer
    ~name:"bearerAuth"
    ~bearer_format:"JWT"
    ~description:"Bearer token"
    ()
;;

let api_key =
  Security.Scheme.api_key
    ~name:"apiKey"
    ~parameter:"x-api-key"
    ~location:`Header
    ~description:"API key"
    ()
;;

let group_context =
  let guard =
    Guard.v
      ~security:[ Security.require bearer ]
      ~status:`Unauthorized
      ~response:(Response.json (module Error_payload))
      ~check:(fun request ->
        match Typed_endpoint_testing.header request "authorization" with
        | Some "Bearer group-token" -> return (Ok ())
        | _ ->
          return
            (Error Error_payload.{ kind = "unauthorized"; message = "invalid token" }))
      ()
  in
  let open Context.Applicative_infix in
  guard *> Dependency.value "shared"
;;

let grouped_route segment =
  let ok = case `OK (Response.text ~description:"Injected group dependency" ()) in
  get / segment |> documented |> accepts Request.empty |> returns ok
  ==> fun ok dependency () -> respond ok (dependency ^ ":" ^ segment)
;;

let%expect_test "a group context is typed, shared, and documented per route" =
  let compiled =
    compile_exn
      [ Group.make_with_context
          ~context:group_context
          ~description:"Contextual routes"
          [ grouped_route "group-a"; grouped_route "group-b" ]
      ]
  in
  let app = Compiled.app compiled in
  let rejected = call app `GET "/group-a" in
  let accepted =
    call app ~headers:[ "authorization", "Bearer group-token" ] `GET "/group-b"
  in
  let open Yojson.Safe.Util in
  let document = Compiled.openapi compiled in
  let operation segment =
    document |> member "paths" |> member ("/" ^ segment) |> member "get"
  in
  Stdlib.Printf.printf
    "%d %s\n%d %s\n"
    (Typed_endpoint_testing.Response.status rejected)
    (Typed_endpoint_testing.Response.body rejected)
    (Typed_endpoint_testing.Response.status accepted)
    (Typed_endpoint_testing.Response.body accepted);
  List.iter [ "group-a"; "group-b" ] ~f:(fun segment ->
    let operation = operation segment in
    Stdlib.Printf.printf
      "%s:security=%d,unauthorized=%b "
      segment
      (operation |> member "security" |> to_list |> List.length)
      (not (Yojson.Safe.equal (operation |> member "responses" |> member "401") `Null)));
  [%expect
    {|
    401 {"kind":"unauthorized","message":"invalid token"}
    200 shared:group-b
    group-a:security=1,unauthorized=true group-b:security=1,unauthorized=true |}]
;;

let observed_route =
  let ok = case `OK (Response.text ~description:"Observed" ()) in
  get / "observed" /: arg "id" (Parameter.int ~description:"Identifier" ())
  |> documented ~operation_id:"observedRoute" ~tags:[ "endpoint" ]
  |> accepts Request.empty
  |> returns ok
  ==> fun id ok dependency () -> respond ok (dependency ^ ":" ^ Int.to_string id)
;;

let%expect_test "route-aware interceptors receive stable templates and metadata" =
  let seen = ref [] in
  let interceptor ~(route_info : Route_info.t) ~request:_ ~next =
    seen
    := !seen
       @ [ String.concat
             ~sep:"|"
             [ route_info.method_
             ; route_info.path_template
             ; Option.value route_info.operation_id ~default:"none"
             ; String.concat route_info.tags ~sep:","
             ; Int.to_string (List.length route_info.security)
             ]
         ];
    next ()
  in
  let compiled =
    compile_exn
      ~interceptors:[ interceptor ]
      [ Group.make_with_context
          ~prefix:[ "v1" ]
          ~tags:[ "group" ]
          ~context:group_context
          ~description:"Observed routes"
          [ observed_route ]
      ]
  in
  let response =
    call
      (Compiled.app compiled)
      ~headers:[ "authorization", "Bearer group-token" ]
      `GET
      "/v1/observed/7"
  in
  Stdlib.Printf.printf
    "%d %s %s"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response)
    (List.hd_exn !seen);
  [%expect {| 200 shared:7 GET|/v1/observed/{id}|observedRoute|endpoint,group|1 |}]
;;

let%expect_test "principal retains typed identity and deterministic scopes" =
  let principal = Principal.v ~identity:"alice" ~scopes:[ "write"; "read"; "read" ] () in
  Stdlib.Printf.printf
    "%s scopes=%s write=%b"
    (Principal.identity principal)
    (String.concat (Principal.scopes principal) ~sep:",")
    (Principal.has_scope principal "write");
  [%expect {| alice scopes=read,write write=true |}]
;;

let secured_guard =
  Guard.v
    ~security:[ Security.require bearer; Security.require api_key ]
    ~status:`Unauthorized
    ~response:(Response.json (module Error_payload))
    ~check:(fun _request -> return (Ok ()))
    ()
;;

let secured_route =
  let ok = case `OK (Response.text ~description:"OK" ()) in
  get / "secure" |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
  respond ok "ok"
;;

let%expect_test "guard security is rendered as OR alternatives" =
  let document =
    compile_exn
      [ Group.make_with_context
          ~context:secured_guard
          ~description:"Test API"
          [ secured_route ]
      ]
    |> Compiled.openapi
  in
  let open Yojson.Safe.Util in
  let security =
    document |> member "paths" |> member "/secure" |> member "get" |> member "security"
  in
  let schemes = document |> member "components" |> member "securitySchemes" in
  Stdlib.Printf.printf
    "alternatives=%d bearer=%b api_key=%b"
    (security |> to_list |> List.length)
    (not (Yojson.Safe.equal (schemes |> member "bearerAuth") `Null))
    (not (Yojson.Safe.equal (schemes |> member "apiKey") `Null));
  [%expect {| alternatives=2 bearer=true api_key=true |}]
;;

module Conflicting_item = struct
  type t = string [@@deriving yojson, jsonschema]

  let t_jsonschema : t Json_schema.t =
    Json_schema.with_openapi ~schema_name:"Item" ~description:"Wrong item" t_jsonschema
  ;;
end

let conflict_route =
  let ok = case `OK (Response.json (module Conflicting_item)) in
  get / "conflict" |> documented |> accepts Request.empty |> returns ok
  ==> fun ok () () -> respond ok "conflict"
;;

let%expect_test "conflicting component schemas are rejected" =
  (match compile [ group ~decode_error [ echo_route (); conflict_route ] ] with
   | Ok _ -> Stdlib.print_endline "unexpected success"
   | Error errors ->
     List.iter errors ~f:(fun error ->
       Stdlib.print_endline (Compile_error.to_string error)));
  [%expect {| conflicting OpenAPI schema: Item |}]
;;

let print_compile_errors groups =
  match compile groups with
  | Ok _ -> Stdlib.print_endline "unexpected success"
  | Error errors ->
    List.iter errors ~f:(fun error ->
      Stdlib.print_endline (Compile_error.to_string error))
;;

let%expect_test "routes with indistinguishable capture shapes are rejected" =
  let string = Parameter.string ~description:"Identifier" () in
  let route name =
    let ok = case `OK (Response.text ~description:"Pet" ()) in
    get / "pets" /: arg name string |> documented |> accepts Request.empty |> returns ok
    ==> fun _id ok () () -> respond ok "pet"
  in
  print_compile_errors [ group [ route "id"; route "name" ] ];
  [%expect {| ambiguous route: get /pets/:name conflicts with /pets/:id |}]
;;

let%expect_test "group prefixes must contain canonical static segments" =
  print_compile_errors
    [ Group.make_with_context
        ~context:(Context.return ())
        ~prefix:[ "/v1" ]
        ~description:"Invalid prefix"
        [ primitive_route ]
    ];
  [%expect {| invalid group prefix segment: /v1 |}]
;;

let%test_unit "a standalone encoded slash cannot become a path separator" =
  let route =
    get / "items" / "%2F"
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.empty ()))
    ==> fun ok () () -> respond ok ()
  in
  assert (
    match compile [ group [ route ] ] with
    | Error [ Compile_error.Invalid_route_path { path = "/items/%2F"; _ } ] -> true
    | _ -> false);
  assert (
    match compile [ Group.make ~prefix:[ "%2f" ] [] ] with
    | Error [ Compile_error.Invalid_group_prefix_segment "%2f" ] -> true
    | _ -> false)
;;

let%expect_test "typed routes reject wildcards and undeclared captures" =
  let route segment =
    let ok = case `OK (Response.text ~description:"Response" ()) in
    get / segment |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
    respond ok "response"
  in
  print_compile_errors [ group [ route "*"; route ":undeclared" ] ];
  [%expect
    {|
    invalid typed route path: get /*
    path captures do not match declared parameters: get /:undeclared; declared [], captures [undeclared] |}]
;;

let%expect_test "typed paths reject query and fragment delimiters" =
  let route segment =
    let ok = case `OK (Response.text ~description:"Response" ()) in
    get / segment |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
    respond ok "response"
  in
  print_compile_errors [ group [ route "items?draft=true"; route "items#latest" ] ];
  [%expect
    {|
    invalid typed route path: get /items?draft=true
    invalid typed route path: get /items#latest |}]
;;

let%expect_test "typed routes reject methods outside the OpenAPI Path Item set" =
  let route meth path =
    let ok = case `OK (Response.text ~description:"Response" ()) in
    Endpoint.meth meth |> fun uri ->
    uri / path |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
    respond ok "response"
  in
  print_compile_errors
    [ group [ route (`Other "PROPFIND") "custom"; route `CONNECT "tunnel" ] ];
  [%expect
    {|
    HTTP method is not supported by OpenAPI: PROPFIND /custom
    HTTP method is not supported by OpenAPI: connect /tunnel |}]
;;

let%expect_test "response payloads are rejected for bodyless status codes" =
  let route status path =
    let invalid = case (`Code status) (Response.text ~description:"Invalid" ()) in
    get / path |> documented |> accepts Request.empty |> returns invalid
    ==> fun invalid () () -> respond invalid "body"
  in
  print_compile_errors
    [ group [ route 101 "continue"; route 205 "reset"; route 304 "cached" ] ];
  [%expect
    {|
    invalid response status 101: get /continue
    response status 101 must use an empty payload: get /continue
    response status 205 must use an empty payload: get /reset
    response status 304 must use an empty payload: get /cached
    |}]
;;

let%expect_test "a root route is joined to its group prefix without a trailing slash" =
  let route =
    let ok = case `OK (Response.text ~description:"Root" ()) in
    get |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
    respond ok "root"
  in
  let compiled =
    compile_exn
      [ Group.make_with_context
          ~context:(Context.return ())
          ~prefix:[ "v1" ]
          ~description:"Version root"
          [ route ]
      ]
  in
  let response = call (Compiled.app compiled) `GET "/v1" in
  let open Yojson.Safe.Util in
  let documented =
    Compiled.openapi compiled |> member "paths" |> member "/v1" |> member "get"
  in
  Stdlib.Printf.printf
    "runtime=%s documented=%b"
    (Typed_endpoint_testing.Response.body response)
    (not (Yojson.Safe.equal documented `Null));
  [%expect {| runtime=root documented=true |}]
;;

let%expect_test "duplicate parameters in one location are rejected" =
  let string = Parameter.string ~description:"Tag" () in
  let route =
    let ok = case `OK (Response.text ~description:"Search result" ()) in
    get / "search" /? arg "tag" string /? arg "tag" string
    |> documented
    |> accepts Request.empty
    |> returns ok
    ==> fun _first _second ok () () -> respond ok "result"
  in
  print_compile_errors [ group [ route ] ];
  [%expect {| duplicate query parameter tag: get /search |}]
;;

let%expect_test "header declarations validate names and duplicates" =
  let codec = Header.string ~description:"Header" () in
  let invalid = Header.required "Bad Header" codec in
  let duplicate = Header.required "X-Value" codec in
  let invalid_route =
    let ok = case `OK (Response.text ~description:"Response" ()) in
    get / "invalid-header"
    |> header invalid
    |> documented
    |> accepts Request.empty
    |> returns ok
    ==> fun _value ok () () -> respond ok "ok"
  in
  let duplicate_route =
    let ok =
      case
        `OK
        (Response.text ~description:"Response" ()
         |> Response.with_header duplicate
         |> Response.with_header duplicate)
    in
    get / "duplicate-header" |> documented |> accepts Request.empty |> returns ok
    ==> fun ok () () -> respond ok ("first", ("second", "ok"))
  in
  print_compile_errors [ group [ invalid_route; duplicate_route ] ];
  [%expect
    {|
    invalid header name Bad Header: get /invalid-header
    duplicate response header X-Value for status 200: get /duplicate-header |}]
;;

let%expect_test "Content-Type cannot be declared as an OpenAPI response header" =
  let content_type =
    Header.required "Content-Type" (Header.string ~description:"Media type" ())
  in
  let route =
    let ok =
      case
        `OK
        (Response.text ~description:"Response" () |> Response.with_header content_type)
    in
    get / "reserved-content-type" |> documented |> accepts Request.empty |> returns ok
    ==> fun ok () () -> respond ok ("application/custom", "body")
  in
  print_compile_errors [ group [ route ] ];
  [%expect
    {| response header Content-Type is reserved for status 200: get /reserved-content-type |}]
;;

let%expect_test "response status must be a valid HTTP status" =
  let route =
    let invalid = case (`Code 99) (Response.text ~description:"Invalid" ()) in
    get / "invalid-status" |> documented |> accepts Request.empty |> returns invalid
    ==> fun invalid () () -> respond invalid "invalid"
  in
  print_compile_errors [ group [ route ] ];
  [%expect {| invalid response status 99: get /invalid-status |}]
;;

let%expect_test "duplicate response case statuses are rejected" =
  let first = case `OK (Response.text ~description:"First" ()) in
  let second = case `OK (Response.text ~description:"Second" ()) in
  let route =
    get / "duplicate-response"
    |> documented
    |> accepts Request.empty
    |> returns (first <|> second)
    ==> fun first _second () () -> respond first "first"
  in
  print_compile_errors [ group [ route ] ];
  [%expect {| duplicate response status 200: get /duplicate-response |}]
;;

let%expect_test "an escaped response capability cannot be used by another endpoint" =
  let escaped = ref None in
  let source =
    let source = case `OK (Response.text ~description:"Source" ()) in
    get / "response-source" |> documented |> accepts Request.empty |> returns source
    ==> fun source () () ->
    escaped := Some source;
    respond source "source"
  in
  let target =
    let declared = case `OK (Response.text ~description:"Declared" ()) in
    get / "undeclared-case" |> documented |> accepts Request.empty |> returns declared
    ==> fun _declared () () ->
    match !escaped with
    | Some other -> respond other "other"
    | None -> failwith "source endpoint was not called"
  in
  let app = compile_exn [ group [ source; target ] ] |> Compiled.app in
  ignore (call app `GET "/response-source" : Typed_endpoint_testing.response);
  (try ignore (call app `GET "/undeclared-case" : Typed_endpoint_testing.response) with
   | Runtime_error error -> Stdlib.print_endline (Runtime_error.to_string error));
  [%expect
    {|
    handler returned undeclared response case for status 200 for get /undeclared-case; declared: [200] |}]
;;

let%expect_test "positional response capabilities retain status and payload types" =
  let route =
    get / "case-choice" /? arg "missing" (Parameter.bool ~description:"Missing" ())
    |> documented
    |> accepts Request.empty
    |> returns
         (case `OK (Response.json (module Item))
          <|> case `Not_found (Response.json (module Error_payload)))
    ==>
    fun missing
      (ok : ([ `OK ], Item.t) Response.case)
      (not_found : ([ `Not_found ], Error_payload.t) Response.case)
      ()
      () ->
    match missing with
    | Some true -> respond not_found Error_payload.{ kind = "missing"; message = "gone" }
    | Some false | None -> respond ok Item.{ id = 7; name = "present" }
  in
  let app = compile_exn [ group [ route ] ] |> Compiled.app in
  let response = call app `GET "/case-choice" in
  Stdlib.Printf.printf
    "%d %s"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response);
  [%expect {| 200 {"id":7,"name":"present"} |}];
  let response = call app `GET "/case-choice?missing=true" in
  Stdlib.Printf.printf
    "%d %s"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response);
  [%expect {| 404 {"kind":"missing","message":"gone"} |}]
;;

let%expect_test "typed response cases cover arbitrary statuses" =
  let route =
    let accepted = case `Accepted (Response.json (module Item)) in
    let conflict = case `Conflict (Response.json (module Error_payload)) in
    let unavailable = case `Service_unavailable (Response.json (module Error_payload)) in
    let redirect = case `Temporary_redirect (Response.json (module Item)) in
    get / "status-families"
    |> documented
    |> accepts Request.empty
    |> returns (accepted <|> conflict <|> unavailable <|> redirect)
    ==> fun accepted _conflict _unavailable _redirect () () ->
    respond accepted Item.{ id = 202; name = "accepted" }
  in
  let compiled = compile_exn [ group [ route ] ] in
  let response = call (Compiled.app compiled) `GET "/status-families" in
  Stdlib.Printf.printf
    "%d %s\n"
    (Typed_endpoint_testing.Response.status response)
    (Typed_endpoint_testing.Response.body response);
  [%expect {| 202 {"id":202,"name":"accepted"} |}];
  let response_codes =
    let open Yojson.Safe.Util in
    Compiled.openapi compiled
    |> member "paths"
    |> member "/status-families"
    |> member "get"
    |> member "responses"
    |> to_assoc
    |> List.map ~f:fst
    |> List.sort ~compare:String.compare
  in
  Stdlib.print_endline (String.concat ~sep:"," response_codes);
  [%expect {| 202,307,409,503 |}]
;;

let%expect_test "invalid body limits are rejected" =
  print_compile_errors [ group ~decode_error [ echo_route ~max_body_bytes:0 () ] ];
  [%expect {| invalid body limit 0: post /items |}]
;;

let%test_unit "application limits must be positive even without body declarations" =
  List.iter [ 0; -1 ] ~f:(fun max_body_bytes ->
    match compile ~max_body_bytes [] with
    | Error [ Compile_error.Invalid_application_body_limit limit ] ->
      assert (limit = max_body_bytes)
    | _ -> failwith "expected an invalid application body limit")
;;

let%expect_test "unknown OAuth scopes are rejected" =
  let oauth =
    Security.Scheme.oauth2_implicit
      ~name:"oauth"
      ~authorization_url:"https://example.test/authorize"
      ~scopes:[ "read", "Read access" ]
      ~description:"OAuth"
      ()
  in
  let guard =
    Guard.v
      ~security:[ Security.require ~scopes:[ "write" ] oauth ]
      ~status:`Unauthorized
      ~response:(Response.json (module Error_payload))
      ~check:(fun _request -> return (Ok ()))
      ()
  in
  let route =
    let ok = case `OK (Response.text ~description:"OK" ()) in
    get / "scope" |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
    respond ok "ok"
  in
  print_compile_errors
    [ Group.make_with_context ~context:guard ~description:"Test API" [ route ] ];
  [%expect {| invalid security scope write for scheme oauth |}]
;;

let%expect_test "security schemes validate wire names, URLs, and unique scopes" =
  let api_key =
    Security.Scheme.api_key
      ~name:"invalid_key"
      ~parameter:"Bad Key"
      ~location:`Header
      ~description:"Invalid header name"
      ()
  in
  let oauth =
    Security.Scheme.oauth2_implicit
      ~name:"invalid_oauth"
      ~authorization_url:"https://@/authorize"
      ~scopes:[ "read", "Read access"; "read", "Duplicate read access" ]
      ~description:"Invalid OAuth scheme"
      ()
  in
  let route scheme path =
    let guard =
      Guard.v
        ~security:[ Security.require scheme ]
        ~status:`Unauthorized
        ~response:(Response.json (module Error_payload))
        ~check:(fun _request -> return (Ok ()))
        ()
    in
    let ok = case `OK (Response.text ~description:"OK" ()) in
    let route =
      get / path |> documented |> accepts Request.empty |> returns ok ==> fun ok () () ->
      respond ok "ok"
    in
    Group.make_with_context ~context:guard ~description:"Test API" [ route ]
  in
  print_compile_errors [ route api_key "invalid-key"; route oauth "invalid-oauth" ];
  [%expect
    {|
    invalid API-key header name Bad Key for security scheme invalid_key
    invalid OAuth authorization URL for security scheme invalid_oauth
    duplicate OAuth scope read for security scheme invalid_oauth |}]
;;

let%expect_test "conflicting security scheme definitions are rejected" =
  let first = Security.Scheme.http_bearer ~name:"auth" ~description:"Bearer" () in
  let second =
    Security.Scheme.api_key
      ~name:"auth"
      ~parameter:"x-api-key"
      ~location:`Header
      ~description:"API key"
      ()
  in
  let guard scheme =
    Guard.v
      ~security:[ Security.require scheme ]
      ~status:`Unauthorized
      ~response:(Response.json (module Error_payload))
      ~check:(fun _request -> return (Ok ()))
      ()
  in
  let route =
    let ok = case `OK (Response.text ~description:"OK" ()) in
    get / "scheme-conflict" |> documented |> accepts Request.empty |> returns ok
    ==> fun ok ((), ()) () -> respond ok "ok"
  in
  print_compile_errors
    [ Group.make_with_context
        ~context:(Context.both (guard first) (guard second))
        ~description:"Test API"
        [ route ]
    ];
  [%expect {| conflicting security scheme: auth |}]
;;

let%expect_test "OpenAPI rendering is deterministic and configurable" =
  let compiled =
    compile_exn
      [ group ~decode_error [ echo_route () ]
      ; Group.make_with_context
          ~context:secured_guard
          ~decode_error
          ~description:"Test API"
          [ secured_route ]
      ]
  in
  let config =
    Openapi.Config.v
      ~title:"Example"
      ~version:"2.0.0"
      ~servers:[ Openapi.Server.v ~url:"https://api.example.test" () ]
      ()
  in
  let first = Compiled.openapi ~config compiled in
  let second = Compiled.openapi ~config compiled in
  let open Yojson.Safe.Util in
  Stdlib.Printf.printf
    "equal=%b title=%s server=%s"
    (Yojson.Safe.equal first second)
    (first |> member "info" |> member "title" |> to_string)
    (first |> member "servers" |> index 0 |> member "url" |> to_string);
  [%expect {| equal=true title=Example server=https://api.example.test |}]
;;

let%expect_test "JSON request bodies document structured JSON suffix media types" =
  let document =
    compile_exn [ group ~decode_error [ echo_route () ] ] |> Compiled.openapi
  in
  let content =
    let open Yojson.Safe.Util in
    document
    |> member "paths"
    |> member "/items"
    |> member "post"
    |> member "requestBody"
    |> member "content"
  in
  let open Yojson.Safe.Util in
  Stdlib.Printf.printf
    "json=%b suffix=%b"
    (not (Yojson.Safe.equal (member "application/json" content) `Null))
    (not (Yojson.Safe.equal (member "application/vnd.test+json" content) `Null));
  [%expect {| json=true suffix=true |}]
;;
