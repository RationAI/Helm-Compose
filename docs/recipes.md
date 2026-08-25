# Recipes

Task-oriented walkthroughs of the helpers exposed by `templates/_helpers.tpl`. Each recipe shows what to write in an instance values file and what the chart renders. For the per-kind tutorial pages see [deployment.md](deployment.md), [pvc.md](pvc.md), etc. For the full helper signature table see `../AGENTS.md` §5.

The invocation form is always the same:

```yaml
SOME_ENV_VAR:
  function: <helper-name>
  args: [arg1, arg2, ...]
```

The chart prepends the chart root to `args` before calling the helper. You only supply the user-meaningful arguments.

---

## Service A needs Service B's URL

Use `env.serviceUri` to inject the cluster-internal URL of another deployment.

```yaml
api:
  kind: deployment
  context: core
  # ...
  env:
    WORKER_URL:
      function: env.serviceUri
      args: [worker, url]      # the service-key of the target, then "url"
```

The second argument can be:

| arg | result |
|---|---|
| `host` | bare hostname, e.g. `demo-core-worker` |
| `url` | full URL, e.g. `http://demo-core-worker:9000` |
| `<api-key>` | URL with the path defined under the target's `api:` map |

To use the `<api-key>` form, the target service declares an `api:` map:

```yaml
worker:
  kind: deployment
  # ...
  api:
    health:  /health
    metrics: /metrics
```

Then in the consumer:

```yaml
env:
  WORKER_HEALTH_URL:
    function: env.serviceUri
    args: [worker, health]     # -> http://demo-core-worker:9000/health
```

This is the canonical way to reference one in-cluster service from another. Never hardcode the resolved hostname into an env literal — if `xDeployment[context]` changes, the helper output changes with it; a literal does not.

---

## Build an externally-reachable URL

`env.frontendUri` composes the ingress URL: protocol + `ingress.domainname` + (the shortest) `ingress.pathprefix`, plus an optional `api:` suffix.

```yaml
env:
  PUBLIC_API_URL:
    function: env.frontendUri
    args: [api, url]           # -> https://demo.example.com/api
  PUBLIC_HEALTH_URL:
    function: env.frontendUri
    args: [api, health]        # -> https://demo.example.com/api/healthz
```

