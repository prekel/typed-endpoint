# Переход на Dream 1.0.1 и 2.0.0

`typed-endpoint-dream` поддерживает Dream `1.0.0~alpha8`, `1.0.1` и `2.0.0`.
Во всех трёх версиях `Typed_endpoint_dream.router` возвращает `Dream.handler`,
а обработчики используют `Lwt.t`. Декларации типизированных маршрутов и
генерация OpenAPI остаются прежними.

## Выбор зависимостей

[Dream 1.0.1](https://opam.ocaml.org/packages/dream/dream.1.0.1/) и
[Dream 2.0.0](https://opam.ocaml.org/packages/dream/dream.2.0.0/) требуют
`caqti` и `caqti-lwt` версии 3.0.0 или новее. Если приложение зависит от
Caqti 2, оставьте ограничение `dream = 1.0.0~alpha8` до обновления слоя
доступа к данным.

Оба адаптера можно установить в одном switch с Opium 0.18.
На OCaml 5.1.1 решателю opam нужен доступ к `ppx_let` v0.17.0, совместимому
с `ppxlib` 0.35 и зависимостями Opium. Если в приложении задано более
строгое ограничение на `ppx_let`, проверьте его перед обновлением.

## Маршруты

- Адаптер выбирает маршрут по объявленному методу. Даже при автоматической
  обработке `HEAD` в [роутере Dream 2](https://github.com/camlworks/dream/blob/2.0.0/CHANGES.md)
  маршрут только с `GET` вернёт на `HEAD` статус `405` и `Allow: GET`.
  Для поддержки `HEAD` объявите его явно.
- В шаблонах `Unsafe.route` для Dream 2 используйте уникальные имена параметров.
  Для литералов вроде `%3Aid`, `%2A%2A` и `a%2Fb` адаптер сам подбирает
  уникальные служебные имена после точной проверки сегментов. Реальные
  параметры по-прежнему доступны через `Dream.param`.

## Лимит тела запроса

В Dream 2 функции `Dream.run` и `Dream.serve` по умолчанию ограничивают тело
запроса 10 МиБ. [Серверная проверка](https://github.com/camlworks/dream/blob/2.0.0/src/server/body_size_limit.ml)
может вернуть пустой ответ `413` ещё до запуска обработчика. Политика
ошибок декодирования приложения в этом случае не применяется.

В Petstore авторизованный `POST /pet` с `Content-Type: application/json`
и указанным `Content-Length` дал следующие результаты.

| Размер тела | Dream 1.0.1 | Dream 2.0.0 |
| --- | --- | --- |
| 1 МиБ + 1 байт | `413`, JSON `decode_error`, `x-request-id` | `413`, JSON `decode_error`, `x-request-id` |
| 10 МиБ + 1 байт | `413`, JSON `decode_error`, `x-request-id` | `413`, пустое тело без `x-request-id` |

Если какой-либо маршрут принимает больше 10 МиБ, задайте подходящий
`~max_body_size` при запуске Dream 2. Лимит `~max_body_bytes` самого маршрута
продолжает действовать. Обычный `Dream.test` не устанавливает серверный
лимит. Для проверки используйте `Dream.body_size_limit` или запущенный сервер.

## Проверка с Opium

Для каждой версии Dream на OCaml 5.1.1 и 5.5.0 прошли тесты обоих адаптеров
с Opium 0.18.0 и Cohttp 6.3.0. На обоих серверах Petstore `GET /health`
вернул `200`, а документы `GET /openapi.json` совпали побайтно.

Повторить тесты и сборку серверов в выбранном switch можно командой

```sh
opam exec -- dune build --force @dream/runtest @opium/runtest \
  examples/petstore/servers/dream_server.exe \
  examples/petstore/servers/opium_server.exe
```
