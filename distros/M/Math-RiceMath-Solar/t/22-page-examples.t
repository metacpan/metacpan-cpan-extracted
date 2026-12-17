package main;

use 5.020;
use strict;
use warnings;
use Test2::V0;
use Cwd     qw(abs_path);
use Carp    qw(croak);
use FindBin qw($Bin);

plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git";
use File::Temp            qw(tempfile);
use Math::RiceMath::Solar ();

sub read_text {
    my ($path) = @_;
    open my $input, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$input> };
    close $input or croak "Cannot close $path: $!";
    return $text;
}

# Given each Perl block of docs/perl.md that a text block follows,
# when the block runs, then its output equals the text block.
my $document = read_text("$Bin/../../docs/perl.md");
my $library  = abs_path("$Bin/../lib");
my $count    = 0;
my $fence    = qr/^```/xms;
my $gap      = qr/\n\n(?:<!--[^\n]*-->\n\n)?/xms;
my $example  = qr/${fence}perl\n(.*?)${fence}${gap}${fence}text\n(.*?)${fence}/xms;
while ( $document =~ /$example/xmsg ) {
    my ( $code, $expected ) = ( $1, $2 );
    my $line = 1 + ( substr( $document, 0, $-[0] ) =~ tr/\n/\n/ );
    my ( $handle, $name ) = tempfile( 'page-example-XXXXXX', TMPDIR => 1, UNLINK => 1 );
    print {$handle} $code or croak "Cannot write $name: $!";
    close $handle         or croak "Cannot close $name: $!";
    open my $run, '-|', $^X, "-I$library", $name or croak "Cannot run example: $!";
    my $actual = do { local $/ = undef; <$run> };
    ok( close $run, "example at docs/perl.md line $line exits successfully" );
    is( $actual, $expected, "example at docs/perl.md line $line prints the text block" );
    $count++;
}
ok( $count > 50, "found $count examples" );
done_testing;
1;