If the upstream serves its own prefix (so the chart shouldn't rewrite it), set `ingress.prefixIgnore: true`. The helper then omits the prefix from `<api-key>`-form URLs.

When you need a trailing slash (some auth flows insist on it):

```yaml
env:
  OIDC_ISSUER:
    function: env.frontendUriSlash
    args: [keycloak, url]      # -> https://login.example.com/auth/
```

---

## Connect a service to a Postgres database

Two helpers, used together:

```yaml
api:
  kind: deployment
  # ...
  env:
    DB_HOST:
      function: env.postgress.host
      args: [appDb]            # -> demo-persist-app-db-postgres-rw
    DB_PASSWORD:
      function: env.postgress.secret
      args: [appDb]            # -> valueFrom: secretKeyRef: { name: ..., key: password }
    DB_USER: appuser           # match pg-database specs.username
    DB_NAME: appdb             # match pg-database specs.dbname
```

The username and database name aren't computed — they live in the `pg-database` entry's `specs:` block ([pg-database.md](pg-database.md)). The hostname suffix `-rw` and the secret name `-app/password` are CloudNativePG conventions; both helpers know them.

---

## Reference a secret from this chart

The `secret` kind renders a Secret named `<resolve(serviceKey)>-secret`. To inject one of its keys into an env var:

```yaml
api:
  # ...
  env:
    API_TOKEN:
      function: env.secret
      args: [apiSecret, API_TOKEN]
      #      ^ service-key in this file
      #                  ^ key name inside the secret's data: map
```

For secrets created **outside** this chart (e.g. ones you `kubectl apply -f` manually), use `env.rawSecret` with the literal Kubernetes Secret name:

```yaml
env:
  EXTERNAL_TOKEN:
    function: env.rawSecret
    args: [my-external-secret, token]
    #      ^ literal Secret name in the cluster
```

`env.rawSecret` does not validate that the secret exists; the pod will simply fail to start if it's missing.

---

## Build a NO_PROXY list

`env.noproxy` accepts a mix of service-key strings and `{function, args}` maps. Each becomes an entry in the comma-joined output, prefixed by `xAdditionalNoProxy` entries:

```yaml
env:
  NO_PROXY:
    function: env.noproxy
    args:
      - worker                            # → uri.internal(worker, host) = demo-core-worker
      - function: uri.frontend            # → external hostname of keycloak
        args: [keycloak, host]
```

The first form (a bare string) is shorthand for the internal hostname of that service. The second form lets you mix in external (ingress) hostnames or anything else that has a helper.

If `xAdditionalNoProxy` is set in globals, those entries are prepended automatically.

---

## Wait for another service before starting

Add `awaitEnv` to the consumer's `pod:`. The chart emits an init container running `xWaitDependencyImage` that polls the resolved URL until it returns 200.

```yaml
api:
  kind: deployment
  # ...
  pod:
    image: ghcr.io/example/api:v1
    # ...
    awaitEnv:
      function: env.serviceUri
      args: [worker, health]
```

The init container blocks the main pod until the worker's `/health` endpoint answers. Set `xWaitDependencyImage` in [globals](globals.md#adding-the-wait-for-dependency-image) for this to work.

---

## Mount a configmap as a file

Declare the configmap, then reference it in a deployment's `pod.pvc[*].target`:

```yaml
appConfig:
  kind: configmap
  context: core
  name: app-config
  content: |
    log_level: info

api:
  kind: deployment
  # ...
  pod:
    # ...
    pvc:
      - name: config
        target: appConfig           # service-key of the configmap
        mount: /etc/app
```

The chart figures out it's a configmap (not a PVC) from the target's `kind:` and emits the right `volumes:` entry. See also [configmap.md](configmap.md).

---

## Reuse an existing PVC created outside this chart

A `pvc` entry with `specs.existingClaim` doesn't create a new PVC — it tells the chart what name to mount:

```yaml
sharedData:
  kind: pvc
  context: persist
  name: shared-data
  specs:
    existingClaim: pre-existing-pvc-name
```

Deployments can mount it via `pod.pvc[*].target: sharedData` exactly as if it were chart-managed. See [pvc.md](pvc.md).

---

## Pass through a port number

Useful when an env var needs the numeric service port of another deployment:

```yaml
env:
  WORKER_PORT:
    function: env.namedPort
    args: [worker, http, service]
    #      ^      ^     ^
    #      |      |     "service" = the Kubernetes Service port
    #      |      |     "pod" = the container port
    #      |      port name ("http" for the default single-HTTP form)
    #      service key
```

For composing inside other helpers, the string-returning `utils.httpPort` and `utils.namedPort` exist; see `AGENTS.md` §5.

---

## Expose one port publicly and keep another internal

Use the named-ports form and call the published one `http` — that is the name the ingress backend, the NetworkPolicy and string-form `heartbeat` all resolve to. Every other port still lands on the ClusterIP service, reachable in-cluster only:

```yaml
gateway:
  kind: deployment
  context: core
  name: gateway
  ports:
    http:                       # ingress routes here
      port: 8080
      targetPort: 8080
    admin:                      # demo-core-gateway:9901, in-cluster only
      port: 9901
      targetPort: 9901
  pod:
    image: ghcr.io/example/gateway:v1
    requests: { cpu: 100m, memory: 128Mi }
    limits:   { cpu: 500m, memory: 512Mi }
    livenessProbe:              # string-form heartbeat needs a single HTTP path
      tcpSocket:
        port: 8080
  ingress:
    domainname: demo.example.com
    pathprefix: /gateway
```

A consumer reaches the internal port at `<release>-<name>:<port>`. `env.serviceUri` always composes its URL from the port named `http`, so to hand another service the *internal* port, pass the host and the port separately:

```yaml
env:
  GATEWAY_ADMIN_HOST:
    function: env.serviceUri
    args: [gateway, host]        # bare hostname, no port
  GATEWAY_ADMIN_PORT:
    function: env.namedPort
    args: [gateway, admin, service]
```

See the `gateway` entry in `../example.yaml`.

---

## Share env across many services

Declare an anchor in [globals](globals.md#adding-shared-env), then merge it into each service's `env:`:

```yaml
xEnvGlobal: &global-env
  HTTPS_PROXY: "http://proxy.example.com:3128"
  TELEMETRY_ENDPOINT: "https://otel.example.com"

api:
  # ...
  env:
    <<: *global-env
    APP_LOG_LEVEL: info     # service-specific extras
```

This is plain YAML anchor mechanics — the chart doesn't read `xEnvGlobal`. Anchors are the canonical way to dedup env across many services.

---

## See also

- [deployment.md](deployment.md) — most env recipes are demonstrated end-to-end there.
- [pg-database.md](pg-database.md) — connecting to a chart-managed database.
- [secret.md](secret.md) — caveats for using helpers inside `secret.data:`.
- `../AGENTS.md` §5 — full helper signatures with return types.
