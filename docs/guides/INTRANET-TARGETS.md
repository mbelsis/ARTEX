# Testing a target on your intranet

How to point a task at an application on a server in your internal network, not in Docker on the ARTEX host:
for example `https://10.20.30.40` or `https://app.corp.example`.

**Short answer:** you don't change the egress proxy's configuration. You put the server's **IP address** in the
task's scope and approve it, and, if you use a hostname, the **domain** as well. The rest of this page explains why,
and the few cases where you do need to change something.

## How a task reaches a target

Each task runs its commands in a worker container with no route out. All its traffic goes through the task's own
egress proxy (`artex-egress-proxy`), which sits on `egress-net`. The proxy resolves names, checks each connection
against the task's approved scope, and opens the connection itself. From `egress-net`, Docker forwards the traffic
the way any container's outbound traffic goes: through the host's own network.

So an intranet server is reachable when both of these hold:

1. **The ARTEX host can reach it.** If `curl -k https://10.20.30.40` works from the machine that runs Docker (through
   the office LAN or a VPN), the proxy can normally reach it too.
2. **The task's approved scope allows it.** This is the part that blocks private addresses by default.

## Why a private address is refused until you approve it

The proxy refuses these ranges unless the task's scope names them (`sandbox/policy.go`, `defaultDeniedPrefixes`):

| Range | Usually |
| --- | --- |
| `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16` | Intranet (RFC 1918) |
| `100.64.0.0/10` | Carrier-grade NAT, some VPNs (Tailscale, for example) |
| `fc00::/7` | IPv6 unique local |

An approved scope CIDR opens a range. Two rules matter for intranet targets:

- **A literal IP** is allowed only if an approved scope CIDR contains it.
- **A hostname** needs the domain in scope **and** every address it resolves to must be allowed. A name that resolves
  to a private address is refused ("resolved to disallowed/private/non-public address") unless that address is also
  in an approved scope CIDR. So for `app.corp.example → 10.20.30.40` you approve **both** `app.corp.example` and
  `10.20.30.40/32`.

Some addresses can never be opened, whatever the scope (`sandbox/never.go` and `proxyNeverList` in
`sandbox/docker.go`): loopback, link-local and cloud metadata addresses, the subnets of `egress-net`,
`capture-net` and the task's own network, and the gateway address of every Docker bridge network (each of these is
an address of the Docker host).

## Steps

1. **Check the path from the host.** On the ARTEX host:
   ```bash
   curl -sk -o /dev/null -w '%{http_code}\n' https://10.20.30.40/
   ```
   If this fails, fix the network first (VPN, firewall, routing). ARTEX can't reach what its host can't.
