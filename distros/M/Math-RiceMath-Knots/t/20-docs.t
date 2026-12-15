package main;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use FindBin    ();
use File::Spec ();
use lib "$FindBin::Bin/../lib";
use Math::RiceMath::Knots ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "$path: $!";
    return $text;
}

my $root = File::Spec->catdir( $FindBin::Bin, '../..' );
if (   !-f File::Spec->catfile( $root, 'docs', 'perl.md' )
    || !-f File::Spec->catfile( $FindBin::Bin, File::Spec->updir, 'Makefile.PL' ) )
{
    plan( skip_all => 'repository checkout required' );
}
my $doc      = read_text( File::Spec->catfile( $root, 'docs/perl.md' ) );
my $script   = File::Spec->catfile( $root, 'perl/examples/example.pl' );
my ($source) = $doc =~ m{^```perl\n(.*?)^```$}xmsg;
ok( defined $source, 'document has a Perl example block' );
is( $source, read_text($script), 'Perl block equals the complete example script' );

# Given the checked example, when it runs, then every documented output line agrees.
open my $run, '-|', $^X, '-I', File::Spec->catdir( $root, 'perl/lib' ), $script
    or croak "example: $!";
my $output = do { local $/ = undef; <$run> };
ok( close($run), 'example exits successfully' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ m{\Q$marker\E\s*```text\n(.*?)^```$}xmsg;
ok( defined $expected, 'document has the marked output block' );
my @expected = split /\n/xms, $expected // q{}, -1;
my @actual   = split /\n/xms, $output, -1;
is( scalar @actual, scalar @expected, 'output line count' );

for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'example output line ' . ( $i + 1 ) );
}

# Given the export list, when reading the API table, then every public name is present.
for my $name (@Math::RiceMath::Knots::EXPORT_OK) {
    like( $doc, qr{^\|\s*`\Q$name\E(?:\(|`)}xms, "API table documents $name" );
}

done_testing;
1;
