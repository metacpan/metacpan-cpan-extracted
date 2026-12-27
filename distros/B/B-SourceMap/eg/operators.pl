#!/usr/bin/env perl
# Lists the operators of Price.pm, with their place.
use v5.38;
use FindBin;
use lib "$FindBin::Bin/lib";
use B::SourceMap;

my $operators = B::SourceMap->record('Price.pm', sub { require Price });

for my $operator (grep { !$_->{unknown} } @$operators) {
    printf "%d:%-3d %-3s %s\n", $operator->@{qw(line column text op)};
}
