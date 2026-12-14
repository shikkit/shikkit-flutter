# shikkit_annotations

Annotations and shared value types for assistant actions. Mark existing top-level Dart functions in your app, and `shikkit_generator` turns them into the tool definitions `shikkit_core` runs. This package has no dependencies and defines no behavior: it only describes your actions.

## What each annotation is for

- **`@AgentAction`** marks a top-level function as an action the assistant can call. `description` (required) tells the model what the function does. `risk` (default `Risk.read`) and `requiresConfirmation` control when the user must confirm first. `name` overrides the tool name (the function name by default). `resultMapper` and `resultView` shrink what is sent back to the model, and `confirmationText` is the plain sentence shown to the user on the confirmation card instead of the model-facing description.
- **`@Param('…')`** describes one function parameter in plain language, so the model knows what to pass. `@Param(format: ParamFormat.date)` or `ParamFormat.dateTime` restricts a `String`, `DateTime`, or list of either to that form; `DateTime` is `date-time` unless marked `date`.
- **`@ActionObject()`** marks a class as a record type for an action parameter: the parameters of its unnamed generative constructor are the record's fields, each described with `@Param`. Use the class (or a `List` of it) as a parameter type and the generator emits the nested schema and hands your handler typed values. Records nest at most three levels deep, and field descriptions are sent with every request — keep them short.
- **`Risk`** says how much the action can change host state: `read` (no change), `write` (repeatable, safe to redo), `critical` (changes that always require an explicit user confirmation).
- **`ActionContext`** is passed by the runtime to actions that need a stable retry key. Give your function an `ActionContext` parameter and it is left out of the schema; the handler receives `idempotencyKey` (reused by retries of the same call) and `toolCallId`.

## Install

```yaml
dependencies:
  shikkit_annotations: ^1.3.0
```

Add `shikkit_core` for the runtime, and `shikkit_generator` with `build_runner` as dev dependencies for the code-generation path.

## Usage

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
) async => submit(id, key: ctx.idempotencyKey);
```

## Generate the tool definitions

```bash
dart run build_runner build
```

For a library `lib/actions.dart` the generator writes `lib/actions.shikkit.dart`, which exports `final List<AgentTool> actionsAgentTools`. Register it with the core registry:

```dart
registry.addAll(actionsAgentTools);
```

See `shikkit_generator` for the supported parameter types and build errors, and `shikkit_core` for the conversation loop that calls these actions.

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
