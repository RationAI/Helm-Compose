# `pvc`

Declares a `PersistentVolumeClaim`. Deployments mount it via `pod.pvc[*].target` referencing the pvc's service-key. PVCs are the canonical "data that survives across helm install" — put them in the `persist` context (or whatever you call yours), and never re-install that context once it's live.

## Minimum

```yaml
sharedData:
  kind: pvc
  context: persist
  name: shared-data
  specs:
    class: standard
    size: 5Gi
```

Produces a `PersistentVolumeClaim` named `<release>-<name>` (e.g. `demo-persist-shared-data`) with `accessModes: [ReadWriteMany]` and the given storage class / size. `accessModes` is fixed — the chart always asks for RWX.

`specs.class` is the Kubernetes storage class name. It must exist in the cluster; the chart does not create storage classes.

## Sharing a storage class across services

If many services use the same class, define an anchor in [globals](globals.md#adding-storage-class-anchors) and merge it in:

```yaml
xCommonStorageClass: &global-storage
  class: standard

sharedData:
  kind: pvc
  context: persist
  name: shared-data
  specs:
    <<: *global-storage
    size: 5Gi
```

## Reusing an existing PVC

To attach a PVC that already exists in the cluster (created by another chart, by hand, or as part of a CSI driver), set `specs.existingClaim` to its name:

```yaml
sharedData:
  kind: pvc
  context: persist
  name: shared-data
  specs:
    existingClaim: pre-existing-pvc-in-cluster
```

The chart emits no `PersistentVolumeClaim` resource — `existingClaim` mode tells consumers (deployments using `pod.pvc[*].target: sharedData`) what claim name to reference. `specs.size` and `specs.class` are ignored in this mode.

Pair with `exactName` on the consumer's PVC entry only if the existing claim name must not be prefixed by the release name — see `AGENTS.md` §4 for the `exactName` semantics.

## Mounting it from a deployment

```yaml
api:
  kind: deployment
  context: core
  name: api
  pod:
    image: ghcr.io/example/api:v1
    # ...
    pvc:
      - name: data           # volume name in the pod
        target: sharedData   # service-key of the pvc entry
        mount: /data
        subPath: api         # optional — mount a subdirectory
        readOnly: true       # optional — read-only mount, skips the fsGroup chown walk
```

`name` is the volume name inside the pod spec; `target` is the values-file key of the `pvc` entry; `mount` is the in-container path. The chart figures out the underlying claim name (the resolved one, or `existingClaim` if set). Set `readOnly: true` for large read-only claims (S3, shared archives) — see [deployment.md](deployment.md#mounting-volumes) for why it speeds up pod start.

## See also

- `templates/pvc.yaml` — the rendering template.
- [deployment.md](deployment.md#mounting-volumes) — the consumer side.
- [recipes.md](recipes.md#reuse-an-existing-pvc-created-outside-this-chart) — the `existingClaim` recipe.
- `../AGENTS.md` §6 (`pvc` reference).
- `../example.yaml` — `sharedData` entry.
