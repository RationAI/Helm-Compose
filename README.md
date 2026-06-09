# Kubernetes Deployment

This deployment uses generic templates and helper functional templates
to generate large number of services required to run the WSI infrastructure.

> Note: you will not be able to simply run `helm install <name> .` with _arbitrary_ app name.
> Instead, you need to specify specific name that resolves to target _the deployment context_,
> and also the values yaml file you want to use. There are multiple versions
> 
>  -> yaml file that authenticates via keycloak service
>
>  -> yaml file that authenticates via external OIDC provider (note that the provider **MUST** import requiret service CLIENTS)

#### Example:
First, ensure you are in the correct cluster & namespace through kubectl (e.g. `kubectl get pods`). Then, run:

`helm install -f ./instances/[name-of-the-values].yaml [app-name] .`

Where `app-name` depends on the values file - these files at the top define valid app names to install: the deployment can look like this:

```
xDeployment:
  persist: app-data 
  apps: app-ui
```
So you can then install separately the data (e.g. databases) and apps like so: `helm install -f ./instances/app-values.yaml app-ui .`

### The generic service deployment

Deployment ensures advanced functionality, correct service dependency
 values resolution within namespaced installments. Just specify your
 service in the `values.yaml` and you get:

 - decoupled deployments within single repository
   - install services from a selected context only
   - usage: define persistence-related services separately to avoid losing data upon uninstall/update
      - PVCs, databases...
 - automated URL service communication resolution
   - both frontend, cloud-internal
   - supports any path
 - automated support for exposing services outside at arbitrary URI root path
 - PVC mounts
   - automated creation of new mounts
   - or specification of existing ones
 - Postgress DB
   - simple creation of a new database
   - or sharing database across services
   - automatic secret & hostname resolution
 - support for service dependency awaiting


The documentation is available directly within `example-deployment.yaml` file.
In basics, you should inspect this file and correct all relevant
attributes for the deployment. Namely, check:

- defined DNS names of services: can the cloud create these dynamically or do you have to prepare them beforehand?
- storage classes: is the global definition sufficient? do you want specific storage(s) created elsewhere?
- proxy url: what is the proxy for services to reach outside?
- docker image paths: are your images the correct ones?
- network policies: are they necessary?

And last, but not least:
- `xDeployment`: are these the names you want to use for `helm install`?

### Installing a context
To correctly resolve dependencies, the services need to know
release names of other services. Therefore, these are explicitly
defined at the beginning of the `values.yaml` file as `[context-name]: [release-name]`.

```
xDeployment:
  persist: prod-persist
  core: prod-core
  mds: prod-mds
  apps: prod-apps
```

Typically, it's a good idea to install these top-down.
You can select any name for any of these deployment contexts, but once
you do you **must not** change these for the same deployment.

Installing context `core` using helm:

First, choose which values target you want to use. Do not specify <strike>generic `values.yaml`</strike> file
as this will create collisions when attempting to merge different specifications. You can provide
desired specification like so: `--values <filepath>`

Save output of the modified values file for visual inspection, check there are no weird values:
```
 helm install -f ./values.kc.yaml --dry-run release-name . > release.test.yaml
```
Actually install:
```
 helm install -f ./values.kc.yaml release-name .
```

Debug the helm invalid YAML in case of error you don't understand:
```
 helm template --debug -f ./values.kc.yaml release-name .
```

## Client in `kuba` and server in `kubas`
The deployments:
- `instances/sensitive-proxy-kubas-upload-server.yml` - TUS server in `kubas` (Sensitive Cloud)
- `instances/sensitive-proxy-kuba-upload-client.yml` - client on `kuba` cluster

The client and server are deployed in different clouds and communicate via wireguard network interface in the client pod. The network interface was created by Kubernetes CNI plugin that is installed on `kuba` cluster: https://github.com/schu/wireguard-cni?tab=readme-ov-file#usage

The client pod then needs to have these annotations, where `<wg-secret-name>` is a name of the secret that needs to be created from a wireguard config as described in the plugin docs:
```
wgcni.schu.io/configsecret: <wg-secret-name>
k8s.v1.cni.cncf.io/networks: default/wgnet
```