#!/bin/sh
# Installs the Averato payment system's core on one machine, with Docker:
#   a development chain (æternity, development mode) and the Sophia compiler, the contracts deployed on it, the
#   gateway, and the Ledger with PostgreSQL; then checks that every part answers.
#
#   ./install.sh                  install (or resume) into ./state, from the public repositories at pinned versions
#   ./install.sh --src DIR        use checkouts already in DIR (DIR/averato_ledger, DIR/averato_gateway, DIR/averato_contracts, …)
#   ./install.sh --with energy,pos,support
#                                 also the energy services (meter, producer's dashboard, energy desk), a POS till with a
#                                 demo shop, and the support bridge (needs EAGENT_URL and EAGENT_TOKEN_FILE: an eAgent
#                                 instance of your own). With "messenger": the Averato Messenger (the phone app and
#                                 its server) on 127.0.0.1:8103, signing in against this installation's Ledger.
#   ./install.sh status | down    show the parts | stop them (the databases and the state stay)
#
# Settings (environment): AVERATO_STATE (./state), AVERATO_PROJECT (averato), LEDGER_PORT (8783),
#   AVERATO_NETWORK (an existing Docker network to join, for hosts where Docker cannot make new ones),
#   AVER_NODE_URL (your own chain instead of the development one; then AVER_FUNDER_KEY must hold a funded key).
# Secrets are generated once into AVERATO_STATE/secrets.env (0600) and never printed. The development chain's
# accounts are throwaway test keys. Nothing here is for real money: a production installation needs its own chain,
# keys held by named people (multisig), backups and the security review (see README).
set -eu
cd "$(dirname "$0")"
HERE=$(pwd)
STATE=${AVERATO_STATE:-$HERE/state}
SRC=""
PARTS=${AVERATO_PARTS:-}
# The published versions this installer was tested with (override with REF_<PART>=<commit or branch>):
REFS_LEDGER=${REF_LEDGER:-1b6e4dc5716362b73305e186075b367f16e809a7}
REFS_GATEWAY=${REF_GATEWAY:-42d290f197982fe2f6e3b6d887ca7003e3855b48}
REFS_CONTRACTS=${REF_CONTRACTS:-53b9621a9cecf4af2b0bf381582f02ce4f10cb8f}
REFS_ENERGY=${REF_ENERGY:-a1e0c18d3417cd482b6fcb2f45d903dfafc24c37}
REFS_POS=${REF_POS:-6aac4e5bb8894f022627df7c37d97ca14eb22924}
REFS_SUPPORT=${REF_SUPPORT:-b65a2f611b20f7d8e5d43639c4b646f26fc8a76e}
REFS_MESSENGER=${REF_MESSENGER:-174fb7430971cb451bbe0c4fb869f8f65f412f7c}

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
die() { printf 'install: %s\n' "$*" >&2; exit 1; }

has() { case ",$PARTS," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }
profiles() { p="--profile devnet"; for x in energy pos support; do has $x && p="$p --profile $x"; done; echo "$p"; }

messenger_compose() {
  net=${AVERATO_NETWORK:-$(sed -n 's/^AVERATO_PROJECT=//p' "$STATE/secrets.env")_default}
  AVERATO_NETWORK="$net" docker compose -p "$(sed -n 's/^AVERATO_PROJECT=//p' "$STATE/secrets.env")-messenger" \
    --env-file "$STATE/secrets.env" -f "$SRC/averato_payment_messenger/deploy/compose.install.yml" "$@"
}

compose() {
  extra=""
  if [ -n "${AVERATO_NETWORK:-}" ]; then
    extra="-f $STATE/network.override.yml"
  fi
  # shellcheck disable=SC2086
  AVERATO_STATE="$STATE" AVERATO_UID="$(id -u):$(id -g)" docker compose --env-file "$STATE/secrets.env" \
    -f "$HERE/compose.yml" $extra "$@"
}

prerequisites() {
  for c in docker git openssl; do command -v "$c" >/dev/null || die "$c is needed"; done
  docker compose version >/dev/null 2>&1 || die "docker compose (v2) is needed"
}

