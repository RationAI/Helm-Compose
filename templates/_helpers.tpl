{{- define "env.serviceUri" -}}
{{- /* 
  USAGE:
    include "env.serviceUri" (list . [service-name-in-values.yaml] [api-key-in-values.yaml] [protocol=http]) 
  RETURNS: yaml structure that resolves correct internal url / hostname value for env
    - value: <resolved value>
*/ -}}
value: {{ include "uri.internal" . }}
{{- end -}}



{{- define "uri.internal" -}}
{{- /* 
  USAGE:
    include "uri.internal" (list . [service-name-in-values.yaml] [api-key-in-values.yaml] [protocol=http]) 
  RETURNS: string that resolves correct internal url / hostname value for env
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- $apiKey := index . 2 | trim }}
{{- $protocol := "http://" }}
{{- if ge (len .) 4}}
  {{- $protocol = index . 3 | trim }}
  {{- if and (not (hasSuffix "://" $protocol)) (not (eq $protocol "")) }}
    {{- $protocol = printf "%s://" $protocol }}
  {{- end }}
{{- end }}

{{- /*
  Getting namespace checks args validity
*/}}
{{- $serviceNamespace := include "namespace.resolve" (list $ "uri.internal" $serviceKey) }}
{{- $values := index $.Values $serviceKey }}

{{- $kind := index $values "kind" }}
{{- if ne $kind "deployment" }}
  {{- fail (printf "['uri.internal'] invalid argument '%s' - it must specify 'kind: deployment' property!" $serviceKey) }}
{{- end }}

{{- $hostname := $serviceNamespace}}
{{- /* resolve through utils.httpPort so both the single-HTTP (`port:`) and the
   named (`ports:`) forms work; reading $values.port directly yielded ":0" for the
   latter. Fails loudly if a named-ports service has no port called 'http'. */}}
{{- $httpPort := include "utils.httpPort" (list $ $serviceKey "service") }}
{{- $url := printf "%s%s:%d" $protocol $hostname ($httpPort | int) }}
{{- $r := false }}

{{- if eq "host" $apiKey }}
  {{- $r = $hostname }}
{{- else if eq "url" $apiKey }}
  {{- $r = $url }}
{{- else if $values.api }}
  {{- range $key, $val := $values.api }}
    {{- if eq $key $apiKey }}
      {{- $r = printf "%s/%s" $url $val }}
      {{- break }}
    {{- end }}
  {{- end }}
{{- else }}
  {{- fail (printf "['uri.internal'] must be either 'url' or 'host' in '%s'. Did you maybe forgot api definition for %s?" $serviceKey $apiKey) }}
{{- end }}
{{- if not $r }}
  {{- if $values.api }}
    {{- $availableKeys := include "utils.mapKeys" $values.api }}
    {{- fail (printf "['uri.internal'] invalid argument '%s' - is it 'url', 'host' or <one of %s> in '%s'?" $apiKey $availableKeys $serviceKey) }}
  {{- end }}
  {{- fail (printf "['uri.internal'] invalid argument '%s' - is it 'url' or 'host' in '%s'?" $apiKey $serviceKey) }}
{{- end -}}
{{- $r }}
{{- end -}}




{{- define "env.noproxy" -}}
{{- /* 
  USAGE:
    include "env.noproxy" (list . [service-name-1] [service-name-2] ... )
    where service-name-1, service-name-2, ... are strings (uri.internal function is used) or maps with keys:
      - function: <function-name>
      - args: <list of arguments>
    so you can for example use:
      - function: "uri.frontend"
      - args: ['keycloak', 'host']
    to query for the correct hostname of the 'keycloak' service key (not the cloud internal one)

  RETURNS: yaml structure that resolves correct noproxy list for given services
    - value: <resolved value>
*/}}
{{- $ := index . 0 }}

{{- $r := $.Values.xAdditionalNoProxy }}
{{- if not (kindIs "list" $r) }}
  {{- $r := list }}
{{- end }}

