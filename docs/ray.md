# `ray`

Renders a `RayService` (CRD `ray.io/v1`) — a Ray cluster running a Serve application. You need the KubeRay operator installed in the cluster.

The structure mirrors KubeRay's own: one head group, any number of worker groups, plus the Serve config. Most field names are passed through to the CR. The chart wraps the boilerplate (security context, lifecycle hook, volume target resolution) and reuses the same env-DSL and PVC-target mechanics as `deployment`.

## Minimum

```yaml
mlServe:
  kind: ray
  context: core
  name: ml-serve
  image: rayproject/ray:2.24.0
  serveConfigV2: |
    applications:
      - name: hello
        route_prefix: /
        import_path: hello:app
  head:
    requests: { cpu: 500m, memory: 1Gi }
    limits:   { cpu: 1,    memory: 2Gi }
  workers:
    - name: cpu-worker
      replicas: 1
      resources:
        requests: { cpu: 500m, memory: 1Gi }
        limits:   { cpu: 1,    memory: 2Gi }
```

Notes:

- `serveConfigV2` can be written as either a literal block scalar (`|` followed by inline YAML) or as a structured map — both render correctly. The string form matches KubeRay's own documentation; the structured form is more diff-friendly when extending. Pick one per service and stick with it.
- `image` is the Ray image used for both head and workers; there is no per-group override.
- Head `requests` + `limits` are optional but should normally both be set (the chart emits resources only when both are present).
- `rayVersion` defaults to `"2.24.0"` and can be overridden at the entry level.

Produces a `RayService` named `<release>-<name>` (e.g. `demo-core-ml-serve`). The head container exposes ports 6379 (GCS), 8265 (dashboard), 10001 (client), 8000 (Serve) — all fixed.

## Multiple worker groups

```yaml
mlServe:
  # ...
  workers:
    - name: cpu-worker
      replicas: 2
      resources:
        requests: { cpu: 500m, memory: 1Gi }
        limits:   { cpu: 1,    memory: 2Gi }
    - name: gpu-worker
      replicas: 1
      resources:
        requests: { cpu: 1, memory: 4Gi, "nvidia.com/gpu": 1 }
        limits:   { cpu: 2, memory: 8Gi, "nvidia.com/gpu": 1 }
```

Each entry becomes a `workerGroupSpecs` entry, named `<release>-<name>-<worker.name>`.

## Autoscaling

Replace `replicas: N` with `replicas: "auto"` and an `autoscaling_config`:

```yaml
workers:
  - name: cpu-worker
    replicas: "auto"
    autoscaling_config:
      min_replicas: 1
      max_replicas: 5
    resources:
      requests: { cpu: 500m, memory: 1Gi }
      limits:   { cpu: 1,    memory: 2Gi }
```

The chart emits `replicas: <min_replicas>` (default 1), plus `minReplicas` and `maxReplicas` for the RayCluster autoscaler. `target_ongoing_requests` and friends belong in `serveConfigV2`, not here — they are Serve-level, not cluster-level.

## Overriding `rayStartParams`

By default the chart computes `num-cpus` from the resource limits (head and each worker). To override, set `rayStartParams` explicitly on the head or worker:

```yaml
head:
  requests: { cpu: 500m, memory: 1Gi }
  limits:   { cpu: 1,    memory: 2Gi }
  rayStartParams:
    num-cpus: "0"            # force head not to take any tasks
    dashboard-host: 0.0.0.0
    metrics-export-port: "8080"

workers:
  - name: cpu-worker
    replicas: 1
    resources:
      requests: { cpu: 500m, memory: 1Gi }
      limits:   { cpu: 1,    memory: 2Gi }
    rayStartParams:
      num-cpus: "2"
      num-gpus: "0"
```

Whenever `rayStartParams` is present, the chart emits it verbatim and skips the cpu-from-limits default.

## Environment variables

Same DSL as deployments — literal scalars and `{function, args}` maps. The `env:` block is shared by head and all workers (Ray itself merges it onto every node):

```yaml
mlServe:
  # ...
  env:
    <<: *global-env
    RAY_LOG_LEVEL: INFO
    DB_HOST:
      function: env.postgress.host
      args: [appDb]
    INFERENCE_URL:
      function: env.serviceUri
      args: [api, url]
```

See [recipes.md](recipes.md) for the helper catalogue.

## Mounting volumes

Head and worker groups each take their own `pvc` list. Same shape as `deployment.pod.pvc`:

```yaml
mlServe:
  # ...
  head:
    requests: { cpu: 500m, memory: 1Gi }
    limits:   { cpu: 1,    memory: 2Gi }
    pvc:
      - name: data
        target: sharedData
        mount: /data
  workers:
    - name: cpu-worker
      replicas: 1
      resources:
        requests: { cpu: 500m, memory: 1Gi }
        limits:   { cpu: 1,    memory: 2Gi }
      pvc:
        - name: data
          target: sharedData
          mount: /data
```

`target` switches by the referenced entry's `kind` (`pvc` → PVC, `configmap` → ConfigMap, absent → emptyDir), identical to deployment volumes.

## See also

- `templates/ray.yaml` — the rendering template.
- [deployment.md](deployment.md#environment-variables) — same env DSL.
- [recipes.md](recipes.md) — helper catalogue.
- KubeRay docs for `serveConfigV2` schema — the chart passes it through unchanged.
- `../AGENTS.md` §6 (`ray` reference).
- `../example.yaml` — `mlServe` entry.
