# Alexandria on Kubernetes (run guide)

Helm chart `kubernetes/alexandria/` deploys everything `docker-compose.yml` deploys. Compose is unchanged; both run side by side. Tested target: **kind** with Traefik v3 (see CI). Key design choices are in [DECISIONS.md](DECISIONS.md).

> **Security warning: no authentication on the engine.** `/engine-rest`, `/operaton` and `/camunda` have no auth. Do not expose the Ingress to untrusted networks (keep it on a private network or behind an authenticating proxy). Authentication is tracked in FAB-243.

## Prerequisites
kind, Helm 3, kubectl, Docker. Use one release per namespace (service names like `db` and `config-server` are fixed because config-server's default configs reference them).

## 1. Cluster and ingress controller
```bash
kind create cluster --config kubernetes/kind/kind-config.yaml
helm repo add traefik https://traefik.github.io/charts
helm install traefik traefik/traefik --version 43.4.0 -n traefik --create-namespace \
  --set image.tag=v3.8.3 --set ingressClass.name=traefik --set service.spec.type=ClusterIP --wait
```

## 2. Create the Secret (no defaults are shipped)
```bash
kubectl create namespace alexandria
kubectl -n alexandria create secret generic alexandria-secrets \
  --from-literal=postgres-password="$(openssl rand -hex 16)" \
  --from-literal=grafana-admin-password="$(openssl rand -hex 16)"
```
SFTP has no password: it accepts SSH keys only. Pass your public key at install (step 3). The chart fails at render time if `existingSecret` is not set. External Secrets Operator or SOPS work through the same Secret name.

## 3. Install
```bash
helm install alexandria kubernetes/alexandria -n alexandria -f kubernetes/ci-values.yaml \
  --set "sftp.authorizedKeys[0]=$(cut -d' ' -f1,2 ~/.ssh/id_ed25519.pub)"
kubectl -n alexandria wait --for=condition=Ready pod --all --timeout=15m
```
`ci-values.yaml` is sized for kind and uses ReadWriteOnce for the shared folder. On a real cluster use an RWX storage class for `persistence.alexandriadata.storageClassName` (default access mode is ReadWriteMany).

## 4. Verify
```bash
kubectl -n traefik port-forward svc/traefik 8080:80 &
curl -I http://localhost:8080/operaton/app/      # engine UI
curl http://localhost:8080/engine-rest/engine
curl http://localhost:8080/grafana/api/health
kubernetes/scripts/smoke.sh                        # everything above plus service start checks, config-server health, pg_isready, SFTP key upload
kubectl -n alexandria port-forward svc/db 5432:5432     # Postgres
kubectl -n alexandria port-forward svc/sftp 2222:2222   # SFTP
```

Expected: the three `curl` calls return HTTP 200 and `smoke.sh` ends without errors. Nothing is exposed outside the cluster except through the port-forward you start.

**TLS:** set `ingress.tls` to e.g. `[{secretName: alexandria-tls, hosts: [alexandria.example.org]}]` and create that Secret (or let cert-manager create it via `ingress.annotations`). Off by default, like compose. TLS is untested (see below).

## 5. Uninstall
```bash
helm uninstall alexandria -n alexandria
kubectl -n alexandria delete pvc --all     # PVCs are kept by default
kind delete cluster --name alexandria
```

## Design notes
- **Images:** infrastructure uses the same fixed versions as compose (Traefik v3.8.3, Postgres 14.25, Grafana 13.4.1, SFTPGo v2.7.1). Alexandria images are `main@sha256:...`; refresh with `kubernetes/scripts/pin-digests.sh`.
- **DB password (D8):** config-server's default `general/application.yml` contains `password: example`. An init container rewrites it on the `/config` volume to `${POSTGRES_PASSWORD}`, which every service resolves from its own env (from the Secret). Remote config would beat a local `SPRING_DATASOURCE_PASSWORD` env var, which is why the placeholder is used. `smoke.sh` checks that config-server does not serve `example`. Existing `/config` volumes that already customised the password are left alone.
- **Security:** all pods non-root, drop ALL, seccomp RuntimeDefault, no service-account token, default-deny NetworkPolicies (only github/gitlab-initiator may reach the internet on 443). **SFTP** is SFTPGo running as uid 10001 (non-root, read-only root filesystem, no added capabilities), key login only, password and keyboard-interactive disabled, no web admin or REST API. Host keys persist on the `sftp-state` PVC. Compose runs the same image. No exceptions remain (FAB-242).
- **Not exposed by default:** Postgres, SFTP (ClusterIP, use port-forward; `postgres.service.type` / `sftp.service.type` are configurable), Traefik dashboard.
- **Ingress:** `ingress.className` (default `traefik`), optional `ingress.host` and `ingress.tls`.
- **/projects:** `persistence.projects.existingClaim` or `.hostPath`; otherwise an emptyDir.

## Values reference (most used)
| Value | Default | Meaning |
|---|---|---|
| `existingSecret` | required | Secret with `postgres-password`, `grafana-admin-password` |
| `sftp.authorizedKeys` | required | SSH public keys (one per entry) allowed to log in as `alexandria` |
| `ingress.className` / `.host` / `.tls` | `traefik` / any / none | Ingress controller class, host match, TLS secrets |
| `persistence.alexandriadata.accessMode` / `.storageClassName` / `.existingClaim` | `ReadWriteMany` / default / none | Shared analysis folder; use `ReadWriteOnce` on one node |
| `persistence.projects.existingClaim` / `.hostPath` | off (emptyDir) | Read-only `/projects` for filesystem-initiator |
| `postgres.maxConnections` | `300` | Each app opens a pool; 100 is exhausted by 11 apps |
| `postgres.service.type`, `sftp.service.type` | `ClusterIP` | `NodePort` / `LoadBalancer` to publish |
| `services.<name>.replicas` | `1` (maven-analyzer and npm-license: `2`) | Replica count per service |
| `services.<name>.http` | `false` | **Probes.** The 10 services are external-task workers without an HTTP server (no `/actuator` on 8080), so they use a process probe. Set `true` only for a service that serves actuator: it then gets `/actuator/health/liveness` and `/readiness` probes and a Service |
| `sftp.networkPolicy.from` | any pod in the cluster | Sources allowed to reach SFTP port 2222. The default covers in-cluster pods and `port-forward` only. **Clients outside the cluster (NodePort or LoadBalancer) need an `ipBlock` entry** with their CIDR, e.g. `[{ipBlock: {cidr: 203.0.113.0/24}}]`; the list replaces the default. Source NAT may change the address the node sees |
| `networkPolicy.internetEgressExcept` | RFC1918 ranges and `169.254.169.254/32` | Excluded from the 443 internet egress of github/gitlab-initiator |
| `networkPolicy.enabled` | `true` | Default-deny plus minimal allows; only github/gitlab-initiator may reach the internet on 443 |
| `jvmOptions` | `-XX:MaxRAMPercentage=75` | JVM flags for all Java pods |

Startup order: services and the engine have an init container that waits for config-server, because the apps fail fast (exit 1) when it is not reachable. Readiness of the workers is only a process check, so `smoke.sh` waits for the `Started` log line and fails on any container restart.

## Findings from the kind smoke test
- The 10 Alexandria services are Camunda external-task workers **without an HTTP server** (no `/actuator` on 8080; the image HEALTHCHECK fails in compose too). The chart therefore uses a process probe and opt-in `services.<name>.http: true`. Readiness does not prove the app is healthy; the smoke test waits for the `Started` log line.
- They start slowly on a small runner (up to about 75 s). The earlier cold-start restarts were caused by starting before config-server was reachable and are fixed by the init container. Postgres runs with `max_connections=300` (`postgres.maxConnections`), because the default 100 is exhausted by 11 apps.

## Not tested
These are not verified and may need adjustment:

A real or multi-node cluster, RWX storage classes, LoadBalancer/NodePort, TLS and cert-manager, ingress controllers other than Traefik v3, real GitHub/GitLab scanning (needs tokens), sizing under load, NetworkPolicy enforcement on CNIs other than kind's default.
