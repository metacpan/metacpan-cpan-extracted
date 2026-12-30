package IO::K8s::PrometheusOperator::V1::ThanosRulerSpec;
# ABSTRACT: spec defines the specification of the desired behavior of the ThanosRuler cluster.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s additionalArgs                     => ['+IO::K8s::PrometheusOperator::V1::Argument'];
k8s affinity                           => 'Core::V1::Affinity';
k8s alertDropLabels                    => [Str];
k8s alertQueryUrl                      => Str;
k8s alertRelabelConfigFile             => Str;
k8s alertRelabelConfigs                => 'Core::V1::SecretKeySelector';
k8s alertmanagersConfig                => 'Core::V1::SecretKeySelector';
k8s alertmanagersUrl                   => [Str];
k8s containers                         => ['Core::V1::Container'];
k8s dnsConfig                          => 'Core::V1::PodDNSConfig';
k8s dnsPolicy                          => Str, { enum => [qw(ClusterFirstWithHostNet ClusterFirst Default None)] };
k8s enableFeatures                     => [Str];
k8s enableServiceLinks                 => Bool;
k8s enforcedNamespaceLabel             => Str;
k8s evaluationInterval                 => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/, default => '15s' };
k8s excludedFromEnforcement            => ['+IO::K8s::PrometheusOperator::V1::ObjectReference'];
k8s externalPrefix                     => Str;
k8s grpcServerTlsConfig                => '+IO::K8s::PrometheusOperator::V1::GRPCServerTLSConfig';
k8s hostAliases                        => ['Core::V1::HostAlias'];
k8s hostUsers                          => Bool;
k8s image                              => Str;
k8s imagePullPolicy                    => Str, { enum => ['','Always','Never','IfNotPresent'] };
k8s imagePullSecrets                   => ['Core::V1::LocalObjectReference'];
k8s initContainers                     => ['Core::V1::Container'];
k8s labels                             => HashRef[Str];
k8s listenLocal                        => Bool;
k8s logFormat                          => Str, { enum => ['','logfmt','json'] };
k8s logLevel                           => Str, { enum => ['','debug','info','warn','error'] };
k8s minReadySeconds                    => Int, { minimum => 0 };
k8s nodeSelector                       => HashRef[Str];
k8s objectStorageConfig                => 'Core::V1::SecretKeySelector';
k8s objectStorageConfigFile            => Str;
k8s paused                             => Bool;
k8s podManagementPolicy                => Str, { enum => [qw(OrderedReady Parallel)] };
k8s podMetadata                        => '+IO::K8s::PrometheusOperator::V1::EmbeddedObjectMetadata';
k8s portName                           => Str, { default => 'web' };
k8s priorityClassName                  => Str;
k8s prometheusRulesExcludedFromEnforce => ['+IO::K8s::PrometheusOperator::V1::PrometheusRuleExcludeConfig'];
k8s queryConfig                        => 'Core::V1::SecretKeySelector';
k8s queryEndpoints                     => [Str];
k8s remoteWrite                        => ['+IO::K8s::PrometheusOperator::V1::RemoteWriteSpec'];
k8s replicas                           => Int;
k8s resendDelay                        => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };
k8s resources                          => 'Core::V1::ResourceRequirements';
k8s retention                          => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/, default => '24h' };
k8s routePrefix                        => Str;
k8s ruleConcurrentEval                 => Int, { minimum => 1 };
k8s ruleGracePeriod                    => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };
k8s ruleNamespaceSelector              => 'Meta::V1::LabelSelector';
k8s ruleOutageTolerance                => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };
k8s ruleQueryOffset                    => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };
k8s ruleSelector                       => 'Meta::V1::LabelSelector';
k8s schedulerName                      => Str;
k8s securityContext                    => 'Core::V1::PodSecurityContext';
k8s serviceAccountName                 => Str;
k8s serviceName                        => Str;
k8s storage                            => '+IO::K8s::PrometheusOperator::V1::StorageSpec';
k8s terminationGracePeriodSeconds      => Int, { minimum => 0 };
k8s tolerations                        => ['Core::V1::Toleration'];
k8s topologySpreadConstraints          => ['Core::V1::TopologySpreadConstraint'];
k8s tracingConfig                      => 'Core::V1::SecretKeySelector';
k8s tracingConfigFile                  => Str;
k8s updateStrategy                     => '+IO::K8s::PrometheusOperator::V1::StatefulSetUpdateStrategy';
k8s version                            => Str;
k8s volumeMounts                       => ['Core::V1::VolumeMount'];
k8s volumes                            => ['Core::V1::Volume'];
k8s web                                => '+IO::K8s::PrometheusOperator::V1::ThanosRulerWebSpec';




































































