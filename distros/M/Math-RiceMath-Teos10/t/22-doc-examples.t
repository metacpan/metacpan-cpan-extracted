package main;

use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use FindBin    qw($Bin);
use File::Temp qw(tempfile);
require Test2::V0;
Test2::V0->import;

# Given each perl block of docs/perl.md that a text block follows, when the block runs,
# then its printed output equals the text block.
my $path = "$Bin/../../docs/perl.md";
if ( !-f $path ) {
    Test2::V0::plan( skip_all => 'repository checkout required' );
}
open my $fh, '<', $path or croak "Cannot open $path: $!";
local $/ = undef;
my $page = <$fh>;
close $fh or croak "Cannot close $path: $!";
$page =~ s/\n\#\#\ Technical\ notes.*\z//xms;

my $count = 0;
while ( $page =~ /```perl\n((?:(?!```).)*)```\n\s*```text\n((?:(?!```).)*)```/gxms ) {
    my ( $code, $want ) = ( $1, $2 );
    $count++;
    my ( $tmp, $name ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$tmp} $code;
    close $tmp or croak "Cannot close $name: $!";
    open my $pipe, '-|', $^X, "-I$Bin/../lib", $name or croak "Cannot run: $!";
    my $got = <$pipe>;
    close $pipe;
    $got //= q{};
    is( $got, $want, "example $count output" );
}
ok( $count >= 30, "found $count examples" );
Test2::V0::done_testing();

1;
