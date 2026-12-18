package main;
use strict;
use warnings;
use FindBin    qw($Bin);
use File::Temp qw(tempfile);
use Test2::V0;
use lib "$Bin/../lib";

BEGIN {
    my $native = eval {
        require Math::RiceMath::Unitary::FFI;
        Math::RiceMath::Unitary::FFI::find_library();
        1;
    };
    if ( !$native ) {
        my ($why) = split /\n/x, "$@";
        plan( skip_all => "needs FFI::Platypus and the native library: $why" );
    }
}

# Given docs/perl.md, when each example runs, then its output equals the text block after it.
my $page = "$Bin/../../docs/perl.md";
plan( skip_all => 'repository checkout required' ) if !-f $page;
open my $in, '<', $page or die "cannot read $page\n";
my $text = do { local $/ = undef; <$in> };
close $in or die "cannot close $page\n";

my @pairs = $text =~ m{```perl\n((?:(?!```).)*?)```\n\n```text\n((?:(?!```).)*?)```}gsx;
ok( @pairs >= 2 * 28, 'the page has the example blocks' );

while (@pairs) {
    my ( $code, $want ) = splice @pairs, 0, 2;
    my ( $fh, $file ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$fh} $code;
    close $fh or die "cannot close $file\n";
    open my $run, '-|', "\"$^X\" \"-I$Bin/../lib\" \"$file\" 2>&1" or die "cannot run $file\n";
    my $got    = do { local $/ = undef; <$run> };
    my $closed = close $run;                        # an example may exit non-zero on purpose
    my $name   = ( split /\n/x, $code )[0] . ' ... ' . ( split /\n/x, $want )[0];
    is( $got, $want, $name );
}

done_testing;

1;
