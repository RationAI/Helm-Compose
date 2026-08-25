# `configmap`

A `ConfigMap` carrying a single text payload, mounted into a pod as a file via the deployment's volume mechanism. Use this for app configuration files (YAML/JSON/INI) the container reads at startup.

For multi-key configmaps, declare multiple `configmap` entries — each renders one Kubernetes ConfigMap with one data key, and a pod can mount several. There is no limit on how many entries a single context may declare; each becomes its own manifest document.

## Minimum

```yaml
appConfig:
  kind: configmap
  context: core
  name: app-config
  content: |
    log_level: info
    feature_flags:
      experimental_api: false
```

Produces:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: demo-core-app-config
data:
  app-config: |
    log_level: info
    feature_flags:
      experimental_api: false
```

The data key inside the ConfigMap is the entry's `name` field — same value used in the resource name. Mounted as a file, the filename will be `app-config`.

`content` is a YAML string (any text format works — it's opaque to the chart). Use a literal block scalar (`|`) to preserve newlines exactly.

## Mounting it from a deployment

In the consumer's `pod.pvc` list, set `target` to the configmap's service-key:

```yaml
api:
  kind: deployment
  context: core
  name: api
  pod:
    image: ghcr.io/example/api:v1
    # ...
    pvc:
      - name: config           # arbitrary volume name
        target: appConfig      # service-key of the configmap
        mount: /etc/app        # mount directory
```

The container sees the file at `/etc/app/app-config` (the directory `mount`, plus the data key which equals `name`). To mount as a specific filename (e.g. `/etc/app/config.yaml`), use `subPath`:

```yaml
pvc:
  - name: config
    target: appConfig
    mount: /etc/app/config.yaml
    subPath: app-config        # the data key
```

With `subPath`, `mount` is the full file path and the in-container file is exactly the configmap's data key — no surrounding directory.

## See also

- `templates/configmap.yaml` — the rendering template.
- [deployment.md](deployment.md#mounting-volumes) — the consumer side, including the three-way `pvc`/`configmap`/`emptyDir` switch.
- [recipes.md](recipes.md#mount-a-configmap-as-a-file) — quick recipe form of this page.
- `../AGENTS.md` §6 (`configmap` reference).
- `../example.yaml` — `appConfig` mounted by `api`, and `gatewayConfig` mounted by `gateway` (two configmaps in one context).
