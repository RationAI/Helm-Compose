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
