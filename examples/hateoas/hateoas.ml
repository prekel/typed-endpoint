open! Base
open Typed_endpoint
module Http = Typed_endpoint_testing
module Routes = Make (Http)
open Routes

module Link = struct
  type t = { href : string [@jsonschema.format `Uri_reference] }
  [@@deriving to_yojson, jsonschema]
end

module Project = struct
  module Links = struct
    type t = { tasks : Link.t } [@@deriving to_yojson, jsonschema]
  end

  type t =
    { id : int
    ; links : Links.t [@key "_links"]
    }
  [@@deriving to_yojson, jsonschema]
end

module Tasks = struct
  module Links = struct
    type t = { project : Link.t } [@@deriving to_yojson, jsonschema]
  end

  type t =
    { items : string list
    ; links : Links.t [@key "_links"]
    }
  [@@deriving to_yojson, jsonschema]
end

let prefix = [ "api" ]
let project_id = arg_with_encoder ~to_string:Int.to_string "projectId" (Parameter.int ())
let project () = get / "projects" /: project_id
let tasks () = project () / "tasks"

let link = function
  | Ok href -> { Link.href }
  | Error _ -> failwith "Invalid project link"
;;

let same_project operation_id =
  Openapi.Link.v ~operation_id ~parameters:[ "projectId", Request_path "projectId" ] ()
;;

let get_project =
  project ()
  |> documented ~operation_id:"getProject"
  |> accepts Request.empty
  |> returns
       (case
          `OK
          (Response.json (module Project)
           |> Response.with_link ~name:"tasks" (same_project "listTasks")))
  ==> fun id ok () () ->
  let tasks = Href.of_uri ~prefix (tasks ()) id |> link in
  respond ok { Project.id; links = { tasks } }
;;

let list_tasks =
  tasks ()
  |> documented ~operation_id:"listTasks"
  |> accepts Request.empty
  |> returns
       (case
          `OK
          (Response.json (module Tasks)
           |> Response.with_link ~name:"project" (same_project "getProject")))
  ==> fun id ok () () ->
  let project = Href.of_uri ~prefix (project ()) id |> link in
  respond ok { Tasks.items = [ "Read the project brief" ]; links = { project } }
;;

let () =
  let compiled =
    compile_exn
      [ Group.make_with_context
          ~prefix
          ~context:(Context.return ())
          [ get_project; list_tasks ]
      ]
  in
  if Array.exists Stdlib.Sys.argv ~f:(String.equal "--openapi") then
    Stdlib.print_endline (Compiled.openapi compiled |> Yojson.Safe.pretty_to_string)
  else (
    let fetch target =
      let response = Http.Client.call (Compiled.app compiled) `GET target in
      if Http.Response.status response <> 200 then
        failwith ("Could not fetch " ^ target);
      Stdlib.print_endline (Http.Response.body response);
      match Http.Response.json response with
      | Ok json -> json
      | Error error -> failwith error
    in
    let follow relation json =
      let open Yojson.Safe.Util in
      json |> member "_links" |> member relation |> member "href" |> to_string |> fetch
    in
    let project = fetch "/api/projects/7" in
    let tasks = follow "tasks" project in
    let parent = follow "project" tasks in
    assert (Yojson.Safe.equal project parent))
;;
