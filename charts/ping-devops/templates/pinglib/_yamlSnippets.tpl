
{{/**********************************************************************
   ** metadata.labels snippet
   **********************************************************************/}}
{{- define "pinglib.metadata.labels" -}}
{{- $top := index . 0 -}}
{{- $v := index . 1 -}}
labels:
  {{- include "pinglib.selector.labels" . | nindent 2 }}
  helm.sh/chart: {{ include "pinglib.chart" . }}
  app.kubernetes.io/managed-by: {{ $top.Release.Service }}
  {{- if $v.labels }}
    {{- toYaml $v.labels | nindent 2 }}
  {{- end }}
{{- end -}}

{{/**********************************************************************
   ** selector.label snippet
   **********************************************************************/}}
{{- define "pinglib.selector.labels" -}}
{{- $top := index . 0 -}}
{{- $v := index . 1 -}}
app.kubernetes.io/name: {{ include "pinglib.name" . }}
app.kubernetes.io/instance: {{ $top.Release.Name }}
{{- end -}}

{{/**********************************************************************
   ** metadata.annotations snippet
   **********************************************************************/}}
{{- define "pinglib.metadata.annotations" -}}
{{- $top := index . 0 -}}
{{- $v := index . 1 -}}
  {{- if $v.annotations }}
annotations:
  {{- toYaml $v.annotations | nindent 2 }}
  {{ end }}
{{- end -}}

{{/**********************************************************************
   ** gen-cert - Generate certificates
   **********************************************************************/}}
{{- define "pinglib.gen-cert" -}}
{{- $top := index . 0 -}}
{{- $v := index . 1 -}}
{{- $subjectCN := include "pinglib.addreleasename" (append . $v.name) -}}
{{- $alt := dict "ips" (list) "names" (list $subjectCN ) -}}
{{- if $v.ingress.enabled }}
  {{- range $v.ingress.hosts }}
    {{- $noop := concat $alt.names (list (include "pinglib.ingress.hostname" (list $top $v .host))) | set $alt "names" }}
  {{- end }}
{{- end }}
{{- if $v.gateway.enabled }}
  {{- range (default (list) $v.gateway.hosts) }}
    {{- $noop := concat $alt.names (list (include "pinglib.gateway.hostname" (list $top $v .host))) | set $alt "names" }}
  {{- end }}
{{- end }}
{{- if $v.privateCert.additionalIPs }}
    {{- $noop := set $alt "ips" $v.privateCert.additionalIPs  }}
{{- end }}
{{- if $v.privateCert.additionalHosts }}
    {{- $noop := concat $alt.names $v.privateCert.additionalHosts | set $alt "names" }}
{{- end }}
{{- $cert := genSelfSignedCert $subjectCN $alt.ips $alt.names 365 -}}
tls.crt: {{ $cert.Cert | b64enc }}
tls.key: {{ $cert.Key | b64enc }}
{{- end -}}

{{/**********************************************************************
   ** gen-master-password - Generate Password
   **********************************************************************/}}
{{- define "pinglib.gen-master-password" -}}
  {{ with .Values.global.masterPassword }}
    {{- if .enabled }}
      {{- $strength := default "long" .strength }}
      {{- $name := default $.Release.Name .name }}
      {{- $site := default $.Chart.Name .site }}
      {{- $secret := default $.Release.Namespace .secret }}
      {{- derivePassword 1 $strength $secret $name $site }}
    {{- end }}
  {{- end }}
{{- end -}}

