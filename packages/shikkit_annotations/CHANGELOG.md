## 1.3.0

- Added (CR-0019): `ActionObject`, which marks a class as a record type for an action parameter, and `ParamFormat` (`date`, `dateTime`) with `@Param(format:)`, which restricts a `String`, `DateTime`, or list of either to that form (`DateTime` is `date-time` unless marked). This package still defines no behavior: `shikkit_generator` 1.3.0 and `shikkit_core` 1.8.0 turn these annotations into schemas and checks.

## 1.2.0

- Renamed from agent_kit_annotations before the first publish (CR-0012).
- Lowers the Dart SDK floor to 3.8.0 (was 3.11.0), so hosts on Flutter 3.32 can install the package. No API changes.
- Adds the Apache-2.0 licence file and the pubspec metadata (repository, homepage, issue tracker) ahead of the first publish (CR-0009).

## 1.1.0

- `AgentAction.confirmationText`: optional user-facing sentence shown on the confirmation card. Never sent to the model.

## 1.0.0

- Initial version.
