# Bootstrap

Three commands take a running K3s node → every service managed by ArgoCD.
Assumes k3s is already installed with `--disable=traefik` and your kubeconfig
points at it.

## Prerequisites

- `/mnt/media` mounted on the host with media subdirs:
  ```bash
  sudo mkdir -p /mnt/media/{Music,Shows,Movies,Audiobooks}
  ```
- Ports **80/tcp**, **443/tcp** open to the host.
- Cloudflare wildcard `A` record `*.manujkarki.com.np` → server public IP.
- `helm` + `kubectl` on your dev box.
- `key.txt` at the repo root — age private key matching the recipient in
  `.sops.yaml`.

## Bootstrap (3 commands)

Run from this directory (`services/k8s/bootstrap/`):

```bash
# a. Seed ArgoCD (one-time; after this it self-manages via apps/argocd.yml)
helm repo add argo https://argoproj.github.io/argo-helm
helm install argocd argo/argo-cd \
  -n argocd --create-namespace \
  --version 9.0.3 \
  -f ../argocd/values.yml

# b. Seed the sops age key (cert-manager's Cloudflare token needs this to decrypt)
kubectl create ns sops
kubectl create secret generic sops-age-key-file \
  --from-file=key=../../../key.txt -n sops

# c. Hand over to GitOps
kubectl apply -f root.yml
```

## Watch it come up

```bash
kubectl get applications -n argocd -w

# Slowest step — wildcard cert via DNS-01, typically 2–10 min
kubectl get certificate -A -w     # apps-certificate-secret READY=True

kubectl get svc -n traefik         # klipper gives the node IP
```

Sync-wave order:

| Wave | Apps                        |
|------|-----------------------------|
| -3   | argocd (self-managing)      |
| -2   | sops-secrets-operator       |
| -1   | reflector                   |
|  0   | cert-manager                |
|  1   | traefik, cnpg-operator      |
|  2   | everything else             |

## Verify

```bash
kubectl get pods -n apps
kubectl get ingress -A
curl -I https://music.manujkarki.com.np
```

## Troubleshooting

- **Everything OutOfSync / `app path does not exist`** — `path:` fields in
  `apps/*.yml` must match repo layout (`services/k8s/<app>`).
- **Wildcard cert stuck `False` >15 min** —
  `kubectl describe certificate -n cert-manager apps-certificate-secret` and
  cert-manager logs. Usually a Cloudflare token or sops-decrypt issue.
- **Age key mismatch** — SopsSecret stays empty when `key.txt` doesn't match
  `.sops.yaml` recipient.
- **PVC stuck Pending** — `storageClassName` should be `local-path`. Stale
  `nfs-delete` PVCs from a prior cluster: delete and let ArgoCD recreate.
- **Pod `permission denied` on `/mnt/media`** — `sudo chmod -R a+rX /mnt/media`.

## Adding a new service

1. Drop `services/k8s/<service>/` with the manifests.
2. Drop `services/k8s/apps/<service>.yml` with a `sync-wave` annotation
   (default `"2"`).
3. Commit and push.
