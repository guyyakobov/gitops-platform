# Helm deployment layout

This directory contains the reusable Helm library, shared platform values, and
the application charts deployed by Argo CD.

```text
helm/
├── common-lib/                 # Named templates and helpers
├── common-values/              # Platform and environment defaults
│   ├── values.yaml
│   ├── values-dev.yaml
│   ├── values-staging.yaml
│   └── values-prod.yaml
└── charts/
    └── <app>/
        ├── Chart.yaml
        ├── values.yaml         # Application defaults
        ├── values-dev.yaml
        ├── values-staging.yaml
        ├── values-prod.yaml
        └── templates/          # Thin wrappers around common-lib
```

## Value precedence

Values are loaded from least specific to most specific:

1. `common-values/values.yaml`
2. `common-values/values-<environment>.yaml`
3. `charts/<app>/values.yaml`
4. `charts/<app>/values-<environment>.yaml`

Later files override earlier files. Maps are merged recursively by Helm, while
ordinary YAML lists are replaced. The library can merge selected shared and
app-level lists using a chosen key, with later entries taking precedence. For
example, the workload templates merge shared and app-specific environment
variables, volume mounts, and volumes using their `name` field.

The current shared values provide platform security, registry, service, and
resource defaults. Application charts should contain only workload-specific
settings such as the repository, port, probes, configuration, ingress hosts,
and autoscaling policy.

## Creating an application chart

Declare the library as a local dependency:

```yaml
dependencies:
  - name: common-library
    version: 0.1.0
    repository: file://../../common-lib
```

Consumer templates should stay small. Include only the resources used by the
application:

```yaml
# templates/deployment.yaml
{{- include "common.deployment" . }}
```

```yaml
# templates/service.yaml
{{- include "common.service" . }}
```

The other available includes are `common.statefulset`, `common.configmap`,
`common.ingress`, and `common.hpa`. Do not include both `common.deployment` and
`common.statefulset` for the same workload.

## Required values

There are few unconditional requirements because resources can be disabled.
These requirements apply when the corresponding resource is rendered.

| Value | Required when | Purpose |
| --- | --- | --- |
| `image.registry` | Deployment or StatefulSet is rendered | Registry hostname used by `common.image`. Usually supplied by common values. |
| `image.tag` or `image.digest` | Deployment or StatefulSet is rendered | Immutable digest or environment-specific tag. A digest takes precedence when both are set. |
| `image.repository` or `system` | Deployment or StatefulSet is rendered | `image.repository` is explicit. Otherwise the helper derives `<system>/<chart-name>`. |
| `service.port` or `service.ports` | `service.enabled` is true | At least one valid Service port is needed. |
| `hpa.maxReplicas` | `hpa.enabled` is true | Required by both this library and the Kubernetes HPA API. |
| `ingress.hosts[*].paths` or `ingress.defaultBackend` | `ingress.enabled` is true | Defines where Ingress traffic is sent. Each path needs a backend, either explicitly or through the generated Service backend. |
| `volumeClaimTemplates[*].metadata.name` and matching `volumeMounts[*].name` | A StatefulSet uses persistent claims | Kubernetes requires each claim used by the workload to match a container mount. |

The library does not currently validate every conditional requirement. CI uses
Helm linting and manifest validation so malformed Kubernetes objects fail before
promotion.

## Default notation

The tables below distinguish three cases:

- **Library:** the template writes this value itself.
- **Kubernetes API:** the template omits the field and the API server supplies
  its default. These defaults are marked explicitly because they are not owned
  by this repository.
- **None:** the field is omitted unless values provide it.

Shared values can override any default before an app chart is rendered. See
[`common-values/values.yaml`](common-values/values.yaml) and the environment
files for the defaults used by this repository.

## Naming, labels, and images

| Value | Default | Description |
| --- | --- | --- |
| `nameOverride` | Library: `.Chart.Name` | Overrides the app name used by labels and generated names. |
| `fullnameOverride` | Library: `<release>-<name>` | Completely overrides the generated resource name. Names are truncated to 63 characters. |
| `system` | None | Adds `app.kubernetes.io/part-of` and is used when deriving an image repository. |
| `image.registry` | None | Image registry hostname. |
| `image.repository` | Library: `<system>/<raw-name>` | Repository path without registry, tag, or digest. |
| `image.tag` | None | Environment-specific image tag. Ignored when `image.digest` is present. |
| `image.digest` | None | Image digest such as `sha256:...`; preferred over `image.tag`. |
| `containerName` | Library: resolved chart name | Main container name. |

