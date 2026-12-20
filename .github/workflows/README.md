# CI/CD workflows

Reusable GitHub Actions for Node.js monorepos using Turborepo, SonarQube,
Amazon ECR, and Helm. The application repository owns its scripts, test
configuration, Dockerfiles, and SonarQube properties. These workflows run those
commands and move their outputs through the delivery pipeline.

## Calling the workflows

Start with [node-ci-cd.yml.example](node-ci-cd.yml.example). Copy it into the
application repository's `.github/workflows/` directory with a `.yml` extension,
then adapt the dependencies, permissions, environments, and shard count.
The `.example` file does not run as a workflow in this repository.

The example currently runs on pull requests and pushes to `main`:

```text
detect ---------------------> sonar project matrix
unit -----------------------> sonar
static + unit -> integration
detect + integration + sonar -> build application matrix
push -> build -> deploy dev -> deploy staging -> deploy prod
```

Static checks and unit tests start independently. Integration waits for both.
Sonar waits for detection and unit reports. Build waits for integration and
Sonar, allowing Sonar to be skipped when no projects are configured for it.
Deployment starts only on pushes and proceeds through the three environments.

For a minimal reusable call:

```yaml
jobs:
  unit:
    permissions:
      contents: read
      id-token: write
    uses: guyyakobov/gitops-platform/.github/workflows/node-unit.yml@main
    with:
      node-version: '22'
      test-framework: vitest
      shards: '[1, 2, 3]'
```

The existing calls reference `@main`. For a fixed platform version, use a commit
SHA; nested remote action references currently still use `@main`.
The example does not currently include a `merge_group` trigger.

## Workflow interfaces

All reusable Node workflows accept `runner` (default `ubuntu-latest`) and
`node-version` (default `22`). Use a Linux runner with Bash and the tools used
by the workflow, including `jq`.

| Workflow | Additional inputs | Behavior |
| --- | --- | --- |
| [node-detect.yml](node-detect.yml) | None | Detect affected workspaces and return deployment and Sonar matrices. |
| [node-static.yml](node-static.yml) | `lint: true`, `typecheck: true` | Run each enabled check in its own job. |
| [node-unit.yml](node-unit.yml) | `test-framework: vitest`, `shards: '[1]'` | Run `test:ci`, upload reports, and merge reports when sharded. Supports `vitest` and `jest`. |
| [node-integration.yml](node-integration.yml) | `shards: '[1]'` | Run `test:integration`, optionally across shards. |

| Workflow | Inputs | Behavior |
| --- | --- | --- |
| [sonar.yml](sonar.yml) | Required `project-path`; optional `runner` | Scan one project, using its properties file and optional coverage report. |
| [build.yml](build.yml) | Required `app`; optional `runner`, `context: '.'`, `dockerfile`, `pr-cache: false`, `build-args: ''` | Build, scan, and conditionally push an image. |
| [promote.yml](promote.yml) | Required `app`, `environment`, `image-tag`; optional `runner` | Retag an existing ECR image and commit its tag to Helm values. |
| [deploy.yml](deploy.yml) | Required `app`, `environment`, `image-tag` | Call Promote under deployment concurrency control. |

Inputs such as `shards` are JSON strings. Use consecutive shard indices starting
at one, such as `'[1]'` or `'[1, 2, 3]'`; the denominator is the matrix job count.

## Application repository contract

### Dependencies and scripts

The [setup-node action](../actions/setup-node/action.yaml) detects the package
manager from the root lockfile, in this order: `package-lock.json`,
`pnpm-lock.yaml`, then `yarn.lock`. It installs dependencies using `npm ci`,
`pnpm install --frozen-lockfile`, or `yarn install --immutable` respectively.
Declare the pnpm/Yarn version in the root `packageManager` field as appropriate.

Install Turborepo in the application repository and configure its workspaces
and tasks. The workflows invoke local tools; npm invocations use `npm exec --no`.

