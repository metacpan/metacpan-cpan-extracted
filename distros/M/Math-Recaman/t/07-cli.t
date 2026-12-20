#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use RunRecaman;
use Math::Recaman;

my ($out, $err, $exit) = run_recaman(5);
is($out, "0, 1, 3, 6, 2\n", "prints the sequence");

($out) = run_recaman();
is($out, join(", ", @Math::Recaman::checks)."\n", "prints the first 71 numbers by default");

($out, $err, $exit) = run_recaman(0);
is($out, "\n", "0 numbers means no numbers, not the default 71");
is($exit, 0, "and isn't an error");

($out) = run_recaman('-m', 'nl', 4);
is($out, "0\n1\n3\n6\n", "newline mode");
($out) = run_recaman('-m', 'nth', 9);
is($out, "12\n", "nth mode");
($out) = run_recaman('-m', 'max', 9);
is($out, "20\n", "max mode");
($out) = run_recaman('-m', 'check');
my @lines = split /\n/, $out;
is(scalar(@lines), 2, "check mode prints two lines");
is($lines[0], $lines[1], "which match");
($out) = run_recaman('-a', 5);
is($out, "1, 1, 2, 6, 24\n", "alternative sequence");

# On Windows recaman's text output has "\r\n" line endings. PERLIO=crlf gives the same
# anywhere, so these tests check that comparing output works there too.
{
  local $ENV{PERLIO} = 'crlf';
  ($out, $err) = run_recaman('-m', 'nl', 3);
  is($out, "0\n1\n3\n", "output with Windows line endings compares the same");
  (undef, $err) = run_recaman('-m', 'pdf', 3);
  is($err, "Unknown mode 'pdf'\n", "and so do errors");
}

for my $case (
  [ ['abc'],                     qr/The number of terms must be a whole number, not 'abc'/ ],
  [ ['-m', 'pdf', 5],            qr/Unknown mode 'pdf'/ ],
  [ ['-m', 'nth', '-f', 'a=1', 5], qr/The nth mode doesn't take any flags/ ],
  [ ['-m', 'svg', '-f', 'stride', 5], qr/Flags look like name=value, not 'stride'/ ],
) {
  my ($args, $re) = @$case;
  ($out, $err, $exit) = run_recaman(@$args);
  isnt($exit, 0, "'@$args' fails");
  like($err, $re, "'@$args' says why");
}

SKIP: {
  eval { require SVG };
  skip "SVG not installed", 12 if $@;

  ($out, $err, $exit) = run_recaman('-m', 'svg', '-f', 'layout=spiral animation=animated', 10);
  is($exit, 0, "spiral layout works from the command line");
  like($out, qr/<path\b[^>]*d="M [^"]* L [^"]*"[^>]*id="mainline"/, "and draws the spiral");
  like($out, qr/<animate\b/, "and can be animated");
  ($out, $err, $exit) = run_recaman('-m', 'svg', '-f', 'animate=1', 5);
  isnt($exit, 0, "unknown SVG flags fail");
  is($err, "Unknown flag 'animate'\n", "with just the message, no line numbers");

  ($out) = run_recaman('-m', 'svg', '-f', 'stride=10', '-f', 'arc-style=streamlined side-choice=alternate', 5);
  like($out, qr/Generated using command line: recaman -mode svg -flags arc-style=streamlined -flags side-choice=alternate -flags stride=10 5/,
    "SVG comment records the command line with the flags in order");

  ($out) = run_recaman('-m', 'svg', '-f', 'first-color=rgb(255,215,0) second-color=#fd0', 5);
  my @strokes = sort { $a cmp $b } map { /stroke="([^"]*)"/ } grep { /id="arc_/ } ($out =~ m!(<path\b[^>]*>)!g);
  is_deeply(\@strokes, ["#ffd700", ("#ffdd00") x 3], "rgb() and short hex colors work from the command line");

  ($out, $err, $exit) = run_recaman('-a', '-m', 'svg', 8);
  is($exit, 0, "A008336 SVG works");
  my ($tag) = $out =~ m!(<svg\b[^>]*>)!;
  like($tag, qr/\bwidth="2130"/,  "A008336 SVG has a width");
  like($tag, qr/\bheight="1830"/, "A008336 SVG has a height");

  ($out, $err, $exit) = run_recaman('-a', '-m', 'svg', 20);
  isnt($exit, 0, "a huge A008336 SVG is refused rather than drawing millions of dots");
  like($err, qr/more than the max-dots/, "and says why");
}

SKIP: {
  eval { require MIDI::Simple };
  skip "MIDI::Simple not installed", 2 if $@;
  ($out, $err, $exit) = run_recaman('-m', 'midi', 10);
  is($exit, 0, "MIDI mode works");
  like($out, qr/\AMThd/, "and writes a MIDI file to STDOUT");
}

done_testing();
