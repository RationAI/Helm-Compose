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

### The `http` port is the one everything else resolves to

Three consumers look up a port by the name `http`, and they all fail loudly if no port carries that name:

- the `ingress` backend (`ingress.yaml`, via `utils.httpPort … "service"`),
- the NetworkPolicy port when `xNetworkPolicy.enabled` (via `utils.httpPort … "pod"`),
- string-form `heartbeat`.

So in a multi-port entry, **name the port you want published `http`** and give the others any other name. This is how you keep a port internal: it lives on the ClusterIP service at `<release>-<name>:<port>` for other pods to reach, and the ingress never routes to it.

```yaml
gateway:
  kind: deployment
  context: core
  name: gateway
  ports:
    http:                    # published — ingress backend resolves here
      port: 8080
      targetPort: 8080
    admin:                   # in-cluster only, at demo-core-gateway:9901
      port: 9901
      targetPort: 9901
  # ...
  ingress:
    domainname: demo.example.com
    pathprefix: /gateway
```

Any port, `http` or not, can be resolved into an env var with `env.namedPort` ([recipes.md](recipes.md)):

```yaml
  env:
    ADMIN_PORT:
      function: env.namedPort
      args: [gateway, admin, service]   # portType: "service" or "pod"
```

Runnable version: the `gateway` entry in `../example.yaml`.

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

Use `pod.pvc` — a list of `{name, target, mount, subPath?, readOnly?, medium?, sizeLimit?}`. The `target` is the service-key of another entry in this values file. The chart looks at the target's `kind` and emits the right `volumes:` entry:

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
      - name: archive
        target: s3Archive        # entry with kind: pvc
        mount: /archive
        readOnly: true           # read-only mount, no fsGroup chown (see below)
      - name: scratch
        mount: /tmp/scratch      # no target → emptyDir
      - name: dshm
        mount: /dev/shm          # tmpfs emptyDir (see below)
        medium: Memory
        sizeLimit: 16Gi
```

`subPath` is optional. Duplicate `name`s across the list are deduplicated automatically (useful when `init` and `pod` share a volume). Targets that are neither `pvc` nor `configmap` cause a render-time failure.

`readOnly: true` mounts the volume read-only: it sets `readOnly` on the container's volumeMount and, for `pvc` targets, on the `persistentVolumeClaim` source too (the first entry wins when a `name` repeats). Besides preventing writes, the volume-source flag makes kubelet skip the recursive `fsGroup` ownership change on CSI volumes. When an `fsGroup` is set (`xGlobalFsGroup` or `pod.fsGroup`), pods get `fsGroupChangePolicy: OnRootMismatch` too, and on mounts whose root never takes the group (S3 buckets, foreign NFS exports) kubelet re-walks every file on each pod start — visible as `VolumePermissionChangeInProgress` events and pods stuck in `ContainerCreating`. Mark such mounts `readOnly` whenever the app does not write to them. The same field works on `init.pvc` entries (mount only; the volume source comes from `pod.pvc`).

A `target`-less entry is an `emptyDir`. By default it is disk-backed and unbounded; add `medium: Memory` to make it a RAM-backed tmpfs and/or `sizeLimit` to cap it. The common case is `/dev/shm` for workloads that need a large shared-memory segment (the Kubernetes equivalent of Docker's `ipc: host` / `--shm-size`), e.g. vLLM inter-GPU IPC buffers.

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

### Ingress annotations

The chart applies a fixed default set: `kubernetes.io/ingress.class: nginx`, `kubernetes.io/tls-acme`, `cert-manager.io/cluster-issuer: letsencrypt-prod`, `proxy-body-size: 50000m`, `proxy-buffer-size: 8k`, `client-max-body-size: 50000m` (plus `use-regex` + `rewrite-target` when the prefix rewrite applies). Add to them, or override one, with `ingress.annotations`:

```yaml
ingress:
  domainname: demo.example.com
  pathprefix: /api
  annotations:
    nginx.ingress.kubernetes.io/proxy-read-timeout: "3600"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "3600"
    nginx.ingress.kubernetes.io/proxy-request-buffering: "off"
