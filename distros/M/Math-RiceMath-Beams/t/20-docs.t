#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use English    qw(-no_match_vars);
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use Test2::V0;

BEGIN {
    my $top = "$FindBin::Bin/../..";
    if ( !-e "$top/.git" )         { plan( skip_all => 'repository checkout required' ); }
    if ( !-f "$top/docs/perl.md" ) { plan( skip_all => 'docs/perl.md missing' ); }
}
use Math::RiceMath::Beams ();

sub read_text {
    my ($path) = @_;
    open my $file, '<', $path or croak "Cannot read $path: $OS_ERROR";
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$file> };
    close $file or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given the guide, when the example runs, then its source and each output line agree.
my $document = read_text("$Bin/../../docs/perl.md");
my $script   = "$Bin/../examples/example.pl";
my ($source) = $document =~ / ^ ```perl \n (.*?) ^ ``` $ /xmsg;
is( $source, read_text($script), 'documented Perl block equals the example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( undef, $output_block ) = split /\Q$marker\E/xms, $document, 2;
my ($expected) = ( $output_block // q{} ) =~ /\A \n ```text \n (.*?) ^ ``` $ /xms;
ok( defined $expected, 'expected output marker has a text block' );

# The example runs need the C library: without it, this group skips with the reason.
my $no_library
    = eval { Math::RiceMath::Beams::FFI::find_library(); 1 }
    ? q{}
    : 'C library not installed: set RICEMATH_BEAMS_LIB';
subtest 'example runs' => \&example_runs;

sub example_runs {
    plan( skip_all => $no_library ) if $no_library;
    open my $program, '-|', $EXECUTABLE_NAME, '-I', "$Bin/../lib", $script
        or croak "Cannot run example: $OS_ERROR";
    my @actual = <$program>;
    ok( close $program, 'example exits successfully' );
    my @expected = split /\n/xms, $expected // q{};
    chomp @actual;
    is( scalar @actual, scalar @expected, 'example output line count' );

    for my $index ( 0 .. $#expected ) {
        is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
    }

# Given the function sections, when each example runs, then its output equals the text block after it.
    my $examples = 0;
    my $body     = qr/ (?: (?! ``` ) . )*? /xms;
    while ( $document =~ / ^ ```perl \n ($body) \n ``` \n \n ```text \n ($body) \n ``` $ /xmsg ) {
        my ( $code,   $want ) = ( $1, $2 );
        my ( $handle, $name ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
        print {$handle} $code, "\n" or croak "Cannot write $name: $OS_ERROR";
        close $handle or croak "Cannot close $name: $OS_ERROR";
        open my $run, '-|', $EXECUTABLE_NAME, '-I', "$Bin/../lib", $name
            or croak "Cannot run function example: $OS_ERROR";
        my $got = do { local $INPUT_RECORD_SEPARATOR = undef; <$run> };
        ok( close $run, 'function example exits successfully' );
        $got =~ s/\n\z//xms;
        is( $got, $want, 'function example output ' . ( $examples + 1 ) );
        $examples++;
    }
    cmp_ok( $examples, q{>=}, 12, 'every function section has a checked example' );
    return;
}

# Given the public exports, when the guide is checked, then every name is documented.
for my $name (@Math::RiceMath::Beams::EXPORT_OK) {
    like( $document, qr/\b\Q$name\E\b/xms, "guide documents $name" );
}

done_testing;
