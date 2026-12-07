---
layout: post
title: "Same Query, Four Answers: Running Apicurio Registry on H2, PostgreSQL, MySQL and SQL Server"
description: "I sent the same REST requests to Apicurio Registry on H2, PostgreSQL, MySQL and SQL Server and compared the answers. What differs, why it differs, and what to check before you run or migrate the registry on MySQL or SQL Server."
author: harshit
categories: registry storage sql postgresql mysql sqlserver
---
{%- include registry/_docs-version.html -%}

Apicurio Registry's SQL storage supports four databases: H2, PostgreSQL, MySQL and Microsoft SQL Server. They share one storage implementation, so it's natural to assume that the same REST call gives the same answer on all of them. I wanted to know if that's true, so I started the same registry image on each database, sent all four the same requests and compared what came back.

Most answers matched. The ones that didn't taught me more about the storage layer than reading the code had, and a few of them led to fixes. This post covers what differs, why, and what to check if you run the registry on MySQL or SQL Server, plan to move between databases, or change the registry's SQL.

---

# One storage layer, four dialects

The SQL storage lives in `io.apicurio.registry.storage.impl.sql`. The `SqlStatements` interface has a little over 200 statements, and nearly all of them are written once, in `CommonSqlStatements`. Each database gets a small subclass, `H2SqlStatements`, `PostgreSQLSqlStatements`, `MySQLSqlStatements` or `SQLServerSqlStatements`, that overrides only what can't be shared, such as locking, upserts and sequences. On the current main branch they override between 14 and 21 statements each.

The schema is per database too. There's an `h2.ddl`, `postgresql.ddl`, `mysql.ddl` and `mssql.ddl`, and every schema version adds an `upgrades/<version>/` folder with one upgrade script per database.

Search queries are put together at runtime in `SqlSearchRepository`, and they come out as the same SQL text on every database. The SQL is the same, but how each database compares strings, reads a `LIKE` pattern or scopes a lock is not, and that's where the differences come from.

# The experiment

I created a dozen artifacts whose names, descriptions and labels are awkward on purpose:

| Artifact ID | Name | Description |
|---|---|---|
| `under_score`, `underXscore` | `under_score`, `underXscore` | `has_underscore`, `hasXunderscore` |
| `percent`, `percent2` | `100% done`, `1000 done` | `fully 100% covered`, `fully 1000 covered` |
| `backslash`, `backslash2` | `back\slash`, `backslash` | `path c:\temp`, `path c:temp` |
| `accent`, `accent2` | `Café`, `Cafe` | `naïve résumé`, `naive resume` |
| `Upper` | `UPPER case` | `MiXeD Case` |

A few more cover quotes, leading spaces and labels. Then a small Python script sends 146 search and lookup requests to each registry: `name`, `description`, label and `groupId` filters on artifact, version and group search, every `orderby` value in both directions, and some direct lookups. It saves the responses as JSON, one file per database, and a second script diffs them.

On the 3.3.6 release, 85 of the 146 responses were identical on all four databases. The rest fell into a few groups.

# 1. Case and accents: the database decides

Here is a `name` search for the artifacts named `Cafe` and `Café`, on the 3.4.0 snapshot:

| Request | H2 and PostgreSQL | MySQL | SQL Server |
|---|---|---|---|
| `name=Café` | Café | Café and Cafe | Café |
| `name=cafe` | no match | Café and Cafe | Cafe |
| `name=CAFÉ` | no match | Café and Cafe | Café |
| `name=plain name` | no match | Plain Name | Plain Name |

The last row searches for an artifact whose name is stored as `Plain Name`.

Without a `*`, the `name` filter is an exact `=` comparison against the name (and the artifact ID), and the registry sends the same SQL to all four. The difference is the collation of the column:

- **H2 and PostgreSQL** compare the exact characters, so case and accents both count.
- **MySQL** stores names with `utf8mb4_unicode_ci`, which ignores both case and accents.
- **SQL Server** uses the database's default collation. In the official image that's `SQL_Latin1_General_CP1_CI_AS`, which ignores case (`CI`) but not accents (`AS`).

Labels are the exception. The registry lowercases label keys and values on both sides of the comparison, so `labels=Case:Upper` and `labels=case:upper` find the same artifact on every database.

## The same goes for IDs