```

The entry's map is merged over the defaults and wins on key collision. Values are stringified, so quote numbers.

To apply the same set to several ingresses, use a YAML anchor — the same idiom as `xEnvGlobal`, no chart-level global involved:

```yaml
uploadTimeouts: &upload-timeouts
  nginx.ingress.kubernetes.io/proxy-read-timeout: "3600"
  nginx.ingress.kubernetes.io/proxy-send-timeout: "3600"

api:
  # ...
  ingress:
    domainname: demo.example.com
    pathprefix: /api
    annotations:
      <<: *upload-timeouts
```

**Timeouts are the usual reason to reach for this.** ingress-nginx defaults to a 60s `proxy-read-timeout` / `proxy-send-timeout`, and answers **504** when an upstream exchange runs past it — which a large upload over a slow link will, regardless of what the upstream pod's own nginx allows. Long-lived websockets have the same problem: ingress-nginx does not extend its timeouts for upgraded connections.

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

### Ingress router: nginx, nginx-traefik, traefik or gateway

By default an `ingress:` block is published by ingress-nginx. Set `ingress.type` to route it through Traefik (its ingress-nginx compatibility class, or native IngressRoute) or the Gateway API instead (or set `xIngress.type` to switch every entry, see [globals.md](globals.md#choosing-the-ingress-router)):

```yaml
viewer:
  kind: deployment
  # ...
  ingress:
    type: gateway            # nginx (default) | nginx-traefik | traefik | gateway
    domainname: beta.example.com
    pathprefix: /viewer
```

`domainname`, `pathprefix`, `exactpath`, `prefixIgnore` keep their meaning for every type; the prefix strip becomes a Traefik `stripPrefix` Middleware or a Gateway `URLRewrite` filter. URLs from `env.frontendUri` are unaffected.

| Type | Per entry | Once per domain (shared by all entries on that host) |
|---|---|---|
| `nginx` | `Ingress` | — (cert-manager ingress shim) |
| `nginx-traefik` | `Ingress` `<resolve>-traefik`, class `nginx-traefik` (+ legacy `nginx` `Ingress` `<resolve>` with `legacyNginx`) | — (cert-manager ingress shim) |
| `traefik` | `IngressRoute` on `websecure` (+ strip Middleware) | `Certificate`, http→https redirect `IngressRoute` on `web` |
| `gateway` | `HTTPRoute` | `Gateway` (TLS via cert-manager gateway shim), http→https redirect `HTTPRoute`, external-dns anchor `Service` if `xIngress.dnsTarget` is set |
| `gateway` + `certificate: false` | `HTTPRoute` on the shared gateway (`xIngress.sharedGateway`, default `kube-system/traefik-gateway`) | http→https redirect `HTTPRoute` on the shared gateway only |

`ingress.certificate` (default `xIngress.certificate`, else `true`) says whether the host needs its own certificate. Set it to `false` for hosts the cluster's shared gateway already covers, e.g. single-label `*.dyn.cloud.e-infra.cz` on kuba. It only affects the gateway type: a traefik `IngressRoute` has no cert-manager shim, so traefik always renders a `Certificate`; nginx keeps the ingress shim. `ingress.issuer` overrides `xIngress.issuer` for one entry. All entries on one domain must agree on `certificate` and `issuer`, or rendering fails.

`nginx-traefik` is the CERIT [migrate-nginx](https://docs.cerit.io/en/docs/kubernetes/expose/migrate-nginx) path for existing services: the same Ingress (regex paths, `rewrite-target`, same TLS `secretName`) with `ingressClassName` and `kubernetes.io/ingress.class` `nginx-traefik`, issuer `letsencrypt-gateway`, and without the body-size annotations (they do not work behind Traefik, which has no body limit). Traefik implements only part of the nginx annotations — check the guide before adding `ingress.annotations` (basic auth is not enforced!). Migration:

1. `legacyNginx: true` + `type: nginx-traefik`: the old `nginx` Ingress `<resolve>` stays, `<resolve>-traefik` is added. Test with `curl --resolve <host>:443:<traefik LB IP>`.
2. Point the host's CNAME to the Traefik load balancer (`kuba-lb.cloud.e-infra.cz`, `kubas-lb.cloud.trusted.e-infra.cz`); wait for DNS caches.
3. Remove `legacyNginx`: helm deletes the old Ingresses and cert-manager re-issues the secret via `letsencrypt-gateway` (delete a leftover legacy `Certificate` if it stays).

The gateway type is the one to use for a **hostname that has no DNS record yet**: with `xIngress.dnsTarget` set to the cluster load balancer, external-dns creates the record from the anchor Service. All entries on one domain within a release must use the same traefik / gateway type. A host shared by several releases needs an owner, see [globals.md](globals.md#one-domain-several-releases). For traefik / gateway, `ingress.annotations` are copied onto the route as-is — the nginx defaults (body size, buffers) do not exist there; Traefik enforces no body-size limit by default.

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
    terminationGracePeriodSeconds: 30   # default: 5
    # ...
```

