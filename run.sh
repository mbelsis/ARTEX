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

# ---- commands --------------------------------------------------------------
cmd_start() {
  preflight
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
  -h|--help|help) sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command '$1' (try: ./run.sh help)" ;;
esac
