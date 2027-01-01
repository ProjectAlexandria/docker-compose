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
  check curl -fsS -o /dev/null --max-time 20 --retry 18 --retry-delay 10 --retry-all-errors -L "http://127.0.0.1:18080$p"
done
stop

# config-server and every Spring service. The 10 services are external-task workers without an HTTP
# server, so the check is: Ready, and "Started" in the log. Services that do serve
# actuator (chart value services.<name>.http=true) also get a /actuator/health call.
for s in $(kubectl -n "$NS" get deploy -l app.kubernetes.io/part-of=alexandria -o jsonpath='{.items[*].metadata.name}'); do
  case "$s" in grafana|sftp|workflow-engine|config-server) continue;; esac
  # Process probes mark the pod Ready at once, so wait for the app to log "Started" (slow on a small runner).
  ok=0
  for _ in $(seq 1 120); do
    # Capture first: "kubectl logs | grep -q" fails under pipefail when grep exits early (SIGPIPE on long logs).
    applog="$(kubectl -n "$NS" logs "deploy/$s" -c "$s" --tail=5000 2>/dev/null || true)"
    if grep -q ' Started ' <<<"$applog"; then ok=1; break; fi
    sleep 5
  done
  if [ "$ok" = 1 ]; then echo "OK   $s logged Started"; else echo "FAIL $s never logged Started"; fail=1; fi
  if kubectl -n "$NS" get svc "$s" >/dev/null 2>&1; then
    pf "$NS" "$s" 18081 8080 && check curl -fsS --max-time 20 "http://127.0.0.1:18081/actuator/health"; echo; stop
  fi
done

# config-server: actuator, and it must not serve the plaintext example DB password (D8)
pf "$NS" config-server 18082 8080 || { echo "FAIL port-forward config-server"; fail=1; }
check curl -fsS --max-time 20 http://127.0.0.1:18082/actuator/health; echo
body="$(curl -fsS --max-time 20 http://127.0.0.1:18082/alexandria-cleanup/config-server)"
if grep -q '"password":"example"' <<<"$body"; then echo "FAIL config-server serves the plaintext example DB password"; fail=1
else echo "OK   config-server serves no plaintext DB password"; fi
stop

# No container in the release may have restarted: the init containers order the startup, so a restart is a real failure.
restarts="$(kubectl -n "$NS" get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{range .status.containerStatuses[*]}{.restartCount}{" "}{end}{"\n"}{end}')"
if awk '{for(i=2;i<=NF;i++) if ($i>0) bad=1} END{exit !bad}' <<<"$restarts"; then
  echo "FAIL restarts detected:"; echo "$restarts"; fail=1
  # Put the cause in the job log itself (artifact upload can fail independently).
  for pod in $(awk '{for(i=2;i<=NF;i++) if ($i>0) {print $1; break}}' <<<"$restarts"); do
    echo "--- $pod last state"
    kubectl -n "$NS" get pod "$pod" -o jsonpath='{range .status.containerStatuses[*]}{.name}{" reason="}{.lastState.terminated.reason}{" exit="}{.lastState.terminated.exitCode}{"\n"}{end}'
    kubectl -n "$NS" logs "$pod" --previous --tail=30 2>&1 | cut -c1-250
  done
else echo "OK   no container restarts"; fi

# Postgres and SFTP
check kubectl -n "$NS" exec db-0 -- pg_isready -U postgres
# SFTP: runs non-root, key login uploads a file, password login is refused.
# SFTP_KEY is the private key whose public half was passed as sftp.authorizedKeys (CI generates it).
check bash -c '[ "$(kubectl -n "$1" exec deploy/sftp -- id -u)" != 0 ]' _ "$NS"
if [ -n "${SFTP_KEY:-}" ]; then
  SSHO=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10)
  pf "$NS" sftp 12222 2222 || { echo "FAIL port-forward sftp"; fail=1; }
  echo "smoke $(date +%s)" > /tmp/sftp-smoke.txt
  check bash -c 'printf "put /tmp/sftp-smoke.txt\nls\n" | sftp -P 12222 "${@:2}" -i "$1" -b - alexandria@127.0.0.1' _ "$SFTP_KEY" "${SSHO[@]}"
  check kubectl -n "$NS" exec deploy/sftp -- test -s /alexandriadata/sftp-smoke.txt
  if ssh -p 12222 "${SSHO[@]}" -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive alexandria@127.0.0.1 true 2>/dev/null
  then echo "FAIL sftp accepted password login"; fail=1; else echo "OK   sftp refuses password login"; fi
  stop
else
  pf "$NS" sftp 12222 2222 && check bash -c '(echo > /dev/tcp/127.0.0.1/12222)'; stop
fi
exit $fail
