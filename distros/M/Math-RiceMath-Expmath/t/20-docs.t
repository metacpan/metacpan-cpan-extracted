package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp           qw(croak);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;

my $dist    = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $script  = File::Spec->catfile( $dist, 'examples', 'example.pl' );
my $doc     = File::Spec->catfile( $dist, '..', 'docs', 'perl.md' );
my $library = File::Spec->catdir( $dist, 'lib' );

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

sub run_script {
    open my $pipe, '-|', $^X, "-I$library", $script or croak "Cannot run $script: $!";
    local $/ = undef;
    my $text = <$pipe>;
    close $pipe or croak "The example failed: $?";
    return $text;
}

plan( skip_all => 'repository checkout required' )
    if !-f $doc || !-f File::Spec->catfile( $dist, 'Makefile.PL' );

my $text = read_text($doc);

# Given the example, when it runs, then each output line equals the line of the document.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($block) = $text =~ /\Q$marker\E\s*```text\n(.*?)```/xms;
ok( defined $block, 'the document has the marker and a text block' );
my @want = split /\n/xms, $block // q{};
my @got  = split /\n/xms, run_script();
is( scalar @got, scalar @want, 'the output and the document have the same number of lines' );
for my $i ( 0 .. $#want ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the document: ' . $want[$i] );
}

# Given the document, when its perl block is read, then it equals the script.
my ($code) = $text =~ /```perl\n(package[ ]main;.*?)```/xms;
is( $code, read_text($script), 'the perl block equals the script' );

# Given the module, when the document is read, then it names every exported name.
require Math::RiceMath::Expmath;
for my $name (@Math::RiceMath::Expmath::EXPORT_OK) {
    like( $text, qr/`\Q$name\E`/xms, "the document names $name" );
}

done_testing;

1;
