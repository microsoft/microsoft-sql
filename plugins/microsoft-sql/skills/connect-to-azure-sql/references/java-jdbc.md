# Java: distinguish a missing credential library from a rejected login

If SQL password login worked before enabling Entra, keep the target fixed. A
`NoClassDefFoundError` naming `com.azure.identity` is evidence about the running JVM's
classpath, not the database user's permissions. Don't widen a grant or switch to a
nonexistent JAR suffix matching the JDK number.

Compare the **deployed** JVM, JDBC artifact and runtime dependencies. A dependency tree
from the build alone misses a thin JAR shipped without its runtime libraries. Check the
selected JDBC release's POM for the optional dependencies of the chosen auth mode. Once
the class loads, verify the expected database and principal through that same data source.

[JDBC runtime support](https://learn.microsoft.com/sql/connect/jdbc/microsoft-jdbc-driver-for-sql-server-support-matrix) ·
[Dependencies by feature](https://learn.microsoft.com/sql/connect/jdbc/feature-dependencies-of-microsoft-jdbc-driver-for-sql-server)
