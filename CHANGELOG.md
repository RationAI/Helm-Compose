## Unreleased

**Breaking:** pods no longer get `fsGroup: 1002` by default. `fsGroup` (and
`fsGroupChangePolicy: OnRootMismatch`) is rendered only when `xGlobalFsGroup` or
`pod.fsGroup` is set, so kubelet no longer changes the group of every writable volume to an
implicit 1002. Files that relied on it set `xGlobalFsGroup: 1002` to render as before.
Removed the unused `$defaultFsGroup` from `templates/ray.yaml`.

## 1.1.0

An `ingress` block can now be published through Traefik or the Gateway API, not only
ingress-nginx. The router is picked per entry with `ingress.type` (`nginx` | `nginx-traefik` |
`traefik` | `gateway`), defaulting to the new optional global `xIngress.type`, which itself defaults
to `nginx` — files that set neither render byte-identical to 1.0.3.

- `nginx-traefik` renders the same Ingress for CERIT's Traefik compatibility class
  (`<resolve>-traefik`, `ingressClassName: nginx-traefik`, issuer `letsencrypt-gateway`, no
  body-size annotations, same TLS secret). `legacyNginx: true` keeps the old nginx Ingress
  beside it for the parallel run of the CERIT migrate-nginx guide.
- `traefik` renders a `traefik.io/v1alpha1` IngressRoute on the `websecure` entrypoint;
  the `pathprefix` rewrite becomes a `stripPrefix` Middleware.
- `gateway` renders a Gateway API HTTPRoute; the rewrite becomes a `URLRewrite`
  `ReplacePrefixMatch` filter.
- Both share per-domain resources in the new `templates/ingress-domains.yaml`, rendered
  once per `domainname` of the release: the TLS certificate (an explicit `Certificate`
  for traefik, the cert-manager gateway shim for gateway), an http→https redirect, and
  for gateway its own `Gateway` plus, when `xIngress.dnsTarget` is set, a headless
  external-dns anchor Service that publishes the domain without a manual DNS record.
  A domain may be served by one non-nginx router type per release; mixing fails.
- `xIngress.issuer` / per-entry `ingress.issuer` override the ClusterIssuer (defaults:
  `letsencrypt-prod` for nginx, `letsencrypt-gateway` for traefik / gateway);
  `xIngress.gatewayClassName` defaults to `traefik`.
- `ingress.certificate: false` (or `xIngress.certificate`) attaches gateway routes to the
  cluster's shared gateway (`xIngress.sharedGateway`, default `kube-system/traefik-gateway`)
  instead of rendering an own Gateway and certificate — for hosts its wildcard cert covers,
  such as single-label `*.dyn.cloud.e-infra.cz` on kuba.
- traefik IngressRoutes get the `external-dns.alpha.kubernetes.io/target` annotation when
  `xIngress.dnsTarget` is set.
- `xIngress.domains.<host>`: `owner` (context) makes only that release render the host's
  per-domain resources, so several releases can share one host; `namespace` for routes from
  other namespaces; `tlsSecret` to serve an existing secret during a DNS cut-over.
- New helpers `ingress.type`, `ingress.issuer`, `ingress.flag`, `ingress.certificate`,
  `ingress.domain`, `ingress.domainName`, `ingress.nginxIngress`.

Motivation: the CERIT clusters are migrating from ingress-nginx to Traefik, and the
Gateway route with a dns anchor is the only self-service way to publish a new hostname.

## 1.0.3

Ingress annotations are no longer hardcoded. A per-entry `ingress.annotations` map is
merged over the chart defaults and wins on key collision; a set shared by several
ingresses is expressed as a YAML anchor in the values file, not a chart-level global.
Motivation: ingress-nginx defaults `proxy-read-timeout` and
`proxy-send-timeout` to 60s and answers 504 past that, which large uploads over slow
links and long-lived websockets both hit regardless of the upstream pod's own limits;
there was previously no way to raise it short of forking the template. Rendered output
for existing files is unchanged apart from annotation ordering (now alphabetical) and
values being consistently quoted.

## 1.0.2

Fix `utils.namedPort` for the named `ports:` form: the range branch dereferenced
`$context.targetPort` / `$context.port` (always empty for that form) instead of
`$val.targetPort` / `$val.port`. Consequence was that `utils.httpPort` failed for
any service using `ports:`, which in turn made `ingress.yaml` unrenderable for such
a service. A `kind: deployment` may now combine multiple named ports with an
`ingress:` block; the ingress backend resolves to the port named `http`.

Fix the Service block in `deployment.yaml` for the same named `ports:` form: the
`{{- else if $context.ports -}}` branch trimmed the trailing newline, rendering
`app: <name>ports:` on one line and producing invalid YAML. Affected both the
`deployment` (ClusterIP) and `ballancer` (LoadBalancer) Service bodies.

Fix `configmap.yaml` emitting no `---` document separator between iterations: a values
file declaring two or more configmaps in the same release rendered them into a single
YAML document, so all but the last were silently dropped from the manifest.

Fix `uri.internal` (and therefore `env.serviceUri`) reading `$values.port` directly,
which is unset in the named `ports:` form and produced URLs like `http://svc:0`. It now
resolves through `utils.httpPort`, i.e. the port named `http`, and fails with a clear
message when a named-ports service declares no such port.

Docs and examples updated for the above: `example.yaml` gains a `gateway` entry (named
ports behind an ingress) and a second configmap `gatewayConfig`; `docs/deployment.md`,
`docs/configmap.md`, `docs/recipes.md` and `AGENTS.md` describe the role of the port
named `http`. `example-deployment.yaml` had `rayProstateService` declared as
`kind: deployment` instead of `kind: ray`, which made the `prod-jobs` release
unrenderable.

## 1.0.1
New type: 'model-service', deployment of a specific ray-based service for hosting
the Model Service app. Instead of re-using 'ray', the explicit template strives
to further ease the deployment of this specific service.

## 1.0.0

Deployments of basic container types:
- configmap: configuration files
- deployment: deployment of basic services
- ingress: networking (nginx operator)
- postgres-backup: postgres-db backup service
- postgres-database: posgres-db service (CloudNativePg operator)
- pvc: creating or reusing PVCs
- ray: deploying ray apps (head + workers)
- secret: deploying secrets

PVs and secrets are preferred to be created manually on the kubernetes ahead.