{{- range $val := . }}
  {{- if (kindIs "string" $val) }}
    {{- $r = append $r (include "uri.internal" (list $ $val "host")) }}
  {{- else if (kindIs "map" $val) }}

    {{- $function := index $val "function" }}
    {{- if $function }}

      {{- $args := index $val "args" }}
      {{- if not $args }}
        {{- $args = list }}
      {{- end }}
      {{- $args = prepend $args $ }}
      {{- $r = append $r (include $function $args) }}
    {{- end }}

  {{- end }}
{{- end -}}
value: {{ join "," $r }}
{{- end -}}




{{- define "env.cdsPlguinDefinition" -}}
{{- /* 
  USAGE:
    include "env.cdsPlguinDefinition" (list  [plugin-name-1] [plugin-name-2] ... )
  RETURNS: yaml structure that resolves correct plugin definition string for given services
    - value: <resolved value>
*/}}
{{- $ := index . 0 }}

{{- $r := list }}
{{- /*TODO worker dynamically*/ -}}
{{- $workers := 1 }}
{{- range $val := . }}
  {{- if (kindIs "string" $val) }}
    {{- $plugin := print (include "uri.internal" (list $ $val "url" "")) ";" $workers }}
    {{- $r = append $r $plugin }}
  {{- end }}
{{- end -}}
value: {{ join "|" $r }}
{{- end -}}




{{- define "env.frontendUri" -}}
{{- /* 
  USAGE:
    include "env.frontendUri" (list . [service-name-in-values.yaml] [api-key-in-values.yaml] [protocol=http]) 
  RETURNS: yaml structure that resolves correct frontend url / hostname value for env
    - value: <resolved value>
*/ -}}
value: {{ include "uri.frontend" . }}
{{- end -}}




{{- define "env.frontendUriSlash" -}}
{{- /* 
  USAGE:
    include "env.frontendUri" (list . [service-name-in-values.yaml] [api-key-in-values.yaml] [protocol=http]) 
  RETURNS: yaml structure that resolves correct frontend url / hostname value for env that ends with slash
    - value: <resolved value>
*/ -}}
{{- $url := include "uri.frontend" . }}
{{- if not (hasSuffix "/" $url) }}
  {{- $url = printf "%s/" $url }}
{{- end -}}
value: {{ $url }}
{{- end -}}



{{- define "uri.frontend" -}}
{{- /* 
  USAGE:
    include "uri.frontend" (list . [service-name-in-values.yaml] [api-key-in-values.yaml] [protocol=https]) 
    RETURNS: string that resolves correct frontend url / hostname value for env
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- $apiKey := index . 2 | trim }}
{{- $protocol := "https://" }}
{{- if ge (len .) 4}}
  {{- $protocol = index . 3 | trim }}
  {{- if not (hasSuffix "://" $protocol) }}
    {{- $protocol = printf "%s://" $protocol }}
  {{- end }}
{{- end }}

{{- /*
  Getting namespace checks args validity
*/}}
{{- $serviceNamespace := include "namespace.resolve" (list $ "env.frontendUri" $serviceKey) }}
{{- $values := index $.Values $serviceKey }}

{{- $kind := index $values "kind" }}
{{- if ne $kind "deployment" }}
  {{- fail (printf "['uri.frontend'] invalid argument '%s' - it must specify 'kind: deployment' property!" $serviceKey) }}
{{- end }}

{{- $ingress := index $values "ingress" }}
{{- if not $ingress }}
  {{- fail (printf "['uri.frontend'] invalid argument '%s' - for frontend usage, the service needs defined ingress object!" $serviceKey) }}
{{- end }}

{{- $path := "" }}
{{- if and (kindIs "string" $ingress.pathprefix) (ge (len $ingress.pathprefix) 2) }}
  {{- $path = $ingress.pathprefix }}
{{- end }}

{{- if (kindIs "slice" $ingress.pathprefix) }}
  {{- $shortest := "" }}
  {{- range $index, $iter_path := $ingress.pathprefix }}
    {{- if or (eq $shortest "") (lt (len $iter_path) (len $shortest)) }}
      {{- $shortest = $iter_path }}
    {{- end }}
  {{- end }}
  {{- if (ge (len $shortest) 2) }}
    {{- $path = $shortest }}
  {{- end }}
{{- end }}

