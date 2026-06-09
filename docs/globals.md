# Globals and the env-value DSL

Every values file starts with a block of `x*` top-level keys. They configure the chart as a whole: what release names map to what context, what kinds are allowed, what defaults apply across services. After that, every other top-level key is a service entry. This page covers the globals and the one cross-cutting idiom every service relies on — the env-value DSL.

## Minimum

The smallest globals block that renders anything:

```yaml
xDeployment:
  persist: demo-persist
  core:    demo-core

xValidKinds: [deployment, pvc]
```

- `xDeployment` is a map from **context name** to **helm release name**. The context is what every service entry references (`context: core`). The release name is what you pass to `helm install`. A service only renders when its context resolves to the release name of the current `helm install` invocation — so the same values file produces different resources depending on which release you install.
- `xValidKinds` whitelists which `kind` values are allowed. Adding a kind to the values file without adding it here causes a render-time failure.

Pick context names that match how you split work across `helm install` calls. The typical split is `persist` (PVCs and databases — install once, never re-install) and `core` (applications — re-installable). Production deployments often add `mds`, `apps`, `jobs`, `ml`, `backup`.

> **Once a deployment is live, never rename `xDeployment` entries.** Resource names depend on these values; renaming them orphans every resource on the cluster.

## Adding storage-class anchors

Most kinds with persistent volumes need a `class:` field. Declare a YAML anchor once and reuse:

```yaml
xCommonStorageClass: &global-storage
  class: standard
```

Then in any service that wants it:

```yaml
sharedData:
  kind: pvc
  context: persist
  name: shared-data
  specs:
    <<: *global-storage   # merges class: standard into specs
    size: 5Gi
```

You can declare more than one anchor when different storage tiers are needed:

```yaml
xCommonStorageDatabaseClass: &global-storage-database
  class: managed-csi
xCommonStorageSharedClass: &global-shared-storage
  class: azurefile
```

The `xCommon*` prefix is convention — the chart itself doesn't read these keys. Only the anchor matters.

## Adding shared env

Variables every service should set (proxy URLs, telemetry endpoints) belong in `xEnvGlobal`:

```yaml
xEnvGlobal: &global-env
  HTTPS_PROXY: "http://proxy.example.com:3128"
```

Inside a service's `env:` block, merge it with `<<: *global-env`:

```yaml
worker:
  kind: deployment
  context: core
  # ...
  env:
    <<: *global-env
    APP_LOG_LEVEL: info
```

Again, the chart doesn't read `xEnvGlobal` directly — services have to opt in via the anchor merge.

## Adding the wait-for-dependency image

If any deployment uses `pod.awaitEnv` (see [deployment.md](deployment.md#awaiting-another-service)), the chart needs an image to run as the wait init container:

```yaml
xWaitDependencyImage: cerit.io/rationai/production/wait-for-200:v0.0.1
```

This image must accept a `URL` env var and exit 0 once it gets a 200 from that URL.

## Adding network policy

To restrict ingress traffic to a specific namespace:

```yaml
xNetworkPolicy:
  enabled: true
  name: kube-system   # the namespace allowed to reach your ingress
```

When `enabled: false` (or omitted, treated as false), no NetworkPolicy is emitted. Only `kind: deployment` services with an `ingress` block produce a NetworkPolicy.

## Adding NO_PROXY entries

The `env.noproxy` helper (see [recipes.md](recipes.md#building-a-no_proxy-list)) builds a comma-joined list from service references. You can add extra static entries that should always appear in the list:

```yaml
xAdditionalNoProxy:
  - localhost
  - .cluster.local
```

## Adding security defaults

Pods get sensible security context defaults: `runAsNonRoot: true`, `seccompProfile: RuntimeDefault`, all capabilities dropped, no privilege escalation. The pod UID/GID and fsGroup default to 1000 / 1000 / 1002 and can be moved cluster-wide:

```yaml
xGlobalUser:    1001
xGlobalGroup:   1001
xGlobalFsGroup: 1001
```

Per-service overrides live on `pod.user`, `pod.group`, `pod.fsGroup`.

## The env-value DSL

Every service that has an `env:` block (deployment, ballancer, ray) — and the `data:` block of a `secret` — accepts the same two value forms.

**Literal scalar.** The value is emitted as-is:

```yaml
env:
  APP_LOG_LEVEL: info
  REQUEST_TIMEOUT: "30"
```

**Computed via a helper.** A `{function, args}` map is replaced at render time with the helper's output. The first argument is implicitly the chart root; you supply the rest:

```yaml
env:
  WORKER_URL:
    function: env.serviceUri
    args: [worker, url]
  DB_PASSWORD:
    function: env.postgress.secret
    args: [appDb]
```

The helper output is spliced into the rendered YAML, so it determines the shape:

- `env.serviceUri` / `env.frontendUri` / `env.postgress.host` / `env.globals` produce `value: ...`.
- `env.secret` / `env.rawSecret` / `env.postgress.secret` produce `valueFrom: secretKeyRef: ...`.
- `env.noproxy` / `env.cdsPlguinDefinition` produce a `value: ...` with the entries joined.

For the full helper list, see [recipes.md](recipes.md) (task-oriented) or `AGENTS.md` §5 (reference). A common gotcha: helpers that return a `valueFrom:` block work in `env:` but **not** in `secret.data:` — the secret template base64-encodes the helper output, and base64-encoding a multi-line YAML fragment produces nonsense. Use only string-returning helpers (e.g. `uri.internal`) inside `data:`.

## See also

- [deployment.md](deployment.md) — uses `<<: *global-env` and most of the env helpers.
- [recipes.md](recipes.md) — task-oriented walkthroughs of the env helpers.
- `../AGENTS.md` §3 (globals reference) and §5 (full helper catalog).
- `../example.yaml` — full working file built on these globals.