sources() {
  repos="averato_ledger:$REFS_LEDGER averato_gateway:$REFS_GATEWAY averato_contracts:$REFS_CONTRACTS"
  has energy && repos="$repos averato_energy:$REFS_ENERGY"
  has pos && repos="$repos averato_pos:$REFS_POS"
  has support && repos="$repos averato_support:$REFS_SUPPORT"
  has messenger && repos="$repos averato_payment_messenger:$REFS_MESSENGER"
  if [ -n "$SRC" ]; then
    for pair in $repos; do [ -d "$SRC/${pair%%:*}" ] || die "$SRC/${pair%%:*} is missing"; done
    return
  fi
  SRC="$STATE/src"
  mkdir -p "$SRC"
  for pair in $repos; do
    r=${pair%%:*} ref=${pair#*:}
    if [ ! -d "$SRC/$r/.git" ]; then git clone -q "https://github.com/averato/$r.git" "$SRC/$r"; fi
    git -C "$SRC/$r" fetch -q origin && git -C "$SRC/$r" checkout -q "$ref"
  done
}

images() {
  say "building the images (the first time takes a while: the Ledger compiles averato_pq's Rust NIF)"
  if [ ! -f "$SRC/averato_gateway/contracts/AverToken.aes" ]; then
    (umask 022; cp -r "$SRC/averato_contracts/contracts" "$SRC/averato_gateway/contracts")
  fi
  chmod -R a+rX "$SRC/averato_gateway/contracts"      # read by the image's own user
  docker build -q -t averato-gateway "$SRC/averato_gateway" >/dev/null
  docker build -q -t averato-ledger "$SRC/averato_ledger" >/dev/null
  for x in energy pos support; do has $x && docker build -q -t "averato-$x" "$SRC/averato_$x" >/dev/null; done
  return 0
}

secrets() {
  old_umask=$(umask); umask 077
  mkdir -p "$STATE" "$STATE/gateway" "$STATE/devnet"
  chmod 700 "$STATE" "$STATE/gateway"
  if [ ! -f "$STATE/secrets.env" ]; then
    {
      echo "DB_PASSWORD=$(openssl rand -hex 24)"
      echo "JWT_SECRET=$(openssl rand -hex 48)"
      echo "AVER_GATEWAY_TOKEN=$(openssl rand -hex 32)"
      echo "LEDGER_PORT=${LEDGER_PORT:-8783}"
      echo "AVERATO_PROJECT=${AVERATO_PROJECT:-averato}"
      echo "DASHBOARD_PORT=${DASHBOARD_PORT:-8802}"
      echo "DESK_PORT=${DESK_PORT:-8803}"
      echo "POS_PORT=${POS_PORT:-8795}"
    } > "$STATE/secrets.env"
    chmod 600 "$STATE/secrets.env"
    say "secrets generated: $STATE/secrets.env (0600, never printed)"
  fi
  if has messenger && ! grep -q '^APM_NAME_KEY=' "$STATE/secrets.env"; then
    {
      echo "MESSENGER_DB_PASSWORD=$(openssl rand -hex 24)"
      echo "APM_NAME_KEY=$(openssl rand 32 | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
      echo "MESSENGER_PORT=${MESSENGER_PORT:-8103}"
    } >> "$STATE/secrets.env"
  fi
  if [ -n "${AVERATO_NETWORK:-}" ]; then
    printf 'networks:\n  default:\n    name: %s\n    external: true\n' "$AVERATO_NETWORK" > "$STATE/network.override.yml"
  fi
  umask "$old_umask"
}

devnet_accounts() {
  [ -n "${AVER_NODE_URL:-}" ] && return
  [ -f "$STATE/devnet/keys.json" ] && return
  say "making the development chain's test accounts"
  # new accounts need a new chain: an old development chain (container and data) would not know them
  compose --profile devnet rm -sf devnet >/dev/null 2>&1 || true
  docker volume rm "$(sed -n 's/^AVERATO_PROJECT=//p' "$STATE/secrets.env")_devnetdata" >/dev/null 2>&1 || true
  docker run --rm --user "$(id -u):$(id -g)" -v "$STATE/devnet:/out" -w /app/gateway averato-gateway node --input-type=module -e "
    import fs from 'node:fs'; import { MemoryAccount } from '@aeternity/aepp-sdk'
    const names = ['admin', 'alice', 'bob'], keys = {}
    for (const n of names) { const a = MemoryAccount.generate(); keys[n] = { address: a.address, secretKey: a.secretKey } }
    fs.writeFileSync('/out/keys.json', JSON.stringify(keys, null, 2), { mode: 0o600 })
    const genesis = names.map((n) => '    ' + keys[n].address + ': 999999999999999983222784').join('\n')
    fs.writeFileSync('/out/aeternity.yaml', ['system:', '  dev_mode: true', '  plugins: []', 'dev_mode:', '  auto_emit_microblocks: true',
      'fork_management:', '  network_id: ae_dev', 'chain:', '  persist: true', '  db_path: /home/aeternity/node/data', '  hard_forks:', '    \"1\": 0', '    \"7\": 1',
      '  genesis_accounts:', genesis, 'mining:', '  beneficiary: ' + keys.admin.address,
      'http:', '  external:', '    port: 3013', '    listen_address: 0.0.0.0', '  internal:', '    port: 3113', '    listen_address: 0.0.0.0',
      '  endpoints:', '    dry-run: true', ''].join('\n'), { mode: 0o644 })"
  chmod 600 "$STATE/devnet/keys.json"
  chmod 644 "$STATE/devnet/aeternity.yaml"
}

funder_key() {
  if [ -n "${AVER_NODE_URL:-}" ]; then
    [ -n "${AVER_FUNDER_KEY:-}" ] || die "AVER_NODE_URL is set: AVER_FUNDER_KEY must hold a funded key on that chain"
    echo "$AVER_FUNDER_KEY"
  else
    sed -n 's/.*"secretKey": *"\([^"]*\)".*/\1/p' "$STATE/devnet/keys.json" | head -1
  fi
}

funder_has_coin() {   # the deployment pays its fees from the funder's account: check it holds coin first
  [ -n "${AVER_NODE_URL:-}" ] && return 0
  addr=$(sed -n 's/.*"address": *"\(ak_[^"]*\)".*/\1/p' "$STATE/devnet/keys.json" | head -1)
  bal=$(compose exec -T devnet sh -c "curl -s http://127.0.0.1:3013/v3/accounts/$addr" | sed -n 's/.*"balance": *\([0-9]*\).*/\1/p')
  [ -n "$bal" ] && [ "$bal" != 0 ] || die "the development chain does not know the funding account (an old chain?): run ./install.sh down, remove $STATE/devnet, and install again"
}

wait_http() {   # service, port, path, what
  i=0
  until compose exec -T "$1" sh -c "command -v curl >/dev/null && curl -fs http://127.0.0.1:$2$3 >/dev/null || node -e \"fetch('http://127.0.0.1:$2$3').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))\"" >/dev/null 2>&1; do
    i=$((i + 1)); [ $i -lt 120 ] || die "$4 did not answer (docker compose logs $1)"; sleep 2
  done
}

install() {
  prerequisites
  secrets
  sources
  images
  devnet_accounts
  if [ -z "${AVER_NODE_URL:-}" ]; then
    say "starting the development chain, the compiler and the database"
    compose --profile devnet up -d devnet compiler postgres
    wait_http devnet 3013 /v3/status "the development chain"
  else
    compose up -d compiler postgres
  fi
  if [ ! -f "$STATE/gateway/deployment.json" ]; then
    funder_has_coin
    say "deploying the contracts"
    AVER_FUNDER_KEY=$(funder_key) compose --profile deploy run --rm deploy >/dev/null
  fi
  [ -f "$STATE/gateway/deployment.json" ] || die "the deployment did not finish (docker compose logs deploy)"
  say "starting the gateway and the Ledger"
  compose up -d gateway ledger
  check
  parts
}

parts() {
  if has energy; then
    say "energy: the meter service, the producer's dashboard and the energy desk"
    (umask 077; mkdir -p "$STATE/energy/shared"); chmod 700 "$STATE/energy"
    [ -f "$STATE/energy/dashboard.password" ] || { openssl rand -hex 12 > "$STATE/energy/dashboard.password"; chmod 600 "$STATE/energy/dashboard.password"; }
    compose --profile energy up -d energy-meter energy-dashboard energy-desk
  fi
  if has pos; then
    say "pos: a demo shop and its till"
    (umask 077; mkdir -p "$STATE/pos"); chmod 700 "$STATE/pos"
    compose --profile tool run --rm tool node installer/setup-parts.mjs merchant-key
    compose --profile pos up -d pos
  fi
  if has support; then
    if [ -n "${EAGENT_URL:-}" ] && [ -n "${EAGENT_TOKEN_FILE:-}" ]; then
      say "support: the support bridge to the eAgent at $EAGENT_URL"
      (umask 077; mkdir -p "$STATE/support"); chmod 700 "$STATE/support"
      install -m 600 "$EAGENT_TOKEN_FILE" "$STATE/support/eagent-token"
      compose --profile tool run --rm tool node installer/setup-parts.mjs support-key
      compose --profile support run --rm -e EAGENT_TOKEN_FILE=/state/eagent-token support-bridge node setup.mjs
      compose --profile support up -d support-bridge
    else
      say "support: skipped (it needs an eAgent instance: set EAGENT_URL and EAGENT_TOKEN_FILE and run again)"
    fi
  fi
  if has messenger; then
    say "messenger: the phone app and its server (the first build takes a while)"
    messenger_compose up -d --build >/dev/null
  fi
  [ -z "$PARTS" ] || parts_check
}

parts_check() {
  if has energy; then
    p=$(sed -n 's/^DASHBOARD_PORT=//p' "$STATE/secrets.env"); p=${p:-8802}; d=$(sed -n 's/^DESK_PORT=//p' "$STATE/secrets.env"); d=${d:-8803}
    wait_url "http://127.0.0.1:$d/" "the energy desk"; wait_url "http://127.0.0.1:$p/" "the producer's dashboard"
    echo "  energy desk        http://127.0.0.1:$d/"
    echo "  producer dashboard http://127.0.0.1:$p/   (password: $STATE/energy/dashboard.password)"
  fi
  if has pos; then
    p=$(sed -n 's/^POS_PORT=//p' "$STATE/secrets.env"); p=${p:-8795}
    wait_url "http://127.0.0.1:$p/" "the POS"
    echo "  POS till           http://127.0.0.1:$p/   (demo shop: $STATE/pos/shop.json)"
  fi
  if has messenger; then
    p=$(sed -n 's/^MESSENGER_PORT=//p' "$STATE/secrets.env"); p=${p:-8103}
    wait_url "http://127.0.0.1:$p/" "the Messenger"
    echo "  Messenger          http://127.0.0.1:$p/   (open it in a browser on this machine)"
  fi
  return 0
}

wait_url() {
  i=0
  until curl -fs -o /dev/null "$1"; do i=$((i + 1)); [ $i -lt 60 ] || die "$2 did not answer at $1"; sleep 2; done
}

check() {
  port=$(sed -n 's/^LEDGER_PORT=//p' "$STATE/secrets.env")
  i=0
  until status=$(curl -fs "http://127.0.0.1:${port}/v1/status" 2>/dev/null); do
    i=$((i + 1)); [ $i -lt 120 ] || die "the Ledger did not answer on 127.0.0.1:${port} (docker compose logs ledger)"; sleep 2
  done
  # Its parts are checked a little after it starts: wait (up to 3 minutes) until every part has a state.
  i=0
  while echo "$status" | grep -q '"state":"unknown"' && [ $i -lt 90 ]; do
    sleep 2; i=$((i + 1)); status=$(curl -fs "http://127.0.0.1:${port}/v1/status" 2>/dev/null || echo "$status")
  done
  echo "$status" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("Averato payment system:", d["overall"])
for c in d["components"]: print("  %-14s %s" % (c["id"], c["state"]))
' 2>/dev/null || echo "$status"
  say "Ledger API: http://127.0.0.1:${port}/v1   state: $STATE"
}

cmd=install
while [ $# -gt 0 ]; do
  case "$1" in
    --src) SRC=$(cd "$2" && pwd); shift 2 ;;
    --with) PARTS="$2"; shift 2 ;;
    install|status|down) cmd=$1; shift ;;
    *) sed -n '2,21p' "$0"; exit 2 ;;
  esac
done
# shellcheck disable=SC2046   # the profile list splits into words on purpose
case "$cmd" in
  install) install ;;
  status) compose $(profiles) ps; has messenger && messenger_compose ps; check; [ -z "$PARTS" ] || parts_check ;;
  down)
    # the Messenger by its project name (no sources needed), and the core in any case
    docker compose -p "$(sed -n 's/^AVERATO_PROJECT=//p' "$STATE/secrets.env")-messenger" down 2>/dev/null || true
    compose $(profiles) --profile energy --profile pos --profile support down ;;
esac