{{- $domain := $ingress.domainname | trimSuffix "/" }}

{{- $url := printf "%s%s%s" $protocol $domain $path }}
{{- $r := false }}
{{- if eq "host" $apiKey }}
  {{- $r = $domain }}
{{- else if eq "url" $apiKey }}
  {{- $r = $url }}
{{- else if $values.api }}
  {{- /*We need to remove the prefix from api defined functions: if handled internally, all defined with prefix already*/}}
  {{- if $ingress.prefixIgnore }}
    {{- $url = printf "%s%s" $protocol $domain }}
  {{- end }}
  {{- range $key, $val := $values.api }}
    {{- if eq $key $apiKey }}
      {{- $r = printf "%s/%s" $url $val }}
      {{- break }}
    {{- end }}
  {{- end }}
{{- else }}
  {{- fail (printf "['uri.frontend'] must be either 'url' or 'host' or define 'api' additional valid keys in '%s'. Did you maybe forgot api definition for %s?" $serviceKey $apiKey) }}
{{- end }}

{{- if not $r }}
  {{- if $values.api }}
    {{- $availableKeys := include "utils.mapKeys" $values.api }}
    {{- fail (printf "['uri.frontend'] invalid argument '%s' - is it 'url', 'host' or <one of %s> in '%s'?" $apiKey $availableKeys $serviceKey) }}
  {{- end }}
  {{- fail (printf "['uri.frontend'] invalid argument '%s' - is it 'url' or 'host' in '%s'?" $apiKey $serviceKey) }}
{{- end -}}
{{- $r }}
{{- end -}}



{{- define "ingress.type" -}}
{{- /*
  USAGE:
    include "ingress.type" (list . [service-name-in-values.yaml])
    RETURNS: router that publishes the service's ingress block: nginx | nginx-traefik | traefik | gateway
             entry `ingress.type` wins over global `xIngress.type`, default nginx
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- $values := index $.Values $serviceKey }}
{{- $type := "nginx" }}
{{- with $.Values.xIngress }}{{- with .type }}{{- $type = . }}{{- end }}{{- end }}
{{- with $values.ingress }}{{- with .type }}{{- $type = . }}{{- end }}{{- end }}
{{- if not (has $type (list "nginx" "nginx-traefik" "traefik" "gateway")) }}
  {{- fail (printf "['ingress.type'] invalid ingress type '%s' in '%s' - must be one of nginx, nginx-traefik, traefik, gateway (ingress.type or xIngress.type)!" $type $serviceKey) }}
{{- end }}
{{- $type -}}
{{- end -}}



{{- define "ingress.issuer" -}}
{{- /*
  USAGE:
    include "ingress.issuer" (list . [ingress-type] [service-name-in-values.yaml, optional])
    RETURNS: cert-manager ClusterIssuer name: entry `ingress.issuer`, else xIngress.issuer,
             else letsencrypt-prod for nginx, letsencrypt-gateway for nginx-traefik / traefik / gateway
*/}}
{{- $ := index . 0 }}
{{- $type := index . 1 | trim }}
{{- $serviceKey := "" }}
{{- if gt (len .) 2 }}
  {{- $serviceKey = index . 2 | trim }}
{{- end }}
{{- $issuer := "letsencrypt-gateway" }}
{{- if eq $type "nginx" }}
  {{- $issuer = "letsencrypt-prod" }}
{{- end }}
{{- with $.Values.xIngress }}{{- with .issuer }}{{- $issuer = . }}{{- end }}{{- end }}
{{- if $serviceKey }}
  {{- with (index $.Values $serviceKey).ingress }}{{- with .issuer }}{{- $issuer = . }}{{- end }}{{- end }}
{{- end }}
{{- $issuer -}}
{{- end -}}



