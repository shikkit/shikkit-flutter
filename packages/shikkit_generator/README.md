# shikkit_generator

`build_runner` generator that turns top-level `@AgentAction` functions into `AgentTool` definitions. The output is the same `AgentTool` and `ParamSpec` constructor calls you can write by hand with `shikkit_core`.

## Compatibility

`shikkit_generator` accepts these dependency ranges:

| Dependency | Accepted range |
| --- | --- |
| `analyzer` | `>=8.1.1 <15.0.0` |
| `build` | `>=4.0.0 <6.0.0` |
| `source_gen` | `^4.0.1` |

An app resolves a single version of each of these packages across everything it depends on, so every code generator in the same app must accept the resolved versions. In particular, a generator that does not accept `source_gen` 4 — including any that still requires `source_gen` 1.x — cannot be in the same app as `shikkit_generator`.

The known case is `floor_generator` 1.5.0, its latest release (2024-05-08): it requires `source_gen` 1.x, so it cannot be combined with `shikkit_generator`.

Older releases of other generators can hit the same wall: `freezed` 2.5.2, `injectable_generator` 2.6.2 and `json_serializable` 6.8.0 all require `source_gen` 1.x. Upgrade such a generator first, to a release that accepts `source_gen` 4. A newer release is not by itself enough: some are limited to `source_gen` 2.x or 3.x.

If the generator cannot be added, declare actions by hand instead. `shikkit_core`'s [manual registration](https://github.com/shikkit/shikkit-flutter/tree/main/packages/shikkit_core#manual-registration) produces the same tool definitions as the generator; the generator's build-time checks do not apply to that path.

## Usage

Add the annotations and generator to the host package, then run `build_runner`:

```dart
import 'package:shikkit_annotations/shikkit_annotations.dart';

@AgentAction(description: 'Look up the status of an item')
Future<String> getItemStatus(@Param('Item id') String id) async => id;

@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
)
Future<String> submitRequest(
  @Param('Request id') String id,
  ActionContext ctx,
) async => id;
```

`lib/actions.dart` emits `lib/actions.shikkit.dart` with `final List<AgentTool> actionsAgentTools`. Register it with `registry.addAll(actionsAgentTools)`.

### User-facing confirmation text

`@AgentAction.confirmationText` is an optional plain sentence carried onto the emitted `AgentTool`. It is shown to the user on the confirmation card and never sent to the model.

```dart
@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
  confirmationText: 'Send your request now.',
)
Future<String> submitRequest(@Param('Request id') String id) async => id;
```

The argument is emitted after `requiresConfirmation` (or after `risk` when that flag is absent). Actions without it produce the same output as before, so adopting it is optional. Re-run `dart run build_runner build` after upgrading to pick the field up.

## Supported parameter types

| Dart type | Emitted constructor | Notes |
| --- | --- | --- |
| `String` | `ParamSpec.string` | |
| `int` | `ParamSpec.integer` | |
| `double`, `num` | `ParamSpec.number` | |
| `bool` | `ParamSpec.boolean` | |
| enum | `ParamSpec.enumeration` | `enumValues` are the enum value names; the handler uses `Enum.values.byName` |
| `List<T>` of the types above | `ParamSpec.list` | `itemType` is `string`, `integer`, `number`, `boolean`, or `enum` |
| `DateTime` | `ParamSpec.string` with `format: 'date-time'` | the handler receives the UTC instant |
| `DateTime` marked `@Param(format: ParamFormat.date)` | `ParamSpec.string` with `format: 'date'` | the handler receives local midnight of that day |
| `String` with `@Param(format:)` | `ParamSpec.string` with `format` | `ParamFormat.date` or `ParamFormat.dateTime` |
| `List<DateTime>` | `ParamSpec(..., type: 'list', itemType: 'string', format: 'date-time')` | `@Param(format:)` on the list picks `date` |
| `List<String>` with `@Param(format:)` | `ParamSpec(..., type: 'list', itemType: 'string', format: ...)` | |
| `@ActionObject` class | `ParamSpec.object` with `properties:` | constructor parameters become the record's fields |
| `List<@ActionObject class>` | `ParamSpec.list(..., 'object', properties:)` | |

