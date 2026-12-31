# How it works

This page explains the parts of the experiment that the [README](../README.md) leaves out: ClickHouse itself, the files in this repository, the generated data, how the agent reaches ClickHouse, the agent's tools, and the gaps found in Ixora and MCP Toolbox for ClickHouse.

## ClickHouse in brief

ClickHouse is an open-source analytical database. It stores each column of a table as a separate compressed file, so a query that sums one column over millions of rows reads only that column. That makes it fast for counts, trends, breakdowns and percentiles, and a poor fit for changing single rows, which is what Postgres does well.

```mermaid
%%{init: {"flowchart": {"rankSpacing": 20, "nodeSpacing": 30}}}%%
flowchart TB
  q["SELECT sum(revenue) FROM analytics.events"]
  subgraph row["Row store (Postgres)"]
    direction TB
    r1["&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;row 1&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;"] ~~~ r2["&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;row 2&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;"] ~~~ r3["&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;row 3&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;"]
  end
  subgraph col["Column store (ClickHouse)"]
    direction LR
    c1["event_time"] ~~~ c2["event_type"] ~~~ c3["user_id"] ~~~ c4["revenue"]
  end
  q -->|"reads whole rows"| row
  q -->|"reads one column"| col
  style r1 fill:#ffe600,stroke:#111,color:#111
  style r2 fill:#ffe600,stroke:#111,color:#111
  style r3 fill:#ffe600,stroke:#111,color:#111
  style c4 fill:#ffe600,stroke:#111,color:#111
```

These terms appear in the files:

| Term | Meaning |
|---|---|
| MergeTree | The main table engine. Inserted rows land as sorted, immutable chunks called parts, which the server merges in the background. |
| `ORDER BY` key | The sort order of a table on disk, fixed when the table is created. It works as the primary index: ClickHouse skips blocks whose key range cannot match a filter. `analytics.events` is sorted by event type, then time. |
| `PARTITION BY` | Splits a table into groups of parts, here one per month, so a whole month can be dropped or skipped at once. |
| Mutations | ClickHouse has no transactions across statements. `UPDATE` and `DELETE` exist, but they run as background rewrites of parts, called mutations. Analytical data is appended, not edited. |
| `LowCardinality(String)` | A column type that stores repeated strings once, as a dictionary. |
| Settings profile | A named set of query settings attached to a login, such as a time limit. |

ClickHouse SQL is mostly standard SQL with many functions of its own, such as `uniqExact()` for distinct counts, `quantileExact()` for percentiles, `countIf()` and `sumIf()` for filtered aggregates, and `windowFunnel()` for funnels. The agent's instructions tell the model to write this dialect.

## What is in the repository

| Path | What it holds |
|---|---|
| `compose.yaml` | One `clickhouse/clickhouse-server:25.8` container, `ixora-clickhouse`, on the Ixora instance's network, with a named volume and a 2 GB memory cap. It publishes no port on the host. |
| `example.env` | The two passwords to set in `.env`: the admin login's and the agent login's. |
| `sql/schema.sql` | The database `analytics` and its table `events`, with a comment on each column. |
| `sql/load_events.sql` | One `INSERT … SELECT` that generates the events inside ClickHouse. |
| `sql/logins.sql` | The settings profile `agent_limits` and the login `analyst_ro`. |
| `agents/clickhouse-analyst/` | The agent's `ixora/v3` manifest, `agent.md`, with its instructions as the body. |
| `scripts/setup.sh`, `scripts/teardown.sh` | Set the experiment up on an instance, and remove it. |

## The data

`sql/load_events.sql` generates 1,200,000 visits by 150,000 users from 1 September to 30 November 2026. Each visit views one to six pages, and some go on to buy. Every random choice is a fixed hash of the visit number, so every setup loads the same 4,691,922 rows and an answer can be checked against a direct query. This is November's funnel:

```mermaid
flowchart LR
  v["Viewed a page<br/>660,166 visits"] --> c["Added to cart<br/>141,289 · 21.4%"]
  c --> k["Started checkout<br/>77,871 · 11.8%"]
  k --> p["Purchased<br/>52,102 · 7.9%"]
```

The table has one row per event:

