# Git hooks (lefthook)

After entering the dev shell for the first time in a clone, install the hooks:

```bash
lefthook install
```

This wires up `.git/hooks/pre-commit` to run yamllint, kubeconform, conftest,
and gitleaks against staged changes. Config lives in `lefthook.yml`.

# Using sops and age

## Create age key from ssh private key

```bash
ssh-to-age -private-key -i ~/.ssh/id_ed25519 -o key.txt
```

## Create age key from ssh public key

```bash
ssh-to-age -i ~/.ssh/id_ed25519.pub -o public_key.txt
```

## Encrypt using sops

```bash
sops encrypt secret.yml > secret.sops.yml
```

## Decrypt using sops

```bash
sops decrypt secret.sops.yml > secret.yml
```
