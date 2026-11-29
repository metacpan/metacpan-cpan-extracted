#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Template::Stencil;

# STENCIL_RF_STRICT = 0x1
sub strict_r { Template::Stencil::_render($_[0], $_[1], 1) }
sub r        { Template::Stencil::_render(@_) }

# Missing/undef output values croak with the full path and location.
{
    eval { strict_r('x{% page.header %}y', {}) };
    like($@, qr/<string>:1: undef value for 'page\.header'/,
         'strict croaks with path');
    eval { strict_r("line1\nline2 {% missing %}", {}) };
    like($@, qr/<string>:2: undef value for 'missing'/,
         'strict error carries the line');
}

# Defined values do not croak.
is(strict_r('{% v %}', { v => 0 }), '0', 'defined 0 fine under strict');
is(strict_r('{% v %}', { v => '' }), '', "'' fine under strict");

# Conditionals and defined() may test missing values without croaking.
is(strict_r('{% if v %}T{% else %}F{% end %}', {}), 'F',
   'if on missing fine under strict');
is(strict_r('{% if defined(v) %}D{% else %}U{% end %}', {}), 'U',
   'defined() fine under strict');

# Loops over missing iterables are quiet even under strict.
is(strict_r('x{% for i in l %}!{% end %}y', {}), 'xy',
   'missing iterable fine under strict');

# A switch is a condition: under strict, its topic and its == / eq / =~
# operands may be missing without croaking - a missing topic is undef and
# matches case undef, a missing operand is a miss. Printing undef inside an
# arm still croaks, with the arm's line.
is(strict_r('{% switch gone %}{% case undef %}U{% default %}D{% end %}', {}), 'U',
   'switch on a missing topic is fine under strict');
is(strict_r('{% switch a.b.c %}{% case 1 %}one{% default %}D{% end %}', {}), 'D',
   'a missing nested topic falls to default under strict');
is(strict_r('{% switch t %}{% case == gone %}n{% case eq gone %}s'
          . '{% case =~ gone %}r{% default %}D{% end %}', { t => 1 }), 'D',
   'missing ==, eq and =~ operands are misses under strict');
eval { strict_r("{% switch t %}\n{% case 1 %}\n[{% gone %}]{% end %}", { t => 1 }) };
like($@, qr/<string>:3: undef value for 'gone'/,
     'undef output inside an arm still croaks, with its line');
is(strict_r('{% switch t %}{% case 1 %}[{% gone %}]{% default %}ok{% end %}',
            { t => 2 }), 'ok', 'an arm that does not run cannot croak');

# Non-strict renders empty (contrast).
is(r('x{% page.header %}y', {}), 'xy', 'non-strict renders empty');

done_testing;
