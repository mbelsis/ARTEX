# Getting started with ARTEX

A beginner's guide: what ARTEX does, how to read its screens, how to learn it safely on the lab,
and what to do before you test your company's applications.

Related guides:
- [RUNNING-LOCALLY.md](RUNNING-LOCALLY.md): install, start, stop, rebuild, back up.
- [LAB-TESTING.md](LAB-TESTING.md): the Juice Shop lab, and how to fill in the New task form.
- [DEEPSEEK-SETUP.md](DEEPSEEK-SETUP.md): configuring a DeepSeek model profile.
- [OLLAMA-CLOUD-SETUP.md](OLLAMA-CLOUD-SETUP.md): configuring Ollama Cloud (or a local Ollama).
- [SANDBOX-TOOLKIT.md](SANDBOX-TOOLKIT.md): the tools the agents have inside the sandbox.
- [ADDING-SANDBOX-TOOLS.md](ADDING-SANDBOX-TOOLS.md): installing another tool and writing a skill for it.

---

## 1. The mental model

ARTEX is a team of AI agents that runs a penetration test for you. You give it a target and a
goal. It plans the work, runs real tools against the target inside an isolated sandbox, and
reports each vulnerability with proof.

```
You write a TASK  (target + goal)
   │
   ▼
PLANNER ─ turns your goal into GOALS: checkable outcomes,
   │      e.g. "every vulnerability is proven with a working request"
   │
   ├─ splits the work into INTENTS: one job each,
   │  e.g. "map the attack surface", "test injection", "test access control"
   ▼
WORKERS ─ one AI agent per intent. It runs tools (curl, sqlmap, nuclei, nikto…)
   │      inside the sandbox, which can only reach the scope you approved
   ▼
FINDINGS ─ each vulnerability with severity, explanation and proof (request + response)
```

You are the **operator**. ARTEX does the testing; you decide what it may touch, answer its
questions and judge its findings.

---

## 2. The words you'll see

| Term | What it means | What you do |
|---|---|---|
| **Task** | One engagement: a target, a goal, settings | Create it |
| **Goal** | The outcome the task works toward. The planner writes a checkable version under **Goal management**. | Read it to check the planner understood you. Edit it if not. |
| **Intent** | One unit of work given to one worker agent | Watch it, or read it afterwards to see what was tried |
| **Worker** | The agent carrying out an intent | Nothing |
| **Scope** (Test scope) | The addresses the sandbox may reach. Only entries **you** approve open the network. | **Approve once per task.** This is your main safety control. |
| **Target gate** | Asks before agents contact a host for the first time | Approve the target, refuse anything unexpected |
| **Turbo mode** | Approves target-gate prompts automatically (never the scope) | Leave off until you trust the setup |
| **Operation constraints** | Rules the planner must respect, e.g. "test only 10.250.0.10:3000" | Add your rules of engagement here |
| **Mutation lease** | Only one agent at a time may send requests that change the target: register, log in, post, order, delete | Nothing; agents queue for it automatically |
| **Needs attention** / **Operator input** | An agent is stuck and asks you a question; its intent pauses | Answer in the intent; it resumes |
| **Coverage** | Rough share of the discovered surface that has been tested | A guide, not a guarantee |
| **Task egress** | A log of every connection the sandbox made: `allow` or `deny` | Check it to confirm the agents stayed in scope |
| **Finding** | A reported vulnerability with proof | Verify it (section 5) |

---

## 3. Reading the task screen

The task page shows a lot. These are the parts that matter, roughly top to bottom:

| Panel | What to look at |
|---|---|
| **Task description & goal** | What you wrote. |
| **Goal management** | The planner's checkable version of your goal, and whether it is *In progress* or met. |
| **Operation constraints** | The limits the planner set for itself, such as "Testing is limited to …". Check they match your authorization. |
| **Task-level asset intercept / allow** | Optional allow/block rules. Usually empty. |
| **Target gate** / **Turbo mode** | Whether outbound targets need your approval. |
| **Asset test coverage** | How much of what was found has been tested. "Incomplete scan" means: a missing finding does not mean the app is clean. |
| **LLM token usage** | Calls and tokens per model. **This is your cost.** Watch it on the first runs. |
| **Test scope** | The entries that open the sandbox's network. Must show your target, approved. |
| **Task egress** | *Enforced allowlist* should be exactly your target. The decision list should be all `allow` lines to your target. A `deny` means an agent tried something outside scope, and the proxy blocked it. |
| **Heartbeat** | Whether the task is alive: engine state (*Exploring*), running workers, last activity. |
| **Running intents** | What each agent is doing right now. |
| **Needs attention** | Questions waiting for you. **Check this regularly**: a paused intent waits forever. |
| **Recent findings** | Vulnerabilities reported so far. |

