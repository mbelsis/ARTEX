# ARTEX sandbox toolkit: full pentest tools inside the isolated worker

This guide explains how the AI agents get a full pentest toolkit **without weakening ARTEX's isolation**,
which files make it work, how to build, update and verify it, and what the tools can and cannot do
inside the sandbox.

---

## 1. Why this exists

ARTEX runs with `ARTEX_SANDBOX=required` (the secure default). Every command an AI agent runs goes
into a **separate, locked-down container per task** (the *worker*), not into the main `artex` container:

| Worker sandbox property | Effect |
|---|---|
| Read-only root filesystem | Nothing can be installed or changed at runtime |
| Runs as uid 10001, `cap_drop ALL`, `no-new-privileges` | No root, no raw sockets |
| Own internal network, **no default route** | No direct internet access |
| Every connection through the task's **egress proxy** | Only operator-approved targets are reachable, all traffic is logged/recorded |
| 2 GB RAM, 2 CPUs | Bounded resource use |

The stock worker image (`artex-worker:local`) only has basic tools (bash, curl, python3, ffuf, a
limited nmap). The big scanners in the main `artex` image are **not usable by agents** in this mode.

The fix: a second worker image, **`artex-worker-full:local`**, that adds the toolkit. ARTEX
is pointed at it with one setting. The sandbox restrictions above come from the runner, not
the image, so they stay exactly the same.

---

## 2. What is installed

### From the main ARTEX image (same pinned, checksum-verified binaries)
| Tool | Version | Purpose |
|---|---|---|
| nuclei + 14,104 templates | 3.11.1 | Template-based vulnerability scanning |
| httpx | pinned | HTTP probing / fingerprinting |
| katana | pinned | Crawling |
| subfinder | 2.17.0 | Passive subdomain discovery |
| dalfox | pinned | XSS scanning |
| sqlmap | 1.9.9 | SQL injection |

### Added
| Tool | Version | Source / verification | Purpose |
|---|---|---|---|
| **OWASP ZAP** | 2.17.1 | GitHub release, SHA-256 checked against ZAP's official manifest | Web app scanning (spider + active scan), headless |
| **Metasploit Framework** | 6.5.15 | Rapid7 signed apt repo, signing key fingerprint asserted | Exploitation framework |
| **ExploitDB / searchsploit** | commit `37cb0cf6` | GitLab archive, SHA-256 pinned | Offline exploit search |
| **Nikto** | 2.6.1 | GitHub tag, commit pinned | Web server scanner |
| **testssl.sh** | 3.2.5 | GitHub release tarball, SHA-256 pinned | TLS/SSL configuration checker (skill: `tls-audit`) |
| **SecLists** (subset, 1.3 GB) | rev `081acf43` | GitHub, commit pinned | Wordlists |
| impacket (51 commands) | 0.10.0 | Debian + upstream examples, SHA-256 pinned | AD / SMB / Kerberos |
| hydra, ncrack | Debian | Debian apt | Online credential testing |
| john | Debian | Debian apt | Offline hash cracking |
| ssh-audit, sshpass, whois | Debian | Debian apt | SSH auditing / helpers |
| real nmap 7.93 + proxychains | Debian | Debian apt | Version detection through the proxy (`pc`) |
| Java 17 (for ZAP), Perl modules (for Nikto) | Debian | Debian apt | Runtimes |

SecLists subset: `Discovery/Web-Content`, `Discovery/DNS`, `Discovery/Infrastructure`, `Fuzzing`,
`Passwords/Common-Credentials`, `Passwords/Default-Credentials`, `Usernames`.

### Helper commands (written for this sandbox)
| Command | What it does |
|---|---|
| `pc <command>` | Runs any tool through the task's SOCKS proxy (proxychains), for tools that ignore proxy settings. Example: `pc /usr/bin/nmap -sT -Pn -n -sV -p 22,80 10.0.0.5` |
| `zap-scan <url> [report]` | One-shot ZAP spider + active scan, HTML report into `/workspace` |
| `zap [options]` | Headless ZAP, home in `/workspace/.zap`, outbound via the task proxy, 1 GB heap |
| `sqlmap` | Wrapper (sqlmap expects `python`, the sandbox has `python3`) |
| `impacket-<name>` | Wrappers for all impacket example scripts |

---

## 3. What is deliberately NOT included

