## 1.3.1

- Generated code now compiles when the app declares or re-exports a name the kit also uses, such as `Risk`, `AgentTool`, `ParamSpec` or `ResultView`. The generated file imports the two kit libraries with private prefixes and writes every kit name through them, and imports record classes from other files with private `_record` prefixes, so a matching app name can never be ambiguous. Tool definitions, handler calls and build errors are unchanged; a default on a kit enum parameter is now written through the kit prefix. Regenerate with `build_runner` to get the fix.

## 1.3.0

- Fixes generated reading code (CR-0020): a `double` or `List<double>` parameter now receives decimals even when the model sends whole numbers (and null items are kept in record decimal lists), an enum the action file imports but does not re-export now works as a parameter or list item, and parameters and record fields whose names contain `$` are read under their exact names. A non-null default on such an imported-only enum, or a list of one, now stops generation with a build error that names the action and parameter. Regenerate with `build_runner` to get the fix.
- Documents the accepted `analyzer`, `build` and `source_gen` ranges, the `source_gen` 1.x conflict (`floor_generator` 1.5.0) and manual registration as the alternative (CR-0018).
- Added (CR-0019): records, lists of records, and date / date-time parameters on the generated path. A class annotated `@ActionObject()` becomes a record parameter (the parameters of its unnamed generative constructor are the fields, each read with `@Param`), `DateTime` maps to `string` + `date-time` (or `date` when marked `@Param(format: ParamFormat.date)`), and `List<DateTime>` and a formatted `List<String>` map to formatted text lists. Handlers receive typed values through private decode helpers emitted after the tool list; record classes declared in another file are imported with a prefixed `show`. New build errors name the action, the parameter, and the field path for generic, abstract, private, or field-less record classes, a missing unnamed generative constructor, cycles, nesting past three levels, a format on an unsupported type, and a default value that cannot be generated. Tool definitions for previously supported declarations are unchanged. Needs `shikkit_core ^1.8.0` and `shikkit_annotations ^1.3.0` (the annotations constraint is raised to `^1.3.0`).

## 1.2.0

- Renamed from agent_kit_generator before the first publish (CR-0012).
- Widens the analyzer constraint from `^9.0.0` to `>=8.1.1 <15.0.0` and lowers the Dart SDK floor to 3.8.0. Generated output is byte-identical from analyzer 8.1.1 through 14.5.0 (golden-parity verified); the `<13.0.0` fallback was not needed. The ceiling keeps analyzer 14.6+ resolvable on newer Dart SDKs.
- Reads `@AgentAction` named-argument names through version-agnostic leading-token reads instead of the analyzer-13-only `Label` type, so one code range compiles across the whole analyzer range.
- Adds the Apache-2.0 licence file and the pubspec metadata (repository, homepage, issue tracker), switches `shikkit_annotations` to the hosted constraint `^1.2.0` (local development resolves it through the committed `pubspec_overrides.yaml`, which is not published), widens `build` to `>=4.0.0 <6.0.0` (tests and goldens verified with `build` 5.0.0), and adds `example/README.md` ahead of the first publish (CR-0009).

## 1.1.0

- Emits `confirmationText` from `@AgentAction` onto the generated `AgentTool`. Existing output is unchanged for actions without the field; regenerate with `build_runner` to use it. Needs `shikkit_annotations` with the field (`^1.1.0`).

## 1.0.0

- Initial version.
