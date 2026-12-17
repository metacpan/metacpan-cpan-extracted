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
use Cwd qw(abs_path);
require Math::RiceMath::Combustion;

sub contents {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot read $path: $!";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given a tree outside a git clone, skip: the repository files are not there.
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

# Given the document, when checked, then its code and exports match the binding.
my $document = contents( File::Spec->catfile( $Bin, '..', '..', 'docs', 'perl.md' ) );
my $script   = File::Spec->catfile( $Bin, '..', 'examples', 'example.pl' );
my ($code)   = $document =~ / ^```perl\n (.*?) ^```\n /xmsg;
is( $code, contents($script), 'document Perl block equals the example script' );
for my $name (@Math::RiceMath::Combustion::EXPORT_OK) {
    like( $document, qr/`\Q$name\E`/xms, "document names $name" );
}

# Given unavailable runtime modules, syntax checking the example still succeeds.
my $syntax_check = 'BEGIN { unshift @INC, sub { die "Runtime binding loaded during syntax check\n" '
    . 'if $_[1] eq "Math/RiceMath/Combustion.pm"; return; }; }';
is( system( $^X, '-c', '-e', $syntax_check . contents($script) ),
    0, 'example syntax check succeeds' );

# Given the example, when run, then each line equals the marked document output.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $document =~ / \Q$marker\E \n\n ```text\n (.*?) ^```\n /xmsg;
ok( defined $expected && length $expected, 'marked output block exists and is nonempty' );
open my $child, '-|', $^X, '-I' . abs_path( File::Spec->catdir( $Bin, '..', 'lib' ) ), $script
    or croak "Cannot run example: $!";
my @actual = <$child>;
ok( close($child), 'example exits successfully' );
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}
done_testing();

1;