1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1::ThanosRulerSpec - spec defines the specification of the desired behavior of the ThanosRuler cluster.

=head1 VERSION

version 1.114

=head2 additionalArgs

additionalArgs defines how to add additional arguments for the ThanosRuler container.
It is intended for e.g. activating hidden flags which are not supported by
the dedicated configuration options yet. The arguments are passed as-is to the
ThanosRuler container which may cause issues if they are invalid or not supported
by the given ThanosRuler version.
In case of an argument conflict (e.g. an argument which is already set by the
operator itself) or when providing an invalid argument the reconciliation will
fail and an error will be logged.

=head2 affinity

affinity defines when specified, the pod's scheduling constraints.

=head2 alertDropLabels

alertDropLabels defines the label names which should be dropped in Thanos Ruler
alerts.

The replica label `thanos_ruler_replica` will always be dropped from the alerts.

=head2 alertQueryUrl

alertQueryUrl defines how Thanos Ruler will set in the 'Source' field
of all alerts.
Maps to the '--alert.query-url' CLI arg.

=head2 alertRelabelConfigFile

alertRelabelConfigFile defines the path to the alert relabeling configuration file.

Alert relabel configuration must have the form as specified in the
official Prometheus documentation:
https://prometheus.io/docs/prometheus/latest/configuration/configuration/#alert_relabel_configs

The operator performs no validation of the configuration file.

This field takes precedence over `alertRelabelConfig`.

=head2 alertRelabelConfigs

alertRelabelConfigs defines the alert relabeling in Thanos Ruler.

Alert relabel configuration must have the form as specified in the
official Prometheus documentation:
https://prometheus.io/docs/prometheus/latest/configuration/configuration/#alert_relabel_configs

The operator performs no validation of the configuration.

`alertRelabelConfigFile` takes precedence over this field.

=head2 alertmanagersConfig

alertmanagersConfig defines the list of Alertmanager endpoints to send alerts to.

The configuration format is defined at https://thanos.io/tip/components/rule.md/#alertmanager.

It requires Thanos >= v0.10.0.

The operator performs no validation of the configuration.

This field takes precedence over `alertmanagersUrl`.

=head2 alertmanagersUrl

alertmanagersUrl defines the list of Alertmanager endpoints to send alerts to.

For Thanos >= v0.10.0, it is recommended to use `alertmanagersConfig` instead.

`alertmanagersConfig` takes precedence over this field.

=head2 containers

containers allows injecting additional containers or modifying operator
generated containers. This can be used to allow adding an authentication
proxy to the Pods or to change the behavior of an operator generated
container. Containers described here modify an operator generated
container if they share the same name and modifications are done via a
strategic merge patch.

The names of containers managed by the operator are:
* `thanos-ruler`
* `config-reloader`

Overriding containers which are managed by the operator require careful
testing, especially when upgrading to a new version of the operator.

=head2 dnsConfig

dnsConfig defines Defines the DNS configuration for the pods.

=head2 dnsPolicy

dnsPolicy defines the DNS policy for the pods.

=head2 enableFeatures

enableFeatures defines how to setup Thanos Ruler feature flags. By default, no features are enabled.

Enabling features which are disabled by default is entirely outside the
scope of what the maintainers will support and by doing so, you accept
that this behaviour may break at any time without notice.

For more information see https://thanos.io/tip/components/rule.md/

It requires Thanos >= 0.39.0.

=head2 enableServiceLinks

enableServiceLinks defines whether information about services should be injected into pod's environment variables

=head2 enforcedNamespaceLabel

enforcedNamespaceLabel enforces adding a namespace label of origin for each alert
and metric that is user created. The label value will always be the namespace of the object that is
being created.

=head2 evaluationInterval

evaluationInterval defines the interval between consecutive evaluations.

=head2 excludedFromEnforcement

excludedFromEnforcement defines the list of references to PrometheusRule objects
to be excluded from enforcing a namespace label of origin.
Applies only if enforcedNamespaceLabel set to true.

=head2 externalPrefix

externalPrefix defines the Thanos Ruler instances will be available under. This is
necessary to generate correct URLs. This is necessary if Thanos Ruler is not
served from root of a DNS name.

=head2 grpcServerTlsConfig

grpcServerTlsConfig defines the gRPC server from which Thanos Querier reads
recorded rule data.

Note: Currently only the `minVersion`, `caFile`, `certFile`, `keyFile`, `cipherSuites` and `curves` fields are supported.

=head2 hostAliases

hostAliases defines pods' hostAliases configuration

=head2 hostUsers

