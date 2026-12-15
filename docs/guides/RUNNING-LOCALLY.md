# Running ARTEX locally (macOS, Docker Desktop)

A guide to installing, running, rebuilding, reinstalling and removing ARTEX on this Mac with
`run.sh`. It covers what each command does, where your data lives, and the traps to avoid.

---

> New to ARTEX? Start with [GETTING-STARTED.md](GETTING-STARTED.md): the concepts, the screens, and a checklist for testing company applications.

## 1. Quick reference

Run every command from the `ARTEX` folder (`~/Documents/GitHub/ARTEX`).

| Task | Command |
|---|---|
| First-time install (create `.env`, build, start) | `./run.sh install` |
| Start ARTEX | `./run.sh` |
| Stop ARTEX (data kept) | `./run.sh stop` |
| Restart | `./run.sh restart` |
| Status | `./run.sh status` |
| Follow the server log | `./run.sh logs` |
| Show the first-time setup token | `./run.sh token` |
| Open the console | `./run.sh open` → <http://localhost:8787> |
| Rebuild the images (incl. the full sandbox toolkit) | `./run.sh build` (add `--no-cache` for a clean rebuild), then `./run.sh restart` |
| Remove ARTEX, **keep data** | `./run.sh uninstall` |
| Remove ARTEX **and all data** | `./run.sh uninstall --purge` (you must type `DELETE`) |
| Start / stop the vulnerable lab target (Juice Shop) | `./run.sh lab up` / `./run.sh lab down` (see "Testing against a lab target" below) |
| Check whether a Docker network overlaps a target | `./run.sh net check <ip-or-hostname>` |
| Put ARTEX's Docker networks in a range you choose | `./run.sh net set 10.210.0.0/16`, then `./run.sh restart` |
| Help | `./run.sh help` |

Every command and parameter is described in [RUN-SH-REFERENCE.md](RUN-SH-REFERENCE.md).

---

## 2. How the pieces fit together

ARTEX runs as a set of Docker containers built from five local images:

| Image | Size | Role |
|---|---|---|
| `artex:local` | ~7.8 GB | Main app: web console, AI planner and the bundled security tools (nmap, nuclei, sqlmap, bbot, Chromium, …) |
| `artex-runner:local` | ~170 MB | Starts and manages a sandbox container for each task |
| `artex-worker:local` | ~480 MB | The sandbox where the AI agents run commands |
| `artex-egress-proxy:local` | ~160 MB | Controls what the sandboxes can reach on the network |
| `artex-worker-full:local` | ~5.6 GB | **The sandbox actually used for tasks**: the worker plus the full pentest toolkit (ZAP, Metasploit, nikto, ExploitDB, SecLists, nuclei, sqlmap, …). See [SANDBOX-TOOLKIT.md](SANDBOX-TOOLKIT.md) |

`docker compose up` starts three long-running containers: `artex`, `artex-runner` and `postgres`
(the database). The worker and egress-proxy images are used on demand for each task.

### Where things are stored

| What | Where | Survives `uninstall`? | Survives `uninstall --purge`? |
|---|---|---|---|
| Containers | Docker | ✗ | ✗ |
| Images | Docker | ✗ (rebuild with `./run.sh build`) | ✗ |
| **Database**: findings, tasks, admin account, settings, saved API keys | Docker volume `artex_pgdata` | ✓ | ✗ |
| **Encryption and signing keys** (`secret.key`, `jwt.key`) | Docker volume `artex_keys` | ✓ | ✗ |
| Runtime data: traffic, transcripts, task files | Docker volume `artex_data` | ✓ | ✗ |
| Agent skills | Docker volume `artex_skills` | ✓ | ✗ |
| `.env` (database password, runner token) | `ARTEX/.env` on your Mac | ✓ | ✓ |
| `run.sh`, this document, the source code | `ARTEX/` on your Mac | ✓ | ✓ |

> Your data is in Docker **volumes**, not in the `ARTEX/data` folder. That folder is left over
> from the first start attempt and stays empty. You can ignore it.

---

## 3. First-time install

Prerequisites: Docker Desktop running and **at least 20 GB free disk space**. The build downloads
and assembles about 15–20 GB.

```bash
cd ~/Documents/GitHub/ARTEX
./run.sh install
```

What it does:

1. Starts Docker Desktop if it isn't running.
2. Creates `.env` from `.env.example` with a **random database password and runner token**
   (permissions `600`, readable only by you, and ignored by git). If `.env` already exists, it is kept.
3. Builds the five images (30–45 minutes the first time), including the full sandbox toolkit image. Every downloaded tool is pinned
   to a version and its SHA-256 checksum is verified.
4. Starts the stack and waits until <http://localhost:8787> answers.
5. Confirms **agent isolation: enabled (self-test passed)**, prints the **setup token** and opens the console.

Then in the browser:

