# AGENTS.md — directives for AI coding agents

This file is the operating manual for AI agents working in this repository. It exists alongside `README.md` (install workflow), `docs/` (per-kind user walkthroughs) and `example.yaml` (runnable showcase); read those first if you are new to the chart.

The chart (`Chart.yaml` name: `production`) is a **single generic Helm chart** that turns a docker-compose-style values file into Kubernetes resources. Top-level keys in the values file describe services; templates iterate over them, filter by per-release context, and render the resource matching the service's `kind`. Helpers in `templates/_helpers.tpl` compute everything that depends on other services (internal DNS, ingress URLs, secret references, Postgres host/password, named ports) so instance files never encode cross-service knowledge by hand.

Reference deployments — the production source of truth for what this chart must support — live in a different repo at, for example: `..\deploy\instances\*.yaml`.

---

## 1. Core directives

Read these. They are the part of this file you must internalise.

1. **Mirror existing template kinds.** Before adding a new `kind`, new helper, or new values field, read at least two analogous existing templates and copy their gating + naming + helper-use pattern. Same first lines, same `namespace.resolve` call, same `{function, args}` env handling. Consistency across kinds is the primary rule.
2. **Dynamize only what other kinds dynamize in general or what given kind needs.** Don't add a values knob speculatively. If no file in `..\deploy\instances\` needs it, leave it hardcoded. The chart grows by demand, not by prediction.
3. **Never hand-write cross-service values.** Internal hostnames, ingress URLs, secret refs, Postgres host/password, named ports → use the helpers in §5. If the helper you need does not exist, add it to `_helpers.tpl` (and document it here in the same change) rather than putting the dependent value into the instance file.
4. **All resource names go through `namespace.resolve` / `namespace.validNamespaceKind`.** Don't reimplement `{release}-{name}` inline; don't bypass the kind/context filter. Every templated file starts the same way (see §6).
5. **Fail loudly.** When a helper rejects input, use `fail` with a message that names the calling helper and the offending values key — mirror the style of `uri.internal` in `_helpers.tpl` (lines 38, 57, 62).
6. **Keep this file in sync.** Any change to `_helpers.tpl`, `xValidKinds`, the values DSL, or per-kind required/optional fields requires updating the relevant section of AGENTS.md in the same change. The reference sections below are a *mirror* of the templates — when the mirror drifts, agents (including future-you) misuse the chart.
7. **Render before claiming done.** Run `helm template --debug -f ..\deploy\instances\<instance>.yaml <release> .` against at least one real instance file and skim the output. `example.yaml` is a small showcase and does not exercise every code path; the production instances do.

---

## 2. Repository layout

```
helm-compose/
├── Chart.yaml                  # name: production, v0.1.0
├── AGENTS.md                   # this file
├── README.md                   # install workflow + repo overview
├── example.yaml                # runnable showcase of every kind
├── docs/                       # per-kind tutorial walkthroughs (user-facing)
├── mixins/                     # standalone hand-applied manifests (e.g. CNPG restore)
├── .helmignore                 # excludes /charts
├── charts/                     # unused, excluded from package
└── templates/
    ├── _helpers.tpl            # helper functions (the dynamic-value layer)
    ├── deployment.yaml         # Service + Deployment (kinds: deployment, ballancer)
    ├── ingress.yaml            # NetworkPolicy + Ingress / IngressRoute / HTTPRoute (for kind: deployment with .ingress)
    ├── ingress-domains.yaml    # per-domain Certificate / Gateway / redirect / dns anchor (traefik + gateway ingress types)
    ├── pvc.yaml                # PersistentVolumeClaim (kind: pvc)
    ├── configmap.yaml          # ConfigMap (kind: configmap)
    ├── secret.yaml             # Secret (kind: secret)
    ├── postgres-database.yaml  # CloudNativePG Cluster (kind: pg-database)
    ├── postgres-backup.yaml    # ScheduledBackup (kind: pg-backup)
    ├── ray.yaml                # RayService (kind: ray)
    ├── model-service.yaml      # RayService multi-app (kind: model-service)
    └── $tests.yaml             # helm test scaffold
```

