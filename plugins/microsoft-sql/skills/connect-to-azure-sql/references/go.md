# Go: don't turn pool construction into a readiness signal

`sql.Open` can return a `*sql.DB` with no error while the endpoint is unreachable. If
startup appears healthy and the first request fails, inspect what the readiness check
actually did before tuning the pool. Use `PingContext` with a deadline on the **existing
application pool**. Opening a separate pool for the check can exercise another DSN or
credential and doubles the pool count.

A ping cannot detect a valid login to the wrong catalog. Through the same pool, query
`DB_NAME()` and `USER_NAME()` and compare with deployment expectations. Keep the pool
for the process lifetime; close result rows per operation, not the pool per request.

[Azure SQL Go driver and authentication](https://learn.microsoft.com/sql/connect/golang/azure-sql) ·
[Go pool lifecycle](https://go.dev/doc/database/manage-connections)