1. Enter the setup token on the `/setup` page.
2. Create your admin password.
3. Go to **System → LLM** and add your Anthropic or OpenAI API key.

---

## 4. Day-to-day use

```bash
./run.sh          # start
./run.sh stop     # stop when you're done (the containers otherwise restart with Docker Desktop)
./run.sh status   # are the containers up, does the console answer?
./run.sh logs     # watch the server log, Ctrl-C to leave
```

### Testing against a lab target

`./run.sh lab up` starts OWASP Juice Shop 20.5.0, a deliberately vulnerable web shop, from
`docker-compose.lab.yml`. It runs as its own Compose project (`artex-lab`) and is not part of
ARTEX: `./run.sh stop` and `./run.sh uninstall` leave it alone.

| | Address |
|---|---|
| You, in the browser | <http://127.0.0.1:3000> |
| The ARTEX agents (task goal) | `http://10.250.0.10:3000` |
| Task Scope entry to approve | `10.250.0.10/32` |

Then, in the ARTEX console:

1. Create a task with a goal such as
   *Assess the web application at http://10.250.0.10:3000 for vulnerabilities.*
2. When the task asks for scope, approve `10.250.0.10/32`. Without it every request from the
   sandbox is refused (HTTP 403), even after you approve the target in the tool-call gate.
3. Watch the task's **Task egress** card: requests to `10.250.0.10:3000` show as `allow`.

**Why this address.** In sandbox mode the per-task egress proxy never opens its own networks
(`egress-net`, `capture-net`, the task network) or the gateway of any Docker bridge. That blocks
the usual tricks: a target on `egress-net` or on the host behind `172.17.0.1` or
`host.docker.internal` won't work. The lab has its own bridge network `artex-lab`
(`10.250.0.0/24`) in Docker's *routed* gateway mode, so the task proxy can reach `10.250.0.10`
directly, and the scope opens that one address and nothing else.

Checked on this machine: the real `artex-egress-proxy` with scope `10.250.0.10/32` returned 200
for Juice Shop and 403 for `example.com`. The audit log showed one `allow` line and one `deny` line.

**Safety.**
- The port is published on `127.0.0.1` only. Never change it to `0.0.0.0`, which would expose a
  vulnerable app to your network.
- The image is pinned by digest.
- The containers run with capabilities dropped and memory limits.
- Stop it with `./run.sh lab down` when you're done.

**Step-by-step guide:** see [LAB-TESTING.md](LAB-TESTING.md).

**More targets.** Add a service to `docker-compose.lab.yml` on the `lab` network with its own
`ipv4_address` (for example `10.250.0.12`; `.10` is Juice Shop and `.11` the weak SSH server), then approve that `/32` in the task's scope.
DVWA (`vulnerables/web-dvwa`) is a common second target.

### Why you should always use `run.sh` (or the overlay) on a Mac

On Docker Desktop, folders shared from the Mac into a container **don't enforce file permissions**.
If ARTEX used them, the sandboxed AI agents could read and change ARTEX's secret keys. ARTEX checks
for this at startup and **refuses to start** (fail-closed), and the container then keeps restarting.

`run.sh` automatically adds the project's `docker-compose.desktop.yml` overlay, which keeps that
data in Docker volumes where permissions work. If you run Docker Compose by hand, always include it:

```bash
docker compose -f docker-compose.yml -f docker-compose.desktop.yml up -d
```

A plain `docker compose up -d` will crash-loop with `agent isolation self-test failed`.

---

## 5. Reinstalling: which case are you in?

### Case 1: only the containers were removed
For example after `./run.sh stop`, `docker compose down`, or deleting the containers in Docker Desktop.

```bash
./run.sh
```
Nothing is lost.

### Case 2: the images were removed (data kept)
For example after `./run.sh uninstall`, `docker image prune -a`, or deleting the images in Docker Desktop.

```bash
./run.sh build    # 15-30 min
./run.sh
```
Your findings, tasks, admin account and API keys are all still there.

### Case 3: full clean reinstall (all data wiped)

```bash
./run.sh uninstall --purge    # type DELETE to confirm
./run.sh install              # rebuild + start; prints a NEW setup token
```
Then create the admin account and add the LLM key again. The existing `.env` is reused,
which is fine because the new database is created with it.

### Case 4: the whole `ARTEX` folder was deleted too, or a new computer

Your copy lives in your own fork, **https://github.com/mbelsis/ARTEX**, which contains
upstream ARTEX plus `run.sh`, the sandbox toolkit and these guides.

```bash
cd ~/Documents/GitHub
git clone https://github.com/mbelsis/ARTEX.git
cd ARTEX
./run.sh install
```
Then, in the browser: setup token → admin password → LLM profile (see `DEEPSEEK-SETUP.md`).

If the old Docker volumes still exist but the old `.env` is gone, `./run.sh install` **stops on
purpose** (see trap 1 below). Either restore the old `.env`, or run `./run.sh uninstall --purge` first.