{{/**********************************************************************
   ** admin-password.source - Classify which mechanism provides
   ** PING_IDENTITY_PASSWORD. One of:
   **
   **   "envs"    - user supplied it via product/global envs (or their own
   **               env/envFrom); chart emits nothing
   **   "master"  - legacy masterPassword ConfigMap path (deprecated; wins
   **               over 'secret' so existing users are unaffected)
   **   "secret"  - chart-managed Secret (adminPassword.enabled, not vault)
   **   ""        - nothing emitted
   **
   ** Pure function of values - safe to call any number of times.
   ** Argument: $top (root context).
   **********************************************************************/}}
{{- define "pinglib.admin-password.source" -}}
  {{- $top := index . 0 -}}
  {{- if and $top.Values.global.adminPassword.enabled $top.Values.global.adminPassword.override $top.Values.global.vault.enabled -}}
    {{- fail "global.adminPassword.override is set but global.vault.enabled=true suppresses the generated Secret entirely - the override would be silently ignored. Supply the password through vault, or disable vault (or scope it per-product) to use the override." -}}
  {{- end -}}
  {{- $hasExplicit := false -}}
  {{- if hasKey $top.Values.global.envs "PING_IDENTITY_PASSWORD" -}}
    {{- $hasExplicit = true -}}
  {{- end -}}
  {{- range $prodName, $prodValues := $top.Values -}}
    {{- if and (kindIs "map" $prodValues) $prodValues.enabled -}}
      {{- if and (hasKey $prodValues "envs") (hasKey $prodValues.envs "PING_IDENTITY_PASSWORD") -}}
        {{- $hasExplicit = true -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- if $hasExplicit -}}
    {{- "envs" -}}
  {{- else if $top.Values.global.masterPassword.enabled -}}
    {{- "master" -}}
  {{- else if and $top.Values.global.adminPassword.enabled (not $top.Values.global.vault.enabled) -}}
    {{- "secret" -}}
  {{- end -}}
{{- end -}}

{{/**********************************************************************
   ** admin-password.secretname - Name of the chart-managed admin password
   ** Secret. Argument: (list $top $v).
   **********************************************************************/}}
{{- define "pinglib.admin-password.secretname" -}}
  {{- $top := index . 0 -}}
  {{- $v := index . 1 -}}
  {{- $name := default "admin-password" $top.Values.global.adminPassword.secretName -}}
  {{- include "pinglib.addreleasename" (list $top $v $name) -}}
{{- end -}}

