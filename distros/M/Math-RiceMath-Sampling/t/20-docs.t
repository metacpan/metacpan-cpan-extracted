package main;

use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use FindBin qw($Bin);

BEGIN {
    if ( !eval { require Test2::V0; Test2::V0->import; 1; } ) {
        print "1..0 # SKIP Test2::V0 is not installed\n";
        exit 0;
    }
}

plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

require Math::RiceMath::Sampling;

sub read_text {
    my ($path) = @_;
    open my $file, '<', $path;
    my $text = do { local $/ = undef; <$file> };
    close $file;
    return $text;
}

# Given the document, when the example runs, then each documented output line agrees.
my $root       = "$Bin/../..";
my $doc        = read_text("$root/docs/perl.md");
my $marker     = q{<!-- expected output of perl/examples/example.pl -->};
my ($expected) = $doc =~ /\Q$marker\E\s*```text\n(.*?)```/msx;
ok( defined $expected, 'document has the marked expected output block' );
open my $example, '-|', $^X, "-I$root/perl/lib", "$root/perl/examples/example.pl";
my $actual = do { local $/ = undef; <$example> };
close $example;
is( $?, 0, 'example exits successfully' );
my @expected = split /\n/msx, $expected // q{}, -1;
my @actual   = split /\n/msx, $actual, -1;
is( scalar @actual, scalar @expected, 'example output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

# Given the script and API, when the document is read, then it includes both verbatim.
my ($script) = $doc =~ /```perl\n(.*?)```/msx;
is( $script, read_text("$root/perl/examples/example.pl"), 'Perl block equals the script' );
for my $name (@Math::RiceMath::Sampling::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/msx, "document names exported function $name" );
}

# Given each example block of the Functions section, when it runs alone, then it prints the block after it.
my @blocks = $doc =~ /```(\w+)\n(.*?)```/gmsx;
my $count  = 0;
for ( my $i = 0; $i + 3 <= $#blocks; $i += 2 ) {
    next if $blocks[$i] ne 'perl' || $blocks[ $i + 2 ] ne 'text' || $blocks[ $i + 1 ] eq $script;
    $count++;
    my $file = "$Bin/example_$count.pl";
    open my $out, '>', $file;
    print {$out} "use 5.020;\nuse strict;\nuse warnings;\n$blocks[$i + 1]";
    close $out;
    open my $run, '-|', $^X, "-I$root/perl/lib", $file;
    my $got = do { local $/ = undef; <$run> };
    close $run;
    unlink $file;
    is( $got, $blocks[ $i + 3 ], "function example $count prints the shown output" );
}
ok( $count >= 27, 'the page has an example for each function' );

done_testing;

1;
