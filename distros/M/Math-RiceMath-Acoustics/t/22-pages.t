package main;
use 5.020;
use strict;
use warnings;
use Cwd        qw(abs_path);
use Carp       qw(croak);
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use Test2::V0;
use Math::RiceMath::Acoustics ();

plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

# Given each function section of the guide, when its example runs, then the output equals the block after it.
my $path = "$Bin/../../docs/perl.md";
open my $file, '<', $path or croak "Cannot open $path: $!";
my $document = do { local $/ = undef; <$file> };
close $file or croak "Cannot close $path: $!";

my $lib   = abs_path("$Bin/../lib");
my $count = 0;
my %seen;
my $head   = qr/^\#\#\#[ ]`(\w+)`\n.*?/xms;
my $code   = qr/^```perl\n(.*?)^```\n\n/xms;
my $output = qr/```text\n(.*?)^```$/xms;
while ( $document =~ /$head$code$output/xmsg ) {
    my ( $name, $source, $expected ) = ( $1, $2, $3 );
    $count++;
    $seen{$name} = 1;
    my ( $handle, $name_file )
        = tempfile( 'pageXXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
    print {$handle} $source or croak "Cannot write $name_file: $!";
    close $handle           or croak "Cannot close $name_file: $!";
    open my $run, '-|', $^X, '-I', $lib, $name_file or croak "Cannot run $name: $!";
    my $actual = do { local $/ = undef; <$run> };
    ok( close($run), "$name example exits successfully" );
    is( $actual, $expected, "$name example output equals the page" );
    like( $source, qr/qw\(\Q$name\E\)/xms, "$name example imports the function" );
}
ok( $count >= 35, 'every function section has an example' );
for my $name (qw(speed_of_sound_air db_sum band_edges decay_time frequency_weighting)) {
    ok( $seen{$name}, "$name section found" );
}
done_testing;
1;
