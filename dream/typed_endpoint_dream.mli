(** Dream adapter exposing compiled endpoint declarations as a native handler.
    The application composes middleware and starts the server; handler effects
    remain [Lwt.t]. *)

open! Base

(** Dream 1.0.0~alpha8 backend for {!Typed_endpoint}.

    An [app_builder] is an immutable collection of compiled routes. Convert it
    with {!router}, then compose the returned handler with Dream middleware in
    the application entrypoint. Typed-endpoint does not own Dream's server,
    connection lifecycle, or middleware stack. *)
type app_builder

(** Backend capabilities over Dream requests and responses. Bodies use Dream's
    incoming stream, and computations keep the native Lwt effect. Header lookup
    joins all [Accept] field lines with commas in wire order. *)
include
  Typed_endpoint.Backend.S
  with type req = Dream.request
   and type resp = Dream.response
   and type 'a io = 'a Lwt.t
   and type app_builder := app_builder

(** Builds a Dream handler from compiled typed-endpoint routes.

    The adapter matches routes for the requested method in declaration order.
    Static segments are decoded once and compared as literals, including
    escaped slashes, colons, and stars. Dream binds the selected route's
    parameters for [Dream.param].
    A matched path with no matching method returns [405] with an [Allow]
    header listing every method matching the path. Unmatched paths return [404].

    Handler request bodies are read directly from Dream's body stream and are
    therefore single-use. Reading stops once an endpoint's configured byte
    limit is exceeded. Middleware which inspects a body must preserve or
    replace the stream before this handler receives it. *)
val router : app_builder -> Dream.handler
