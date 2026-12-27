# SQL Server health check

A read-only T-SQL script that gives a first picture of a SQL Server instance in twelve result sets:

1. Version, edition, CPU and memory
2. Settings often left at their defaults (max server memory, MAXDOP, cost threshold)
3. Last full and log backup of every database
4. Database options and last clean `CHECKDB`
5. Suspect pages
6. File sizes and growth settings
7. File read and write latency
8. Wait statistics
9. Queries that used the most CPU
10. Missing index suggestions
11. Failed SQL Agent jobs in the last seven days
12. `sysadmin` members and SQL logins without password policy

## Run it

Open [`sql-server-health-check.sql`](sql-server-health-check.sql) in SQL Server Management Studio, read it, and run it.
It only selects from system views and `msdb`; it changes nothing. It needs `VIEW SERVER STATE` and read access to `msdb`,
and is written for SQL Server 2016 and later.

The output can contain database names, login names and query text. Treat it as confidential.

## What to do with the results

The guide explains each section: **[SQL Server health check: 12 things to look at first](https://aksatechs.com/guides/sql-server-health-check)**.

## Who made it

[AksaTechs](https://aksatechs.com) — software development, AI integration and
[SQL Server database administration](https://aksatechs.com/services/dba-experts), Prishtina, Kosovo.

## Licence

MIT. See [LICENSE](LICENSE).
