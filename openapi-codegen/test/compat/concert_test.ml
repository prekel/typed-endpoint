open! Base
module B = Typed_endpoint_testing
module S = Concert_api.Server.Make (B)
module E = S.Endpoint
module O = Concert_api.Operations
module D = Concert_api.Dto

let quote () (request : O.Quote.Request.t) =
  let seats = List.map request.query_seats ~f:Int64.to_string in
  let row =
    match request.query_section with
    | Some { row; aisle = true } -> row
    | _ -> "-"
  in
  let extras =
    match request.query_extras with
    | Some { additional_properties = [ ("parking", count) ] } -> Int64.to_string count
    | _ -> "-"
  in
  let discount =
    match request.query_discount with
    | Some { student = true } -> "student"
    | _ -> "-"
  in
  O.Quote.Response.Status_200 (String.concat ~sep:"/" (seats @ [ row; extras; discount ]))
;;

let book () (request : O.Book.Request.t) =
  O.Book.Response.Status_201 { note = request.body.note; serial = 42L }
;;

let inspect () (request : O.Inspect.Request.t) =
  let label = Option.value request.header_x_label ~default:"default" in
  let labels = List.map request.path_batch ~f:(fun n -> label ^ Int64.to_string n) in
  O.Inspect.Response.Status_204 { body = (); header_x_labels = labels }
;;

let compiled () =
  S.Tickets.groups
    ~context:(E.Context.return ())
    ~decode_errors:{ book_400 = (fun _ -> "bad booking") }
    { quote; book; inspect }
  |> E.compile_exn ~max_body_bytes:128
;;

let call ?headers ?body meth target =
  let r = B.Client.call (E.Compiled.app (compiled ())) ?headers ?body meth target in
  Stdlib.Printf.printf "%d %s\n" (B.Response.status r) (B.Response.body r)
;;

let%expect_test "generated query codecs preserve JSON and object serialization" =
  call
    `GET
    "/tickets?seats=%5B2%2C4%5D&section=row,A,aisle,true&student=true&extras%5Bparking%5D=1";
  [%expect {| 200 "2/4/A/1/student" |}];
  call `GET "/tickets?seats=%5B2%5D";
  [%expect {| 200 "2/-/-/-" |}];
  call `GET "/tickets?seats=broken";
  [%expect
    {| 400 {"code":"invalid_parameter","message":"invalid query parameter seats"} |}];
  call `GET "/tickets?seats=%5B%5D&section=aisle,true";
  [%expect
    {| 400 {"code":"invalid_parameter","message":"invalid query parameter section"} |}];
  call `GET "/tickets?seats=%5B%5D&extras%5Bparking%5D=bad";
  [%expect
    {| 400 {"code":"invalid_parameter","message":"invalid query parameter extras"} |}]
;;

let%expect_test "the two projections keep absence distinct from explicit null" =
  let post body =
    call ~headers:[ "content-type", "application/json" ] ~body `POST "/tickets"
  in
  post {|{"voucher":"secret"}|};
  [%expect {| 201 {"serial":42} |}];
  post {|{"voucher":"secret","note":null}|};
  [%expect {| 201 {"note":null,"serial":42} |}];
  post {|{"voucher":"secret","note":"hello"}|};
  [%expect {| 201 {"note":"hello","serial":42} |}];
  post {|{"voucher":"secret","serial":9}|};
  [%expect {| 400 "bad booking" |}];
  post {|{}|};
  [%expect {| 400 "bad booking" |}]
;;

let%expect_test "auto policy fills only missing responses" =
  call ~body:"{}" `POST "/tickets";
  [%expect
    {| 415 {"code":"unsupported_media_type","message":"request content type is not supported"} |}];
  call
    ~headers:[ "content-type", "application/json" ]
    ~body:(String.make 150 'x')
    `POST
    "/tickets";
  [%expect {| 413 {"code":"body_too_large","message":"request body exceeds 128 bytes"} |}]
;;

