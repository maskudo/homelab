# AGENTS.md

Guidance for AI code assistants working in this repository.

## About this repo

Single-node K3s homelab delivered via GitOps (ArgoCD). Hosts media services,
personal apps, and infrastructure experiments.

**This repo exists for the owner to learn infrastructure, GitOps, and Kubernetes
— not just to run services.** That's the single most important thing to know.

## How to work here

Read this section before every task. The user's priorities, in order:

1. **Teach while doing.** Before executing a non-trivial change, explain:
   - what the new concept is (chart, CRD, pattern, operator),
   - why it fits here,
   - what the main tradeoffs vs alternatives are.
   One short paragraph is enough — don't lecture, but don't skip it either.
2. **Explain errors before fixing them.** When debugging, state what the error
   actually means in plain language (not just "I'll fix X"). The fix is less
   valuable than understanding why it broke.
3. **Surface tradeoffs on small decisions too.** Even "which chart", "pinned vs
   latest", "`:latest` vs semver" is a learning opportunity. If there's a
   genuine choice, name it and give the user a sentence of context.
4. **Don't just execute requests without framing them.** If the user asks for
   something whose implications they may not fully see (e.g. "delete this app"
   when it has a PVC), surface the consequence first.

## Behavioral norms (hard rules)

- **IaC-only for running state.** Never `kubectl annotate|patch|delete|apply` to
  nudge cluster state. Every desired change goes through git → ArgoCD.
  Exception: cleaning up genuine orphans that have no git source of truth
  (e.g. resources left behind by an Application deleted without finalizer).
  Flag the exception when it applies.
- **Stage, don't commit.** Agents stage with `git add` and show `git status`.
  The user runs the commit themselves. Never run `git commit`.
- **Pinned versions, not `:latest`.** New images and charts must pin a semver
  tag. Renovate is set up to open PRs for bumps — we trade freshness for
  visibility of what's changing.
- **ArgoCD Applications carry `resources-finalizer.argocd.argoproj.io`.**
  This means `git rm services/k8s/apps/foo.yml` (or `kubectl delete app foo`)
  cascades to delete the app's resources, including PVCs. Treat Application
  deletion as destructive — same care as `DROP TABLE`. Media files on
  `/mnt/media` are safe (hostPath, not managed by k8s) but PVC-backed app
  state (configs, caches, Postgres DBs) is gone.

## Repository structure

Three tiers:

1. **`infra/`** — provision and configure hosts.
   - `infra/incus/` — Terraform-provisioned Incus VMs (preferred VM platform).
   - `infra/hosts/*` — Ansible playbooks for host configuration.
2. **`services/k8s/`** — K8s manifests, delivered by ArgoCD. This is the main
   workspace.
3. **`services/docker/`** — Docker Compose stacks for services not (yet)
   on K8s.

## Core technologies

| Layer | Tool | Notes |
|---|---|---|
| Kubernetes | K3s | single-node, `--disable=traefik` |
| GitOps | ArgoCD | app-of-apps, sync-waves, finalizer-cascading delete |
| Chart template | `bjw-s-labs/helm-charts/app-template` | default for stateless apps; pinned semver |
| Ingress | Traefik | installed via ArgoCD, exposed via klipper LB |
| TLS | cert-manager + reflector | wildcard `*.manujkarki.com.np`, Cloudflare DNS-01 |
| Postgres | CloudNativePG (cnpg) | single `cnpg-cluster` + per-app `Database` CRs |
| Secrets | sops + age via `sops-secrets-operator` | `*.sops.yml` files decrypt into real Secrets |
| Updates | Renovate (Mend hosted) | PRs for chart + image bumps |
| Dashboard | gethomepage/homepage | discovers services via `gethomepage.dev/*` ingress annotations |
| Monitoring | kube-prometheus-stack | Prometheus + Grafana + Alertmanager |
| Dev shell | Nix + direnv | `age`, `sops`, `ssh-to-age`, `argocd`, `kubectl` |

## Kubernetes layout

```
services/k8s/
├── bootstrap/        one-time: root Application, bootstrap docs
├── apps/             child Applications (one file per service)
├── argocd/           Helm values for the self-managed ArgoCD chart
├── cnpg/             Postgres operator + cluster values
├── cert-manager/     Certificate + reflector config
└── <service>/        per-service manifests or Helm values
```

**App-of-apps**: `services/k8s/bootstrap/root.yml` is a single ArgoCD
Application that watches `services/k8s/apps/`. Every child Application lives
there. Adding a service = drop a new file in `apps/` and commit.