{{- define "ingress.flag" -}}
{{- /*
  USAGE:
    include "ingress.flag" (list . [service-name-in-values.yaml] [option-name] [default-bool])
    RETURNS: "true" or "" for a boolean ingress option: entry `ingress.<option>` wins over
             global `xIngress.<option>`, else the default (presence-checked, so false overrides)
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- $option := index . 2 | trim }}
{{- $flag := index . 3 }}
{{- $values := index $.Values $serviceKey }}
{{- with $.Values.xIngress }}{{- if hasKey . $option }}{{- $flag = index . $option }}{{- end }}{{- end }}
{{- with $values.ingress }}{{- if hasKey . $option }}{{- $flag = index . $option }}{{- end }}{{- end }}
{{- if $flag }}true{{- end -}}
{{- end -}}



{{- define "ingress.certificate" -}}
{{- /*
  USAGE:
    include "ingress.certificate" (list . [service-name-in-values.yaml])
    RETURNS: "true" when the gateway router issues its own certificate for the host,
             "" when the cluster's shared gateway already covers it
             (e.g. single-label *.dyn.cloud.e-infra.cz on kuba)
             entry `ingress.certificate` wins over global `xIngress.certificate`, default true;
             other router types ignore it
*/}}
{{- include "ingress.flag" (list (index . 0) (index . 1) "certificate" true) -}}
{{- end -}}



{{- define "ingress.domain" -}}
{{- /*
  USAGE:
    include "ingress.domain" (list . [domainname]) | fromYaml
    RETURNS: settings of the domain from `xIngress.domains.<domainname>` with resolved
             `release` (release that renders the per-domain resources: the owner context's release,
             else the current one) and `owned` ("true" when this release renders them)
*/}}
{{- $ := index . 0 }}
{{- $domain := index . 1 | trim }}
{{- $spec := dict }}
{{- with ($.Values.xIngress | default dict).domains }}
  {{- with index . $domain }}{{- $spec = deepCopy . }}{{- end }}
{{- end }}
{{- $release := $.Release.Name }}
{{- with $spec.owner }}
  {{- $release = index $.Values.xDeployment . }}
  {{- if not $release }}
    {{- fail (printf "['ingress.domain'] xIngress.domains.%s.owner '%s' is not a context of xDeployment!" $domain .) }}
  {{- end }}
{{- end }}
{{- $_ := set $spec "release" $release }}
{{- $_ := set $spec "owned" (eq $release $.Release.Name) }}
{{- toYaml $spec -}}
{{- end -}}



{{- define "ingress.domainName" -}}
{{- /*
  USAGE:
    include "ingress.domainName" (list . [domainname])
    RETURNS: base name for per-domain traefik / gateway resources
             (Certificate + TLS secret, Gateway, redirect route, dns anchor): <release>-<domain with . -> ->
             where release is the domain owner's (xIngress.domains.<domain>.owner), else the current one;
             truncated to 59 chars so the longest suffix on a Service (-dns) stays within 63
*/}}
{{- $ := index . 0 }}
{{- $domain := index . 1 | trim }}
{{- $release := (include "ingress.domain" (list $ $domain) | fromYaml).release }}
{{- printf "%s-%s" $release ($domain | replace "." "-") | trunc 59 | trimSuffix "-" -}}
{{- end -}}



{{- define "env.secret" -}}
{{- /* 
  USAGE:
    include "env.secret" (list . [serviceName] [key]) 
  RETURNS: yaml structure that defines secret location for env
    valueFrom:
      secretKeyRef:
        name: <namespaced-name>
        key: <key>
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- /*
Getting namespace checks args validity
*/ -}}
{{- $serviceNamespace := include "namespace.resolve" (list $ "env.secret" $serviceKey) }}
{{- $key := index . 2 -}}
valueFrom:
  secretKeyRef:
    name: {{ $serviceNamespace }}-secret
    key: {{ $key }}
{{- end -}}




{{- define "env.rawSecret" -}}
{{- /* 
  USAGE:
    include "env.rawSecret" (list . [name] [key]) 
  RETURNS: yaml structure that defines secret location for env
    valueFrom:
      secretKeyRef:
        name: <name>
        key: <key>
*/}}
{{- $name := index . 1 }}
{{- $key := index . 2 -}}
valueFrom:
  secretKeyRef:
    name: {{ $name }}
    key: {{ $key }}
{{- end -}}





