# AGENTS.md

Guidance for AI code assistants working in this repository.

## Repository overview

Homelab Infrastructure-as-Code. Single-node K3s cluster running services via
ArgoCD (GitOps), plus a Docker Compose catalog for services not (yet) on K8s
and Terraform/Ansible for the layers underneath.

Three tiers:

1. **`infra/`** — provision and configure hosts
   - `infra/incus/` — Terraform provisioning of Incus VMs (legacy; K3s now runs
     on bare metal)
   - `infra/hosts/pizero/`, `infra/hosts/ubuntu-vm/` — Ansible playbooks for
     host configuration (K3s install, Docker, core utils)
2. **`services/k8s/`** — K8s manifests, delivered by ArgoCD
3. **`services/docker/`** — Docker Compose stacks (audiobookshelf, authelia,
   immich, nginx, traefik, vaultwarden, etc.)

## Core technologies

- **K3s** — single-node Kubernetes
- **ArgoCD** — GitOps for all K8s workloads (app-of-apps pattern)
- **Helm / Kustomize** — packaging, both used via ArgoCD Applications
- **Traefik** — ingress controller (installed via ArgoCD, not K3s built-in)
- **cert-manager** — Let's Encrypt wildcard cert via Cloudflare DNS-01
- **reflector** — copies the wildcard cert secret into app namespaces
- **cnpg (CloudNativePG)** — Postgres operator + cluster for apps
- **sops + age** — encrypted secrets in git, decrypted by `sops-secrets-operator`
- **Nix / direnv** — reproducible dev shell (`age`, `sops`, `ssh-to-age`, `argocd`)
- **Ansible** — host configuration
- **Terraform / OpenTofu** — Incus VM provisioning

## Kubernetes layout

```
services/k8s/
├── bootstrap/        one-time: root Application + bootstrap instructions
├── apps/             child Applications (one file per service, sync-wave annotated)
├── argocd/           Helm values for the ArgoCD chart (self-managed)
└── <service>/        per-service manifests (kustomize, Helm values, SopsSecrets)
```

**App-of-apps**: `services/k8s/bootstrap/root.yml` is a single ArgoCD
Application that watches `services/k8s/apps/`. ArgoCD creates every child
Application from that directory. Adding a service = drop a new file in
`apps/` and commit.

**Sync waves** control ordering across sibling Applications (annotation
`argocd.argoproj.io/sync-wave`):

| Wave | Apps                        |
|------|-----------------------------|
| -3   | argocd (self-managing)      |
| -2   | sops-secrets-operator       |
| -1   | reflector                   |
|  0   | cert-manager                |
|  1   | traefik, cnpg-operator      |
|  2   | everything else             |

**Storage**: single-node means `local-path` (K3s built-in) for every PVC.
Media and bulk data live at `/mnt/media` on the host and are mounted into
pods via `hostPath` (e.g. Navidrome, Jellyfin, filebrowser).

## Common commands

### Dev shell

```bash
direnv allow     # or: nix develop
```

### Cluster bootstrap (one-time)

See `services/k8s/bootstrap/README.md`. Three commands:

1. `helm install argocd argo/argo-cd ...`
2. Seed the sops age-key secret in the `sops` namespace
3. `kubectl apply -f services/k8s/bootstrap/root.yml`

### Adding a K8s service

1. Create `services/k8s/<service>/` with manifests (kustomize) or Helm values.
2. Create `services/k8s/apps/<service>.yml` — an ArgoCD Application with a
   `sync-wave` annotation (default `"2"`).
3. Commit and push. ArgoCD picks it up on the next sync.

### Working with an app locally (bypassing ArgoCD)

```bash
kubectl apply -k services/k8s/<service>/
# or, for an overlay:
kubectl apply -k services/k8s/<service>/overlays/production/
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

### SOPS / age

```bash
sops encrypt secret.yml > secret.sops.yml
sops decrypt secret.sops.yml > secret.yml
sops secret.sops.yml                 # edit in place

ssh-to-age -private-key -i ~/.ssh/id_ed25519 -o key.txt
ssh-to-age            -i ~/.ssh/id_ed25519.pub -o public_key.txt

# K8s secret for sops-secrets-operator to use
kubectl create secret generic sops-age-key-file \
  --from-file=key=key.txt -n sops
```

## Key files

- `.sops.yaml` — SOPS encryption rules + age recipient
- `flake.nix` — dev shell
- `services/k8s/bootstrap/root.yml` — ArgoCD root Application
- `services/k8s/apps/*.yml` — child Applications (one per service)
- `services/k8s/argocd/values.yml` — ArgoCD Helm values
- `services/k8s/cert-manager/certificate.yml` — wildcard cert + reflector config

## Patterns worth knowing

### TLS for an app

The wildcard cert `apps-certificate-secret` (`*.manujkarki.com.np`) lives in
`cert-manager` and is reflected into the namespaces listed in
`services/k8s/cert-manager/certificate.yml`. Point an Ingress at that
secretName; no per-app Certificate resource needed.

### Media volumes

Pods that need media read `/mnt/media/<kind>` on the host via `hostPath`
(e.g. `/mnt/media/Music`, `/mnt/media/Shows`). Mount read-only where the pod
only needs to read.

### Secrets

Encrypted `*.sops.yml` files live alongside the manifests. The
`sops-secrets-operator` watches `SopsSecret` CRDs, decrypts with the age key
in the `sops` namespace, and materializes real Kubernetes Secrets.

## Gitignored

All `*secret.yml` / `*secret.yaml` are gitignored. Only `*.sops.yml` /
`*.sops.yaml` encrypted versions are committed.