**Sync waves** (`argocd.argoproj.io/sync-wave` annotation) order siblings:

| Wave | Apps                                               |
|------|----------------------------------------------------|
| -3   | argocd (self-managing)                             |
| -2   | sops-secrets-operator                              |
| -1   | reflector                                          |
|  0   | cert-manager                                       |
|  1   | traefik, cnpg-operator                             |
|  2   | kube-prometheus-stack, all app services            |
|  3   | cnpg-cluster (managed roles reconciled after secrets) |

**Why `cnpg-cluster` is on wave 3**: adding a new managed role to
`cluster-values.yml` only takes effect when its password Secret exists. If
cnpg-cluster synced on the same wave as the app that owns the password
SopsSecret, there's a race — cnpg could try to reconcile the role before
sops-operator materializes the Secret. Keeping cnpg-cluster on a later wave
guarantees secrets are in place first.

## Patterns and conventions

### New stateless service

Use `bjw-s-labs/helm-charts/app-template` chart. Two files:

- `services/k8s/<name>/values.yml` — chart values (image, ports, ingress, persistence).
- `services/k8s/apps/<name>.yml` — Argo Application, multi-source (chart repo + values from git), sync-wave `"2"`, with the resources-finalizer.

See `services/k8s/sonarr/` for the canonical example.

### TLS

Wildcard cert `apps-certificate-secret` (`*.manujkarki.com.np`) lives in
`cert-manager` and is reflected into namespaces listed in
`services/k8s/cert-manager/certificate.yml`. Ingresses reference it directly
— no per-app Certificate.

### Media volumes

Media and bulk data live at `/mnt/media/{Shows,Movies,Music,Audiobooks,Photos,ImpDocs}`
on the host. Mount via `hostPath` at the **same path** inside containers
(`/mnt/media/...` → `/mnt/media/...`). Keeps logs and config paths unambiguous
across Jellyfin, qBittorrent, Sonarr, Radarr, Lidarr, slskd.

### Homepage dashboard integration

Every user-facing Ingress gets:

```yaml
gethomepage.dev/enabled: "true"
gethomepage.dev/name: "<Display Name>"
gethomepage.dev/group: "Media" | "Downloads" | "Apps" | "Infra"
gethomepage.dev/icon: "<name>.png"
```

