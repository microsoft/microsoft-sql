# Run the container

How to start the engine with Docker, Podman, another runtime, or compose,
including free-port selection, resources, and volumes. The image name lives
in `image-and-registry.md`. The readiness loop lives in `wait-until-ready.md`.

## Contents

- Canonical Docker recipe
- No platform flag
- Free-port selection
- Resources
- Podman and other runtimes
- Docker compose (named volume + healthcheck)
- Volumes and persistence
- Do not

## Canonical Docker recipe

Reuse a matching container and its published port. If another engine owns the name, choose a new name and run both side by side. For an engine transition, migrate the application schema and data to the new database, verify the rows and application connection, then switch the connection string.

```bash
# Run in Bash with the password exported for this container.
(
set -eu
: "${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}"
export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
name=${CONTAINER_NAME:-sqldb}
image=mcr.microsoft.com/mssql/azure-sql-db-server
if current=$(docker container inspect --format '{{.Config.Image}}' "$name" 2>/dev/null); then
  case "$current" in
    "$image"|"$image":*|"$image"@*) ;;
    *) echo "Container $name uses $current. Choose a new CONTAINER_NAME." >&2; exit 1 ;;
  esac
  docker start "$name" >/dev/null
else
  docker run -d --name "$name" -e ACCEPT_EULA=Y -e MSSQL_SA_PASSWORD \
    -p 127.0.0.1::1433 "$image:latest" >/dev/null
fi
endpoint=$(docker port "$name" 1433/tcp)
case "$endpoint" in
  127.0.0.1:*) ;;
  *) echo "Inspect the existing port mapping for $name before connecting: $endpoint" >&2; exit 1 ;;
esac
for ((attempt=1; attempt<=60; attempt++)); do
  if docker exec -e SQLCMDPASSWORD "$name" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -l 2 \
    -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"; then
    echo "ready on localhost,${endpoint##*:}"
    exit 0
  fi
  sleep 2
done
echo "Readiness timed out. Inspect docker logs for $name and check the existing credentials." >&2
exit 1
)
```

The engine always listens on `1433` inside the container; only the host port
varies. The image is public, so nothing has to sign in before `docker run`.

## No platform flag

The image has native `linux/amd64` and `linux/arm64` variants, and the runtime
picks the one that matches the host. Run it without `--platform` on x64 and on
ARM64 (Apple silicon, Windows on Arm, ARM64 Linux). Do not force
`--platform linux/amd64` on an ARM64 host unless you need the x64 image under
emulation: that is only worth it for a feature the ARM64 image does not have yet
(full-text search, PolyBase Parquet, extensibility runtimes; see
`image-and-registry.md`).

## Free-port selection

`1433` is often already taken. The `while lsof ...` loop walks upward (1434,
1435, ...) until it finds a free port and stores it in `HOST_PORT`. Use
`localhost,$HOST_PORT` in client connections.

## Resources

The engine needs at least 2 GB of memory to start. Give the container runtime
at least two CPU cores, 4 GB of memory and 10 GB of free disk. To cap the
container the way the product quickstart does, add `--memory 2g --cpus 2` to
`docker run`; raise both for larger data or heavier queries.

## Podman and other runtimes

Podman uses the same arguments and needs no sign-in. On macOS and Windows, run
`podman machine start` first.

```bash
podman run -d --name sqldb -e "ACCEPT_EULA=Y" \
  -e MSSQL_SA_PASSWORD -p "127.0.0.1:${HOST_PORT:-1433}:1433" \
  mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

Then provision and wait exactly as
in `wait-until-ready.md` (use `podman exec` in place of `docker exec`).

The same arguments also work with WSL containers (`wslc run`, from PowerShell on
the Windows host), Apple's `container` tool on Apple silicon (`container run`),
and other OCI runtimes such as containerd with `nerdctl` or Rancher Desktop.

## Docker compose (named volume + healthcheck)

```yaml
services:
  sqldb:
    image: mcr.microsoft.com/mssql/azure-sql-db-server:latest
    environment:
      ACCEPT_EULA: "Y"
      MSSQL_SA_PASSWORD: "${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}"
      SQLCMDPASSWORD: "${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}"
    ports:
      - "127.0.0.1:${HOST_PORT:-1433}:1433"
    volumes:
      - sqldb-data:/var/opt/mssql
    healthcheck:
      test: ["CMD", "/opt/mssql-tools18/bin/sqlcmd", "-S", "localhost", "-U", "sa",
             "-C", "-b", "-l", "2", "-Q", "SELECT 1"]
      interval: 10s
      timeout: 5s
      retries: 12
      start_period: 20s
volumes:
  sqldb-data:
```

Compose does not provision `appdb` for you. After the service is healthy, create
the database and seed it:

```bash
docker compose exec sqldb /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"
docker compose exec -T sqldb /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -d appdb -i /path/in/container/seed.sql
```

## Volumes and persistence

- Mount a named volume at `/var/opt/mssql` to persist databases across
  `docker rm`. Without it, data is lost when the container is removed.
- To reset to a clean slate, remove the volume: `docker volume rm sqldb-data`.

## Do not

- Do not use `mcr.microsoft.com/mssql/server`.
- Do not add `--platform`; the runtime selects the native image for the host.
- Do not add a registry sign-in before `docker run`; the image is public.
- Do not assume `appdb` exists after `docker run`; provision it (see
  `connection-model.md`).
- Do not rely on a seed directory; the image does not auto-run init SQL.
