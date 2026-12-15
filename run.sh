#!/usr/bin/env bash
# run.sh: start, stop and inspect the local ARTEX stack (Docker Compose).
#
# Usage:
#   ./run.sh            start ARTEX (same as: ./run.sh start)
#   ./run.sh start      start the stack, wait until the console answers, open it
#   ./run.sh stop       stop the stack (data in the Docker volumes is kept)
#   ./run.sh restart    stop, then start
#   ./run.sh status     show the containers and whether the console answers
#   ./run.sh logs       follow the ARTEX server log (Ctrl-C to leave)
#   ./run.sh token      print the one-time setup token (only while no admin exists)
#   ./run.sh open       open the console in the browser
#
# Install / rebuild / remove:
#   ./run.sh install    first-time setup: create .env (random secrets) if missing, build, start
#   ./run.sh build      (re)build the ARTEX images incl. the full sandbox toolkit; --no-cache = clean
#   ./run.sh uninstall  remove containers and ARTEX images, KEEP your data volumes
#   ./run.sh uninstall --purge
#                       remove containers, images AND data volumes (asks you to type DELETE)
#
# Networks (see docs/guides/INTRANET-TARGETS.md, "The target's subnet clashes with a Docker network"):
#   ./run.sh net                 show ARTEX's address pool and every Docker network's subnet
#   ./run.sh net check <target>  does a Docker network overlap this IP or hostname?
#   ./run.sh net set <cidr>      put ARTEX's networks in this range (a private a.b.0.0/16),
#                                saved as ARTEX_NET_POOL in .env; applies on ./run.sh restart
#   ./run.sh net clear           go back to the subnets Docker picks
#   ./run.sh start --net <cidr>  the same as: net set <cidr>, then start (also: restart, install)
#
# Lab targets (deliberately vulnerable, see docker-compose.lab.yml and docs/guides/LAB-TESTING.md):
#   ./run.sh lab up     start it: Juice Shop (10.250.0.10:3000) and a weak SSH server (10.250.0.11:22)
#   ./run.sh lab down   stop and remove it
#   ./run.sh lab status show whether it is running and answering
#
# On macOS and Windows (Docker Desktop) the Desktop overlay is added automatically.
# Without it the agent-isolation self-test fails and the container restarts forever.
set -euo pipefail

cd "$(dirname "$0")"

URL="http://localhost:8787"
WAIT_SECONDS=120

# ---- helpers ---------------------------------------------------------------
c_ok=$'\033[32m'; c_warn=$'\033[33m'; c_err=$'\033[31m'; c_dim=$'\033[2m'; c_off=$'\033[0m'
[ -t 1 ] || { c_ok=; c_warn=; c_err=; c_dim=; c_off=; }
ok()   { printf '%s[artex]%s %s\n' "$c_ok" "$c_off" "$*"; }
warn() { printf '%s[artex]%s %s\n' "$c_warn" "$c_off" "$*" >&2; }
die()  { printf '%s[artex]%s %s\n' "$c_err" "$c_off" "$*" >&2; exit 1; }

COMPOSE_FILES=(-f docker-compose.yml)
case "$(uname -s)" in
  Darwin|MINGW*|MSYS*|CYGWIN*) COMPOSE_FILES+=(-f docker-compose.desktop.yml) ;;
esac

# ---- address pool ----------------------------------------------------------
# ARTEX_NET_POOL in .env is a private a.b.0.0/16. The compose networks get its first
# three /24s (docker-compose.netpool.yml); the runner creates egress-net and the
# task networks from its upper half (ARTEX_TASK_NET_POOL).
NET_OVERLAY=docker-compose.netpool.yml

net_pool() {
  [ -f .env ] || return 0
  # "|| true": no match is not an error under set -e / pipefail.
  { grep -E '^ARTEX_NET_POOL=' .env || true; } | tail -1 | cut -d= -f2- | tr -d ' "\r'"'"
}

