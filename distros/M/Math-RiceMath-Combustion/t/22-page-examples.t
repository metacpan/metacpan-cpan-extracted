package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use autodie;
use English qw(-no_match_vars);
require Test2::V0;
Test2::V0->import();
use FindBin qw($Bin);
use File::Spec;
use File::Temp qw(tempdir);

# Given a tree outside a git clone, skip: the repository files are not there.
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

# Given a function section of docs/perl.md, when its example runs, then the output equals the text block after it.
my $path = File::Spec->catfile( $Bin, '..', '..', 'docs', 'perl.md' );
open my $handle, '<', $path or croak "Cannot read $path: $ERRNO";
local $INPUT_RECORD_SEPARATOR = undef;
my $document = <$handle>;
close $handle or croak "Cannot close $path: $ERRNO";

my $fence    = qr/^```/xms;
my $marker   = qr/(?:<!--[^\n]*-->\n\n)?/xms;
my @examples = $document
    =~ / ${fence}perl\n (.*?) ${fence}\n\nOutput:\n\n ${marker} ${fence}text\n (.*?) ${fence}\n /xmsg;
ok( scalar @examples >= 2 * 40, 'the page holds an example for each function' );
my @blocks = $document =~ /^```perl\n/gxms;
is( scalar @examples, 2 * scalar @blocks, 'every Perl example has an output block' );

my $lib   = File::Spec->catdir( $Bin, '..', 'lib' );
my $dir   = tempdir( CLEANUP => 1 );
my $count = 0;
while ( my ( $code, $want ) = splice @examples, 0, 2 ) {
    $count++;
    like( $code, qr/^use\ Math::RiceMath::Combustion/xms, "example $count imports the module" )
        if $code =~ /^use\ Math/xms;
    my $file = File::Spec->catfile( $dir, "example$count.pl" );
    open my $out, '>', $file or croak "Cannot write $file: $ERRNO";
    print {$out} $code or croak "Cannot write $file: $ERRNO";
    close $out         or croak "Cannot close $file: $ERRNO";
    open my $child, '-|', $EXECUTABLE_NAME, "-I$lib", $file or croak "Cannot run $file: $ERRNO";
    my $got = do { local $INPUT_RECORD_SEPARATOR = undef; <$child> };
    close $child or croak "Example $count failed: $ERRNO";
    is( $got, $want, "example $count prints the text of the page" );
}
done_testing();

1;
