package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp           qw(croak);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Algebras ();

my $root = abs_path( File::Spec->catdir( dirname(__FILE__), '..', '..' ) );

sub read_file {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( $root, 'docs', 'perl.md' );

my $doc    = read_file( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my ($code) = $doc =~ /.*^```perl\n(.*?)^```\n\n<!--[ ]expected[ ]output/xms;
is( $code, read_file($script), 'document Perl block equals the example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( undef, $after_marker ) = split /\Q$marker\E/xms, $doc, 2;
my ($expected) = ( $after_marker // q{} ) =~ /\A\s*```text\n(.*?)^```/xms;
ok( defined $expected, 'document has the marked expected output block' );

open my $child, '-|', $^X, '-I', File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "Cannot run example: $!";
my @actual  = <$child>;
my $success = close $child;
ok( $success, 'example exits successfully' );
my @expected = split /\n/xms, $expected // q{};
chomp @actual;
my $count = @actual > @expected ? scalar @actual : scalar @expected;

for my $index ( 0 .. $count - 1 ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

for my $name (@Math::RiceMath::Algebras::EXPORT_OK) {
    like( $doc, qr/^\|\s*\[?`\Q$name\E`/xms, "API table documents $name" );
}

# Every example on the page: a perl block, then a text block with its output.
my $examples = 0;
my $body     = ( split /^\#\#[ ]Technical[ ]notes/xms, $doc, 2 )[0];
my $fence    = qr/^[ ]*```/xms;
my $perl_blk = qr/${fence}perl\n((?:(?!```).)*?)${fence}\n\n/xms;
my $text_blk = qr/[ ]*```text\n(.*?)${fence}/xms;
while ( $body =~ /$perl_blk$text_blk/xmsg ) {
    my ( $program, $shown ) = ( $1, $2 );
    $examples++;
    $program =~ s/^[ ]{2}//xmsg;
    $shown   =~ s/^[ ]{2}//xmsg;
    is( run_program($program), $shown, "page example $examples prints the shown text" );
}
cmp_ok( $examples, '>=', 55, 'the page has an example for each function' );

sub run_program {
    my ($program) = @_;
    open my $run, '-|', $^X, '-I', File::Spec->catdir( $root, 'perl', 'lib' ), '-e', $program
        or croak "Cannot run example: $!";
    local $/ = undef;
    my $text = <$run>;
    close $run or croak 'Example failed';
    return $text;
}

done_testing;

1;
