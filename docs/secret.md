# `secret`

Renders a Kubernetes `Secret`. Use for tokens, passwords, and any other values that should be base64-encoded at rest and injected via `valueFrom: secretKeyRef`.

A few caveats up front:

- The resource is named `<release>-<name>-secret` (the `-secret` suffix is added by the template; you don't repeat it in `name`).
- Secret values committed to a values file end up in your git history. For production, prefer `env.rawSecret` ([recipes.md](recipes.md#reference-a-secret-from-this-chart)) referencing a Secret created out-of-band, and use `kind: secret` only for non-sensitive shared strings or for dev environments.

## Minimum

```yaml
apiSecret:
  kind: secret
  context: core
  name: api-secret
  data:
    API_TOKEN: "replace-me-with-a-real-token"
```

Produces:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: demo-core-api-secret-secret
data:
  API_TOKEN: "cmVwbGFjZS1tZS13aXRoLWEtcmVhbC10b2tlbg=="
type: Opaque
```

Every value in `data:` is base64-encoded automatically. The Kubernetes Secret type defaults to `Opaque`; override with `type:` at the entry level if you need e.g. `kubernetes.io/dockerconfigjson`.

## Using a helper to compute a value

`data:` accepts the same `{function, args}` form as deployment `env:` blocks, with one important restriction.

```yaml
apiSecret:
  kind: secret
  context: core
  name: api-secret
  data:
    API_TOKEN: "static-value"
    WORKER_HOST:
      function: uri.internal
      args: [worker, host]   # -> "demo-core-worker"
```

**The helper must return a bare string**, not a YAML fragment. The secret template base64-encodes the helper's output; encoding multi-line `valueFrom: ...` YAML produces garbage. Safe helpers for `data:`:

- `uri.internal` (bare hostname / URL)
- `uri.frontend` (bare hostname / URL)
- `utils.namedPort`, `utils.httpPort` (port number)
- `utils.mapKeys` (only useful for debugging)

Unsafe in `data:` (they return YAML structures):

- `env.serviceUri`, `env.frontendUri`, `env.frontendUriSlash`, `env.noproxy`, `env.globals`, `env.namedPort`
- All `valueFrom:`-returning helpers (`env.secret`, `env.rawSecret`, `env.postgress.secret`)

For most use cases, you don't want to compute secret values from helpers — you want literal values (or external secrets). The string-returning helpers are mostly useful for dev/test fixtures.

## Consuming a chart-managed secret from a deployment

`env.secret` injects a key from this chart's secret into an env var as `valueFrom: secretKeyRef`:

```yaml
api:
  kind: deployment
  context: core
  name: api
  # ...
  env:
    API_TOKEN:
      function: env.secret
      args: [apiSecret, API_TOKEN]
      #      ^ service-key of the secret entry
      #                  ^ key inside data:
```

## Consuming a secret created outside this chart

When the Secret already exists in the cluster (created by ESO, sealed-secrets, a vault operator, `kubectl apply`, …), use `env.rawSecret` with the literal Kubernetes Secret name — no `secret` entry needed in this values file:

```yaml
api:
  # ...
  env:
    EXTERNAL_TOKEN:
      function: env.rawSecret
      args: [some-external-secret, token]
      #      ^ literal Secret name in the namespace
```

This is the recommended pattern for real credentials. See [recipes.md](recipes.md#reference-a-secret-from-this-chart) for both forms side by side.

## Changing the secret type

```yaml
dockerCreds:
  kind: secret
  context: core
  name: docker-creds
  type: kubernetes.io/dockerconfigjson
  data:
    .dockerconfigjson: "<your-already-base64-encoded-json>"   # ← already base64; will be re-encoded
```

Heads-up: the chart base64-encodes the value you provide, so for `dockerconfigjson` (which Kubernetes requires base64-encoded) the raw JSON should be provided as the value — the chart will encode it once. If you provide already-encoded JSON, it ends up double-encoded.

## See also

- `templates/secret.yaml` — the rendering template (10 lines; easy to read).
- [deployment.md](deployment.md#environment-variables) — how `env.secret` is used.
- [recipes.md](recipes.md#reference-a-secret-from-this-chart) — `env.secret` vs `env.rawSecret`.
- `../AGENTS.md` §6 (`secret` reference).
- `../example.yaml` — `apiSecret` entry with both literal and computed values.
