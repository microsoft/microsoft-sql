---
name: azuresql-db-rag
description: "Use when storing embeddings or running similarity search, top-k or RAG on the local Azure SQL Database container with VECTOR(n) and VECTOR_DISTANCE, instead of pgvector, FAISS or a separate vector store."
---

# Local vector search and RAG on the Azure SQL Database container

Store embeddings and run similarity search directly in the Azure SQL Database
engine using the native `VECTOR(n)` type and `VECTOR_DISTANCE`. No separate
vector store needed.

## Identity (read this first)

This targets the **Azure SQL Database engine** running locally in a container,
NOT the SQL Server image. Confirm with:

```sql
SELECT SERVERPROPERTY('EngineEdition');  -- 5
SELECT SERVERPROPERTY('Edition');        -- 'SQL Azure'
```

If you were about to pull `mcr.microsoft.com/mssql/server`, stop: that is the
wrong image. Use the image below instead.

- Image: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`
  (public preview, for development, testing, CI and demos, not production). The
  image is public on Microsoft Container Registry. There is nothing to sign up
  for and no `docker login`.
- The image has native `linux/amd64` and `linux/arm64` variants and the
  container runtime picks the one that matches the host, so do not pass
  `--platform`.
- For the full container lifecycle, readiness, and connection model, see the
  **azuresql-db-container** skill. The minimal facts you need are inlined below.

## The three rules that bite (inlined from the hub)

1. The engine does NOT auto-create databases on connect. You must
   `CREATE DATABASE appdb` on a **master** connection before connecting with
   `Database=appdb`.
2. `USE` cannot switch databases here. Naming another database returns
   `Msg 40508`, from a user-database session and from a `master` connection
   alike, exactly as in Azure SQL Database in the cloud. Always select the target database in
   the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
3. A `master` connection is for provisioning only. Do real work on `appdb`.

Standard connection string. House style spells it `User Id=`/`Password=`/`Database=`;
`Uid=`/`Pwd=` are documented SqlClient synonyms and work too.

The executable ODBC construction appears in Step 4.

## Step 1: start the container and provision appdb (fresh-container safe)

Run this canonical recipe. It picks a free host port,
waits for real readiness with a retry loop, and provisions `appdb`
inside that loop. The `-b -l 2` flags make transient startup errors (like
`Msg 913`) fail the probe so they get retried, not masked.

```bash
# Run in Bash or zsh. Set HOST_PORT explicitly if Python 3 is unavailable.
start_azure_sql() {
  local name image current port id endpoint attempt failures ready last_error
  export MSYS_NO_PATHCONV=1
  if [ -z "${MSSQL_SA_PASSWORD:-}" ]; then
    echo "Set MSSQL_SA_PASSWORD before starting the container." >&2
    return 1
  fi
  export MSSQL_SA_PASSWORD SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
  name=${CONTAINER_NAME:-sqldb}
  image=mcr.microsoft.com/mssql/azure-sql-db-server
  if current=$(docker container inspect --format '{{.Config.Image}}' "$name" 2>/dev/null); then
    case "$current" in
      "$image"|"$image":*|"$image"@*) ;;
      *) echo "Container $name uses $current. Choose a new CONTAINER_NAME." >&2; return 1 ;;
    esac
    docker start "$name" >/dev/null || return 1
  else
    port=${HOST_PORT:-}
    if [ -z "$port" ]; then
      port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])') || return 1
    fi
    id=$(docker create --name "$name" -e ACCEPT_EULA=Y -e MSSQL_SA_PASSWORD \
      -p "127.0.0.1:${port}:1433" "${image}:latest") || return 1
    if ! docker start "$id" >/dev/null; then
      # Only this newly created container belongs to this attempt.
      docker rm "$id" >/dev/null
      echo "Start failed. Check the port or unset HOST_PORT before retrying." >&2
      return 1
    fi
  fi
  endpoint=$(docker port "$name" 1433/tcp) || return 1
  case "$endpoint" in
    127.0.0.1:*) ;;
    *) echo "Check the port mapping for $name before connecting." >&2; return 1 ;;
  esac
  port=${endpoint#127.0.0.1:}
  case "$port" in ''|*[!0-9]*) echo "Expected one loopback port." >&2; return 1 ;; esac
  failures=0
  ready=false
  for ((attempt=1; attempt<=60; attempt++)); do
    if [ "$(docker inspect --format '{{.State.Running}}' "$name")" != true ]; then
      echo "Container $name stopped. Check its logs." >&2
      return 1
    fi
    if last_error=$(docker exec -e SQLCMDPASSWORD "$name" /opt/mssql-tools18/bin/sqlcmd \
        -S localhost -U sa -d master -C -b -l 2 -t 10 \
        -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;" 2>&1); then
      ready=true
      break
    fi
    case "$last_error" in
      *"Login failed"*) failures=$((failures+1)); if [ "$failures" -ge 5 ]; then break; fi ;;
      *) failures=0 ;;
    esac
    sleep 2
  done
  if [ "$ready" != true ]; then
    printf '%s\n' "$last_error" >&2
    return 1
  fi
  export HOST_PORT="$port"
  echo "ready on localhost,$HOST_PORT"
}
start_azure_sql
```

`appdb` now exists. Every step below connects with `-d appdb`.

## Step 2: create the vector schema

The dimension `n` must match your embedding model's output (for example 768 for
`nomic-embed-text`, 1536 for many cloud models). The dimension is a fixed part of
the column type.

```bash
docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -d appdb -Q "
CREATE TABLE docs (
  id        INT IDENTITY PRIMARY KEY,
  content   NVARCHAR(MAX) NOT NULL,
  embedding VECTOR(768) NOT NULL
);"
```

Open [references/vector-schema.md](references/vector-schema.md) when you are choosing a dimension,
or when a search has to filter on metadata as well as rank by distance.

## Step 3: embed text (the one network exception)

RAG needs an embedding model. A **local** embedding model is the one network call
this workflow makes; everything else stays in the container. The default below
uses a local Ollama endpoint. Keep `embed()` pluggable so moving to a cloud
embedding service changes only the endpoint and the dimension `n`, nothing else.

```python
import requests

