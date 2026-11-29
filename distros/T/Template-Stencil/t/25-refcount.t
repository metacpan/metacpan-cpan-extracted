#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use B ();
use Template::Stencil;

# refcount of the thing a reference points at
sub rc { B::svref_2object($_[0])->REFCNT }

my $inner = [ 'one', 'two' ];
my $item  = { inner => $inner, name => 'n' };
my $data  = {
    items => [ $item, { inner => ['three'] } ],
    title => 'T',
    map   => { a => 1, b => 2 },
};

my $tmpl = q[{% title %}{% for item in items %}{% set c = loop %}] .
           q[{% for i in item.inner %}{% i %}{% c.index %}{% end %}{% end %}] .
           q[{% for k, v in map %}{% k %}{% v %}{% end %}];

my %before = (
    data  => rc($data),
    items => rc($data->{items}),
    item  => rc($item),
    inner => rc($inner),
    title => rc(\$data->{title}),
);

my $out;
$out = Template::Stencil::_render($tmpl, $data) for 1 .. 50;

is($out, 'Tone0two0three1a1b2', 'render output stable across runs');

is(rc($data),           $before{data},  'data refcount unchanged');
is(rc($data->{items}),  $before{items}, 'items refcount unchanged');
is(rc($item),           $before{item},  'element refcount unchanged');
is(rc($inner),          $before{inner}, 'inner aref refcount unchanged');
is(rc(\$data->{title}), $before{title}, 'scalar refcount unchanged');

# Data content untouched.
is_deeply($data, {
    items => [ { inner => ['one', 'two'], name => 'n' },
               { inner => ['three'] } ],
    title => 'T',
    map   => { a => 1, b => 2 },
}, 'data structure unchanged after 50 renders');

# Error paths unwind cleanly too (strict croak mid-loop).
for (1 .. 20) {
    eval { Template::Stencil::_render(
        '{% for i in items %}{% i.missing.deep %}{% end %}',
        $data, 1) };
}
like($@, qr/undef value/, 'strict error fired');
is(rc($data),          $before{data},  'data refcount stable after errors');
is(rc($data->{items}), $before{items}, 'items refcount stable after errors');

# A switch reads its topic and operands in place: rendering one (with every
# kind of case) leaves every refcount where it was, and so does an error
# that unwinds out of the middle of a switch.
{
    my $obj  = bless { k => 1 }, 'RC::Obj';
    my $pat  = qr/^o/;
    my $list = [ 'one', 2, $obj, { h => 1 }, undef, 'zz' ];
    my $sw_data   = { l => $list, lim => 2, name => 'zz', pat => $pat, o => $obj };
    my %rc   = (sd => rc($sw_data), list => rc($list), obj => rc($obj), pat => rc($pat));
    my $t = '{% for i in l %}{% switch i %}{% case "x" %}s{% case [1, 2] %}n'
          . '{% case [3 .. 4] %}r{% case /^o/ %}o{% case == lim %}p{% case eq name %}e'
          . '{% case =~ pat %}d{% case isa(RC::Obj) %}i{% case ref(HASH) %}h'
          . '{% case undef %}u{% default %}.{% end %}{% end %}';
    my $got;
    $got = Template::Stencil::_render($t, $sw_data) for 1 .. 50;
    is($got, 'onihue', 'switch output stable across runs');
    is(rc($sw_data),   $rc{sd},   'switch: data refcount unchanged');
    is(rc($list), $rc{list}, 'switch: topic list refcount unchanged');
    is(rc($obj),  $rc{obj},  'switch: object topic refcount unchanged');
    is(rc($pat),  $rc{pat},  'switch: qr// operand refcount unchanged');

    # errors out of the middle of a switch: a bad data pattern, and a strict
    # undef inside an arm - both after the topic was pushed
    for (1 .. 20) {
        eval { Template::Stencil::_render(
            '{% switch o %}{% case =~ bad %}x{% end %}', { %$sw_data, bad => '(' }) };
        eval { Template::Stencil::_render(
            '{% for i in l %}{% switch i %}{% case isa(RC::Obj) %}{% gone %}{% end %}{% end %}',
            $sw_data, 1) };
    }
    like($@, qr/undef value for 'gone'/, 'strict error inside an arm fired');
    is(rc($obj),  $rc{obj},  'switch errors: object topic refcount unchanged');
    is(rc($list), $rc{list}, 'switch errors: list refcount unchanged');
    is(rc($sw_data),   $rc{sd},   'switch errors: data refcount unchanged');
}

done_testing;
