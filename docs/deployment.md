# `deployment` (and `ballancer`)

`deployment` renders a Kubernetes `Service` + `Deployment` pair: a long-running pod (or set of pods) plus an internal ClusterIP service in front. `ballancer` renders the same pair but with `Service.type: LoadBalancer` for external TCP exposure. The two kinds share all other fields — every section below applies to both unless noted.

This is the workhorse kind; expect every instance file to have many of these. The page builds up from the smallest working entry and adds one feature at a time.

## Minimum

```yaml
api:
  kind: deployment
  context: core
  name: api
  port: 8000
  pod:
    image: ghcr.io/example/api:v1
    targetPort: 8080
    requests:
      cpu: 200m
      memory: 256Mi
    limits:
      cpu: 1
      memory: 1Gi
```

What this produces:

- A Deployment named `<release>-<name>` (e.g. `demo-core-api`) with one replica.
- A Service named the same, exposing port `8000` → container port `8080`.
- A container running `ghcr.io/example/api:v1` with the chart's default security context.

Required pod fields: `image`, `requests.{cpu,memory}`, `limits.{cpu,memory}`. The chart enforces resource requests/limits — there is no "unconstrained" fallback.

`port + pod.targetPort` is the "single HTTP" port form. The service port is named `http`, which is what string-form `heartbeat` (later in this page) targets.

## Multiple ports

For a service with more than one port, use the named-ports form. Pick one of the two forms; do not mix them:

```yaml
api:
  kind: deployment
  context: core
  name: api
  ports:
    http:
      port: 8000
      targetPort: 8080
    grpc:
      port: 50051
      targetPort: 50051
  pod:
    image: ghcr.io/example/api:v1
    requests: { cpu: 200m, memory: 256Mi }
    limits:   { cpu: 1,    memory: 1Gi   }
```

Name one of the ports `http` if you want to use the string-form `heartbeat`; otherwise use the map-form (next section).

## Environment variables

