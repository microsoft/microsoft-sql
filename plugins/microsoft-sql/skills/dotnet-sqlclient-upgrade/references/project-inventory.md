# Project inventory

Edit the file that owns the final version, not just the one that declares the item. Skip generated output, binary caches, and secrets.

| Surface | Action |
| --- | --- |
| PackageReference (SDK or non-SDK) | Resolve Include/Update, Version/VersionOverride, conditions, and imported properties. Keep existing metadata. |
| Central Package Management | Resolve nested `Directory.Packages.props` and overrides. Keep PackageReference entries without a version. Check every consumer of the shared file. |
| packages.config | Use NuGet/Visual Studio so references, imports, and content update. Changing the ID alone is not enough. |
| HintPath or checked-in DLL | Find where it came from. Converting it to a package needs approval. |
| Paket, project.json, other managers | Use that manager's own workflow. Don't convert the project system. |
| NuSpec | Keep dependency groups in sync with the TFMs. Don't widen ranges blindly. |
| Transitive provider | Update the owning package. ORM changes or direct pins need approval. |
| Lock files and assets | A version bump fails a locked restore (NU1004). Update with the repo's approved restore (for example `dotnet restore --force-evaluate`), review the lock diff, then verify with `dotnet restore --locked-mode`. Keep the CI lock policy. Never hand-edit them. |
| In-box SDS | No package exists. Add MDS for the converted code and keep framework `System.Data`. |
| Direct SDS package | Remove it only after every consumer is migrated; keep it for intentional coexistence. |

```text
dotnet list <project> package --include-transitive
dotnet add <project> package Microsoft.Data.SqlClient --version <target>
dotnet restore && dotnet build --no-restore && dotnet test --no-restore
```

Check central ownership before running `dotnet add`. Trace transitive owners with `dotnet nuget why`. Investigate downgrade and vulnerability warnings; don't suppress them. If ownership is ambiguous, that's a blocker.
