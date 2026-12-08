#!/usr/bin/perl
# doc/large-subset/tools/large-subset-blocks.pl (the levels; make corpus-provenance) on a samples file made here: no
# shell run, no root.  X106 (post-0.14): the large parser gives a $(( )) that holds an expansion as a Word (a list of
# parts), not as a string; arith() scanned the reference's address (a variable ARRAY that is not there) and missed the
# names and the command substitutions inside, and -o wrote the address into the blocks' texts, as for a name of export
# that comes from an expansion.
use strict; use warnings; use Test::More; use File::Temp 'tempdir'; use JSON::PP;
my $T = 'doc/large-subset/tools/large-subset-blocks.pl';
-f $T or plan skip_all => 'no blocks.pl here';
my $d = tempdir(CLEANUP => 1); my $j = JSON::PP->new->canonical;
my @S = (['T:arith', 'echo $(($(date +%s) - $x))'], ['T:len', 'echo $((${#1}+3))'], ['T:export', 'export $foo']);
{ open my $o, '>', "$d/s.jsonl" or die; print $o map $j->encode({ id => $_->[0], src => 't', text => $_->[1] }) . "\n", @S; close $o }
{ open my $o, '>', "$d/s.tsv" or die; print $o "id\tlarge\n", map "$_->[0]\t1\n", @S; close $o }   # the columns it reads
my $out = `$^X -Ilib $T -o $d/b.jsonl -s $d/l.tsv -d $d/d.jsonl $d/s.jsonl $d/s.tsv 2>&1`;
is $?, 0, 'large-subset-blocks.pl ran' or diag $out;
sub lines { open my $i, '<', $_[0] or die "$_[0]: $!"; <$i> }
my @b = map $j->decode($_), lines("$d/b.jsonl");
is_deeply [grep /ARRAY\(0x/, map $_->{text}, @b], [], 'no reference address in the blocks\' texts (X106)';
is_deeply [sort map $_->{text}, grep $_->{ids}[0] eq 'T:export', @b], ['export "$foo"'], 'export $foo: the name\'s word';
ok((grep $_->{text} eq 'date +%s' && $_->{reasons} =~ /\btime\b/, @b), 'the command substitution inside $(( )): a block of its own');
my %r = map { chomp; my @c = split /\t/; ($c[0] => { map +($_ => 1), split ' ', $c[2] }) } grep !/^id\t/, lines("$d/l.tsv");
ok $r{'T:arith'}{$_}, "\$((\$(date +%s) - \$x)): $_" for qw(program prog-output time vars);
ok $r{'T:len'}{args} && !$r{'T:len'}{vars}, '$((${#1}+3)): args, no variable';
my %dep = map { my $s = $j->decode($_); ($s->{id} => join ' ', map "$_->[0]:$_->[2]", @{$s->{deps}}) } lines("$d/d.jsonl");
is $dep{'T:arith'}, 'vars:x', '$((... - $x)): the variable read is x, not ARRAY';
is $dep{'T:len'}, 'args:1', '${#1}: the argument 1';
is $dep{'T:export'}, 'vars:foo', 'export $foo: the variable foo';
done_testing;