### Messages that look alarming but are normal

| Message | Meaning |
|---|---|
| `Blocked by hook: [ARTEX platform control, not target defense] … mutation lease for host … is held by intent #32` | Another agent is currently changing data on the target, and this one must wait. It does read-only work meanwhile. Not an error. |
| `capability_shadow_warning: intent declares no capability gains` | An internal bookkeeping note. Ignore it. |
| `Terminal state: aborted_tools … operator_handoff` | The intent paused to ask you something. Answer it in **Needs attention**. |
| `sandbox egress empty: … none currently grant egress` (in the server log) | The task started before you approved the scope. It clears once you approve. |
| `planning error: local error: tls: bad record MAC` (in the server log) | A network hiccup talking to the model provider. The planner retries on its own. |

### Messages that need you

| Message | What to do |
|---|---|
| An agent asks you to run a command on your computer (e.g. `docker exec …`) | **Don't run it blindly.** It usually means something in the setup is broken. Find the cause first, then answer the agent. |
| HTTP **403** from the egress proxy / *"approve the target in Task Scope"* | Scope not approved. Approve it in **Test scope**. |
| `chdir to cwd ("/workspace/iN") … no such file or directory` | The sandbox can't see its working folder. See Troubleshooting in [LAB-TESTING.md](LAB-TESTING.md). |
| *"DNSLog is disabled; ask the operator to configure it"* (the agent wants an out-of-band callback, e.g. to prove SSRF) | Reply **unavailable**. ARTEX only accepts an Interactsh server with a real public domain. A public service would leak target details to a third party. Where the app returns what it fetched, ask for an in-band proof instead, e.g. *"Prove the SSRF in-band: make the server fetch an internal-only URL and show the returned content."* Blind issues then stay *untested*, which is the honest result. For company tests that need this, host your own Interactsh on a company domain and configure it under DNSLog in system settings. |
| The same question keeps coming back, or no activity for a long time | Read the intent's transcript. Then answer, or stop the task. |

---

## 4. Your role during a run

1. **At the start:** approve the scope. Check **Operation constraints** and **Goal management**
   match what you meant.
2. **During the run:** every 10–15 minutes, check **Needs attention**, **LLM token usage** and
   **Task egress**. Look for `deny` lines.
3. **At the end:** review every finding (section 5). Then stop the task if it's still running.

You don't need to read every intent. Open one only when it's stuck or when a finding looks
surprising.

---

### Why doesn't my task stop?

A task ends only when one of these happens:

1. **The planner judges the goal is met.**
2. **The timeout is reached.**
3. **You stop it.**

With an open-ended goal and no real timeout, only the last one applies. ARTEX doesn't guess when
you've seen enough.

The first Juice Shop task shows why. It had 57 findings after about 3.5 hours and was still going:

- **The goal had no finish line.** *"Assess the web application for vulnerabilities"* became
  *"the assessment is completed"*. The planner can't tell when that is, so it keeps opening intents
  like *"close the remaining never-tested endpoint gap"*.
- **The target never runs dry.** Juice Shop has about 100 deliberate vulnerabilities, so each new
  test finds something and the planner sees real progress. On a real application, new findings dry
  up and the planner stops sooner.
- **The timeout was effectively off.** It was saved as 366,300 seconds (about 4 days), probably
  from a typo in the form.

**Make a task stop on its own:**

- **Set a real timeout.** In **Advanced settings**, *Task timeout* is in **minutes**, e.g. `90`.
  After creating the task, check that its details show the value you meant.
- **Give the goal a finish line.** Say what "done" means:
  > Assess http://10.250.0.10:3000 for authentication and access-control flaws. Prove each with a
  > working request. Stop when every login, registration, password-reset and user-data endpoint has
  > been tested once.
- **Narrow the focus** with a focused goal (section 7). "Test everything" on a very vulnerable
  target never runs out.
- **Check *Goal management*** right after creating the task. If the planner's version has no clear
  end, edit it.

**Stopping by hand is normal.** Once findings stop being new or interesting, or the token cost
gets high, pause or stop the task. Review the findings you have before starting another run.

## 5. Judging findings

