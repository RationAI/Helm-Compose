# `pg-database` and `pg-backup`

These two kinds together stand up a CloudNativePG Postgres cluster with optional scheduled snapshot backups. They go together — backups need a cluster to reference, so this page covers both.

You need the CloudNativePG operator installed in the cluster (the chart only emits CR objects, not the operator itself). The cluster's primary service is named `<release>-<name>-postgres-rw`, and CNPG auto-creates an app password Secret at `<release>-<name>-postgres-app/password`. The `env.postgress.host` and `env.postgress.secret` helpers know both names — consumer deployments never need to spell them out.

## Minimum `pg-database`

```yaml
appDb:
  kind: pg-database
  context: persist
  name: app-db
  specs:
    class: standard
    image: ghcr.io/cloudnative-pg/postgresql:15
    instances: 1
    username: appuser
    dbname: appdb
    storage: 2Gi
```

Produces a CNPG `Cluster` named `<release>-<name>-postgres` (e.g. `demo-persist-app-db-postgres`), with:

- One Postgres instance (`instances`).
- The given image (must be a CNPG-compatible PostgreSQL image).
- A bootstrap database `appdb` owned by `appuser`.
- A 2Gi PVC on the `standard` storage class.

All `specs.*` fields are required. CNPG creates the app password automatically on first start; you don't manage it.

## Adding resource limits

```yaml
appDb:
  # ...
  specs:
    # ...
    requests:
      cpu: 500m
      memory: 1Gi
    limits:
      cpu: 1
      memory: 2Gi
```

`requests` and `limits` must both be set, or neither. With neither set the Cluster gets no `resources:` block and CNPG applies its own defaults.

## Connecting a service to the database

In the consumer deployment, use two helpers — one for the hostname, one for the password reference:

```yaml
api:
  kind: deployment
  context: core
  name: api
  # ...
  env:
    DB_HOST:
      function: env.postgress.host
      args: [appDb]                # -> demo-persist-app-db-postgres-rw
    DB_PASSWORD:
      function: env.postgress.secret
      args: [appDb]                # -> valueFrom: secretKeyRef: ...-postgres-app/password
    DB_USER: appuser               # match specs.username
    DB_NAME: appdb                 # match specs.dbname
    DB_PORT: "5432"
```

The username and database name aren't computed by helpers — they're already in `appDb.specs`, just mirror them. If you change them later, change both places.

The same pattern works across contexts: the `api` (in `core`) reaches `appDb` (in `persist`) because resource names embed the release name, and pods can resolve any in-cluster Service.

## Adding scheduled snapshot backups

Two parts: enable backup on the `pg-database` entry, and add a `pg-backup` entry for the schedule.

```yaml
appDb:
  kind: pg-database
  context: persist
  name: app-db
  specs:
    # ... required fields as before ...
    snapshotClass: csi-snapshot-class
    retentionPolicy: "30d"        # default if omitted: "30d"

appDbBackup:
  kind: pg-backup
  context: persist
  name: app-db-backup
  specs:
    backupSchedule: "0 0 3 * * *"            # CNPG cron (sec min hour day month weekday)
    referencedCluster: demo-persist-app-db-postgres
    #                  ^ the cluster's metadata name = <release>-<pg-database-name>-postgres
```

`snapshotClass` is a Kubernetes VolumeSnapshotClass that must exist in the cluster. Without it, the `pg-database` entry skips the `backup:` block entirely (so a `pg-backup` referencing it would have nothing to snapshot).

`backupSchedule` uses CNPG's 6-field cron format (seconds + standard 5 fields), not classic 5-field cron.

`referencedCluster` is a literal name; the chart does **not** compute it for you. The shape is always `<release-of-pg-database-context>-<pg-database-name>-postgres`. For a multi-instance file, watch the release name for the `persist` context — that's what goes in the prefix.

## Restoring from a snapshot

Out of scope for this page. See `mixins/BACKUP_RESTORE.md` and `mixins/restore-cluster.yaml` — that workflow is run by hand with `kubectl`, not via this chart.

## See also

- `templates/postgres-database.yaml` and `templates/postgres-backup.yaml`.
- [deployment.md](deployment.md#environment-variables) — env-var consumption side.
- [recipes.md](recipes.md#connect-a-service-to-a-postgres-database) — quick recipe form of the connection helpers.
- `../AGENTS.md` §6 (`pg-database`, `pg-backup` references).
- `../example.yaml` — `appDb`, `appDbBackup`, plus `api`/`worker` consuming them.
