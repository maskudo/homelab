package main

# Root is the bootstrap entry point — its deletion must not cascade.
exempt_apps := {"root"}

is_argo_app if {
  input.apiVersion == "argoproj.io/v1alpha1"
  input.kind == "Application"
  not input.metadata.name in exempt_apps
}

app_id := object.get(input.metadata, "name", "<unnamed>")

deny contains msg if {
  is_argo_app
  finalizers := object.get(input.metadata, "finalizers", [])
  not "resources-finalizer.argocd.argoproj.io" in finalizers
  msg := sprintf("Application '%s': missing finalizer 'resources-finalizer.argocd.argoproj.io' — deletion will not cascade", [app_id])
}

deny contains msg if {
  is_argo_app
  annotations := object.get(input.metadata, "annotations", {})
  object.get(annotations, "argocd.argoproj.io/sync-wave", "") == ""
  msg := sprintf("Application '%s': missing annotation 'argocd.argoproj.io/sync-wave' — defaults to wave 0, may race dependencies", [app_id])
}
