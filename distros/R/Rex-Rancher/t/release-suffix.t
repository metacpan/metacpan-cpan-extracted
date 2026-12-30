#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

use Rex::Rancher;

# k123: public classification for callers that must reject a version carrying
# the other Rancher distribution's release suffix.
is( release_suffix('v1.30.4+rke2r1'), 'rke2', 'RKE2 release suffix' );
is( release_suffix('v1.30.4+k3s1'),    'k3s',  'K3s release suffix' );
is( release_suffix('v1.30.4'),         undef,  'version without a release suffix' );
is( release_suffix('v1.30.4+vendor1'), undef,  'other suffix belongs to neither distribution' );
is( release_suffix('rke2r1'),          undef,  'suffix text alone is not a Kubernetes version' );

done_testing;
