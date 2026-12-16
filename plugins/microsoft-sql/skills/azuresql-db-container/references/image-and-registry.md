# Image and registry (single source of truth)

This is the canonical source for the image name and how to get it. Other skills
link here instead of repeating the details.

## The image

```
mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

- This is the **Azure SQL Database engine** (public preview), EngineEdition 5,
  Edition `'SQL Azure'`.
- It is public on Microsoft Container Registry. There is nothing to sign up for,
  and no registry account, `docker login` or pull secret is needed, on a
  workstation or in CI.
- It has native `linux/amd64` and `linux/arm64` variants. The container runtime
  selects the one that matches the host.
- `latest` is the only tag the product documentation names.
- It is free for local development and testing. It is meant for development,
  testing, CI and demos, not production.

## This is NOT the SQL Server image

Do not substitute `mcr.microsoft.com/mssql/server`. That is SQL Server and reports a different EngineEdition. If a task pulled the SQL Server image,
stop and switch to the image above. Both names start with `mcr.microsoft.com/mssql/`, so
read the repository name, not the registry: `azure-sql-db-server` is this engine and
`server` is SQL Server.

## No sign-in

Pull the image directly. No login comes first:

```bash
docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

Podman:

```bash
podman pull mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

A pull that fails is a network, proxy or registry-mirror problem, not a
credentials problem. Do not add a `docker login` step or registry secrets to fix
it. A script or CI workflow written for an earlier private preview may still
carry a registry sign-in and another image name: delete the sign-in and use the
image above.

## Platform

- On x64 and on ARM64 hosts (Apple silicon, Windows on Arm, ARM64 Linux), run the
  image without `--platform`. Do not force `--platform linux/amd64` on an ARM64
  host unless you need the x64 image under emulation.
- The reason to need it today: on ARM64 the native image does not yet have
  full-text search, PolyBase (Parquet through `OPENROWSET`, `CREATE EXTERNAL TABLE`
  and `CREATE EXTERNAL TABLE AS SELECT`) or extensibility runtimes. They are x64
  only for now. To use one of them on an ARM64 host, pass
  `--platform linux/amd64` (Compose: `platform: linux/amd64`) and accept the
  speed of emulation.

## Get or refresh the latest image

`:latest` is a moving tag, but Docker's default pull
policy for `docker run` is `missing`: once a `:latest` is on disk, `docker run` **reuses the cached copy** and
never re-checks the registry. So after your first pull you keep running that build until you pull again, which
means you can silently miss engine fixes. Pull explicitly to refresh:

```bash
docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

`docker pull` re-fetches `:latest` and updates the local image if the registry has a newer build (the image ID
changes); if you are already current it is a no-op. Prefer an explicit pull over `docker run --pull always`,
which would re-check the registry on every start and break the offline-development flow after the first pull.
For compose, `docker compose pull` (or `pull_policy: always` on the service) does the same.

To see which build is on disk, for example for a bug report, read the image's version label:

```bash
docker image inspect -f '{{index .Config.Labels "com.microsoft.version"}}' \
  mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

## Do not

- Do not use `mcr.microsoft.com/mssql/server`.
- Do not add a sign-up step, a registry sign-in or pull secrets for this image.
- Do not add `--platform linux/amd64` by default.
- Do not hardcode the image name in many places; reference this file.
