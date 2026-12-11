# ixora-clickhouse

This repository is an experiment that runs a data analyst agent on Ixora against ClickHouse. A local ClickHouse server in a container holds about 4.7 million web events of a fictional shop, and the agent `clickhouse-analyst` answers questions about that shop's traffic, conversion, revenue and page speed. The agent can only read the database: its ClickHouse login may run `SELECT` in one database and nothing else.

It needs no change to Ixora. Ixora 1.1 passes a `clickhouse` source to MCP Toolbox for Databases, which has a ClickHouse driver, a SQL tool type and three prebuilt tools.

## ClickHouse in brief

ClickHouse is an open-source analytical database. It stores each column of a table as a separate compressed file, so a query that sums one column over millions of rows reads only that column. That makes it fast for counts, trends, breakdowns and percentiles, and a poor fit for changing single rows, which is what Postgres does well. These terms appear in the files:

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
| `agents/clickhouse-analyst/` | The agent's `ixora/v3` manifest and its instructions. |
| `scripts/setup.sh`, `scripts/teardown.sh` | Set the experiment up on an instance, and remove it. |

## The data

`sql/load_events.sql` generates 1,200,000 visits by 150,000 users between 1 September and 30 November 2026. Each visit has one to six page views, and some visits go on to add to cart, check out and buy. Visits grow over the three months, conversion differs by referrer and device, and pages load slower on mobile. Every random choice comes from a fixed hash of the visit number, so every setup loads the same 4,691,922 rows, and an agent's answer can be checked against a direct query.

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

When the agent runs, the Ixora API starts an MCP Toolbox process for the agent's source `events`. That process reads the password of the stored connection `ch_ro` from the instance's vault and opens an HTTP connection to `ixora-clickhouse:8123` as the login `analyst_ro`. Toolbox's ClickHouse source speaks only HTTP and assumes HTTPS unless told otherwise, which is why the connection sets `protocol=http` and uses ClickHouse's HTTP port, 8123, rather than its native port, 9000.

The login `analyst_ro` is the agent's only limit. Ixora makes Postgres, MySQL and SQLite sources read-only with a session setting, but it sets nothing on a ClickHouse source, and `ixora agents diff` reports the source as `enforced_by: grants`. So `sql/logins.sql` grants `SELECT` on `analytics.*` and nothing else, and attaches the settings profile `agent_limits`, which stops a query after 30 seconds or 1 GB of memory and refuses a result of more than 10,000 rows. The profile marks each limit `CONST`, so a query cannot raise it.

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

It answers questions such as these:

- What share of visits in November ended in a purchase, and where is the biggest drop-off?
- Which referrer brought the most revenue per visit in November?
- Which page is slowest on mobile at the 90th percentile?
- How did daily revenue change over the last 30 days?

## What you need