| Tool | Why not |
|---|---|
| **Burp Suite** | A desktop GUI application. Community Edition has no headless/automation mode, and Pro needs a paid license per user. An AI agent in a headless sandbox cannot drive it. ARTEX's own **recording MITM proxy** already does Burp's proxy job (every agent request/response is captured as evidence), and **ZAP** covers automated scanning. |
| **OpenVAS / Greenbone** | Not a single tool but a server stack (gvmd, ospd-openvas, redis, PostgreSQL, a feed of several GB that takes hours to sync, 4+ GB RAM). It can't run inside a per-task 2 GB read-only sandbox, and it scans targets **directly**, which would bypass ARTEX's scope-enforcing egress proxy and break the isolation this setup keeps. If needed, run Greenbone's official Community Containers as a separate, manually operated scanner. |
| arp-scan, fping, netdiscover, masscan-style raw scans | Need raw sockets (`NET_RAW`) and a real network route; the sandbox has neither by design. |

---

## 4. Files involved (all local additions, not part of upstream ARTEX)

| File | Role |
|---|---|
| `Dockerfile.worker-full` | Builds `artex-worker-full:local` FROM the stock worker + main image |
| `sandbox-tools/pc`, `sandbox-tools/zap`, `sandbox-tools/zap-scan` | Helper commands copied into the image |
| `skills/sandbox-toolkit/SKILL.md` | Tells the AI agents what's installed and how to use it through the proxy |
| `.env` → `ARTEX_WORKER_IMAGE=artex-worker-full:local` | Makes the runner start task sandboxes from the full image |
| `run.sh` | Builds the image, sets the `.env` line, installs and enables the skill |

---

## 5. Install / build steps

### Automatic (recommended)
Everything is part of `run.sh`:

```bash
./run.sh install      # fresh install: .env + all images incl. the full worker + start
# or, on an existing install:
./run.sh build        # rebuilds all images incl. artex-worker-full:local, sets ARTEX_WORKER_IMAGE
./run.sh restart      # applies the new sandbox image + installs the skill
```

What `./run.sh build` now does, in order:
1. Builds `artex` and `artex-runner`.
2. Builds the stock `artex-worker` and `artex-egress-proxy`.
3. Builds **`artex-worker-full:local`** from `Dockerfile.worker-full` (~10–15 min the first time; about 5.6 GB).
4. Writes `ARTEX_WORKER_IMAGE=artex-worker-full:local` into `.env`.

What `./run.sh start` / `restart` now also does:
- Prints which sandbox image is active: `agent sandbox image: artex-worker-full:local (full toolkit)`.
  If it says *stock*, run `./run.sh build` and `./run.sh restart`.