{{/**********************************************************************
   ** admin-password.value - Resolve the password value for the chart-managed
   ** Secret. Precedence: explicit override > existing Secret (lookup, reused
   ** verbatim) > generated random.
   **
   ** SINGLE-CONSUMER CONTRACT: call this from
   ** templates/global/admin-password-secret.yaml ONLY. Each randAlphaNum
   ** call yields a different value; multiple callers in one render would
   ** disagree. All other consumers must use "admin-password.source" (which
   ** is pure) or a secretRef on the Secret itself.
   **
   ** Argument: $top (root context).
   **********************************************************************/}}
{{- define "pinglib.admin-password.value" -}}
  {{- $top := index . 0 -}}
  {{- if ne (include "pinglib.admin-password.source" (list $top)) "secret" -}}
    {{- fail "pinglib.admin-password.value must not be called unless the admin-password source is 'secret'" -}}
  {{- end -}}
  {{- $override := $top.Values.global.adminPassword.override -}}
  {{- if $override -}}
    {{- if lt (len $override) 8 -}}
      {{- fail "global.adminPassword.override must be at least 8 characters" -}}
    {{- end -}}
    {{- $override -}}
  {{- else -}}
    {{- $v := deepCopy $top.Values.global -}}
    {{- $secretName := include "pinglib.admin-password.secretname" (list $top $v) -}}
    {{- $existing := lookup "v1" "Secret" $top.Release.Namespace $secretName -}}
    {{- if and $existing (hasKey $existing.data "PING_IDENTITY_PASSWORD") -}}
      {{- index $existing.data "PING_IDENTITY_PASSWORD" | b64dec -}}
    {{- else -}}
      {{- $length := int $top.Values.global.adminPassword.length -}}
      {{- if lt $length 8 -}}
        {{- fail "global.adminPassword.length must be at least 8" -}}
      {{- end -}}
      {{- randAlphaNum $length -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

{{/**********************************************************************
   ** decision-point-shared-secret.source - Classify which mechanism
   ** provides DECISION_POINT_SHARED_SECRET for the PAZ / PAP pair. One of:
   **
   **   "envs"    - user supplied it via product/global envs (or their own
   **               env/envFrom); chart emits nothing
   **   "secret"  - chart-managed Secret (decisionPointSharedSecret.enabled,
   **               not vault)
   **   ""        - nothing emitted
   **
   ** Pure function of values - safe to call any number of times.
   ** Argument: $top (root context).
   **********************************************************************/}}
{{- define "pinglib.decision-point-shared-secret.source" -}}
  {{- $top := index . 0 -}}
  {{- if and $top.Values.global.decisionPointSharedSecret.enabled $top.Values.global.decisionPointSharedSecret.override $top.Values.global.vault.enabled -}}
    {{- fail "global.decisionPointSharedSecret.override is set but global.vault.enabled=true suppresses the generated Secret entirely - the override would be silently ignored. Supply the shared secret through vault, or disable vault (or scope it per-product) to use the override." -}}
  {{- end -}}
  {{- $hasExplicit := false -}}
  {{- if hasKey $top.Values.global.envs "DECISION_POINT_SHARED_SECRET" -}}
    {{- $hasExplicit = true -}}
  {{- end -}}
  {{- range tuple "pingauthorize" "pingauthorizepap" -}}
    {{- $prodValues := index $top.Values . -}}
    {{- if and (kindIs "map" $prodValues) $prodValues.enabled -}}
      {{- if and (hasKey $prodValues "envs") (hasKey $prodValues.envs "DECISION_POINT_SHARED_SECRET") -}}
        {{- $hasExplicit = true -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- if $hasExplicit -}}
    {{- "envs" -}}
  {{- else if and $top.Values.global.decisionPointSharedSecret.enabled (not $top.Values.global.vault.enabled) -}}
    {{- "secret" -}}
  {{- end -}}
{{- end -}}

{{/**********************************************************************
   ** decision-point-shared-secret.secretname - Name of the chart-managed
   ** decision-point shared secret. Argument: (list $top $v).
   **********************************************************************/}}
{{- define "pinglib.decision-point-shared-secret.secretname" -}}
  {{- $top := index . 0 -}}
  {{- $v := index . 1 -}}
  {{- $name := default "decision-point-shared-secret" $top.Values.global.decisionPointSharedSecret.secretName -}}
  {{- include "pinglib.addreleasename" (list $top $v $name) -}}
{{- end -}}

{{/**********************************************************************
   ** decision-point-shared-secret.value - Resolve the value for the
   ** chart-managed decision-point shared secret. Precedence: explicit
   ** override > existing Secret (lookup, reused verbatim) > generated
   ** random.
   **
   ** SINGLE-CONSUMER CONTRACT: call this from
   ** templates/global/decision-point-shared-secret.yaml ONLY. Each
   ** randAlphaNum call yields a different value; multiple callers in one
   ** render would disagree (breaking the PAZ/PAP match). All other
   ** consumers must use "decision-point-shared-secret.source" (which is
   ** pure) or a secretRef on the Secret itself.
   **
   ** Argument: $top (root context).
   **********************************************************************/}}
{{- define "pinglib.decision-point-shared-secret.value" -}}
  {{- $top := index . 0 -}}
  {{- if ne (include "pinglib.decision-point-shared-secret.source" (list $top)) "secret" -}}
    {{- fail "pinglib.decision-point-shared-secret.value must not be called unless the decision-point-shared-secret source is 'secret'" -}}
  {{- end -}}
  {{- $override := $top.Values.global.decisionPointSharedSecret.override -}}
  {{- if $override -}}
    {{- $override -}}
  {{- else -}}
    {{- $v := deepCopy $top.Values.global -}}
    {{- $secretName := include "pinglib.decision-point-shared-secret.secretname" (list $top $v) -}}
    {{- $existing := lookup "v1" "Secret" $top.Release.Namespace $secretName -}}
    {{- if and $existing (hasKey $existing.data "DECISION_POINT_SHARED_SECRET") -}}
      {{- index $existing.data "DECISION_POINT_SHARED_SECRET" | b64dec -}}
    {{- else -}}
      {{- $length := int $top.Values.global.decisionPointSharedSecret.length -}}
      {{- if lt $length 8 -}}
        {{- fail "global.decisionPointSharedSecret.length must be at least 8" -}}
      {{- end -}}
      {{- randAlphaNum $length -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