An AI agent can be wrong or overstate severity. Treat every finding as a claim to verify:

1. **Read the proof.** A good finding has a concrete request and a response that shows the impact,
   for example data from another user. "The server might be vulnerable" is not proof.
2. **Replay it yourself.** Run the request with `curl` or in the browser. In the lab, use
   `http://127.0.0.1:3000` instead of `10.250.0.10:3000`.
3. **Check the severity.** Ask what an attacker actually gains. Adjust the severity if it's
   overstated.
4. **Look for duplicates.** Several findings may share one root cause.
5. **Remember what's missing.** Coverage below 100%, or an "incomplete scan", means untested areas
   remain.

### Practising on Juice Shop

Juice Shop lists its own vulnerabilities on a scoreboard: <http://127.0.0.1:3000/#/score-board>.
After a task, compare what ARTEX found with the scoreboard. Solved challenges are marked there
too. This shows what it's good at, and what it misses.

---

## 6. A learning path

| Run | What to change | What you learn |
|---|---|---|
| 1 | The default task from [LAB-TESTING.md](LAB-TESTING.md) | The screens, approvals and findings |
| 2 | Add a test account (leave the password empty) | Authenticated testing: IDOR, privilege escalation |
| 3 | A narrow goal, e.g. *"Find authentication and access-control flaws only."* | How a focused goal changes results and cost |
| 4 | **Task mode: Coverage** instead of **Goal** | Breadth against cost |
| 5 | A different model profile, on the same goal | How model choice affects quality and cost |

Between runs, `./run.sh lab down && ./run.sh lab up` resets Juice Shop to a clean state.

---

## 7. Assessment or exploitation: choosing how far ARTEX goes

ARTEX does more than a vulnerability assessment: it **exploits what it finds to prove it**. A
finding only counts with evidence of impact. On the Juice Shop lab, for example, it:

- **exploited the SQL injection** and extracted the whole user table (emails and password hashes,
  including the admin's), instead of reporting "the parameter looks injectable"
- **bypassed the `/ftp` file filter** and downloaded the protected files: coupon codes and a
  KeePass password vault
- **registered an account, logged in**, and used the token to test access to other users' data

Its sandbox has real exploitation tools: sqlmap, Metasploit, hydra (password attacks) and
impacket.

### What it will never do

These limits hold whatever goal you write:

- **No destructive actions.** Built-in rules refuse, before anything runs:
  - HTTP DELETE requests (curl, wget, Python HTTP clients, scripts)
  - `DROP DATABASE` / `DROP TABLE`, `TRUNCATE`
  - MongoDB `drop`, Redis `FLUSHALL` / `FLUSHDB`
  - bulk "clear/wipe" endpoints

  A refused command shows *Denied, Decided by: Rule* in the approvals list. That's expected.
- **Only one agent at a time changes data** on the target (the mutation lease).
- **No network outside the approved scope**, so no pivoting to other hosts you didn't approve.
- **No reverse shells or callbacks.** The sandbox has no inbound path.

### You decide the depth, through the goal

The planner turns your goal and its limits into **Operation constraints**. After creating the
task, check them there: if a limit you wrote is missing, edit the goal.

**Level 1: assessment only (gentlest)**
> Identify vulnerabilities in the web application at https://TARGET. Confirm each finding with the
> least intrusive request possible. Do not extract more than one record as proof, do not modify or
> create data except your own test account, and do not run brute-force or denial-of-service tests.

**Level 2: proof of impact (what the lab task used)**
> Assess the web application at https://TARGET for vulnerabilities. Prove each finding with a
> working request and show its real impact. Do not run denial-of-service tests.

**Level 3: full penetration test (deepest)**
> Gain administrator access to the application at https://TARGET and demonstrate the highest impact
> achievable: data access, privilege escalation, account takeover. Prove every step with working
> requests. Do not run denial-of-service tests.

### Focused goals

A narrow goal finds more in one area and costs less than a broad one.

| Focus | Example goal |
|---|---|
| Authentication | *Test login, registration, password reset and session handling at https://TARGET for flaws: weak reset flows, session fixation, token weaknesses, missing rate limits (prove with at most 20 attempts).* |
| Access control | *Using the two test accounts provided, test whether one user can read or change the other user's data, and whether a normal user can reach admin functions at https://TARGET.* |
| API | *Map and test the REST API at https://TARGET/api: missing authorization, mass assignment, excessive data exposure, injection. Use the OpenAPI document if one exists.* |
| Injection | *Test every input of https://TARGET for SQL, NoSQL, command and template injection, and for XSS. Prove each with a working payload; extract at most one record.* |
| Exposed data and configuration | *Look for exposed files, backups, debug and admin endpoints, verbose errors and missing security headers at https://TARGET. Read-only.* |

For access-control testing, add **two** test accounts in the task form (different users, ideally
one with higher privileges). That lets the agents prove one user can reach another's data.

### Rules-of-engagement lines to append

Add the lines that match your authorization to the end of any goal:

- *Test only https://TARGET; do not contact any other host.*
- *Do not run denial-of-service, load or stress tests.*
- *Limit brute-force or credential tests to N attempts per account.*
- *Do not send emails, SMS or notifications to real addresses.*
- *Do not change the passwords or settings of accounts other than the provided test accounts.*
- *Stop and ask the operator before any action that could affect availability.*

### Recommended first run against a company application

For a dedicated test deployment with written approval, start at **level 1**, plus the access-control
focus, then go deeper once you've reviewed the results:

> Identify vulnerabilities in the web application at https://TARGET (a dedicated test deployment,
> testing authorized by management). Use the provided test accounts to check whether one user can
> access another user's data or admin functions. Confirm each finding with the least intrusive
> request possible and extract at most one record as proof. Test only https://TARGET. No
> denial-of-service or load tests, no brute force beyond 10 attempts per account, do not send
> emails or notifications to real addresses.

