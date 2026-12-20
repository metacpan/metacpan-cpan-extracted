use v5.26;
use warnings;
use utf8;
use open IO => ':utf8', ':std';
use Test::More;
use Text::Visible;

my $v = Text::Visible->new;
is $v->convert("a b\x{3000}c\x{a0}d\x02\n"),
    "a\x{b7}b\x{303C}c\x{237D}d\x{2402}\x{23CE}", 'defaults';
is $v->convert("\e[1mx\e[m"), "\e[1mx\e[m", 'esc off keeps colors';

$v->set(sp => 0, nl => 's');
is $v->convert(" \n"), " \x{240A}", 'pairs';
$v->load_params('sp=1,nl=0');
is $v->convert(" \n"), "\x{b7}\n", 'string';
is $v->setting('sp'), 1, 'setting';
$v->set(esc => 1);
is $v->convert("\e"), "\x{241B}", 'esc=1 falls back to s';
$v->set(sp => 'c');
is $v->convert(" "), " ", 'c leaves sp';
$v->set(bel => 'c');
is $v->convert("\a"), "^G", 'c';
$v->set(bel => 'e');
is $v->convert("\a"), '\a', 'e';
$v->set(sp => '_');
is $v->convert(" "), "_", 'literal';
$v->set(sp => 'OPEN BOX');
is $v->convert(" "), "\x{2423}", 'Unicode name';
$v->set(sp => '<>');
is $v->convert(" "), "<>", 'other string';

my $w = Text::Visible->new->alias(idesp => 'fwsp');
$w->load_params('idesp=0');
is $w->convert("\x{3000}"), "\x{3000}", 'alias';
is $w->setting('idesp'), 0, 'setting of alias';
eval { $w->set(nosuch => 1) };
like $@, qr/nosuch/, 'unknown name dies';
eval { $w->load_params('nosuch=1') };
like $@, qr/nosuch/, 'unknown name in a string dies';
$w->load_params('*=0');
is $w->convert("\x02 \x{3000}\n"), "\x02 \x{3000}\n", 'wildcard';
$w->load_params('all=s');
is $w->convert("\x02 \n"), "\x{2402}\x{2420}\x{240A}", 'all';
$w->load_params('m');
is $w->convert(" \n"), "\x{b7}\x{23CE}", 'no name means all';
$w->load_params('fwsp=nbsp=0');
is $w->convert("\x{3000}\x{a0}"), "\x{3000}\x{a0}", 'chain';

is(Text::Visible->new->load_params(qw(s m))->convert(" \x02"), "\x{b7}\x{2402}", q(load_params: strings without names));
eval { Text::Visible->new->set(qw(s m)) }; like $@, qr/^s: unknown name/, q(set: words are pairs; strings go to load_params);
is(Text::Visible->new->set(sp => q(=))->convert("\x02 "), "\x{2402}=", q(set: a value with "="));
eval { Text::Visible->new->set(q(sp)) }; like $@, qr/odd number/, q(set: odd number of arguments);
is(Text::Visible->new->reset->load_params(q(sp=sp))->convert(q( )), q(sp), q(load_params: no Unicode names, as cat-v -c));
is(Text::Visible->new->set(sp => q(open box))->convert(q( )), "\x{2423}", q(loose Unicode name));
eval { Text::Visible->new->set(nosuch => 1) }; is $@, "nosuch: unknown name\n", q(message without location);
eval { Text::Visible->new->load_params(q(nosuch=1)) }; is $@, "nosuch: Unknown label\n", q(message of LabeledParam without location);
is(Text::Visible->new->reset->alias(idesp => q(fwsp))->set(fwsp => 1)->repeat(q(idesp))->convert("\x{3000}"), "\x{303C}\x{3000}", q(repeat takes an alias));
my $r = Text::Visible->new->repeat(qw(nl np));
is $r->convert("a\n\f"), "a\x{23CE}\n\x{2398}\f", 'repeat';
is_deeply [ $r->repeat ], [ qw(nl np) ], 'repeat list';

my $e = Text::Visible->new->reset->load_params('all=e')->escape_backslash(1);
is $e->convert("\\\t"), '\\\\\t', 'escape backslash';

my $c = Text::Visible->new->colorize(sub { "<$_[0]>" });
is $c->convert("a b"), "a<\x{b7}>b", 'colorize';

my $x = Text::Visible->new->reset;
is $x->convert("a\tb \n"), "a\tb \n", 'reset';

my %map = Text::Visible->new->reset->set(fwsp => 1)->map;
is_deeply [ keys %map ], [ "\x{3000}" ], 'map';
like   "\x{3000}", Text::Visible->new->regex, 'regex';
unlike "\t",       Text::Visible->new->regex, 'expanded ht not in regex';
unlike "x", Text::Visible->new->reset->regex, 'empty regex';

done_testing;
