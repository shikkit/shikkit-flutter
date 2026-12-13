# Release checklist

Steps that can only be completed at publish time. Pre-publish, the
`shikkit_*` siblings are not on pub.dev yet and the public repository does not
exist, so some checks are deferred by design.

## Publish order

1. `shikkit_annotations`
2. `shikkit_core`
3. `shikkit_generator`
4. `shikkit_ui`
5. `shikkit_dio`

## Generator: local-development override

`packages/shikkit_generator/pubspec.yaml` resolves standalone (outside the pub
workspace) and declares a hosted constraint on `shikkit_annotations`
(`^1.2.0`). Until that package is published, local resolution goes through the
committed `packages/shikkit_generator/pubspec_overrides.yaml`
(`dependency_overrides` pointing back at `../shikkit_annotations`). `pub
publish` never includes `pubspec_overrides.yaml` in the package archive, so
nothing is overridden in what is published; the dry-run resolves the sibling
only through that override file and prints one hint about it.

## Post-publish: zero-override consumer re-run (the real proof)

Re-run the Flutter 3.32.8 consumer install (task T010 of the version-floor
work) with **zero** `dependency_overrides`: a fresh app outside this
repository adds the five published packages as hosted dependencies, resolves,
and builds. Pre-publish, that app only resolves with path overrides for the
`shikkit_*` siblings (never third-party).

## Post-publish: pana re-run

`pana` runs in `.github/workflows/ci.yml` are informational pre-publish. After
publishing, re-run all five packages with a real `--exit-code-threshold`;
core/generator/ui/dio should then resolve their siblings from pub.dev. Re-run
pana once the public repository exists as well: until then it cannot verify the
repository and issue-tracker URLs.

This line was added to check the automation of the public repository; it is not meant to be merged.