Every generated resource receives the standard chart, version, name, instance,
part-of, and managed-by labels. Selectors intentionally contain only app name
and release instance so metadata changes do not mutate immutable selectors.

## Deployment and shared Pod values

These values are supported by `common.deployment`. Most Pod and container
values are also supported by `common.statefulset`.

| Value | Default | Description |
| --- | --- | --- |
| `replicas` | Library: `1` | Desired replicas. Omitted when HPA is enabled. |
| `revisionHistoryLimit` | Library: `3` | Retained ReplicaSets or ControllerRevisions. The Kubernetes API default would otherwise be `10`. |
| `strategy` | Kubernetes API: `RollingUpdate` | Complete Deployment strategy. Use `rollingUpdate.maxSurge` and `rollingUpdate.maxUnavailable` to tune rolling updates. |
| `deploymentAnnotations` | None | Deployment-only annotations merged over `common.annotations`. |
| `podAnnotations` | None | Pod-template annotations merged over `common.annotations`. |
| `configMapRollout` | Library behavior: disabled unless truthy | Adds a ConfigMap checksum to the Pod template when `configMap` also exists. |
| `imagePullSecrets` | None | Pod image pull secret references. |
| `podSecurityContext` | None | Complete Pod `securityContext`. |
| `terminationGracePeriodSeconds` | Kubernetes API: `30` seconds | Pod shutdown grace period when omitted. |
| `priorityClassName` | Kubernetes API: default priority class, otherwise priority `0` | Pod priority class. |
| `serviceAccountName` | Kubernetes API: `default` | Existing ServiceAccount assigned to the Pod. |
| `automountServiceAccountToken` | Kubernetes behavior: `true` unless disabled by the Pod or ServiceAccount | Controls automatic API credential mounting. |
| `initContainers` | None | Complete list of init-container specifications. |
| `securityContext` | None | Main-container `securityContext`. |
| `command` | Container image default | Overrides the image entrypoint. |
| `args` | Container image default | Overrides the image command arguments. |
| `env` | None | App environment variables merged over `common.env` by `name`. |
| `envFrom` | None | Additional ConfigMap or Secret sources. The generated ConfigMap is automatically included when `configMap` exists. |
| `containerPorts` | Library fallback: one unnamed `service.port` | Complete main-container port list. |
| `livenessProbe` | None | Complete Kubernetes liveness probe. |
| `readinessProbe` | None | Complete Kubernetes readiness probe. |
| `startupProbe` | None | Complete Kubernetes startup probe. |
| `resources` | None | Main-container resource requests and limits. |
| `volumeMounts` | None | App mounts merged over `common.volumeMounts` by `name`. |
| `volumes` | None | App volumes merged over `common.volumes` by `name`. |
| `extraContainers` | None | Additional complete container specifications. |
| `affinity` | None | Complete Pod affinity configuration. |
| `tolerations` | None | Pod tolerations. |
| `topologySpreadConstraints` | None | Pod topology-spread rules. |
| `schedulerName` | Kubernetes API: `default-scheduler` | Scheduler responsible for the Pod. |

The main container always uses `imagePullPolicy: IfNotPresent`; this is a
library default rather than the image-tag-dependent Kubernetes default.

