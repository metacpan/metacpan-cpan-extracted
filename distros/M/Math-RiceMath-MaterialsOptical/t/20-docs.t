package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::MaterialsOptical;

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

my $checkout = -e File::Spec->catfile( $FindBin::Bin, ( File::Spec->updir ) x 2, '.git' );
plan skip_all => 'repository checkout required' if !$checkout;

# Given the document and example, when checked, then source and every output line agree.
my $root     = File::Spec->catdir( $FindBin::Bin, ( File::Spec->updir ) x 2 );
my $document = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $script   = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my ($source) = $document =~ m{^[#]{2}[ ]Quick[ ]start\n.*?^```perl\n(.*?)^```$}smx;
is( $source, read_text($script), 'document Perl block equals example.pl' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $document =~ m{\Q$marker\E \s*```text\n(.*?)^```$}smx;
ok( defined $expected && length $expected, 'marked expected output block exists' );
open my $child, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "example: $!";
my @actual = <$child>;
ok( close($child), 'example exits successfully' );
my @expected = defined $expected ? split( /(?<=\n)/smx, $expected ) : ();
is( scalar @actual, scalar @expected, 'example output line count' );

for my $line ( 0 .. $#expected ) {
    is( $actual[$line], $expected[$line], 'example output line ' . ( $line + 1 ) );
}

# Given the public exports, when the API table is read, then every name is present.
my ($table) = $document =~ m{^[#]{2}[ ]Functions\n(.*?)(?=^[#]{2}[ ])}smx;
for my $name (@Math::RiceMath::MaterialsOptical::EXPORT_OK) {
    like( $table, qr/`\Q$name\E`/smx, "API names $name" );
}
for my $section (
    'Install',      'Quick start', 'Functions',     'Errors',
    'Number types', 'Accuracy',    'Release notes', 'Help',
    'Technical notes'
    )
{
    like( $document, qr/^[#]{2}[ ]\Q$section\E$/smx, "section $section" );
}
done_testing;
1;
