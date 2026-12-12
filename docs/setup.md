# Setup details

The quick start in the [README](../README.md) assumes that your Ixora instance runs from the release compose file with Docker and that the CLI targets its default instance. This page covers the other cases, what the setup script does, and how to remove the experiment. Run the commands on this page from the root of your clone of this repository.

## Get an Ixora instance

The experiment needs a running Ixora 1.1 instance with a model provider configured, and the `ixora` CLI 1.1 or later signed in to it as a user who may add connections and apply agents. The CLI needs Node.js 22 or later.

The quickest way to get an instance on your machine is to paste this prompt into a coding agent, such as Claude Code, IBM Bob or Cursor:

```text
Set up Ixora on this machine. Download
https://github.com/ixora-ai/ixora/releases/latest/download/setup.md
with curl, read the whole file, and follow it exactly.
```

The agent checks Docker or Podman and Node.js, installs the `ixora` CLI, downloads the latest release into `~/ixora` and starts the instance. It then gives you the commands that create the admin user and sign the CLI in, so you type the admin password yourself. The [installation guide](https://ixora-docs.mintlify.app/home/installation) covers the other ways to install, including an install script and a manual install.

To install only the CLI, install the npm package `@ibm/ixora` and check its version:

```bash
npm install -g @ibm/ixora
```

```bash
ixora --cli-version
```

Check that the CLI is signed in. `ixora instances list` shows the instance `local`, and `ixora whoami` shows your user and its role:

```bash
ixora instances list
```

```bash
ixora whoami
```

The agent needs a model, so store a key for a model provider. The [quickstart](https://ixora-docs.mintlify.app/home/quickstart) shows how to choose a model.

```bash
ixora models providers add anthropic
```

## Settings in `.env`

`.env` holds two passwords: `CH_ADMIN_PASSWORD` for the ClickHouse admin login, which only setup uses, and `CH_ANALYST_PASSWORD` for the agent's login `analyst_ro`. Use only letters, digits and `- . _ ~`, because setup puts them inside SQL string literals. `.env` is ignored by git. To type the passwords yourself instead of generating them, copy the example file and edit it:

```bash
cp example.env .env
```

Two optional settings cover other environments:

- `IXORA_NETWORK` names the Docker or Podman network of your Ixora instance. The release compose file names it `ixora_default`, which is the default. If your instance runs from another compose file, find its network with `docker network ls`.
- `COMPOSE` sets the compose command. Set `COMPOSE="podman compose"` to use Podman's own compose.

The setup and teardown scripts also read `IXORA`, which names the CLI command and its global flags. Leave it out to use your default instance, or set it to target another one:

```bash
IXORA="ixora -i local" scripts/setup.sh
```

## What the setup script does

`scripts/setup.sh` prints each step as it runs it. It starts the container, creates and fills the table, creates the settings profile `agent_limits` and the login `analyst_ro`, stores the connection `ch_ro` and applies the agent. The host needs no ClickHouse tools, because the script runs `clickhouse-client` inside the container. These are its two `ixora` commands:

```bash
ixora connections add ch_ro --type clickhouse --host ixora-clickhouse --port 8123 --database analytics --user analyst_ro --set protocol=http --password-stdin
ixora agents apply agents/clickhouse-analyst --yes
```

`ch_ro` is a personal connection of the person who runs the script, and `--yes` lends it to the agent, so that everyone who may run the agent runs it on this connection. When the connection already exists, the script sends its password again with `ixora connections update ch_ro --password-stdin` instead of adding it.

Once the ClickHouse image is downloaded, setup takes about ten seconds, and you can run it again at any time. The table is generated again with the same rows, the login gets its password from `.env` again, and an unchanged agent applies as `unchanged`.

## Remove the experiment

The teardown script archives the agent, removes the connection `ch_ro`, and stops the container and deletes its volume:

```bash
scripts/teardown.sh
```

Ixora keeps an archived agent's id reserved, and setup restores it before it applies again.