Settings for that run:
- Task mode: **Goal**
- Timeout: **90 minutes**
- Target gate: **Auto**
- Turbo: **off**
- Two test accounts
- Approve scope for the test deployment's hostname only

---

## 8. What the sandbox can reach

### The rule: scope opens hosts, not ports

The agents' sandbox has no network of its own. Every connection goes through the task's egress
proxy, which allows only the scope you approved:

- **Scope entries are hosts:** a domain (`app.company.com`), an IP (`10.0.5.20/32`) or a range
  (`10.0.5.0/24`). Approving a host opens **all its TCP ports**. ARTEX can't limit scope to
  specific ports.
- **Only TCP.** No UDP, no ping, no raw packets.
- **Some addresses are never reachable**, whatever you approve: your Mac's loopback, Docker's
  gateway addresses, cloud metadata addresses, and ARTEX's own networks.

To keep agents to certain ports, state it in the goal: *"Test only port 443 and 22 on
10.0.5.20."* The planner turns it into an **Operation constraint**, and the agents follow it, but
the proxy doesn't enforce it. If a port must be off-limits, block it on the target's firewall
during the test.

### Can the agents use the internet to research vulnerabilities and exploits?

Partly. There are two different paths:

| Path | Reaches the internet? |
|---|---|
| **Web search** (looking up CVEs, advisories, write-ups) | **Yes, if a search source is configured** in system settings, e.g. DeepSeek web search with an Anthropic-format DeepSeek profile. Searches are sent by the ARTEX server, not the sandbox, so they bypass the scope. |
| **Fetching pages or downloading** (exploit code, tools) from the sandbox | **No**, unless the site is in scope. A request to `exploit-db.com` or `github.com` gets a 403 like any other out-of-scope host. |
| **Offline resources inside the sandbox** | Always available: a full ExploitDB copy (`searchsploit`), Metasploit's modules, about 14,000 nuclei templates, SecLists wordlists. See [SANDBOX-TOOLKIT.md](SANDBOX-TOOLKIT.md). |

You *could* add `github.com` or `exploit-db.com` to a task's scope so agents can download
exploits. For company tests, don't: an approved internet host is also a path for data to leave
your network. The offline copies cover most needs.

### Pre-approving hosts on your local network (instead of approving every task)

There's no configuration file for this. Use **companies** in the console:

1. Go to **Assets → Companies → Add company**. Create one per project, e.g. `Acme test lab`
   ("Create a company per project and write its asset scope").
2. Add the hosts you're allowed to test as the company's asset scope: domains, IPs or ranges,
   e.g. `10.20.30.40` and `10.20.30.41`.
3. When you create a task, select that company under **Linked company asset scope**. Its hosts
   become the task's approved scope immediately. You don't need a separate scope approval.

Notes:
- The company's hosts are **frozen** into the task when you create it. Adding a host to the
  company later doesn't change tasks that are already running: you approve it in that task, or
  start a new one.