Each of those types may be optional (`required: false`) or nullable (`nullable: true`). A parameter of type `ActionContext` is omitted from `params` and receives the handler `ctx`. `resultMapper` is emitted as a tear-off.

Generated records and formats need `shikkit_core ^1.8.0` and `shikkit_annotations ^1.3.0` (the emitted `ParamSpec` fields and the `@ActionObject` / `ParamFormat` annotations do not exist earlier). Records nest at most three levels deep; a list of records counts as one level. Keep `@Param` descriptions short: each one becomes a schema property that is sent with every request, so long field text is paid for on every call.

A record class is any class annotated `@ActionObject()` whose unnamed generative constructor parameters are the record's fields; each field is described with `@Param`. The class may live in another file — the generated output imports it:

```dart
@ActionObject()
class OrderLine {
  const OrderLine({
    @Param('Product id') required this.productId,
    @Param('Quantity') required this.quantity,
    @Param('Note') this.note,
  });
  final String productId;
  final int quantity;
  final String? note;
}

@AgentAction(description: 'Create an order', risk: Risk.critical)
Future<Map<String, Object?>> createOrder(
  @Param('The order lines') List<OrderLine> lines,
  @Param(format: ParamFormat.date) DateTime expiry,
  ActionContext ctx,
) async {
  final first = lines.first.productId; // typed values, decoded for you
  final day = expiry; // local midnight of that calendar day
  // ... submit through the host's services.
  return {'created': true};
}
```

`risk: Risk.critical` with `requiresConfirmation: false` is allowed. Confirmation is still required at runtime.

## Build errors

If any annotated function in a library fails, that library produces no output file. Each failure is reported at the offending element:

- `shikkit: parameter 'p' of 'fn' has unsupported type 'T'. Supported: String, int, double, num, bool, enums, and List of those (optionally nullable).`
- `shikkit: parameter 'p' of 'fn' has a record type 'C' that contains itself.`
- `shikkit: parameter 'p' of 'fn' nests records more than 3 levels deep.`
- `shikkit: parameter 'p' of 'fn' uses record class 'C', which is generic.` (also: `is abstract.`, `is private.`, `has no unnamed generative constructor.`, `has no fields.`)
- `shikkit: parameter 'p' of 'fn' uses enum 'E', which is private.`
- `shikkit: parameter 'p' of 'fn' has a format on unsupported type 'T'. A format applies to String, DateTime, or a list of either.`
- `shikkit: parameter 'p' of 'fn' has a default value that cannot be generated.`
- `shikkit: 'fn' needs a non-empty description.`
- `shikkit: duplicate action name 'x'.`
- `shikkit: only top-level functions can be actions in this version.`

When the problem sits inside a record, the message carries the field path instead of stopping at the parameter, like `shikkit: parameter 'order' of 'create_order' at 'order.line.note' has unsupported type 'Uri'. …`. An unannotated class used as a parameter is the plain unsupported-type error above.

## Development note: standalone resolution

`shikkit_generator` is **not** a member of the repo's pub workspace. Its analyzer
toolchain (see [Compatibility](#compatibility)) cannot co-resolve with Flutter 3.32.8's
`flutter_test`, which pins `test_api 0.7.4` and caps workspace-wide analyzer below 8
(blocker 3, decision of 2026-10-29).

When working on this package:

- run `dart pub get` inside `packages/shikkit_generator` (it has its own resolution);
- from the repo root, use `melos run generator:analyze` and `melos run generator:test`
  (the workspace `analyze`/test scripts skip this package);
- it depends on `shikkit_annotations` with the hosted constraint `^1.3.0`; local
  development resolves that sibling through the committed `pubspec_overrides.yaml`
  next to its `pubspec.yaml`, which `pub publish` leaves out of the archive
  (`docs/RELEASE_CHECKLIST.md`).

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