| Column | Type | Holds |
|---|---|---|
| `event_time` | `DateTime` | When the event happened, UTC |
| `event_type` | `LowCardinality(String)` | `page_view`, `add_to_cart`, `checkout` or `purchase` |
| `user_id`, `session_id` | `UInt32` | The visitor and the visit |
| `page`, `country`, `device`, `referrer` | `LowCardinality(String)` | Where and how the visit happened |
| `revenue` | `Decimal(10, 2)` | The order total in USD on purchase events, 0 on all others |
| `duration_ms` | `UInt32` | The page load time |

## How the agent reaches ClickHouse

The Ixora API runs the agent's tools in an MCP Toolbox process, which signs on to `ixora-clickhouse:8123` as `analyst_ro` with the password of the stored connection `ch_ro`. The connection sets `protocol=http`, because Toolbox's ClickHouse source speaks only HTTP and otherwise assumes HTTPS.

Ixora sets no read-only setting on a ClickHouse source (`ixora agents diff` reports `enforced_by: grants`), so the login is the agent's only limit. `sql/logins.sql` gives it these, and marks each limit `CONST` so a query cannot raise it:

```mermaid
flowchart LR
  sql["SQL from any tool"] --> g{"grants of<br/>analyst_ro"}
  g -->|"SELECT on analytics"| l{"profile<br/>agent_limits"}
  g -->|"INSERT, ALTER, CREATE,<br/>url(), file()"| d["denied<br/>code 497"]
  l -->|"within 30 s, 1 GB,<br/>10,000 rows"| ok["rows"]
  l -->|"over a limit"| x["stopped"]
```

## The agent

`clickhouse-analyst` has one source, `events`, on the connection `ch_ro`, with these tools:

| Tool | Answers |
|---|---|
| `daily_traffic` | Events, users, visits, purchases and revenue per day for the last N days of the data |
| `conversion_funnel` | Visits that reached each step from page view to purchase between two dates, using `windowFunnel()` |
| `page_speed` | p50, p90 and p99 page load times per page and device between two dates |
| `describe_table` | The columns of a table with their types and comments, from `system.columns` |
| `whoami` | The login and the server version |
| `execute_sql`, `list_tables`, `list_databases` | Toolbox's prebuilt ClickHouse tools, for questions the fixed tools do not cover |

## Query ClickHouse yourself

The data ends on 30 November 2026, and the agent's instructions tell it to treat that day as today, so "the last 30 days" means 1 to 30 November. To check an answer, open `clickhouse-client` in the container as the agent's login:

```bash
docker exec -it ixora-clickhouse sh -c 'clickhouse-client --user analyst_ro --password "$CH_ANALYST_PASSWORD"'
```

## What Ixora and Toolbox do not cover for ClickHouse

These come from Ixora 1.1.0 with Toolbox 1.19.0, and each was observed on this setup.

- `access: read_only` sets nothing on a ClickHouse source. `connections add` warns about it, and diff shows `enforced_by: grants`, so the login's grants are the only boundary.
- The Toolbox ClickHouse source has no field for ClickHouse settings, so query limits cannot be set in the manifest. They have to be in a settings profile on the login.
- The source defaults to HTTPS. Without `--set protocol=http`, `connections add` fails with `http: server gave HTTP response to HTTPS client`.
- `ixora explore schemas` and `explore columns` have no tool on a ClickHouse connection, and `ixora explore -c ch_ro tables analytics` fails with `parameter "database" is required`. Explore sends `list_tables` no schema argument and filters the rows it gets back (`connections/explore_toolbox.py` in Ixora), but Toolbox's ClickHouse `list_tables` requires `database`. Calling `list_tables` on the agent with `-p database=analytics` works.
- Some ClickHouse types change on the way through Toolbox's JSON. A `Date` comes back as a timestamp (`2026-11-28T00:00:00Z`), a `Decimal` as a string, an `Array(UInt8)` as base64 (`[1,2,3]` reads `AQID`). Other arrays, `Nullable` and `LowCardinality` come back as expected, and so does a `UInt64` above 2^53: the model reads the exact digits. Only the `ixora` CLI rounds such a number when it prints `explore` or `agents call` output, because it parses the JSON as JavaScript numbers.
