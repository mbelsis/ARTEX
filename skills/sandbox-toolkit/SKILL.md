---
name: sandbox-toolkit
description: "Invoke this skill to learn which offensive tools are installed in the task sandbox (worker) and how to run them through the task egress proxy: nuclei, httpx, katana, subfinder, dalfox, ffuf, sqlmap, nikto, OWASP ZAP, testssl.sh (TLS), Metasploit, searchsploit/ExploitDB, hydra, ncrack, john, impacket, real nmap via proxychains, and the SecLists wordlists. Use it before choosing a tool, when a tool cannot connect, or when picking a wordlist."
---

# sandbox-toolkit: what is installed in the worker and how to use it

All commands run in the per-task worker sandbox (image `artex-worker-full:local`). The sandbox
has **no direct network route**: every connection goes through the task egress proxy, which
enforces the operator-approved scope. Out-of-scope connections are refused, so a refusal is not
evidence that a host or port is closed.

## Hard rules

1. **Authorization and scope first.** Only target hosts in the approved task scope. If connections
   fail for an in-scope host, the operator may not have approved it in the Task Scope yet:
   ask, don't work around it.
2. **Keep the recording proxy.** HTTP tools inherit `HTTP_PROXY`/`HTTPS_PROXY` (the recording
   proxy). Do not unset them or point tools elsewhere; uncaptured traffic cannot back a finding.
3. **No reverse connections.** The sandbox accepts no inbound connections, so reverse shells,
   OOB callbacks to the worker and Metasploit reverse payloads cannot work. Use bind payloads,
   check modules or auxiliary modules, or prove impact without a shell.
4. **Respect program policy.** Scanners (nuclei, nikto, ZAP active scan, sqlmap, hydra) are loud.
   If the program forbids automated scanning or brute force, don't run them.

## Environment limits

| Limit | Value |
|---|---|
| Memory / CPU | 2 GB / 2 CPUs |
| Writable | `/workspace` (task files, persistent), `/home/exec` (128 MB tmpfs), `/tmp` (512 MB tmpfs, **noexec**) |
| Root filesystem | read-only; no `apt`/`pip install` at runtime |
| Capabilities | none (no raw sockets: no SYN/UDP/ICMP scans, no ARP) |

## Web scanning

| Tool | Notes |
|---|---|
| `nuclei` | Templates baked at `$NUCLEI_TEMPLATES_DIR`; see the `nuclei-scan` skill. Inherits the proxy env. |
| `httpx`, `katana`, `subfinder`, `dalfox` | ProjectDiscovery recon, crawling, passive subdomains, XSS. Inherit the proxy env; if one does not, pass its proxy flag with `$HTTP_PROXY`. |
| `ffuf` | Content discovery; wordlists below. |
| `sqlmap` | Pass `--proxy="$HTTP_PROXY"` so requests are recorded. Output goes to `~/.local/share/sqlmap` (tmpfs); use `--output-dir=/workspace/sqlmap` to keep it. |
| `nikto` | `nikto -h http://target -useproxy "$HTTP_PROXY" -o /workspace/nikto.txt` |
| `zap-scan` | One-shot ZAP spider + active scan: `zap-scan http://target/ /workspace/zap.html`. Slow (minutes to tens of minutes). |
| `testssl` | TLS/SSL configuration and TLS vulnerabilities: `testssl --proxy auto --quiet --color 0 --warnings batch --jsonfile /workspace/tls.json host:443`. `--proxy auto` is required; never use `--phone-out`. See the `tls-audit` skill. |
| `zap` | Full ZAP CLI/daemon (headless), home in `/workspace/.zap`, outbound via the HTTP proxy. Heap `ZAP_HEAP` (default 1g). |

## Network and service testing

| Tool | Notes |
|---|---|
| `nmap` | The default `nmap` is ARTEX's proxy-safe TCP connect shim (no `-sV`/`--script`). Prefer it for port discovery and `ingest_scan_output`. |
| `pc /usr/bin/nmap -sT -Pn -n -sV -p <ports> <ip>` | Real nmap through the SOCKS proxy (proxychains) for **version detection** on known open ports. TCP connect only; keep port lists small (slow). |
| `pc <command>` | Forces any tool that ignores proxy variables through the task's SOCKS proxy (proxychains). |
| `hydra`, `ncrack` | Credential testing **only if the program allows brute force**. Run via `pc`. Keep rates low. |
| `john` | Offline hash cracking of hashes you obtained in scope. |
| impacket: 51 `impacket-*` commands (`impacket-secretsdump`, `impacket-GetUserSPNs`, `impacket-psexec`, `impacket-smbclient`, `impacket-wmiexec`, …) | AD/SMB/Kerberos protocol testing. Run them via `pc`. |
| `ssh-audit`, `sshpass` | SSH configuration auditing and scripted SSH logins; run via `pc`. |

## Exploitation research

| Tool | Notes |
|---|---|
| `searchsploit <term>` | Offline ExploitDB search; `searchsploit -m <id>` copies an exploit into the current directory (`/workspace`). Read and adapt before running; never run untrusted exploit code blindly. |
| `msfconsole -q -x "<commands>; exit"` | Metasploit Framework. No database (ignore the DB warning). Set `Proxies socks5:<host>:<port>` from `$ALL_PROXY` for network modules, or run it under `pc`. Prefer `check` and auxiliary modules; reverse payloads cannot connect back (rule 3). Startup takes ~30 s. |

## Wordlists

| Path | Content |
|---|---|
| `/opt/wordlists/` (`$WORDLISTS_DIR`) | ARTEX curated: `common.txt`, `api.txt`, `subdomains.txt`, `params.txt` |
| `/opt/seclists/Discovery/Web-Content/` | raft-*, directory-list-2.3-*, common.txt, CMS/tech lists |
| `/opt/seclists/Discovery/DNS/` | subdomain lists |
| `/opt/seclists/Fuzzing/` | injection payloads (SQLi, XSS, LFI, …) |
| `/opt/seclists/Passwords/Common-Credentials/`, `Default-Credentials/` | password and default credential lists |
| `/opt/seclists/Usernames/` | username lists |

Start with small lists and widen only when the small pass is exhausted.