| Workspace script | Used by |
| --- | --- |
| `lint` | Static lint job |
| `typecheck` | Static typecheck job |
| `test:ci` | Unit job |
| `test:integration` | Integration job |

The current Unit workflow always invokes `test:ci`; it does not select between
`test` and `test:coverage`. Each participating project defines `test:ci` to run
its tests in CI and enable coverage where needed. A workspace without the
requested script is not checked by that Turbo task.

All four checks use `--affected`. Their scope follows the consumer repository's
Turborepo configuration and Git history; they do not consume the Detect output.
There is no separate TypeScript build job. Application compilation belongs in
the Docker build or in dependencies of the consumer's Turbo tasks.

### Remote cache

Static, Unit, and Integration configure Vercel Remote Cache with OIDC. Configure
the Vercel team and its GitHub OIDC access, set `TURBO_TEAM`, and grant the caller
job `id-token: write` alongside `contents: read`.

Turborepo caches successful tasks individually. Configure task inputs, relevant
environment variables, and outputs in the application repository. For example,
the Unit task can preserve coverage and Vitest blob reports with:

```json
{
  "tasks": {
    "test:ci": {
      "outputs": ["coverage/**", ".vitest/blob/**"]
    }
  }
}
```

Include any environment variables that change test behavior in the task's cache
configuration. Restored reports must remain available for artifact upload.

### Unit reports and sharding

Coverage-consuming projects must produce `coverage/lcov.info` relative to their
workspace directory. The project owns its test runner configuration and coverage
reporters. For example, `apps/payments` produces
`apps/payments/coverage/lcov.info`.

With one shard, Unit uploads matching LCOV files directly as the `coverage`
artifact. With multiple shards:

- Vitest receives `--reporter=blob` and writes
  `.vitest/blob/blob-<shard>.json`. Merge runs `vitest --merge-reports=.vitest/blob`
  inside each discovered project. Configure coverage and its LCOV reporter for
  the merge invocation in the project's Vitest configuration.
- Jest receives JSON coverage reporter arguments and writes
  `coverage/shards/<shard>/coverage-final.json`. Merge uses `nyc report` to create
  LCOV. Install `nyc` in the consumer repository and enable coverage in `test:ci`.

Both Unit and Integration pass `--shard=<index>/<count>` and `--passWithNoTests`
only when multiple shards are configured. Scripts must forward these arguments
to a compatible runner. Matrix jobs use `fail-fast: false` so other shards can
finish after a shard fails.

Unit artifacts have a 14-day retention period. Uploads currently ignore missing
files. The merge job discovers projects from the reports it downloads; it does
not validate every workspace's contract. Sonar performs its own LCOV existence
check for projects that request coverage.

## Detection and application names

Detect runs `turbo ls --affected --output=json` and returns two compact JSON
arrays. Both default to `[]` when no affected projects qualify.

| Output | Selection | Fields |
| --- | --- | --- |
| `deployable-projects` | Workspace contains a `Dockerfile` | Original Turbo project object, plus `app` derived from the last directory segment. |
| `sonar-projects` | Workspace contains `sonar-project.properties` | Original Turbo project object. |

For example, an affected workspace named `@acme/payments` at `apps/payments`
can appear in the deployment output as:

```json
[{"name":"@acme/payments","path":"apps/payments","app":"payments"}]
```

Use `app` for the ECR repository and Helm chart directory. Workspace package
names may retain their npm scope. Sonar project keys are configured separately.
Deployable directory basenames must distinguish applications that share these
ECR and Helm destinations; Detect currently does not enforce uniqueness.

The caller owns the per-project matrices and should guard empty arrays before
expanding them. See the Sonar and Build jobs in the caller example.

## SonarQube configuration

Create `sonar-project.properties` inside each participating project:

```properties
sonar.projectKey=acme_payments
sonar.sources=src
sonar.tests=test
sonar.javascript.lcov.reportPaths=coverage/lcov.info
```

Adapt code and test paths to the project. Paths are relative to `project-path`,
which is passed to the scanner as `projectBaseDir`.