hostUsers supports the user space in Kubernetes.

More info: https://kubernetes.io/docs/tasks/configure-pod-container/user-namespaces/

The feature requires at least Kubernetes 1.28 with the `UserNamespacesSupport` feature gate enabled.
Starting Kubernetes 1.33, the feature is enabled by default.

=head2 image

image defines Thanos container image URL.

=head2 imagePullPolicy

imagePullPolicy defines for the 'thanos', 'init-config-reloader' and 'config-reloader' containers.
See https://kubernetes.io/docs/concepts/containers/images/#image-pull-policy for more details.

=head2 imagePullSecrets

imagePullSecrets defines an optional list of references to secrets in the same namespace
to use for pulling thanos images from registries
see http://kubernetes.io/docs/user-guide/images#specifying-imagepullsecrets-on-a-pod

=head2 initContainers

initContainers allows injecting initContainers to the Pod definition.
Those can be used to e.g. fetch secrets for injection into the
configuration from external sources. Any errors during the execution of
an initContainer will lead to a restart of the Pod. More info:
https://kubernetes.io/docs/concepts/workloads/pods/init-containers/

=head2 labels

labels defines the external label pairs of the ThanosRuler resource.

A default replica label `thanos_ruler_replica` will be always added as a
label with the value of the pod's name.

=head2 listenLocal

listenLocal defines the Thanos ruler listen on loopback, so that it
does not bind against the Pod IP.

=head2 logFormat

logFormat for ThanosRuler to be configured with.

=head2 logLevel

logLevel for ThanosRuler to be configured with.

=head2 minReadySeconds

minReadySeconds defines the minimum number of seconds for which a newly created pod should be ready
without any of its container crashing for it to be considered available.

If unset, pods will be considered available as soon as they are ready.

=head2 nodeSelector

nodeSelector defines which Nodes the Pods are scheduled on.

=head2 objectStorageConfig

objectStorageConfig defines the configuration format is defined at https://thanos.io/tip/thanos/storage.md/#configuring-access-to-object-storage

The operator performs no validation of the configuration.

`objectStorageConfigFile` takes precedence over this field.

=head2 objectStorageConfigFile

objectStorageConfigFile defines the path of the object storage configuration file.

The configuration format is defined at https://thanos.io/tip/thanos/storage.md/#configuring-access-to-object-storage

The operator performs no validation of the configuration file.

This field takes precedence over `objectStorageConfig`.

=head2 paused

paused defines when a ThanosRuler deployment is paused, no actions except for deletion
will be performed on the underlying objects.

=head2 podManagementPolicy

podManagementPolicy defines the policy for creating/deleting pods when
scaling up and down.

Unlike the default StatefulSet behavior, the default policy is
`Parallel` to avoid manual intervention in case a pod gets stuck during
a rollout.

Note that updating this value implies the recreation of the StatefulSet
which incurs a service outage.

=head2 podMetadata

podMetadata defines labels and annotations which are propagated to the ThanosRuler pods.

The following items are reserved and cannot be overridden:
* "app.kubernetes.io/name" label, set to "thanos-ruler".
* "app.kubernetes.io/managed-by" label, set to "prometheus-operator".
* "app.kubernetes.io/instance" label, set to the name of the ThanosRuler instance.
* "thanos-ruler" label, set to the name of the ThanosRuler instance.
* "kubectl.kubernetes.io/default-container" annotation, set to "thanos-ruler".

=head2 portName

portName defines the port name used for the pods and governing service.
Defaults to `web`.

=head2 priorityClassName

priorityClassName defines the priority class assigned to the Pods

=head2 prometheusRulesExcludedFromEnforce

prometheusRulesExcludedFromEnforce defines a list of Prometheus rules to be excluded from enforcing
of adding namespace labels. Works only if enforcedNamespaceLabel set to true.
Make sure both ruleNamespace and ruleName are set for each pair
Deprecated: use excludedFromEnforcement instead.

=head2 queryConfig

queryConfig defines the list of Thanos Query endpoints from which to query metrics.

The configuration format is defined at https://thanos.io/tip/components/rule.md/#query-api

It requires Thanos >= v0.11.0.

The operator performs no validation of the configuration.

This field takes precedence over `queryEndpoints`.

=head2 queryEndpoints

queryEndpoints defines the list of Thanos Query endpoints from which to query metrics.

For Thanos >= v0.11.0, it is recommended to use `queryConfig` instead.

`queryConfig` takes precedence over this field.

=head2 remoteWrite

remoteWrite defines the list of remote write configurations.

When the list isn't empty, the ruler is configured with stateless mode.

It requires Thanos >= 0.24.0.

