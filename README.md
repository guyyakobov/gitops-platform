# Application delivery platform

This repository provides a reusable path from application source code to a
running Kubernetes workload. CI/CD builds and promotes images, Helm describes
the workloads, and Argo CD continuously reconciles those definitions into the
target clusters.

## Repository areas

| Area | Location | Purpose |
| --- | --- | --- |
| CI/CD | [`.github/workflows/`](.github/workflows/) | Reusable GitHub Actions for testing, scanning, building, previewing, promoting, and syncing applications. See the [CI/CD README](.github/workflows/README.md). |
| Dockerfiles | [`dockerfiles/`](dockerfiles/) | A small internal catalog of standardized Dockerfiles for common application runtimes, currently Node.js, Python, and nginx. |
| Helm | [`helm/`](helm/) | The shared chart library, platform and environment values, and individual application charts. See the [Helm README](helm/README.md). |
| Argo CD | [`argocd/`](argocd/) | Bootstrap and ApplicationSets that discover application charts and deploy them to the appropriate environments and clusters. See the [Argo CD README](argocd/README.md). |

## Delivery flow

1. An application workflow runs its tests and security checks, then builds an
   image using the appropriate standardized Dockerfile.
2. CI pushes the commit-tagged image to the registry and can deploy a preview
   environment for the pull request.
3. After merge and promotion, CI retags the image and updates the relevant
   `helm/charts/<app>/values-<environment>.yaml` image tag.
4. Argo CD discovers the chart through an ApplicationSet, combines the shared
   and application-specific Helm values, and reconciles the rendered resources
   into the target cluster.
5. CI can request an Argo CD sync for controlled environments; configured
   automated environments reconcile changes automatically.

The detailed configuration and extension points live in each area's README.
