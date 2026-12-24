#!/usr/bin/env perl
use Test2::V0;
use Alien::Libgit2;
use File::Copy qw( copy );
use File::Spec;
use File::Temp qw( tempdir );

# libgit2 writes the variables of its libgit2.pc in double quotes
# (prefix="C:/..."). Where no pkg-config program exists (Windows) the gather
# step reads that file with PkgConfig.pm, which keeps the quotes in a
# prefix/dir variable and escapes them in the flags; Alien::Base's Windows
# split then leaves -I\C:/.../include\ . Both are plain perl, so the Windows
# path is replayed here on any platform: read the installed libgit2.pc with
# PkgConfig.pm and split the result the way Alien::Base does under MSWin32.
#
# libgit2.pc names the final install prefix, which need not exist yet: the
# tests run from blib. The flags are therefore compared with that prefix, and
# the directories are looked up in the share tree the test runs against.

plan skip_all => 'a system libgit2 installs no libgit2.pc of its own'
    unless Alien::Libgit2->install_type eq 'share';
plan skip_all => 'PkgConfig.pm is not installed'
    unless eval { require PkgConfig; 1 };

my $pc = File::Spec->catfile( Alien::Libgit2->dist_dir, qw( lib pkgconfig libgit2.pc ) );
ok( -f $pc, 'the share install carries libgit2.pc' ) or BAIL_OUT("no $pc");

my $text = do { local ( @ARGV, $/ ) = $pc; <> };
my ($prefix) = $text =~ /^prefix=(.*?)[ \t\r]*$/m;
# A value with whitespace keeps its quotes in libgit2.pc; nothing else
# protects it, so there are no plain flags to ask for.
SKIP: {
skip 'the install prefix contains whitespace', 1 if $prefix =~ /\s/;

unlike( $text, qr/^\w+="[^"\s]*"/m, 'no variable of libgit2.pc is quoted needlessly' );

my $dir = tempdir( CLEANUP => 1 );
copy( $pc, File::Spec->catfile( $dir, 'libgit2.pc' ) ) or die "cannot copy $pc: $!";
my $pkg = PkgConfig->find( 'libgit2', search_path => [$dir] );
ok( !$pkg->errmsg, 'PkgConfig.pm reads libgit2.pc' )
    or diag $pkg->errmsg;

my @cflags = Alien::Libgit2->split_flags_windows( scalar $pkg->get_cflags );
my @libs   = Alien::Libgit2->split_flags_windows( scalar $pkg->get_ldflags );
diag "cflags: @cflags";
diag "libs:   @libs";

like( $prefix, qr{auto/share/dist/Alien-Libgit2\z}, 'the prefix is the share dir of the dist' );
for ( [ '-I', 'include', \@cflags ], [ '-L', 'lib', \@libs ] ) {
    my ( $flag, $sub, $flags ) = @$_;
    ok( ( grep { $_ eq "$flag$prefix/$sub" } @$flags ), "$flag names $sub below that prefix" )
        or diag "got: @$flags";
    ok( -d File::Spec->catdir( Alien::Libgit2->dist_dir, $sub ), "the share tree has $sub" );
}
ok( ( grep { $_ eq '-lgit2' } @libs ), '-lgit2 is among the libs' );
unlike( "@cflags @libs", qr/["\\]/, 'no quote or backslash is left in the flags' );
}

done_testing;