Static values are scalar; cross-service values use the `{function, args}` form ([globals.md](globals.md#the-env-value-dsl)):

```yaml
api:
  # ...
  env:
    <<: *global-env                     # see globals.md for the anchor
    APP_LOG_LEVEL: info                 # literal
    DB_HOST:                            # computed
      function: env.postgress.host
      args: [appDb]
    WORKER_URL:
      function: env.serviceUri
      args: [worker, url]
```

The full helper catalogue is in [recipes.md](recipes.md). The same `env:` block is the right place for everything: connection strings, service URLs, secret references, NO_PROXY lists.

## Mounting volumes

Use `pod.pvc` — a list of `{name, target, mount, subPath?}`. The `target` is the service-key of another entry in this values file. The chart looks at the target's `kind` and emits the right `volumes:` entry:

```yaml
api:
  # ...
  pod:
    # ...
    pvc:
      - name: data
        target: sharedData       # entry with kind: pvc
        mount: /data
      - name: config
        target: appConfig        # entry with kind: configmap
        mount: /etc/app
        subPath: config.yaml     # mount a single file
      - name: scratch
        mount: /tmp/scratch      # no target → emptyDir
```

`subPath` is optional. Duplicate `name`s across the list are deduplicated automatically (useful when `init` and `pod` share a volume). Targets that are neither `pvc` nor `configmap` cause a render-time failure.

## Liveness and readiness probes

Three forms, in increasing flexibility.

**`heartbeat` string** — standard httpGet on the port named `http`:

```yaml
pod:
  # ...
  heartbeat: /healthz
```

Emits both liveness and readiness probes hitting that path. Defaults: `initialDelaySeconds: 60`, `periodSeconds: 30/20`, `failureThreshold: 6/200`. Requires either the single-port form (`port + pod.targetPort`) or a named port called `http`.

**`heartbeat` map** — custom probe shared by liveness and readiness:

```yaml
pod:
  # ...
  heartbeat:
    exec:
      command: ["pgrep", "myapp"]
    periodSeconds: 60
```

Merged with `{initialDelaySeconds: 90, periodSeconds: 900, timeoutSeconds: 20}` so you only override what you care about.

**Separate `livenessProbe` and `readinessProbe`** — full Kubernetes probe spec, used only when `heartbeat` is omitted:

```yaml
pod:
  # ...
  livenessProbe:
    httpGet: { path: /alive, port: http }
    failureThreshold: 3
  readinessProbe:
    httpGet: { path: /ready, port: http }
    periodSeconds: 10
```

Both are merged with the same `{90, 900, 20}` defaults.

## Ingress

Add an `ingress:` block at the top of the service entry (sibling of `pod:`, not nested):

```yaml
api:
  kind: deployment
  # ...
  ingress:
    domainname: demo.example.com
    pathprefix: /api
```

Emits a cert-manager-managed Nginx Ingress. TLS host is `domainname`; the secret name is `domainname` with dots replaced by dashes. The `pathprefix` rewrite turns `/api/foo` into `/foo` on the upstream — that's the regex form `(/|$)(.*)`.

When the upstream serves its own prefix (and you don't want the rewrite), set `prefixIgnore`:

```yaml
ingress:
  domainname: demo.example.com
  pathprefix: /api
  prefixIgnore: true
```

For multiple paths or exact-match rules:

```yaml
ingress:
  domainname: demo.example.com
  pathprefix:                # list form — all paths rewrite
    - /api
    - /apiv2
  exactpath:                 # pathType: Exact, no rewrite
    - /healthz
```

For URLs computed from the ingress (e.g. publishing an OIDC issuer), declare an `api:` map alongside `ingress:`:

```yaml
api:           # service-entry key
  # ...
  ingress:
    domainname: demo.example.com
    pathprefix: /api
  api:         # the api map (yes, same key)
    health: /api/healthz
    metrics: /api/metrics
```

`env.serviceUri` / `env.frontendUri` then resolve `args: [api, health]` to the corresponding URL. See [recipes.md](recipes.md#service-a-needs-service-bs-url).

## Awaiting another service

When startup order matters, block the pod until a peer's URL returns 200:

```yaml
api:
  # ...
  pod:
    # ...
    awaitEnv:
      function: env.serviceUri
      args: [worker, health]
```

The chart emits a `wait-for-<service>` init container running `xWaitDependencyImage` ([globals.md](globals.md#adding-the-wait-for-dependency-image)). The main container starts only after the wait container exits 0.

## Init containers

Used for one-shot setup (database migrations, asset prep, permission fixes):

```yaml
api:
  # ...
  init:
    image: ghcr.io/example/api-migrator:v1
    command: ["./migrate"]
    args:    ["--db", "appdb"]
    env: inherit                # reuse pod's env block verbatim
    pvc:
      - name: data              # must match a name in pod.pvc
        mount: /data
    requests: { cpu: 200m, memory: 256Mi }
    limits:   { cpu: 1,    memory: 1Gi   }
  pod:
    # ...
```

`env: inherit` is a string sentinel; alternatively pass a map of env vars (same DSL as `pod.env`). `init.pvc` entries reuse volumes declared in `pod.pvc` — match the volume by `name`, the chart does not redefine it. If both `init` and `awaitEnv` are present, they end up as two separate init containers in the rendered Deployment, in this order: your custom init first, then the wait container.

## Annotations and service account

Pod-template annotations (e.g. for sidecar injection):

```yaml
api:
  # ...
  annotations:
    sidecar.istio.io/inject: "false"
```

Service account (for pods that call the Kubernetes API):

```yaml
api:
  # ...
  pod:
    # ...
    serviceAccountName: api-sa
```

The chart does not create the ServiceAccount — apply it separately or via a `mixins/` template.

## Replicas, image-pull policy, command/args

```yaml
api:
  # ...
  pod:
    image: ghcr.io/example/api:v1
    imagePullPolicy: IfNotPresent    # default: Always
    replicas: 3                      # default: 1
    command: ["python"]
    args: ["-m", "app", "--workers", "4"]
    targetPort: 8080
    # ...
```

## Overriding security context

Defaults: `runAsUser: 1000`, `runAsGroup: 1000`, `fsGroup: 1002`, `runAsNonRoot: true`, all capabilities dropped, no privilege escalation. To override per-service:

```yaml
api:
  # ...
  pod:
    user: 1500
    group: 1500
    fsGroup: 1500
    # ...
```

The cluster-wide defaults move via `xGlobalUser` / `xGlobalGroup` / `xGlobalFsGroup`. Don't loosen the no-root / no-caps defaults without a comment in the values file explaining why — every existing service runs under them.

## `ballancer` — external load balancer

A `ballancer` is a `deployment` whose Service is type `LoadBalancer`. Same fields, plus optional dual-stack control:

```yaml
edgeProxy:
  kind: ballancer
  context: core
  name: edge-proxy
  port: 80
  ipv6: dual                  # 'dual' | 'only' | omit for IPv4 only
  pod:
    image: ghcr.io/example/edge-proxy:v1
    targetPort: 8080
    requests: { cpu: 50m,  memory: 64Mi  }
    limits:   { cpu: 200m, memory: 128Mi }
```

Use `ballancer` only when you genuinely need an external TCP load balancer (the cloud provisions one — they cost money). For HTTP exposure, use a `deployment` with `ingress:` instead.

## See also

- `templates/deployment.yaml` — the rendering template, ground truth for every field.
- `templates/ingress.yaml` — ingress + network policy rendering.
- [globals.md](globals.md) — `<<: *global-env` and the chart-wide defaults.
- [recipes.md](recipes.md) — cross-service env patterns (URLs, secrets, NO_PROXY, awaits).
- `../AGENTS.md` §6 (`deployment` reference) — terse field table.
- `../example.yaml` — `api`, `worker`, and `edgeProxy` entries demonstrate most of this page.
