{{/*
Resolve the effective gateway for a route, merging route-level overrides with chart defaults.
*/}}
{{- define "gateway-routes.route.gateway" -}}
{{- tpl (merge (default dict .route.gateway) .root.Values.defaults.gateway | toYaml) .root -}}
{{- end }}

{{/*
Resolve the effective parentRefs for a route: its own parentRefs, or defaults.parentRefs unless the
route sets gateway.sectionName or listenerSet.name. An empty result means the route uses those instead.
Returns a dict with a "parentRefs" list.
*/}}
{{- define "gateway-routes.route.parentRefs" -}}
{{- $route := .route -}}
{{- $legacy := or (default dict $route.gateway).sectionName (default dict $route.listenerSet).name -}}
{{- if and $route.parentRefs $legacy -}}
{{- fail (printf "routes.%s: parentRefs cannot be combined with gateway.sectionName or listenerSet.name" .name) -}}
{{- end -}}
{{- if and .root.Values.defaults.parentRefs (default dict .root.Values.defaults.gateway).sectionName -}}
{{- fail "defaults: parentRefs cannot be combined with gateway.sectionName" -}}
{{- end -}}
{{- $parentRefs := list -}}
{{- if hasKey $route "parentRefs" -}}
{{- $parentRefs = $route.parentRefs | default list -}}
{{- else if not $legacy -}}
{{- $parentRefs = (tpl (toYaml (dict "parentRefs" (.root.Values.defaults.parentRefs | default list))) .root | fromYaml).parentRefs -}}
{{- end -}}
{{- range $parentRefs -}}
{{- /* A Gateway parentRef without sectionName or port also attaches to the Gateway's HTTP listener on port 80. */ -}}
{{- if and (eq (.kind | default "Gateway") "Gateway") (not .sectionName) (not .port) -}}
{{- fail (printf "routes.%s: parentRef %q needs sectionName or port, otherwise the route also attaches to the Gateway's HTTP listener" $.name .name) -}}
{{- end -}}
{{- end -}}
{{- toYaml (dict "parentRefs" $parentRefs) -}}
{{- end }}

{{/*
Resolve the listener config for a given hostname index.
Uses listeners[index] if it exists, falls back to listeners[0] as a template.
Returns empty if no explicit listeners are defined.
*/}}
{{- define "gateway-routes.route.listenerTemplate" -}}
{{- $listeners := .listeners | default list -}}
{{- if gt (len $listeners) 0 -}}
{{- index $listeners (min .index (sub (len $listeners) 1)) | toYaml -}}
{{- end -}}
{{- end }}

{{/*
Returns "true" if any listener in the route needs cert-manager to manage its TLS certificate.
Used to determine whether to add the cert-manager.io/cluster-issuer annotation.
*/}}
{{- define "gateway-routes.route.hasCertManagerTLS" -}}
{{- $listeners := .route.listeners | default list -}}
{{- range $i := until (len ((default dict .route.httpRoute).hostnames | default list)) -}}
{{- $l := (include "gateway-routes.route.listenerTemplate" (dict "listeners" $listeners "index" $i) | fromYaml | default dict) -}}
{{- if and (has ($l.protocol | default "HTTPS") (list "HTTPS" "TLS")) (not (default dict $l.tls).certificateRef) -}}
{{- "true" -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Renders a single ListenerSet listener entry for a given hostname and index.
Pass passthrough=true to render a TLS Passthrough listener (for TLSRoute).
Usage: include "gateway-routes.route.listener" (dict "listeners" $listeners "index" $i "hostname" $hostname "namespace" $namespace "passthrough" false)
*/}}
{{- define "gateway-routes.route.listener" -}}
{{- $l := (include "gateway-routes.route.listenerTemplate" (dict "listeners" .listeners "index" .index) | fromYaml | default dict) -}}
{{- $passthrough := .passthrough | default false -}}
{{- $protocol := $l.protocol | default (ternary "TLS" "HTTPS" $passthrough) -}}
{{- $isTLS := has $protocol (list "HTTPS" "TLS") -}}
{{- $tlsCfg := default dict $l.tls -}}
{{- $mode := $tlsCfg.mode | default (ternary "Passthrough" "Terminate" $passthrough) -}}
{{- $isPassthrough := eq $mode "Passthrough" -}}
{{- $baseName := ternary "tls" (ternary "https" "http" $isTLS) $isPassthrough -}}
{{- $name := ternary (printf "%s-%d" $baseName .index) $baseName (gt .index 0) -}}
{{- if and $l.name (lt .index (len .listeners)) -}}{{- $name = $l.name -}}{{- end -}}
- name: {{ $name | quote }}
  hostname: {{ .hostname | quote }}
  protocol: {{ $protocol | quote }}
  port: {{ $l.port | default (ternary 443 80 $isTLS) }}
  allowedRoutes:
    namespaces:
      from: Same
  {{- if $isTLS }}
  tls:
    mode: {{ $mode | quote }}
    {{- if not $isPassthrough }}
    certificateRefs:
      {{- if $tlsCfg.certificateRef }}
      - group: ''
        name: {{ $tlsCfg.certificateRef.name | quote }}
        kind: Secret
        namespace: {{ $tlsCfg.certificateRef.namespace | quote }}
      {{- else }}
      - group: ''
        name: {{ .hostname | quote }}
        kind: Secret
        namespace: {{ .namespace | quote }}
      {{- end }}
    {{- end }}
  {{- end }}
{{- end }}

{{/*
Render common metadata for a route resource.
*/}}
{{- define "gateway-routes.route.metadata" -}}
{{- include "gateway-routes.metadata" (dict "root" .root "metadata" (default dict .route.metadata) "name" .name "extraAnnotations" .extraAnnotations) -}}
{{- end }}

{{- define "gateway-routes.labels" -}}
app.kubernetes.io/managed-by: "Helm"
app.kubernetes.io/instance: {{ .Release.Name | quote }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | quote }}
{{- end }}

{{- define "gateway-routes.metadata" -}}
{{- $metadata := deepCopy (default dict .metadata) -}}
{{- if and .name (not (hasKey $metadata "name")) -}}
{{- $_ := set $metadata "name" .name -}}
{{- end -}}
{{- $namespace := .namespace | default .root.Release.Namespace -}}
{{- if and $namespace (not (hasKey $metadata "namespace")) -}}
{{- $_ := set $metadata "namespace" $namespace -}}
{{- end -}}
{{- $_ := set $metadata "labels" (merge (default dict $metadata.labels) (include "gateway-routes.labels" .root | fromYaml)) -}}
{{- $annotations := merge (default dict .extraAnnotations) (default dict $metadata.annotations) -}}
{{- if $annotations -}}
{{- $_ := set $metadata "annotations" $annotations -}}
{{- end -}}
{{- toYaml $metadata -}}
{{- end }}
