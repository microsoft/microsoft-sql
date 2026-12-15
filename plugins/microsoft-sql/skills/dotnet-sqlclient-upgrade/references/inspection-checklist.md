# Before/after inspection

Use the repository's existing tools to record the following facts before editing,
then repeat after restore and compare. No bundled script or Python is required.
**MSBuild evaluation can run project code**; inspect unfamiliar projects first and
use a trusted or isolated workspace.

## Record the baseline

1. Identify every affected project and consumer, including all TFMs and applicable
   configuration/platform/RID combinations. Record existing unrelated local edits.
2. Restore with the project's package manager. Record command outcomes and warnings;
   missing restore evidence is **blocked**, not an empty dependency graph.
3. Inspect evaluated properties and package items, not just literal project XML.
   Trace imported/conditional version properties, central definitions and overrides
   to their owning files using [Project inventory](project-inventory.md).
4. Record declared and resolved SDS, MDS and companion-package versions per target.
   Use the package listing and matching `project.assets.json` target/RID graph for
   PackageReference; use NuGet/MSBuild references and packages.config for legacy
   projects. Do not edit generated assets.
5. Inspect TLS settings in source and configuration, including computed values,
   environment overrides and deployment settings where available. Record only
   redacted settings or counts, never credentials or full connection strings.
   Keep any saved evidence outside the repository.

With MSBuild 17.8+, evaluation queries can help inspect a selected build context:

```text
dotnet msbuild <project> -nologo -getProperty:TargetFramework,TargetFrameworks,TargetFrameworkIdentifier,TargetFrameworkVersion,TargetFrameworkMoniker,TargetPlatformIdentifier,TargetPlatformVersion,RuntimeIdentifier,RuntimeIdentifiers,ManagePackageVersionsCentrally,ProjectAssetsFile -getItem:PackageReference,PackageVersion
```

Apply the actual `Configuration`, `Platform`, `TargetFramework` and, when used,
`RuntimeIdentifier` properties for each context. Use Windows MSBuild instead of
`dotnet msbuild` when required by the project. If queries are unavailable, inspect
the equivalent evaluated evidence with the project's tools; disclose any gaps.

## Compare after the change

Repeat with the same project list and build contexts after a fresh restore:

- Confirm project/TFM sets, runtime/platform settings and central package management
  have not changed without approval.
- Confirm each declared version or resolved central/property value matches the
  selected exact target, and each matching restored graph resolves that target.
  Stale assets, unresolved expressions, ranges or ambiguous overrides do not prove
  the target was applied. Compare numeric stable version components, not strings;
  resolve ranges and prereleases using NuGet metadata.
- Check companion packages for compatibility and classify remaining SDS usage.
- Reject newly disabled/optional encryption, certificate bypasses, removed Strict
  settings or changed authentication. Review moved/deleted settings too; literal
  counts alone cannot establish effective security behavior.
- Review the source diff and lock-file changes against the recorded caller edits.
  Fix unintended changes and repeat verification; explain approved differences.

Mark each check **passed / failed / blocked / not run** with its evidence.
Missing or mismatched build-context evidence is not a pass. These comparisons do
not establish lifecycle support, public API compatibility or database behavior;
complete the separate support review and [Validation](validation-checklist.md).
