---
name: tls-audit
description: "Invoke this skill to audit the TLS/SSL configuration of an in-scope host with testssl.sh in the task sandbox: offered protocols, cipher suites, certificate problems (self-signed, expired, hostname mismatch, missing SAN), and known TLS weaknesses (Heartbleed, ROBOT, POODLE, weak DH and others). Use it whenever an approved target serves HTTPS or another TLS service (443, 8443, 993, 995, 465, 636…)."
---

# tls-audit: checking TLS configuration with testssl.sh

`testssl` (testssl.sh 3.2.5) is installed in the sandbox. It is a read-only check: it opens TLS
handshakes and sends nothing that changes the target.

## Run it

```bash
testssl --proxy auto --quiet --color 0 --warnings batch \
        --jsonfile /workspace/tls-<host>-<port>.json <host>:<port>
```

- `--proxy auto` is **required**. The sandbox has no direct route, and this sends testssl through
  the task egress proxy (it reads `https_proxy`). Without it, every connection fails.
- `--warnings batch` stops it waiting for keyboard input. `--color 0` keeps the output readable.
- One `host:port` per run. A full run takes about 1 minute. For a quick look, use `-p -S`
  (protocols and server defaults only, about 10 seconds).
- For an IP target, testssl warns that trust results may be wrong (no server name). Use the
  hostname when the scope has one.
- With a proxy, testssl skips the NPN/ALPN checks. That's expected, not a failure.

## Never

- **Never use `--phone-out`.** It contacts third parties (OCSP, CRL, pwnedkeys.com) about the
  target's certificate. The proxy would refuse them anyway.
- Don't run it against hosts outside the approved scope. The proxy refuses them, and
  "Unable to CONNECT via proxy" usually means the host or port is out of scope or closed.

## Read the results

The JSON file has one entry per check, each with `id`, `severity` (`OK`, `INFO`, `LOW`, `MEDIUM`,
`HIGH`, `CRITICAL`, `WARN`) and `finding`. Report entries with severity `LOW` and above, and group
them by root cause:

| Typical issue | JSON ids to look at |
|---|---|
| Old protocols (SSLv2/3, TLS 1.0/1.1) offered | `SSLv2`, `SSLv3`, `TLS1`, `TLS1_1` |
| Weak or anonymous ciphers | `cipherlist_*`, `cipher_order` |
| Certificate problems | `cert_chain_of_trust`, `cert_trust`, `cert_expirationStatus`, `cert_subjectAltName` |
| Known vulnerabilities | `heartbleed`, `ROBOT`, `POODLE_SSL`, `LOGJAM`, `SWEET32`, `BEAST`… |
| Missing HSTS (HTTPS only) | `HSTS` |
| Overall grade | `overall_grade`, `grade_cap_reason_*` |

## Evidence

For each finding, quote the JSON entry (`id`, `severity`, `finding`) and the command line you ran.
Keep the JSON file in `/workspace` as the artifact. Rate severity by real impact: a self-signed
certificate on an internal test host is usually low, while TLS 1.0 on a public login page is
medium.
