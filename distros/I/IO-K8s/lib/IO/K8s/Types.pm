package IO::K8s::Types;
# ABSTRACT: Type::Tiny type library for Kubernetes resources
our $VERSION = '1.114';
use strict;
use warnings;
use Type::Library -base, -declare => qw( IntOrStr Quantity Time Opaque );
use Type::Utils -all;
use Types::Standard -types;
use Error::TypeTiny ();

# Re-export common Types::Standard types
BEGIN { extends 'Types::Standard' }

# Kubernetes scalar types

declare IntOrStr, as Str;

# Suffix set follows apimachinery pkg/api/resource/suffix.go (decimal SI
# n u m "" k M G T P E, binary Ki..Ei, decimal exponent e/E); note the BNF
# in the quantity.go doc comment is stale and omits n and u.
declare Quantity, as Str,
    where { /\A[+-]?(\d+\.?\d*|\d*\.\d+)([eE][+-]?\d+|Ki|Mi|Gi|Ti|Pi|Ei|[numkMGTPE])?\z/ },
    message { "Value '$_' is not a valid Kubernetes Quantity" };

declare Time, as Str,
    where { /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})\z/ },
    message { "Value '$_' is not a valid RFC3339 timestamp" };

# The free map (k191): any hash, values untyped and copied through as they
# are -- RawExtension, fieldsV1, a CRD's preserve-unknown object. The same
# check as a bare HashRef; its own name is what the k8s DSL reads to tell it
# from a string map. Deliberately not parameterizable: a map whose values
# have a type is HashRef[X], and Opaque[X] dies rather than meaning that.
# The generator is there only to refuse: without one, Type::Library gives
# the exported Opaque an empty prototype, and Opaque[Str] would be a Perl
# syntax error that never names the type.
declare Opaque, as HashRef,
    constraint_generator => sub {
        Error::TypeTiny::croak('Opaque takes no parameters: it is the free map; '
            . 'declare a map with typed values as HashRef[...]');
    };

# Core V1 Types
class_type 'Pod', { class => 'IO::K8s::Api::Core::V1::Pod' };
class_type 'PodSpec', { class => 'IO::K8s::Api::Core::V1::PodSpec' };
class_type 'PodStatus', { class => 'IO::K8s::Api::Core::V1::PodStatus' };
class_type 'Container', { class => 'IO::K8s::Api::Core::V1::Container' };
class_type 'Service', { class => 'IO::K8s::Api::Core::V1::Service' };
class_type 'ServiceSpec', { class => 'IO::K8s::Api::Core::V1::ServiceSpec' };
class_type 'ConfigMap', { class => 'IO::K8s::Api::Core::V1::ConfigMap' };
class_type 'Secret', { class => 'IO::K8s::Api::Core::V1::Secret' };
class_type 'Namespace', { class => 'IO::K8s::Api::Core::V1::Namespace' };
class_type 'Node', { class => 'IO::K8s::Api::Core::V1::Node' };
class_type 'PersistentVolume', { class => 'IO::K8s::Api::Core::V1::PersistentVolume' };
class_type 'PersistentVolumeClaim', { class => 'IO::K8s::Api::Core::V1::PersistentVolumeClaim' };

# Apps V1 Types
class_type 'Deployment', { class => 'IO::K8s::Api::Apps::V1::Deployment' };
class_type 'DeploymentSpec', { class => 'IO::K8s::Api::Apps::V1::DeploymentSpec' };
class_type 'ReplicaSet', { class => 'IO::K8s::Api::Apps::V1::ReplicaSet' };
class_type 'StatefulSet', { class => 'IO::K8s::Api::Apps::V1::StatefulSet' };
class_type 'DaemonSet', { class => 'IO::K8s::Api::Apps::V1::DaemonSet' };

# Batch V1 Types
class_type 'Job', { class => 'IO::K8s::Api::Batch::V1::Job' };
class_type 'JobSpec', { class => 'IO::K8s::Api::Batch::V1::JobSpec' };
class_type 'JobStatus', { class => 'IO::K8s::Api::Batch::V1::JobStatus' };
class_type 'CronJob', { class => 'IO::K8s::Api::Batch::V1::CronJob' };
class_type 'CronJobSpec', { class => 'IO::K8s::Api::Batch::V1::CronJobSpec' };

# Networking V1 Types
class_type 'Ingress', { class => 'IO::K8s::Api::Networking::V1::Ingress' };
class_type 'IngressSpec', { class => 'IO::K8s::Api::Networking::V1::IngressSpec' };
class_type 'NetworkPolicy', { class => 'IO::K8s::Api::Networking::V1::NetworkPolicy' };

# RBAC V1 Types
class_type 'Role', { class => 'IO::K8s::Api::Rbac::V1::Role' };
class_type 'RoleBinding', { class => 'IO::K8s::Api::Rbac::V1::RoleBinding' };
class_type 'ClusterRole', { class => 'IO::K8s::Api::Rbac::V1::ClusterRole' };
class_type 'ClusterRoleBinding', { class => 'IO::K8s::Api::Rbac::V1::ClusterRoleBinding' };