=head2 replicas

replicas defines the number of thanos ruler instances to deploy.

=head2 resendDelay

resendDelay defines the minimum amount of time to wait before resending an alert to Alertmanager.

=head2 resources

resources defines the resource requirements for single Pods.
If not provided, no requests/limits will be set

=head2 retention

retention defines the time duration ThanosRuler shall retain data for. Default is '24h', and
must match the regular expression `[0-9]+(ms|s|m|h|d|w|y)` (milliseconds
seconds minutes hours days weeks years).

The field has no effect when remote-write is configured since the Ruler
operates in stateless mode.

=head2 routePrefix

routePrefix defines the route prefix ThanosRuler registers HTTP handlers for. This allows thanos UI to be served on a sub-path.

=head2 ruleConcurrentEval

ruleConcurrentEval defines how many rules can be evaluated concurrently.
It requires Thanos >= v0.37.0.

=head2 ruleGracePeriod

ruleGracePeriod defines the minimum duration between alert and restored "for" state.
This is maintained only for alerts with configured "for" time greater than grace period.
It requires Thanos >= v0.30.0.

=head2 ruleNamespaceSelector

ruleNamespaceSelector defines the namespaces to be selected for Rules discovery. If unspecified, only
the same namespace as the ThanosRuler object is in is used.

=head2 ruleOutageTolerance

ruleOutageTolerance defines the max time to tolerate prometheus outage for restoring "for" state of alert.
It requires Thanos >= v0.30.0.

=head2 ruleQueryOffset

ruleQueryOffset defines the default rule group's query offset duration to use.
It requires Thanos >= v0.38.0.

=head2 ruleSelector

ruleSelector defines the PrometheusRule objects to be selected for rule evaluation. An empty
label selector matches all objects. A null label selector matches no
objects.

=head2 schedulerName

schedulerName defines the scheduler to use for Pod scheduling. If not specified, the default scheduler is used.

=head2 securityContext

securityContext defines the pod-level security attributes and common container settings.
This defaults to the default PodSecurityContext.

=head2 serviceAccountName

serviceAccountName defines the name of the ServiceAccount to use to run the
Thanos Ruler Pods.

=head2 serviceName

serviceName defines the name of the service name used by the underlying StatefulSet(s) as the governing service.
If defined, the Service  must be created before the ThanosRuler resource in the same namespace and it must define a selector that matches the pod labels.
If empty, the operator will create and manage a headless service named `thanos-ruler-operated` for ThanosRuler resources.
When deploying multiple ThanosRuler resources in the same namespace, it is recommended to specify a different value for each.
See https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/#stable-network-id for more details.

=head2 storage

storage defines the specification of how storage shall be used.

=head2 terminationGracePeriodSeconds

terminationGracePeriodSeconds defines the optional duration in seconds the pod needs to terminate gracefully.
Value must be non-negative integer. The value zero indicates stop immediately via
the kill signal (no opportunity to shut down) which may lead to data corruption.

Defaults to 120 seconds.

=head2 tolerations

tolerations defines when specified, the pod's tolerations.

=head2 topologySpreadConstraints

topologySpreadConstraints defines the pod's topology spread constraints.

=head2 tracingConfig

tracingConfig defines the tracing configuration.

The configuration format is defined at https://thanos.io/tip/thanos/tracing.md/#configuration

This is an *experimental feature*, it may change in any upcoming release
in a breaking way.

The operator performs no validation of the configuration.

`tracingConfigFile` takes precedence over this field.

=head2 tracingConfigFile

tracingConfigFile defines the path of the tracing configuration file.

The configuration format is defined at https://thanos.io/tip/thanos/tracing.md/#configuration

This is an *experimental feature*, it may change in any upcoming release
in a breaking way.

The operator performs no validation of the configuration file.

This field takes precedence over `tracingConfig`.

=head2 updateStrategy

updateStrategy indicates the strategy that will be employed to update
Pods in the StatefulSet when a revision is made to statefulset's Pod
Template.

The default strategy is RollingUpdate.

=head2 version

version of Thanos to be deployed.

=head2 volumeMounts

volumeMounts defines how the configuration of additional VolumeMounts on the output StatefulSet definition.
VolumeMounts specified will be appended to other VolumeMounts in the ruler container,
that are generated as a result of StorageSpec objects.

=head2 volumes

volumes defines how configuration of additional volumes on the output StatefulSet definition. Volumes specified will
be appended to other volumes that are generated as a result of StorageSpec objects.

=head2 web

web defines the configuration of the ThanosRuler web server.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/io-k8s-p5/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Jose Luis Martinez Torres <jlmartin@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2018-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