This one matters more. The ID columns on MySQL and SQL Server are case-insensitive too, so `Orders` and `orders` are the same artifact there:

| Step | H2 and PostgreSQL | MySQL and SQL Server |
|---|---|---|
| Create `shop/Orders`, then `shop/orders` | Two artifacts | The second request fails with 409 |
| `GET /groups/shop/artifacts/ORDERS` | 404 | Returns `Orders` |
| Create an artifact in group `SHOP` when `shop` exists | Two groups | One group |

On its own that's just a difference to know about. It becomes a problem when you move data between databases. I created `Orders` and `orders` on H2, exported the registry, and imported the export into a fresh registry on MySQL. The import returned `204 No Content`. Afterwards only `orders` existed, and both IDs returned its content. The only sign that `Orders` was skipped was a `WARN` line in the server log. Imports that report success after skipping entities are tracked in [#9067](https://github.com/Apicurio/apicurio-registry/issues/9067). Case collisions are one realistic way to hit it.

If you're moving from PostgreSQL to MySQL or SQL Server, run this against the source database first. Both queries should return no rows:

```sql
SELECT LOWER(groupId) AS group_id, LOWER(artifactId) AS artifact_id, COUNT(*) AS artifacts
FROM artifacts
GROUP BY LOWER(groupId), LOWER(artifactId)
HAVING COUNT(*) > 1;

SELECT LOWER(groupId) AS group_id, COUNT(*) AS groups
FROM groups
GROUP BY LOWER(groupId)
HAVING COUNT(*) > 1;
```

## Sorting

`orderby=name` came back in a different order on each database. H2 sorts by character code, so `UPPER case` comes before every lowercase name, while the other three put it last. PostgreSQL, with the `en_US.utf8` collation of the official image, ignores spaces and punctuation at first, so `  spaced  ` sorts under "s" and `1000 done` comes before `100% done`. The other three put `  spaced  ` first and `100% done` before `1000 done`. None of these orders is wrong, but if a client or a test expects one exact order, it will only pass on the database it was written against.

# 2. Non-ASCII names on MySQL before 3.4

