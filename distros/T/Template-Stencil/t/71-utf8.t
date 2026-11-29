#!perl
use 5.010;
use strict;
use warnings;
use utf8;
use Test::More;
use Template::Stencil;

# Test names and diagnostics here carry non-ASCII text: send them as UTF-8.
binmode(Test::More->builder->$_, ':encoding(UTF-8)')
    for qw(output failure_output todo_output);

# Dedicated multibyte coverage under the engine-owns-encoding rules:
# output is always valid UTF-8 bytes by default; chars => 1 gives
# flagged strings.

my $bytes = Template::Stencil->new;
my $chars = Template::Stencil->new(chars => 1);

sub dec { my $b = shift; utf8::decode($b) or die 'invalid utf8'; $b }

# UTF-8 template source (this file is `use utf8`).
{
    my $tmpl = 'héllo {% name %} ☃';
    is(dec($bytes->render($tmpl, { name => 'wörld' })),
       'héllo wörld ☃', 'utf8 source + utf8 data');
    is($chars->render($tmpl, { name => 'wörld' }),
       'héllo wörld ☃', 'chars mode direct compare');
}

# Mixed internal representations of the same text agree.
{
    my $l1 = "caf\x{e9}";                       # latin-1 repped
    my $up = $l1; utf8::upgrade($up);           # utf8 repped
    is($bytes->render('{% v %}', { v => $l1 }),
       $bytes->render('{% v %}', { v => $up }),
       'latin1 and utf8 reps render identical bytes');
}

# Escaping never corrupts multibyte sequences.
{
    my $v = '<б>&"я"';
    my $out = dec($bytes->render('{% v %}', { v => $v }));
    is($out, '&lt;б&gt;&amp;&quot;я&quot;', 'escape around multibyte');
}

# Filters on multibyte (chars mode for direct eq).
is($chars->render('{% v | upper %}', { v => 'straße αβγ' }),
   uc('straße αβγ'), 'upper matches uc');
is($chars->render('{% v | lower %}', { v => 'STRASSE ΑΒΓ' }),
   lc('STRASSE ΑΒΓ'), 'lower matches lc');
is($chars->render('{% v | trim %}', { v => "  ☃  " }), '☃',
   'trim keeps multibyte');
is(dec($bytes->render('{% v | uri %}', { v => 'café' })),
   'caf%C3%A9', 'uri percent-encodes utf8 bytes');

# Multibyte in every structural position: keys, paths, includes are
# byte-based; hash keys with multibyte sort bytewise but render intact.
{
    my $out = dec($bytes->render('{% for k, v in h %}{% k %}={% v %};{% end %}',
                                 { h => { 'é' => 1, 'a' => 2 } }));
    is($out, 'a=2;é=1;', 'multibyte hash keys iterate and render');
}

# String comparisons follow perl semantics on flagged strings.
is($chars->render(q[{% if v eq 'é' %}y{% else %}n{% end %}],
                  { v => 'é' }), 'y', 'multibyte eq');

# switch compares by code point, whichever way perl happens to store the
# topic: every case below runs with the latin-1 form and the UTF-8 form.
{
    my $t = '{% switch v %}{% case "café" %}str{% case /^.{3}é$/ %}rx'
          . '{% case ["naïve", "☃"] %}list{% case ["a" .. "z"] %}az'
          . '{% default %}other{% end %}';
    # a string range compares like perl's ge/le: 'thé' is inside
    # ["a" .. "z"] ('t' le 'z'); only something starting above 'z' is out
    my %want = ('café' => 'str', 'thé' => 'az', 'cafè' => 'az',
                'xyzé' => 'rx', 'naïve' => 'list', '☃' => 'list',
                'm' => 'az', 'é' => 'other');
    for my $v (sort keys %want) {
        my $l1 = $v;
        my @forms = (['UTF-8', do { my $u = $v; utf8::upgrade($u); $u }]);
        push @forms, ['latin-1', $l1] if utf8::downgrade($l1, 1);
        for my $f (@forms) {
            is($chars->render($t, { v => $f->[1] }), $want{$v},
               "switch on '$v' ($f->[0]): $want{$v}");
        }
    }
}
is($chars->render('{% switch v %}{% case /^.$/ %}one{% default %}more{% end %}',
                  { v => '☃' }), 'one', 'a regex . is one character, not one byte');
is($chars->render('{% switch v %}{% case /É/i %}y{% default %}n{% end %}',
                  { v => 'é' }), 'n', '/i folds ASCII only (é is not É)');
is($chars->render('{% switch v %}{% case /CAFÉ/i %}y{% default %}n{% end %}',
                  { v => 'cafÉ' }), 'y', '... but still folds the ASCII letters around it');
is($chars->render('{% switch v %}{% case =~ p %}y{% default %}n{% end %}',
                  { v => 'le ☃ fond', p => qr/☃/ }), 'y', 'a multibyte data pattern');
is(dec($bytes->render('{% switch v %}{% case "é" %}<é>{% end %}', { v => 'é' })),
   '<é>', 'an arm\'s multibyte text comes out as UTF-8 bytes');

# Content-Length correctness: byte length, not char length.
{
    my $out = $bytes->render('{% v %}', { v => '☃' });
    is(length $out, 3, 'snowman is three bytes');
}

done_testing;
