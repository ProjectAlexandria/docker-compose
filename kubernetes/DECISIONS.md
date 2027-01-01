# Kubernetes decision log (FAB-226)

Short record of the approved plan (rev 1). Reasons are in one line each.

| # | Decision | Why |
|---|---|---|
| D1 | Helm chart, not Kustomize | 10 near-identical services come from one `services:` map; lint/template/unittest work without a cluster |
| D2 | Lives in `kubernetes/` of this repo (`alexandria/`, `kind/`, `README.md`) | Same repo and review flow as compose; versions pinned in one place |
| D3 | One namespace (`alexandria`); ingress controller in `traefik` | Matches compose's single network; NetworkPolicies isolate |
| D4 | Standard Ingress with configurable `ingressClassName`; Traefik v3 tested; Grafana served from sub-path; dashboard off; TLS optional | Portable across controllers, no Traefik-only middleware |
| D5 | Postgres and SFTP are ClusterIP (use port-forward); NodePort/LoadBalancer optional | Secure default; compose published the DB port |
| D6 | PVCs with configurable storage class; Postgres StatefulSet; shared folder ReadWriteMany by default (RWO on kind); `/projects` via existing claim or hostPath, emptyDir otherwise | Multi-node clusters need RWX; cannot be tested here |
| D7 | No default passwords; `existingSecret` required, chart fails at render time without it | Public repo; no default credentials |
| D8 | Config-server DB password placeholder rewritten by an init container to `${POSTGRES_PASSWORD}`, resolved from each service's env | Remote config beats local env vars, so the placeholder route is used |
| D9 | Probes replace `depends_on`; services are workers without HTTP, so process probe (HTTP opt-in); init container waits for config-server | Found in the kind smoke test; plan assumed actuator on all services |
| D10 | Requests plus memory limit, no CPU limit; `-XX:MaxRAMPercentage=75` | Avoids throttling; fits a CI node |
| D11 | Infra versions as in compose (FAB-215); Alexandria images `main@sha256:` digest-pinned via `scripts/pin-digests.sh` | Reproducible until releases exist |
| D12 | Restricted pod security (non-root, drop ALL, seccomp, no SA token); SFTP is SFTPGo as uid 10001 with key-only login (no exception, FAB-242) | Security review FAB-235 waiver closed |
| D13 | Default-deny NetworkPolicies with minimal allows; internet 443 only for github/gitlab-initiator | Least privilege |
| D14 | kind is the test target (CI smoke test) | Standard in CI; k3d brings its own Traefik |

Deviation from the plan: D9 changed after the smoke test (no actuator on the workers, wait init container added). Compose is unchanged and runs side by side.
