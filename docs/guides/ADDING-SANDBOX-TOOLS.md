# Adding a tool to the sandbox (and teaching the agents to use it)

Yes: you can install almost any command-line tool in the agents' sandbox and write a skill that
tells the agents when and how to use it. This guide explains the process step by step, with a
worked example.

Related: [SANDBOX-TOOLKIT.md](SANDBOX-TOOLKIT.md) (what's installed today) and
[GETTING-STARTED.md](GETTING-STARTED.md) (concepts).

---

## Overview

```
1. Check the tool fits the sandbox  →  2. Add it to Dockerfile.worker-full  →  3. Rebuild
        →  4. Test it under the sandbox lockdown  →  5. Document it in a skill  →  6. Restart and verify
```

| Step | File or command |
|---|---|
| Install the tool | `Dockerfile.worker-full` |
| Optional helper script | `sandbox-tools/<name>` |
| Rebuild the sandbox image | `./run.sh build` |
| Teach the agents | `skills/sandbox-toolkit/SKILL.md` (or a new `skills/<name>/SKILL.md`) |
| Install the skill and restart | `./run.sh restart` |

Why there's no "install it at runtime" option: the sandbox's filesystem is read-only, and it can
only reach approved targets, not the internet. So every tool, and every data file it needs
(templates, signatures, wordlists), must be **baked into the image at build time**.

---

## 1. Check that the tool fits the sandbox

The agents run tools in a locked-down container. A tool works there only if it can live with these
limits:

| Sandbox limit | What it means for a tool |
|---|---|
| Runs as user `10001`, not root | No `sudo`, and no tool that insists on running as root |
| No Linux capabilities | No raw sockets: no SYN scans, ping/ICMP, packet sniffing, or ARP |
| Network only through the task proxy (TCP) | The tool must support an HTTP or SOCKS proxy, or work under the `pc` wrapper (proxychains). **No UDP.** |
| No internet access | No downloading updates, templates or plugins while running. Bake them into the image, and switch off auto-update. |
| Read-only filesystem | The tool may write only to `/workspace` (task files), `/tmp` (512 MB, no executables) and `$HOME` (128 MB) |
| No inbound connections | No reverse shells, callbacks or listeners that the target must connect back to |
| 2 GB RAM, 2 CPUs per task | Very heavy tools (big Java GUIs, browsers) may struggle |

**Good fits:** web and API scanners, TLS checkers, fuzzers, password-auditing tools, protocol
clients, parsers, Python libraries.
**Poor fits:** network sweepers that need raw packets, UDP scanners, anything with a GUI, anything
that phones home to work.

### Supply-chain checks (do these first)

You're adding code that runs next to your test data:
- **Use the official source**: the vendor's site, the project's GitHub releases, Debian packages,
  or PyPI.
- **Pin an exact version**: a release tag, a commit, or `package==1.2.3`. Never "latest".
- **Verify downloads with a SHA-256 checksum** (the build must fail if it doesn't match).
- **Check the licence** allows your use, especially for commercial tools.
- **Read install scripts** before running them in the build.

---

## 2. Add it to `Dockerfile.worker-full`

The file is built in layers. **Add new tools in a new `RUN` block just above the
`# ---- wrappers ---` section near the end.** Docker then reuses everything above it, and the
rebuild takes minutes instead of half an hour.

Pick the pattern that matches how the tool is distributed.

### a) Debian package (simplest)

```dockerfile
# ------------------------------------------------------------- my tool ---
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends <package> \
 && rm -rf /var/lib/apt/lists/* \
 && <tool> --version
```

The last line is a **smoke test**: if the tool doesn't start, the build fails now, not during a
task.

### b) Release download, pinned and checksum-verified

Worked example: **testssl.sh**, a TLS/SSL configuration checker. **It's installed in this fork**:
the block below is the real one from `Dockerfile.worker-full`, and it was tested end to end.

```dockerfile
# -------------------------------------------------------------- testssl.sh ---
ARG TESTSSL_VERSION=3.2.5
ARG TESTSSL_SHA256=23bb53d50ae093b89631e9fff547c087f632bf35f7a3d7dc78dd4ffff56cd779
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends bsdextrautils \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL -o /tmp/testssl.tgz \
      "https://github.com/testssl/testssl.sh/archive/refs/tags/v${TESTSSL_VERSION}.tar.gz" \
 && echo "${TESTSSL_SHA256}  /tmp/testssl.tgz" | sha256sum -c - \
 && mkdir -p /opt/testssl \
 && tar -xzf /tmp/testssl.tgz -C /opt/testssl --strip-components=1 \
 && rm -f /tmp/testssl.tgz /opt/testssl/bin/openssl.* \
 && printf '#!/bin/sh\nexec /opt/testssl/testssl.sh "$@"\n' > /usr/local/bin/testssl \
 && chmod 0755 /usr/local/bin/testssl \
 && { testssl --version > /tmp/ts.txt 2>&1 || true; } \
 && grep -q "3.2.5" /tmp/ts.txt && rm -f /tmp/ts.txt
```

To get the checksum for a version, download the same file once on your Mac and hash it:

```bash
curl -fsSL -o /tmp/t.tgz https://github.com/testssl/testssl.sh/archive/refs/tags/v3.2.5.tar.gz
shasum -a 256 /tmp/t.tgz
```

What building and testing it taught us:

- **Check the dependencies inside the image.** testssl.sh needs `bash`, `openssl`, `dig` and
  `hexdump`. Only `hexdump` was missing (Debian package `bsdextrautils`). To check, run
  `docker run --rm --entrypoint bash artex-worker-full:local -c 'command -v hexdump'`.
- **Read the tool before you trust it.** A quick search of the script showed that it contacts
  outside services (OCSP, CRL, pwnedkeys.com) only with `--phone-out`, which is off by default. The
  skill forbids it.
- **Drop what doesn't apply.** The tarball bundles x86 OpenSSL binaries. On your arm64 Docker they
  can't run, so the block deletes them, and testssl uses the system OpenSSL.
- **The smoke test must be able to fail.**
  - `testssl --version | grep -q …` fails the build by itself: `grep -q` stops reading early, and
    with `pipefail` that counts as an error (exit code 141).
  - Ending the block with `…; grep …; rm …` never fails, because only the last command's exit code
    counts.
  - The form above writes to a file first, then checks it with `&&`.
- **Check the proxy option against the sandbox.** `--proxy auto` reads the lowercase
  `https_proxy` variable, which the sandbox sets. So the skill tells the agents to always pass it.

Test result: under the full sandbox lockdown, and through ARTEX's real egress proxy, a full scan of
an HTTPS test server took 48 seconds. It made 27 allowed connections and wrote a 178-entry JSON
report. It flagged the self-signed certificate, the missing SAN and the missing OCSP/CRL. The
matching skill is `skills/tls-audit/SKILL.md`.

### c) Python tool from PyPI, pinned

```dockerfile
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3-pip \
 && rm -rf /var/lib/apt/lists/* \
 && python3 -m pip install --no-cache-dir --break-system-packages '<package>==<version>' \
 && <tool> --version
```

Prefer a Debian package (`python3-<name>`) when one exists. Use pip only for tools Debian
doesn't have, always with an exact version.

### d) Go or other single binaries

Use the same pattern as (b): download the release for **linux/arm64** (your Mac's Docker
architecture), verify the checksum, and install it into `/usr/local/bin`.

### Rules for every block

- Put the tool under `/opt/<name>` or `/usr/local/bin`. **Don't put it in `/workspace`**: that's
  replaced by the task folder at runtime.
- If it needs data files (templates, signatures), download them in the build too, and point the
  tool at them with an `ENV` line in the final `ENV` block.
- Turn off auto-update or telemetry (often an env var or a config file). It would fail without
  internet, and it shouldn't try.
- Keep the smoke test (`--version`, `-h`). If a tool's `--help` exits with a non-zero code, test
  it another way, as the ExploitDB block does.

### Optional: a helper script for proxy settings

Some tools ignore the proxy environment variables. Instead of explaining proxy flags to the agents
every time, write a small wrapper in `sandbox-tools/` (it's copied to `/usr/local/bin`). The
existing `sandbox-tools/zap` is an example: it reads `HTTP_PROXY` and passes it on in the tool's
own format. Add the new file to the `chmod 0755` line in the wrappers block.

For tools with no proxy support at all, the agents can run them under `pc`
(proxychains): `pc <tool> <args>`. No extra work is needed for that.

---

## 3. Rebuild the sandbox image

```bash
./run.sh build
```

This rebuilds all ARTEX images, including `artex-worker-full:local`. Unchanged layers are reused.
If the build fails, the error is in the new block: usually a wrong checksum, a missing dependency
or a failed smoke test.

To rebuild only the sandbox image, which is faster while you experiment:

```bash
docker build -f Dockerfile.worker-full -t artex-worker-full:local .
```

---

## 4. Test it under the real sandbox lockdown

Run the tool with the same restrictions the runner applies to tasks:

```bash
docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges \
  --user 10001:10001 --network none \
  --tmpfs /tmp:rw,noexec,nosuid,size=512m \
  --tmpfs /home/exec:rw,nosuid,size=128m,uid=10001,gid=10001,mode=0700 \
  artex-worker-full:local bash -c 'testssl --version | head -3'
```

If it fails here, it'll fail in a task too. Common causes:
- **"Read-only file system"**: the tool writes to its install folder or a fixed path. Point its
  cache or config at `/tmp` or `$HOME`, through an env var or a wrapper.
- **"Permission denied"**: files under `/opt/<name>` aren't readable by user 10001. The final
  `chmod -R a+rX /opt` in the wrappers block normally fixes this. Check the tool lives under
  `/opt` or `/usr/local`.
- **"Operation not permitted"**: the tool needs raw sockets or root. It doesn't fit the sandbox.

### Test the network path

To check the tool really reaches a target through the task proxy, test it against the lab during
a real task: start a task on the lab target and ask the agent to run the tool. Watch for `allow`
lines in the task's **Task egress** card. A tool that bypasses the proxy can't connect at all,
because the sandbox has no other route.

---

## 5. Teach the agents: write a skill

A **skill** is a Markdown file (`SKILL.md`) that the agents read when they need it. Without one,
the agents don't know a tool is installed, and they'll often guess the wrong flags or forget the
proxy.

### Option A: add it to the existing `sandbox-toolkit` skill (recommended for single tools)

Edit `skills/sandbox-toolkit/SKILL.md`:
1. **Add the tool to the `description:` line** at the top. That line is what the agents see when
   deciding which skill to open.
2. **Add a row to the matching table** (web, network, exploitation, wordlists), with the command,
   what it's for, and any proxy or sandbox gotchas.

Example row:

```markdown
| `testssl --proxy auto <host>:443` | TLS/SSL configuration: protocols, ciphers, certificate, known TLS weaknesses. `--proxy auto` takes the proxy from the environment. Add `--quiet --jsonfile /workspace/tls.json` for a machine-readable report. |
```

### Option B: a new skill (for a tool with its own workflow)

Create `skills/<name>/SKILL.md`, for example `skills/tls-audit/SKILL.md`:

```markdown
---
name: tls-audit
description: "Invoke this skill to audit a target's TLS/SSL configuration with testssl.sh in the task sandbox: protocols, ciphers, certificates and known TLS weaknesses. Use it when an approved target serves HTTPS or another TLS service."
---

# tls-audit: checking TLS configuration with testssl.sh

## When to use
Any in-scope host with a TLS port (443, 8443, 993, 465…).

## How to run
`testssl --proxy auto --quiet --jsonfile /workspace/tls-<host>.json <host>:<port>`

- The sandbox has no direct network; `--proxy auto` sends the scan through the task proxy.
- One host:port per run. Expect a few minutes per host.

## Reading the results
- Report protocols older than TLS 1.2, weak ciphers, expired or mismatched certificates.
- Quote the exact lines from the JSON report as evidence.

## Do not
- Do not scan hosts outside the approved scope.
```

Tips for a good skill:
- **The `description` matters most.** Say *what* the tool does and *when* to use it, in one
  sentence or two, starting with "Invoke this skill…" like the bundled skills.
- **Give a copy-paste command line** that already includes the proxy option and an output file in
  `/workspace`.
- **List the sandbox gotchas**: proxy, read-only paths, runtime, output size.
- **Say what counts as evidence**, so findings carry proof.
- Keep it short. The agents read it in the middle of a task.

Then register the new skill in `run.sh`, so it gets installed:

```bash
LOCAL_SKILLS=(sandbox-toolkit tls-audit)
```

---

## 6. Install the skill and verify

```bash
./run.sh restart
```

On start, `run.sh` copies every skill in `LOCAL_SKILLS` into ARTEX, updating it when the file
changed. It also enables the skill for the agents that run commands: **worker**, **pentest** and
**retester**. If you turned a skill off on the skills page, it stays off. The restart prints
`skill installed/updated: <name>` when something changed.

Then check:
1. **The skills page** (<http://localhost:8787/system/skills>) lists the skill, enabled for the
   worker and pentest agents.
2. **A lab task uses it.** Start a task on a lab target with a goal that calls for the tool, e.g.
   *"Audit the TLS configuration of …"*. In the intent's transcript, look for `Skill` → your skill,
   then `Bash` → your tool.
3. **Task egress** shows `allow` lines to the target while the tool runs.

The Juice Shop lab serves plain HTTP. To try a TLS tool, add an HTTPS target to the lab, and remember
to publish its port (see "Adding more lab targets" in [LAB-TESTING.md](LAB-TESTING.md)).

---

## 7. Keep it in your fork

```bash
git add Dockerfile.worker-full skills/ sandbox-tools/ run.sh
git commit -m "sandbox: add <tool> and its skill"
git push
```

On another computer, `git clone` + `./run.sh install` then builds the image with your tool and
installs the skill automatically.

---

## Updating or removing a tool

- **Update:** change the version and checksum `ARG`s, then `./run.sh build && ./run.sh restart`.
- **Remove:**
  1. Delete the block from `Dockerfile.worker-full`, and the tool's row or skill.
  2. Remove the skill from `LOCAL_SKILLS`.
  3. Rebuild.
  4. On the skills page, switch the skill off. Removing it from `LOCAL_SKILLS` stops updates but
     doesn't delete the copy already installed in ARTEX.

---

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Build fails at `sha256sum -c` | The checksum doesn't match: wrong version, or the file changed upstream. Re-download, re-hash, and find out why before updating the checksum. |
| Build fails at the smoke test | A missing dependency, or the tool returns non-zero for `--version`. Run the image interactively (`docker run --rm -it --entrypoint bash artex-worker-full:local`) and try it. |
| Works in the build, fails in the lockdown test | Read-only paths or permissions (section 4). |
| Agents never use the tool | The skill's `description` doesn't match the job. Make it say when to use the tool. Check the skill is enabled on the skills page. Give a goal that needs it. |
| Agents use it but every connection fails | The tool ignores the proxy. Use its proxy flag in the skill's command line, write a wrapper, or tell the agents to run it under `pc`. |
| `skill installed/updated` never appears | The skill isn't in `LOCAL_SKILLS`, or `skills/<name>/SKILL.md` is missing or misnamed. |
| The rebuild takes 30+ minutes | The new block was placed early in the file, so every later layer rebuilds. Move it just above the wrappers section. |
