package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Cwd  qw(abs_path);
use File::Spec;
use FindBin                     qw($Bin);
use Math::RiceMath::Conjunction ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

plan skip_all => 'repository checkout required'
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

my $root     = File::Spec->catdir( $Bin, '..', '..' );
my $doc_path = File::Spec->catfile( $root, 'docs', 'perl.md' );

# Given a source checkout, When checking the guide, Then the document must exist.
ok( -f $doc_path, 'Perl guide exists' ) or bail_out('Missing docs/perl.md');
my $doc    = read_text($doc_path);
my $script = File::Spec->catfile( $Bin, '..', 'examples', 'example.pl' );
my ($shown_script)
    = $doc =~ /```perl \n ((?:(?!^```).)*?) ^``` \s* <!-- \s expected \s output \s of/xms;

# Given the example, When reading the Perl block, Then it equals the complete script.
is( $shown_script, read_text($script), 'document Perl block equals example.pl' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E \s* ```text \n (.*?) ^```/xmsg;
ok( defined $expected, 'marked expected output block exists' )
    or bail_out('Missing expected output block');
open my $child, '-|', $^X, '-I', abs_path( File::Spec->catdir( $Bin, '..', 'lib' ) ), $script
    or croak "Cannot run example: $!";
my $actual = do { local $/ = undef; <$child> };
my $closed = close $child;
is( $?, 0, 'example exits successfully' );
ok( $closed, 'example pipe closes successfully' );
my @actual   = split /\n/xms, $actual,   -1;
my @expected = split /\n/xms, $expected, -1;

# Given the marked block, When running the example, Then every output line agrees.
is( scalar @actual, scalar @expected, 'document output line count' );
for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'document output line ' . ( $i + 1 ) );
}

# Given all optional exports, When reading the guide, Then each has an API table entry.
for my $name (@Math::RiceMath::Conjunction::EXPORT_OK) {
    like( $doc, qr/^ \| [^\n]* `\Q$name\E` [^\n]* \|/xms, "API table documents $name" );
}
done_testing;
1;
