/*
  SQL Server health check - a first look in twelve result sets.
  By AksaTechs - https://aksatechs.com/guides/sql-server-health-check

  Read-only: it only runs SELECT statements against system views and msdb.
  It changes no setting and no data. Needs VIEW SERVER STATE and read access to msdb
  (sysadmin sees everything). Written for SQL Server 2016 and later.

  Free to use and share. Provided as is, without warranty. Read it before you run it,
  and run it when the server is not under unusual load.
*/
SET NOCOUNT ON;
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

-- 1. Version and edition
SELECT '1. Version' AS section,
       SERVERPROPERTY('ProductVersion') AS version,
       SERVERPROPERTY('ProductLevel')   AS level,
       SERVERPROPERTY('Edition')        AS edition,
       (SELECT sqlserver_start_time FROM sys.dm_os_sys_info) AS running_since,
       (SELECT cpu_count FROM sys.dm_os_sys_info) AS logical_cpus,
       (SELECT physical_memory_kb / 1024 FROM sys.dm_os_sys_info) AS server_memory_mb;

-- 2. Settings that are often left at their defaults
SELECT '2. Settings' AS section, name, value_in_use
FROM sys.configurations
WHERE name IN ('max server memory (MB)', 'max degree of parallelism', 'cost threshold for parallelism',
               'optimize for ad hoc workloads', 'backup compression default', 'xp_cmdshell',
               'remote admin connections')
ORDER BY name;

-- 3. Backups: the newest full and log backup of every database
SELECT '3. Backups' AS section, d.name AS database_name, d.recovery_model_desc AS recovery_model,
       MAX(CASE WHEN b.type = 'D' THEN b.backup_finish_date END) AS last_full,
       MAX(CASE WHEN b.type = 'L' THEN b.backup_finish_date END) AS last_log
FROM sys.databases d
LEFT JOIN msdb.dbo.backupset b ON b.database_name = d.name
WHERE d.name <> 'tempdb'
GROUP BY d.name, d.recovery_model_desc
ORDER BY d.name;

-- 4. Database options and the last clean integrity check (NULL: unknown on this version)
SELECT '4. Databases' AS section, name AS database_name, state_desc, compatibility_level,
       page_verify_option_desc AS page_verify, is_auto_close_on, is_auto_shrink_on,
       is_query_store_on, DATABASEPROPERTYEX(name, 'LastGoodCheckDbTime') AS last_good_checkdb
FROM sys.databases
ORDER BY name;

-- 5. Damaged pages that SQL Server has already recorded (no rows is good)
SELECT '5. Suspect pages' AS section, DB_NAME(database_id) AS database_name, file_id, page_id,
       event_type, error_count, last_update_date
FROM msdb.dbo.suspect_pages;

-- 6. Files: size and growth (percentage growth and very small steps are worth changing)
SELECT '6. Files' AS section, DB_NAME(database_id) AS database_name, type_desc, name AS file_name,
       CAST(size * 8.0 / 1024 AS decimal(18, 1)) AS size_mb,
       CASE WHEN growth = 0 THEN 'no growth'
            WHEN is_percent_growth = 1 THEN CAST(growth AS varchar(10)) + ' %'
            ELSE CAST(growth * 8 / 1024 AS varchar(10)) + ' MB' END AS growth,
       LEFT(physical_name, 3) AS drive
FROM sys.master_files
ORDER BY database_id, type_desc;

-- 7. Average file latency since the server started
SELECT TOP (15) '7. File latency' AS section, DB_NAME(v.database_id) AS database_name, f.type_desc,
       v.num_of_reads, v.io_stall_read_ms / NULLIF(v.num_of_reads, 0) AS avg_read_ms,
       v.num_of_writes, v.io_stall_write_ms / NULLIF(v.num_of_writes, 0) AS avg_write_ms
FROM sys.dm_io_virtual_file_stats(NULL, NULL) v
JOIN sys.master_files f ON f.database_id = v.database_id AND f.file_id = v.file_id
ORDER BY v.io_stall DESC;

-- 8. What the server has been waiting for (idle waits left out)
SELECT TOP (10) '8. Waits' AS section, wait_type,
       CAST(wait_time_ms / 1000.0 AS decimal(18, 1)) AS wait_seconds,
       CAST(signal_wait_time_ms / 1000.0 AS decimal(18, 1)) AS waiting_for_cpu_seconds,
       waiting_tasks_count AS waits
