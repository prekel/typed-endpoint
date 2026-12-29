(lang dune 3.14)

(name typed-endpoint)

(version 0.6.3)

(generate_opam_files true)

(source
 (github prekel/typed-endpoint))

(authors "Vladislav Prekel")

(maintainers "Vladislav Prekel")

(license MIT)

(package
 (name typed-endpoint)
 (synopsis "Typed HTTP route declarations with OpenAPI generation")
 (description
  "A framework-agnostic OCaml library for declaring typed HTTP routes and generating OpenAPI documents from the same definitions.")
 (depends
  (ocaml (>= 4.14.1))
  base
  yojson
  (ppx_let (>= v0.16.0))
  ppx_deriving_yojson
  (ocamlformat (and (= 0.29.0) :with-dev-setup))
  (ocaml-lsp-server :with-dev-setup))
 (tags
  (http routing openapi)))

(package
 (name typed-endpoint-ppx)
 (synopsis "Yojson-compatible JSON Schema deriver for typed-endpoint")
 (description
  "A ppxlib deriver for typed-endpoint JSON Schema values with wire annotations compatible with ppx_deriving_yojson.")
 (depends
  (ocaml (>= 4.14.1))
  (typed-endpoint (= :version))
  (ppxlib (>= 0.30.0))
  base
  (ocamlformat (and (= 0.29.0) :with-dev-setup))
  (ocaml-lsp-server :with-dev-setup))
 (tags
  (ppx json-schema yojson)))

(package
 (name typed-endpoint-opium)
 (synopsis "Opium integration for typed-endpoint")
 (description
  "An Opium backend that turns typed-endpoint declarations into an Opium application.")
 (depends
  (ocaml (>= 4.14.1))
  (typed-endpoint (= :version))
  (typed-endpoint-testing (and (= :version) :with-test))
  base
  (cohttp (>= 5.3.1))
  lwt
  (opium (and (>= 0.17.1) (< 0.19.0)))
  uri
  yojson
  (ppx_let (>= v0.16.0)))
 (tags
  (http routing openapi opium)))

(package
 (name typed-endpoint-cohttp-lwt)
 (synopsis "Native Cohttp/Lwt integration for typed-endpoint")
 (description
  "A transport-independent Cohttp/Lwt backend with routing for typed-endpoint declarations.")
 (depends
  (ocaml (>= 4.14.1))
  (typed-endpoint (= :version))
  (typed-endpoint-testing (and (= :version) :with-test))
  base
  cohttp
  (cohttp-lwt (>= 6.3.0))
  (cohttp-lwt-unix :with-test)
  lwt
  uri
  yojson
  (ppx_let (>= v0.16.0)))
 (tags
  (http routing openapi cohttp lwt)))

(package
 (name typed-endpoint-testing)
 (synopsis "In-memory testing backend for typed-endpoint")
 (description
  "A framework-free in-memory backend for testing typed-endpoint applications and examples.")
 (depends
  (ocaml (>= 4.14.1))
  (typed-endpoint (= :version))
  base
  uri
  yojson
  (jsonschema (and (>= 0.1.0) :with-test))
  (qcheck :with-test)
  (ppx_let (>= v0.16.0))
  (ppx_deriving_yojson :with-test)
  (typed-endpoint-ppx :with-test)
  (ppxlib (and (>= 0.35.0) :with-test))
  (ocamlfind :with-test)
  (ppx_expect :with-test))
 (tags
  (http routing openapi testing)))

(package
 (name typed-endpoint-dream)
 (synopsis "Dream integration for typed-endpoint")
 (description
  "A Dream backend that turns typed-endpoint declarations into a Dream router.")
 (depends
  (ocaml (>= 5.1.1))
  (typed-endpoint (= :version))
  (typed-endpoint-testing (and (= :version) :with-test))
  base
  (dream (or (= 1.0.0~alpha8) (= 1.0.1) (= 2.0.0)))
  lwt
  (ppx_let (>= v0.17.0))
  yojson)
 (tags
  (http routing openapi dream)))

(package
 (name typed-endpoint-eio)
 (synopsis "Native Eio integration for typed-endpoint")
 (description
  "A native cohttp-eio backend with routing for typed-endpoint declarations.")
 (depends
  (ocaml (>= 5.1.1))
  (typed-endpoint (= :version))
  (typed-endpoint-testing (and (= :version) :with-test))
  base
  (cohttp-eio (= 6.3.0))
  (eio (>= 1.2))
  http
  uri
  yojson)
 (tags
  (http routing openapi eio)))

(package
 (name typed-endpoint-openapi)
 (synopsis "OpenAPI-first OCaml DTO and server generator")
 (description "Generates typed-endpoint DTOs and server bindings with shared types from OpenAPI 3.x JSON documents with local references.")
 (depends
  (ocaml (>= 4.14.1))
  (typed-endpoint (= :version))
  base
  yojson
  (ppx_let (>= v0.16.0))
  (typed-endpoint-ppx (and (= :version) :with-test))
  (typed-endpoint-testing (and (= :version) :with-test))
  (ppx_deriving_yojson :with-test)
  (ppx_expect :with-test)
  (ocamlformat (and (= 0.29.0) (or :with-test :with-dev-setup)))
  (ocaml-lsp-server :with-dev-setup))
 (tags (http openapi codegen)))

(package
 (name typed-endpoint-mapper-ppx)
 (synopsis "Type-safe DTO mapping derivers and external declarations")
 (description "Derives Domain/DTO conversions from record declarations and supports external mappings for generated DTOs, checked by the OCaml compiler.")
 (depends
  (ocaml (>= 4.14.1))
  (typed-endpoint-mapper (= :version))
  base
  (ppxlib (>= 0.30.0))
  (ocamlfind :with-test)
  (ppx_expect :with-test)))

(package
 (name typed-endpoint-mapper)
 (synopsis "Pure converters and structured mapping errors")
 (description "Backend-independent helpers for explicit DTO mappings.")
 (depends (ocaml (>= 4.14.1)) base (ppx_let (>= v0.16.0))))
