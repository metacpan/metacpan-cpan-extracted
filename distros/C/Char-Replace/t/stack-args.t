#!/usr/bin/perl -w

# Tests that a tied argument's FETCH cannot free another argument still on
# the Perl stack (the stack holds no references) while an XSUB uses it.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

my @cases = (
    [ 'trim: $chars FETCH frees the input', <<'CODE', "[original]\n" ],
use Char::Replace; our (%h, @keep);
package C; sub TIESCALAR { bless {}, shift } sub FETCH { delete $main::h{s}; push @main::keep, "  REUSED-HEAD  "; " " }
package main;
$h{s} = "  original  "; tie my $c, 'C';
my $r = Char::Replace::trim($h{s}, $c);
print "[", defined $r ? $r : 'undef', "]\n";
CODE
    [ 'replace: input FETCH frees the map', <<'CODE', "[bbb]\n" ],
use Char::Replace; our (%h, @keep);
package T; sub TIESCALAR { bless {}, shift } sub FETCH { delete $main::h{m}; my $o = []; $o->[ord 'a'] = 'PWN'; push @main::keep, $o; "aaa" }
package main;
my $m = []; $m->[ord 'a'] = 'b'; $h{m} = $m; undef $m;
tie my $s, 'T';
my $r = Char::Replace::replace($s, $h{m});
print "[", defined $r ? $r : 'undef', "]\n";
CODE
    [ 'trim_list: $chars FETCH frees the array', <<'CODE', "[one|two][one|two][one|two]\n" ],
use Char::Replace; our (%h, @keep);
package C; sub TIESCALAR { bless {}, shift } sub FETCH { delete $main::h{a}; push @main::keep, "reuse-$_" for 1..3; " " }
package main;
for my $round (1..3) {
  $h{a} = [ "  one  ", "  two  " ];
  tie my $c, 'C';
  my @r = eval { Char::Replace::trim_list($h{a}, $c) };
  print $@ ? "died: $@" : "[" . join('|', map { defined $_ ? $_ : 'undef' } @r) . "]";
}
print "\n";
CODE
    [ 'trim_inplace: $chars FETCH frees the input', <<'CODE', "4 [   victim   ]\n" ],
use Char::Replace; our (%h, @keep);
package C; sub TIESCALAR { bless {}, shift } sub FETCH { delete $main::h{s}; push @main::keep, "   victim   "; " " }
package main;
$h{s} = "  original  "; tie my $c, 'C';
my $n = eval { Char::Replace::trim_inplace($h{s}, $c) };
print defined $n ? $n : "died: $@", " [@keep]\n";
CODE
);

for my $case (@cases) {
    my ( $label, $code, $expect ) = @$case;
    my ( $status, $out ) = run_child($code);
    is $status, 0,       "$label: child exits cleanly";
    is $out,    $expect, "$label: works on the argument it was given";
}

done_testing;
