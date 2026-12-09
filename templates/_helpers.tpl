{{/*
Agent image tag: appVersion segment before first "_"; override with agent.image.tag.
*/}}
{{- define "datafy-agent.agentImageTag" -}}
{{- default (split "_" .Chart.AppVersion)._0 .Values.agent.image.tag -}}
{{- end -}}

{{/*
EBS CSI proxy image tag: appVersion segment after first "_"; override with ebsCsiProxy.image.tag.
*/}}
{{- define "datafy-agent.ebsCsiProxyImageTag" -}}
{{- default (split "_" .Chart.AppVersion)._1 .Values.ebsCsiProxy.image.tag -}}
{{- end -}}

{{/*
Monitor image tag: same default as sidecar (second appVersion segment); override with monitor.image.tag.
*/}}
{{- define "datafy-agent.monitorImageTag" -}}
{{- default (split "_" .Chart.AppVersion)._1 .Values.monitor.image.tag -}}
{{- end -}}

{{/*
Controller image tag: same default as sidecar (second appVersion segment); override with controller.image.tag.
*/}}
{{- define "datafy-agent.controllerImageTag" -}}
{{- default (split "_" .Chart.AppVersion)._1 .Values.controller.image.tag -}}
{{- end -}}

{{/*
Normalized agent mode
*/}}
{{- define "datafy-agent.agentModeNormalized" -}}
    {{- .Values.agent.mode | lower | trim -}}
{{- end -}}

{{/*
Node affinity for the agent DaemonSet.
The chart enforces non-overridable node-affinity rules:
  - never schedule on denied compute types: fargate, auto, hybrid (all modes)
These required matchExpressions are ANDed into the affinity. A customer-supplied
agent.affinity is merged on top (it can only further restrict): its pod (anti-)
affinity is preserved, and the enforced expressions are injected into every
nodeSelectorTerm. Note nodeSelectorTerms are ORed by Kubernetes, so injecting
into each term (rather than adding a sibling term) is what preserves the AND.
*/}}
{{- define "datafy-agent.agentAffinity" -}}
{{- $enforced := list (dict "key" "eks.amazonaws.com/compute-type" "operator" "NotIn" "values" (list "fargate" "auto" "hybrid")) -}}
{{- $affinity := deepCopy (default (dict) .Values.agent.affinity) -}}
{{- $nodeAffinity := default (dict) $affinity.nodeAffinity -}}
{{- $required := default (dict) $nodeAffinity.requiredDuringSchedulingIgnoredDuringExecution -}}
{{- $terms := default (list) $required.nodeSelectorTerms -}}
{{- if not $terms -}}
{{- $terms = list (dict "matchExpressions" (list)) -}}
{{- end -}}
{{- $mergedTerms := list -}}
{{- range $term := $terms -}}
{{- $term = set $term "matchExpressions" (concat (default (list) $term.matchExpressions) $enforced) -}}
{{- $mergedTerms = append $mergedTerms $term -}}
{{- end -}}
{{- $required = set $required "nodeSelectorTerms" $mergedTerms -}}
{{- $nodeAffinity = set $nodeAffinity "requiredDuringSchedulingIgnoredDuringExecution" $required -}}
{{- $affinity = set $affinity "nodeAffinity" $nodeAffinity -}}
{{- toYaml $affinity -}}
{{- end -}}

{{/*
Whether extended install resources should be created.
Skip only when mode is sensor and extendedInstallOnSensor is false.
*/}}
{{- define "datafy-agent.extendedInstallEnabled" -}}
{{- $isSensor := eq (include "datafy-agent.agentModeNormalized" .) "sensor" -}}
{{- if and $isSensor (not .Values.extendedInstallOnSensor) -}}
false
{{- else -}}
true
{{- end -}}
{{- end -}}

{{/*
Token mode: how the datafy token is provided.
  static   - inline agent.token; chart creates and owns the datafy-token secret.
  external - agent.externalTokenSecret.{name,key}; chart references an existing secret it does not own.
  irsa     - controller.serviceAccount.roleArn (IRSA); chart creates an empty datafy-token secret the controller populates.
  none     - nothing configured.
*/}}
{{- define "datafy-agent.tokenMode" -}}
{{- $hasStatic := not (empty (trim (default "" .Values.agent.token))) -}}
{{- $hasExternal := or (not (empty (trim (default "" .Values.agent.externalTokenSecret.name)))) (not (empty (trim (default "" .Values.agent.externalTokenSecret.key)))) -}}
{{- $hasRole := not (empty (trim (default "" .Values.controller.serviceAccount.roleArn))) -}}
{{- if $hasStatic -}}
static
{{- else if $hasExternal -}}
external
{{- else if $hasRole -}}
irsa
{{- else -}}
none
{{- end -}}
{{- end -}}

