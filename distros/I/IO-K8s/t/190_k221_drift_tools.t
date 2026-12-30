#!/usr/bin/env perl
# k221: the two drift tools report what they used to miss.
#
# spec-drift-check: required-ness in BOTH directions and field types against
# the registry (coverage mode), and "now optional" plus type changes between
# two upstream specs (compare mode). crd-drift-check: nested spec fields and
# loosened/tightened required, not only the top-level spec fields.
#
# Both scripts run their main body on load, so each test drives the real
# script as a subprocess against a small local fixture -- no network.
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use Symbol qw(gensym);
use FindBin;
use JSON::PP;
use Path::Tiny qw(path);

my $maint = "$FindBin::Bin/../maint";
my $lib   = "$FindBin::Bin/../lib";

# No shell string: cmd.exe knows neither '...' quoting nor /dev/null, and the
# list form of a piped open is not implemented on Win32 perl. open3 with a
# list and a separate stderr handle (house pattern, see t/92) works on both.
# stdout is read to EOF before stderr; this can only stall if a script wrote
# more than a pipe buffer to stderr, which these tools do not (they print a
# short warning at most).
sub run_json {
  my (@cmd) = @_;
  my $stderr = gensym;
  my $pid = open3(undef, my $stdout, $stderr, $^X, "-I$lib", @cmd);
  # Windows children end lines in CRLF; :crlf reads them back as newlines.
  binmode $_, ':crlf' for $stdout, $stderr;
  my ($out, $err) = do { local $/; (scalar <$stdout>, scalar <$stderr>) };
  waitpid $pid, 0;
  my $exit = $? >> 8;
  my $report = eval { JSON::PP->new->decode($out // '') };
  fail("report is JSON (exit $exit): $@" . ($err ? "stderr: $err" : '')) unless $report;
  return $report;
}

my $dir = tempdir(CLEANUP => 1);

subtest 'spec-drift-check compare: now optional and type change' => sub {
  my $def = sub {
    my ($props, $required) = @_;
    return { definitions => { 'io.k8s.api.core.v1.Thing' => {
      type => 'object', properties => $props, required => $required } } };
  };
  path($dir, 'a.json')->spew_utf8(JSON::PP->new->encode($def->(
    { a => { type => 'string' }, b => { type => 'string' }, c => { type => 'string' } }, ['b'])));
  path($dir, 'b.json')->spew_utf8(JSON::PP->new->encode($def->(
    { a => { type => 'string' }, b => { type => 'string' }, c => { type => 'integer' } }, [])));
  my $r = run_json("$maint/spec-drift-check.pl", '--from', "$dir/a.json", '--to', "$dir/b.json", '--format', 'json');
  is_deeply($r->{now_optional_field}, [['io.k8s.api.core.v1.Thing', 'b (was required)']],
    'a field that stopped being required is reported');
  is_deeply($r->{type_change}, [['io.k8s.api.core.v1.Thing', 'c (str -> int)']],
    'a field whose type changed is reported');
};

subtest 'spec-drift-check coverage: required both ways and type against the registry' => sub {
  # LocalObjectReference ships name as optional; ConfigMapKeySelector ships
  # key as required and optional as a boolean. The fixture flips the first to
  # required, the second to optional and types `optional` as a string. Both
  # fields keep these roles in real upstream, so the test does not move when
  # required-ness elsewhere is synced.
  path($dir, 'cov.json')->spew_utf8(JSON::PP->new->encode({ definitions => {
    'io.k8s.api.core.v1.LocalObjectReference' => {
      type => 'object', required => ['name'],
      properties => { name => { type => 'string' } },
    },
    'io.k8s.api.core.v1.ConfigMapKeySelector' => {
      type => 'object',
      properties => { key => { type => 'string' }, name => { type => 'string' },
                      optional => { type => 'string' } },
    },
  } }));
  my $r = run_json("$maint/spec-drift-check.pl", '--spec', "$dir/cov.json", '--format', 'json');
  my $lor = 'IO::K8s::Api::Core::V1::LocalObjectReference';
  my $cms = 'IO::K8s::Api::Core::V1::ConfigMapKeySelector';
  is_deeply([ map { $_->[2] } grep { $_->[0] eq $lor } @{ $r->{required_perl_optional} } ],
    ['name'], 'upstream required, Perl optional is reported');
  is_deeply([ map { $_->[2] } grep { $_->[0] eq $cms } @{ $r->{required_perl_extra} } ],
    ['key'], 'Perl required, upstream optional is reported');
  is_deeply([ grep { $_->[0] eq $cms } @{ $r->{type_mismatch} } ],
    [[ $cms, 'io.k8s.api.core.v1.ConfigMapKeySelector', 'optional', 'str', 'bool' ]],
    'a type disagreement is reported with both shapes');
};

subtest 'crd-drift-check: nested fields and required' => sub {
  my $crd = path($dir, 'crd');
  $crd->mkpath;
  $crd->child('vsc.yaml')->spew_utf8(<<'YAML');
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata:
  name: volumesnapshotcontents.snapshot.storage.k8s.io
spec:
  group: snapshot.storage.k8s.io
  names:
    kind: VolumeSnapshotContent
    plural: volumesnapshotcontents
  scope: Cluster
  versions:
    - name: v1
      served: true
      storage: true
      schema:
        openAPIV3Schema:
          type: object
          properties:
            spec:
              type: object
              required: [source]
              properties:
                driver:
                  type: string
                source:
                  type: object
                  required: [snapshotHandle]
                  properties:
                    snapshotHandle:
                      type: string
                    volumeHandle:
                      type: string
                    brandNewField:
                      type: string
YAML
  my $r = run_json("$maint/crd-drift-check.pl", '--provider', 'VolumeSnapshot', '--dir', "$crd", '--format', 'json');
  my $p = $r->{providers}[0];
  my $gvk = 'snapshot.storage.k8s.io/v1/VolumeSnapshotContent';
  is_deeply([ map { $_->[2] } grep { $_->[0] eq $gvk } @{ $p->{missing_field} } ],
    ['source.brandNewField'], 'a nested field upstream has and the class lacks is reported by path');
  my %req = map { $_->[2] => $_->[3] } grep { $_->[0] eq $gvk } @{ $p->{required_differs} };
  is($req{'source.snapshotHandle'}, 'upstream required, Perl optional',
    'a nested field upstream requires and the class does not is reported');
  is($req{driver}, 'Perl required, upstream optional',
    'a field the class requires and upstream does not is reported');
};

subtest 'crd-drift-check: exceptions reach the nested walk and the extra version' => sub {
  my $crd = path($dir, 'crd-exc');
  $crd->mkpath;
  my $schema = <<'YAML';
          type: object
          properties:
            spec:
              type: object
              required: [source]
              properties:
                driver:
                  type: string
                source:
                  type: object
                  required: [snapshotHandle]
                  properties:
                    snapshotHandle:
                      type: string
                    volumeHandle:
                      type: string
                    brandNewField:
                      type: string
YAML
  $crd->child('vsc.yaml')->spew_utf8(<<"YAML");
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata:
  name: volumesnapshotcontents.snapshot.storage.k8s.io
spec:
  group: snapshot.storage.k8s.io
  names:
    kind: VolumeSnapshotContent
    plural: volumesnapshotcontents
  scope: Cluster
  versions:
    - name: v1
      served: true
      storage: true
      schema:
        openAPIV3Schema:
$schema    - name: v1beta99
      served: true
      storage: false
      schema:
        openAPIV3Schema:
$schema
YAML
  my $gvk  = 'snapshot.storage.k8s.io/v1/VolumeSnapshotContent';
  my $gvk2 = 'snapshot.storage.k8s.io/v1beta99/VolumeSnapshotContent';
  my $run = sub {
    my ($yaml) = @_;
    my $ex = path($dir, 'exc.yaml');
    $ex->spew_utf8($yaml);
    return run_json("$maint/crd-drift-check.pl", '--provider', 'VolumeSnapshot', '--dir', "$crd",
      '--exceptions', "$ex", '--format', 'json')->{providers}[0];
  };

  my $p = $run->("ignore_missing_kinds: []\n");
  is_deeply([ map { $_->[0] } @{ $p->{missing_kind} } ], [$gvk2],
    'without an exception the extra upstream version is a missing Kind');

  $p = $run->(<<'YAML');
ignore_missing_kinds:
  - provider: VolumeSnapshot
    gvk: snapshot.storage.k8s.io/v1beta99/VolumeSnapshotContent
    reason: test
YAML
  is_deeply($p->{missing_kind}, [], 'ignore_missing_kinds drops the Kind from the report');
  is_deeply([ grep { $_->[0] eq 'ignore_missing_kinds' } @{ $p->{suppressed} } ],
    [[ 'ignore_missing_kinds', $gvk2, 'test' ]], 'and lists it as suppressed');
  is_deeply([ map { $_->[2] } grep { $_->[0] eq $gvk } @{ $p->{missing_field} } ],
    ['source.brandNewField'], 'the shipped version still has its nested findings');
  is_deeply([ grep { $_->[0] eq $gvk2 } @{ $p->{missing_field} } ], [],
    'the excepted version has no nested findings');

  $p = $run->(<<'YAML');
ignore_missing_fields:
  - provider: VolumeSnapshot
    gvk: snapshot.storage.k8s.io/v1/VolumeSnapshotContent
    field: source.brandNewField
    reason: test
YAML
  is_deeply([ grep { $_->[0] eq $gvk } @{ $p->{missing_field} } ], [],
    'ignore_missing_fields hides a nested path');
  is_deeply([ map { $_->[1] } grep { $_->[0] eq 'ignore_missing_fields' } @{ $p->{suppressed} } ],
    ["$gvk.source.brandNewField"], 'and lists the nested path as suppressed');
};

done_testing;
