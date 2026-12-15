# `run.sh` reference

Every command and parameter of `run.sh`, the script that installs, starts and inspects the local ARTEX stack.
For a walkthrough (first install, reinstalling, backups, traps) see [RUNNING-LOCALLY.md](RUNNING-LOCALLY.md).

Run it from the repository root. The form is always:

```bash
./run.sh [command] [parameters]
```

With no command it runs `start`. `./run.sh help` prints the short version of this page.

## Summary

| Command | Parameters | What it does |
|---|---|---|
| [`start`](#start) | `[--net <cidr>]` | Start the stack, wait for the console, open it |
| [`stop`](#stop) | none | Stop the stack; data is kept |
| [`restart`](#restart) | `[--net <cidr>]` | `stop`, then `start` |
| [`status`](#status) | none | Show the containers and whether the console answers |
| [`logs`](#logs) | none | Follow the server log |
| [`token`](#token) | none | Print the one-time setup token |
| [`open`](#open) | none | Open the console in the browser |
| [`install`](#install) | `[--no-cache] [--net <cidr>]` | First-time setup: create `.env`, build, start |
| [`build`](#build) | `[--no-cache]` | Build or rebuild the images |
| [`uninstall`](#uninstall) | `[--purge]` | Remove containers and images; with `--purge` also the data |
| [`net`](#networks) | `[show]`, `check <target>`, `set <cidr>`, `clear` | Inspect and choose the address range of ARTEX's Docker networks |
| [`lab`](#lab) | `up`, `down`, `status` | The deliberately vulnerable lab targets |
| `help`, `-h`, `--help` | none | Print the usage text |

An unknown command prints an error and exits with status 1.

## Running the stack

### `start`

```bash
./run.sh
./run.sh start
./run.sh start --net 10.210.0.0/16
```

1. Checks that Docker is running (on macOS it starts Docker Desktop and waits up to 2 minutes), that `.env`
   exists and that the five images are built.
2. If an address range is set and the runner's networks (`egress-net`, `artex-task-N`) still sit outside it,
   removes them together with the task sandboxes on them. This happens only on the first start after the range
   changed. The runner recreates both when a task continues.
3. Runs `docker compose up -d` and waits up to 120 seconds for <http://localhost:8787> to answer. If the
   agent-isolation self-test fails, it stops at once and shows the log line.
4. Reports the sandbox image in use, installs or updates the local skills, prints the setup token if one is
   still valid, and on macOS opens the console.

| Parameter | Meaning |
|---|---|
| `--net <cidr>` (or `--net=<cidr>`) | Save `<cidr>` as the address range first, exactly like [`net set`](#net-set-cidr), then start. The range stays in `.env`, so you pass it once, not on every start. |

### `stop`

Runs `docker compose down`. Containers and the compose networks are removed. The data volumes, the images,
`.env`, and the lab are kept. `egress-net` and the task networks are created by the runner, not by Compose, so
they stay too.

### `restart`

`stop`, then `start`. Takes `--net <cidr>` like `start`. Use it after `build`, after editing `.env`, and after
`net set` or `net clear`.

### `status`

Shows `docker compose ps` and whether the console answers at <http://localhost:8787>.

### `logs`

Follows the ARTEX server log, starting with the last 100 lines. Leave with Ctrl-C.

### `token`

Prints the setup token from the server log. It is needed only on the first visit, before an admin account
exists. After setup the command says so (or shows an old token that is no longer valid).

### `open`

Opens <http://localhost:8787> in the default browser.

## Installing, building, removing

### `install`

```bash
./run.sh install
./run.sh install --no-cache
./run.sh install --net 10.210.0.0/16
```

Creates `.env` from `.env.example` with a random database password and runner token (an existing `.env` is
kept), then runs `build` and `start`.

It refuses to create a new `.env` while the database volume `artex_pgdata` exists, because the new password
would not open the old database. Restore the old `.env`, or wipe with `uninstall --purge`.

| Parameter | Meaning |
|---|---|
| `--no-cache` | Passed to `build`: rebuild every image layer from scratch. |
| `--net <cidr>` | Save the address range before the first start, so the networks are created inside it from the beginning. |

### `build`

```bash
./run.sh build
./run.sh build --no-cache
```

Builds the five images: `artex:local`, `artex-runner:local`, `artex-worker:local`, `artex-egress-proxy:local`
and the full-toolkit sandbox `artex-worker-full:local`. It then sets `ARTEX_WORKER_IMAGE=artex-worker-full:local`
in `.env`. The first build takes 15–30 minutes and needs about 15–20 GB of disk; with less than 20 GB free it
warns and waits 10 seconds so you can abort.

A build changes nothing that is running. Apply it with `./run.sh restart`.

| Parameter | Meaning |
|---|---|
| `--no-cache` | Ignore Docker's build cache. Slower, but picks up changed base images and downloads again. |

### `uninstall`

```bash
./run.sh uninstall
./run.sh uninstall --purge
```

| Form | Removes | Keeps | Confirmation |
|---|---|---|---|
| `uninstall` | Containers, task sandboxes, the five images | Data volumes, `.env`, the project folder | Answer `y` |
| `uninstall --purge` | The above **and** the volumes `artex_data`, `artex_keys`, `artex_skills`, `artex_pgdata` | `.env`, the project folder | Type `DELETE` |

`--purge` deletes all findings, tasks, the admin account and saved API keys for good.

## Networks

```bash
./run.sh net
./run.sh net check <ip-or-hostname>
./run.sh net set <cidr>
./run.sh net clear
```

Docker picks a subnet for every network it creates. When one of ARTEX's networks lands on the range your
intranet uses, a target in that range is unreachable whatever the task scope says. These commands find such a
clash and put ARTEX's networks in a range you choose. The background is in
[INTRANET-TARGETS.md](INTRANET-TARGETS.md#the-targets-subnet-clashes-with-a-docker-network).

### `net` / `net show`

Prints the address range in use (or that none is set) and every Docker network with its subnet. The `OWNER`
column says `artex` for the networks of this stack and `other` for the rest.

### `net check <target>`

`<target>` is an IPv4 address or a hostname. A hostname is resolved on this machine, with the same resolver
your browser uses.

| Result | Exit status |
|---|---|
| `no Docker network overlaps <ip>` | 0 |
| `CLASH: <ip> is inside ARTEX's network <name> (<subnet>)` — fix it with `net set` | 1 |
| `CLASH: <ip> is inside the Docker network <name> (<subnet>) of another project` — remove that network or move Docker's default address pools | 1 |

With no clash but no address range set, it adds a warning: Docker can still give a later task network that
range.

### `net set <cidr>`

```bash
./run.sh net set 10.210.0.0/16
./run.sh restart
```

Saves `<cidr>` as `ARTEX_NET_POOL` in `.env`. It takes effect on the next `restart`, which ends the sandboxes
of running tasks (they are recreated when a task continues).

Rules for `<cidr>`:

- It has the form `a.b.0.0/16`. Other prefix lengths are refused.
- It is a private range: `10.0.0.0/16`–`10.255.0.0/16`, `172.16.0.0/16`–`172.31.0.0/16`, or `192.168.0.0/16`.
- It doesn't overlap a Docker network of another project. `net set` checks this and names the network.
- It must not be a range your intranet uses. The script can't know that, so check it yourself. Also avoid
  `10.250.0.0/16` and `10.251.0.0/16`, which the lab uses.

How the range is used:

| Part of the range | Used for |
|---|---|
| `a.b.0.0/24` | `artex_default` (the stack's default network) |
| `a.b.1.0/24` | `artex_runner-net` |
| `a.b.2.0/24` | `capture-net` |
| `a.b.128.0/17` | `egress-net` and one network per task, each the next free `/24` (128 in all) |

The runner image must include the option. After you pull the change that added it, run `./run.sh build` once.

### `net clear`

Removes `ARTEX_NET_POOL` from `.env`. After `./run.sh restart` Docker picks the subnets again. `egress-net` and
existing task networks keep their subnets until you remove them (`docker network rm egress-net`).

## Lab

```bash
./run.sh lab up
./run.sh lab down
./run.sh lab status
```

| Parameter | What it does |
|---|---|
| `up` | Builds and starts the lab: Juice Shop at `10.250.0.10:3000` and a weak SSH server at `10.250.0.11:22`, then prints the addresses and the scope entries to approve |
| `down` | Stops and removes the lab. Its state is reset on the next `up` |
| `status` | Shows the lab containers and whether both targets answer. This is the default when you give no parameter |

The lab is a separate Compose project (`docker-compose.lab.yml`). `stop`, `restart` and `uninstall` don't touch
it. See [LAB-TESTING.md](LAB-TESTING.md).

## Settings `run.sh` reads and writes

All of these are in `.env` in the repository root.

| Setting | Written by | Meaning |
|---|---|---|
| `POSTGRES_PASSWORD` | `install` (random, once) | Database password. Keep `.env` and the `artex_pgdata` volume together |
| `ARTEX_RUNNER_TOKEN` | `install` (random, once) | Shared secret between the panel and the runner |
| `ARTEX_WORKER_IMAGE` | `build` | Sandbox image for agent commands; `build` sets `artex-worker-full:local` |
| `ARTEX_NET_POOL` | `net set`, `--net`, removed by `net clear` | Address range of ARTEX's Docker networks. Unset: Docker chooses |

From `ARTEX_NET_POOL` the script derives four values on every run and hands them to Compose. Don't set them
yourself: `ARTEX_NET_DEFAULT_SUBNET`, `ARTEX_NET_RUNNER_SUBNET`, `ARTEX_NET_CAPTURE_SUBNET` (used by
`docker-compose.netpool.yml`) and `ARTEX_TASK_NET_POOL` (read by the runner).

Other settings in `.env` (for example `ARTEX_TASK_DNS`, `ARTEX_BIND_ADDR`) are read by Compose, not by
`run.sh`. They are described in `.env.example`.

## Compose files it uses

| File | When |
|---|---|
| `docker-compose.yml` | Always |
| `docker-compose.desktop.yml` | Automatically on macOS and Windows (Docker Desktop). Without it the agent-isolation self-test fails |
| `docker-compose.netpool.yml` | When `ARTEX_NET_POOL` is set |
| `docker-compose.lab.yml` | Only for the `lab` commands |

To run Compose by hand with the same files on a Mac and no address range:

```bash
docker compose -f docker-compose.yml -f docker-compose.desktop.yml ps
```

With an address range set, prefer `run.sh`: the overlay needs the derived subnet values.

## Exit status

`0` on success. `1` when a check fails, a command is unknown, the console doesn't answer in time, or
`net check` finds a clash.