- An Ixora 1.1 instance that you can reach, with a model provider configured. If you do not have one, [set up Ixora](#set-up-ixora) first.
- The `ixora` CLI 1.1 or later, signed in to that instance as a user who may add connections and apply agents. The CLI needs Node.js 22 or later.
- Docker or Podman with compose, on the machine that runs the instance. The ClickHouse container joins the instance's compose network.
- A clone of this repository. Run every command below from its root.

The host needs no ClickHouse tools, because setup runs `clickhouse-client` inside the container.

### Install the Ixora CLI

The CLI is the npm package `@ibm/ixora`. Install it, then check its version:

```bash
npm install -g @ibm/ixora
```

```bash
ixora --cli-version
```

The second command prints the version, for example `1.1.0`. The agent prompt in the next section also installs the CLI, so skip this step if you use it.

## Set up Ixora

The experiment needs a running Ixora instance. The quickest way to get one on your machine is to paste this prompt into a coding agent, such as Claude Code, IBM Bob or Cursor:

```text
Set up Ixora on this machine. Download
https://github.com/ixora-ai/ixora/releases/latest/download/setup.md
with curl, read the whole file, and follow it exactly.
```

The agent checks Docker or Podman and Node.js, installs the `ixora` CLI, downloads the latest release into `~/ixora` and starts the instance. It then gives you the commands that create the admin user and sign the CLI in, so you type the admin password yourself. The [installation guide](https://ixora-docs.mintlify.app/home/installation) covers the other ways to install, including an install script and a manual install.

Check that the CLI is signed in. `ixora instances list` shows the instance `local`, and `ixora whoami` shows your user and its role:

```bash
ixora instances list
```

```bash
ixora whoami
```

After that, store a key for a model provider, because the agent needs a model to run. The [quickstart](https://ixora-docs.mintlify.app/home/quickstart) shows how to choose a model.

```bash
ixora models providers add anthropic
```

## Set up the experiment

1. Copy `example.env` to `.env` and choose two passwords: one for the ClickHouse admin login, which only setup uses, and one for the agent's login `analyst_ro`. Use only letters, digits and `- . _ ~`, because setup puts them inside SQL string literals. `.env` is ignored by git.

   ```bash
   cp example.env .env
   ```

   To fill both with random values instead of typing them:

   ```bash
   printf 'CH_ADMIN_PASSWORD=%s\nCH_ANALYST_PASSWORD=%s\n' "$(openssl rand -hex 16)" "$(openssl rand -hex 16)" > .env
   ```

2. If your Ixora instance does not run from the release compose file, find its network with `docker network ls` and set `IXORA_NETWORK` in `.env`. The release compose file names it `ixora_default`. To use Podman's own compose, set `COMPOSE="podman compose"`.

3. Run the setup script. `IXORA` names the CLI command and the instance to use; leave it out to use your default instance.

   ```bash
   IXORA="ixora -i local" scripts/setup.sh
   ```

The script prints each step as it runs it. It starts the container `ixora-clickhouse`, creates and fills the table, creates the settings profile and the login `analyst_ro`, stores the connection `ch_ro` and applies the agent. These are the CLI commands it runs:

```bash
ixora connections add ch_ro --type clickhouse --host ixora-clickhouse --port 8123 --database analytics --user analyst_ro --set protocol=http --password-stdin
ixora agents apply agents/clickhouse-analyst --yes
```

`ch_ro` is a personal connection of the person who runs the script, and `--yes` lends it to the agent, so that everyone who may run the agent runs it on this connection. When the connection already exists, the script sends its password again with `ixora connections update ch_ro --password-stdin` instead of adding it.

Setup takes about ten seconds, and you can run it again at any time: the table is generated again with the same rows, the login gets its password from `.env` again, and an unchanged agent applies as `unchanged`.

## Ask questions

```bash
ixora -i local agents run clickhouse-analyst 'What share of visits in November ended in a purchase, and where is the biggest drop-off?'
ixora -i local agents run clickhouse-analyst 'Which referrer brought the most revenue per visit in November?'
ixora -i local agents run clickhouse-analyst 'Which page is slowest on mobile at the 90th percentile in November?'
ixora -i local agents run clickhouse-analyst 'How did daily revenue change over the last 30 days?'
```

The data ends on 30 November 2026, and the agent's instructions tell it to treat that day as today, so "the last 30 days" means 1 to 30 November.

To query ClickHouse yourself, open `clickhouse-client` in the container as the agent's login:

```bash
docker exec -it ixora-clickhouse sh -c 'clickhouse-client --user analyst_ro --password "$CH_ANALYST_PASSWORD"'
```

## Remove it

```bash
IXORA="ixora -i local" scripts/teardown.sh
```

Teardown archives the agent, removes the connection `ch_ro`, and stops the container and deletes its volume. Ixora keeps an archived agent's id reserved, and setup restores it before it applies again.

## What Ixora and Toolbox do not cover for ClickHouse

These come from Ixora 1.1.0 with Toolbox 1.19.0, and each was observed on this setup.

- `access: read_only` sets nothing on a ClickHouse source. `connections add` warns about it, and diff shows `enforced_by: grants`, so the login's grants are the only boundary.
- The Toolbox ClickHouse source has no field for ClickHouse settings, so query limits cannot be set in the manifest. They have to be in a settings profile on the login.
- The source defaults to HTTPS. Without `--set protocol=http`, `connections add` fails with `http: server gave HTTP response to HTTPS client`.
- `ixora explore schemas` and `explore columns` have no tool on a ClickHouse connection, and `ixora explore -c ch_ro tables analytics` fails with `parameter "database" is required`. Explore sends `list_tables` no schema argument and filters the rows it gets back (`connections/explore_toolbox.py` in Ixora), but Toolbox's ClickHouse `list_tables` requires `database`. Calling `list_tables` on the agent with `-p database=analytics` works.
- Some ClickHouse types change on the way through Toolbox's JSON. A `Date` comes back as a timestamp (`2026-11-28T00:00:00Z`), a `Decimal` as a string, an `Array(UInt8)` as base64 (`[1,2,3]` reads `AQID`), Other arrays, `Nullable` and `LowCardinality` come back as expected, and so does a `UInt64` above 2^53: the model reads the exact digits. Only the `ixora` CLI rounds such a number when it prints `explore` or `agents call` output, because it parses the JSON as JavaScript numbers.
