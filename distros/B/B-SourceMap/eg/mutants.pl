#!/usr/bin/env perl
# Changes one operator of Price.pm at a time, and leaves the rest of the source alone. A tool for
# mutation testing would run the tests against each of these.
use v5.38;
use FindBin;
use lib "$FindBin::Bin/lib";
use B::SourceMap;

my %other = ('&&' => '||', '||' => '&&', '>=' => '>', '*' => '/');

my $operators = B::SourceMap->record('Price.pm', sub { require Price });

open my $in, '<', $INC{'Price.pm'} or die $!;
my @source = <$in>;

for my $operator (grep { !$_->{unknown} && $other{ $_->{text} } } @$operators) {
    my ($line, $column, $text) = $operator->@{qw(line column text)};
    my $changed = $source[$line - 1];
    substr($changed, $column, length $text) = $other{$text};
    print "$line:$column", $changed;
}
