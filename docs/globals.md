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

## Choosing the ingress router

`xIngress` is optional. Without it every `ingress:` block is an ingress-nginx `Ingress` issued by `letsencrypt-prod`, exactly as before:

```yaml
xIngress:
  type: nginx                         # nginx (default) | nginx-traefik | traefik | gateway — per entry: ingress.type
  legacyNginx: false                  # nginx-traefik only: also keep the legacy nginx Ingress (migration parallel run)
  issuer: letsencrypt-gateway         # ClusterIssuer; default letsencrypt-prod (nginx) / letsencrypt-gateway (all others)
  certificate: true                   # gateway type only: false = attach to the cluster's shared gateway, no own cert / Gateway
  sharedGateway:                      # used when certificate is false
    name: traefik-gateway             # default traefik-gateway
    namespace: kube-system            # default kube-system
  gatewayClassName: traefik           # gateway type only, default traefik
  dnsTarget: kuba-lb.cloud.e-infra.cz # gateway: external-dns anchor per domain; traefik: target annotation on IngressRoutes
  domains:                            # optional per-domain settings, keyed by domainname
    app.example.com:
      owner: core                     # xDeployment context whose release renders the per-domain resources
      namespace: app-ns               # owner release namespace, when routes of other namespaces attach
      tlsSecret: app-example-com      # gateway: serve an existing TLS secret, no cert-manager issuer
```

`issuer` applies to every type it is set for — when one release mixes nginx and traefik / gateway entries, leave it unset (the per-type defaults are right on CERIT, where `letsencrypt-prod` never issues behind Traefik) or override it per entry with `ingress.issuer`.

Typical CERIT setups:

- **Existing nginx services** (CERIT [migrate-nginx](https://docs.cerit.io/en/docs/kubernetes/expose/migrate-nginx) guide) — `type: nginx-traefik` with `legacyNginx: true`, switch the domain's CNAME to the Traefik load balancer, wait for DNS caches, then drop `legacyNginx`.
- **kuba, single-label `*.dyn.cloud.e-infra.cz`** — the shared `traefik-gateway` holds a wildcard certificate and publishes DNS itself: `type: gateway`, `certificate: false`, no `dnsTarget`.
- **kuba / kubas, own hostname** (multi-level dyn or custom FQDN) — own Gateway and certificate: `type: gateway` (`certificate` defaults to true), `dnsTarget` = the cluster's Traefik load balancer (`kuba-lb.cloud.e-infra.cz`, `kubas-lb.cloud.trusted.e-infra.cz`) unless the CNAME is managed by hand. The legacy nginx LB (`kuba-pub…`, `kubas-pub…`) does not serve Gateways.

### One domain, several releases

Per-domain resources (Gateway, Certificate, redirect, dns anchor) are rendered once per release. When several releases of an instance publish the same host (e.g. `core`, `apps`, `mds` all on the main domain), name an owner:

```yaml
xIngress:
  type: gateway
  domains:
    app.example.com:
      owner: core
```

Only the `core` release renders the domain's resources (even if it has no entry on that host); routes of the other releases attach to its Gateway `<core release>-<domain>`. Releases in other namespaces need `namespace` (adds `parentRefs.namespace` and `allowedRoutes: All` on the Gateway). For the traefik type the owner release must have an entry on the domain and all releases must share its namespace (IngressRoutes read the owner's TLS secret).

`tlsSecret` lets a Gateway reuse the secret of the legacy nginx Ingress while DNS still points to the old load balancer (HTTP-01 for `letsencrypt-gateway` can only pass once it points to Traefik). It is not renewed by the Gateway — remove `tlsSecret` once DNS is switched so cert-manager issues `<base>-tls`.

Migrating a whole instance is `type: nginx-traefik` (or `traefik`, `gateway`) here; a single service opts in with `ingress.type` on its entry. See [deployment.md](deployment.md#ingress-router-nginx-nginx-traefik-traefik-or-gateway) for what each type renders.

## Adding NO_PROXY entries

The `env.noproxy` helper (see [recipes.md](recipes.md#building-a-no_proxy-list)) builds a comma-joined list from service references. You can add extra static entries that should always appear in the list:

```yaml
xAdditionalNoProxy:
  - localhost
  - .cluster.local
```

## Adding security defaults

Pods get sensible security context defaults: `runAsNonRoot: true`, `seccompProfile: RuntimeDefault`, all capabilities dropped, no privilege escalation. The pod UID/GID default to 1000 / 1000; no fsGroup is set unless configured (kubelet then changes the group of writable volumes to it). All three can be set cluster-wide:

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
