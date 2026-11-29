#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Template::Stencil;

# A number literal in a template is exactly the number perl gives the same
# digits: {% if v == 0.01 %} is true for v => 0.01.

my $s = Template::Stencil->new;

# ---- every two-decimal literal 0.00 .. 200.00 -------------------------
# Batched: one template holds a few hundred comparisons against data built
# from perl's own numification of the same digits.
{
    my @lits = map { sprintf '%d.%02d', int($_ / 100), $_ % 100 } 0 .. 20000;
    my @bad;
    while (my @batch = splice @lits, 0, 400) {
        my (%data, $tmpl);
        for my $i (0 .. $#batch) {
            $data{"v$i"} = 0 + $batch[$i];
            $tmpl .= "{% unless v$i == $batch[$i] %}$batch[$i] {% end %}";
        }
        push @bad, split ' ', $s->render($tmpl, \%data);
    }
    is(scalar @bad, 0, 'all 20001 two-decimal literals equal perl\'s value')
        or diag "first failures: @bad[0 .. ($#bad < 9 ? $#bad : 9)]";
}

# ---- awkward spellings -------------------------------------------------
for my $lit (qw(
    0.1 0.2 0.3 0.7 1.005 2.675 123456.789 3.14159265358979
    -0.07 -1.5 -0.0 0 007 9007199254740993 18446744073709551615
    0.1000000000000000055511151231257827021181583404541015625
    1234567890123456789012345678901234567890123456789012345678901234567890.5
)) {
    my $out = $s->render("{% if v == $lit %}T{% else %}F{% end %}",
                         { v => 0 + $lit });
    is($out, 'T', "literal $lit == perl's $lit");
}

# The long literals above go through the heap path (>= 64 chars); make sure
# a long one still compares correctly in the negative too.
{
    my $lit = '-' . ('1' x 80) . '.25';
    is($s->render("{% if v == $lit %}T{% else %}F{% end %}", { v => 0 + $lit }),
       'T', 'long negative literal');
}

# ---- set and output ----------------------------------------------------
is($s->render('{% set x = 0.01 %}{% if x == v %}T{% else %}F{% end %}',
              { v => 0.01 }), 'T', 'set binds the exact value');
is($s->render('{% set x = 0.1 %}{% x %}', {}), '0.1', 'set literal prints as perl would');
is($s->render('{% set x = 123456.789 %}{% x %}', {}), '123456.789',
   'set literal with many digits prints as perl would');

# ---- the bytecode holds the exact value ---------------------------------
{
    my $ops = Template::Stencil::_inspect('{% if a == 0.01 %}x{% end %}')->{ops};
    is($ops->[1]{op}, 'SOP_PUSH_LIT_NUM', 'number literal pushed');
    ok($ops->[1]{num} == 0.01, 'operand is exactly perl\'s 0.01');
}

# ---- spelling is unchanged: no exponent, no leading '+' or '.' ----------
for my $bad ('1e3', '+5', '.5') {
    ok(!eval { Template::Stencil::_inspect("{% if v == $bad %}x{% end %}"); 1 },
       "'$bad' is still not an expression literal");
}
{
    eval { Template::Stencil::_inspect('{% if v == 1. %}x{% end %}') };
    like($@, qr/<string>:1:13: expected digits after '\.'/,
         "'1.' still reports the missing digits at the dot");
}

done_testing;