EMBED_URL = "http://localhost:11434/api/embed"
EMBED_MODEL = "nomic-embed-text"   # 768 dims
EMBED_DIM = 768

def embed(text: str) -> list[float]:
    # Pluggable: swap EMBED_URL/EMBED_MODEL/EMBED_DIM for a cloud endpoint.
    # /api/embed takes "input" and returns "embeddings", a LIST of vectors (one per
    # input), so index [0] for a single string. The older /api/embeddings route took
    # "prompt" and returned a flat "embedding"; it still answers but is superseded.
    r = requests.post(EMBED_URL, json={"model": EMBED_MODEL, "input": text})
    r.raise_for_status()
    return r.json()["embeddings"][0]
```

## Step 4: insert embeddings (dimension is a LITERAL)

Critical: in `CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))`, `n` must be a **literal** baked into the SQL
string. Passing the dimension as a bind parameter fails with
`Incorrect syntax near '@P3'`. Bind the embedding **value** (as a JSON array
string), never the dimension.

```python
import json, os, pyodbc

odbc_password = os.environ["MSSQL_SA_PASSWORD"].replace("}", "}}")
CONN = (f"Driver={{ODBC Driver 18 for SQL Server}};Server=127.0.0.1,{os.environ['HOST_PORT']};"
        f"Database=appdb;Uid=sa;Pwd={{{odbc_password}}};TrustServerCertificate=yes")

def add_doc(cur, content: str):
    vec = embed(content)
    # EMBED_DIM is interpolated into the SQL text; the value is bound.
    cur.execute(
        f"INSERT INTO docs (content, embedding) VALUES (?, CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR({EMBED_DIM})))",
        content, json.dumps(vec),
    )

with pyodbc.connect(CONN) as conn:
    cur = conn.cursor()
    for line in ["Azure SQL supports a native VECTOR type.",
                 "Cosine distance ranks nearest neighbors.",
                 "The engine listens on port 1433."]:
        add_doc(cur, line)
    conn.commit()
