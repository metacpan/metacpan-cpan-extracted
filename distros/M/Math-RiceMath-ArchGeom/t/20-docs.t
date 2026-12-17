#!/usr/bin/env perl
use strict;
use warnings;
use Carp    qw(croak);
use FindBin qw($RealBin);

# Runtime loading keeps the gate's syntax check independent of optional test modules.
require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' ) if !-e "$RealBin/../../.git";
require Math::RiceMath::ArchGeom;

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

my $root   = "$RealBin/../..";
my $doc    = read_text("$root/docs/perl.md");
my $script = read_text("$root/perl/examples/example.pl");

# A syntax check must not load FFI, even when the dependency is unavailable.
my $syntax_guard = <<'PERL';
BEGIN {
    unshift @INC, sub {
        die "FFI loaded during syntax check\n" if $_[1] eq 'FFI/Platypus.pm';
        return;
    };
}
PERL
open my $syntax_pipe, '-|', $^X, "-I$root/perl/lib", '-c', '-e', $syntax_guard . $script
    or croak "Cannot check example syntax: $!";
my $syntax_output = do { local $/ = undef; <$syntax_pipe> };
ok( close($syntax_pipe), 'example syntax check does not load optional FFI dependency' )
    or diag( $syntax_output // q{} );

my ($code) = $doc =~ /^```perl\n(.*?)^```/xms;
is( $code, $script, 'documented Perl block equals example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E\n\n```text\n(.*?)^```/xms;
ok( defined $expected, 'expected output block follows marker' );
open my $pipe, '-|', $^X, "-I$root/perl/lib", "$root/perl/examples/example.pl"
    or croak "Cannot run example: $!";
my $output  = do { local $/ = undef; <$pipe> };
my $success = close $pipe;
ok( $success, 'example exits successfully' );
my @actual = split /\n/xms, $output   // q{}, -1;
my @wanted = split /\n/xms, $expected // q{}, -1;
is( scalar @actual, scalar @wanted, 'example output line count' );

for my $index ( 0 .. $#wanted ) {
    is( $actual[$index], $wanted[$index], 'example output line ' . ( $index + 1 ) );
}
for my $name (@Math::RiceMath::ArchGeom::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/xms, "$name documented" );
}

# Given the page, execute every Perl block and compare its adjacent output.
my $code_block   = qr/^([ ]*)```perl\n(.*?)^\1```\n/xms;
my $output_block = qr/(?:\n|<!--[^\n]*-->\n)*[ ]*```text\n(.*?)^[ ]*```/xms;
my @blocks       = $doc =~ /$code_block$output_block/xmsg;
my @code_blocks  = $doc =~ /^[ ]*```perl$/xmsg;
is( scalar @blocks / 3, scalar @code_blocks, 'every Perl example has expected output' );
for ( my $index = 0; $index < @blocks; $index += 3 ) {
    my ( $indent, $program, $want ) = @blocks[ $index .. $index + 2 ];
    $program =~ s/^\Q$indent\E//xmsg;
    $want    =~ s/^\Q$indent\E//xmsg;
    open my $example, '-|', $^X, "-I$root/perl/lib", '-e', $program
        or croak "Cannot run page example: $!";
    my $got = do { local $/ = undef; <$example> };
    ok( close($example), 'page example exits successfully: ' . ( $index / 3 + 1 ) );
    is( $got, $want, 'page example output: ' . ( $index / 3 + 1 ) );
}
done_testing();
