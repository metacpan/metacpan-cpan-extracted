#!/usr/bin/env perl
# The k3s CRDs (k3s-io/api v0.2.1 for k3s.cattle.io, k3s-io/helm-controller
# v0.17.11 for helm.cattle.io, as vendored by k3s v1.37.3+k3s1) do not require
# .spec on any of the four Kinds; only ETCDSnapshotFile's spec requires
# location, nodeName and snapshotName. Literals from the manifests under
# pkg/crds/yaml/generated; no network needed.
use strict;
use warnings;
use Test::More;

use IO::K8s;
use IO::K8s::K3s;

my $k8s = IO::K8s->new(with => ['IO::K8s::K3s']);

sub required_of {
    my ($class) = @_;
    eval "require $class" or die $@;
    my $reg = $IO::K8s::Resource::_attr_registry{$class};
    return [ sort grep { $reg->{$_}{required} } keys %$reg ];
}

for my $kind (qw(Addon ETCDSnapshotFile HelmChart HelmChartConfig)) {
    is_deeply(required_of("IO::K8s::K3s::V1::$kind"), [], "$kind does not require spec");
    my $class = $k8s->expand_class($kind);
    my $crd_spec = $class->to_crd->TO_JSON->{spec}{versions}[0]{schema}{openAPIV3Schema};
    ok(!grep({ $_ eq 'spec' } @{ $crd_spec->{required} || [] }), "$kind CRD schema leaves spec optional");
}

is_deeply(required_of('IO::K8s::K3s::V1::ETCDSnapshotSpec'), [qw(location nodeName snapshotName)],
    'ETCDSnapshotFile spec keeps its three required fields');

my $hc = $k8s->new_object('HelmChart', metadata => { name => 'x', namespace => 'kube-system' });
my $re = $k8s->inflate($k8s->object_to_json($hc));
isa_ok($re, 'IO::K8s::K3s::V1::HelmChart', 'a HelmChart without spec inflates');
ok(!defined $re->spec, 'spec stays unset');

done_testing;