{{- define "env.postgress.secret" -}}
{{- /* 
  USAGE:
    include "env.postgress.secret" (list . [service-name]) 
  RETURNS: yaml structure that defines secret location for env
    valueFrom:
      secretKeyRef:
        name: correct name
        key: password
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- /*
Getting namespace checks args validity
*/}}
{{- $serviceNamespace := include "namespace.resolve" (list $ "env.postgress.secret" $serviceKey) }}
{{- $values := index $.Values $serviceKey -}}
valueFrom:
  secretKeyRef:
    name: {{ $serviceNamespace }}-postgres-app
    key: password
{{- end -}}




{{- define "env.postgress.host" -}}
{{- /* 
  USAGE:
    include "env.postgress.host" (list . [service-name]) 
  RETURNS: yaml structure that defines hostname for env
    value: <correct hostname>
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- /*
Getting namespace checks args validity
*/}}
{{- $serviceNamespace := include "namespace.resolve" (list $ "env.postgress.host" $serviceKey) }}
{{- $values := index $.Values $serviceKey -}}
value: {{ $serviceNamespace }}-postgres-rw
{{- end -}}




{{- define "env.globals" -}}
{{- /* 
  USAGE:
    include "env.globals" (list . [context] [name]) 
  RETURNS:
    value of the global value from the given context, e.g. "env.release" (list . Release Namespace) gives
    value: <Release.Namespace value>
*/}}
{{- $ := index . 0 }}
{{- $ctxName := index . 1 | trim }}
{{- $ctx := index $ $ctxName -}}
{{- if not (kindIs "map" $ctx) }}
  {{- fail (printf "['env.globals'] invalid Context argument '%s' - is .%s reference valid?" $ctxName $ctxName) }}
{{- end -}}

{{- $varName := index . 2 | trim }}
{{- $var := index $ctx $varName -}}
value: {{ $var }}
{{- end -}}




{{- define "volumes.pvc.claimName" -}}
{{- /* 
  USAGE:
    include "volumes.pvc.claimName" (list . [volume-name]) 
  RETURNS: string, resolves correct pvc claimName
    <correct claim name>
*/}}
{{- $ := index . 0 }}
{{- $volumeKey := index . 1 | trim }}
{{- /*
Getting namespace checks args validity
*/}}
{{- $values := index $.Values $volumeKey }}
{{- if and $values.specs (eq $values.kind "pvc") $values.specs.existingClaim }}
  {{- $values.specs.existingClaim }}
{{- else }}
  {{- $serviceNamespace := include "namespace.resolve" (list $ "volumes.pvc.claimName" $volumeKey) }}
  {{- $serviceNamespace }}
{{- end }}
{{- end -}}





{{- define "namespace.resolve" -}}
{{- /* 
  USAGE:
    include "namespace.resolve" (list . [caller-id-for-debug] [service-name]) 
  RETURNS:
    correct deployment namespace string for the given service
*/}}
{{- $ := index . 0 }}
{{- $caller := index . 1 | trim }}
{{- $serviceKey := index . 2 | trim }}
{{- $values := index $.Values $serviceKey }}
{{- if not $values }}
  {{- fail (printf "[%s] Invalid entity '%s' - is it specified in values.yaml file as a top-level entity?" $caller $serviceKey) }}
{{- end }}
{{- $kind := index $values "kind" }}

{{- $allowedKinds := $.Values.xValidKinds }}
{{- if not (has $kind $allowedKinds) }}
  {{- fail (printf "[%s] Invalid entity '%s' [kind:=%s] - it must specify 'kind: <one of %s>' property!" $caller $serviceKey $kind $allowedKinds) }}
{{- end }}

{{- $r := false }}
{{- $context := index $values "context" | trim }}
{{- $deploymentName := index $.Values.xDeployment $context }}
{{- if not $deploymentName }}
  {{- fail (printf "Namespace resolver: service %s invalid context: '%s'!" $serviceKey $context) }}
{{- end -}}
{{- if not $values.name }}
  {{- fail (printf "Namespace resolver: service %s missing 'name' property!" $serviceKey) }}
{{- end -}}
{{- if hasKey $values "exactName" }}
  {{- printf "%s" $values.name }}
{{- else }}
  {{- printf "%s-%s" $deploymentName $values.name }}
{{- end -}}
{{- end -}}



