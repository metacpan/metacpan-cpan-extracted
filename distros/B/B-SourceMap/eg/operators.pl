#!/usr/bin/env perl
# Lists the operators of Price.pm, with their place.
use v5.38;
use FindBin;
use lib "$FindBin::Bin/lib";
use B::SourceMap;

my $operators = B::SourceMap->record('Price.pm', sub { require Price });

for my $operator (@$operators) {
    say "line $operator->{line}, column $operator->{column}: $operator->{text}";
}