---

### Getting upstream ARTEX updates into your fork

```bash
git fetch upstream                 # upstream = github.com/BaaRai/ARTEX
git merge upstream/main            # your files are separate, so this merges cleanly
git push                           # update your fork
./run.sh build && ./run.sh restart
```
Review what changed upstream (`git log HEAD@{1}..HEAD`) before rebuilding; it is code
that will run with access to your targets and LLM key.

---

## 6. Traps to avoid

1. **Keep `.env` and the `artex_pgdata` volume together.**
   PostgreSQL saves its password only the first time the database volume is created. A new `.env`
   with a new password won't open an old database, and ARTEX can't connect. `run.sh install`
   refuses to create a new `.env` while `artex_pgdata` exists.

2. **Keep `artex_keys` and `artex_pgdata` together.**
   `artex_keys` holds the key that encrypts the API keys and secrets saved in the database. If you
   delete the keys but keep the database, those saved secrets become unreadable (re-enter them in
   the UI). Delete both or neither.

3. **General Docker cleanup can delete ARTEX data.**
   `docker volume prune` and `docker system prune -a --volumes` remove volumes that no container
   is using. If ARTEX is stopped at the time, **its data goes too**. Prefer the targeted commands:
   ```bash
   docker builder prune -af   # build cache only: safe
   docker image prune -af     # unused images only: ARTEX images need a rebuild if stopped
   ```

4. **Disk space.** The Mac disk is nearly full. A build on less than ~15 GB free may fail or
   fill the disk; `./run.sh build` warns and pauses 10 s in that case. After deleting a lot in
   Docker, macOS may show the space only once old Time Machine local snapshots are cleared, which
   it does automatically under pressure.

5. **Keep the console on localhost.** `.env` has `ARTEX_BIND_ADDR=127.0.0.1`. Don't change it
   to `0.0.0.0` unless you know who can reach this Mac on the network.

---

## 7. Backing up your data (optional)

Before a `--purge`, or as a routine backup:

```bash
mkdir -p ~/artex-backup
cp .env ~/artex-backup/

# database dump
docker compose -f docker-compose.yml -f docker-compose.desktop.yml exec -T postgres \
  sh -c 'pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB"' > ~/artex-backup/artex-db.sql

# keys and runtime data volumes
for v in artex_keys artex_data; do
  docker run --rm -v "$v":/v -v ~/artex-backup:/b alpine:3 tar czf "/b/$v.tgz" -C /v .
done
```

The project also ships `scripts/backup.sh` for a fuller backup and restore. See the upstream README.

---

## 8. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `artex` keeps restarting, log says `agent isolation self-test failed` | Started without the Desktop overlay. Use `./run.sh restart`. |
| `.env is missing` | Run `./run.sh install`, or restore your old `.env` (see trap 1). |
| `image … is missing` | Run `./run.sh build`. |
| `console did not answer within 120s` | `./run.sh logs` to see why. Check that ports 8787/8788 are free: `lsof -nP -iTCP:8787 -sTCP:LISTEN`. |
| ARTEX can't connect to its database after a reinstall | `.env` password doesn't match the old `artex_pgdata` (trap 1). Restore the old `.env`, or `./run.sh uninstall --purge`. |
| Saved API keys stop working | `artex_keys` was recreated (trap 2). Re-enter them under **System**. |
| Build fails with "no space left on device" | Free disk: `docker builder prune -af`, then `./run.sh build`. |
| An intranet target is refused (`egress denied … not in task scope CIDRs`, or `resolved only to disallowed/private/non-public address`) although its scope is approved | A Docker network overlaps the target's subnet. Run `./run.sh net check <target>`, then see [INTRANET-TARGETS.md](INTRANET-TARGETS.md#the-targets-subnet-clashes-with-a-docker-network). |
| `./run.sh token` shows a token but setup is already done | The old token is still in the container log; it is no longer valid or needed. |

---

## 9. Security notes (from the code review)

- No backdoors, credential stealers, telemetry or hidden outbound connections were found in
  ARTEX or its agent framework (`BaaRai/Norma`). Outbound traffic goes only to services you configure:
  your LLM provider, and optional web search and notification channels (off by default).
- The image build downloads tools from official sources (GitHub releases, Docker Hub, Debian, PyPI,
  npm, nodejs.org), pinned and checksum-verified. The exceptions are bbot's module extras
  (`bbot --install-all-deps`) and, in the optional reverse-engineering image, a jadx jar from a
  personal GitHub account (checksum-pinned).
- ARTEX is an **autonomous attack tool**. Point it only at targets you are authorised to test.
- `artex-runner` has access to the Docker socket, which is effectively root over Docker's VM. This is by design.
- Target data and captured traffic are sent to the LLM provider you configure.
- Optional features to leave off unless needed: the browser extension (it can capture cookies and
  login tokens on any site) and the Telegram chat bridge (remote control of the agent).
