#!/usr/bin/env bash
# Smoke test against a kind cluster with the chart installed in namespace $NS (default alexandria).
set -uo pipefail
NS="${NS:-alexandria}"
fail=0
check() { if "$@"; then echo "OK   $*"; else echo "FAIL $*"; fail=1; fi; }
pf() { # svc localport remoteport
  kubectl -n "$1" port-forward "svc/$2" "$3:$4" >/tmp/pf-$2.log 2>&1 & PF=$!
  for _ in $(seq 1 20); do (echo > /dev/tcp/127.0.0.1/$3) 2>/dev/null && return 0; sleep 0.5; done; return 1
}
stop() { kill "$PF" 2>/dev/null; wait "$PF" 2>/dev/null; }

# Ingress routes through Traefik
pf traefik traefik 18080 80 || { echo "no traefik port-forward"; fail=1; }
for p in /operaton/app/ /engine-rest/engine /grafana/api/health; do
  check curl -fsS -o /dev/null --max-time 20 -L "http://127.0.0.1:18080$p"
done
stop

# Every Spring service + engine + config-server actuator
for s in $(kubectl -n "$NS" get deploy -l app.kubernetes.io/part-of=alexandria -o jsonpath='{.items[*].metadata.name}'); do
  case "$s" in grafana|sftp|workflow-engine) continue;; esac
  pf "$NS" "$s" 18081 8080 || { echo "FAIL port-forward $s"; fail=1; continue; }
  check curl -fsS --max-time 20 "http://127.0.0.1:18081/actuator/health"; echo
  if [ "$s" = config-server ]; then
    body="$(curl -fsS --max-time 20 http://127.0.0.1:18081/alexandria-cleanup/config-server)"
    if grep -q '"password":"example"' <<<"$body"; then echo "FAIL config-server serves the plaintext example DB password"; fail=1
    else echo "OK   config-server serves no plaintext DB password"; fi
  fi
  stop
done

# Postgres and SFTP
check kubectl -n "$NS" exec db-0 -- pg_isready -U postgres
pf "$NS" sftp 12222 2222 && check bash -c '(echo > /dev/tcp/127.0.0.1/12222)'; stop
exit $fail