```

The ODBC connection string braces the caller-supplied password and doubles
embedded `}` characters so the full value remains one attribute.

## Step 5: top-k similarity search (cosine)

Order by `VECTOR_DISTANCE('cosine', a, b)` ascending: smaller distance is more
similar. The query vector is bound as a value and cast with the literal dimension.

```python
def search(cur, query: str, k: int = 3):
    qvec = embed(query)
    cur.execute(
        f"""
        SELECT TOP (?) content,
               VECTOR_DISTANCE('cosine', embedding, CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR({EMBED_DIM}))) AS distance
        FROM docs
        ORDER BY distance ASC
        """,
        k, json.dumps(qvec),
    )
    return cur.fetchall()

with pyodbc.connect(CONN) as conn:
    for content, distance in search(conn.cursor(), "What port does it use?"):
        print(round(distance, 4), content)
```

For the full RAG loop, glue these retrieved rows into your prompt as context.
That LLM call is separate from this skill.

## Indexing: what works and what stops you

`CREATE VECTOR INDEX` (DiskANN approximate nearest neighbor) **works on this
image.** The index builds, appears in `sys.indexes` with `type_desc` of
`VECTOR`, and `vector_search(...)` returns ranked results against it.

```sql
SET QUOTED_IDENTIFIER ON;   -- required, see below
CREATE VECTOR INDEX vi_docs ON dbo.docs(v) WITH (METRIC = 'cosine', TYPE = 'diskann');
```

**Two things will stop you, and neither error says what is wrong.**

`SET QUOTED_IDENTIFIER ON` is required, and it is off by default in a `sqlcmd`
session. Without it the statement fails with:

```
Msg 1934: CREATE VECTOR INDEX failed because the following SET options have
incorrect settings: 'QUOTED_IDENTIFIER'. Verify that SET options are correct for
use with indexed views and/or indexes on computed columns and/or filtered
indexes and/or query notifications and/or XML data type methods and/or spatial
index operations.
```

Nothing in that message mentions the session setting that actually caused it, and
everything it does mention is irrelevant here.

The same setting governs the table afterwards. With the index in place,
`INSERT`, `DELETE` and an `UPDATE` of the vector column fail with the same
`Msg 1934` from a session that has `QUOTED_IDENTIFIER` off, so a seed or
maintenance file run with plain `sqlcmd` stops working the day the index is
added. Pass `-I` to `sqlcmd` or start the file with `SET QUOTED_IDENTIFIER ON;`.
An application is not affected, because ODBC and the other drivers turn the
setting on, and reads work either way.

Second, `vector_search(...)` no longer accepts an explicit `TOP_N` once the index
is built. Passing it fails with `Msg 42274, Vector search with newer index
version does not support explicit TOP_N parameter`. Use `SELECT TOP (k)` and
`ORDER BY s.distance` instead. The whole query:

```sql
DECLARE @q vector(768) = (SELECT embedding FROM dbo.docs WHERE id = 42);
SELECT TOP (5) WITH APPROXIMATE t.id, t.content, s.distance
FROM VECTOR_SEARCH(TABLE = dbo.docs AS t, COLUMN = embedding, SIMILAR_TO = @q, METRIC = 'cosine') AS s
ORDER BY s.distance;
```

`CREATE VECTOR INDEX` has no `IF NOT EXISTS`, and a second run fails with
`Msg 1913` ("an index or statistics with name ... already exists"). In a script
that is run again, guard it:
`IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.docs') AND name = N'vi_docs') CREATE VECTOR INDEX ...`.

### It needs 100 rows, and NULLs do not count

The boundary is exact:

| Rows with a vector | Result |
|---|---|
| 99 | `Msg 42266` refused |
| 100 | index created |
| 120 rows, 60 of them NULL | `Msg 42266` refused |

```
Msg 42266: Cannot create a vector index. The table contains only 50 rows with
non-null vectors, but at least 100 are required for vector index creation.
```

