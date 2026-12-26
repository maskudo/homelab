package main

# cnpg silently skips password sync when the Secret is type Opaque — the app
# then fails auth with no error in cnpg logs. Secret `type` is immutable, so
# recovery means deleting the Secret so the operator recreates it.

is_sops_secret if {
  input.kind == "SopsSecret"
  startswith(input.apiVersion, "isindir.github.com/")
}

sops_id := object.get(input.metadata, "name", "<unnamed>")

deny contains msg if {
  is_sops_secret
  some t in object.get(input.spec, "secretTemplates", [])
  startswith(object.get(t, "name", ""), "cnpg-")
  object.get(t, "type", "") != "kubernetes.io/basic-auth"
  msg := sprintf(
    "SopsSecret '%s' template '%s': cnpg password secrets must be type 'kubernetes.io/basic-auth' (cnpg silently skips Opaque)",
    [sops_id, t.name],
  )
}
