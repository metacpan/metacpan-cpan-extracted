#!/usr/bin/perl
# doc/large-subset/tools/large-subset-runreport.pl (the base run's report; make corpus-runreport) on records made here: no
# shell run, no root.  X117 (post-0.14): the recorders log one call a line, and an argument holding a newline makes an
# empty line; the report sorted each shell's lines after a split that dropped empty fields at the end, so the shells'
# calls compared unequal when the call with the newline was logged last in one shell only (by the order in which a
# pipeline's elements logged).
use strict; use warnings; use Test::More; use File::Temp 'tempdir'; use JSON::PP;
my $T = 'doc/large-subset/tools/large-subset-runreport.pl';
-f $T or plan skip_all => 'no runreport.pl here';
my $d = tempdir(CLEANUP => 1); my $j = JSON::PP->new->canonical;
sub r { my ($out, $rec) = @_; { status => 0, out => $out, err => '', rec => $rec, files => 'a.txt 1 0', files_nomsg => 'a.txt 0' } }
my ($tr, $grep) = ("tr\x1f \x1f\n\n", "grep\x1f-c\x1f2\n");   # tr ' ' $'\n': the argument is a newline
my @S = (   # id, dash, bash, ShellSpawn, the class expected
  ['T:last', r("1\n", "tr\x1f \x1f\$\\n\n$grep"), r("3\n", $tr . $grep), r("3\n", $grep . $tr), '=bash'],   # X117: tr logged last by ShellSpawn
  ['T:first', r("1\n", "tr\x1f \x1f\$\\n\n$grep"), r("3\n", $tr . $grep), r("3\n", $tr . $grep), '=bash'],
  ['T:same', r("3\n", $grep . $tr), r("3\n", $tr . $grep), r("3\n", $grep . $tr), 'same'],
  ['T:other', r("3\n", $tr . $grep), r("3\n", $tr . $grep), r("3\n", "tr\x1f \x1fx\n$grep"), 'SHELLSPAWN']);   # a real difference stays one
mkdir "$d/run" or die;
{ open my $o, '>', "$d/run/run-0.jsonl" or die;
  print $o map $j->encode({ id => $_->[0], src => 't', text => 'echo "1 1 2 2 2 5" | tr " " $\'\n\' | grep -c 2',
    dash => $_->[1], bash => $_->[2], shellspawn => $_->[3] }) . "\n", @S; close $o }
my $out = `$^X $T -c $d/c.tsv $d/run 2>&1`;
is $?, 0, 'large-subset-runreport.pl ran' or diag $out;
open my $i, '<', "$d/c.tsv" or die "$d/c.tsv: $!"; my %c = map { chomp; split /\t/ } <$i>;
is $c{$_->[0]}, $_->[4], "$_->[0]: $_->[4]" for @S;
done_testing;
