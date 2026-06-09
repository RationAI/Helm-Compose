# Configuring services

This directory documents how to configure each kind of service the chart understands. The chart is one generic Helm chart that turns a docker-compose-style values file into Kubernetes resources: every top-level key in your values file is a service, with a `kind` selecting which template renders it.

For installation (contexts, release names, `helm install` workflow) see the [root README](../README.md). For the agent-focused reference of every helper and field see [`AGENTS.md`](../AGENTS.md). The runnable showcase referenced from every page below is [`../example.yaml`](../example.yaml).

## Start here

- **[globals.md](globals.md)** — the `x*` keys every values file declares (`xDeployment`, `xValidKinds`, shared storage class and env anchors, security defaults) and the env-value DSL every other kind builds on.
- **[recipes.md](recipes.md)** — task-oriented walkthroughs of the chart's helpers: cross-service URLs, Postgres connections, NO_PROXY lists, dependency awaits, etc.

## Per-kind pages

| Kind | Page | What it renders |
|---|---|---|
| `deployment`, `ballancer` | [deployment.md](deployment.md) | Service + Deployment (optionally + Ingress + NetworkPolicy) |
| `pvc` | [pvc.md](pvc.md) | PersistentVolumeClaim |
| `configmap` | [configmap.md](configmap.md) | ConfigMap |
| `secret` | [secret.md](secret.md) | Secret |
| `pg-database`, `pg-backup` | [pg-database.md](pg-database.md) | CloudNativePG Cluster (+ ScheduledBackup) |
| `ray` | [ray.md](ray.md) | KubeRay RayService |

Each page is tutorial-shaped: a smallest-working snippet, then one feature added at a time. Snippets are taken from [`../example.yaml`](../example.yaml) — paste them into a values file and `helm template` will render them.

## Conventions

- Resource names are always `<release>-<service-name>` unless you set `exactName` (see [globals.md](globals.md) and `AGENTS.md` §4).
- Cross-service values (hostnames, ports, secret refs) are computed by helpers — never hardcoded. See [recipes.md](recipes.md).
- Storage classes and shared env are factored out via YAML anchors at the top of the values file.

## When the chart doesn't have what you need

If a field or kind you need isn't in the chart, the recommended path is to extend `templates/` and `_helpers.tpl` (mirroring the existing patterns) rather than work around it in values. See [`AGENTS.md`](../AGENTS.md) §1 for the consistency rules. The two `mixins/` files (`BACKUP_RESTORE.md`, `restore-cluster.yaml`) are one-off manifests applied by hand — use that pattern for things that genuinely don't belong inside a generic chart.
