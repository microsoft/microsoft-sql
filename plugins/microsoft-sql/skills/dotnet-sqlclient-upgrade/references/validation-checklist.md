# Validation and handoff

A green build is necessary but not sufficient. Run only authorized checks. Database writes, fault injection, and production access need explicit approval.

## Agent checks

1. Record the baseline, then restore, build, and test every affected target. A missing toolchain counts as **blocked**, not passed.
2. In the resolved graph for each TFM, confirm the exact driver version, compatible companion packages, no downgrades, and no unexplained SDS.
3. For libraries, build representative consumers and run any API compatibility checks.
4. Re-scan code, config, and packaging. Classify any remaining SDS as intentional, blocked, generated, or docs-only, with an owner and reason for each. Unexplained or unintended SDS fails this check.
5. Review lock-file diffs and the final diff. Check for unrelated edits, secrets, broad catches, TLS downgrades, and retargeting.

Report each exact command as **passed / failed / blocked / not run**. List pre-existing failures separately.

Compare NuGet audit findings before and after the change, including transitive dependencies. A supported driver and successful build are not a clean vulnerability audit. Report advisory IDs and affected versions; mark known findings **failed**, unavailable audit data (such as NU1900) **blocked**, and do not call newly observed findings pre-existing without baseline evidence. Request approval for dependency-owner changes or overrides rather than adding arbitrary transitive pins.

## Caller checklist

Include only the rows for features the app uses, and name the owner and environment for each. Don't invent commands or thresholds. If there's no test suite, describe the scenario and flag the gap.

For a changed driver, including a same-line patch, carry the applicable scenarios into the final handoff with their expected outcomes and status. A list of unavailable checks alone is insufficient. For example, when TLS applies but no database is available: the application owner should check valid-certificate connection and invalid-certificate rejection in an approved test environment; mark both **not run** or **blocked**, not passed.

| Area | Do | Expect |
| --- | --- | --- |
| Connection and TLS | Connect from each deploy host using the real DNS name and certificate. Also try a bad certificate. | Valid certificate connects; bad certificate fails. No new bypass. |
| Certificate pinning or Strict | Test the pin file, a mismatched certificate, and TDS 8 support. | Mismatch fails; rotation is documented. |
| Authentication | Run each SQL, integrated, and Entra identity flow on the host, including token renewal. | Same identity and permissions; renewal works. |
| Data correctness | Test rowversion nulls, decimal boundaries, and Date/Time values. | Values match the approved semantics. |
| Consumers and ORM | Run real consumers, plugins, ORM queries, migrations, and factory lookups. | No cast, missing-method, or handler failures. |
| Shared connection strings | Have each provider parse its own configuration. | No unsupported keywords. |
| Transactions | Test commit, rollback, and ambient or distributed transactions. | Same atomicity; no cross-provider transactions. |
| Bulk, TVP, and streaming | Use representative schemas and large payloads. | No truncation or native load failures. |
| Async and cancellation | Test open, execute, cancel, and dispose under load. | No hangs or leaks. |
| Pooling, retry, and failover | Test concurrency, retries, and failover in an approved environment. | No pool exhaustion or duplicate writes. |
| Always Encrypted | Test key providers, rotation, and enclaves. | Correct encryption and decryption. |
| Publish | Launch the published app on each runtime, OS, and RID. | No missing assemblies or native failures. |
| Performance | Compare against the baseline under load. | Within owner-agreed limits. |

## Finding format

```text
Component / target:
Old -> new provider/version:
Category (compile break | binary break | runtime behavior | security default | deprecation | dependency | incompatible design):
Difference (source):
Change applied, or why not:
Caller action / owner / environment:
Expected result:
Status: passed | failed | blocked | not run
```

## Before merge

The caller must accept the behavior differences and finish the applicable checks. Prepare a full-artifact rollback and an agreed rollout plan. Never deploy as part of this skill. See the [wiki: rollout](https://github.com/dotnet/SqlClient/wiki/Migration-Deployment-and-Rollout).
