# История изменений

## 0.6.3 — 2026-12-29

- **Изменение поведения OpenAPI-first.** Сгенерированный сервер по умолчанию
  проверяет ограничения запросов до вызова обработчика. Для перехода
  доступен `runtime_validation.requests = "manual"`. Проверки ответов
  включаются явно. См. [руководство](doc/openapi_first.md#проверка-запросов-и-ответов).
- Реализован [ADR 0006](doc/adr/0006-openapi-operation-catalogue.md).
  Добавлены выбор операций и файлов, группировка по тегам, типизированный
  каталог, построители URL, внешние типы JSON и расширения операций.
  Повторно сгенерируйте весь комплект модулей. Конфликтующие идентификаторы
  операций, включая вычисленные, теперь отклоняются.
- Генератор OpenAPI публикует идентификатор маршрута в каждом модуле
  операции, например `Operations.Get_pet.operation_id : string`.
- `typed-endpoint-dream` поддерживает Dream 1.0.1 и 2.0.0 вместе с
  1.0.0~alpha8. Для совместной установки с Opium 0.18 на OCaml 5.1.1
  адаптер Dream теперь допускает `ppx_let` v0.17.0.
  [Руководство по переходу](doc/dream_2.md) описывает выбор версии Caqti,
  обработку `HEAD` и серверный лимит тела запроса.

## 0.6.2 — 2026-12-27

- **Изменение поведения по умолчанию.** `[@@deriving jsonschema]` теперь
  включает `named = true` и `qualified = true`. В `catalog.ml` типы `item`
  и `status` получают имена `CatalogItem` и `CatalogStatus`. Именованные
  зависимости появляются в `$defs` и в компонентах OpenAPI. Формат JSON
  при передаче данных сохраняется.

### Переход с 0.6.1

- Для прежних анонимных схем укажите `jsonschema { named = false }` на
  всех ранее анонимных объявлениях, включая зависимости.
- Для прежних коротких имён замените `jsonschema { named = true }` на
  `jsonschema { qualified = false }`. Явное `[@@jsonschema.schema_name "..."]`
  сохраняет приоритет над префиксом файла.
- При переходе на новые имена обновите снимки OpenAPI и импорты TypeScript.
  Подробнее о [правилах именования](doc/quickstart.md#имена-схем)
  и [миграции импортов](doc/contract_conformance.md#typescript-типы-dto).

## 0.6.1 — 2026-12-27

- `jsonschema { named = true }` сохраняет имена OCaml-типов в
  `Json_schema.schema_name`. Для переименования служит
  `[@@jsonschema.schema_name "OrderState"]`. По умолчанию режим выключен.
- `jsonschema { qualified = true }` добавляет к автоматическим именам
  имя модуля файла. Например, `config` из `orders.ml` и `search.ml`
  получает имена `OrdersConfig` и `SearchConfig`.
- `Json_schema.named` задаёт имя ручной схемы для вложенных ссылок, OpenAPI
  и TypeScript с сохранением формата JSON. Старые локальные имена можно
  сохранить через алиасы в импортах приложения.
- Именованные зависимости DTO, вариантов и алиасов собираются в корневом
  `$defs`, в OpenAPI — в `components/schemas`. Конфликты имён отклоняются.
  Экспорт TypeScript сохраняет имена зависимостей и рекурсивные ссылки.

### Переход с 0.6.0

Обновите пакеты ядра и PPX вместе. Для существующих схем без именования
изменения кода не требуются. Чтобы получить отдельные типы в TypeScript,
включите [именование](doc/quickstart.md#имена-схем) на каждом нужном DTO
и его зависимостях. Если приложение генерирует типы из полного OpenAPI,
используйте имена из `components/schemas` и один раз обновите
[локальные импорты](doc/contract_conformance.md#typescript-типы-dto).

## 0.6.0 — 2026-12-27

- Добавлены `Request.custom`, `Response.custom` и типизированные модули
  `Decoder` и `Encoder`. Приложение может использовать свои кодеки без
  промежуточного преобразования через Yojson.
- `Request.one_of` выбирает декодер по `Content-Type`. `Response.negotiate`
  выбирает формат по `Accept` до вызова обработчика. OpenAPI отражает схемы
  всех форматов, автоматический ответ 406 и заголовок `Vary`.
- `[@@deriving jsonschema]` теперь выводит для `Yojson.Safe.t` схему
  `Json_schema.any` (`true`), которая допускает любое значение JSON, включая `null`.

### Переход с 0.5.1

- В исчерпывающих сопоставлениях с `Compile_error.t` учтите новый вариант
  `Invalid_negotiation`.
- В собственных реализациях `Backend.S.header` объединяйте строки `Accept`
  через запятую в порядке получения. Для отсутствующего заголовка возвращайте
  `None`, для пустого — `Some ""`.
- Даже без `Response.negotiate` обработчик получает первый аргумент только
  после проверки всех параметров пути, строки запроса и заголовков. Если
  проверка завершилась ошибкой, эффекты частичного применения не выполняются.
- Для `typed-endpoint-opium` требуется Cohttp 5.3.1 или новее.

## 0.5.1 — 2026-12-26

- `Response.json`, `Response.text`, `Response.binary`, `Request.text` и
  `Request.binary` принимают `~content_type`. HTTP и OpenAPI используют
  один тип. Значения по умолчанию сохранены. Для некорректных объявлений
  добавлена ошибка `Compile_error.Invalid_content_type`.
- OpenAPI объединяет JSON-схемы ответов с одинаковыми статусом и типом
  содержимого через `anyOf`. Ответ может соответствовать нескольким схемам.
- В сигнатурах пользовательских модулей, которые переэкспортируют
  конструкторы тела с явно заданными типами, добавьте `?content_type:string`.
  Обычные вызовы сохраняют прежние значения по умолчанию.

## 0.5.0 — 2026-12-25

- `generate-batch --keep-going` выпускает сервер для каждого корректного
  документа независимо. `--report` сохраняет результаты и диагностику в JSON.
- Генератор раскрывает локальные ссылки и сопоставляет `discriminator.mapping`
  с ветками. Добавлены короткие имена DTO и словарь переименований.
- Поддержаны скалярные `allOf`, закрытие через `unevaluatedProperties`
  и простые `patternProperties`. В [руководстве](doc/openapi_first.md)
  описаны режимы для различимых вариантов, nullable query, изменения закрытых
  веток и предупреждений о непроверяемых ограничениях.
- Команда `typed-endpoint-openapi validate` и функции `validate` и
  `validate_sources` собирают независимые ошибки генерации без записи файлов.
- Добавлены JSON-параметры пути, query и заголовков, query-объекты `form`
  и `deepObject`. Генератор сохраняет эти форматы в сервере и документации.
- Генератор поддерживает проекции DTO для `readOnly` и `writeOnly`,
  nullable-объединения `anyOf`, ограничения ключей `propertyNames`
  и датированные диалекты OpenAPI 3.1 и 3.2.
- При `"decode_errors": "auto"` пропущенные ответы на ошибки декодирования
  получают стандартный JSON. По умолчанию сохраняется строгая проверка.
- `typed-endpoint-openapi` принимает OpenAPI 3.1.2. Если отличается только
  номер патча, генератор использует правила той же ветки. Для 3.3.x и более
  поздних веток 3.x применяются правила 3.2.1. В обоих случаях CLI выводит
  предупреждение в `stderr`, а библиотека вызывает переданный `~on_warning`.

### Переход с 0.4.3

- Перегенерируйте сервер, DTO и модуль `Support` вместе. Имена модулей могут
  измениться после раскрытия ссылок. Для сохранения прежних имён используйте
  `naming.renames`. Чтобы неверное значение селектора имени по-прежнему
  останавливало генерацию, задайте `"invalid_name": "strict"` в `naming`.
- CLI `generate` выводит сразу несколько независимых ошибок и указывает
  источник. В библиотеке такой режим включается через `~collect_errors:true`.
  Для получения предупреждений передайте `~on_warning`.
- Изменения формата query и расширение закрытых веток `allOf` включаются
  отдельно. Перед включением проверьте совместимость с клиентами API.

## 0.4.3 — 2026-12-23

- Исправлена установка `typed-endpoint-openapi` и `typed-endpoint-mapper-ppx`
  без `--with-test`. Если тестовые зависимости отсутствуют, Dune пропускает
  библиотеки тестов и примеров при сборке `@install`.
- `Response.binary` возвращает байты с типом `application/octet-stream`
  и объявляет бинарный ответ в OpenAPI.
- `compile` и `compile_exn` принимают общий лимит `~max_body_bytes` для JSON,
  текста и бинарных данных. Если у маршрута есть свой лимит, действует меньший.
- Добавлены `Href.of_uri` для построения URL и `Response.with_link` для
  описания OpenAPI Links. Через `Operation`, `Relation` и `Response.with_relation`
  можно получить URL и OpenAPI Link из одной декларации. Опция
  `jsonschema { fields = true }` генерирует селекторы полей с учётом `[@key]`.
- Исправлена проверка принадлежности `Response.case` при повторном применении
  `Make` к одному backend. Dream учитывает метод при выборе пересекающихся
  маршрутов и перечисляет все доступные методы в `Allow` при ответе 405.
- Отдельный сегмент `%2F` отклоняется в типизированных путях и префиксах групп.
  Генерация URL отклоняет значение `"/"` для path-параметра, поскольку оно
  может изменить маршрут при нормализации URI. Значения вроде `"a/b"` допустимы.

## 0.4.2 — 2026-10-30

- Добавлен `typed-endpoint-openapi`: генерация DTO с codecs и схемами,
  типизированных операций и сервера из дереференсированных OpenAPI
  3.0.3/3.2.1. Несколько контрактов могут использовать общие DTO с проверкой
  согласованности схем; доменные типы и обработчики остаются рукописными.
- Добавлен `Compiled.export_openapi` для экспорта в OpenAPI 3.0.3, 3.1.0
  и 3.2.1. Неподдерживаемые конструкции возвращают диагностику с JSON Pointer
  без ослабления схем; существующий `Compiled.openapi` сохраняет формат 3.1.0.
- Добавлены `Decode_error_response.case` и `by_status` для отдельных
  типизированных ответов на автоматические ошибки 400, 413 и 415.
  В OpenAPI публикуются только достижимые статусы; приоритет политик
  endpoint → group → compile сохраняется.
- Добавлены экспериментальные `typed-endpoint-mapper` и
  `typed-endpoint-mapper-ppx`: внешние преобразования `[%mapper]` и
  `[%mapper_result]`, структурированные ошибки с путями полей и индексов,
  чистые конвертеры `option`, `list` и `array`. Преобразования с `Result`
  останавливаются на первой ошибке; пакеты независимы от HTTP и ядра.
- Добавлены `mapper_from` и `mapper_into` для вывода преобразований
  Domain ↔ DTO на рукописных записях, включая сигнатуры в `.mli`.
  Поддерживаются переименование полей, явные конвертеры, вычисляемые поля
  при преобразовании из Domain, пропуск полей при преобразовании в Domain
  и режим `fallible` с `Result`. Совместимость полей проверяет компилятор;
  вложенные преобразования задаются явно.
- Добавлены документация и примеры OpenAPI-first и маппинга DTO, проверки
  HTTP-интеграции, ошибок компиляции при эволюции типов, согласованности
  codecs и схем, а также изолированной установки новых пакетов.
- Тесты mapper привязаны к пакету `typed-endpoint-mapper-ppx`, чтобы сборка
  отдельных пакетов не требовала mapper. Релизные opam-заготовки включают
  все десять пакетов.

## 0.4.1 — 2026-10-21

- `description` стал необязательным у `Response.text`, `Response.empty`,
  `Request.text`, `Request.binary`, `Security.Scheme.*`, `Group.make` и
  `Group.make_with_context`. По умолчанию используется пустая строка;
  обязательное поле описания ответа в OpenAPI сохраняется.
- PPX-схемы записей без Yojson-декодера теперь по умолчанию запрещают
  дополнительные поля (`additionalProperties: false`), включая DTO только с
  `to_yojson` и inline-записи вариантов. Swagger больше не добавляет к их
  примерам `AdditionalProp1`. `yojson { strict = false }` и явные настройки
  standalone-схем сохраняют возможность разрешить дополнительные поля;
  runtime-кодеки не меняются.

## 0.4.0 — 2026-10-21

- **Несовместимое изменение API:** `jsonschema` требует в той же группе
  объявления типов дерайвер `yojson`, `to_yojson` или `of_yojson`. Для схем без
  codec-дерайвера используйте `jsonschema { no_yojson = true }` в `.ml` и `.mli`.
  Opt-out не отключает проверки согласованности с присутствующим декодером;
  сгенерированные схемы и wire shape сохраняются.

## 0.3.9 — 2026-10-21

- Добавлен `Json_schema.to_yojson_for_typescript`: отдельный экспорт DTO для
  `json-schema-to-typescript@16.0.0` с кортежами, локальными ресурсами,
  рекурсивными ссылками и типами `unknown`/`never` для boolean-схем.
  Основной JSON Schema/OpenAPI и wire-кодеки сохраняют формат. Экспорт
  возвращает `Result` с диагностикой для неподдерживаемых областей ссылок.
- `make test-typescript` проверяет реальный генератор, строгую компиляцию
  TypeScript, отрицательные присваивания и сохранение валидации через Ajv.
  npm-зависимости закреплены отдельно и не требуются для `make test`.
- Исправлено распознавание двухпараметрического `result` в PPX, включая
  `Result.t` и `Stdlib.result`; схемы `Ok` и `Error` сохраняют типы payload.

## 0.3.8 — 2026-10-21

- PPX сохраняет порядок объявления полей в `properties` и `required` схем
  рекордов, включая inline-рекорды вариантов и рекурсивные типы. Тот же порядок
  сохраняется в OpenAPI.

## 0.3.7 — 2026-10-21

- **Несовместимое изменение API:** `deriving jsonschema` всегда генерирует
  значение схемы, включая типы с параметрами `_` и `'a`. Вместо
  `t_jsonschema schema` используйте `t_jsonschema`; ручные схемы параметризованных
  типов также должны экспортировать значения без аргументов схем.
  Параметры типа описываются как произвольный JSON (`true`), сохраняя известную
  структуру DTO, коллекций и рекурсии. Конкретная подстановка вроде `int Box.t`
  не уточняет схему полей с исходным типом `'a`. Схемы сохраняют тип DTO и
  обобщаются даже для инвариантных параметров (`mutable` и `ref`).

- В тестах Petstore явно указаны модули каждого executable. Это устраняет
  ошибку `Module "Wire_contract_test" is used in several stanzas` при сборке
  `typed-endpoint-testing` версиями Dune, которые не разделяют модули тестов
  автоматически.

## 0.3.6 — 2026-10-21

- Расширен ручной `Json_schema`: строковые `pattern` и `contentEncoding`,
  строгие числовые границы и `multipleOf`, `prefixItems` с хвостом `items`,
  `contains` с границами совпадений и уникальность элементов коллекций.
- Добавлены `all_of`, `any_of`, `one_of`, `not_`, `with_not`, `if_then_else`,
  enum/const для составных значений, ограничения ключей и зависимостей объектов,
  явный OpenAPI discriminator и JSON Schema-аннотации. Локальные `$defs`
  поднимаются при композиции с проверкой конфликтов; отдельные `$id`-ресурсы
  сохраняют область ссылок. У словарей patterns не ослабляют схему значений.
- `contramap` связывает схему с абстрактным OCaml-типом через его представление;
  `as_json` поддерживает явно заданные неоднородные JSON-схемы. Добавлены
  regression tests ограничений, печати исключений, OpenAPI-нормализации и
  request/response с абстрактным типом, а также отрицательная проверка типов.
- **Несовместимое изменение API:** пользовательские конструкторы `Json_schema`
  возвращают схему напрямую. Публичные `Result`-формы и имена с `_exn` удалены:
  например, `string_exn` заменяется на `string`, `any_of_exn` — на `any_of`,
  `object_exn` — на `object_`, `not_exn` — на `not_`. Из проверок аргументов
  поднимается `Json_schema.Invalid_schema of string` вместо `Invalid_argument`.
- Для `Invalid_schema` при инициализации модуля регистрируется принтер с
  публичным именем исключения и причиной ошибки. Печать чужих исключений и
  исключения из пользовательских encoders не меняются. Представление JSON,
  генерация OpenAPI и служебные API `Deriver` / `Unsafe` сохраняются.
- При миграции замените вызовы `_exn` на обычные имена, а обработку `Result`
  от конструкторов — на работу с непосредственно возвращаемой схемой. Если
  ошибка декларации должна обрабатываться, перехватывайте `Invalid_schema`.

## 0.3.5 — 2026-10-20

- Дополнена odoc-документация всех 39 `.mli`: обзоры модулей, описания
  объявлений, ошибок, ограничений и инвариантов ядра, адаптеров и Petstore.
- Ко всем 69 именованным HTTP-статусам добавлены числовые коды из `Status.code`.
- Исправлены перекрёстные ссылки odoc и уточнены описания финальных статусов,
  лимитов body, runtime-ошибок, JSON-схем и жизненного цикла сессий.

Изменения затрагивают документацию; публичные сигнатуры и runtime-поведение
сохранены.

## 0.3.4 — 2026-10-20

- Исправлена установка `typed-endpoint-testing` с `--with-test`: compile-fail
  и PPX contract tests получают пути к интерфейсам библиотек через Dune,
  включая отдельно установленное ядро. Удалена лишняя зависимость проверки
  типов от Cohttp. В `make smoke` добавлена последовательная установка ядра,
  testing и PPX во временный prefix с проверкой тестов отдельного пакета.

- **Несовместимое изменение API:** удалены `Metadata.t`, `Metadata.v` и
  `Metadatable`. Payload-модули, параметры и заголовки
  используют `t_jsonschema : t Json_schema.t` напрямую. Для request/response
  достаточно `[@@deriving yojson, jsonschema]`. Необязательные имя компонента,
  описание и теги задаются через `Json_schema.with_openapi`; без override
  используется корневой JSON Schema `description`, а при его отсутствии —
  пустая строка.
  `Query.v` принимает `~schema` вместо `~metadata`; описания в конструкторах
  параметров, заголовков и query-коллекций стали необязательными.

- Добавлены `Json_schema.with_extension` и `with_extension_exn` для произвольных
  JSON-метаданных `x-*`, например описания языка фильтрации в `x-domain`.
  Комбинаторы сохраняют тип схемы; расширения попадают в OpenAPI без
  интерпретации содержимого. PPX не меняется.
- Добавлен `typed-endpoint-cohttp-lwt`: отдельный Cohttp/Lwt backend с
  собственным роутером, ограниченным чтением body и native server callback.
  Он не зависит от Unix, Opium, Dream или Eio и сохраняет эффект `Lwt.t`.
  Добавлены общий backend conformance suite, проверки потокового body,
  сетевой тест повторного использования соединения и entrypoint Petstore.

### Миграция с 0.3.3

- Вместо `let metadata = Metadata.v ~schema:t_jsonschema ... ()` экспортируйте
  `let t_jsonschema = Json_schema.with_openapi ... t_jsonschema`. Параметры
  `~schema_name`, `~description` и `~tags` передаются в `with_openapi`.
- Для payload-модулей без дополнительных настроек удалите `metadata`:
  `[@@deriving yojson, jsonschema]` уже создаёт всё необходимое. В собственных
  parameter/header-модулях экспортируйте `t_jsonschema : t Json_schema.t`.
- Замените `Query.v ~metadata` на `Query.v ~schema:t_jsonschema`.

## 0.3.3 — 2026-10-17

- Исправлена установка `typed-endpoint-testing` без тестовых зависимостей:
  тестовые библиотеки больше не устанавливаются вместе с backend и не требуют
  `typed-endpoint-ppx`, `ppx_expect` и `jsonschema` при обычной сборке пакета.
  В `make smoke` добавлена проверка установки ядра и testing без нашего PPX.
- Минимальная версия `ppxlib` для `typed-endpoint-ppx` снижена до `0.30.0`.

## 0.3.2 — 2026-10-16

- `Response.json` принимает необязательный `?description`: локальное описание
  имеет приоритет над description DTO, включая явно заданную пустую строку.
  `Decode_error_response.with_description` задаёт описания автоматических ошибок
  по статусу; явные ответы сохраняют приоритет. Схемы и runtime-ответы не меняются.
  Petstore публикует содержательные описания ошибок и успешного upload.
- OpenAPI использует один читаемый формат: HTTP-ответы inline, ссылки на
  именованные DTO, общие path-параметры на уровне Path Item. Автоматические
  `components.responses` и имена с хешами не создаются. Анонимные примитивы
  и коллекции остаются inline; явно заданные имена схем сохраняются.
  Пустые `parameters` и `required`, пустые operation descriptions и descriptions,
  совпадающие с summary, опускаются. Ограничения, `default`, примеры и области
  разрешения ссылок сохраняются.
- `Backend.S.respond_json` получил необязательный `?pretty:bool` с default
  `false`; собственные адаптеры должны поддержать новый аргумент. Petstore
  возвращает `/openapi.json` с отступами, обычные ответы API не меняются.
- Добавлены независимые conformance tests генерации, сериализации,
  нормализации и HTTP-контракта; Petstore проверяет покрытие всех опубликованных
  операций. `make test-js` отдельно проверяет настоящие OCaml wire fixtures,
  границы точности JS Number и lossless JSON round-trip без npm-зависимостей.
  Документирована декларативная семантика `[@jsonschema.*]`.
- Добавлены `Query.csv`, `Query.repeated`, пользовательский `Query.v` и
  `query_arg` для операторов `/!` и `/?`. Runtime и OpenAPI используют
  один способ сериализации. Scalar query-codec с array-схемой теперь
  отклоняется с `Array_query_requires_codec`.
- Petstore использует HTTP Bearer `session_auth` вместо demo OAuth.
  User service принимает `Domain.User.actor`: владелец может изменить или
  удалить свой профиль, API key и demo bearer дают административный доступ.
  Batch требует административных credentials и возвращает массив `User`.
- `UserInput` заменён на `UserCreate` и `UserUpdate`: создание требует username
  и password, полный PUT требует password и получает username из пути.
  Смена пароля и удаление атомарно отзывают все сессии пользователя через
  новый repository port `remove_by_username`.
- Исправлены CSV-декларация `tags`, строгость pagination и описание ApiResponse.

Изменения Petstore, запрет scalar array query и новое требование к реализации
`Backend.S.respond_json` несовместимы с прежним API.

## 0.3.1 — 2026-10-15

- `jsonschema.format` и поле `format` в `jsonschema.attrs` принимают
  типизированные варианты: `` `Date_time``, `` `Int32``, `` `Double`` или
  `` `Custom "my-format"``. Строковый синтаксис удалён; форматы проверяются
  по wire type, включая `option` и строковое кодирование целых.
- Удалены `ppx_schema`, `Json_schema.to_ppx` и `Json_schema.Unsafe.of_ppx`.
  Для внешних JSON-схем используйте `Json_schema.Unsafe.of_yojson`.
  В `Deriver` вместо `with_format` добавлены `with_string_format_exn`,
  `with_integer_format_exn` и `with_number_format_exn`.
- Удалены `jsonschema.compact_variants`, `polymorphic_variant_tuple` и
  строковый `jsonschema.ref`. Форма вариантов всегда соответствует Yojson;
  custom scalar предоставляет типизированную `<type>_jsonschema`.
- PPX отклоняет повторные keywords на одном узле и явные настройки
  `strict`/`additionalProperties`, противоречащие Yojson-декодеру.
  Без декодера `allow_extra_fields` теперь переопределяет `strict = true`.
- Аннотации деклараций одинаково обрабатываются в одиночных и взаимно
  рекурсивных группах, включая `format` внутри `jsonschema.attrs`.

Это несовместимые изменения публичного API. Совместимость с исходным
`ppx_deriving_jsonschema` больше не поддерживается.

## 0.3.0 — 2026-10-15

- PPX использует общие Yojson-аннотации `key`, `name`, `default` и `encoding`,
  включая префиксы `yojson.*` и `deriving.yojson.*`. Поддержаны `default`
  внутри типа поля и строковое кодирование `int64`/`nativeint`, в том числе
  в коллекциях и значениях по умолчанию.
- Удалены `jsonschema.key`, `jsonschema.name`, `jsonschema.default` и
  `jsonschema.option`. Замены: `key`, `name`, `default` и `default None`.
  Устаревшие аннотации отклоняются с подсказкой миграции. Это несовместимое
  изменение PPX API.
- При совместном выводе Yojson-декодера и схемы `additionalProperties`
  следует настройке `strict` декодера, включая его строгое значение по умолчанию.
- Релиз публикуется Git-тегом без GitHub Release. Заготовки opam используют
  исходный код из соответствующего Git-тега.

## 0.2.1 — 2026-10-13

### Добавлено

- `Request.json ~media_types` объявляет конкретные JSON media types с одним
  codec; runtime и OpenAPI используют один список.
- Petstore создаёт независимые пользовательские сессии на один час.
  Repository port и сервис остаются stateless; часы и генератор токенов
  выбираются через `Session_runtime.S` в composition root. Серверы используют
  256 бит OS entropy, тесты — детерминированные реализации.
- Добавлен `POST /user/createWithArray`; оба пакетных user endpoints возвращают
  публичные DTO без паролей.
- Добавлены регрессии HTTP-контракта, JSON Schema/PPX и Petstore sessions;
  расширены независимые wire tests и общий backend conformance suite.

### Изменено

- Маршруты завершаются только через `==>`; `handle` и `handle_with` удалены
  из публичного API. Контекст задаётся через `Group.make_with_context`,
  включая `Context.return ()` для маршрутов без зависимостей.
- `Request.json` по умолчанию принимает только `application/json`. Для vendor
  JSON требуется явный `~media_types`; wildcard и `application/+json` запрещены.
- `[@jsonschema.option]` требует общего `[@default]`, включая alias-типы,
  чтобы необязательность поля совпадала с Yojson decoder.
- Petstore login перенесён на `POST /user/login` с обязательными username и
  password в JSON body; `POST /user/logout` отзывает предъявленную сессию.
  Независимый demo bearer сохранён; для него logout возвращает 200 без отзыва.
- Входной `UserInput` отделён от публичного `User`: пароли исключены из всех
  user responses. Фиктивные `X-Rate-Limit` и `X-Expires-After` удалены из
  runtime и OpenAPI.
- `Routes.Make` принимает session repository и runtime modules; конфигурация
  загружается через `auth_from_env_exn`, отклоняющий пустой `PETSTORE_API_KEY`.
- PPX генерирует `$id` в виде URN без пути к checkout. Title Petstore согласован
  с OpenAPI 3.1; примеры приведены к текущему API.
- README описывает установку и обновление всех пакетов через GitHub pins
  на один тег, включая `v0.2.1`.

### Исправлено

- `Json_schema.nullable` сохраняет `enum`/`const`; корневой `$id` сохраняется
  при встраивании рекурсивных схем в OpenAPI.
- Типизированные маршруты отклоняют 1xx как финальный результат, тела для
  204/205/304, методы вне OpenAPI Path Item, неверные captures, пробельные и
  управляющие символы, `?`/`#` и неверные percent escapes. Статические фигурные
  скобки экранируются одинаково в OpenAPI и `Route_info`.
- Числовые параметры и headers принимают десятичный wire-формат; OCaml hex,
  underscores, hex-float, NaN и infinity отклоняются.
- Запрещены reserved request headers `Accept`/`Content-Type`/`Authorization`
  и response headers `Content-Type`/`Content-Length`/`Transfer-Encoding`/
  `Trailer`/`Connection`. Проверяются запрещённые response control characters,
  API-key header names и повторяющиеся OAuth scopes.
- OAuth authorization URLs отклоняют неверные IPv6/IPvFuture literals,
  запрещённые URI-символы, malformed percent escapes и fragments.
- Диапазоны Petstore DTO для int32/int64 учитывают фактический OCaml `int`.
  Пустой `api_key` отклоняется при аутентификации.
- Petstore Bearer parser сравнивает scheme без учёта регистра, принимает один
  или несколько SP-разделителей по RFC 6750, проверяет синтаксис токена и
  сохраняет его регистр.
- Eio разбирает router markers до однократного декодирования static segments;
  Dream сопоставляет экранированные фигурные скобки и literal percent values.
  Общий conformance suite проверяет сохранность captures без повторного decode.
- Исправлен пример `Parameter.v` в quickstart; все 35 исправленных дефектов
  отмечены в roadmap. Ядро, PPX, testing, Opium и Petstore проверены отдельно
  на OCaml 4.14.1.

## 0.2.0 — 2026-10-02

### Добавлено

- Типизированный `Request_body.t` для отложенного, ограниченного и повторно
  используемого чтения JSON, text и binary в handler; `Request_body.reject`
  сохраняет настройку decode-error response.
- Отдельный `typed-endpoint-ppx`: перенос и адаптация
  [`ahrefs/ppx_deriving_jsonschema`](https://github.com/ahrefs/ppx_deriving_jsonschema)
  для typed JSON Schema DTO с поддержкой OCaml 4.14.1 и общих wire-аннотаций
  `ppx_deriving_yojson`.
- Поддержаны JSON Schema `title` и `description`, в том числе через
  `[@jsonschema.attrs { title = ...; description = ... }]`.
- PPX теперь собирает `Json_schema.t` через типизированные конструкторы; он не
  генерирует дерево Yojson и не импортирует его через `Unsafe.of_yojson`.
- Добавлены регрессии для required-семантики option alias и `$defs` из
  рекурсивной схемы другого модуля.
- `Json_schema.t` параметризован типом DTO; схемы из нетронутого
  `ppx_deriving_jsonschema` импортируются через `Json_schema.Unsafe.of_ppx`.
- Схемы записей допускают дополнительные поля по умолчанию; атрибут
  `[@@jsonschema.disallow_extra_fields]` включает строгую проверку.
- Удалён `~variant_as_string`, который терял payload вариантов; для вариантов
  без payload используется `[@@jsonschema.compact_variants]`.

### Изменено

- Handler для `Request.json`, `Request.text` и `Request.binary` теперь
  получает `Request_body.t`. Вызовите `Request_body.read` и обработайте
  `Result`; `Request_body.reject` сохраняет настроенный ответ для ошибок
  декодирования. Чтение и проверка `Content-Type` выполняются по требованию.
- Petstore и Opium adapter работают на OCaml 4.14.1; Dream и Eio по-прежнему
  требуют OCaml 5.1.1 или новее.

## 0.1.1 — 2026-09-24

- Минимальная версия OCaml снижена до 5.1.1 для всех пакетов; Eio adapter
  использует Eio >= 1.2 при сохранении cohttp-eio 6.3.0.

## 0.1.0 — 2026-09-16

### Добавлено

- Типизированные required/optional request и response headers с общей
  runtime/OpenAPI декларацией.
- Проверка header names и защита response values от CR/LF injection.
- Единый buffered response primitive `Backend.S.respond` с явными headers.
- Property tests для URI/query/header semantics и негейтящий router benchmark.
- `make release-check` и security policy.
- Проверка release-архива в активном switch OCaml 5.5.1 и compile-fail
  regression tests для staged DSL и response capabilities.
- Абстрактный `Json_schema.t`, проверяемые smart constructors, типизированные
  стандартные formats и явные мосты к `ppx_deriving_jsonschema` и
  `Yojson.Safe`.
- Meta-schema regression tests для standalone-схем и полного Petstore OpenAPI.

### Изменено

- Повтор scalar query parameter теперь возвращает decode error 400 вместо
  framework-dependent выбора значения.
- Opium adapter возвращает immutable route collection, подключаемую через
  `Typed_endpoint_opium.mount`; один mount добавляет один 405/`Allow` middleware.
- Petstore login возвращает документированные `X-Rate-Limit` и
  `X-Expires-After` headers.
- Metadata, parameters, headers и contract schema больше не публикуют
  представление `Ppx_deriving_jsonschema_runtime.t`; Petstore использует общие
  `[@default]`/`[@key]` без дублирующих schema-аннотаций.
- Фиксированный response GADT заменён на масштабируемую цепочку typed cases.
  Декларации объединяются через `<|>`, handler получает status/payload-typed
  capabilities позиционно и отвечает через `respond`.
- API результата `Make` расплющен: staged DSL и `case` находятся прямо в
  `Endpoint`, а `route` и `interceptor` больше не требуют однотиповых модулей.
- HTTP method/status вынесены из `Backend.S` в общие `Method.t` и `Status.t`;
  `Status.code` централизует отображение всех именованных статусов.

### Отложено

- Разделение чистого контракта и server handler.
- Сетевой typed client.
- Streaming responses и multipart/form-data.
