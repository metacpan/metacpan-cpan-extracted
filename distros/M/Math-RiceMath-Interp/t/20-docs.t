package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use FindBin qw($Bin);

BEGIN {
    my $up = File::Spec->catdir( $Bin, File::Spec->updir, File::Spec->updir );
    plan( skip_all => 'repository checkout required' )
        if !-e File::Spec->catfile( $up, '.git' );
}

my $root   = File::Spec->catdir( $Bin, File::Spec->updir );
my $script = File::Spec->catfile( $root, 'examples', 'example.pl' );
my $doc    = File::Spec->catfile( $root, File::Spec->updir, 'docs', 'perl.md' );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

sub run_script {
    open my $pipe, '-|', $^X, '-I', File::Spec->catdir( $root, 'lib' ), $script
        or croak "run $script: $!";
    local $/ = undef;
    my $out = <$pipe>;
    close $pipe or croak "example.pl failed: $?";
    return $out;
}

my $text   = slurp($doc);
my $marker = '<!-- expected output of perl/examples/example.pl -->';

my ($perl_block) = $text =~ /^```perl\n(.*?)^```$/msx;
is( $perl_block, slurp($script), 'the perl block equals the script' );

my ($expected) = $text =~ /\Q$marker\E\s*^```text\n(.*?)^```$/msx;
ok( defined $expected, 'the marker is followed by a text block' );

my @want = split /\n/msx, $expected // q{};
my @got  = split /\n/msx, run_script();
is( scalar @got, scalar @want, 'the output has the lines of the document' );
for my $i ( 0 .. ( @want > @got ? $#want : $#got ) ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the document' );
}

require Math::RiceMath::Interp;
for my $name ( sort @Math::RiceMath::Interp::EXPORT_OK ) {
    like( $text, qr/`\Q$name\E`/msx, "the document names $name" );
}

done_testing;

1;
