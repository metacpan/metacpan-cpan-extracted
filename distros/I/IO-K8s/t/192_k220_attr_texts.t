#!/usr/bin/env perl
# k220: the =attr texts follow the v1.37.4 descriptions. Three that had
# drifted: ReplicaSetSpec.replicas (still named replicationcontroller),
# DeploymentStatus.terminatingReplicas (missed the feature-gate wording) and
# RollingUpdateDaemonSet.maxSurge (the "immediatedly" typo).
use strict;
use warnings;
use Test::More;
use FindBin;
use Path::Tiny qw(path);

sub attr_text {
    my ($class, $attr) = @_;
    (my $rel = $class) =~ s{::}{/}g;
    my $src = path("$FindBin::Bin/../lib/$rel.pm")->slurp_utf8;
    # source tree: "=attr NAME" ... "=cut"; woven build: "=head2 NAME" ...
    # up to the next "=" directive at line start (or end of file).
    $src =~ /^=(?:attr|head2) \Q$attr\E\n\n(.*?)\n+(?=^=|\z)/ms or return undef;
    return $1;
}

my $replicas = attr_text('IO::K8s::Api::Apps::V1::ReplicaSetSpec', 'replicas');
ok(defined $replicas, "ReplicaSetSpec.replicas text found") or BAIL_OUT("attr text not found");
like($replicas, qr/number of desired pods/, 'ReplicaSetSpec.replicas speaks of pods');
unlike($replicas, qr/replicationcontroller/, 'ReplicaSetSpec.replicas no longer points at replicationcontroller');

my $term = attr_text('IO::K8s::Api::Apps::V1::DeploymentStatus', 'terminatingReplicas');
ok(defined $term, "DeploymentStatus.terminatingReplicas text found");
like($term,
    qr/requires enabling DeploymentReplicaSetTerminatingReplicas feature \(enabled by default\)/,
    'DeploymentStatus.terminatingReplicas carries the current beta paragraph');

my $surge = attr_text('IO::K8s::Api::Apps::V1::RollingUpdateDaemonSet', 'maxSurge');
ok(defined $surge, "RollingUpdateDaemonSet.maxSurge text found");
like($surge, qr/immediately created/, 'RollingUpdateDaemonSet.maxSurge has the typo fixed');
unlike($surge, qr/immediatedly/, 'and no longer the misspelling');

done_testing;
