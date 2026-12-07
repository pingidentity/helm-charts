{{- define "pinglib.workload.tpl" -}}
{{- $top := index . 0 -}}
{{- $v := index . 1 -}}
{{- $statefulSetPersistentVolumesEnabled := and (eq $v.workload.type "StatefulSet") $v.workload.statefulSet.persistentvolume.enabled -}}
{{- $resolvedOutDirVolumeName := "out-dir" -}}
{{- if $statefulSetPersistentVolumesEnabled -}}
  {{- range $volName, $val := $v.workload.statefulSet.persistentvolume.volumes -}}
    {{- if eq $volName "out-dir" -}}
      {{- $resolvedOutDirVolumeName = printf "%s%s" $volName (ternary (printf "-%s" $top.Release.Name) "" (eq "none" $v.addReleaseNameToResource)) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- $existingVolumeNames := dict -}}
{{- range $v.includeVolumes -}}
  {{- $_ := set $existingVolumeNames . true -}}
{{- end -}}
{{- range $volume := $v.volumes -}}
  {{- if $volume.name -}}
    {{- $_ := set $existingVolumeNames $volume.name true -}}
  {{- end -}}
{{- end -}}
{{- if $statefulSetPersistentVolumesEnabled -}}
  {{- range $volName, $val := $v.workload.statefulSet.persistentvolume.volumes -}}
    {{- $_ := set $existingVolumeNames (printf "%s%s" $volName (ternary (printf "-%s" $top.Release.Name) "" (eq "none" $v.addReleaseNameToResource))) true -}}
  {{- end -}}
{{- end -}}
{{- if $v.privateCert.generate -}}
  {{- $_ := set $existingVolumeNames "private-keystore" true -}}
  {{- $_ := set $existingVolumeNames "private-cert" true -}}
{{- end -}}
{{- $spcAutoWire := dict "inject" false -}}
{{- if $v.secretProviderClass.enabled -}}{{- $spcVolName := default (printf "%s-%s-spc" $top.Release.Name $v.name) $v.secretProviderClass.name -}}{{- if not (hasKey $existingVolumeNames $spcVolName) -}}{{- $_ := set $existingVolumeNames $spcVolName true -}}{{- $_ := set $spcAutoWire "inject" true -}}{{- end -}}{{- end -}}
{{- range tuple "secretVolumes" "configMapVolumes" -}}
  {{- $volumeType := . -}}
  {{- range $volumeName, $volumeValue := (index $v $volumeType) -}}
    {{- $_ := set $existingVolumeNames $volumeName true -}}
  {{- end -}}
{{- end -}}
apiVersion: apps/v1
{{/*--------------- Deployment | StatefulSet ---------------*/}}
kind: {{ $v.workload.type }}
metadata:
  {{ include "pinglib.metadata.labels" .  | nindent 2  }}
  {{- if and (eq $v.workload.type "Deployment") $v.workload.deployment.labels }}
    {{ toYaml $v.workload.deployment.labels | nindent 4}}
  {{- end }}
  {{- if and (eq $v.workload.type "StatefulSet") $v.workload.statefulSet.labels }}
    {{ toYaml $v.workload.statefulSet.labels | nindent 4}}
  {{- end }}
  annotations:
  {{- if $v.annotations }}
    {{ toYaml $v.annotations | nindent 4 }}
  {{- end }}
  {{- if and (eq $v.workload.type "Deployment") $v.workload.deployment.annotations }}
    {{ toYaml $v.workload.deployment.annotations | nindent 4 }}
  {{- end }}
  {{- if and (eq $v.workload.type "StatefulSet") $v.workload.statefulSet.annotations }}
    {{ toYaml $v.workload.statefulSet.annotations | nindent 4}}
  {{- end }}
  name: {{ include "pinglib.fullname" . }}
