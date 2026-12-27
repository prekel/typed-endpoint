(** Typed HTTP endpoint declarations with a shared runtime and OpenAPI contract. *)

(** Re-exports shared codecs, schema constructors, and the endpoint DSL.
    Applying [Make] selects the backend's request, response, and effect types
    for handlers and produces a compiler for runtime routes and OpenAPI. *)
include module type of Builder
