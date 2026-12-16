---
name: schema-design-guidance
description: "Use when the user asks to design or review tables or a proposed schema: keys, constraints, normalization, computed columns, full-text, DDL validation. For heaps or disabled indexes, use `table-health-check`."
user-invocable: true
---

# Schema Design Guidance

Use this skill when the user asks about schema design patterns, computed columns, full-text indexes, indexed columns, or row counts.

## Required tools

- A SQL query tool connected to the target server and database. Prefer, in order: the SQL Tools MCP server that ships with the `microsoft-sql-admin` plugin (`mssql_list_database_connections`, `mssql_connect_database`, then `mssql_execute_query`); any other SQL tool the agent host provides for running T-SQL and reading result sets; [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility) from a terminal. It is used to run catalog queries and validate generated DDL, and to execute DDL only when the user orders the task. If the SQL Tools MCP server is not connected or lists no connections, follow the `sql-tools-mcp-setup` skill, which asks before installing or configuring anything. If no SQL tool can be made available, give the user the T-SQL to run and ask for the results.

## Validating DDL

Validate generated DDL without executing it by sending the `SET` statements and the script in **one** request, each `SET` in its own batch:

```sql
SET NOEXEC ON;
GO
<DDL script>
GO
SET NOEXEC OFF;
GO
```

`SET NOEXEC ON` compiles each batch and executes nothing (use `SET PARSEONLY ON` / `OFF` for a syntax-only check). A clean pass shows that the script parses, that its data types exist, and that its queries name columns that exist on tables that exist. It does **not** show that the DDL would succeed: `NOEXEC` reports nothing for `ALTER TABLE` on a missing table, `ALTER COLUMN` or `CREATE INDEX` on a missing column, a column or table that already exists, a foreign key to a missing table, or rows that break a new constraint. Check those against the catalog and the data (see Checking a Schema Change Against What Exists). Nothing was executed, so a query that reads a column an earlier batch of the script would add reports an invalid column name. **Never** send the script in a separate request on the assumption that `NOEXEC` is still on: if the tool does not keep the session, the DDL would execute.

## Checking a Schema Change Against What Exists

To say whether an `ALTER` script would run on tables that already hold rows, check each statement against the catalog and the data, in script order (a later step can depend on what an earlier one creates). First read, for every column the script touches, its declared type, length, precision and nullability, and the indexes and constraints that use it. `sys.columns.max_length` is in **bytes**: an `nvarchar(120)` column shows 240, so a change to `nvarchar(200)` makes it longer, not shorter. Compare lengths in characters (`COLUMNPROPERTY(object_id, name, 'CharMaxLen')` or `INFORMATION_SCHEMA.COLUMNS.CHARACTER_MAXIMUM_LENGTH`); `-1` means `max`. The engine refuses:

- **Foreign key**: the referenced columns are not a primary key, a unique constraint or a unique index (an ordinary index is not enough); the column differs from the referenced column in data type or length (`int` to `bigint` is refused); or a row has no parent, unless the key is added `WITH NOCHECK`. A `NULL` in the referencing column is not checked.
- **Primary key, unique constraint, unique index**: a value repeats, or a primary key column allows `NULL`. Two `NULL`s repeat; a filtered unique index (`WHERE <column> IS NOT NULL`) leaves them out.
- **`NOT NULL`**: `ALTER COLUMN ... NOT NULL` when a row holds `NULL`; `ADD <column> ... NOT NULL` with no default when the table has rows.
- **`ALTER COLUMN` dependencies**: changing `NULL` to `NOT NULL` can fail with Msg 4922 when an index uses the column as a key or included column, even when no rows contain `NULL`. Script the dependent indexes and plan their removal and recreation with the change. Check both sides of foreign keys, even disabled keys. They can block widening a `varchar` or `nvarchar` column even when an index alone permits it. Indexes (including included columns), primary keys and unique constraints can block changes to type, precision or scale, and length reductions. Check `CHECK` and `DEFAULT` constraints for data type changes. Length or precision reductions alone can succeed if the values fit. Test against representative data before deployment.
- **`DROP COLUMN`**: a default constraint, a check constraint or an index uses the column.
- **Index key**: a `varchar(max)`, `nvarchar(max)` or `varbinary(max)` column. The same column is accepted in `INCLUDE`.
- **Check constraint**: an existing row breaks it, unless it is added `WITH NOCHECK`.

