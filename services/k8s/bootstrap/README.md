# Bootstrap

One-time cluster bootstrap. After this, everything is managed by ArgoCD from git.

## Prerequisites

- k3s installed and `kubectl` pointed at it
- `helm` installed locally
- `key.txt` — your age private key (for sops decryption)

## Steps

```bash
# 1. Seed ArgoCD (one-time; after this it manages itself via apps/argocd.yml)
helm repo add argo https://argoproj.github.io/argo-helm
helm install argocd argo/argo-cd \
  -n argocd --create-namespace \
  --version 9.0.3 \
  -f ../argocd/values.yml

# 2. Seed the sops age key (chicken-and-egg: cert-manager's Cloudflare token
#    is a SopsSecret that needs this key present before it can decrypt)
kubectl create ns sops
kubectl create secret generic sops-age-key-file \
  --from-file=key=../../../key.txt -n sops

# 3. Hand over to GitOps
kubectl apply -f root.yml
```

That's it. The `root` Application watches `k8s/apps/` and creates every child
Application in sync-wave order:

| Wave | Apps                        |
|------|-----------------------------|
| -3   | argocd (self-managing)      |
| -2   | sops-secrets-operator       |
| -1   | reflector                   |
|  0   | cert-manager                |
|  1   | traefik                     |
|  2   | everything else             |

## Adding a new service

1. Drop a `k8s/<service>/` directory with the manifests.
2. Drop an `Application` YAML in `k8s/apps/` pointing at it.
3. Commit. ArgoCD picks it up on next sync.
