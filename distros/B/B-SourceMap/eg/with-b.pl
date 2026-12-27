#!/usr/bin/env perl
# Walks the optree of a sub with B, as B::Concise does, and adds the place of the operators.
use v5.38;
use FindBin;
use lib "$FindBin::Bin/lib";
use B ();
use B::SourceMap;

my $operators = B::SourceMap->record('Price.pm', sub { require Price });
my %place     = map { $_->{address} => $_ } grep { !$_->{unknown} } @$operators;

sub walk ($op, $line = 0, $depth = 0) {
    for (; $$op; $op = $op->sibling) {
        $line = $op->line if $op->isa('B::COP');
        if (my $place = $place{$$op}) {
            printf "%-18s B: line %d   B::SourceMap: %s at %d:%d\n",
                '  ' x $depth . $op->name, $line, $place->@{qw(text line column)};
        }
        walk($op->first, $line, $depth + !!$place{$$op}) if $op->flags & B::OPf_KIDS;
    }
}
walk(B::svref_2object(\&Price::discounted)->ROOT);