Reference deployments (separate repo): `..\deploy\instances\*.yaml` — `academic-testing.yaml` (canonical example), `academic-production.yaml`, `mou-production.yaml`, `minimal-with-keycloak.yaml`, `aigopath-dev.yaml`, `aigopath-platform.yaml`, and others.

---

## 3. Values DSL — global keys

Every instance values file declares a set of `x*` globals plus a flat map of named service entries. Globals:

| Key | Type | Purpose |
|---|---|---|
| `xDeployment` | map `context → release-name` | The keyspace of valid contexts. `helm install <release> .` only renders services whose `context` maps to `<release>`. Must not change once a deployment is live (resource names depend on it). |
| `xValidKinds` | list of strings | Whitelist of allowed `kind` values. Enforced in `namespace.resolve` (`_helpers.tpl:414-417`). New kinds must be added here. |
| `xCommonStorageClass`, `xCommonStorageDatabaseClass`, `xCommonStorageSharedClass` | map with `class:` | Anchor targets (`&global-*`) for `specs:` blocks in pvc/pg-database entries. Reference via `<<: *global-*`, don't inline storage classes per service. |
| `xEnvGlobal` | map | Anchor for shared env (proxy etc.). Reference via `<<: *global-env` inside service `env:` blocks. |
| `xWaitDependencyImage` | string | Image used by the `awaitEnv` init container in deployments (must respond 200 on a URL). |
| `xNetworkPolicy` | `{enabled: bool, name: string}` | If enabled, ingress.yaml emits a NetworkPolicy restricting ingress traffic to the named namespace. |
| `xIngress` | optional map `{type, legacyNginx, issuer, certificate, sharedGateway, gatewayClassName, dnsTarget, domains}` | Defaults for every `ingress` block. `type`: `nginx` (default) \| `nginx-traefik` \| `traefik` \| `gateway`, overridden per entry by `ingress.type`. `legacyNginx`: nginx-traefik also keeps the legacy nginx Ingress (parallel run). `domains.<host>`: `{owner: <context>, namespace, tlsSecret}` — only the owner context's release renders the per-domain resources, other releases attach to them. `issuer`: cert-manager ClusterIssuer for all types (default `letsencrypt-prod` for nginx, `letsencrypt-gateway` otherwise), overridden per entry by `ingress.issuer`. `certificate`: default true; false = gateway entries attach to `sharedGateway` (`{name, namespace}`, default `traefik-gateway` / `kube-system`) with no own Gateway / cert / dns anchor. `gatewayClassName`: default `traefik`. `dnsTarget`: if set, each own-Gateway domain gets an external-dns anchor Service pointing there and traefik IngressRoutes get the external-dns target annotation. |
| `xAdditionalNoProxy` | list of strings | Folded into the comma-joined value produced by `env.noproxy`. |
| `xGlobalUser` / `xGlobalGroup` / `xGlobalFsGroup` | int | Pod securityContext defaults: 1000 / 1000 / none. Overridable per-service via `pod.user` / `pod.group` / `pod.fsGroup`. `fsGroup` (+ `fsGroupChangePolicy: OnRootMismatch`) is rendered only when `xGlobalFsGroup` or `pod.fsGroup` is set. |

**Keep in sync:** `_helpers.tpl` (`namespace.resolve`, `namespace.validNamespaceKind`), `example.yaml`, `docs/globals.md`, `templates/deployment.yaml`, `templates/ingress.yaml`.

---

## 4. Values DSL — service entries

Every top-level non-`x*` key is a service entry: a map with `kind`, `context`, `name`, plus kind-specific fields. The release-derived resource name is:

```
namespace.resolve(serviceKey) = {{ xDeployment[context] }}-{{ name }}
```

unless **the key `exactName` is present** in the entry (any value — even `false`), in which case the bare `name` is used (`_helpers.tpl:428`). Use `exactName` only when the resource must match a name created outside this chart (e.g. an `existingClaim`).

Service entry — fields common to all kinds:

| Field | Required | Notes |
|---|---|---|
| `kind` | yes | Must appear in `xValidKinds`. |
| `context` | yes | Must be a key of `xDeployment`. |
| `name` | yes | Suffix appended to the release name to form the resource name. |
| `exactName` | no | Presence-based flag (see above). |

Env-value forms (used in `env:` blocks, in `secret.data:`, and in `pod.awaitEnv`):

- **Literal scalar** — emitted as-is into the rendered YAML (`value: ...` for env, b64-encoded for secrets).
- **`{function: <helper-name>, args: [...]}`** — `args` is prepended with the chart root (`$`) and passed to `include`. The helper's output is spliced in. Helpers used this way must return a complete YAML fragment (e.g. `value: ...` or `valueFrom: ...`); see §5 for which helpers fit.

**Keep in sync:** `_helpers.tpl:398-433` (`namespace.resolve`), `templates/deployment.yaml:217-234` (env handling reference implementation).

---

## 5. Helper catalog (`_helpers.tpl`)

Invocation pattern is always `include "name" (list $ arg1 arg2 ...)`. The first list element is the chart root.

### Env-value producers — return a YAML fragment for use in `env:` / `secret.data:`

| Helper | Args | Returns | Reads from values |
|---|---|---|---|
| `env.serviceUri` | `serviceKey, apiKey, [protocol=http]` | `value: <internal-url>` | `<service>.kind=="deployment"`, `.port`, `.api.<key>` |
| `env.frontendUri` | `serviceKey, apiKey, [protocol=https]` | `value: <external-url>` | `<service>.ingress.{domainname,pathprefix,prefixIgnore}`, `.api.<key>` |
| `env.frontendUriSlash` | same as `env.frontendUri` | `value: <external-url>/` (ensures trailing slash) | same |
| `env.noproxy` | `serviceKey...` (string or `{function,args}` map) | `value: "host1,host2,..."` (joined with `xAdditionalNoProxy`) | per arg |
| `env.cdsPlguinDefinition` | `serviceKey...` | `value: "url1;1\|url2;1"` (CDS plugin list, fixed worker count=1) | `.port`, `.api.url` |
| `env.secret` | `serviceKey, key` | `valueFrom: secretKeyRef: name=<resolve>-secret, key=<key>` | resolves the service's secret |
| `env.rawSecret` | `secretName, key` | `valueFrom: secretKeyRef: name=<secretName>, key=<key>` | none (raw refs to externally created secrets) |
| `env.postgress.secret` | `serviceKey` | `valueFrom: secretKeyRef: name=<resolve>-postgres-app, key=password` | `<service>.kind=="pg-database"` |
| `env.postgress.host` | `serviceKey` | `value: <resolve>-postgres-rw` | `<service>.kind=="pg-database"` |
| `env.globals` | `contextName, varName` | `value: <root[contextName][varName]>` | root-level (e.g. `Values`, `Release`, `Chart`) |
| `env.namedPort` | `serviceKey, portName, portType` | `value: "<portNumber>"` | `<service>.port` / `.pod.targetPort` / `.ports.<name>` |

### String producers — return a bare string for composing inside other helpers/templates

