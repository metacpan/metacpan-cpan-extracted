#!/usr/bin/env perl
# maint/crd-schema-audit.pl must compare the constraints of a scalar-valued
# hash (HashRef[...], CRD `additionalProperties: {pattern: ...}`) against the
# additionalProperties schema: the pattern a class puts on the hash values is
# the one the CRD puts on its values. A matching pattern is no finding, a
# pattern the CRD does not declare there is still PATTERN INVENTED, and a
# pattern the CRD declares but the class drops is PATTERN DROPPED.
#
# The script's only interface is the CLI (--provider, --dir, --lib); the
# fixture is a provider named VolumeSnapshot shadowed from a temp --lib plus
# one CRD manifest under a temp --dir. No network, no cluster.
use strict;
use warnings;
use Test::More;
use File::Path qw( make_path );
use File::Spec;
use File::Temp qw( tempdir );
use FindBin;

my $root   = File::Spec->catdir($FindBin::Bin, '..');
my $script = $ENV{K198_AUDIT_SCRIPT} // File::Spec->catfile($root, 'maint', 'crd-schema-audit.pl');
my $real   = File::Spec->catdir($root, 'lib');

my $tmp = tempdir(CLEANUP => 1);
my $lib = File::Spec->catdir($tmp, 'lib');
my $dir = File::Spec->catdir($tmp, 'crd');

sub spew {
    my ($path, $text) = @_;
    my ($vol, $d) = File::Spec->splitpath($path);
    make_path(File::Spec->catpath($vol, $d, q{}));
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} $text;
    close $fh or die "$path: $!";
}

spew("$lib/IO/K8s/VolumeSnapshot.pm", <<'PM');
package IO::K8s::VolumeSnapshot;
use Moo;
with 'IO::K8s::Role::ResourceMap';
sub resource_map { { Widget => 'VolumeSnapshot::V1::Widget' } }
1;
PM

spew("$lib/IO/K8s/VolumeSnapshot/V1/Widget.pm", <<'PM');
package IO::K8s::VolumeSnapshot::V1::Widget;
use IO::K8s::APIObject
    api_version     => 'example.com/v1',
    resource_plural => 'widgets';
k8s limits  => HashRef[Str], { pattern => qr/^[a-z]+$/ };
k8s invent  => HashRef[Str], { pattern => qr/^[0-9]+$/ };
k8s dropped => HashRef[Str];
1;
PM

spew("$dir/widgets.yaml", <<'YAML');
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata:
  name: widgets.example.com
spec:
  group: example.com
  names:
    kind: Widget
    plural: widgets
  versions:
    - name: v1
      schema:
        openAPIV3Schema:
          type: object
          properties:
            limits:
              type: object
              additionalProperties:
                type: string
                pattern: '^[a-z]+$'
            invent:
              type: object
              additionalProperties:
                type: string
            dropped:
              type: object
              additionalProperties:
                type: string
                pattern: '^[a-z]+$'
YAML

my $out = qx{"$^X" "-I$real" "$script" --provider VolumeSnapshot --dir "$dir" --lib "$lib" 2>&1};

unlike $out, qr/skipped:|Can't locate|Error/, 'the fixture provider loaded and the audit ran'
    or diag $out;
unlike $out, qr/Widget\(v1\)\.limits\s/,
    'a hash-value pattern equal to additionalProperties.pattern is no finding'
    or diag $out;
like $out, qr/^\s*Widget\(v1\)\.invent\s+PATTERN INVENTED\s/m,
    'a hash-value pattern the CRD does not declare is still PATTERN INVENTED'
    or diag $out;
like $out, qr/^\s*Widget\(v1\)\.dropped\s+PATTERN DROPPED\s/m,
    'a hash-value pattern the CRD declares and the class drops is PATTERN DROPPED'
    or diag $out;
like $out, qr/--- 2 finding\(s\)/, 'exactly those two findings'
    or diag $out;

done_testing;