- **All ports** on those hosts are open, as above.
- **Hosts on your LAN or VPN** are reachable when in scope: the proxy leaves through Docker
  Desktop, which routes to your Mac's networks. Check one first:
  ```bash
  docker run --rm --entrypoint sh artex-worker-full:local -c 'nc -vz -w 5 10.20.30.40 22'
  ```
  "succeeded" or "open" means Docker can reach the host. A timeout means it can't, and the agents
  won't be able to either.

---

## 9. Before you test your company's applications

These matter more than any ARTEX setting.

### Checklist

- [ ] **Written authorization** from the application owner, and from security or legal if your
      company requires it. It names:
      - the systems (exact hostnames or IPs)
      - the time window
      - that automated, AI-driven testing is allowed, including attacks like SQL injection,
        brute force and data changes
- [ ] **A staging or test environment, not production.** Agents register users, place orders and
      send attack payloads. They really change data.
- [ ] **Test accounts and test data only.** Never real customer data or real credentials.
- [ ] **Your company allows sending application data to the model provider.** Everything the agents
      see goes to the provider: responses, error messages, any credentials you enter. Enterprise
      agreements usually cover this. Check first.
- [ ] **The owning team knows when you're testing**, so alerts and monitoring don't trigger an
      incident response, and so someone can stop you if the app misbehaves.
- [ ] **Backups or an easy reset of the test environment.**

### In ARTEX

- **Scope:** approve only the exact hosts you're authorized to test, e.g.
  `staging-app.company.com`. Never broad ranges like `10.0.0.0/8`. Out-of-scope requests then fail
  (403), whatever the agents try.
- **Operation constraints:** write your rules of engagement into the description and goal, e.g.
  *"Do not run denial-of-service or brute-force tests. Do not delete data. Test only
  staging-app.company.com."* The planner turns these into constraints. Check them in
  **Operation constraints**.
- **Timeout:** always set one, e.g. 60–120 minutes.
- **Target gate:** keep it on (Auto), and Turbo off, for the first runs against a real app.

### Making the app reachable

Company apps work differently from the lab:
- **Public or internet-facing staging:** nothing to set up. Use its hostname in the goal and
  approve it in scope.
- **Only on the corporate network or VPN:** the sandbox's traffic leaves through Docker Desktop on
  your Mac, so first check that a container can reach it:
  ```bash
  docker run --rm curlimages/curl -s -o /dev/null -w '%{http_code}\n' https://staging-app.company.com/
  ```
  A status code (200, 302, 401…) means it's reachable. A timeout means Docker can't see your VPN's
  networks. Fix that before you start a task.
- **Internal names:** if the hostname only resolves on the corporate DNS, the sandbox may not
  resolve it. Ask for help before working around it.

---

## 10. Choosing a model

The model does the thinking: better models find and prove more, but cost more per token. A
Juice Shop run used about **1.9 million input tokens** for a handful of findings, so check prices
before long runs.

| Model | When |
|---|---|
| DeepSeek (Flash) | Cheap. Good for learning the tool on the lab. Don't use it for company apps unless your company allows sending data to DeepSeek. |
| Claude Sonnet | A good balance of quality and cost. |
| Claude Opus | The strongest generally available Claude model. |
| **Claude Mythos** | Not generally available: Anthropic offers it to selected organizations for defensive security work. First confirm your company has access. |

**Setting up a Claude profile** (Mythos or any other), in the same place you created the DeepSeek
profile:
- **Format:** Anthropic
- **Base URL:** the one you were given, normally `https://api.anthropic.com`
- **API key:** your company's key
- **Model:** the exact model ID from Anthropic or your account team. Don't guess it.

Then pick the profile as the active one, or choose it per task under **LLM config chain**.

For Ollama Cloud models (DeepSeek, GLM, Kimi, MiniMax and others, hosted by Ollama), see
[OLLAMA-CLOUD-SETUP.md](OLLAMA-CLOUD-SETUP.md).

---

## 11. Quick reference

| I want to… | Do this |
|---|---|
| Start / stop ARTEX | `./run.sh` / `./run.sh stop` |
| Start / reset / stop the lab | `./run.sh lab up` / `./run.sh lab down && ./run.sh lab up` / `./run.sh lab down` |
| Open the console | <http://localhost:8787> |
| See what a stuck agent wants | Task → **Needs attention** |
| Check the agents stayed in scope | Task → Overview → **Task egress** (only `allow` lines to your target) |
| Check the cost | Task → **LLM token usage** |
| Follow the server log | `./run.sh logs` |