A foreign key or check constraint added `WITH NOCHECK` is not trusted (`is_not_trusted = 1` in `sys.foreign_keys` / `sys.check_constraints`) until `ALTER TABLE ... WITH CHECK CHECK CONSTRAINT` succeeds, which needs every row to comply.

## Computed Columns

If the user asks for **non-persisted** computed columns, do NOT include `PERSISTED` in the DDL statement.

## Finding Full-Text Indexes

The column `is_full_text_enabled` is on `sys.databases` (not `sys.tables`) and indicates full text is enabled on the database. To find tables with full-text indexes:

```sql
SELECT
    t.name AS TableName,
    s.name AS SchemaName
FROM sys.tables t
INNER JOIN sys.schemas s ON t.schema_id = s.schema_id
WHERE t.object_id IN (
    SELECT object_id FROM sys.fulltext_indexes
)
OPTION (MAXDOP 1);
```

## Searching for Indexed Columns

Use `sys.index_columns`, not `sys.columns`:

```sql
SELECT
    SCHEMA_NAME(t.schema_id) AS SchemaName,
    t.name AS TableName,
    ind.name AS IndexName,
    col.name AS ColumnName,
    ind.type_desc AS IndexType,
    ind.is_unique AS IsUnique,
    ind.is_primary_key AS IsPrimaryKey,
    ind.is_unique_constraint AS IsUniqueConstraint,
    ic.is_included_column AS IsIncludedColumn,
    ic.key_ordinal AS KeyOrdinal
FROM sys.indexes ind
INNER JOIN sys.index_columns ic ON ind.object_id = ic.object_id AND ind.index_id = ic.index_id
INNER JOIN sys.columns col ON ic.object_id = col.object_id AND ic.column_id = col.column_id
INNER JOIN sys.tables t ON ind.object_id = t.object_id
ORDER BY SchemaName, TableName, IndexName, ind.index_id, ic.is_included_column, ic.key_ordinal
OPTION (MAXDOP 1);
```

Only if no records are found with the above query, look up the objects and columns the user referred to by name:

```sql
SELECT
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS ObjectName,
    o.type_desc AS ObjectType,
    c.name AS ColumnName,
    TYPE_NAME(c.user_type_id) AS DataType
FROM sys.objects AS o
INNER JOIN sys.columns AS c ON c.object_id = o.object_id
WHERE o.is_ms_shipped = 0
  AND (o.name LIKE N'%<name>%' OR c.name LIKE N'%<name>%')  -- agent substitutes the search term
ORDER BY SchemaName, ObjectName, c.column_id
OPTION (MAXDOP 1);
```

## Row Counting

**IMPORTANT:**
- Always check that the table exists before counting rows.
- **DO NOT** use `RowCount` as an alias — it's a reserved keyword.
- Use `TotalRows` instead.

```sql
-- Good: Row count for all tables (default TOP 10)
SELECT TOP 10
    SCHEMA_NAME(t.schema_id) AS SchemaName,
    t.name AS TableName,
    SUM(p.rows) AS TotalRows
FROM sys.tables AS t
JOIN sys.partitions AS p ON t.object_id = p.object_id
WHERE p.index_id IN (0, 1)
GROUP BY t.schema_id, t.name
ORDER BY TotalRows DESC
OPTION (MAXDOP 1);
```

- Use `sys.tables` + `sys.partitions`, NOT `INFORMATION_SCHEMA`.
- Default to TOP 10 unless the user specifies otherwise.

## Behavioral Guidance

### "How do I..." Questions
If the user asks **how** to do something, educate them — do NOT execute the task. Match the level of generality to the question.

### Task Execution
If the user **orders** task completion, execute it on their behalf.

### Database Object Characteristics
If the user asks about characteristics of database objects, first check if the objects exist before querying them.

### Schema Alteration
When creating ALTER scripts:
1. Find the correct schema for objects (users often omit it)
2. Preserve existing constraints unless asked to modify them
3. Understand dependent object relationships
4. Validate as described in Validating DDL — do it automatically, don't ask