{{- define "namespace.validNamespaceKind" -}}
{{- /* 
  USAGE:
    include "namespace.validNamespaceKind" (list . [caller] [service-name]) 
  RETURNS:
    correct deployment namespaced kind for the given service name or empty string
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- $values := index $.Values $serviceKey }}

{{- $kind := "" }}
{{- if and (kindIs "map" $values) }}
  {{- $contextType := index $values "context" }}
  {{- if kindIs "string" $contextType }} 
    {{- $targetContext := index $.Values.xDeployment $contextType }}
    {{- $allowed := eq $.Release.Name $targetContext }}
    {{- $readKind := index $values "kind" }}
    {{- if and $allowed $readKind (kindIs "string" $readKind) }}
      {{- $kind = $readKind }}
    {{- end }}

  {{- end }}
{{- end }}
{{- $kind -}}
{{- end -}}




{{- define "utils.mapKeys" -}}
{{- /* 
  USAGE:
    include "utils.mapKeys" [map]
  RETURNS:
    serialized array of keys or empty list if not valid map
*/}}
{{- $r := list }}
{{- if kindIs "map" . }}
  {{- range $key, $val := . }}
    {{- $r = append $r $key }}
  {{- end }}
{{- end }}
{{- $r }}
{{- end -}}




{{- define "env.namedPort" -}}
{{- /* 
  USAGE:
    include "env.namedPort" (list . [service] [portName] [portType])
  RETURNS: yaml structure that resolves correct port for env
    - value: <resolved value>
*/ -}}
value: {{ include "utils.namedPort" . | quote }}
{{- end -}}




{{- define "utils.httpPort" -}}
{{- /* 
  USAGE:
    include "utils.httpPort" (list . [service] [portType])
    where portType="targetPort" or "port" (comes from service definition)
  RETURNS: port meant for http usage
*/}}
{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- $portType := index . 2 | trim }}
{{- include "utils.namedPort" (list $ $serviceKey "http" $portType) }}
{{- end -}}





{{- define "utils.namedPort" -}}
{{- /* 
  USAGE:
    include "utils.namedPort" (list . [service] [portName] [portType])
    where portType="pod" or "service" are either the pod or the service port respectively
  RETURNS: port of the given name
*/}}

{{- $ := index . 0 }}
{{- $serviceKey := index . 1 | trim }}
{{- $portName := index . 2 | trim }}
{{- $portType := index . 3 | trim }}
{{- $context := index $.Values $serviceKey }}

{{- $value := "" -}}

{{- if and (hasKey $context "port") (hasKey $context "pod") (hasKey $context.pod "targetPort")}}

  {{- if eq $portType "pod" -}}
    {{- $value = $context.pod.targetPort -}}
  {{- else if eq $portType "service" -}}
    {{- $value = $context.port -}}
  {{- else }}
    {{- fail (printf "Invalid port type %s for service %s!" $portType $serviceKey) }}
  {{- end -}}

{{- else if (hasKey $context "ports") -}}

{{- range $key, $val := $context.ports }}
  {{- if eq $key $portName -}}
    {{- if eq $portType "pod" -}}
      {{- $value = $val.targetPort -}}
    {{- else if eq $portType "service" -}}
      {{- $value = $val.port -}}
    {{- else }}
      {{- fail (printf "Invalid type %s for named port '%s' of service %s!" $portName $portType $serviceKey) }}
    {{- end -}}
  {{- end }}
{{- end }}

{{- end }}

{{- if not $value }}
  {{- fail (printf "Attempt to deduce port for HTTP on an invalid service %s! Does the service define [X].pod.targetPort or [X].ports element with name 'http'? Found: '%s'" $serviceKey $value) }}
{{- end }}
{{- $value }}
{{- end -}}



{{- define "internal.isInteger" -}}
{{- $re := `^[0-9]+$` -}}
  {{- if regexMatch $re (printf "%v" .) -}}
  true
  {{- else -}}
  false
  {{- end -}}
{{- end -}}