Kubernetes documents Deployment defaults in its
[Deployment API reference](https://kubernetes.io/docs/reference/kubernetes-api/apps/deployment-v1/)
and Pod behavior in the
[Pod API reference](https://kubernetes.io/docs/reference/kubernetes-api/workload-resources/pod-v1/).

## StatefulSet-only values

`common.statefulset` uses the same image, Pod, container, scheduling, HPA, and
annotation values described above, with these additions:

| Value | Default | Description |
| --- | --- | --- |
| `statefulSetAnnotations` | None | StatefulSet-only annotations merged over `common.annotations`. |
| `podManagementPolicy` | Kubernetes API: `OrderedReady` | Controls ordered or parallel Pod creation and deletion. |
| `updateStrategy` | Kubernetes API: `RollingUpdate` | Complete StatefulSet update strategy. |
| `persistentVolumeClaimRetentionPolicy` | Kubernetes API: retain claims on deletion and scale-down | Controls PVC deletion when the StatefulSet is deleted or scaled. |
| `minReadySeconds` | Kubernetes API: `0` | Time a Pod must remain ready before it is considered available. |
| `volumeClaimTemplates` | None | PersistentVolumeClaim templates owned by the StatefulSet. |

The StatefulSet always sets `serviceName` to the name generated by
`common.headlessServiceName`. Enable `headlessService` and give it suitable
ports so that Service exists with the StatefulSet.

See the Kubernetes
[StatefulSet API reference](https://kubernetes.io/docs/reference/kubernetes-api/apps/stateful-set-v1/)
for API-owned behavior.

## Service values

| Value | Default | Description |
| --- | --- | --- |
| `service.enabled` | Library: `true` | Renders the regular Service. |
| `service.type` | Kubernetes API: `ClusterIP` | Service type when the template omits it. |
| `service.annotations` | None | Service-specific annotations merged over `common.annotations`. |
| `service.port` | None | Convenience form for one port; `targetPort` is set to the same number. |
| `service.nodePort` | Kubernetes API: allocated automatically | Optional fixed NodePort for `NodePort` or `LoadBalancer`. Used only with the convenience `service.port` form. |
| `service.ports` | None | Complete Kubernetes Service port list; takes precedence over `service.port`. |
| `headlessService.enabled` | Library: `false` | Renders an additional `ClusterIP: None` Service. |
| `headlessService.annotations` | None | Headless-Service annotations merged over `common.annotations`. |
| `headlessService.publishNotReadyAddresses` | Kubernetes API: `false` | Publishes endpoints before Pods become ready. |
| `headlessService.ports` | Library fallback: `service.port` | Complete headless-Service port list. |

Within `service.ports`, Kubernetes defaults `protocol` to `TCP` and
`targetPort` to the same value as `port`. See the
[Service API reference](https://kubernetes.io/docs/reference/kubernetes-api/core/service-v1/).

## ConfigMap values

| Value | Default | Description |
| --- | --- | --- |
| `configMap` | None | String map rendered as ConfigMap `data`. No ConfigMap is created when absent or empty. |
| `configMapAnnotations` | None | ConfigMap annotations merged over `common.annotations`. |
| `configMapRollout` | Library behavior: disabled unless truthy | Adds `checksum/config` to the workload Pod template. |

All ConfigMap keys and values are quoted by `common.renderStringMap`. Structured
configuration must therefore be supplied as a string, usually with YAML's `|`
block syntax.

## Ingress values

| Value | Default | Description |
| --- | --- | --- |
| `ingress.enabled` | Library: `false` | Renders the Ingress. |
| `ingressAnnotations` | None | Ingress annotations merged over `common.annotations`. |
| `ingress.className` | None | IngressClass name. Cluster behavior applies when omitted. |
| `ingress.defaultBackend` | None | Complete Kubernetes default backend. |
| `ingress.tls` | None | Complete TLS configuration list. |
| `ingress.hosts` | None | Ingress host and path rules. |
| `ingress.hosts[*].host` | None | Optional DNS host; omitting it creates a hostless rule. |
| `ingress.hosts[*].paths[*].path` | Library: `/` | URL path. |
| `ingress.hosts[*].paths[*].pathType` | Library: `Prefix` | Kubernetes requires `pathType`; the library supplies it. |
| `ingress.hosts[*].paths[*].backend` | Library fallback: generated Service | Complete custom backend. When omitted, the library targets the generated Service. |
| `ingress.hosts[*].paths[*].serviceName` | Library: generated fullname | Service name used by the generated backend. |
| `ingress.hosts[*].paths[*].servicePort` | Library: `service.port`, then `80` | Service port used by the generated backend. |

Ingress controller behavior is implementation-specific. The Kubernetes API
requirements are documented in the
[Ingress API reference](https://kubernetes.io/docs/reference/kubernetes-api/networking/ingress-v1/).

## HorizontalPodAutoscaler values

| Value | Default | Description |
| --- | --- | --- |
| `hpa.enabled` | Library: `false` | Renders an `autoscaling/v2` HPA and omits workload `spec.replicas`. |
| `hpaAnnotations` | None | HPA annotations merged over `common.annotations`. |
| `hpa.minReplicas` | Library: `1` | Minimum replicas. This matches the Kubernetes API default. |
| `hpa.maxReplicas` | **Required when enabled** | Maximum replicas. Must not be lower than `minReplicas`. |
| `hpa.scaleTargetRef.apiVersion` | Library: `apps/v1` | Target workload API version. |
| `hpa.scaleTargetRef.kind` | Library: `Deployment` | Target kind; set `StatefulSet` for a stateful workload. |
| `hpa.scaleTargetRef.name` | Library: generated fullname | Target workload name. |
| `hpa.metrics` | Kubernetes API: target average CPU utilization of `80%` | Complete `autoscaling/v2` metric list. Production should normally set this explicitly. |
| `hpa.behavior` | Kubernetes API: default scale-up and scale-down rules | Complete HPA scaling behavior. |

Resource-utilization metrics require corresponding container resource requests,
and the cluster needs a metrics API provider such as Metrics Server. See the
[HPA API reference](https://kubernetes.io/docs/reference/kubernetes-api/autoscaling/horizontal-pod-autoscaler-v2/)
and [HPA concepts](https://kubernetes.io/docs/concepts/workloads/autoscaling/horizontal-pod-autoscale/).

## Common merge values and annotations

| Value | Default | Description |
| --- | --- | --- |
| `common.annotations` | None | Base annotations applied to every resource and the workload Pod template. Resource-specific maps overwrite matching keys. |
| `common.env` | None | Platform environment variables. App `env` entries overwrite matching names. |
| `common.volumeMounts` | None | Platform mounts. App `volumeMounts` entries overwrite matching names. |
| `common.volumes` | None | Platform volumes. App `volumes` entries overwrite matching names. |

Resource-specific annotation maps are:

- `deploymentAnnotations`
- `statefulSetAnnotations`
- `podAnnotations`
- `configMapAnnotations`
- `hpaAnnotations`
- `ingressAnnotations`
- `service.annotations`
- `headlessService.annotations`

Annotations are rendered as strings. The production common values and
`example-app` deliberately use `example.*` annotation domains to show the merge
behavior without presenting sample keys as real platform integrations. Standard
keys such as `prometheus.io/*` retain their required names.

## Template helpers

| Helper | Behavior |
| --- | --- |
| `common.name` | Resolves `nameOverride` or `.Chart.Name`, truncated to 63 characters. |
| `common.rawName` | Resolves the same name without truncation; used for image repository derivation. |
| `common.fullname` | Resolves `fullnameOverride`, the release name when it already contains the app name, or `<release>-<name>`. |
| `common.chart` | Produces `<chart-name>-<chart-version>` for `helm.sh/chart`. |
| `common.labels` | Produces the standard chart, version, selector, part-of, and managed-by labels. |
| `common.selectorLabels` | Produces stable app-name and release-instance selector labels. |
| `common.image` | Builds `<registry>/<repository>:<tag>` or `<registry>/<repository>@<digest>`. |
| `common.renderStringMap` | Sorts a map through Helm iteration and quotes every value. Used for annotations and ConfigMap data. |
| `common.mergeOverwriteListByKey` | Merges lists by a selected key, with later lists winning, then sorts results by that key. |
| `common.headlessServiceName` | Adds `-headless` to the generated fullname while respecting the 63-character DNS limit. |

## Validation

Validate an application with the same order used by CI/CD:

```bash
APP=example-app
ENVIRONMENT=dev

helm dependency update "helm/charts/${APP}"

helm lint "helm/charts/${APP}" \
  -f helm/common-values/values.yaml \
  -f "helm/common-values/values-${ENVIRONMENT}.yaml" \
  -f "helm/charts/${APP}/values.yaml" \
  -f "helm/charts/${APP}/values-${ENVIRONMENT}.yaml" \
  --strict

helm template "${APP}" "helm/charts/${APP}" \
  -f helm/common-values/values.yaml \
  -f "helm/common-values/values-${ENVIRONMENT}.yaml" \
  -f "helm/charts/${APP}/values.yaml" \
  -f "helm/charts/${APP}/values-${ENVIRONMENT}.yaml"
```

Environment image tags are normally placeholders initially. CI/CD promotion automatically replaces them with the promoted commit SHA.