- Copies `skills/sandbox-toolkit` into the `artex_skills` volume (root-owned, read-only for agents,
  as ARTEX's isolation check requires) whenever the file changed.
- Enables the skill for the **Worker**, **Penetration Testing** and **Vulnerability Retest** agents,
  once. If you switch it off later in the UI, it stays off.

### Manual equivalent
```bash
docker compose build artex artex-runner
docker compose --profile build-only build artex-worker artex-egress-proxy
docker build -f Dockerfile.worker-full -t artex-worker-full:local .
echo 'ARTEX_WORKER_IMAGE=artex-worker-full:local' >> .env
./run.sh restart
```

> **Order matters:** `artex-worker-full` is built *from* `artex:local` and `artex-worker:local`,
> so those must be built first. `./run.sh build` handles this.

> **Disk:** the full set of images needs roughly 15–20 GB including build cache.

---

## 6. Verifying it works

### Quick check
```bash
./run.sh status
./run.sh start | grep sandbox     # → agent sandbox image: artex-worker-full:local (full toolkit)
```

### Tool self-test under real sandbox restrictions
This runs the image with the same lockdown the runner uses (read-only, no capabilities, uid 10001, no network):

```bash
docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges \
  --user 10001:10001 --network none \
  --tmpfs /tmp:rw,noexec,nosuid,size=512m \
  --tmpfs /home/exec:rw,nosuid,size=128m,uid=10001,gid=10001,mode=0700 \
  artex-worker-full:local bash -c '
    nuclei -version; sqlmap --version; nikto -Version; searchsploit -t vsftpd 2.3.4 | head -5
    zap -cmd -version 2>/dev/null | tail -1; msfconsole -q -n -x "version; exit" | tail -3
    impacket-GetUserSPNs -h | head -1; ls /opt/seclists'
```

Results at the time of writing: all tools start correctly; no setuid files in the image.

### During a real task
While a task runs, its sandbox container should use the full image:
```bash
docker ps --filter label=artex.component=worker --format '{{.Image}}  {{.Label "artex.task"}}  {{.Status}}'
# expected image column: artex-worker-full:local
```

### Enabling more skills for the agents (optional)
ARTEX ships other skills (`nuclei-scan`, `bbot-recon`, `api-security`, …) that are **off by default**.
Turn on the ones you want in the web console under the agent/skill settings (**System → Skills**
or the agent's page). `nuclei-scan` is now useful, because nuclei is in the sandbox.

---

## 7. How the tools reach targets (the proxy)

The sandbox has no network route; the only way out is the task's egress proxy:

| Kind of tool | How it gets out | Recorded as evidence? |
|---|---|---|
| HTTP tools that respect `HTTP_PROXY` (nuclei, httpx, katana, dalfox, ffuf, curl, python requests) | Automatically | **Yes** (recording proxy) |
| sqlmap / nikto / ZAP | `--proxy="$HTTP_PROXY"` / `-useproxy "$HTTP_PROXY"` / the `zap` wrapper does it | **Yes** |
| Non-HTTP tools (real nmap `-sV`, hydra, ncrack, impacket, ssh, Metasploit modules) | `pc <command>`, or Metasploit `set Proxies socks5:<host>:<port>` | Connection logged in the egress audit, not as HTTP evidence |

The proxy enforces scope: anything not approved in the task's **Scope** is refused. A refused
connection looks like a closed or filtered port, so treat it as *inconclusive*.

---

## 8. Limitations inside the sandbox

| Limitation | Consequence |
|---|---|
| No inbound connections | **Metasploit reverse payloads, reverse shells and OOB callbacks can't connect back.** Use `check`, auxiliary modules or bind payloads. |
| No raw sockets | No SYN/UDP/ICMP scans, no OS detection. Use the ARTEX `nmap` shim for ports, `pc /usr/bin/nmap -sT -sV` for versions. |
| 2 GB RAM | ZAP (1 GB heap) and Metasploit (~0.5 GB) work, but not both at full load at the same time. |
| `/home/exec` is a 128 MB tmpfs, `/tmp` is `noexec` | Large outputs go in `/workspace`. ZAP keeps its home in `/workspace/.zap`. |
| Read-only image | No `apt install` / `pip install` / `msfupdate` / nuclei template update at runtime. Rebuild the image instead. |
| Metasploit first start | "Initial Setup" runs on every new sandbox (its home is a fresh tmpfs) and adds a few seconds. No database (search still works). |
| Speed through the proxy | Version scans and ZAP active scans are slower than on a normal network; keep port lists and scope tight. |

---

## 9. Updating the tools

To add a **new** tool and a skill for it, see [ADDING-SANDBOX-TOOLS.md](ADDING-SANDBOX-TOOLS.md).


| What | How |
|---|---|
| Everything | `./run.sh build && ./run.sh restart` (Metasploit picks up Rapid7's latest nightly; others stay pinned) |
| Clean rebuild | `./run.sh build --no-cache && ./run.sh restart` |
| Bump ZAP / Nikto / ExploitDB / SecLists / impacket | Edit the `ARG` version + checksum/commit at the top of each block in `Dockerfile.worker-full`, then rebuild. For ZAP, take the SHA-256 from `https://raw.githubusercontent.com/zaproxy/zap-admin/master/ZapVersions.xml`. |
| nuclei, httpx, katana, sqlmap, … | Come from the main image: they update when upstream ARTEX bumps its pins and you rebuild |
| Skill text | Edit `skills/sandbox-toolkit/SKILL.md`, then `./run.sh restart` (re-installed automatically when changed) |

> If you `git pull` a newer ARTEX, these local files are untracked and will not conflict, unless
> upstream adds files with the same names.

---

## 10. Switching back to the stock sandbox

```bash
sed -i '' 's|^ARTEX_WORKER_IMAGE=.*|ARTEX_WORKER_IMAGE=artex-worker:local|' .env
./run.sh restart
```
Note that `./run.sh build` sets it back to the full image. Optionally reclaim 5.6 GB with
`docker image rm artex-worker-full:local`, but then `./run.sh start` will ask you to rebuild,
because it expects the full image.

---

## 11. Troubleshooting

| Symptom | Fix |
|---|---|
| `agent sandbox image: artex-worker:local (stock…)` | `./run.sh build`, then `./run.sh restart` |
| Agent says a tool is "not found" | The task started before the switch; start a new task. Check with `docker ps` (section 6) |
| Every connection refused / ports "inconclusive" | Target not approved in the task's **Scope**. Approve it there, not only in the approval pop-up |
| `pc: ALL_PROXY is not set` | Command ran outside a task sandbox (e.g. in a manual `docker run`). Normal in tests |
| ZAP killed / out of memory | Lower the heap: `ZAP_HEAP=768m zap-scan …`, and don't run Metasploit at the same time |
| `msfconsole` reverse payload never connects | Expected: no inbound connections. Use `check`/auxiliary modules or bind payloads |
| Build fails with `checksum mismatch` | An upstream file changed under the same version. Don't bypass it; re-verify the new file and update the pin |
| Build fails at Metasploit apt step | Rapid7 repo unreachable or key rotated; retry later, or check the new key's fingerprint before updating `MSF_KEY_FPR` |
| `could not install skill sandbox-toolkit` on start | Check `./run.sh logs`; the `artex` container must be running |