{{/*
Name of the secret holding the datafy token. The external secret name when one is
configured, otherwise the chart-managed "datafy-token".
*/}}
{{- define "datafy-agent.tokenSecretName" -}}
{{- default "datafy-token" .Values.agent.externalTokenSecret.name -}}
{{- end -}}

{{/*
Key within the token secret that holds the token value.
*/}}
{{- define "datafy-agent.tokenSecretKey" -}}
{{- default "token" .Values.agent.externalTokenSecret.key -}}
{{- end -}}

{{/*
Determine ebs csi installed namespace
*/}}
{{- define "datafy-agent.ebsCsiNamespace" -}}
    {{- $driverName := "ebs.csi.aws.com" -}}
    {{- $driverFound := false -}}
    {{- if (.Capabilities.APIVersions.Has "storage.k8s.io/v1") -}}
        {{- $driverFound = not (empty (lookup "storage.k8s.io/v1" "CSIDriver" "" $driverName)) -}}
    {{- else if and (not $driverFound) (.Capabilities.APIVersions.Has "storage.k8s.io/v1beta1") -}}
        {{- $driverFound = not (empty (lookup "storage.k8s.io/v1beta1" "CSIDriver" "" $driverName)) -}}
    {{- end -}}
    {{- $namespace := "" -}}
    {{- if $driverFound }}
        {{- $namespaces := lookup "v1" "Namespace" "" "" -}}
        {{- if $namespaces }}
            {{- range $ns := $namespaces.items }}
                {{- if eq $namespace "" }}
                    {{- $ds := lookup "apps/v1" "DaemonSet" $ns.metadata.name "ebs-csi-node" -}}
                    {{- if $ds }}
                        {{- $namespace = $ns.metadata.name -}}
                    {{- end -}}
                {{- end -}}
            {{- end -}}
        {{- end -}}
    {{- end -}}
    {{- $namespace -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "datafy-agent.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Render proxy env vars (HTTPS_PROXY/NO_PROXY plus lowercase).
*/}}
{{- define "datafy-agent.proxyEnv" -}}
{{- with .Values.proxy -}}
{{- if .httpsProxy }}
- name: HTTPS_PROXY
  value: {{ .httpsProxy | quote }}
- name: https_proxy
  value: {{ .httpsProxy | quote }}
{{- end }}
{{- if .noProxy }}
- name: NO_PROXY
  value: {{ .noProxy | quote }}
- name: no_proxy
  value: {{ .noProxy | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
User-supplied env vars for the agent's core and shell containers: agent.env, a map
of NAME: value, sorted by name. Appended after the chart's own vars; names the chart
already sets should not be reused.
*/}}
{{- define "datafy-agent.agentEnv" -}}
{{- range $name, $value := .Values.agent.env }}
- name: {{ $name }}
  value: {{ $value | toString | quote }}
{{- end }}
{{- end -}}

{{/*
installId identifies this install: the datafy.io/installation-id label on every
resource and DATAFY_INSTALLATION_ID on the controller. The controller only deletes
resources carrying its own ID. A new random ID per render, computed once so all
resources share it.
*/}}
{{- define "datafy-agent.installId" -}}
{{- if not (hasKey .Values "_installId") -}}
{{- $_ := set .Values "_installId" (randAlphaNum 16 | lower) -}}
{{- end -}}
{{- .Values._installId -}}
{{- end -}}

{{/*
Common labels for resource metadata.
*/}}
{{- define "datafy-agent.common.labels.withInstallationId" -}}
{{ include "datafy-agent.common.labels.withoutInstallationId" . }}
datafy.io/installation-id: {{ include "datafy-agent.installId" . | quote }}
{{- end -}}

{{/*
Common labels for pod templates. Excludes installation-id, which changes on every
render and would restart the pods.
*/}}
{{- define "datafy-agent.common.labels.withoutInstallationId" -}}
app.kubernetes.io/part-of: datafy
{{- if ne .Release.Name "kustomize" }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ include "datafy-agent.chart" . }}
{{- end }}
{{- with .Values.extraLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/*
Identity labels of the agent DaemonSet and its pods.
*/}}
{{- define "datafy-agent.agentLabels" -}}
app.kubernetes.io/name: datafy-agent
app.kubernetes.io/version: {{ include "datafy-agent.agentImageTag" . | quote }}
{{- end -}}

{{/*
Identity labels of the controller Deployment and its pods.
*/}}
{{- define "datafy-agent.controllerLabels" -}}
app.kubernetes.io/name: datafy-controller
app.kubernetes.io/version: {{ include "datafy-agent.controllerImageTag" . | quote }}
{{- end -}}