**This message is good, and worth saying so**, because the other two on this page
are not. It names the rule, the actual count, and the column condition. A reader
who hits it needs nothing else. Note the wording: **rows with non-null vectors**,
not rows. A table of 120 rows where 60 have no embedding yet is refused.

So the index is the last step of a setup script, after the load, never part of
the schema file. And a refused attempt is not free: for some tens of seconds the
refused index's name stays in `sys.indexes` (measured: still listed 20 seconds
later, gone after 40). In that window a second `CREATE VECTOR INDEX` fails with
`Msg 1913`, and a guard on `sys.indexes` skips the statement, so a script that
tried too early, loaded the rows and tried again can end with exit code 0 and no
index. After the build, confirm it: `SELECT name FROM sys.indexes WHERE
object_id = OBJECT_ID(N'dbo.docs') AND type_desc = 'VECTOR';`.

### `TRUNCATE TABLE` is refused while the index exists

```
Msg 42232: TRUNCATE TABLE statement failed because table 'd' has a vector index on it.
```

To empty the table: drop the index, truncate, reload at least 100 rows, recreate
the index. `DELETE FROM` works and is not affected.

**`DROP VECTOR INDEX` is not a statement.** It fails with `Msg 102, Incorrect
syntax near 'VECTOR'`. Use `DROP INDEX vi_name ON dbo.table`.

`INSERT`, `UPDATE` and `DELETE` all work with the index in place, from a session
that has `QUOTED_IDENTIFIER` on (see above). Older
vector indexes made the table read only; this image does not, and Microsoft Learn
describes the same full DML support for latest-version indexes.

Rows whose vector is NULL are not in the index, and `VECTOR_SEARCH` does not
return them. An exact scan does: `VECTOR_DISTANCE` of a NULL is NULL, and NULLs
sort first, so with a nullable vector column add `WHERE embedding IS NOT NULL`.

### The index and a security policy on one table

This is the expensive one for RAG, and it is not on any Microsoft Learn
limitations list. The public preview image accepts the pair in **both** orders:

| Order | Statement | Result |
|---|---|---|
| Index first | `CREATE SECURITY POLICY ... ADD FILTER PREDICATE ... ON dbo.chunks` | accepted |
| Policy first | `CREATE VECTOR INDEX ... ON dbo.chunks(emb)` | accepted |

Both orders succeed, and the filter
predicate holds through
`TOP (n) WITH APPROXIMATE`. What changes instead is the plan: under the policy the search no longer
uses the vector index, and `WITH (FORCE_ANN_ONLY)` fails with `Msg 8622`, while the same tenant test
as a `WHERE` clause on a table without a policy can use it: there the hint succeeds and the plan
has a `Vector Index Seek`. Azure SQL Database
behaves the same way, and SQL Server 2025 refuses the pair. So the result
depends on the engine you run, and no outcome is documented.

**The documentation is
silent rather than wrong.** The `CREATE VECTOR INDEX` limitations list names
partitioning, the clustered primary key, replication, `TRUNCATE TABLE` and
data-tier package import, and the `vector` type's limitations page names
constraints, indexes, ledger tables and Always Encrypted. Neither mentions
security policies.

Earlier private preview builds of the container refused the pair in both orders, with `Msg 37579` for the
policy after the index and `Msg 42244` for the index after the policy. A script or test written to
expect those errors no longer sees them on the public preview image.

Why it matters for retrieval: a chunk table is a **second copy** of the source
text, so the row-level security policy that protects the original table does not
reach it. On an indexed chunk table a policy is accepted but the search stops
using the index, so the tenant filter in the retrieval query's `WHERE`
clause is the boundary to rely on. That boundary is held up by a test rather than by the engine, so
write the test: run the retrieval with the filter and without it and require
different row counts.

Three ways to live with it, cheapest first:

1. Keep the tenant filter in the query and wrap the test above around it. That
   test is security code now.
2. Drop the vector index on the tenant-scoped table and put the policy on it. Exact search over
   `VECTOR_DISTANCE` still works.
3. Split the table: the vector column and its index on a table with no policy,
   the chunk text and tenant column on a policy-bearing table joined back.

