#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use FindBin qw($RealBin);

plan( skip_all => 'repository checkout required' ) if !-e "$RealBin/../../.git";

require Math::RiceMath::Conv;

my $script_path = "$RealBin/../examples/example.pl";
my $doc_path    = "$RealBin/../../docs/perl.md";
my $marker      = '<!-- expected output of perl/examples/example.pl -->';

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path;
    my $text = do { local $/ = undef; <$handle> };
    close $handle;
    return $text;
}

my $doc = slurp($doc_path);

subtest 'Given the example, when run, then its output equals the document block' => sub {
    my $after = index $doc, $marker;
    ok $after >= 0, 'marker found';
    return if $after < 0;
    my $rest       = substr $doc, $after + length $marker;
    my ($expected) = $rest =~ /\A\s*```text\n(.*?)```/sx;
    ok defined $expected, 'text block found after the marker';
    return if !defined $expected;

    open my $run, '-|', $^X, "-I$RealBin/../lib", $script_path;
    my $actual = do { local $/ = undef; <$run> };
    my $closed = close $run;
    ok $closed, 'example exits with status 0';

    my @want        = split /\n/x, $expected;
    my @got         = split /\n/x, $actual;
    my $final_index = @want > @got ? $#want : $#got;
    for my $i ( 0 .. $final_index ) {
        is $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the document';
    }
};

subtest 'Given the document, when read, then the perl block equals the script' => sub {
    my ($block) = $doc =~ /```perl\n(.*?)```/sx;
    ok defined $block, 'perl block found';
    is $block, slurp($script_path), 'perl block equals perl/examples/example.pl';
};

subtest 'Given @EXPORT_OK, when the document is read, then it names every function' => sub {
    my @names = @Math::RiceMath::Conv::EXPORT_OK;
    ok scalar @names, 'functions are exported';
    for my $name (@names) {
        ok index( $doc, "`$name`" ) >= 0, "document names $name";
    }
};

done_testing;