# Print "a.b" for a valid pool, or fail with the reason on stderr.
net_pool_prefix() {
  local pool=$1 a b
  if ! printf '%s' "$pool" | grep -Eq '^[0-9]{1,3}\.[0-9]{1,3}\.0\.0/16$'; then
    echo "'$pool' is not of the form a.b.0.0/16 (for example 10.210.0.0/16)" >&2; return 1
  fi
  a=${pool%%.*}; b=${pool#*.}; b=${b%%.*}
  if [ "$a" -eq 10 ] && [ "$b" -le 255 ]; then :
  elif [ "$a" -eq 172 ] && [ "$b" -ge 16 ] && [ "$b" -le 31 ]; then :
  elif [ "$a" -eq 192 ] && [ "$b" -eq 168 ]; then :
  else
    echo "'$pool' is not a private range (10.x.0.0/16, 172.16-31.0.0/16 or 192.168.0.0/16)" >&2; return 1
  fi
  printf '%s.%s' "$a" "$b"
}

# Called before every compose command: add the overlay and export its variables.
apply_net_pool() {
  local pool pfx
  pool=$(net_pool)
  [ -n "$pool" ] || return 0
  pfx=$(net_pool_prefix "$pool") || die "ARTEX_NET_POOL in .env is invalid. Fix it with: ./run.sh net set <cidr>"
  export ARTEX_NET_DEFAULT_SUBNET="$pfx.0.0/24" ARTEX_NET_RUNNER_SUBNET="$pfx.1.0/24" \
         ARTEX_NET_CAPTURE_SUBNET="$pfx.2.0/24" ARTEX_TASK_NET_POOL="$pfx.128.0/17"
  COMPOSE_FILES+=(-f "$NET_OVERLAY")
}
apply_net_pool

compose() { docker compose "${COMPOSE_FILES[@]}" "$@"; }

IMAGES=(artex:local artex-runner:local artex-worker:local artex-egress-proxy:local artex-worker-full:local)
# The agents' sandbox image: the stock worker plus the full pentest toolkit (Dockerfile.worker-full).
WORKER_IMAGE=artex-worker-full:local
VOLUMES=(artex_data artex_keys artex_skills artex_pgdata)

ensure_docker() {
  command -v docker >/dev/null 2>&1 || die "docker not found. Install Docker Desktop first."
  if ! docker info >/dev/null 2>&1; then
    if [ "$(uname -s)" = "Darwin" ]; then
      warn "Docker is not running; starting Docker Desktop..."
      open -a Docker || die "could not start Docker Desktop"
      for _ in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 2; done
      docker info >/dev/null 2>&1 || die "Docker Desktop did not come up within 2 minutes"
    else
      die "Docker is not running. Start it and retry."
    fi
  fi
}

volume_exists() { docker volume inspect "$1" >/dev/null 2>&1; }

# Create .env from .env.example with random POSTGRES_PASSWORD and ARTEX_RUNNER_TOKEN.
create_env() {
  [ -f .env ] && { ok ".env already exists; keeping it"; return; }
  [ -f .env.example ] || die ".env.example is missing; is this the ARTEX folder?"
  # PostgreSQL stores its password only when the database volume is first created.
  # A new random password would not match an existing database.
  if volume_exists artex_pgdata; then
    die "the database volume artex_pgdata already exists but .env is missing.
       Restore your old .env, or wipe the old data first: ./run.sh uninstall --purge"
  fi
  command -v openssl >/dev/null 2>&1 || die "openssl not found (needed to generate secrets)"
  local pw tk
  pw=$(openssl rand -hex 24); tk=$(openssl rand -hex 32)
  umask 077
  sed -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$pw/" \
      -e "s/^ARTEX_RUNNER_TOKEN=.*/ARTEX_RUNNER_TOKEN=$tk/" .env.example > .env
  chmod 600 .env
  ok "created .env with a random database password and runner token (keep this file!)"
}

preflight() {
  ensure_docker
  [ -f .env ] || die ".env is missing. Run ./run.sh install (or restore your old .env)."
  for img in "${IMAGES[@]}"; do
    docker image inspect "$img" >/dev/null 2>&1 \
      || die "image $img is missing. Build it first: ./run.sh build"
  done
}

console_up() {
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$URL/" 2>/dev/null || true)
  [ -n "$code" ] && [ "$code" != "000" ]
}

print_token() {
  local line
  line=$(compose logs artex 2>/dev/null | grep 'Setup token for the /setup page' | tail -1 || true)
  if [ -n "$line" ]; then
    printf '  Setup token: %s\n' "${line##*: }"
    printf '  %s(only needed on the first visit, before an admin password exists)%s\n' "$c_dim" "$c_off"
  else
    printf '  No setup token in the log: the admin account is already set up.\n'
  fi
}

# Local skills shipped next to run.sh (not upstream) that describe the sandbox toolkit.
LOCAL_SKILLS=(sandbox-toolkit tls-audit)
# Agents that run commands in the sandbox; local skills are made visible to them once.
SKILL_AGENTS="'worker','pentest','retester'"

# Copy local skills into the artex_skills volume (it is seeded from the image only
# when first created) and make them visible to the command-running agents. The
# visibility insert is ON CONFLICT DO NOTHING: a later toggle-off in the UI sticks.
install_skills() {
  local name want have
  for name in "${LOCAL_SKILLS[@]}"; do
    [ -f "skills/$name/SKILL.md" ] || continue
    want=$( { sha256sum 2>/dev/null || shasum -a 256; } < "skills/$name/SKILL.md" | awk '{print $1}')
    have=$(compose exec -T artex sh -c "sha256sum /app/skills/$name/SKILL.md 2>/dev/null" | awk '{print $1}' || true)
    if [ "$want" != "$have" ]; then
      compose exec -T artex sh -c "mkdir -p /app/skills/$name && cat > /app/skills/$name/SKILL.md \
        && chown -R root:root /app/skills/$name && chmod 755 /app/skills/$name && chmod 644 /app/skills/$name/SKILL.md" \
        < "skills/$name/SKILL.md" \
        && ok "skill installed/updated: $name" || warn "could not install skill $name"
    fi
    compose exec -T postgres sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" "$POSTGRES_DB"' >/dev/null <<SQL || warn "could not enable skill $name for agents"
INSERT INTO agent_skill_visibility(agent_id, skill_name, enabled)
SELECT id, '$name', true FROM agents WHERE key IN ($SKILL_AGENTS)
ON CONFLICT (agent_id, skill_name) DO NOTHING;
SQL
  done
}

# Say which sandbox image task commands will run in.
report_worker_image() {
  local img
  img=$(compose exec -T artex-runner sh -c 'echo "${ARTEX_WORKER_IMAGE:-artex-worker:local}"' 2>/dev/null | tr -d '\r' || true)
  [ -n "$img" ] || return 0
  if [ "$img" = "$WORKER_IMAGE" ]; then
    ok "agent sandbox image: $img (full toolkit)"
  else
    warn "agent sandbox image: $img (stock, basic tools only). Run ./run.sh build, then ./run.sh restart"
  fi
}

ip_to_int() {
  local a b c d
  IFS=. read -r a b c d <<EOF2
$1
EOF2
  echo $(( (a << 24) + (b << 16) + (c << 8) + d ))
}

# cidr_contains <cidr> <ipv4>
cidr_contains() {
  local bits=${1#*/} net ip mask
  net=$(ip_to_int "${1%/*}"); ip=$(ip_to_int "$2")
  mask=$(( bits == 0 ? 0 : (0xffffffff << (32 - bits)) & 0xffffffff ))
  [ $(( net & mask )) -eq $(( ip & mask )) ]
}

# cidr_overlap <cidr> <cidr>: one contains the other's first address.
cidr_overlap() { cidr_contains "$1" "${2%/*}" || cidr_contains "$2" "${1%/*}"; }

# One line per IPv4 subnet of a Docker network: "<name> <subnet> <owner>", where owner is
# "artex" for the networks of this stack and "other" for the rest.
docker_subnets() {
  local id
  for id in $(docker network ls -q); do
    docker network inspect "$id" -f \
      '{{$n := .}}{{range .IPAM.Config}}{{$n.Name}} {{.Subnet}} {{if or (eq (index $n.Labels "com.docker.compose.project") "artex") (eq (index $n.Labels "artex.managed_by") "artex-runner")}}artex{{else}}other{{end}}{{"\n"}}{{end}}' \
      2>/dev/null || true
  done | grep -E '^[^ ]+ [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+ ' || true
}

# After a pool change, the networks the runner created earlier (egress-net, artex-task-N)
# still have their old subnets, and "compose down" does not remove them. Remove the ones
# outside the pool, with the task sandboxes on them; the runner recreates both on the
# next command of a task.
move_runner_networks() {
  local want=${ARTEX_TASK_NET_POOL:-} id name subnet stale=""
  [ -n "$want" ] || return 0
  for id in $(docker network ls -q --filter label=artex.managed_by=artex-runner); do
    name=$(docker network inspect "$id" -f '{{.Name}}')
    subnet=$(docker network inspect "$id" -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | awk '{print $1}')
    case "$subnet" in *.*.*.*/*) ;; *) continue ;; esac
    cidr_contains "$want" "${subnet%/*}" || stale="$stale $name"
  done
  [ -n "$stale" ] || return 0
  warn "moving runner networks into the address pool ($want):$stale"
  local boxes
  boxes=$(docker ps -aq --filter label=artex.managed_by=artex-runner)
  [ -z "$boxes" ] || docker rm -f $boxes >/dev/null
  docker network rm $stale >/dev/null || warn "could not remove:$stale (remove them with: docker network rm ...)"
}

# ---- commands --------------------------------------------------------------
cmd_start() {
  preflight
  move_runner_networks
  ok "starting ARTEX..."
  compose up -d
  ok "waiting for the console at $URL ..."
  local waited=0
  until console_up; do
    if [ "$waited" -ge "$WAIT_SECONDS" ]; then
      warn "console did not answer within ${WAIT_SECONDS}s. Recent server log:"
      compose logs --tail 30 artex >&2 || true
      exit 1
    fi
    # Catch the fail-closed isolation self-test early instead of waiting out the timeout.
    if compose logs --since 30s artex 2>/dev/null | grep -q 'isolation self-test failed'; then
      warn "agent isolation self-test failed:"
      compose logs --since 30s artex 2>/dev/null | grep 'isolation self-test failed' | tail -1 >&2
      die "stopping here; check the docker-compose.desktop.yml overlay is in use on Docker Desktop"
    fi
    sleep 2; waited=$((waited + 2))
  done
  ok "ARTEX is up → $URL"
  compose logs artex 2>/dev/null | grep -qF '[isolation] self-test passed' && ok "agent isolation: enabled (self-test passed)"
  report_worker_image
  install_skills
  print_token
  [ "$(uname -s)" = "Darwin" ] && open "$URL" >/dev/null 2>&1 || true
}

cmd_stop() {
  ok "stopping ARTEX (data volumes are kept)..."
  compose down
  ok "stopped"
}

cmd_build() {
  ensure_docker
  [ -f .env ] || die ".env is missing. Run ./run.sh install, which creates it and builds."
  local extra=()
  [ "${1:-}" = "--no-cache" ] && extra=(--no-cache)
  local avail_gb
  avail_gb=$(df -g . 2>/dev/null | awk 'NR==2{print $4}' || true)
  if [ -n "$avail_gb" ] && [ "$avail_gb" -lt 20 ]; then
    warn "only ${avail_gb} GB free on this disk; the build needs roughly 15-20 GB."
    warn "free space first (e.g. docker builder prune -af), or press Ctrl-C within 10s to abort."
    sleep 10
  fi
  ok "building artex + artex-runner (15-30 min the first time)..."
  docker compose build ${extra[@]+"${extra[@]}"} artex artex-runner
  ok "building artex-worker + artex-egress-proxy..."
  docker compose --profile build-only build ${extra[@]+"${extra[@]}"} artex-worker artex-egress-proxy
  ok "building $WORKER_IMAGE (sandbox toolkit: ZAP, Metasploit, nikto, ExploitDB, SecLists, ...)..."
  docker build ${extra[@]+"${extra[@]}"} -f Dockerfile.worker-full -t "$WORKER_IMAGE" .
  use_full_worker
  ok "build complete:"
  local img size
  for img in "${IMAGES[@]}"; do
    size=$(docker image ls "$img" --format '{{.Size}}' 2>/dev/null | head -1)
    if [ -n "$size" ]; then printf '  %-26s %s\n' "$img" "$size"; else warn "  $img missing!"; fi
  done
}

# Point the runner at the full-toolkit sandbox image (ARTEX_WORKER_IMAGE in .env).
use_full_worker() {
  if grep -q '^ARTEX_WORKER_IMAGE=' .env; then
    sed -i.bak "s|^ARTEX_WORKER_IMAGE=.*|ARTEX_WORKER_IMAGE=$WORKER_IMAGE|" .env && rm -f .env.bak
  else
    printf '\n# Sandbox image for agent commands (set by run.sh build)\nARTEX_WORKER_IMAGE=%s\n' "$WORKER_IMAGE" >> .env
  fi
  ok "sandbox image set: ARTEX_WORKER_IMAGE=$WORKER_IMAGE (applies on next ./run.sh restart)"
}

cmd_install() {
  ensure_docker
  create_env
  cmd_build "$@"
  cmd_start
}

cmd_uninstall() {
  ensure_docker
  local purge=0
  [ "${1:-}" = "--purge" ] && purge=1
  echo
  if [ "$purge" -eq 1 ]; then
    printf '%sFULL WIPE.%s This removes the ARTEX containers, images AND data volumes:\n' "$c_err" "$c_off"
    printf '  %s\n' "${VOLUMES[@]}"
    printf 'All findings, tasks, the admin account and saved API keys are deleted for good.\n'
    printf '.env, run.sh and the project folder are kept.\n\n'
    printf 'Type DELETE to confirm: '
    local answer; read -r answer
    [ "$answer" = "DELETE" ] || die "aborted; nothing was removed"
  else
    printf 'This removes the ARTEX containers and images.\n'
    printf 'Your data volumes (%s) are KEPT.\n' "${VOLUMES[*]}"
    printf 'Rebuild later with ./run.sh build, then ./run.sh\n\n'
    printf 'Continue? [y/N] '
    local answer; read -r answer
    case "$answer" in y|Y|yes|YES) ;; *) die "aborted; nothing was removed" ;; esac
  fi

  if [ "$purge" -eq 1 ]; then
    compose down -v --remove-orphans
  else
    compose down --remove-orphans
  fi
  # Task sandboxes started by the runner are not part of the compose project.
  local leftovers
  leftovers=$( { docker ps -aq --filter ancestor=artex-worker:local; docker ps -aq --filter ancestor="$WORKER_IMAGE"; } 2>/dev/null | sort -u || true)
  [ -n "$leftovers" ] && docker rm -f $leftovers >/dev/null 2>&1 || true
  for img in "${IMAGES[@]}"; do
    docker image rm "$img" >/dev/null 2>&1 && ok "removed image $img" || true
  done
  if [ "$purge" -eq 1 ]; then
    for v in "${VOLUMES[@]}"; do
      volume_exists "$v" && docker volume rm "$v" >/dev/null 2>&1 && ok "removed volume $v" || true
    done
    ok "full wipe done. Reinstall with: ./run.sh install"
    warn "the old .env is kept and will be reused; that is fine for a fresh database."
  else
    ok "uninstalled; data kept. Reinstall with: ./run.sh build && ./run.sh"
  fi
}

cmd_status() {
  compose ps
  if console_up; then ok "console answering at $URL"; else warn "console not answering at $URL"; fi
}

# Resolve a target (IPv4 address or hostname) to an IPv4 address with the host's resolver.
resolve_target() {
  local t=$1 ip=""
  if printf '%s' "$t" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; then echo "$t"; return; fi
  if command -v python3 >/dev/null 2>&1; then
    ip=$(python3 -c 'import socket,sys; print(socket.gethostbyname(sys.argv[1]))' "$t" 2>/dev/null || true)
  elif command -v getent >/dev/null 2>&1; then
    ip=$(getent ahostsv4 "$t" | awk 'NR==1{print $1}' || true)
  fi
  [ -n "$ip" ] || die "could not resolve '$t' on this machine. Pass its IP address instead."
  echo "$ip"
}

set_net_pool() {
  local pool=$1 pfx name subnet owner clash=""
  pfx=$(net_pool_prefix "$pool") || die "use a private a.b.0.0/16, for example: ./run.sh net set 10.210.0.0/16"
  [ -f .env ] || die ".env is missing. Run ./run.sh install first (you can add --net $pool)."
  ensure_docker
  while read -r name subnet owner; do
    [ -n "$name" ] || continue
    [ "$owner" = other ] && cidr_overlap "$pool" "$subnet" && clash="$clash
    $name $subnet"
  done <<EOF2
$(docker_subnets)
EOF2
  [ -z "$clash" ] || die "$pool overlaps Docker networks of other projects:$clash
       Pick another range. ./run.sh net lists the subnets in use."
  if grep -q '^ARTEX_NET_POOL=' .env; then
    sed -i.bak "s|^ARTEX_NET_POOL=.*|ARTEX_NET_POOL=$pool|" .env && rm -f .env.bak
  else
    printf '\n# Address range of the ARTEX Docker networks (set by run.sh net set)\nARTEX_NET_POOL=%s\n' "$pool" >> .env
  fi
  ok "address pool set: ARTEX_NET_POOL=$pool"
  printf '  compose networks  %s.0.0/24, %s.1.0/24, %s.2.0/24\n' "$pfx" "$pfx" "$pfx"
  printf '  egress-net and task networks  one /24 each from %s.128.0/17\n' "$pfx"
}

cmd_net() {
  local pool name subnet owner
  pool=$(net_pool)
  case "${1:-show}" in
    show)
      ensure_docker
      if [ -n "$pool" ]; then ok "address pool: $pool (ARTEX_NET_POOL in .env)"
      else ok "address pool: not set; Docker picks the subnets (set one with: ./run.sh net set <cidr>)"; fi
      printf '\n  %-44s %-20s %s\n' NETWORK SUBNET OWNER
      docker_subnets | sort -k3,3 -k1,1 | while read -r name subnet owner; do
        printf '  %-44s %-20s %s\n' "$name" "$subnet" "$owner"
      done
      ;;
    check)
      [ -n "${2:-}" ] || die "usage: ./run.sh net check <ip-or-hostname>"
      ensure_docker
      local ip hits=0
      ip=$(resolve_target "$2")
      [ "$ip" = "$2" ] || ok "$2 resolves to $ip on this machine"
      while read -r name subnet owner; do
        [ -n "$name" ] || continue
        if cidr_contains "$subnet" "$ip"; then
          hits=$((hits + 1))
          if [ "$owner" = artex ]; then
            warn "CLASH: $ip is inside ARTEX's network $name ($subnet). Fix: ./run.sh net set <cidr>, then ./run.sh restart"
          else
            warn "CLASH: $ip is inside the Docker network $name ($subnet) of another project. Remove that network, or move Docker's default address pools"
          fi
        fi
      done <<EOF2
$(docker_subnets)
EOF2
      [ "$hits" -eq 0 ] || exit 1
      ok "no Docker network overlaps $ip"
      [ -n "$pool" ] || warn "no address pool is set, so a later task network can still land on this range. To rule it out: ./run.sh net set <cidr>"
      ;;
    set)
      [ -n "${2:-}" ] || die "usage: ./run.sh net set <a.b.0.0/16>   (for example 10.210.0.0/16)"
      set_net_pool "$2"
      ok "apply it with: ./run.sh restart   (this ends the sandboxes of running tasks; they are recreated when a task continues)"
      ;;
    clear)
      [ -n "$pool" ] || { ok "no address pool is set"; return; }
      sed -i.bak '/^# Address range of the ARTEX Docker networks (set by run.sh net set)$/d; /^ARTEX_NET_POOL=/d' .env && rm -f .env.bak
      ok "address pool cleared; Docker picks the subnets again after: ./run.sh restart"
      warn "egress-net and existing task networks keep their subnets until removed (docker network rm egress-net)"
      ;;
    *) die "usage: ./run.sh net [show | check <target> | set <cidr> | clear]" ;;
  esac
}

# "--net <cidr>" on start, restart and install: save the pool, then re-run without the flag
# so the compose files and variables are set up for it.
net_flag() {
  local cmd=$1; shift
  local rest=() pool=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --net) [ -n "${2:-}" ] || die "usage: ./run.sh $cmd --net <a.b.0.0/16>"; pool=$2; shift 2 ;;
      --net=*) pool=${1#--net=}; shift ;;
      *) rest+=("$1"); shift ;;
    esac
  done
  [ -n "$pool" ] || return 0
  if [ "$cmd" = install ]; then ensure_docker; create_env; fi
  if [ "$cmd" = restart ]; then cmd_stop; cmd=start; fi
  set_net_pool "$pool"
  exec "$0" "$cmd" ${rest[@]+"${rest[@]}"}
}

LAB=(docker compose -f docker-compose.lab.yml)
LAB_TARGET="http://10.250.0.10:3000"
cmd_lab() {
  ensure_docker
  case "${1:-status}" in
    up)
      "${LAB[@]}" up -d --build
      local i
      for i in $(seq 1 30); do
        curl -fs -o /dev/null -m 2 http://127.0.0.1:3000/ && break
        sleep 2
      done
      cmd_lab status
      echo
      echo "  Juice Shop (web)  agents: $LAB_TARGET    scope: 10.250.0.10/32   you: http://127.0.0.1:3000"
      echo "  Weak SSH server   agents: 10.250.0.11 port 22         scope: 10.250.0.11/32   you: ssh -p 2222 <user>@127.0.0.1"
      echo "  Guide: docs/guides/LAB-TESTING.md"
      ;;
    down)   "${LAB[@]}" down ;;
    status)
      "${LAB[@]}" ps
      if curl -fsS -o /dev/null -m 3 http://127.0.0.1:3000/; then ok "lab answering at http://127.0.0.1:3000 (agents: $LAB_TARGET)"
      else warn "lab not answering (start it with: ./run.sh lab up)"; fi
      if nc -z -w 3 127.0.0.1 2222 2>/dev/null; then ok "weak SSH server answering on 127.0.0.1:2222 (agents: 10.250.0.11:22)"
      else warn "weak SSH server not answering"; fi
      ;;
    *) die "usage: ./run.sh lab up|down|status" ;;
  esac
}

case "${1:-start}" in
  start|restart|install) net_flag "$@" ;;
esac

case "${1:-start}" in
  start)   cmd_start ;;
  stop)    cmd_stop ;;
  restart) cmd_stop; cmd_start ;;
  status)  cmd_status ;;
  logs)    compose logs -f --tail 100 artex ;;
  token)   print_token ;;
  open)    open "$URL" 2>/dev/null || xdg-open "$URL" 2>/dev/null || echo "$URL" ;;
  build)     shift; cmd_build "$@" ;;
  install)   shift; cmd_install "$@" ;;
  uninstall) shift; cmd_uninstall "$@" ;;
  lab)       shift; cmd_lab "$@" ;;
  net)       shift; cmd_net "$@" ;;
  -h|--help|help) sed -n '2,35p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command '$1' (try: ./run.sh help)" ;;
esac
