package TestInode;
use strict;
use warnings;

# k386: an old perl on Windows (seen: Strawberry 5.32) reports inode 0 for
# every file, so a comparison of inodes proves nothing there -- "same" passes
# for any two files and "different" never does. Both are skipped then; what the
# second link of a chain holds, and the link count, carry the proof instead.

use Exporter qw( import );
use Test::More ();

our @EXPORT_OK = qw( is_ino isnt_ino );

my $NO_INODE = 'stat reports no inode numbers here (inode 0)';

sub is_ino {
    my ( $got, $want, $name ) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    SKIP: {
        Test::More::skip( $NO_INODE, 1 ) unless $want;
        Test::More::is( $got, $want, $name );
    }
    return;
}

sub isnt_ino {
    my ( $got, $was, $name ) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    SKIP: {
        Test::More::skip( $NO_INODE, 1 ) unless $was;
        Test::More::isnt( $got, $was, $name );
    }
    return;
}

1;
