package main;

use 5.020;
use strict;
use warnings;

use Carp    qw(croak);
use English qw(-no_match_vars $EXECUTABLE_NAME $CHILD_ERROR $INPUT_RECORD_SEPARATOR);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
require Test2::V0;
Test2::V0->import;

my $dist = File::Spec->catdir( $Bin,  q{..} );
my $root = File::Spec->catdir( $dist, q{..} );
skip_all(q{repository checkout required})
    if !-e File::Spec->catfile( $Bin, q{..}, q{..}, q{.git} );
my $lib = File::Spec->catdir( $dist, q{lib} );

sub slurp {
    my ($path) = @_;
    open my $input, q{<}, $path or croak "Cannot open $path: $!";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$input>;
    close $input or croak "Cannot close $path: $!";
    return $text;
}

sub trim {
    my ($text) = @_;
    $text =~ s/\n+\z//msx;
    return $text;
}

my $document = slurp( File::Spec->catfile( $root, q{docs}, q{perl.md} ) );
my $body     = qr{(?:(?!^```).)*}msx;
my @pairs    = $document =~ m{^```perl\n($body)^```\n\nOutput:\n\n```text\n($body)^```$}gmsx;

# Given the function examples of docs/perl.md, when each one runs, then its output equals the block after it.
ok( @pairs >= 40, 'the page has at least 20 examples with an output block' );
for ( my $i = 0; $i < @pairs; $i += 2 ) {
    my ( $code, $want ) = @pairs[ $i, $i + 1 ];
    my ( $fh,   $path ) = tempfile( UNLINK => 1, SUFFIX => q{.pl} );
    print {$fh} $code or croak "Cannot write $path: $!";
    close $fh         or croak "Cannot close $path: $!";
    open my $run, q{-|}, $EXECUTABLE_NAME, "-I$lib", $path or croak "Cannot run example: $!";
    my $got = do { local $INPUT_RECORD_SEPARATOR = undef; <$run> };
    close $run or croak "Example failed with status $CHILD_ERROR";
    is( trim( $got // q{} ),
        trim($want), 'example ' . ( $i / 2 + 1 ) . ' prints the block after it' );
}

# Given the module, when the page is read, then each exported name has its own section.
require Math::RiceMath::Verify;
for my $name (@Math::RiceMath::Verify::EXPORT_OK) {
    next if $name =~ /_f32\z/msx && $name ne 'parse_f32';
    like( $document, qr/^\#\#\#[ ]`\Q$name\E`$/msx, "page has a section for $name" );
}

done_testing();

1;
