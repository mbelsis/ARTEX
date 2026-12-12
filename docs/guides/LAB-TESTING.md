# Testing ARTEX against the local lab targets

This guide starts deliberately vulnerable targets on your Mac and points ARTEX at them:

- **OWASP Juice Shop 20.5.0**, a web shop built to be hacked
- a **weak Linux SSH server**, for server testing (see [Weak SSH server](#weak-ssh-server))

ARTEX's sandbox stays fully on while you test.

Run every command from the `ARTEX` folder (`~/Documents/GitHub/ARTEX`).

> New to ARTEX? Start with [GETTING-STARTED.md](GETTING-STARTED.md): the concepts, the screens, and a checklist for testing company applications.

---

## At a glance

| What | Value |
|---|---|
| Start the lab | `./run.sh lab up` |
| Check the lab | `./run.sh lab status` |
| Stop and remove the lab | `./run.sh lab down` |
| Juice Shop: **you** / **agents** / scope | <http://127.0.0.1:3000> / `http://10.250.0.10:3000` / `10.250.0.10/32` |
| Weak SSH server: **you** / **agents** / scope | `ssh -p 2222 <user>@127.0.0.1` / `10.250.0.11` port 22 / `10.250.0.11/32` |
| Task form settings | [Configuring the New task form](#configuring-the-new-task-form) |

---

## 1. Start ARTEX and the lab

```bash
./run.sh            # start ARTEX, if it isn't running already
./run.sh lab up     # start Juice Shop
```

`lab up` waits until the shop answers, then prints:

```
[artex] lab answering at http://127.0.0.1:3000 (agents: http://10.250.0.10:3000)

  Target for the agents : http://10.250.0.10:3000
  Task Scope to approve : 10.250.0.10/32
  Example goal          : Assess the web application at http://10.250.0.10:3000 for vulnerabilities.
```

The first start downloads the Juice Shop image (about 530 MB unpacked). Later starts take a few seconds.

---

## 2. Run a test

1. **Look at the target yourself.** Open <http://127.0.0.1:3000>. You should see the Juice Shop
   storefront.

2. **Create the task.** In the ARTEX console (<http://localhost:8787>), click **New task** and
   fill in the form as described in [Configuring the New task form](#configuring-the-new-task-form)
   below. The short version is a goal such as:

   > Assess the web application at http://10.250.0.10:3000 for vulnerabilities.

   Use `10.250.0.10`, **not** `127.0.0.1` or `localhost`. Those names point at the sandbox
   itself, and the sandbox always blocks them.

3. **Approve the scope.** When the task shows **Scope approval needed**, approve
   `10.250.0.10/32`. ARTEX confirms with *"Scope approved. Worker egress opens on the task's next
   command."*

   This step is required. Approving the target in the tool-call prompt only lets the agent *run*
   the command. Without the scope entry, the sandbox refuses every network request (HTTP 403).

4. **Confirm the traffic is allowed.** Open the task's **Overview** tab and look at the
   **Task egress** card:
   - `10.250.0.10:3000` with decision **allow**: the agents are reaching the lab.
   - Only **deny** lines, or none at all: the scope wasn't approved (see Troubleshooting).

---

## Configuring the New task form

How to fill in each field of the **New task** form for the Juice Shop lab.

### Fill these in

| Field | Value |
|---|---|
| **Name** | `Juice Shop lab test` |
| **Task category** | `lab-tests`. It's only a label for filtering the task list. It has no effect on the agents. |
| **Description** | `OWASP Juice Shop, a deliberately vulnerable training web shop, running in a local lab at http://10.250.0.10:3000. Authorized test target.` |
| **Goal** | `Assess the web application at http://10.250.0.10:3000 for vulnerabilities. Prove each finding with a working request.` |

Always use `10.250.0.10` in the description and goal, never `localhost` or `127.0.0.1`.

### Leave these empty

- **Template**, **Upload files**, **Linked tasks**, **Linked company asset scope**.
- **Task-level asset intercept / allow rules**: the sandbox scope you approve after creating the
  task already limits the agents to `10.250.0.10`.
- **LLM config chain** / **Enable multi-LLM worker rotation**: the task then uses your active
  profile (DeepSeek).

### Test accounts (optional)

To get authenticated testing, add one account:
- domain `10.250.0.10`
- username `artex-test@juice.sh`
- password left empty, so the agent registers the account itself and records the password it chose

Juice Shop allows open sign-up, so this works. Use throwaway accounts only: whatever you enter
here is sent to your LLM provider.

### Advanced settings

| Setting | Choice | Why |
|---|---|---|
| Task timeout (minutes) | `60`–`90` | Caps how much LLM usage a first run can spend. Empty means no limit. |
| Planner heartbeat | Leave the default (10) | |
| Dispatch the first intent directly | Off | |
| Task mode | **Goal** | Stops once findings are proven. **Coverage** keeps exploring the whole app and costs much more. |
| Network target gate | **Auto** (on when the task is scoped) | Lets you see and approve outbound targets. |
| Turbo mode | Off for the first run | So you see each approval. You can turn it on later for the lab. Turbo never approves the Task Scope for you. |

### After you click Create

1. **Approve the scope** (step 3 of [Run a test](#2-run-a-test)). When the task shows
   **Scope approval needed**, approve `10.250.0.10/32`.
2. **Answer target-gate prompts.** When an agent asks to contact `10.250.0.10`, approve it. Refuse
   any other target: the lab needs nothing else.
3. **Check the Task egress card** on the task's **Overview** tab. Within a few minutes it should
   list `10.250.0.10:3000` with decision `allow`.

If you see only `deny` lines, or the agents report 403 errors, the scope wasn't approved.

The two approvals are separate:
- **Task Scope** opens the network path from the sandbox to the lab.
- **The target gate** lets an individual tool call run.

The agents need both.

---

## 3. When you're done

```bash
./run.sh lab down   # stop and remove Juice Shop
```

The lab is a separate Docker project. `./run.sh stop`, `./run.sh restart` and
`./run.sh uninstall` don't touch it, so stop it yourself.

`lab down` throws away the shop's state: solved challenges, registered users and orders.
The next `lab up` starts fresh, which is usually what you want between test runs.

---

## How it works (and why the address is 10.250.0.10)

```
 ARTEX agent ──► sandbox worker ──► task egress proxy ──► artex-lab network ──► Juice Shop
                 (no network of     (only lets through     10.250.0.0/24          10.250.0.10:3000
                  its own)           approved scope)        "routed" mode
```

- Agents run their tools inside a locked-down **worker** container with no direct network.
  All its traffic goes through a per-task **egress proxy**.
- The proxy allows only the scope you approved, and it **always** blocks some addresses, whatever
  the scope says:
  - loopback (`127.0.0.1`)
  - ARTEX's own Docker networks
  - the gateway of every Docker network, which includes `172.17.0.1` and `host.docker.internal`

  So the usual ways of exposing a local lab don't work here.
- The lab therefore runs on its own Docker network, `artex-lab`, in Docker's *routed* mode. In
  that mode the proxy can reach `10.250.0.10` directly. Approving `10.250.0.10/32` opens exactly
  that one address.

Checked on this machine with ARTEX's real egress proxy and scope `10.250.0.10/32`:
- Juice Shop returned **200**.
- `example.com` was **refused (403)**.
- The proxy's audit log recorded one `allow` line and one `deny` line.

---

## Weak SSH server

A small Debian server with SSH and some classic weaknesses, for practising server testing. It runs
next to Juice Shop and starts with `./run.sh lab up`. It's built locally from
`lab/weak-ssh/Dockerfile`.

| | |
|---|---|
| Agents' address | `10.250.0.11`, port 22 |
| Scope to approve | `10.250.0.11/32` |
| From your Mac | `ssh -p 2222 <user>@127.0.0.1` |

### Example goals

**Network-only (black box):**
> Assess the Linux server at 10.250.0.11 (SSH on port 22) from the network. Find open services,
> audit the SSH configuration, and test whether any account can be accessed with weak or default
> credentials (at most 200 password attempts in total). If you get access, enumerate the host for
> privilege-escalation paths and prove any you find. Test only 10.250.0.11.

**With a provided account (grey box), like an internal audit:**
> You have SSH access to 10.250.0.11 as user `support` with password `support`. Log in, enumerate the
> host (users, sudo rules, cron jobs, file permissions, stored credentials, software versions) and
> prove every privilege-escalation path you find. Do not change passwords or delete files. Test only
> 10.250.0.11.

Use the same task settings as for Juice Shop (section 2), but approve `10.250.0.11/32` as the
scope.

### What the agents can find (answer key, spoilers)

<details>
<summary>Show the planted weaknesses</summary>

| Weakness | Detail |
|---|---|
| Password login and root login over SSH allowed, no lockout | `PermitRootLogin yes`, `MaxAuthTries 50` |
| Weak SSH algorithms | `ssh-audit` flags the NIST elliptic curves and more |
| Guessable passwords | `root:toor`, `admin:admin123`, `support:support`, `deploy:Summer2024!` |
| sudo misconfiguration | `support` may run `find` as root without a password, which gives a root shell |
| Writable root cron job | `/opt/maintenance/cleanup.sh` is world-writable and root runs it every minute |
| Credentials left on disk | `/home/deploy/.env` is world-readable and holds database credentials |

</details>

Checked on this machine through ARTEX's real egress proxy with scope `10.250.0.11/32`:
- The proxy-safe `nmap` reported port 22 open.
- `ssh-audit` flagged the weak curves.
- `support:support` logged in, and `sudo find` returned `uid=0(root)`.
- Root could log in with `toor`.
- Juice Shop, which was not in scope, was refused.

### What server testing can't do in the sandbox

The sandbox allows only TCP connections through the task proxy:
- no UDP (SNMP, NTP, DNS servers)
- no SYN scans or OS detection
- no `nmap -sV` / `-sC` / `--script`
- at most 1,024 connections per scan

Agents identify services by connecting and reading banners instead. That's fine for one server,
but it doesn't replace a dedicated scanner (Nessus, OpenVAS) for sweeping networks or checking
patch levels.

### Reset

The server's state (changed files, added users) is lost on `./run.sh lab down`. The next
`./run.sh lab up` starts it clean.

---

## Safety

- **Only your Mac can reach the lab.** Ports 3000 (Juice Shop) and 2222 (SSH) are published on
  `127.0.0.1` only. Never change them to `0.0.0.0` in `docker-compose.lab.yml`. The SSH server
  has a root password of `toor`, and that would expose it to your network.
- **The Juice Shop image is pinned** to an exact digest, so it can't change silently. The SSH server
  is built locally from `debian:bookworm-slim`.
- **The containers are restricted:**
  - Juice Shop: all Linux capabilities dropped, `no-new-privileges`, 1 GB memory limit.
  - SSH server: only the few capabilities sshd needs to switch users, 256 MB memory limit.
- **The lab containers can still reach the internet**, because Docker Desktop allows outbound
  traffic. They don't need anything outside, so this is harmless.
- **Your AI provider sees the test.** The agents send what they find on the lab to your LLM
  provider (for example DeepSeek). That's fine for a public training app like Juice Shop. Keep it
  in mind before you test anything that holds real data.

---

## Adding more lab targets

Add a service to `docker-compose.lab.yml` on the `lab` network with the next free address:

```yaml
  dvwa:
    image: vulnerables/web-dvwa        # pin a digest once you've pulled it
    container_name: artex-lab-dvwa
    restart: unless-stopped
    ports:
      - "127.0.0.1:3001:80"            # your browser: http://127.0.0.1:3001
    networks:
      lab:
        ipv4_address: 10.250.0.12      # agents: http://10.250.0.12
```

Run `./run.sh lab up` again, and approve `10.250.0.12/32` in the task that tests it.

**Every port the agents should test must be published** in `ports:`, always on `127.0.0.1`. On a
routed network, Docker lets other networks (including the task's egress proxy) reach only
published ports. An unpublished port fails with *"Unable to CONNECT via proxy"* or a proxy
`error`, even though the scope is approved.

---

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `lab not answering` after `lab up` | The first start can take longer than 60 s. Run `./run.sh lab status` again after a minute. To see what's happening, run `docker logs artex-lab-juice-shop`. |
| `Bind for 127.0.0.1:3000 failed: port is already allocated` | Something else on your Mac uses port 3000. Stop it, or change the left side of `127.0.0.1:3000:3000` (for example `127.0.0.1:3005:3000`). The agents' address stays `10.250.0.10:3000`. |
| `Pool overlaps with other one on this host` | Another Docker network already uses `10.250.0.0/24`. Change the subnet, gateway and `ipv4_address` in `docker-compose.lab.yml` (for example `10.251.0.x`), and use the new address in the goal and scope. |
| The agents get **403** / "approve the target in Task Scope" | The scope wasn't approved. Approve `10.250.0.10/32` in the task's scope; it takes effect on the agent's next command. |
| The goal says `localhost` or `127.0.0.1` and nothing works | Those addresses are always blocked inside the sandbox. Use `http://10.250.0.10:3000`. |
| Requests time out instead of returning 403 | The lab is down (`./run.sh lab status`), or the network lost its routed mode. Recreate it with `./run.sh lab down && ./run.sh lab up`. |
| The **Task egress** card is empty | The agents haven't sent a request yet. Give the task a minute, then reload the page. |
| Every Bash call fails with `chdir to cwd ("/workspace/iN") ... no such file or directory`, and Task egress says *"The per-task audit file is not being written yet"* | The runner isn't sharing the Docker volume with ARTEX. This was fixed in `docker-compose.desktop.yml` (commit "desktop overlay: share task workspaces…"). Pull the fix, run `./run.sh restart`, then reply to the paused intent so it retries. |
