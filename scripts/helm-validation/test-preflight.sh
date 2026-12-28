#!/usr/bin/env bash
# The preflight hook Job: when it renders, the URLs it checks, and that it needs
# nothing the chart has not created yet.
#
# Usage: scripts/helm-validation/test-preflight.sh [chart-dir]
set -euo pipefail

CHART="${1:-.}"
JOB='select(.kind == "Job" and .metadata.name == "datafy-preflight")'
POD='.spec.template.spec'
status=0

render() {
  helm template datafy-agent "$CHART" \
    --set-string agent.token=1 --set-string agent.image.tag=1 \
    --set disableValidation=true "$@"
}

# expect <name> <manifests> <yq expression on the Job> <expected value>
expect() {
  local name="$1" got
  got=$(yq -r "$JOB | $3" <<<"$2" | grep -v '^---$' || true)
  if [[ "$got" == "$4" ]]; then
    echo "[$name] ok"
  else
    echo "[$name] expected '$4', got '$got'" >&2
    status=1
  fi
}

args="$POD.containers[0].args | join(\" \")"

default=$(render)
expect urls "$default" "$args" \
  "preflight https://iac.datafy.io https://dso.datafy.io https://agent.datafy.io"
expect hook "$default" '.metadata.annotations["helm.sh/hook"]' "pre-install,pre-upgrade"
expect hook-delete-policy "$default" '.metadata.annotations["helm.sh/hook-delete-policy"]' \
  "before-hook-creation,hook-succeeded"
expect not-kept "$default" '.metadata.annotations["helm.sh/resource-policy"] // "none"' "none"
expect one-try "$default" '.spec.backoffLimit' "0"
# On upgrade the installed release's fail-closed webhook is live, possibly with a broken
# controller. This label is the one that charts of every version skip.
expect skips-webhook "$default" '.spec.template.metadata.labels["app.kubernetes.io/name"]' "datafy-agent"
expect no-kube-token "$default" "$POD.automountServiceAccountToken" "false"
expect no-service-account "$default" "$POD.serviceAccountName // \"none\"" "none"
expect no-datafy-token "$default" \
  "$POD.containers[0].env[]? | select(.name == \"DATAFY_TOKEN\") | .name" ""

expect urls-ws "$(render --set agent.dsoUrl=ws://dso.local)" "$args" \
  "preflight http://iac.local http://dso.local http://agent.local"
# chart-testing passes --set values with their shell quotes still on.
expect urls-quoted "$(render --set "agent.dsoUrl='wss://dso-stg.datafy.io'")" "$args" \
  "preflight https://iac-stg.datafy.io https://dso-stg.datafy.io https://agent-stg.datafy.io"
# AutoScaler downloads its kernel driver from the agent host, with or without the upgrade
# check. Sensor never uses that host.
expect no-upgrade-check "$(render --set agent.skipUpgradeMatrixCheck=true)" "$args" \
  "preflight https://iac.datafy.io https://dso.datafy.io https://agent.datafy.io"
expect sensor-hosts "$(render --set agent.mode=Sensor --set extendedInstallOnSensor=true)" "$args" \
  "preflight https://iac.datafy.io https://dso.datafy.io"
# An injected mesh proxy would outlive the check and keep the Job from completing.
expect no-istio "$default" '.spec.template.metadata.labels["sidecar.istio.io/inject"]' "false"
expect no-linkerd "$default" '.spec.template.metadata.annotations["linkerd.io/inject"]' "disabled"
expect proxy "$(render --set proxy.httpsProxy=http://p:3128)" \
  "$POD.containers[0].env[] | select(.name == \"HTTPS_PROXY\") | .value" "http://p:3128"
# `helm upgrade --reuse-values` from a chart without this value leaves it unset.
expect reuse-values "$(render --set preflight=null)" '.metadata.name' "datafy-preflight"
expect disabled "$(render --set preflight.enabled=false)" '.metadata.name' ""
expect sensor "$(render --set agent.mode=Sensor)" '.metadata.name' ""
expect sensor-extended \
  "$(render --set agent.mode=Sensor --set extendedInstallOnSensor=true)" \
  '.metadata.name' "datafy-preflight"

exit $status
