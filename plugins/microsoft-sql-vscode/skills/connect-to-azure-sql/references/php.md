# PHP: CLI success doesn't establish web-worker configuration

When `sqlsrv_connect` works in a CLI job but `new PDO('sqlsrv:…')` in PHP-FPM says
“could not find driver”, two things changed: the PHP runtime **and** the extension.
In the failing worker, inspect `PHP_SAPI`, `extension_loaded('pdo_sqlsrv')` and, if PDO
is present, `PDO::getAvailableDrivers()`. Compare with the CLI locally; don't expose a
public `phpinfo()` endpoint or dump environment variables.

Missing `sqlsrv` in PDO's driver list is a client-loading problem: check the worker's
INI files and loaded extensions, not the SQL user's grants. Once loaded, run a bound
read on the worker's actual connection; a successful CLI query still doesn't identify
the web application's database principal.

[Load the PHP extensions](https://learn.microsoft.com/sql/connect/php/loading-the-php-sql-driver) ·
[PHP connections to Azure SQL](https://learn.microsoft.com/sql/connect/php/connecting-to-microsoft-azure-sql-database)
