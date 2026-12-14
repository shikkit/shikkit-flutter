# ShikKit for Flutter

Annotation-driven Flutter packages for an in-app AI assistant in any app. A host app marks its existing Dart functions with `@AgentAction`; `shikkit_generator` emits `AgentTool` definitions; `shikkit_core` runs the tool loop; `shikkit_ui` supplies the chat view; `shikkit_dio` is an opt-in transport adapter for apps whose networking stack is already Dio. The kit is domain-neutral: commerce is one worked example, `examples/b2c_commerce_starter`, a copy-paste template rather than a published package.

## Supported toolchains

Dart floor is 3.8.0. Flutter floor is 3.32.0 for `shikkit_ui` and `examples/b2c_commerce_starter`. A host on those floors can depend on the kit packages together with no `dependency_overrides`.

| Member | `environment.sdk` | `environment.flutter` |
| --- | --- | --- |
| Workspace root (`shikkit_workspace`) | `^3.8.0` | — |
| `packages/shikkit_annotations` | `^3.8.0` | — |
| `packages/shikkit_core` | `^3.8.0` | — |
| `packages/shikkit_generator` | `^3.8.0` | — |
| `packages/shikkit_ui` | `^3.8.0` | `>=3.32.0` |
| `packages/shikkit_dio` | `^3.8.0` | — |
| `reference_backend` | `^3.8.0` | — |
| `examples/b2c_commerce_starter` | `^3.8.0` | `>=3.32.0` |

### Generator tooling

| Package | Constraint |
| --- | --- |
| `analyzer` | `>=8.1.1 <15.0.0` |
| `build` | `>=4.0.0 <6.0.0` |
| `source_gen` | `^4.0.1` |
| `dart_style` | `^3.1.2` |

Existing consumers resolved on analyzer 9.x keep their current resolution and output.

## Publishable packages

- `packages/shikkit_annotations`
- `packages/shikkit_core`
- `packages/shikkit_generator`
- `packages/shikkit_ui`
- `packages/shikkit_dio`

`reference_backend` and `examples/b2c_commerce_starter` stay unpublished.

## Development: generator resolves standalone

`shikkit_generator` is not a pub workspace member. Its analyzer constraint (`>=8.1.1`) cannot co-resolve with Flutter 3.32.8's `flutter_test`, which pins `test_api` 0.7.4 and, through the `test` package, caps analyzer below 8 for the whole workspace. Run `dart pub get` inside `packages/shikkit_generator`. From the repo root, `melos run generator:analyze` and `melos run generator:test` analyze and test it. The workspace `analyze` script covers the six workspace members (`shikkit_annotations`, `shikkit_core`, `shikkit_dio`, `shikkit_ui`, `reference_backend` and `examples/b2c_commerce_starter`). The generator depends on `shikkit_annotations: ^1.3.0`, a hosted constraint; until that sibling is published, local development resolves it through the committed `pubspec_overrides.yaml` in `packages/shikkit_generator`, which `pub publish` leaves out of the package archive.

## CI

These workflows verify both ends of the supported range:

- `.github/workflows/compatibility-matrix.yml` — Flutter 3.32.8 / Dart 3.8.1 with downgraded dependencies (workspace, standalone generator, consumer-fixture codegen).
- `.github/workflows/ci.yml` — latest stable Flutter with upgraded dependencies, analyze, tests, and `pana` on the five publishable packages.
- `.github/workflows/generator-analyzer-edge.yml` — generator goldens on the newest analyzer 14.x the stable SDK allows.

`pana` is informational until publish: the five runs have no exit-code threshold,
and core/generator/ui/dio fail their resolution sections on the unpublished
`shikkit_*` siblings rather than on SDK or constraint errors (the generator
resolves its `shikkit_annotations` constraint only through the unpublished
`pubspec_overrides.yaml`). Re-check all five with a real
`--exit-code-threshold` after publishing, and again once the public repository
exists, so the repository and issue-tracker URLs can be verified. An
upper-bound penalty for open constraints, if reported then, is an accepted
trade-off.

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).

## Ownership and contributing

Maintained by Ahmed Yehya (`@ahmedyehya92`). Issues are tracked at https://github.com/shikkit/shikkit-flutter/issues. Contributions arrive by pull request; each commit carries a DCO `Signed-off-by:` line and there is no CLA. The licensing details and the contribution pledge are in [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
