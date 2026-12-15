#!/usr/bin/env perl

use strict;
use warnings;

use Carp qw(croak);

use Cwd     qw(abs_path);
use English qw(-no_match_vars);
use File::Spec;
use FindBin qw($Bin);

# Load at runtime so perl -c also works without the optional test dependency.
require Test2::V0;
Test2::V0->import;

my $dist   = abs_path( File::Spec->catdir( $Bin, q{..} ) );
my $script = File::Spec->catfile( $dist, q{examples}, q{example.pl} );
my $doc    = File::Spec->catfile( $dist, q{..}, q{docs}, q{perl.md} );
plan( skip_all => 'repository checkout required' ) if !-f $doc;
my $marker = q{<!-- expected output of perl/examples/example.pl -->};

sub slurp {
    my ($path) = @_;
    open my $fh, q{<}, $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# The text of the first fenced block of the given kind that follows the start offset.
sub block_after {
    my ( $text, $start, $kind ) = @_;
    pos($text) = $start;
    return $text =~ m{\G .*? ^ ```\Q$kind\E \n (.*?) ^ ``` \s*? $}xmsgc ? $1 : undef;
}

my $doc_text    = slurp($doc);
my $script_text = slurp($script);

# The expected output block follows the marker.
my $marker_at = index $doc_text, $marker;
ok( $marker_at >= 0, q{the document has the marker line} );
my $expected = block_after( $doc_text, $marker_at + length $marker, q{text} );
ok( defined $expected, q{a text block follows the marker} );

my $run = File::Spec->catfile( $dist, q{lib} );
open my $pipe, q{-|}, $EXECUTABLE_NAME, q{-I}, $run, $script
    or croak "Cannot run the example: $OS_ERROR";
my @got = <$pipe>;
close $pipe or croak "The example failed: $OS_ERROR $CHILD_ERROR";
my @want = split m{^}xms, $expected // q{};
is( scalar @got, scalar @want, q{the example prints as many lines as the document shows} );
for my $i ( 0 .. $#want ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . q{ equals the document} );
}

# The perl block of the document is the script.
my $example_at = index $doc_text, q{### The example script};
ok( $example_at >= 0, q{the document has an example script section} );
my $code = block_after( $doc_text, $example_at, q{perl} );
is( $code, $script_text, q{the perl block of the document equals the script} );

# The document names every exported name.
require Math::RiceMath::Cgt;
for my $name (@Math::RiceMath::Cgt::EXPORT_OK) {
    ok( index( $doc_text, $name ) >= 0, "the document names $name" );
}

done_testing();
