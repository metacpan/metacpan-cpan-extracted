#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use File::Temp qw(tempdir);
use FindBin    qw($RealBin);

BEGIN {
    my $loaded = eval { require Math::RiceMath::Conv; 1 };
    skip_all('Math::RiceMath::Conv cannot load (FFI::Platypus or the C library is missing)')
        if !$loaded;
}

skip_all('repository checkout required') if !-e "$RealBin/../../.git";

my $doc_path = "$RealBin/../../docs/perl.md";

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path;
    my $text = do { local $/ = undef; <$handle> };
    close $handle;
    return $text;
}

sub run_script {
    my ($source) = @_;
    my $dir      = tempdir( CLEANUP => 1 );
    my $path     = "$dir/script.pl";
    open my $out, '>', $path;
    print {$out} $source;
    close $out;
    open my $run, '-|', $^X, "-I$RealBin/../lib", $path;
    my $text = do { local $/ = undef; <$run> };
    my $ok   = close $run;
    return ( $ok, $text );
}

my $doc = slurp($doc_path);

my $FENCE_END  = qr/\n```/x;
my $PRELUDE    = qr/use\ 5\.020;\nuse\ strict;\nuse\ warnings;\n/x;
my $PRINTED    = qr/\n```\n\nPrinted\ result:\n\n```text\n(.*?)\n```/x;
my $EXAMPLE_RE = qr/\*\*Example:\*\*\n\n```perl\n(.*?)$PRINTED/sx;
my $HELPERS_RE = qr/```perl\n($PRELUDE BEGIN.*?)$FENCE_END/sx;
my $USE_CONV   = qr/use\ Math::RiceMath::Conv\ qw\(convolve\);/x;
my $ERROR_RE   = qr/```perl\n($PRELUDE $USE_CONV.*?)$PRINTED/sx;

# One function section of the page: its name, its example code and its printed result.
my @examples;
for my $chunk ( split /\n\#\#\#[ ]/x, $doc ) {
    my ($name) = $chunk =~ /\A`([^`]+)`\n/x or next;
    my ( $code, $want ) = $chunk =~ $EXAMPLE_RE or next;
    push @examples, { name => $name, code => $code, want => $want };
}
my ($helpers) = $doc =~ $HELPERS_RE;

subtest 'Given the page, when read, then every function has an example' => sub {
    ok defined $helpers, 'helper block found';
    is scalar @examples, 31, 'one example for each function';
};

subtest 'Given the examples, when run, then each output equals the page' => sub {
    my $source = "$helpers\n";
    my $index  = 0;
    for my $example (@examples) {
        $source .= "sub ex$index {\n$example->{code}\nreturn;\n}\n";
        $index++;
    }
    for my $i ( 0 .. $#examples ) {
        $source .= "say '== $i';\nex$i();\n";
    }
    my ( $ok, $text ) = run_script($source);
    ok $ok, 'script exits with status 0';
    my @parts = split /^==\ \d+\n/mx, $text;
    shift @parts;
    is scalar @parts, scalar @examples, 'one output for each example';
    for my $i ( 0 .. $#examples ) {
        my $got = $parts[$i] // q{};
        $got =~ s/\n\z//x;
        is $got, $examples[$i]{want}, "example of $examples[$i]{name} equals the page";
    }
};

subtest 'Given the error program, when run, then its output equals the page' => sub {
    my ( $program, $want ) = $doc =~ $ERROR_RE;
    ok defined $program, 'error program found';
    return if !defined $program;
    my ( $ok, $text ) = run_script($program);
    ok $ok, 'program exits with status 0';
    $text =~ s/\n\z//x;
    is $text, $want, 'printed class equals the page';
};

done_testing;
