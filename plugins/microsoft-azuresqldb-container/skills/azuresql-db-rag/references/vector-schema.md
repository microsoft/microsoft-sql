# Vector schema reference

Schema patterns, dimension choices, insert/query mechanics, and metadata
filtering for vector search on the Azure SQL Database container.

## Contents

- [Prerequisites](#prerequisites)
- [Choosing the dimension n](#choosing-the-dimension-n)
- [Table shapes](#table-shapes)
- [Inserting embeddings](#inserting-embeddings)
- [Top-k query patterns](#top-k-query-patterns)
- [Distance metrics](#distance-metrics)
- [Metadata filtering](#metadata-filtering)
- [Seeding a corpus](#seeding-a-corpus)
- [Indexing status](#indexing-status)
- [Troubleshooting](#troubleshooting)

## Prerequisites

`appdb` must already exist on a `master` connection before anything here runs.
The engine does NOT auto-create it. See the canonical start recipe in `SKILL.md`
(Step 1) or the **azuresql-db-container** skill. All commands below connect with
`-d appdb`.

## Choosing the dimension n

`n` is fixed in the column type and must equal the length of the vector your
embedding model returns. Common values:

| Model (example)        | Dimension |
| ---------------------- | --------- |
| nomic-embed-text       | 768       |
| all-MiniLM-L6-v2       | 384       |
| many cloud text models | 1536      |

If you change models, the dimension usually changes; the column type, the
`CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))` literal, and `EMBED_DIM` in code must all move together.

## Table shapes

Minimal:

```sql
CREATE TABLE docs (
  id        INT IDENTITY PRIMARY KEY,
  content   NVARCHAR(MAX) NOT NULL,
  embedding VECTOR(768) NOT NULL
);
```

With metadata for filtered search:

```sql
CREATE TABLE chunks (
  id         INT IDENTITY PRIMARY KEY,
  doc_id     INT          NOT NULL,
  source     NVARCHAR(256) NOT NULL,
  chunk_ix   INT          NOT NULL,
  content    NVARCHAR(MAX) NOT NULL,
  created_at DATETIME2    NOT NULL DEFAULT SYSUTCDATETIME(),
  embedding  VECTOR(768)  NOT NULL
);
CREATE INDEX ix_chunks_source ON chunks (source);  -- ordinary B-tree for the WHERE filter
```

The `VECTOR` column stores the embedding; ordinary columns and indexes handle
metadata filtering.

## Inserting embeddings

The dimension is a literal in the SQL text; the value is bound as a JSON array
string. Passing the dimension as a parameter fails with
`Incorrect syntax near '@P3'`.

T-SQL (generated nonzero vector, for quick checks via sqlcmd):

```sql
DECLARE @embedding NVARCHAR(MAX) =
  N'[1.0,' + REPLICATE(N'0.0,', 766) + N'0.0]';
INSERT INTO docs (content, embedding)
VALUES (N'hello', CAST(@embedding AS VECTOR(768)));
```

Parameterized (application code): bind `content` and the JSON-encoded vector;
interpolate the dimension.

```python
cur.execute(
    f"INSERT INTO docs (content, embedding) VALUES (?, CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR({EMBED_DIM})))",
    content, json.dumps(vec),
)
```

Batch many rows with `cur.executemany(...)` using the same SQL string.

## Top-k query patterns

Executable nearest-neighbor example using a generated nonzero vector:

```sql
DECLARE @query_vector NVARCHAR(MAX) =
  N'[1.0,' + REPLICATE(N'0.0,', 766) + N'0.0]';
SELECT TOP (5) content,
       VECTOR_DISTANCE('cosine', embedding, CAST(@query_vector AS VECTOR(768))) AS distance
FROM docs
ORDER BY distance ASC;
```

Parameterized:

```python
cur.execute(
    f"""SELECT TOP (?) content,
              VECTOR_DISTANCE('cosine', embedding, CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR({EMBED_DIM}))) AS distance
       FROM docs ORDER BY distance ASC""",
    k, json.dumps(qvec),
)
```

This is a full scan: exact and correct, fine for thousands to tens of thousands
of rows.

## Distance metrics

`VECTOR_DISTANCE(metric, a, b)` supports `'cosine'`, `'euclidean'`, and
`'dot'`. For all of them, `ORDER BY distance ASC` returns the closest first.
Cosine is the default choice for normalized text embeddings. Pick one metric and
use it consistently for a given table; mixing metrics across insert and query is
meaningless.

## Metadata filtering

Combine an ordinary `WHERE` with the distance ordering. Filter first, then rank:

```sql
DECLARE @query_vector NVARCHAR(MAX) =
  N'[1.0,' + REPLICATE(N'0.0,', 766) + N'0.0]';
SELECT TOP (5) content,
       VECTOR_DISTANCE('cosine', embedding, CAST(@query_vector AS VECTOR(768))) AS distance
FROM chunks
WHERE source = N'handbook.pdf'
ORDER BY distance ASC;
```

The B-tree index on `source` narrows the candidate set before the vector scan.

## Seeding a corpus

The image does NOT auto-run `/docker-entrypoint-initdb.d/*.sql` (that is a
Postgres/MySQL convention and is not honored here). Seed explicitly AFTER
provisioning `appdb`:

```bash
export MSYS_NO_PATHCONV=1
docker exec -i -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd \
  -S localhost -U sa -C -b -d appdb -i seed.sql
```

For programmatic seeding, loop over your documents in application code calling
`embed()` then the parameterized insert.

## Indexing status

`CREATE VECTOR INDEX` (DiskANN approximate nearest neighbor) works on this image.
The index is visible in `sys.indexes` as `type_desc` `VECTOR`, and is queried
through `vector_search(...)`.

It needs `SET QUOTED_IDENTIFIER ON` (and `SET ANSI_NULLS ON`), which are off by
default in `sqlcmd`. Without
it you get `Msg 1934`, `CREATE VECTOR INDEX failed because the following SET options have
incorrect settings: 'QUOTED_IDENTIFIER'`, followed by a list of indexed views, computed columns,
filtered indexes, query notifications, XML methods and spatial indexes that makes it read like an
index problem.

The setting matters after the build too: with the index in place, `INSERT`,
`DELETE` and an `UPDATE` of the vector column fail with the same `Msg 1934` from a
session that has it off. Run seed and maintenance files with `sqlcmd -I`, or start
them with `SET QUOTED_IDENTIFIER ON;`. Reads, and an `UPDATE` of other columns,
work either way.

Once the index exists, `vector_search(...)` rejects an explicit `TOP_N` with
`Msg 42274`. Use `SELECT TOP (k)` with `ORDER BY s.distance`:

```sql
DECLARE @q vector(768) = (SELECT embedding FROM dbo.docs WHERE id = 42);
SELECT TOP (5) WITH APPROXIMATE t.id, t.content, s.distance
FROM VECTOR_SEARCH(TABLE = dbo.docs AS t, COLUMN = embedding, SIMILAR_TO = @q, METRIC = 'cosine') AS s
ORDER BY s.distance;
```

Full-scan top-k with `ORDER BY VECTOR_DISTANCE(...)` stays exact and stays the
right choice for a small table.

## The rules the index imposes once it exists

| Rule | Detail |
|---|---|
| At least **100 rows with non-null vectors**. 99 is refused, 100 succeeds, and 120 rows with 60 nulls is refused | `Msg 42266` below the minimum |
| A refused attempt leaves the index's name in `sys.indexes` for some tens of seconds (still listed after 20, gone after 40) | In that window a retry fails with `Msg 1913` and a guard on `sys.indexes` skips the statement. Create the index once, after the load |
| `CREATE VECTOR INDEX` has no `IF NOT EXISTS` | A second run fails with `Msg 1913`. Guard it on `sys.indexes`, or `DROP INDEX IF EXISTS name ON table` first to rebuild |
| `TRUNCATE TABLE` is refused while the index exists | `Msg 42232`. Drop the index, truncate, reload 100 rows, recreate |
| `DROP VECTOR INDEX` is not a statement | `Msg 102, Incorrect syntax near 'VECTOR'`. Use `DROP INDEX name ON table` |
| `INSERT`, `UPDATE`, `DELETE` all work with the index in place, from a session with `QUOTED_IDENTIFIER` on | Older index versions made the table read only. With the setting off (plain `sqlcmd`), `INSERT`, `DELETE` and an `UPDATE` of the vector fail with `Msg 1934` |
| Rows whose vector is NULL are not in the index | `VECTOR_SEARCH` does not return them; an exact scan sorts them first unless it filters `WHERE embedding IS NOT NULL` |
| The table needs a primary key clustered index | `CREATE VECTOR INDEX` limitations on Microsoft Learn |
| Vector indexes cannot be partitioned and are not replicated to subscribers | `CREATE VECTOR INDEX` limitations on Microsoft Learn |
| A **security policy and a vector index can share a table** on the public preview image, created in either order | Both orders succeed but the index is not used under the policy (`FORCE_ANN_ONLY` fails with `Msg 8622`). **Documented nowhere.** Azure SQL Database does the same; SQL Server 2025 refuses the pair. Earlier private preview builds refused both orders: `Msg 37579` creating the policy after the index, `Msg 42244` creating the index after the policy |
| A `float32` `vector` column tops out at **1998 dimensions**, so a 3072-dimension model does not fit it (`float16` allows 3996) | `Msg 2717, The size (1999) given to the column 'v' exceeds the maximum allowed (1998)`. Learn states the same ceiling. The dimension cannot be widened later by `ALTER COLUMN`, even on an empty table |

### The security policy conflict, in full

A chunk table is a second copy of the source text, so the row-level security
policy protecting the original table does not reach it. The public preview image
accepts a security policy and a vector index on the chunk table, created in either order,
holds the filter through approximate search, and does not use the vector index under
the policy (`WITH (FORCE_ANN_ONLY)` fails with `Msg 8622`). For a search that uses the index, that leaves
the tenant filter in the retrieval query's `WHERE` clause as the entire boundary,
held up by a test rather than by the engine.

Earlier private preview builds of the container refused the pair in both orders, with these errors:

```text
Msg 37579, Level 16, State 1
The security policy 'p_chunks' cannot reference tables with vector indexes.
Table 'dbo.chunks' has a vector index.

Msg 42244
A vector index cannot be created on tables with security policies.
Table 'dbo.chunks' has security policy 'p_chunks'.
```

**Where the sources are silent:** Microsoft Learn's `CREATE VECTOR INDEX`
limitations list names partitioning, the clustered primary key, replication,
`TRUNCATE TABLE` and data-tier package import, and the `vector` type's limitations
page names constraints, indexes, ledger tables and Always Encrypted. Neither
mentions security policies. What the engine does with the pair is behavior that no page
documents.

Three ways to live with it: keep the tenant filter in the query and test that
removing it changes the row count; drop the vector index on the tenant-scoped
table and take exact search; or split the table, with the indexed vector column on
a policy-free table joined back to a policy-bearing table holding the chunk text
and tenant column.

## Two things that will bite later

**Indexes built on the earlier data structure are deprecated.** They still work in
the current release and will be retired. They cannot be upgraded in place: drop
and recreate is the only path, and dropping disables approximate search on that
table until the new one is built, so it belongs in a maintenance window. The
older structure also made the table read only after index creation and applied
filters only after retrieval, which is why the migration is worth doing rather
than deferring.

**A BACPAC with a vector index imports only with SqlPackage 170.5.96 or later.**
Older builds create the index before loading data, so it is built against an
empty table, hits the 100 row minimum, and the import fails. From 170.5.96 the
import builds the index after the rows are in. With an older build, drop vector
indexes before exporting and recreate them after importing. A DacPac carries no
rows, so publishing one with a vector index to a new database hits the same
minimum: create the index after the data is loaded. This is worth knowing before
someone plans a migration around an export.

## Troubleshooting

| Symptom                               | Cause and fix                                                                 |
| ------------------------------------- | ----------------------------------------------------------------------------- |
| `Incorrect syntax near '@P3'`         | Dimension passed as a bind parameter. Interpolate `n` as a literal.           |
| `Explicit conversion from data type ntext to vector is not allowed (529)` | The JSON vector string was sent as ntext. Wrap the parameter: `CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))`. |
| `Msg 40508` on `USE`                  | `USE` cannot switch databases here. Naming another database returns `Msg 40508`, from a user-database session and from a `master` connection alike, exactly as in Azure SQL Database in the cloud. Always select the target database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd). |
| Cannot connect / `Msg 913` at startup | Engine not ready yet. Use the `-b -l 2` retry loop from Step 1.               |
| Dimension mismatch on insert          | `len(embed(text))` must equal `n` in the column type and the `CAST` literal.  |
| Results look random                   | Query and stored vectors used different models or metrics; align them.        |