On 3.3.6 with MySQL, creating the `Café` artifact failed with a 500 (`Incorrect string value: '\xC3\xA9' for column 'name'`), and any `name` search containing `é` failed with `Illegal mix of collations`. The 3.3.x MySQL schema stores names and labels as ASCII. Carles fixed this for 3.4.0 in [#11224](https://github.com/Apicurio/apicurio-registry/pull/11224). Schema version 114 converts names, labels and principals to `utf8mb4`, and on the snapshot the same requests work. If you're on 3.3.x with MySQL, keep names and labels ASCII until you upgrade.

# 3. When `_` matches everything

This is the disagreement that made me look closer:

| Request | H2, PostgreSQL, MySQL | SQL Server |
|---|---|---|
| `description=c:\temp` | the artifact described as `path c:temp` | the artifact described as `path c:\temp` |
| `description=\` | nothing | the artifact described as `path c:\temp` |

The description filter is a `LIKE '%' + value + '%'`, and the value isn't escaped. H2, PostgreSQL and MySQL treat a backslash in a `LIKE` pattern as an escape character by default, so `c:\temp` turns into `c:temp` and finds the wrong artifact. SQL Server has no default escape character, so there the backslash is just a backslash.

Once I knew the value went into `LIKE` unescaped, I tried the other `LIKE` characters. `description=_` and `description=%` return every artifact, and `description=100%` also finds `1000`. The diff never flagged those, because all four databases agree on them. That was a useful lesson about this kind of testing: comparing databases finds the places where they disagree, but you still need expected results to catch a bug they all share.

I reported this in [#11616](https://github.com/Apicurio/apicurio-registry/issues/11616). The fix in [#11621](https://github.com/Apicurio/apicurio-registry/pull/11621), by cvas22, escapes search values with `ESCAPE '!'`. The registry already handled some other filters that way. It also escapes `[` on SQL Server, where `[...]` starts a character class. Until the fix is released, a description search containing `%`, `_` or `\` can return extra or wrong results.

# 4. Same lock, four different primitives

The last difference didn't come from the search requests, but it's the clearest example of the same code meaning different things on different databases.

When several replicas start against an empty database, only one of them should create the schema. Each database takes the startup lock its own way:

| Database | Lock | Released |
|---|---|---|
| PostgreSQL | `pg_advisory_lock` | by an explicit unlock |
| MySQL | `GET_LOCK` | by an explicit `RELEASE_LOCK` |
| SQL Server | `sp_getapplock` with `@LockOwner='Session'` | by an explicit `sp_releaseapplock` |
| H2 | none (single instance only) | |

jsenko noticed in [#11544](https://github.com/Apicurio/apicurio-registry/issues/11544) that the unlock ran before the schema transaction committed. That let a second replica take the lock, find no schema yet, and try to create it too. At first it looked like MySQL was safe, because MySQL commits each DDL statement as it runs, so by the time the lock was released the new tables were already committed.

That holds for a fresh database, but not for upgrades. Every MySQL upgrade script ends with a plain `UPDATE` of the schema version, and the registry's connection has autocommit turned off, so that `UPDATE` was still uncommitted when the lock was released. I reproduced it on MySQL 8.4 with two sessions following the same steps as the registry, with a pause between the release and the commit:

```
06:18:26.816 A got lock=1
06:18:26.816 A sees db_version=112
06:18:27.784 B asks for lock
06:18:28.846 A released lock (UPDATE not committed yet)
06:18:28.846 B got lock
06:18:28.847 B sees db_version=112
ERROR 1061 (42000): Duplicate key name 'UQ_versions_3'
06:18:31.851 A committed
```

There was a second problem. When `GET_LOCK` times out it returns 0, and `sp_getapplock` returns a negative number, but the registry ignored the result and carried on as if it held the lock. An upgrade that ran longer than 30 seconds would let the next replica in.

rajeshvasa's [#11431](https://github.com/Apicurio/apicurio-registry/pull/11431) fixes both. It commits before releasing the lock, uses a transaction-scoped advisory lock on PostgreSQL, and stops startup if the lock isn't acquired. It also adds a MySQL test that runs through Testcontainers. One thing I checked while reviewing it was a rolling upgrade on PostgreSQL, where old pods still take the session-level advisory lock and new pods take the transaction-level one. On PostgreSQL 16 the two block each other in both directions, so an old replica and a new one still can't run the schema setup at the same time. Until the fix is in a release, the safe approach is to start one replica against a new or upgraded database and scale up once it's ready.

# If you run the registry

- PostgreSQL is the recommended production database, and its exact matching is the easiest to reason about.
- On MySQL and SQL Server, IDs and names that differ only by case are the same thing. Don't count on `Orders` and `orders` being two artifacts, even if your current database allows it.
- Before migrating from PostgreSQL or H2 to MySQL or SQL Server, run the collision query above. After the import, compare artifact counts rather than trusting the status code.
- On 3.3.x with MySQL, keep names and labels ASCII until you upgrade to 3.4.
- Don't depend on the sort order of names or IDs being the same across databases.

# If you change the registry's SQL

- A green run on H2 says little about the other three. `PostgresqlStorageTest`, `MysqlStorageTest` and `MssqlStorageTest` run the whole storage suite against real databases through Testcontainers, and CI runs them in the `app-sql` shard. If your change touches SQL, run the one for each database it affects.
- When a user's value goes into `LIKE`, escape it with `escapeLikePattern` and an `ESCAPE` clause, and remember that SQL Server also reads `[`.
- Ask which collation a comparison will use. A column defined the same way in four DDL files can still compare four different ways.
- Ask when your transaction commits relative to anything else you release. With autocommit off, MySQL still commits DDL on its own, but not DML.
- Compare against expected results, not only against the other databases.

# Try it yourself

The scripts are plain Python with no dependencies, plus a shell script that starts each database and the registry in containers. They're in [this gist](https://gist.github.com/harshitnub077/7106164ac9e8dd3ffa17c287ec92de5c). On an Apple silicon Mac, SQL Server needs amd64 emulation. A separate Colima profile with Rosetta works:

```bash
colima start --profile mssql --vm-type vz --vz-rosetta
docker --context colima-mssql run -d --platform linux/amd64 \
  -e ACCEPT_EULA=Y -e MSSQL_SA_PASSWORD='<your-password>' \
  mcr.microsoft.com/mssql/server:2022-latest
```

Next I'd like to turn the cases that should never differ into a regular storage test, so a change that breaks one of them fails CI on that database.

Thanks to jsenko, rajeshvasa, cvas22 and Carles for the fixes and reviews behind this post.
