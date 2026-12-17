package main;

use 5.020;
use strict;
use warnings;

use Carp qw(croak);
use Cwd  qw(abs_path);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/../lib";

# Load at runtime so perl -c also works without the optional test dependency.
require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

my $dist   = abs_path( File::Spec->catdir( $Bin, '..' ) );
my $script = File::Spec->catfile( $dist, 'examples', 'example.pl' );
my $doc    = File::Spec->catfile( $dist, '..', 'docs', 'perl.md' );

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$handle> };
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

my $text       = slurp($doc);
my $marker     = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $text =~ /\Q$marker\E\n```text\n(.*?)```/xms;
ok( defined $expected, 'document has the expected-output block after the marker' );
my ($shown) = $text =~ /^\#\#\ Quick\ start\n.*?\n```perl\n(.*?)```/xms;
ok( defined $shown, 'document has a perl block' );

# Given unavailable bindings, when syntax is checked, then no runtime dependency loads.
my $compile_only = <<'PERL';
BEGIN {
    unshift @INC, sub {
        die "Binding loaded during syntax check\n" if $_[1] eq 'Math/RiceMath/Orbit.pm';
        return;
    };
}
PERL
is( system( $^X, '-c', '-e', $compile_only . slurp($script) ),
    0, 'example syntax check does not load the binding' );

# Given the example script, when it runs, then every output line equals the document line.
open my $pipe, '-|', $^X, $script or croak "Cannot run $script: $!";
my $actual = do { local $/ = undef; <$pipe> };
close $pipe or croak "Example exited with status $?";
my @got  = split /\n/xms, $actual;
my @want = split /\n/xms, $expected // q{};
is( scalar @got, scalar @want, 'example prints as many lines as the document' );
for my $n ( 0 .. ( @got > @want ? $#got : $#want ) ) {
    is( $got[$n], $want[$n], 'output line ' . ( $n + 1 ) . ' equals the document' );
}

# Given the perl block, then it equals the script.
is( $shown, slurp($script), 'perl block equals perl/examples/example.pl' );

# Given the module, then the document names every exported name.
require Math::RiceMath::Orbit;
for my $name (@Math::RiceMath::Orbit::EXPORT_OK) {
    ok( index( $text, "`$name`" ) >= 0, "document names $name" );
}

done_testing();

1;