spec:
  {{- if not $v.clustering.autoscaling.enabled }}
  replicas: {{ $v.container.replicaCount }}
  {{- end }}
  selector:
    matchLabels: {{ include "pinglib.selector.labels" . | nindent 6 }}

  {{- if eq $v.workload.type "Deployment" }}
  {{/*--------------------- Deployment ---------------------*/}}
  strategy:
    {{- with $v.workload.deployment.strategy }}
    type: {{ .type}}
    {{- if (eq .type "RollingUpdate") }}
    rollingUpdate: {{ toYaml .rollingUpdate | nindent 6 }}
    {{- end }}
    {{- end }}

  {{- else if eq $v.workload.type "StatefulSet" }}
  {{/*--------------------- StatefulSet ---------------------*/}}
  serviceName: {{ include "pinglib.fullclusterservicename" . }}
  updateStrategy:
    type: RollingUpdate
    rollingUpdate:
      partition: {{ $v.workload.statefulSet.partition }}
  podManagementPolicy: {{ $v.workload.statefulSet.podManagementPolicy }}
  {{- end }}
  {{/*-------------------------------------------------------*/}}

  template:
    metadata:
      {{ include "pinglib.metadata.labels" .  | nindent 6  }}
        {{ include "pinglib.selector.labels" . | nindent 8 }}
        {{- if $v.workload.labels }}
        {{ toYaml $v.workload.labels | nindent 8}}
        {{- end }}
      annotations:
        {{ include "pinglib.annotations.vault" $v.vault | nindent 8 }}
        {{/* When a serviceaccount is being generated (either globally or for this specific workload) prefer that
              account to an account specified in the Vault values. */}}
        {{- if $v.vault.enabled }}
          {{- if include "pinglib.rbac.should-apply-service-account" . }}
        vault.hashicorp.com/serviceAccountName: {{ include "pinglib.rbac.service-account-name" (append . $v.rbac.serviceAccountName) }}
          {{/* Always set a serviceAccountName annotation for this workload yaml if Vault is enabled. */}}
          {{- else }}
            {{- if eq $v.vault.hashicorp.annotations.serviceAccountName "_defaultServiceAccountName_" }}
              {{- fail "When Vault is enabled and you are not generating a ServiceAccount, you must specify a service account for Vault at vault.hashicorp.annotations.serviceAccountName" }}
            {{- end }}
        vault.hashicorp.com/serviceAccountName: {{ include "pinglib.rbac.service-account-name" (append . $v.vault.hashicorp.annotations.serviceAccountName) }}
          {{- end }}
        {{- end }}
        {{ $prodChecksum := (include (print $top.Template.BasePath "/" $v.name "/env-vars.yaml") $top | fromYaml).data | toYaml | sha256sum }}
        {{ $globChecksum := (include (print $top.Template.BasePath "/global/env-vars.yaml") $top | fromYaml).data | toYaml | sha256sum }}
        checksum/config: {{ print $prodChecksum $globChecksum | sha256sum }}
        {{- if $v.workload.annotations }}
        {{- toYaml $v.workload.annotations | nindent 8 }}
        {{- end }}
    spec:
      {{- with $v.dnsConfig }}
      dnsConfig:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $v.dnsPolicy }}
      dnsPolicy: {{ . }}
      {{- end }}
      {{- with $v.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      terminationGracePeriodSeconds: {{ $v.container.terminationGracePeriodSeconds }}
      {{/* When a serviceaccount is being generated (either globally or for this specific workload) prefer that
            account to an account specified in the Vault values. */}}
      {{- if include "pinglib.rbac.should-apply-service-account" . }}
      serviceAccountName: {{ include "pinglib.rbac.service-account-name" (append . $v.rbac.serviceAccountName) }}
      {{/* Always set a service account for this workload yaml if Vault is enabled. */}}
      {{- else if $v.vault.enabled }}
      serviceAccountName: {{ include "pinglib.rbac.service-account-name" (append . $v.vault.hashicorp.annotations.serviceAccountName) }}
      {{- end }}
      nodeSelector: {{ toYaml $v.container.nodeSelector | nindent 8 }}
      tolerations: {{ toYaml $v.container.tolerations | nindent 8 }}
      affinity: {{ toYaml $v.container.affinity | nindent 8 }}
      schedulerName: {{ $v.workload.schedulerName }}
      shareProcessNamespace: {{ $v.workload.shareProcessNamespace }}
      topologySpreadConstraints:
      {{- range $v.workload.topologySpreadConstraints }}
      - {{ . | toYaml | indent 8 | trim }}
        labelSelector:
          matchLabels:
          {{- include "pinglib.selector.labels" (list $top $v) | nindent 12 -}}
      {{- end }}
      enableServiceLinks: {{ $v.workload.enableServiceLinks }}
      initContainers:
      {{ include "pinglib.workload.init.waitfor" (concat . (list $v.container.waitFor "")) | nindent 6 }}
      {{ include "pinglib.workload.init.genPrivateCert" . | nindent 6 }}
      {{- range $v.includeInitContainers }}
      - name: {{ . }}
        {{ index $top.Values.initContainers . | toYaml | nindent 8 }}
      {{- end }}
      containers:
      - name: {{ $v.name }}
        {{- /* PA first-boot initial credential (PDI-2558) - see
              pinglib.workload.pa-admin-password-initial. Rendered ahead of
              user env so an explicit user PA_ADMIN_PASSWORD_INITIAL in
              container.env wins (later list entries override earlier). */}}
        {{- $paInitPwd := include "pinglib.workload.pa-admin-password-initial" (list $top $v) }}
        {{- if and $v.container.env $paInitPwd }}
        env:
          {{- $paInitPwd | nindent 8 }}
          {{- toYaml $v.container.env | nindent 8 }}
        {{- else if $paInitPwd }}
        env:
          {{- $paInitPwd | nindent 8 }}
        {{- else if $v.container.env }}
        env:
          {{- toYaml $v.container.env | nindent 8 }}
        {{- end }}


        {{/*--------------------- Image -------------------------*/}}
        {{- include "pinglib.workload.image" $v.image | nindent 8 -}}

        {{/*--------------------- Command -----------------------*/}}
        {{- with $v.container.command }}
        command:
          {{- range regexSplit " " ( default "" . ) -1 }}
            - {{ . | quote }}
          {{- end }}
        {{- end }}

        args:
          {{- if $v.container.args }}
          {{- toYaml $v.container.args | nindent 8}}
          {{- end }}

        {{/*--------------------- Ports -----------------------*/}}
        {{- with $v.services }}
        ports:
        {{- range $serviceName, $val := . }}
        {{- if and (kindIs "map" $val) (not (include "pinglib.is_reserved_block_name" $serviceName)) }}
        {{- if $val.containerPort }}
        - containerPort: {{ $val.containerPort }}
          name: {{ $serviceName }}
        {{- end }}
        {{- end }}
        {{- end }}
        {{- end }}


        {{/*--------------------- Environment -----------------*/}}
        envFrom:
        - configMapRef:
            name: {{ include "pinglib.addreleasename" (append . "global-env-vars") }}
            optional: true
        - configMapRef:
            name: {{ include "pinglib.addreleasename" (append . "env-vars") }}
            optional: true
        - configMapRef:
            name: {{ include "pinglib.fullname" . }}-env-vars
        {{- /* Chart-managed admin password Secret (PING_IDENTITY_PASSWORD).
              Deliberately NOT included in checksum/config: the Secret value
              never changes after creation (lookup-reuse), and override-mode
              rotation is an explicit operator action (delete secret +
              helm upgrade + rollout restart).
              Vault-managed workloads ($v.vault.enabled, product or global)
              are excluded - vault injects PING_IDENTITY_PASSWORD itself. */}}
        {{- if and (eq (include "pinglib.admin-password.source" (list $top)) "secret") (not $v.vault.enabled) }}
        - secretRef:
            name: {{ include "pinglib.admin-password.secretname" (list $top $v) }}
            optional: true
        {{- end }}
        {{- /* Chart-managed decision-point shared secret (PDI-2558). Only the
              PAZ / PAP pair consumes DECISION_POINT_SHARED_SECRET; both get
              the same chart-generated value so a default install matches.
              Deliberately NOT in checksum/config (value never changes after
              creation). Vault-managed workloads are excluded - vault
              injects the secret itself. */}}
        {{- if and (or (eq $v.name "pingauthorize") (eq $v.name "pingauthorizepap")) (eq (include "pinglib.decision-point-shared-secret.source" (list $top)) "secret") (not $v.vault.enabled) }}
        - secretRef:
            name: {{ include "pinglib.decision-point-shared-secret.secretname" (list $top $v) }}
            optional: true
        {{- end }}
        - secretRef:
            name: {{ $v.license.secret.devOps }}
            optional: true
        - secretRef:
            name: {{ include "pinglib.fullname" . }}-git-secret
            optional: true
        {{- if $v.container.envFrom }}
        {{- toYaml $v.container.envFrom | nindent 8}}
        {{- end }}

        {{/*--------------------- Probes ---------------------*/}}
        {{- toYaml $v.container.probes | nindent 8 }}

        {{/*--------------------- Resources ------------------*/}}
        resources: {{ toYaml $v.container.resources | nindent 10 }}

        {{/*------------------- Volume Mounts ----------------*/}}
        volumeMounts:
        {{- if $v.volumeMounts }}
          {{ toYaml $v.volumeMounts | nindent 8 }}
        {{- end }}
        {{- if and (eq $v.workload.type "StatefulSet") $v.workload.statefulSet.persistentvolume.enabled }}
        {{- range $volName, $val := $v.workload.statefulSet.persistentvolume.volumes }}
        - name: {{ $volName }}{{ if eq "none" $v.addReleaseNameToResource }}-{{ $top.Release.Name }}{{ end }}
          mountPath: {{ .mountPath }}
        {{- end }}
        {{- end }}
        {{- if $v.privateCert.generate }}
        - name: private-keystore
          mountPath: /run/secrets/private-keystore
          readOnly: true
        {{- end }}
        {{- if $v.secretProviderClass.enabled }}
        - name: {{ default (printf "%s-%s-spc" $top.Release.Name $v.name) $v.secretProviderClass.name }}
          mountPath: {{ $v.secretProviderClass.mountPath }}
          readOnly: {{ $v.secretProviderClass.readOnly }}
        {{- end }}
        {{- include "pinglib.workload.volumeMounts" $v | nindent 8 }}

        {{/*---------------- Container Security Context -------------*/}}
        {{/* Note: this will override the Pod-level securityContext if set */}}
        {{- if $v.container.securityContext }}
        securityContext: {{ toYaml $v.container.securityContext | nindent 10 }}
        {{- end }}


        {{/*---------------- Lifecycle --------------------*/}}
        lifecycle: {{ toYaml $v.container.lifecycle | nindent 10 }}

      {{/*---------------- Sidecars  --------------------*/}}
      {{- range $v.includeSidecars }}
      - name: {{ . }}
        {{ index $top.Values.sidecars . | toYaml | nindent 8 }}
      {{- end }}

      {{- if $v.utilitySidecar.enabled }}
      - name: utility-sidecar
        {{- if not (empty $v.utilitySidecar.image) -}}
        {{- $pdImageValues := deepCopy $v.image -}}
        {{- $mergedImageValues := mergeOverwrite $pdImageValues $v.utilitySidecar.image -}}
        {{ include "pinglib.workload.image" $mergedImageValues | nindent 8 }}
        {{ else -}}
        {{ include "pinglib.workload.image" $v.image | nindent 8 }}
        {{ end -}}
        command:
        {{- if not (empty $v.utilitySidecar.command) }}
          {{ toYaml $v.utilitySidecar.command | nindent 10 }}
        {{- else }}
          - tail
        {{- end }}
        {{- if or (not (empty $v.utilitySidecar.args)) (empty $v.utilitySidecar.command) }}
        args:
        {{- if not (empty $v.utilitySidecar.args) }}
          {{ toYaml $v.utilitySidecar.args | nindent 10 }}
        {{- else }}
          - -f
          - /dev/null
        {{- end }}
        {{- end }}
        {{/*---------------- Sidecar Security Context -------------*/}}
        {{/* Note: this will override the Pod-level securityContext if set */}}
        {{- if $v.utilitySidecar.securityContext }}
        securityContext: {{ toYaml $v.utilitySidecar.securityContext | nindent 10 }}
        {{- end }}
        {{- if $v.utilitySidecar.resources }}
        resources:
          {{ toYaml $v.utilitySidecar.resources | nindent 10 }}
        {{- end }}
        # Volume mounts for /opt/out and /tmp shared between containers
        volumeMounts:
        - name: {{ $resolvedOutDirVolumeName }}
          mountPath: /opt/out
        - name: temp
          mountPath: /tmp
        {{- if $v.utilitySidecar.volumes }}
          {{ toYaml $v.utilitySidecar.volumes | nindent 8 }}
        {{- end }}
        {{- if $v.secretProviderClass.enabled }}
        - name: {{ default (printf "%s-%s-spc" $top.Release.Name $v.name) $v.secretProviderClass.name }}
          mountPath: {{ $v.secretProviderClass.mountPath }}
          readOnly: {{ $v.secretProviderClass.readOnly }}
        {{- end }}
        # Environment variables for sidecar
        {{- if $v.utilitySidecar.env }}
        env:
          {{ toYaml $v.utilitySidecar.env | nindent 10 }}
        {{- end }}
        {{- if not (empty $v.utilitySidecar.envFrom) }}
        envFrom:
          {{ toYaml $v.utilitySidecar.envFrom | nindent 10 }}
        {{- end }}
      {{- end }}

      {{/*---------------- Security Context -------------*/}}
      {{- if $v.workload.securityContext }}
      securityContext: {{ toYaml $v.workload.securityContext | nindent 8 }}
      {{- end }}

      {{/*--------------------- Volumes ------------------*/}}
      volumes:

      {{/*--------------------- Include Volumes ------------------*/}}

      {{- range $v.includeVolumes }}
      - name: {{ . }}
        {{ index $top.Values.volumes . | toYaml | nindent 8 }}
      {{- end }}

      {{/*--------------------- Volumes (defined in product) ------------------*/}}
      {{- if $v.volumes }}
        {{ toYaml $v.volumes | nindent 6 }}
      {{- end }}

      {{/*--------------------- Volumes (defined in workload.statefulSet.persistentvolume.volumes) ------------------*/}}
      {{- if $statefulSetPersistentVolumesEnabled }}
      {{- range $volName, $val := $v.workload.statefulSet.persistentvolume.volumes }}
      - name: {{ $volName }}{{ if eq "none" $v.addReleaseNameToResource }}-{{ $top.Release.Name }}{{ end }}
        persistentVolumeClaim:
          claimName: {{ $volName }}{{ if eq "none" $v.addReleaseNameToResource }}-{{ $top.Release.Name }}{{ end }}
      {{- end }}
      {{- end }}

      {{- if $v.utilitySidecar.enabled }}
      {{- if not (hasKey $existingVolumeNames "temp") }}
      - name: temp
        emptyDir: {}
      {{- end }}
      {{- if not (hasKey $existingVolumeNames $resolvedOutDirVolumeName) }}
      - name: {{ $resolvedOutDirVolumeName }}
        emptyDir: {}
      {{- end }}
      {{- end }}

      {{/*--------------------- Volumes (when private-keystore is defined) ------------------*/}}
      {{- if $v.privateCert.generate }}
      - name: private-keystore
        emptyDir: {}
      - name: private-cert
        secret:
          secretName: {{ include "pinglib.fullname" . }}-private-cert
      {{- end }}

      {{/*--------------------- Volumes (when secretProviderClass is enabled) ------------------*/}}
      {{- if $spcAutoWire.inject }}
      - name: {{ default (printf "%s-%s-spc" $top.Release.Name $v.name) $v.secretProviderClass.name }}
        csi:
          driver: secrets-store.csi.k8s.io
          readOnly: {{ $v.secretProviderClass.readOnly }}
          volumeAttributes:
            secretProviderClass: {{ default (printf "%s-%s-spc" $top.Release.Name $v.name) $v.secretProviderClass.name }}
      {{- end }}

      {{/*--------------------- Volumes (defined in product.workload.volumes) ------------------*/}}
      {{- include "pinglib.workload.volumes" $v | nindent 6 }}

  {{/*----------------- VolumeClaimTemplates ------------------*/}}
  {{- if and (eq $v.workload.type "StatefulSet") $v.workload.statefulSet.persistentvolume.enabled }}
  volumeClaimTemplates:
  {{- range $volName, $val := $v.workload.statefulSet.persistentvolume.volumes }}
  - metadata:
      name: {{ $volName }}{{ if eq "none" $v.addReleaseNameToResource }}-{{ $top.Release.Name }}{{ end }}
      annotations: {{ toYaml $v.annotations | nindent 8 }}
    spec:
      {{ toYaml $val.persistentVolumeClaim | nindent 6 }}
  {{- end }}
  {{- end }}
{{- end -}}


{{- define "pinglib.workload" -}}
{{- include "pinglib.merge.templates" (append . "workload") -}}
{{- end -}}

{{/*--------------------------------------------------
  pinglib.workload.pa-admin-password-initial

  PA first-boot initial credential (PDI-2558). PA 9.x initializes a fresh
  install's administrator with the product-internal default "2Access"
  (verified 2026-12-07: the PA server reads neither PA_ADMIN_PASSWORD_INITIAL
  nor PING_IDENTITY_PASSWORD when creating the first-boot admin). Hook
  83-change-password then authenticates with PA_ADMIN_PASSWORD_INITIAL and
  rotates to PING_IDENTITY_PASSWORD. Old images shipped
  ENV PA_ADMIN_PASSWORD_INITIAL="2Access"; the PDI-2548 image leg dropped
  it, so hook 83's login curl got the chart's random admin-password value
  (or nothing) and every fresh install failed container_failure 83.

  The chart therefore injects the literal product default the fresh admin
  actually carries. The value is only a login handle for the first-boot
  rotation - the end-state admin credential is PING_IDENTITY_PASSWORD
  (chart-random Secret value, user envs value, or derived masterPassword).
  Injected on the main PA workloads in every admin-password mode; the FIPS
  privateCert init container keeps its existing PING_IDENTITY_PASSWORD
  mirroring (both env names carry the same value there - the init container
  boots a throwaway PA and authenticates with whichever name PA accepts).

  MAINTENANCE COUPLING: "2Access" is a PingAccess PRODUCT default (any
  install method; docs.pingidentity.com pa_accessing_the_admin_console),
  not a container convention - if the product changes or removes its
  first-boot admin default, this value AND hook 83-change-password.sh
  (docker-builds) both break and must be updated together. Watch PA
  release notes for any supported first-boot password override (a
  product-side replacement for PA_ADMIN_PASSWORD_INITIAL would be the
  clean fix: the chart could then inject a random handle instead of the
  public default).

  Rendered ahead of user container.env so an explicit user
  PA_ADMIN_PASSWORD_INITIAL still wins (later list entries override).
  Empty for non-PA products and vault-managed workloads.

  Argument: (list $top $v).
  --------------------------------------------------*/}}
{{- define "pinglib.workload.pa-admin-password-initial" -}}
  {{- $top := index . 0 -}}
  {{- $v := index . 1 -}}
  {{- /* Only PA products read this variable (product name, not image.name -
        repositoryFqn users often leave image.name empty). Vault-managed
        workloads are excluded - vault injects credentials. */}}
  {{- if and (or (eq $v.name "pingaccess-admin") (eq $v.name "pingaccess-engine")) (not $v.vault.enabled) }}
    {{- $adminSource := include "pinglib.admin-password.source" (list $top) }}
    {{- if ne $adminSource "" }}
    {{- /* PA product first-boot admin default - see MAINTENANCE COUPLING
          note above. */}}
- name: PA_ADMIN_PASSWORD_INITIAL
  value: "2Access"
    {{- end }}
  {{- end }}
{{- end -}}

{{- define "pinglib.workload.init.waitfor" -}}
{{- $top := index . 0 -}}
{{- $v := index . 1 -}}
{{- $waitFor := index . 2 -}}
{{- $containerName := index . 3 -}}
{{- range $prod, $val := $waitFor }}
  {{- if or $top.Values.enabled (index $top.Values $prod).enabled }}
    {{- $host := include "pinglib.addreleasename" (list $top $v $prod) }}
    {{- $waitForServices := (index $top.Values $prod).services }}
    {{- $port := (index $waitForServices $val.service).servicePort | quote }}
    {{- $timeout := printf "-t %d" (int (default 300 $val.timeoutSeconds )) -}}
    {{- $server := printf "%s:%s" $host $port }}
- name: {{ print (default "wait-for" $containerName) "-" $prod }}
  {{- $globalImageValues := deepCopy $top.Values.global.image -}}
  {{- $ptkImageValues := deepCopy (index $top.Values "pingtoolkit").image -}}
  {{- if not (empty $v.externalImage.pingtoolkit.image) }}
  {{- $ptkImageValues = deepCopy $v.externalImage.pingtoolkit.image -}}
  {{- end -}}
  {{- $mergedImageValues := mergeOverwrite $globalImageValues $ptkImageValues -}}
  {{- include "pinglib.workload.image" $mergedImageValues | nindent 2 -}}
  {{ toYaml (omit $v.externalImage.pingtoolkit "image") | nindent 2 }}
  command: ['sh', '-c', 'echo "Waiting for {{ $server }}..." && wait-for {{ $server }} {{ $timeout }} -- echo "{{ $server }} running"']
    {{- end }}
  {{- end }}
{{- end -}}


{{- define "pinglib.workload.init.genPrivateCert" -}}
{{- $top := index . 0 -}}
{{- $v := index . 1 -}}
{{- if $v.privateCert.generate }}
{{- $globalImageValues := deepCopy $top.Values.global.image -}}
- name: generate-private-cert-init
  command: ["/bin/sh"]
  {{- if eq (lower $v.privateCert.format) "pingaccess-fips-pem" }}
  {{- $paImageValues := deepCopy (index $top.Values "pingaccess-admin").image -}}
  {{- if not (empty $v.externalImage.pingaccess.image) }}
  {{- $paImageValues = deepCopy $v.externalImage.pingaccess.image -}}
  {{- end -}}
  {{- $mergedImageValues := mergeOverwrite $globalImageValues $paImageValues -}}
  {{- include "pinglib.workload.image" $mergedImageValues | nindent 2 -}}
  {{ toYaml (omit $v.externalImage.pingaccess "image") | nindent 2 }}
  envFrom:
  - secretRef:
      name: {{ $v.license.secret.devOps }}
      optional: true
  {{- /* Credential for the temp PA admin API booted below. The fresh-install
        PA administrator carries the product-internal default "2Access" (PA
        reads neither PA_ADMIN_PASSWORD_INITIAL nor PING_IDENTITY_PASSWORD
        when creating the first-boot admin - see
        pinglib.workload.pa-admin-password-initial). The login below therefore
        tries the chart-supplied password first (a future PA first-boot
        override would make it stick), then falls back to the literal product
        default - the same two-step hook 83-change-password performs on the
        main workload. k8s $(VAR) expansion does not resolve from envFrom
        sources, so the fallback is interpolated from the rendered value
        server-side. PA_ADMIN_PASSWORD_INITIAL is mirrored from the same
        source for images that DO read it on first boot. */}}
  {{- $adminSource := include "pinglib.admin-password.source" (list $top) }}
  {{- if and (eq $adminSource "secret") (not $v.vault.enabled) }}
  - secretRef:
      name: {{ include "pinglib.admin-password.secretname" (list $top $v) }}
      optional: true
  env:
  - name: PA_ADMIN_PASSWORD_INITIAL
    valueFrom:
      secretKeyRef:
        name: {{ include "pinglib.admin-password.secretname" (list $top $v) }}
        key: PING_IDENTITY_PASSWORD
        optional: true
  {{- else if eq $adminSource "master" }}
  env:
  - name: PING_IDENTITY_PASSWORD
    value: {{ include "pinglib.gen-master-password" $top | quote }}
  - name: PA_ADMIN_PASSWORD_INITIAL
    value: $(PING_IDENTITY_PASSWORD)
  {{- else if eq $adminSource "envs" }}
  {{- /* Classification is release-global; another product's envs entry can
        make source "envs" without PA having one. Emit only when a value
        resolves for PA (product envs > global envs) - otherwise fall back
        to the image default, as before this feature. */}}
  {{- $envsPwd := default (index $top.Values.global.envs "PING_IDENTITY_PASSWORD") (index $v.envs "PING_IDENTITY_PASSWORD") }}
  {{- if $envsPwd }}
  env:
  - name: PING_IDENTITY_PASSWORD
    value: {{ $envsPwd | quote }}
  - name: PA_ADMIN_PASSWORD_INITIAL
    value: $(PING_IDENTITY_PASSWORD)
  {{- end }}
  {{- end }}
  {{/*
    To generate a PEM certificate with the correct encryption for FIPS mode,
    use a temporary PingAccess container. The container will pull a license
    and start up with no server profile. The /keyPairs/generate admin API
    endpoint will be used to generate a self-signed certificate, and the
    /keyPairs/{id}/pem endpoint will be used to export that certificate in
    a format that can be imported by PingAccess when running in FIPS mode.
  */}}
  args:
    - -c
    - >-
        _certEnv=/run/secrets/private-keystore/keystore.env &&
        echo "Generating ${_certEnv}" &&
        PRIVATE_KEYSTORE_TYPE=pem &&
        PRIVATE_KEYSTORE_PIN=$(tr -dc A-Za-z0-9 </dev/urandom | head -c 32) &&
        /opt/staging/hooks/01-start-server.sh &&
        /opt/staging/hooks/10-start-sequence.sh &&
        ( /opt/out/instance/bin/run.sh > /tmp/pa-output & ) &&
        ( tail -f /tmp/pa-output & ) | grep -q "PingAccess running" &&
        _pa_auth_password="${PING_IDENTITY_PASSWORD}" &&
        _probe=$(curl --silent --show-error --location --connect-timeout 2 --retry 6 --retry-max-time 30 --retry-delay 3 --retry-connrefused --insecure --write-out '%{http_code}' --output /dev/null --user "administrator:${_pa_auth_password}" --header "X-Xsrf-Header: PingAccess" https://localhost:9000/pa-admin-api/v3/users/1) || _probe=000 &&
        if test "${_probe}" != "200"; then _pa_auth_password="2Access"; fi &&
        echo "Authenticating temporary PA admin API as administrator (probe ${_probe}: product-default fallback active)" &&
        curl --silent --show-error --write-out '%{http_code}' --location --connect-timeout 2 --retry 6 --retry-max-time 30 --retry-delay 3 --retry-connrefused --insecure --user "administrator:${_pa_auth_password}" --header "X-Xsrf-Header: PingAccess" --data "{\"alias\":\"private hostname cert\",\"commonName\":\"{{ $top.Release.Name }}-pingaccess-admin\",\"country\":\"US\",\"keyAlgorithm\":\"RSA\",\"organization\":\"Ping Identity\",\"validDays\":\"365\",\"keySize\":\"2048\"}" --output /tmp/pa.api.request.out https://localhost:9000/pa-admin-api/v3/keyPairs/generate &&
        _generatedKeyId=$(jq '.id' /tmp/pa.api.request.out) &&
        curl --silent --show-error --write-out '%{http_code}' --location --connect-timeout 2 --retry 6 --retry-max-time 30 --retry-delay 3 --retry-connrefused --insecure --user "administrator:${_pa_auth_password}" --header "X-Xsrf-Header: PingAccess" --data "{\"password\":{\"value\":\"${PRIVATE_KEYSTORE_PIN}\"}}" --output /tmp/pa.api.request.out https://localhost:9000/pa-admin-api/v3/keyPairs/${_generatedKeyId}/pem &&
        PRIVATE_KEYSTORE=$(cat /tmp/pa.api.request.out | base64 | tr -d \\n) &&
        echo "PRIVATE_KEYSTORE_TYPE=${PRIVATE_KEYSTORE_TYPE}">>${_certEnv} &&
        echo "PRIVATE_KEYSTORE_PIN=${PRIVATE_KEYSTORE_PIN}">>${_certEnv} &&
        echo "PRIVATE_KEYSTORE=${PRIVATE_KEYSTORE}">>${_certEnv} &&
        echo "Exported $(wc -c </tmp/pa.api.request.out) bytes of PEM to ${_certEnv}" &&
        jq -e '.id' /tmp/pa.api.request.out >/dev/null 2>&1 && echo "PEM export verification FAILED: response is not a keyPair id" && exit 1 || true
  {{- else }}
  {{- $ptkImageValues := deepCopy (index $top.Values "pingtoolkit").image -}}
  {{- if not (empty $v.externalImage.pingtoolkit.image) }}
  {{- $ptkImageValues = deepCopy $v.externalImage.pingtoolkit.image -}}
  {{- end -}}
  {{- $mergedImageValues := mergeOverwrite $globalImageValues $ptkImageValues -}}
  {{- include "pinglib.workload.image" $mergedImageValues | nindent 2 -}}
  {{ toYaml (omit $v.externalImage.pingtoolkit "image") | nindent 2 }}
  args:
    - -c
    - >-
        _certPath=/run/secrets/private-cert &&
        _certEnv=/run/secrets/private-keystore/keystore.env &&
        echo "Generating ${_certEnv}" &&
        PRIVATE_KEYSTORE_PIN=$(openssl rand -base64 32) &&
        PRIVATE_KEYSTORE_TYPE=pkcs12 &&
        PRIVATE_KEYSTORE=$(openssl ${PRIVATE_KEYSTORE_TYPE} -export -inkey ${_certPath}/tls.key -in ${_certPath}/tls.crt -password pass:${PRIVATE_KEYSTORE_PIN} | base64 | tr -d \\n) &&
        echo "PRIVATE_KEYSTORE_TYPE=${PRIVATE_KEYSTORE_TYPE}">>${_certEnv} &&
        echo "PRIVATE_KEYSTORE_PIN=${PRIVATE_KEYSTORE_PIN}">>${_certEnv} &&
        echo "PRIVATE_KEYSTORE=${PRIVATE_KEYSTORE}">>${_certEnv}
  {{- end }}
  {{/*--------------------- Resources ------------------*/}}
  volumeMounts:
  - name: private-cert
    mountPath: /run/secrets/private-cert
  - name: private-keystore
    mountPath: /run/secrets/private-keystore
{{- end }}
{{- end -}}


{{/*--------------------------------------------------
  template volumes and volumeMounts expect a struture
  like:

  pingfederate-admin:
      enabled: true
      volumes:
        - name: pf-props
          configMap:
            name: pingfederate-props
        - name: pf-license
          secret:
            secretName: pingfederate-license
      volumeMounts:
        - mountPath: /opt/in/etc/pingfederate.properties
          name: pf-props
        - mountPath: /opt/in/instance/server/default/conf/pingfederate.lic
          name: pf-license

------------------------------------------------------*/}}
{{- define "pinglib.workload.volumes" -}}
{{ $v := . }}
{{ range tuple "secretVolumes" "configMapVolumes" }}
{{ $volType := . }}
{{- range $volName, $volVal := (index $v .) }}
- name: {{ $volName }}
  {{- if eq $volType "secretVolumes" }}
  secret:
    secretName: {{ $volName }}
  {{- else if eq $volType "configMapVolumes" }}
  configMap:
    name: {{ $volName }}
  {{- end }}
    items:
    {{- range $keyName, $keyVal := $volVal.items }}
    - key: {{ $keyName }}
      path: {{ base $keyVal }}
    {{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "pinglib.workload.volumeMounts" -}}
{{ $v := . }}
{{ range tuple "secretVolumes" "configMapVolumes" }}
{{ $volType := . }}
{{- range $volName, $volVal := (index $v .) }}
{{- range $keyName, $keyVal := $volVal.items }}
- name: {{ $volName }}
  mountPath: {{ $keyVal }}
  subPath: {{ base $keyVal }}
  readOnly: true
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "pinglib.workload.image" -}}
{{- if .repositoryFqn }}
image: "{{ .repositoryFqn }}:{{ .tag }}"
{{- else }}
image: "{{ .repository }}/{{ .name }}:{{ .tag }}"
{{- end }}
imagePullPolicy: {{ .pullPolicy }}
{{- end -}}