let%expect_test "the compiled contract describes the generated server" =
  let open Yojson.Safe.Util in
  let doc = E.Compiled.openapi (compiled ()) in
  let tickets = doc |> member "paths" |> member "/tickets" in
  let get = member "get" tickets in
  let params = get |> member "parameters" |> to_list in
  let param name =
    List.find_exn params ~f:(fun p -> String.equal (member "name" p |> to_string) name)
  in
  let json_schema value =
    value |> member "content" |> member "application/json" |> member "schema"
  in
  assert (Yojson.Safe.equal (param "seats" |> member "schema") `Null);
  assert (
    Yojson.Safe.equal
      (param "seats" |> json_schema |> member "$ref")
      (`String "#/components/schemas/Get_tickets_query_seats"));
  assert (String.equal (param "extras" |> member "style" |> to_string) "deepObject");
  assert (param "discount" |> member "explode" |> to_bool);
  assert (not (param "section" |> member "explode" |> to_bool));
  let statuses operation =
    member "responses" operation
    |> keys
    |> List.sort ~compare:String.compare
    |> String.concat ~sep:","
  in
  Stdlib.print_endline (statuses get);
  [%expect {| 200,400 |}];
  Stdlib.print_endline (statuses (member "post" tickets));
  [%expect {| 201,400,413,415 |}];
  let schema name = doc |> member "components" |> member "schemas" |> member name in
  let print_fields name =
    schema name
    |> member "properties"
    |> keys
    |> List.sort ~compare:String.compare
    |> String.concat ~sep:","
    |> Stdlib.print_endline
  in
  print_fields "Ticket_request";
  [%expect {| note,voucher |}];
  print_fields "Ticket_response";
  [%expect {| note,serial |}];
  let map = schema "Get_tickets_query_extras" in
  assert (
    Yojson.Safe.equal
      (member "propertyNames" map |> member "enum")
      (`List [ `String "program"; `String "parking" ]));
  assert (
    Result.is_error (D.Get_tickets_query_extras.of_yojson (`Assoc [ "unknown", `Int 3 ])))
;;

let%expect_test "path and header JSON content uses one JSON value" =
  let app = E.Compiled.app (compiled ()) in
  let response =
    B.Client.call app ~headers:[ "X-Label", {|"L"|} ] `GET "/tickets/%5B3%2C5%5D"
  in
  assert (B.Response.status response = 204);
  Stdlib.print_endline (Option.value_exn (B.Response.header response "x-labels"));
  [%expect {| ["L3","L5"] |}];
  call ~headers:[ "X-Label", "oops" ] `GET "/tickets/%5B3%5D";
  [%expect
    {| 400 {"code":"invalid_parameter","message":"invalid header parameter X-Label"} |}];
  call `GET "/tickets/invalid";
  [%expect
    {| 400 {"code":"invalid_parameter","message":"invalid path parameter batch"} |}];
  let doc = E.Compiled.openapi (compiled ()) in
  let open Yojson.Safe.Util in
  let path = doc |> member "paths" |> member "/tickets/{batch}" in
  let operation = member "get" path in
  let params item =
    match member "parameters" item with
    | `List ps -> ps
    | _ -> []
  in
  let header =
    operation
    |> member "responses"
    |> member "204"
    |> member "headers"
    |> member "X-Labels"
  in
  let parameters = params path @ params operation in
  assert (List.length parameters = 2);
  List.iter (header :: parameters) ~f:(fun item ->
    assert (Yojson.Safe.equal (member "schema" item) `Null);
    let schema =
      item |> member "content" |> member "application/json" |> member "schema"
    in
    assert (not (Yojson.Safe.equal schema `Null)))
;;

let%expect_test "typed links round-trip JSON, deepObject and both form encodings" =
  let url : O.Quote.Url.t =
    { query_seats = [ 2L; 4L ]
    ; query_extras = Some { additional_properties = [ "parking", 1L ] }
    ; query_discount = Some { student = true }
    ; query_section = Some { row = "A & B"; aisle = true }
    }
  in
  let href = O.Quote.href url |> Result.ok |> Option.value_exn in
  call `GET href;
  [%expect {| 200 "2/4/A & B/1/student" |}];
  assert (
    Result.is_error
      (O.Quote.href { url with query_section = Some { row = "A,B"; aisle = true } }));
  assert (
    Result.is_error
      (O.Quote.href { url with query_extras = Some { additional_properties = [] } }));
  assert (Poly.equal (O.Book.href ()) (Ok "/tickets"));
  let request : O.Inspect.Request.t =
    { path_batch = [ 42L ]; header_x_label = Some "private" }
  in
  assert (
    Poly.equal
      (O.Inspect.href (O.Inspect.Url.of_request request))
      (Ok "/tickets/%5B42%5D"))
;;
