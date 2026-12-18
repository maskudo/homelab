# Cluster bootstrap

Everything here is driven by ArgoCD using the app-of-apps pattern. After a
one-time seed, the cluster manages itself from git.

See [`bootstrap/README.md`](bootstrap/README.md) for the three bootstrap
commands.

## Layout

```
k8s/
├── bootstrap/        one-time: root Application + instructions
├── apps/             child Applications (one file per service)
│   └── argocd.yml    ArgoCD manages itself after the seed install
├── argocd/           Helm values for the ArgoCD chart
└── <service>/        per-service manifests (kustomize, values, etc.)
```

## Sync waves

Applied via the `argocd.argoproj.io/sync-wave` annotation on each Application.

| Wave | Apps                        | Why                                          |
|------|-----------------------------|----------------------------------------------|
| -3   | argocd                      | must exist before it can reconcile anything  |
| -2   | sops-secrets-operator       | decrypts SopsSecrets used by cert-manager    |
| -1   | reflector                   | copies wildcard cert into other namespaces   |
|  0   | cert-manager                | issues the wildcard cert                     |
|  1   | traefik, cnpg-operator      | needed before ingresses / databases          |
|  2   | everything else             |                                              |

## Adding a service

1. Add manifests under `k8s/<service>/`.
2. Add an Application in `k8s/apps/<service>.yml` with a `sync-wave`
   annotation (default to `"2"`).
3. Commit. ArgoCD picks it up automatically.

## Creating TLS certificates for an app

1. cert-manager must be installed (handled by the sync chain).
2. Use the reflected `apps-certificate-secret` from the `apps` namespace, or
   create a new `Certificate` in the app's namespace.
3. Point the ingress's `tls.secretName` at the resulting secret.

## Rotating the sops age key

```bash
kubectl create secret generic sops-age-key-file \
  --from-file=key=key.txt -n sops \
  --dry-run=client -o yaml | kubectl apply -f -
```
