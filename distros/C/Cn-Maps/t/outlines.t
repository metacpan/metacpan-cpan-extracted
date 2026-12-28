# The outlines stored in the module are the files that us-atlas 3.0.1 published. The SHA-256s are
# of https://cdn.jsdelivr.net/npm/us-atlas@3.0.1/NAME, downloaded and hashed on 2026-12-27.
require 5.014;
use strict;
use warnings FATAL => 'all';
use Digest::SHA qw(sha256_hex);
use Test::More;
use Cn::Maps;

my %sha = (
	'states-albers-10m.json'   => '6e7bb086a3c791490361968a3094f377f7726c5d0c4900fec03cc42db2305a3d',
	'counties-albers-10m.json' => 'a674dfa31b625e92635f32684a61ae135b05a91507f17f2d5164833237fecf46',
);
foreach my $name (sort keys %sha) {
	is(sha256_hex(Cn::Maps::_stored_file($name)), $sha{$name}, "$name is unchanged");
}
done_testing;