Icons come from the [dashboard-icons](https://github.com/walkxcode/dashboard-icons)
repo.

### cnpg Postgres for a new app

1. Add a managed role to `services/k8s/cnpg/cluster-values.yml` (under
   `cluster.roles`), referencing a password Secret named `cnpg-<app>-user`.
2. Create `services/k8s/<app>/database-user-secret.sops.yml` — a SopsSecret
   that produces the referenced Secret with
   **`type: kubernetes.io/basic-auth`**. See the footgun section below.
3. Create a `Database` CR in the app's dir: `cnpg-cluster` as cluster, name
   = app, owner = role name.
4. App connects to `cnpg-cluster-rw.database.svc.cluster.local:5432`.

### Secrets

Encrypted `*.sops.yml` files sit next to the manifests they belong to.
`sops-secrets-operator` watches `SopsSecret` CRDs and materializes real
Secrets. Only `*.sops.yml` is committed; plain `*secret.yml` is gitignored.

## Known gotchas / footguns

Keep this list honest — if you learn something the hard way, add it.

- **cnpg managed-role passwordSecret must be `type: kubernetes.io/basic-auth`.**
  With `Opaque`, the cnpg controller *silently* skips password sync — the app
  will fail auth and no obvious error appears. Secret `type` is also immutable,
  so fixing it requires deleting the Secret so the operator recreates it.
- **cnpg `Database` CR default `databaseReclaimPolicy: retain`.** Deleting
  the CR leaves the Postgres DB intact. Dropping requires explicit
  `DROP DATABASE` + `DROP ROLE` in `psql`.
- **`DROP DATABASE` can't run in a transaction block.** `psql -c "stmt1; stmt2;"`
  wraps in a txn — use one invocation per statement.
- **Local-path PVCs land on the system disk** (`/var/lib/rancher/k3s/storage/`),
  not on `/mnt/media`. Media is hostPath-mounted, independently.
- **Grafana admin password + checksum annotations** cause kube-prometheus-stack
  to show "Synced but OutOfSync" in Argo. Handled via `ignoreDifferences` in
  `services/k8s/apps/kube-prometheus-stack.yml`.
- **LinuxServer images (`lscr.io/linuxserver/*`)**: without `PUID`/`PGID` env,
  run as default (911:911) or root. We set `PUID=1000 / PGID=1000` so new
  files match existing `/mnt/media/*` ownership.
- **Argo Application finalizer = destructive delete.** All Applications have
  `resources-finalizer.argocd.argoproj.io`. Removing an app from
  `services/k8s/apps/` triggers resource (including PVC) deletion. To stop
  managing an app without destroying it: patch out the finalizer first
  (`kubectl patch app foo -p '{"metadata":{"finalizers":null}}' --type=merge`),
  then remove the file.
- **cnpg managed-role reconciliation is sticky on failure.** If cnpg tries
  to create a role but the password Secret isn't there yet, it logs
  `cannotReconcile: secret not found` and parks the role in
  `pending-reconciliation`. It does NOT retry on secret create — recovery
  waits for the next full operator resync (minutes to an hour) or a Cluster
  CR change. Sync-wave ordering (apps on wave 2, cnpg-cluster on wave 3)
  helps but doesn't fully prevent it: `SopsSecret → Secret` materialization
  is async, so the operator can read the Cluster CR update *before* the
  Secret lands on a fast Argo sync. **Especially when adding a new managed
  role to an already-running cluster, assume you will need the restart.**
  Diagnosis: `kubectl get cluster -n database <name> -o
  jsonpath='{.status.managedRolesStatus.cannotReconcile}'` will show the
  stuck role. Recovery: `kubectl rollout restart deploy -n cnpg-system
  cnpg-operator-cloudnative-pg` forces a full re-read. Pod's next retry
  (within ~30s of restart) will then auth successfully.
- **Helm charts with external `$ref` in `values.schema.json` fail to render.**
  Some charts (e.g. `authelia/authelia`) ship a schema that references an
  external URL like `https://charts.authelia.com/definitions.json`. Helm's
  validator doesn't fetch external `$ref`s, so loading fails before validation
  starts — Argo surfaces this as `failing loading ... external schema $ref
  resolution is not supported`. Fix: set `spec.sources[].helm.skipSchemaValidation:
  true` on the Argo Application (requires Argo CD v2.11+ and Helm 3.17+).
  Tradeoff: no render-time validation of `values.yml`; typos surface as pod
  startup errors instead. Watch pod logs on first sync.

## Common commands

### Dev shell

```bash
direnv allow     # or: nix develop
```

### Cluster bootstrap (one-time)

See `services/k8s/bootstrap/README.md`. Three steps: install ArgoCD helm,
seed the sops age-key secret, apply `root.yml`.

### Adding a service (the normal case)

1. `services/k8s/<service>/values.yml` — bjw-s app-template values.
2. `services/k8s/apps/<service>.yml` — Argo Application with finalizer +
   sync-wave `"2"`.
3. Stage, commit (user), push. ArgoCD picks it up on next sync.

### SOPS / age

```bash
sops encrypt secret.yml > secret.sops.yml
sops decrypt secret.sops.yml > secret.yml
sops secret.sops.yml                 # edit in place

ssh-to-age -private-key -i ~/.ssh/id_ed25519 -o key.txt
ssh-to-age            -i ~/.ssh/id_ed25519.pub -o public_key.txt

kubectl create secret generic sops-age-key-file \
  --from-file=key=key.txt -n sops
```

### Ansible (host config)

```bash
cd infra/hosts/ubuntu-vm
ansible-playbook -i hosts.ini -K -u ubuntu-base local.yml
ansible-playbook local.yml -b --tags k3s -i hosts.ini
```

### Terraform (Incus VMs)

```bash
cd infra/incus
terraform init && terraform apply
```

## Key files

- `.sops.yaml` — SOPS encryption rules + age recipient.
- `flake.nix` — dev shell.
- `renovate.json` — update policy (groups, schedule, pinning).
- `services/k8s/bootstrap/root.yml` — the root Application.
- `services/k8s/apps/*.yml` — child Applications.
- `services/k8s/argocd/values.yml` — ArgoCD chart values.
- `services/k8s/cnpg/cluster-values.yml` — Postgres cluster + managed roles.
- `services/k8s/cert-manager/certificate.yml` — wildcard cert + reflector targets.

## Gitignored

Anything matching `*secret.yml` / `*secret.yaml` is gitignored. Only the
encrypted `*.sops.yml` / `*.sops.yaml` is committed.