`terminationGracePeriodSeconds` defaults to 5. Raise it for pods that need time to drain in-flight work on shutdown (inference servers, long-request backends). `pod.nodeSelector` (arbitrary node labels) and `pod.runtimeClassName` are also accepted here — see [GPU scheduling](#gpu-scheduling).

## Overriding security context

Defaults: `runAsUser: 1000`, `runAsGroup: 1000`, no `fsGroup`, `runAsNonRoot: true`, all capabilities dropped, no privilege escalation. Without `fsGroup` kubelet leaves volume ownership alone; set one only when the pod must write to a volume whose files it does not own. To override per-service:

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

## GPU scheduling

`pod.gpu` requests GPU (or other extended) resources. It is a map of `resource-name: quantity`, mirrored into **both** `limits` and `requests` (Kubernetes requires request == limit for extended resources), alongside the normal `cpu`/`memory`:

```yaml
inference:
  kind: deployment
  context: ml
  name: inference
  port: 8000
  pod:
    image: vllm/vllm-openai:v0.10.2
    targetPort: 8000
    requests: { cpu: 4, memory: 32Gi }
    limits:   { cpu: 8, memory: 64Gi }
    gpu:
      nvidia.com/gpu: 1              # whole GPU
      # nvidia.com/mig-1g.10gb: 1    # 10GB MIG slice
      # nvidia.com/mig-2g.20gb: 1    # 20GB MIG slice
```

Whole GPUs use `nvidia.com/gpu: <n>`; fractional MIG slices use `nvidia.com/mig-1g.10gb` (10GB) or `nvidia.com/mig-2g.20gb` (20GB).

**Pin the GPU type** with `pod.nodeSelector` against the node label `nvidia.com/gpu.product`:

```yaml
  pod:
    # ...
    nodeSelector:
      nvidia.com/gpu.product: NVIDIA-A100-80GB-PCIe
```

Known product values: `NVIDIA-A10`, `NVIDIA-A100-80GB-PCIe`, `NVIDIA-A40`, `NVIDIA-H100-PCIe`, `NVIDIA-L4`. `nodeSelector` is a generic map (any node labels), not GPU-specific. `pod.runtimeClassName` is also available if a GPU runtime class must be selected.

GPU pods often load slowly (large model download + weight load). Widen the startup window with an explicit `readinessProbe` (`failureThreshold` × `periodSeconds` ≥ expected load time) and a generous `terminationGracePeriodSeconds` (see below) so in-flight requests drain on shutdown.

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
