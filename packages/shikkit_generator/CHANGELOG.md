## Unreleased

- Documents the accepted `analyzer`, `build` and `source_gen` ranges, the `source_gen` 1.x conflict (`floor_generator` 1.5.0) and manual registration as the alternative (CR-0018).

## 1.2.0

- Renamed from agent_kit_generator before the first publish (CR-0012).
- Widens the analyzer constraint from `^9.0.0` to `>=8.1.1 <15.0.0` and lowers the Dart SDK floor to 3.8.0. Generated output is byte-identical from analyzer 8.1.1 through 14.5.0 (golden-parity verified); the `<13.0.0` fallback was not needed. The ceiling keeps analyzer 14.6+ resolvable on newer Dart SDKs.
- Reads `@AgentAction` named-argument names through version-agnostic leading-token reads instead of the analyzer-13-only `Label` type, so one code range compiles across the whole analyzer range.
- Adds the Apache-2.0 licence file and the pubspec metadata (repository, homepage, issue tracker), switches `shikkit_annotations` to the hosted constraint `^1.2.0` (local development resolves it through the committed `pubspec_overrides.yaml`, which is not published), widens `build` to `>=4.0.0 <6.0.0` (tests and goldens verified with `build` 5.0.0), and adds `example/README.md` ahead of the first publish (CR-0009).

## 1.1.0

- Emits `confirmationText` from `@AgentAction` onto the generated `AgentTool`. Existing output is unchanged for actions without the field; regenerate with `build_runner` to use it. Needs `shikkit_annotations` with the field (`^1.1.0`).

## 1.0.0

- Initial version.
