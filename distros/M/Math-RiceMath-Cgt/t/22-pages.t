#!/usr/bin/env perl

use strict;
use warnings;

use Carp    qw(croak);
use Cwd     qw(abs_path);
use English qw(-no_match_vars);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);

# Load at runtime so perl -c also works without the optional test dependency.
require Test2::V0;
Test2::V0->import;

my $dist = abs_path( File::Spec->catdir( $Bin, q{..} ) );
my $doc  = File::Spec->catfile( $dist, q{..}, q{docs}, q{perl.md} );
plan( skip_all => 'repository checkout required' ) if !-f $doc;
open my $in, q{<}, $doc or croak "Cannot open $doc: $OS_ERROR";
local $INPUT_RECORD_SEPARATOR = undef;
my $text = <$in>;
close $in or croak "Cannot close $doc: $OS_ERROR";

# Only the part before the technical notes holds page examples.
my ($page) = split m{^\#\#\sTechnical\snotes}xms, $text;

my $count = 0;
while ( $page =~ m{^```perl\n(.*?)^```\n\s*^```text\n(.*?)^```}xmsg ) {
    my ( $code, $want ) = ( $1, $2 );
    $count++;
    my ( $fh, $file ) = tempfile( SUFFIX => q{.pl}, UNLINK => 1 );

    # A short example gets the import line; a full program has its own.
    if ( $code !~ m{^use\sMath::RiceMath}xms ) {
        $code
            = q{use strict; use warnings; use Math::RiceMath::Cgt; use Math::RiceMath::Cgt::Dyadic; BEGIN { Math::RiceMath::Cgt->import(grep { /\A[a-z_0-9]+\z/ } @Math::RiceMath::Cgt::EXPORT_OK) }}
            . "\n"
            . $code;
    }
    print {$fh} $code;
    close $fh or croak "Cannot close $file: $OS_ERROR";
    my $lib = File::Spec->catdir( $dist, q{lib} );
    open my $pipe, q{-|}, $EXECUTABLE_NAME, q{-I}, $lib, $file
        or croak "Cannot run example $count: $OS_ERROR";
    my $got = <$pipe>;
    close $pipe;
    is( $got, $want, "example $count prints the block after it" );
}
ok( $count >= 40, "the page has at least 40 examples (found $count)" );
done_testing();
