#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
#
# verify.sh - reusable harness that proves a container is the real Azure SQL
# Database engine (EngineEdition=5 / Edition='SQL Azure') and is usable.
#
# Steps:
#   1. Let Docker allocate a loopback port unless HOST_PORT is set.
#   2. Pass no --platform: the runtime selects the native amd64 or arm64 image.
#   3. docker create and start the engine image (FAIL CLOSED on the SQL Server image).
#   4. Wait-until-ready with the sqlcmd -C -b -l 2 retry loop.
#   5. Assert EngineEdition=5 AND Edition='SQL Azure' (non-zero exit otherwise).
#   6. CREATE DATABASE appdb.
#   7. Print "VERIFY OK on localhost,<port>".
#   8. Tear down with docker rm -f, unless --keep is passed.
#
set -euo pipefail
export MSYS_NO_PATHCONV=1 MSSQL_SA_PASSWORD

# ----------------------------------------------------------------------------
# Config (override via env)
# ----------------------------------------------------------------------------
IMAGE="${IMAGE:-mcr.microsoft.com/mssql/azure-sql-db-server:latest}"
export SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD to a private password}"
CONTAINER="${CONTAINER:-sqldb-verify-$$}"
SQLCMD="/opt/mssql-tools18/bin/sqlcmd"

KEEP=0
for arg in "$@"; do
  case "$arg" in
    --keep) KEEP=1 ;;
    *) echo "ERROR: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

# ----------------------------------------------------------------------------
# FAIL CLOSED: the SQL Server image is NOT the Azure SQL Database engine.
# ----------------------------------------------------------------------------
case "$IMAGE" in
  *mcr.microsoft.com/mssql/server*)
    echo "ERROR: '$IMAGE' is the SQL Server image, NOT the Azure SQL Database engine." >&2
    echo "       Use mcr.microsoft.com/mssql/azure-sql-db-server:latest" >&2
    echo "       (returns EngineEdition=5 / Edition='SQL Azure'). Aborting." >&2
    exit 1
    ;;
esac

# ----------------------------------------------------------------------------
# 1. Let Docker allocate a loopback port unless HOST_PORT is set.
# ----------------------------------------------------------------------------
HOST_PORT=${HOST_PORT:-}

# ----------------------------------------------------------------------------
# 2. No --platform by default: the image has native linux/amd64 and
#    linux/arm64 variants and the runtime selects the one for the host.
#    Set PLATFORM=linux/amd64 only to run the x64 image under emulation.
# ----------------------------------------------------------------------------
PLATFORM_ARGS=()
if [ -n "${PLATFORM:-}" ]; then
  PLATFORM_ARGS=(--platform "$PLATFORM")
  echo "==> PLATFORM set: adding ${PLATFORM_ARGS[*]}"
fi

# ----------------------------------------------------------------------------
# 3. docker create and start the engine image.
# ----------------------------------------------------------------------------
cleanup() {
  if [ "$?" -eq 0 ] && [ "$KEEP" -eq 1 ]; then
    echo "==> --keep set: leaving container '$CONTAINER' running on localhost,$HOST_PORT"
  else
    docker rm -f "$owned_id" >/dev/null 2>&1 || true
  fi
}

echo "==> Starting engine: $IMAGE"
owned_id=$(docker create --name "$CONTAINER" ${PLATFORM_ARGS[@]+"${PLATFORM_ARGS[@]}"} \
  -e "ACCEPT_EULA=Y" \
  -e MSSQL_SA_PASSWORD -e SQLCMDPASSWORD \
  -p "127.0.0.1:$HOST_PORT:1433" \
  "$IMAGE")
trap cleanup EXIT
docker start "$owned_id" >/dev/null
endpoint=$(docker port "$owned_id" 1433/tcp)
HOST_PORT=${endpoint##*:}

# ----------------------------------------------------------------------------
# 4. Wait-until-ready with the sqlcmd -C -b -l 2 retry loop.
#    -b: a SQL error sets the exit code, so transient startup errors (Msg 913)
#        are retried, not masked. -l 2: short login timeout per attempt.
# ----------------------------------------------------------------------------
echo "==> Waiting for the engine to become ready..."
ATTEMPTS=0
MAX_ATTEMPTS=60
until docker exec "$owned_id" "$SQLCMD" -S localhost -U sa -C -b -l 2 \
  -Q "SELECT 1;" >/dev/null 2>&1; do
  ATTEMPTS=$((ATTEMPTS + 1))
  if [ "$ATTEMPTS" -ge "$MAX_ATTEMPTS" ]; then
    echo "ERROR: engine did not become ready after $MAX_ATTEMPTS attempts." >&2
    docker logs "$owned_id" 2>&1 | tail -n 20 >&2 || true
    exit 1
  fi
  sleep 2
done
echo "==> Engine is accepting connections"

# ----------------------------------------------------------------------------
# 5. Assert EngineEdition=5 AND Edition='SQL Azure'.
# ----------------------------------------------------------------------------
echo "==> Verifying engine identity"
ENGINE_EDITION="$(docker exec "$owned_id" "$SQLCMD" -S localhost -U sa -C -b -l 2 \
  -h -1 -W -Q "SET NOCOUNT ON; SELECT CAST(SERVERPROPERTY('EngineEdition') AS INT);" | tr -d '[:space:]')"
EDITION="$(docker exec "$owned_id" "$SQLCMD" -S localhost -U sa -C -b -l 2 \
  -h -1 -W -Q "SET NOCOUNT ON; SELECT CONVERT(VARCHAR(128), SERVERPROPERTY('Edition'));" | sed 's/[[:space:]]*$//')"

echo "    EngineEdition = $ENGINE_EDITION"
echo "    Edition       = $EDITION"

if [ "$ENGINE_EDITION" != "5" ] || [ "$EDITION" != "SQL Azure" ]; then
  echo "ERROR: not the Azure SQL Database engine." >&2
  echo "       Expected EngineEdition=5 and Edition='SQL Azure'." >&2
  echo "       Got EngineEdition='$ENGINE_EDITION', Edition='$EDITION'." >&2
  exit 1
fi

# ----------------------------------------------------------------------------
# 6. CREATE DATABASE appdb (on the master connection; the engine does not
#    auto-create databases).
# ----------------------------------------------------------------------------
echo "==> Provisioning database 'appdb'"
docker exec "$owned_id" "$SQLCMD" -S localhost -U sa -C -b -l 2 \
  -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;" >/dev/null

# ----------------------------------------------------------------------------
# 7. Done.
# ----------------------------------------------------------------------------
echo "VERIFY OK on localhost,$HOST_PORT"
