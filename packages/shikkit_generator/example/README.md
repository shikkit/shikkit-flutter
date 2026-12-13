# Example

Annotate a top-level function with `@AgentAction` (from
`shikkit_annotations`):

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

Add `shikkit_generator` and `build_runner` as dev dependencies of the host
package, then run:

```bash
dart run build_runner build
```

For the annotated `lib/actions.dart`, `build_runner` emits
`lib/actions.shikkit.dart` with `final List<AgentTool> actionsAgentTools`.
Register it with `registry.addAll(actionsAgentTools)`.

See the package README for the supported parameter types and the build errors
the generator reports.