# Meta V1 Types
class_type 'ObjectMeta', { class => 'IO::K8s::Apimachinery::Pkg::Apis::Meta::V1::ObjectMeta' };
class_type 'LabelSelector', { class => 'IO::K8s::Apimachinery::Pkg::Apis::Meta::V1::LabelSelector' };
class_type 'Status', { class => 'IO::K8s::Apimachinery::Pkg::Apis::Meta::V1::Status' };

# API Extensions Types
class_type 'CustomResourceDefinition', { class => 'IO::K8s::ApiextensionsApiserver::Pkg::Apis::Apiextensions::V1::CustomResourceDefinition' };

# Export tags
our %EXPORT_TAGS = (
    k8s_scalars => [qw( IntOrStr Quantity Time )],
    k8s_maps => [qw( Opaque )],
    core => [qw( Pod PodSpec PodStatus Container Service ServiceSpec
                 ConfigMap Secret Namespace Node
                 PersistentVolume PersistentVolumeClaim )],
    apps => [qw( Deployment DeploymentSpec ReplicaSet StatefulSet DaemonSet )],
    batch => [qw( Job JobSpec JobStatus CronJob CronJobSpec )],
    networking => [qw( Ingress IngressSpec NetworkPolicy )],
    rbac => [qw( Role RoleBinding ClusterRole ClusterRoleBinding )],
    meta => [qw( ObjectMeta LabelSelector Status )],
);

$EXPORT_TAGS{all} = [ map { @$_ } values %EXPORT_TAGS ];

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Types - Type::Tiny type library for Kubernetes resources

=head1 VERSION

version 1.114

=head1 SYNOPSIS

    package My::Deployer;
    use Moo;
    use IO::K8s::Types qw( :core :batch ArrayRef );

    has pod => (
        is => 'ro',
        isa => Pod,
    );

    has jobs => (
        is => 'ro',
        isa => ArrayRef[Job],
    );

=head1 DESCRIPTION

This module provides Type::Tiny type constraints for all major Kubernetes
resource types. Types can be imported individually or by category using
export tags.

The library extends L<Types::Standard>, so every Types::Standard type
(C<Str>, C<Int>, C<ArrayRef>, C<HashRef>, ...) can be imported from it by
name, as in C<ArrayRef> above. The export tags below cover only the
Kubernetes types; the Types::Standard names are not part of any tag and
are imported by name.

=head1 KUBERNETES SCALAR TYPES

=head2 IntOrStr

A C<Str> constraint for fields Kubernetes declares as C<int-or-string>
(ports, C<maxUnavailable>). A Perl number or string is accepted; on
serialization an integer-looking value (all digits, so C<8080> and C<'8080'>)
goes out as a JSON number, anything else (C<'25%'>, C<'http'>) as the string
it is.

=head2 Quantity

A C<Str> constraint for Kubernetes resource quantities (C<500m>, C<2Gi>,
C<1.5>, C<1e3>). The value is an optionally signed decimal number followed
by at most one suffix: a binary suffix (C<Ki Mi Gi Ti Pi Ei>), a decimal
suffix (C<n u m k M G T P E>) or a decimal exponent (C<e3>, C<E-2>). Since
1.108 the C<n> and C<u> suffixes are accepted. Anything else is refused
with C<Value '...' is not a valid Kubernetes Quantity>. Quantity values
always serialize as JSON strings (since 1.109), so C<< cpu => 1 >> is
written as C<"1">.

=head2 Time

A C<Str> constraint for RFC3339 timestamps
(C<2026-01-31T12:30:00Z>, C<2026-01-31T12:30:00.123+01:00>): date and time
separated by C<T>, optional fractional seconds, and a C<Z> or C<+hh:mm> /
C<-hh:mm> offset. Anything else is refused with C<Value '...' is not a valid
RFC3339 timestamp>. Time values always serialize as JSON strings (since
1.109).

=head2 Opaque

The free map; see C<:k8s_maps> below.

=head1 EXPORT TAGS

=over 4

=item :k8s_scalars

IntOrStr, Quantity, Time

=item :k8s_maps

Opaque -- the free map: any hash, values untyped. Not parameterizable; a
map with typed values is C<HashRef[...]>.

=item :core

Pod, PodSpec, PodStatus, Container, Service, ServiceSpec, ConfigMap, Secret,
Namespace, Node, PersistentVolume, PersistentVolumeClaim

=item :apps

Deployment, DeploymentSpec, ReplicaSet, StatefulSet, DaemonSet

=item :batch

Job, JobSpec, JobStatus, CronJob, CronJobSpec

=item :networking

Ingress, IngressSpec, NetworkPolicy

=item :rbac

Role, RoleBinding, ClusterRole, ClusterRoleBinding

=item :meta

ObjectMeta, LabelSelector, Status

=item :all

Every type of the tags above

=back

=head1 SEE ALSO

L<IO::K8s>, L<Type::Tiny>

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
