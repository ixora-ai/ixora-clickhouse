# ixora-clickhouse

This repository is a demo of an Ixora agent that analyzes data in ClickHouse. Ixora is an open source agent runtime for databases, and ClickHouse is an open source database built for analytics. One setup script starts a local ClickHouse server, fills it with about 4.7 million web events from a fictional online shop, and adds the read-only agent `clickhouse-analyst` to your Ixora instance. You then ask the agent questions in plain English about the shop's traffic, conversion, revenue and page speed, and it answers by querying ClickHouse.

```mermaid
flowchart LR
  you["You<br/>ixora CLI"] -->|"agents run"| agent
  subgraph api["Ixora instance"]
    agent["clickhouse-analyst<br/>model + tools"] --> tb["MCP Toolbox<br/>source: events"]
    vault[("vault<br/>ch_ro password")] -.-> tb
  end
  tb -->|"read-only login<br/>analyst_ro"| ch[("ClickHouse<br/>analytics.events")]
```

You talk to the agent through the `ixora` CLI. The agent runs inside your Ixora instance and queries the ClickHouse server `ixora-clickhouse` through the stored connection `ch_ro`.

## Set up Ixora

Skip this section if you already have an Ixora instance and the `ixora` CLI signed in to it.

Paste this prompt into a coding agent. It installs the CLI and starts an instance on your machine with Docker or Podman.

```text
Set up Ixora on this machine. Download
https://github.com/ixora-ai/ixora/releases/latest/download/setup.md
with curl, read the whole file, and follow it exactly.
```

Then configure a model provider, such as Anthropic:

```bash
ixora models providers add anthropic
```

The [models guide](https://ixora-docs.mintlify.app/guides/setup/models) lists the other providers.

To install Ixora by hand, follow the [installation guide](https://ixora-docs.mintlify.app/home/installation). To run it somewhere other than your own machine, see [Deploy Ixora](https://ixora-docs.mintlify.app/guides/deploy/overview).

This demo starts its databases next to the instance, so it needs an instance that runs on your own machine.

## Quick start

You need these before you start:

- Docker or Podman with compose.
- An Ixora 1.1 instance on the same machine, set up as described above.

The steps below assume Docker, an instance started from the release compose file, and the CLI's default instance. If you use Podman, another network name or another CLI instance, set the variables in [docs/setup.md](docs/setup.md#settings-in-env) before step 3.

1. Clone this repository and change into it:

   ```bash
   git clone https://github.com/ixora-ai/ixora-clickhouse.git && cd ixora-clickhouse
   ```

2. Create `.env` with two random passwords, one for the ClickHouse admin login and one for the agent's login:

   ```bash
   printf 'CH_ADMIN_PASSWORD=%s\nCH_ANALYST_PASSWORD=%s\n' "$(openssl rand -hex 16)" "$(openssl rand -hex 16)" > .env
   ```

3. Run the setup script, which starts ClickHouse, loads the data, stores the connection and applies the agent on your default Ixora instance:

   ```bash
   scripts/setup.sh
   ```

4. Ask the agent a question:

   ```bash
   ixora agents run clickhouse-analyst 'What share of visits in November ended in a purchase, and where is the biggest drop-off?'
   ```

The setup script ends by printing `==> Done` and a sample `ixora agents run` command. On the first run it also downloads the ClickHouse image, which takes longer. The agent should give an answer close to this one: about 7.9 percent of November visits ended in a purchase, and the biggest drop-off comes between viewing a page and adding to the cart.

## Use it

The data covers 1 September to 30 November 2026, and the agent treats 30 November as today. Try these questions:

```bash
ixora agents run clickhouse-analyst 'Which referrer brought the most revenue per visit in November?'
ixora agents run clickhouse-analyst 'Which page is slowest on mobile at the 90th percentile in November?'
ixora agents run clickhouse-analyst 'How did daily revenue change over the last 30 days?'
```

This is what happens during the page speed question:

```mermaid
sequenceDiagram
  actor You
  participant A as clickhouse-analyst
  participant T as MCP Toolbox
  participant C as ClickHouse
  You->>A: Which page is slowest on mobile?
  A->>T: page_speed(2026-11-01, 2026-11-30)
  T->>C: SELECT … quantileExact(0.9) … as analyst_ro
  C-->>T: 21 rows
  T-->>A: rows as JSON
  A-->>You: /product, 4,705 ms at p90 on mobile
```

To remove the agent, the connection, the container and its data, run the teardown script:

```bash
scripts/teardown.sh
```

## Where to go next

- [docs/setup.md](docs/setup.md) explains how to get an Ixora instance, the settings in `.env`, what the setup script does, and how to remove the experiment.
- [docs/how-it-works.md](docs/how-it-works.md) introduces ClickHouse and describes the generated data, the agent's read-only login and query limits, its tools, and the gaps found in Ixora and MCP Toolbox for ClickHouse.
- [agents/clickhouse-analyst/](agents/clickhouse-analyst/) holds the agent's manifest and instructions.
