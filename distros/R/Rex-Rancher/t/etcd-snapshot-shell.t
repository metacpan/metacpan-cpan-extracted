#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# -----------------------------------------------------------------------------
# The snapshot listing under a real shell, through Rex's local exec: a
# snapshot directory that is a symlink (a data disk mounted elsewhere) has to
# be listed like any other. Only reads, in a temporary directory.
# -----------------------------------------------------------------------------

use File::Temp qw( tempdir );
use Rex::Rancher::Etcd ();

plan skip_all => 'needs /bin/sh and symlinks'
  if $^O eq 'MSWin32' || !-x '/bin/sh' || !eval { symlink '', ''; 1 };

my $tmp = tempdir( CLEANUP => 1 );
mkdir "$tmp/real" or die "$tmp/real: $!";
for my $f (qw( ocp-node1-1 other-node1-1 )) {
  open my $fh, '>', "$tmp/real/$f" or die "$f: $!";
  close $fh;
}
symlink "$tmp/real", "$tmp/link" or die "symlink: $!";

for my $dir ( "$tmp/real", "$tmp/link" ) {
  is_deeply( [ Rex::Rancher::Etcd::_list_snapshots( $dir, 'ocp' ) ], [ "$dir/ocp-node1-1" ],
    ( -l $dir ? 'a symlinked' : 'a plain' ) . ' snapshot directory: the NAME-* file' );
}

is_deeply( [ Rex::Rancher::Etcd::_list_snapshots( "$tmp/none", 'ocp' ) ], [], 'no directory: none' );

done_testing;