`sonar.projectKey` must be one literal entry containing letters, digits, dots,
underscores, colons, or hyphens. Configure the SonarQube OIDC integration for
that project. The workflow authenticates using this key and passes the returned
organization and project key to the scanner. Consumers do not need to duplicate
the organization argument in their properties file. The scan waits for the
quality gate result.

A nonempty `sonar.javascript.lcov.reportPaths` setting enables coverage download
and verification. The workflow downloads the shared `coverage` artifact and
requires a nonempty `<project-path>/coverage/lcov.info`. Although the property
accepts a path, the verifier currently expects this fixed contract. Omit the
property for a scan that does not import coverage.

## Image build and promotion

Build uses a repository-root Docker context by default and the caller-supplied
Dockerfile. It tags the image as `<ECR registry>/<app>:<github.sha>`, loads it
locally, and scans for HIGH and CRITICAL vulnerabilities with Trivy. A finding
at those severities fails the build.

Only a push to the repository's default branch pushes the application image.
Pull requests build and scan without pushing that image, but still authenticate
to ECR to read the build cache. They also write a cache when `pr-cache` is true.

| Build event | Cache read | Cache write |
| --- | --- | --- |
| Default-branch push | `cache-main` | `cache-main` |
| PR with `pr-cache: true` | `cache-pr-<number>`, then `cache-main` | `cache-pr-<number>` |
| Other events / PR cache disabled | `cache-main` | None |

Caches and application images share the application's ECR repository. Provision
that repository and configure AWS OIDC trust and role permissions for the caller
events and environments that will use it.

Promote reads an existing ECR image by `image-tag`, adds an environment tag, and
also adds `prod-<image-tag>` for production. It updates `.image.tag` in:

```text
helm/charts/<app>/values-<environment>.yaml
```

It commits and pushes the values change to the calling repository's default
branch, retrying push conflicts with rebase. The caller must grant
`contents: write` for this operation, and repository rules must permit the push.
The current caller example and Deploy wrapper declare only `contents: read`;
their permissions need adjustment before using the promotion path.

Deploy serializes runs per application and environment using
`deploy-<app>-<environment>`, `cancel-in-progress: false`, and `queue: max`.
This does not check image age or prevent an older revision submitted later from
replacing a newer deployment. Promotion ordering remains unfinished.

## Repository configuration

| Setting | Purpose |
| --- | --- |
| Variable `TURBO_TEAM` | Vercel team for the remote task cache. |
| Variable `AWS_ECR_ROLE_ARN` | Single AWS role used for ECR build/cache access and promotion. |
| Variable `AWS_ECR_REGION` | ECR region used by both Build and Promote. |
| GitHub environments | Promotion uses the input environment; configure approval and deployment rules there. |
| OIDC integrations | Configure trust for Vercel, AWS, and SonarQube; caller jobs need `id-token: write`. |

The workflows do not declare token secrets as inputs; these integrations use
OIDC. GitHub environment approvals are configured in repository settings, rather
than being implied by names such as `prod`.

## Helm validation and remaining deployment work

[helm.yml](helm.yml) is an event-triggered workflow, rather than a reusable
workflow. On relevant pull requests it generates application/environment pairs,
runs Helm lint, and validates rendered manifests with kubeconform. Shared chart
changes within an application expand to `dev`, `staging`, and `prod`; an
environment values change selects that environment. It loads values in the order
documented in the [Helm README](../../helm/README.md).

The current workflow watches `helm/charts/**`; changes confined to shared
`helm/common-values` or `helm/common-lib` do not trigger it. Its merged-PR sync
job references `reusable-sync.yml`, which is not present. [smoke.yml](smoke.yml)
is a placeholder, and Deploy's smoke call is commented out. Deploy currently
performs promotion only; it does not explicitly sync Argo CD or run smoke tests.

The static typecheck job also currently references
`./.github/actions/setup-node`, resolved in the checked-out consumer repository.
External consumers need that local action available until the reference is
aligned with the remote setup action used by the other Node jobs.