2. **Check for a subnet clash** (see [below](#the-targets-subnet-clashes-with-a-docker-network)):
   ```bash
   ./run.sh net check 10.20.30.40
   ```
   No Docker network's subnet may contain the target's address. If one does, fix that first: no scope entry
   gets around it.
3. **Create the task**, describe the target in it, and add the test accounts if needed.
4. **Add the scope:** in *Task → Overview → Test scope*, add:
   - the IP as a `/32`, for example `10.20.30.40/32` (or a small CIDR if the application spans several servers);
   - the hostname, if you use one, for example `app.corp.example` (this also covers its subdomains).

   Grants cover all ports. If the agent asks for a host itself (`network_access`), it creates a pending scope row
   that you approve the same way.
5. **Approve the scope** when the task shows *"Scope approval needed"*. Until then the proxy refuses everything.
6. **Check it from the task.** The first request in the task's *Traffic* view, or the egress log, should show
   `allow` for the target. `deny` means the scope (or a block rule) refused it. `resolve_failed` means DNS (see
   below). `error` means the proxy was allowed but couldn't connect: that's the network, step 1.

## When you do need to change configuration

### Internal DNS names

The proxy is the only container that resolves target names. By default it uses Docker's embedded resolver, which
forwards to the host's resolver. That's usually enough on a host joined to the intranet's DNS, including Docker
Desktop with a VPN that sets DNS on the Mac.

If names don't resolve (`resolve_failed`), point the proxy at your internal DNS servers in `.env`:

```bash
ARTEX_TASK_DNS=10.0.0.53,10.0.0.54
```

Then restart the runner (`docker compose up -d artex-runner`). New tasks use the setting. Alternatively, use the IP
address as the target and skip DNS.

### The target's subnet clashes with a Docker network

This is the most common reason an intranet target stays unreachable after you approved its scope.

**What happens.** Docker gives every network it creates a private subnet from its own default pools, often
`172.17.0.0/16`–`172.31.0.0/16` and `192.168.x.0/20`. ARTEX has several such networks: `egress-net`,
`capture-net`, `artex_default`, `artex_runner-net` and one `artex-task-N` per task. If one of them lands on the range
your intranet uses, two things go wrong:

- **Routing.** The Docker host owns that subnet locally, so traffic to the target goes to the Docker bridge, not to
  your LAN.
- **The never-list.** The subnets of `egress-net`, `capture-net` and the task's own network can never be opened,
  whatever the scope says. The proxy checks them before it looks at the scope CIDRs.

**A real case.** The target `web-lab2.example.prv` resolved to `192.168.104.191`, and Docker had given `egress-net`
the subnet `192.168.96.0/20`, which covers `192.168.96.0`–`192.168.111.255`. Both scope entries were approved and
`network_access` reported `in_scope`, yet every request failed.

**How to recognise it.** The messages point at the scope, which is misleading here:

| What you see | Where |
| --- | --- |
| `egress denied: "<host>" resolved only to disallowed/private/non-public address <ip>` | `curl` in the sandbox (HTTP 403), by hostname |
| `egress denied: IP <ip> is not in task scope CIDRs (approve target in Task Scope; …)` | by IP address, **even though the `/32` is approved** |
| Every port `INCONCLUSIVE (proxy-refused)` | the nmap shim |
| `deny` for the target in the task's egress log | *Task → Task egress* |

If the scope is approved and you still get these, check for a clash before anything else.

**Check.** Give `run.sh` the target's IP address or hostname:

```bash
./run.sh net check 192.168.104.191
```

It prints `CLASH` with the name and subnet of each Docker network that contains the address, and says whether the
network is ARTEX's or another project's. `./run.sh net` lists every Docker network with its subnet.

**Fix 1: give ARTEX its own address range (recommended).** Pick a private `a.b.0.0/16` that neither your intranet
nor another Docker project uses, and tell `run.sh`:

```bash
./run.sh net set 10.210.0.0/16
./run.sh restart
```

`net set` saves the range as `ARTEX_NET_POOL` in `.env`. From the next start, every ARTEX network takes its subnet
from it, so Docker no longer chooses:

| Networks | Subnets (for `10.210.0.0/16`) |
| --- | --- |
| `artex_default`, `artex_runner-net`, `capture-net` | `10.210.0.0/24`, `10.210.1.0/24`, `10.210.2.0/24` |
| `egress-net` and each `artex-task-N` | the next free `/24` in `10.210.128.0/17` (room for 128 networks) |

The restart ends the sandboxes of running tasks. They are recreated when a task continues, so reply to a paused
intent afterwards. `./run.sh start --net 10.210.0.0/16` sets the range and starts in one command. The parameters
are described in [RUN-SH-REFERENCE.md](RUN-SH-REFERENCE.md#networks).

The runner needs to know the option: after you pull this change, run `./run.sh build` once before you rely on it.
An older runner image ignores the range for `egress-net` and the task networks.

**Fix 2: move Docker's default address pools.** Use this when the clashing network belongs to **another** Docker
project, or when you want every project off your intranet range. In the Docker daemon settings (`daemon.json`, or
*Docker Desktop → Settings → Docker Engine*) add, for example:

```json
{ "default-address-pools": [ { "base": "10.200.0.0/16", "size": 24 } ] }
```

Apply and restart Docker. This restarts every container on the machine, and containers with the `always` restart
policy come back even if you had stopped them. It applies to networks created afterwards: existing networks keep
their subnets until they are recreated (for ARTEX: `./run.sh stop`, `docker network rm egress-net`, `./run.sh`).

**Which fix when.**

| Situation | Fix |
| --- | --- |
| `net check` names an ARTEX network | Fix 1 |
| `net check` names another project's network | Remove that network (`docker network rm <name>`) if it isn't needed, or Fix 2 and recreate it |
| You test many intranet ranges and don't want to think about it again | Both: Fix 1 keeps ARTEX in a known range on any machine |

Afterwards `./run.sh net check <target>` should print `no Docker network overlaps <ip>`, and the first request in
the task's egress log should show `allow`. A port scan then produces many `error` lines: those are closed ports
(the proxy allowed the connection and the server didn't accept it), not refusals.

### Block rules

A host or IP block rule (*Guardrails*) or a runner hard deny refuses a target even when it's in scope. If a target
is refused with "blocked by … rule", check those first.

### A proxy between your host and the intranet

The task's proxy connects directly. It doesn't use an upstream corporate HTTP proxy. If the intranet is reachable
only through such a proxy, run ARTEX on a host that has a direct route (or a VPN) to the target.

## What not to do

- **Don't approve a whole private range** (`10.0.0.0/8`, `192.168.0.0/16`). Approve the target's `/32`, or the
  smallest CIDR that covers the application. Scope is what keeps an autonomous agent away from the rest of the
  network: domain controllers, printers, other people's servers.
- **Don't add the target to a Docker network** (as the lab does with `artex-lab` and its routed bridge). That is for
  targets that run in Docker on the ARTEX host. An intranet server already has a route through the host.
- **Don't turn the target gate off** to make a target reachable. The gate is the operator's approval step, and the
  proxy's private-address checks apply either way.
- **Test only systems you are authorised to test.** On an intranet that usually means written approval from the
  system owner, and a warning to whoever monitors the network.