| Helper | Args | Returns |
|---|---|---|
| `uri.internal` | `serviceKey, apiKey, [protocol=http://]` | `<protocol><resolve>:<port>[/<api[key]>]`; `apiKey` is `host`, `url`, or one of `<service>.api.*` |
| `uri.frontend` | `serviceKey, apiKey, [protocol=https://]` | `<protocol><domain>[<pathprefix>][/<api[key]>]`; honours `ingress.prefixIgnore` and slice form of `pathprefix` (uses shortest) |
| `volumes.pvc.claimName` | `volumeKey` | The `specs.existingClaim` if set, otherwise the resolved name |
| `utils.httpPort` | `serviceKey, portType` | `utils.namedPort` with `portName="http"`; `portType` is `pod` or `service` |
| `utils.namedPort` | `serviceKey, portName, portType` | Numeric port. Supports both `port + pod.targetPort` (single HTTP) and `ports: {name: ...}` forms |
| `utils.mapKeys` | `<map>` (single arg, not a list) | Serialised list of keys, or empty list |
| `ingress.type` | `serviceKey` | `nginx` / `nginx-traefik` / `traefik` / `gateway`: entry `ingress.type`, else `xIngress.type`, else `nginx`. **Fails** on any other value. |
| `ingress.issuer` | `ingressType`, optional `serviceKey` | ClusterIssuer name: entry `ingress.issuer`, else `xIngress.issuer`, else `letsencrypt-prod` (nginx) / `letsencrypt-gateway` (traefik, gateway). |
| `ingress.flag` | `serviceKey, option, default` | `"true"` or `""`: entry `ingress.<option>`, else `xIngress.<option>`, else default (presence-checked). |
| `ingress.certificate` | `serviceKey` | `ingress.flag` for `certificate`, default true. Only the gateway type reads it. |
| `ingress.domain` | `domainname` | YAML (use `fromYaml`): `xIngress.domains.<domain>` plus `release` (owner context's release, else current) and `owned`. **Fails** on an owner that is not an `xDeployment` context. |
| `ingress.nginxIngress` | dict `{root, contextKey, class, name, stripPrefix}` | One `Ingress` of an entry for class `nginx` or `nginx-traefik` (defined in `ingress.yaml`). |
| `ingress.domainName` | `domainname` | `<owner release or current release>-<domain with .→->` truncated to 59 chars — base name of the per-domain resources in `ingress-domains.yaml` (suffixes `-tls`, `-redirect`, `-dns`; the Gateway takes the bare name). |

### Gating & resolution

| Helper | Args | Returns |
|---|---|---|
| `namespace.resolve` | `callerLabel, serviceKey` | The deployment-namespaced resource name. **Fails** if the service is missing, `kind` is not in `xValidKinds`, `context` is unknown, or `name` is missing. Use the `callerLabel` for traceability in error messages. |
| `namespace.validNamespaceKind` | `serviceKey` | The service's `kind` if its `context` resolves to `$.Release.Name`, otherwise empty string. The gate every template uses to decide whether to render this entry. |

### Internal

| Helper | Args | Returns |
|---|---|---|
| `internal.isInteger` | scalar (single arg) | `"true"` / `"false"` |

### Picking the right helper

- Inside an `env:` block → `env.*`. Inside a `secret.data:` entry → `env.*` (the secret template b64-encodes the rendered fragment).
- Inside another helper or template body → the `uri.*` / `utils.*` string producers, so you can compose them.
- For Postgres URLs in env → combine `env.postgress.host`, `env.postgress.secret`, and a literal database/user name (mirrored from `specs.dbname` / `specs.username`).
- For a port reference in env → `env.namedPort` (or `utils.namedPort` when composing).

**Keep in sync:** `_helpers.tpl`. When you add a helper, append it to the right group and add a row to the table. When you change a signature, fix the row. Cosmetic comment edits in the source do not require AGENTS.md updates.

---

## 6. Kinds reference

Every kind below is gated by `namespace.validNamespaceKind` and named by `namespace.resolve`. Templates begin with:

```gotemplate
{{- $ := . }}
{{- range $contextKey, $context := .Values }}
{{- $kind := include "namespace.validNamespaceKind" (list $ $contextKey) | trim }}
{{- if $kind }}
{{- $contextNamespace := include "namespace.resolve" (list $ "YAML template: <name>" $contextKey) }}
{{- if and $contextNamespace (eq $kind "<this-kind>") }}
```

New `kind` files MUST start with this block.

### `deployment` (and `ballancer`) — `templates/deployment.yaml`

Renders a Kubernetes `Service` (type `LoadBalancer` for `ballancer`, ClusterIP otherwise) and a `Deployment`.

Required: `kind`, `context`, `name`, `pod.image`, `pod.limits.{cpu,memory}`, `pod.requests.{cpu,memory}`.

Ports — exactly one of:
- **Single HTTP:** `port: <svc-port>` + `pod.targetPort: <container-port>`. The container port is named `http`; required for `heartbeat` as a string.
- **Named ports:** `ports: { <name>: { port: <svc>, targetPort: <container> } }`. Any number of ports; combines freely with `ingress`.

Whichever form is used, the port named `http` is what the `ingress` backend, the NetworkPolicy, and string-form `heartbeat` resolve to (all three go through `utils.httpPort`, which fails if no port carries that name). In a multi-port entry, name the port you want published `http`; the others stay reachable only in-cluster at `<resolve>:<port>`. Resolve any of them into an env var with `env.namedPort`.

`pod` fields:

| Field | Notes |
|---|---|
| `image`, `imagePullPolicy` (default `Always`) | |
| `command`, `args` | Optional lists. |
| `replicas` | Default `1`. |
| `terminationGracePeriodSeconds` | Default `5`. Raise for pods that drain in-flight work on shutdown. |
| `user` / `group` / `fsGroup` | Override `xGlobalUser` / `xGlobalGroup` / `xGlobalFsGroup`. |
| `gpu` | Map `resource-name → quantity` (e.g. `nvidia.com/gpu: 1`, `nvidia.com/mig-2g.20gb: 1`). Mirrored into both `limits` and `requests` (extended resources require request == limit). |
| `nodeSelector` | Map of node labels. Pin GPU type via `nvidia.com/gpu.product: <NVIDIA-A100-80GB-PCIe\|NVIDIA-H100-PCIe\|NVIDIA-A40\|NVIDIA-A10\|NVIDIA-L4>`. |
| `runtimeClassName` | Optional pod runtime class. |
| `pvc` | List of `{ name, target, mount, subPath?, readOnly?, medium?, sizeLimit? }`. `readOnly: true` (PVC targets) sets `readOnly` on both the volumeMount and the `persistentVolumeClaim` source; kubelet then skips the recursive fsGroup ownership change on CSI volumes (avoids `VolumePermissionChangeInProgress` on huge read-only mounts like S3). For a volume name listed twice, the first entry's `readOnly` wins on the volume source. `init.pvc` entries accept `readOnly` too (volumeMount only). `target` references another service key; if it's `kind: pvc` → mounted as PVC, `kind: configmap` → mounted as ConfigMap, missing/`null` → `emptyDir`. For the `emptyDir` case, `medium: Memory` makes it a RAM tmpfs and `sizeLimit` caps it (e.g. `/dev/shm` for vLLM IPC). Duplicate `name`s are deduplicated. |
| `heartbeat` | String path → standard httpGet liveness+readiness on the `http` port (initialDelay 60, period 30/20, failureThreshold 6/200). Map → merged with defaults `{initialDelaySeconds:90, periodSeconds:900, timeoutSeconds:20}` and used for both probes. |
| `livenessProbe` / `readinessProbe` | Map alternative if `heartbeat` is omitted; merged with same defaults. |
| `awaitEnv` | `{function, args}` resolving to a URL; emits a `wait-for-<service>` init container using `xWaitDependencyImage` that blocks until a 200 response. |
| `serviceAccountName` | Optional. |

`init` (top-level on the service entry, not under `pod`): `{ image, imagePullPolicy?, command?, args?, env?, pvc?, limits?, requests?, user?, group? }`. `env: "inherit"` reuses the pod's env block. Init containers always set `runAsNonRoot`, drop ALL caps, `allowPrivilegeEscalation: false`.

`annotations` (top-level on the entry): added to the pod template metadata.

`ingress` (top-level on the entry, optional): triggers `ingress.yaml` rendering. Fields:

| Field | Notes |
|---|---|
| `legacyNginx` | nginx-traefik only: also render the legacy `nginx` Ingress `<resolve>` (migration parallel run). Resolved by `ingress.flag`. |
| `type` | `nginx` \| `nginx-traefik` \| `traefik` \| `gateway`; default from `xIngress.type`, else `nginx` (resolved by `ingress.type`). |
| `certificate` | gateway only: false attaches the HTTPRoute to the shared gateway (no own Gateway / cert). Resolved by `ingress.certificate`. |
| `issuer` | Per-entry ClusterIssuer, wins over `xIngress.issuer`. |
| `domainname` | TLS host. nginx: TLS secret name = `domainname` with `.`→`-`, issued by the cert-manager ingress shim. traefik / gateway: secret `<ingress.domainName>-tls`, shared by all entries on that domain in the release. Issuer from `ingress.issuer`. |
| `pathprefix` | String or list. If not `/` and not `prefixIgnore`, the prefix is stripped: nginx regex rewrite `<path>(/\|$)(.*)` → `/$2`, traefik `stripPrefix` Middleware `<resolve>-strip-prefix`, gateway `URLRewrite` `ReplacePrefixMatch: /`. List form picks shortest for `uri.frontend` composition. |
| `exactpath` | String or list. Emitted as `pathType: Exact` rules (traefik `Path(...)`, gateway `Exact` match). Never stripped. |
| `prefixIgnore` | If truthy, disables the prefix strip (the upstream serves the prefix itself). |
| `annotations` | nginx: map merged over the chart defaults, overwriting them on key collision. traefik / gateway: copied onto the IngressRoute / HTTPRoute metadata (no defaults; nginx keys have no effect there). Values are stringified — quote numbers. Share a set across ingresses with a YAML anchor (`<<: *anchor`), not a global. Use for `proxy-read-timeout` / `proxy-send-timeout` on long uploads and websockets; ingress-nginx defaults to 60s and returns 504 past it. |

Per ingress type, `ingress.yaml` renders (NetworkPolicy is common to all):

- **nginx** — `Ingress` `<resolve>` (unchanged from 1.0.x).
- **nginx-traefik** — `Ingress` `<resolve>-traefik` with `ingressClassName` / class annotation `nginx-traefik`, issuer `letsencrypt-gateway`, no body-size annotations; plus the nginx `Ingress` `<resolve>` when `legacyNginx`.
- **traefik** — `IngressRoute` `<resolve>` on entrypoint `websecure` (`kubernetes.io/ingress.class: traefik`), plus `Middleware` `<resolve>-strip-prefix` when stripping.
- **gateway** — `HTTPRoute` `<resolve>` with `parentRefs` = the per-domain Gateway (or `xIngress.sharedGateway` when `certificate` is false), `sectionName: websecure`.

`ingress-domains.yaml` collects the domains of all traefik / gateway entries of the release and renders, once per domain (names from `ingress.domainName`): traefik → `Certificate` + `Middleware` redirectScheme + web `IngressRoute` `-redirect` (backend = first entry seen on that domain, never reached); gateway → `Certificate` `-tls` (explicit, the cert-manager gateway shim is not relied on) + `Gateway` (listeners `web` :8000 / `websecure` :8443, TLS secret `-tls`) + `HTTPRoute` `-redirect` (RequestRedirect https 301) + headless `Service` `-dns` (external-dns `hostname` / `target`) when `xIngress.dnsTarget` is set. Domains in `xIngress.domains` with an `owner` are rendered only by the owner context's release, which also renders owned gateway domains it has no entry on; Gateway uses `tlsSecret` (no Certificate) when set and `allowedRoutes: All` when `namespace` is set. A gateway domain with `certificate: false` gets only the `-redirect` HTTPRoute, attached to the shared gateway's `web` listener. A domain served by both traefik and gateway entries, or whose entries disagree on `certificate` or `issuer`, **fails**. These per-domain resources are the one place resource names do not come from `namespace.resolve` — they belong to a domain, not a service entry.

`api` (top-level on the entry, optional): map of `<apiKey> → <path>` consumed by `uri.internal` / `uri.frontend` to compose URLs for declared endpoints (`health`, `metrics`, etc.).

**Defaults (security context):** `runAsNonRoot: true`, `seccompProfile: RuntimeDefault`, `fsGroupChangePolicy: OnRootMismatch` (only with an fsGroup), `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `privileged: false`. Do not loosen these for a single service without a comment in the instance file justifying it.

**`ballancer` extras:** `ipv6: dual` → `ipFamilyPolicy: PreferDualStack`. `ipv6: only` → `IPv6` only. Otherwise IPv4 SingleStack.

### `pvc` — `templates/pvc.yaml`

Required: `specs.size`, `specs.class`. Skipped entirely when `specs.existingClaim` is set (the volume is referenced from outside). `accessModes: [ReadWriteMany]`.

### `configmap` — `templates/configmap.yaml`

Required: `name`, `content` (string). Renders a single data key `<name>: <content>` (content indented as block scalar). Mounted via `pod.pvc[*].target` referencing the configmap's service key. A context may declare any number of `configmap` entries; each renders as its own manifest document.

### `secret` — `templates/secret.yaml`

Required: `data` map. Each value is either a scalar (b64-encoded as-is) or `{function, args}` whose helper return value is b64-encoded. `type` defaults to `Opaque`. Resource name: `<resolve>-secret` (the `-secret` suffix is added here, not by the helper).

### `pg-database` — `templates/postgres-database.yaml`

Renders a CloudNativePG `Cluster` named `<resolve>-postgres`. Required: `specs.{instances, image, dbname, username, storage, class}`. Optional: `specs.{limits.{cpu,memory}, requests.{cpu,memory}}` (must be set together), `specs.snapshotClass` + `specs.retentionPolicy` (default `30d`) to enable volumeSnapshot backups. App secret is created automatically by CNPG at `<resolve>-postgres-app`; connection hostname is `<resolve>-postgres-rw` — both produced by `env.postgress.*`.

### `pg-backup` — `templates/postgres-backup.yaml`

Renders a `ScheduledBackup`. Required: `specs.backupSchedule` (cron string), `specs.referencedCluster` (the target Cluster's metadata name — typically `<resolve-of-pg-database>-postgres`). Method is fixed to `volumeSnapshot`.

### `ray` — `templates/ray.yaml`

Renders a `RayService`. Required: `serveConfigV2`, `image`, `head.limits` + `head.requests` (if either set, both required), `workers` list. Each worker: `name`, `replicas` (number or `"auto"` — in which case `autoscaling_config.min_replicas` is used), optional `autoscaling_config.{min_replicas, max_replicas}`, optional `resources.{limits, requests}`, optional `rayStartParams` (overrides cpu-from-limits default), optional `pvc` (same shape as `pod.pvc`). `rayVersion` defaults to `"2.24.0"`. `env` follows the same scalar / `{function, args}` pattern as deployments. Head pod exposes ports 6379 (gcs), 8265 (dashboard), 10001 (client), 8000 (serve).

### `model-service` — `templates/model-service.yaml`

Renders a `RayService` for multi-application, multi-worker-pool model serving. Differs from `ray` in three ways: (1) `serveConfigV2` is generated from a structured `applications` list rather than a raw string; (2) `pvcs` is a top-level list applied to every worker group — the head mounts nothing by default and uses the separate opt-in `head.pvcs` field; (3) each worker group can override the top-level `image` and add group-specific `env` entries (e.g. GPU secret tokens).

Required: `image`, `head.{requests,limits}` (both together), `workerGroups` list, `applications` list.

`head` fields:

| Field | Notes |
|---|---|
| `requests`, `limits` | Both required if either is set. Keys: `cpu`, `memory`. |
| `rayStartParams` | Map emitted verbatim. Default: `num-cpus: "0"`. `dashboard-host` is always appended. |

`workerGroups[*]` fields:

| Field | Notes |
|---|---|
| `name` | Becomes `groupName: <resolve>-<name>`. |
| `replicas` | Default `0`. |
| `minReplicas`, `maxReplicas` | Required for autoscaling. Default `0` / `1`. |
| `rayStartParams` | Map emitted verbatim. Default: `num-cpus` derived from `resources.limits.cpu`. |
| `resources.{requests,limits}` | Full `toYaml` passthrough — supports arbitrary extras (`nvidia.com/gpu`, `nvidia.com/mig-2g.20gb`, etc.). |
| `image` | Optional per-group image override (falls back to top-level `image`). |
| `env` | Optional map of additional env vars for this worker group (appended after shared `env`). Same scalar / `{function,args}` form. |

`pvcs[*]` fields (top-level, applied to all worker groups; head uses `head.pvcs` instead):

| Field | Notes |
|---|---|
| `name` | Volume name. |
| `mount` | Mount path in the container. |
| `subPath` | Optional sub-path within the PVC. |
| `target` | References another service key (`kind: pvc` → PVC, absent → emptyDir). |
| `claimName` | Explicit claim name — bypasses `namespace.resolve` (use for external PVCs). |

`applications` is a YAML list rendered verbatim into `serveConfigV2`. Each entry is a Ray Serve application object (`name`, `import_path`, `route_prefix`, `runtime_env`, `deployments`). Pass through exactly what KubeRay's serveConfigV2 schema expects.

`enableAutoscaling` defaults to `true`. `autoscalerIdleTimeout` defaults to `60`.

`rayVersion` defaults to `"2.53.0"`.

Head exposes ports 6379 (gcs-server), 8265 (dashboard), 10001 (client), 8000 (serve).

**Keep in sync:** each subsection mirrors the corresponding file in `templates/`.

---

## 7. Conventions & invariants

- Every template file begins with the gating block shown in §6. Don't iterate `.Values` without it.
- `metadata.name` is always the value returned by `namespace.resolve`. The exceptions are the `-secret` / `-postgres` / `-postgres-app` suffix — add it after the resolved name, mirroring `secret.yaml:11` and `postgres-database.yaml:11` — and the per-domain resources of `ingress-domains.yaml`, which are named by `ingress.domainName`.
- A new ingress router type touches `ingress.type` (allowed list), `ingress.issuer` (default), the type branch in `ingress.yaml` and, if it needs per-domain resources, `ingress-domains.yaml`.
- Anchors for shared blocks (`<<: *global-env`, `<<: *global-storage`) are how instance files compose. Preserve them when editing examples — inlining the merged form makes the instance harder to read and easier to drift.
- `exactName` is **presence-based**. Writing `exactName: false` still disables the prefix. If you mean "use the prefix", omit the key.
- `env:` value handling is reimplemented identically in `deployment.yaml`, `ray.yaml`, `model-service.yaml`, and `secret.yaml`. If you change the `{function, args}` calling convention, update all four.
- `pod.pvc[*].target` switches by the target's `kind` (`pvc` → PVC, `configmap` → ConfigMap, absent → emptyDir). This three-way switch appears in `deployment.yaml` and `ray.yaml`; if you extend it, extend both. `model-service.yaml` handles only `pvc` and `emptyDir` (no configmap) and also supports an explicit `claimName` field that bypasses `namespace.resolve` for externally-managed PVCs.
- Heartbeat string form requires an HTTP port (single `port + pod.targetPort` form, or a `ports` entry named `http`). The map form does not.
- Container security: `drop: [ALL]`, `allowPrivilegeEscalation: false`, `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` are the floor. Don't introduce a kind that omits them.

---

## 8. Working locally

Render against a real instance and inspect — this is the loop for any change.

```sh
# From the chart root. Use a release name that matches an xDeployment entry in the file.
helm template --debug -f ../deploy/instances/academic-testing.yaml test-core .
helm template --debug -f ../deploy/instances/academic-testing.yaml test-data .

# Save to file for diffing across changes:
helm template -f ../deploy/instances/academic-testing.yaml test-core . > /tmp/before.yaml
# ...edit...
helm template -f ../deploy/instances/academic-testing.yaml test-core . > /tmp/after.yaml
diff /tmp/before.yaml /tmp/after.yaml
```

Quick-loop fixture: `example.yaml` — smallest renderable surface that exercises every kind.

```sh
helm template -f example.yaml demo-persist .
helm template -f example.yaml demo-core    .
```

Before reporting a change complete:
1. Render at least one production instance file from `..\deploy\instances\` for every release context the change might touch.
2. If you added a helper or kind, render an instance file that *uses* it. If none does, add usage to one of the examples in the same change.
3. If you edited a helper, grep `..\deploy\instances\` for instance files that invoke it and render at least one of each.

---

## 9. Out-of-scope reminders for agents

- `charts/` is intentionally unused; do not add subcharts without an explicit request.
- Don't reformat existing templates for style. Whitespace-only diffs make review of the next behaviour change harder.
