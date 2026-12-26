package main

# Only raw manifests are policed; helm-rendered pod specs never live in git.

workload_kinds := {"Deployment", "StatefulSet", "DaemonSet", "Job"}

# Images allowed to stay on :latest. Keep short and justify each entry.
allowed_latest_images := set()

is_workload if {
  input.kind in workload_kinds
}

workload_id := sprintf("%s/%s", [
  object.get(input.metadata, "namespace", "default"),
  object.get(input.metadata, "name", "<unnamed>"),
])

pod_spec := input.spec.template.spec if {
  is_workload
}

all_containers contains c if {
  some c in pod_spec.containers
}

all_containers contains c if {
  some c in object.get(pod_spec, "initContainers", [])
}

drops_all(c) if {
  sc := object.get(c, "securityContext", {})
  caps := object.get(sc, "capabilities", {})
  "ALL" in object.get(caps, "drop", [])
}

has_resources(c) if {
  res := object.get(c, "resources", {})
  req := object.get(res, "requests", {})
  lim := object.get(res, "limits", {})
  object.get(req, "cpu", "") != ""
  object.get(req, "memory", "") != ""
  object.get(lim, "memory", "") != ""
}

has_probes(c) if {
  object.get(c, "readinessProbe", null) != null
  object.get(c, "livenessProbe", null) != null
}

has_tag_or_digest(image) if {
  regex.match("(:[^/:@]+|@sha256:[0-9a-f]+)$", image)
}

deny contains msg if {
  is_workload
  some c in all_containers
  not has_tag_or_digest(c.image)
  msg := sprintf("%s: container '%s' image '%s' must specify an explicit tag or digest", [workload_id, c.name, c.image])
}

deny contains msg if {
  is_workload
  some c in all_containers
  endswith(c.image, ":latest")
  not c.image in allowed_latest_images
  msg := sprintf("%s: image '%s' uses :latest — pin a tag or extend allowed_latest_images in policy/kubernetes.rego", [workload_id, c.image])
}

deny contains msg if {
  is_workload
  some c in all_containers
  sc := object.get(c, "securityContext", {})
  object.get(sc, "privileged", false) == true
  msg := sprintf("%s: container '%s' must not run privileged", [workload_id, c.name])
}

deny contains msg if {
  is_workload
  some c in all_containers
  sc := object.get(c, "securityContext", {})
  object.get(sc, "allowPrivilegeEscalation", false) == true
  msg := sprintf("%s: container '%s' must not set allowPrivilegeEscalation: true", [workload_id, c.name])
}

warn contains msg if {
  is_workload
  sc := object.get(pod_spec, "securityContext", {})
  object.get(sc, "runAsNonRoot", false) != true
  msg := sprintf("%s: %s should set spec.template.spec.securityContext.runAsNonRoot: true", [workload_id, input.kind])
}

warn contains msg if {
  is_workload
  sc := object.get(pod_spec, "securityContext", {})
  seccomp := object.get(sc, "seccompProfile", {})
  object.get(seccomp, "type", "") != "RuntimeDefault"
  msg := sprintf("%s: %s should set spec.template.spec.securityContext.seccompProfile.type: RuntimeDefault", [workload_id, input.kind])
}

warn contains msg if {
  is_workload
  some c in all_containers
  not drops_all(c)
  msg := sprintf("%s: container '%s' should drop ALL capabilities", [workload_id, c.name])
}

warn contains msg if {
  is_workload
  some c in all_containers
  not has_resources(c)
  msg := sprintf("%s: container '%s' should set resources.requests.{cpu,memory} and resources.limits.memory", [workload_id, c.name])
}

warn contains msg if {
  is_workload
  some c in pod_spec.containers
  not has_probes(c)
  msg := sprintf("%s: container '%s' should define readinessProbe and livenessProbe", [workload_id, c.name])
}