FROM sys.dm_os_wait_stats
WHERE waiting_tasks_count > 0
  AND wait_type NOT LIKE '%SLEEP%'
  AND wait_type NOT LIKE '%IDLE%'
  AND wait_type NOT LIKE 'BROKER[_]%'
  AND wait_type NOT LIKE 'XE[_]%'
  AND wait_type NOT LIKE 'PREEMPTIVE[_]%'
  AND wait_type NOT LIKE 'QDS[_]%'
  AND wait_type NOT LIKE 'PWAIT[_]%'
  AND wait_type NOT LIKE '%QUEUE%'
  AND wait_type NOT IN ('CLR_AUTO_EVENT', 'CLR_MANUAL_EVENT', 'DIRTY_PAGE_POLL', 'HADR_FILESTREAM_IOMGR_IOCOMPLETION',
                        'CHECKPOINT_QUEUE', 'REQUEST_FOR_DEADLOCK_SEARCH', 'WAITFOR', 'LOGMGR_QUEUE',
                        'SP_SERVER_DIAGNOSTICS_RESULT', 'SQLTRACE_INCREMENTAL_FLUSH_SLEEP', 'SOS_WORK_DISPATCHER')
ORDER BY wait_time_ms DESC;

-- 9. The queries that have used the most CPU (from the plan cache)
SELECT TOP (10) '9. CPU queries' AS section,
       qs.total_worker_time / 1000 AS total_cpu_ms, qs.execution_count,
       qs.total_worker_time / 1000 / qs.execution_count AS avg_cpu_ms,
       qs.total_logical_reads / qs.execution_count AS avg_reads,
       LEFT(REPLACE(REPLACE(SUBSTRING(t.text, qs.statement_start_offset / 2 + 1,
            (CASE WHEN qs.statement_end_offset = -1 THEN DATALENGTH(t.text) ELSE qs.statement_end_offset END
             - qs.statement_start_offset) / 2 + 1), CHAR(13), ' '), CHAR(10), ' '), 200) AS statement_start
FROM sys.dm_exec_query_stats qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) t
ORDER BY qs.total_worker_time DESC;

-- 10. Indexes the optimiser asked for (suggestions to review, never to create blindly)
SELECT TOP (10) '10. Missing indexes' AS section, DB_NAME(d.database_id) AS database_name,
       d.statement AS table_name, d.equality_columns, d.inequality_columns, d.included_columns,
       s.user_seeks, CAST(s.avg_user_impact AS decimal(5, 1)) AS estimated_gain_percent
FROM sys.dm_db_missing_index_details d
JOIN sys.dm_db_missing_index_groups g ON g.index_handle = d.index_handle
JOIN sys.dm_db_missing_index_group_stats s ON s.group_handle = g.index_group_handle
ORDER BY s.user_seeks * s.avg_user_impact * s.avg_total_user_cost DESC;

-- 11. SQL Agent job runs that failed in the last seven days
SELECT '11. Failed jobs' AS section, j.name AS job_name, COUNT(*) AS failures, MAX(h.run_date) AS last_failed_yyyymmdd
FROM msdb.dbo.sysjobhistory h
JOIN msdb.dbo.sysjobs j ON j.job_id = h.job_id
WHERE h.step_id = 0 AND h.run_status = 0
  AND h.run_date >= CAST(CONVERT(varchar(8), DATEADD(DAY, -7, GETDATE()), 112) AS int)
GROUP BY j.name;

-- 12. Who has full control, and SQL logins that skip the password policy
SELECT '12. Logins' AS section, p.name, p.type_desc, p.is_disabled,
       ISNULL(IS_SRVROLEMEMBER('sysadmin', p.name), 0) AS is_sysadmin,
       l.is_policy_checked
FROM sys.server_principals p
LEFT JOIN sys.sql_logins l ON l.principal_id = p.principal_id
WHERE p.type IN ('S', 'U', 'G') AND p.name NOT LIKE '##%' AND p.name NOT LIKE 'NT %'
  AND (IS_SRVROLEMEMBER('sysadmin', p.name) = 1 OR l.is_policy_checked = 0)
ORDER BY is_sysadmin DESC, p.name;
