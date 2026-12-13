# shikkit_generator

`build_runner` generator that turns top-level `@AgentAction` functions into `AgentTool` definitions. The output is the same `AgentTool` and `ParamSpec` constructor calls you can write by hand with `shikkit_core`.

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

Each of those types may be optional (`required: false`) or nullable (`nullable: true`). A parameter of type `ActionContext` is omitted from `params` and receives the handler `ctx`. `resultMapper` is emitted as a tear-off.

`risk: Risk.critical` with `requiresConfirmation: false` is allowed. Confirmation is still required at runtime.

## Build errors

If any annotated function in a library fails, that library produces no output file. Each failure is reported at the offending element:

- `shikkit: parameter 'p' of 'fn' has unsupported type 'T'. Supported: String, int, double, num, bool, enums, and List of those (optionally nullable).`
- `shikkit: 'fn' needs a non-empty description.`
- `shikkit: duplicate action name 'x'.`
- `shikkit: only top-level functions can be actions in this version.`

## Development note: standalone resolution

`shikkit_generator` is **not** a member of the repo's pub workspace. Its analyzer
toolchain (`>=8.1.1`) cannot co-resolve with Flutter 3.32.8's `flutter_test`, which pins
`test_api 0.7.4` and caps workspace-wide analyzer below 8 (blocker 3,
decision of 2026-10-29).

When working on this package:

- run `dart pub get` inside `packages/shikkit_generator` (it has its own resolution);
- from the repo root, use `melos run generator:analyze` and `melos run generator:test`
  (the workspace `analyze`/test scripts skip this package);
- it depends on `shikkit_annotations` with the hosted constraint `^1.2.0`; local
  development resolves that sibling through the committed `pubspec_overrides.yaml`
  next to its `pubspec.yaml`, which `pub publish` leaves out of the archive
  (`docs/RELEASE_CHECKLIST.md`).

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
