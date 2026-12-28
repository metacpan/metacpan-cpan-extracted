=pod

The place of an op must not depend on what Perl compiled before, though a new op often has the
address of one that was freed.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Compiled qw(write_module places_of);
use B::SourceMap;

# Perl frees the ops of a "use" once it has run, and reuses their memory for what follows. The more
# these lines differ, the more kinds of ops take the place of one another.
my $condition = 'sub { if ($_[0] eq 1) { goto &main::a } elsif ($_[0] eq 2) { goto &main::b } };';
my @columns;
push @columns, [ $1, $-[1] ] while $condition =~ /\b(if|elsif|eq)\b/g;

my (@lines, @expected);
for my $count (1 .. 80) {
    my $constants = join ', ', map { "N${count}_$_ => $_" } 1 .. $count;
    push @lines, "use constant { $constants };", $condition;
    push @expected, map { "$_->[0] " . @lines . ":$_->[1]" } @columns;
}
is places_of(join "\n", @lines), \@expected, 'after code that is gone';

done_testing;