If you are prototyping locally for the cloud, the two coexist on Azure SQL Database as
they do on the public preview image, so the isolation control can be rehearsed in the
container beside the index it will meet in production. The container matches
the cloud, including the cost: under the policy the search no longer uses the index.

### The dimension ceiling decides the embedding model, before any of this

A `vector(n)` column tops out at **1998 dimensions** at the default `float32`, which
Microsoft Learn states and the engine enforces: `vector(1999)` is refused with `Msg 2717,
The size (1999) given to the column 'v' exceeds the maximum allowed (1998)`. A
3072-dimension model does not fit a `float32` column and no index setting changes that.
Learn lists half-precision `float16` (up to 3996 dimensions) as generally available on
Azure SQL Database with no preview setting; it is preview, behind `PREVIEW_FEATURES`, on
SQL Server 2025; check `vector(3072, float16)` on this container before relying on it.
The dimension also cannot be widened later: `ALTER COLUMN` cannot change it even on
an empty table, so the fix is a second column and a re-embed. Pick the dimension
budget before the schema.

Full-scan top-k with `ORDER BY VECTOR_DISTANCE(...)` is still exact and still
correct, and it remains the right choice for small tables. The index is the
choice once the table is large enough for a full scan to hurt.

## Validation rules

- `SERVERPROPERTY('EngineEdition')` returns `5`. If not, you are on the wrong
  image.
- `appdb` exists before any vector script connects (Step 1 guarantees this).
- The dimension in `VECTOR(n)` and `CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))` is a literal integer,
  identical to `len(embed(text))`.
- Smaller cosine distance means more similar; results are `ORDER BY distance ASC`.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`sqlcmd`**: go-sqlcmd 1.10.0

Verify the installed commands before changing resources:

```bash
sqlcmd --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Insert a known vector fixture and require the expected nearest-neighbor ordering and tenant-filtered rows.
- **Cleanup verification:** Delete the fixture rows, vector index, and test table or drop the disposable database after verification.
- Report success only after both observations pass.

## Do not

- Do not use `mcr.microsoft.com/mssql/server`; that is the SQL Server image,
  not this engine.
- Do not pass the vector dimension as a bind parameter; it fails with
  `Incorrect syntax near '@P3'`. Interpolate it as a literal.
- Do not use `USE appdb` to switch databases; every session that is not already
  in `appdb` rejects it with `Msg 40508`, a `master` connection included,
  exactly as in Azure SQL Database in the cloud. Select the target
  database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
- Do not run `CREATE VECTOR INDEX` without `SET QUOTED_IDENTIFIER ON`; it fails with `Msg 1934`,
  which names `'QUOTED_IDENTIFIER'` inside a long list of index features and reads like an index problem.
- Do not expect a vector index to serve a query on a table that has a security policy.
  The public preview image accepts the two on one table, in either order,
  but stops using the index under the policy, as Azure SQL Database does. Neither is documented. If the chunk table
  needs per-tenant filtering, decide that before you decide to index it.
- Do not declare `VECTOR(3072)` at the default `float32`. The ceiling is 1998 (`Msg 2717` above
  it) and the dimension cannot be widened later, so decide at embedding time: a shorter output, or
  `float16` where the target accepts it.
- Do not expect `/docker-entrypoint-initdb.d/*.sql` to auto-run; seed by running
  `sqlcmd -d appdb -i seed.sql` after provisioning appdb.
- Do not add `--platform` or a registry sign-in before `docker run`; the image
  is public and the runtime selects the native image for the host.

## References

- [references/vector-schema.md](references/vector-schema.md): table shapes, how to choose the dimension n, insert and top-k query mechanics, distance metrics, metadata filtering, corpus seeding, indexing status, and troubleshooting. Read it when designing the vector schema or a query beyond the basic top-k shown above.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [VECTOR data type (T-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/data-types/vector-data-type): VECTOR(n) syntax, limits, and driver support.
- [VECTOR_DISTANCE (T-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/functions/vector-distance-transact-sql): cosine, euclidean, and dot distance with examples.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
