use v5.26;
use warnings;
use utf8;
use open IO => ':utf8', ':std';
use Test::More;
use Text::Visible;
use Text::VisualWidth::PP qw(vwidth);

my $v = Text::Visible->new;
my %t = $v->table;

is_deeply [ grep { not $t{$_} }
	    qw(nul soh stx us ht nl np sp del nbsp fwsp
	       nnbsp ensp emsp thinsp hairsp zwsp) ], [], 'all names';

is $t{fwsp}{code},    "\x{3000}", 'fwsp code';
is $t{fwsp}{s},       "\x{303C}", 'fwsp symbol';
is $t{nbsp}{s},       "\x{237D}", 'nbsp symbol';
is $t{nl}{m},         "\x{23CE}", 'nl mark';
is $t{nl}{default},   'm',        'nl default';
is $t{esc}{default},  '0',        'esc default';
is $t{ht}{default},   't',        'ht default';
is $t{$_}{s}, "\x{237D}", "$_ symbol" for qw(nnbsp ensp emsp thinsp hairsp zwsp);
is $t{fwsp}{e}, '\x{3000}', 'fwsp escape';
is $t{nl}{e},   '\n',       'nl escape';
is $t{soh}{e},  '\x01',     'soh escape';

# a symbol is as wide as its character
for my $n (grep { not /^(?:zwsp|ht)$/ } $v->names) {
    my $c = $t{$n}{code};
    next if $c =~ /[\x00-\x1f\x7f]/;
    is vwidth($t{$n}{s}), vwidth($c), "width of $n";
}

# define, undefine, alias: each object has its own table
my $w = Text::Visible->new;
$w->define(nbsp => { s => '␣' })->define(ideo => { code => "\x{3001}", s => 'X' });
is $w->kind_of(nbsp => 's'), '␣', 'define changes a field';
is $w->kind_of(nbsp => 'm'), '␣', 'other fields stay (no m: default kind)';
is +{ $w->table }->{ideo}{e}, '\x{3001}', 'escape computed';
is $v->kind_of(nbsp => 's'), "\x{237D}", 'other object unchanged';
is(Text::Visible->new->kind_of(nbsp => 's'), "\x{237D}", 'module table unchanged');
$w->undefine('zwsp');
ok !(grep { $_ eq 'zwsp' } $w->names), 'undefine';
$w->alias(idesp => 'fwsp');
ok !(grep { $_ eq 'idesp' } $w->names), 'alias not in names';

is $v->kind_of(esc => 'm'), "\x{21B0}", 'kind m';
is $v->kind_of(sp  => 'x'), "\x{00B7}", 'fallback to default kind';
is $v->kind_of(esc => 'x'), "\x{241B}", 'fallback to s when default is 0';

my $u = Text::Visible->new(table => { foo => { code => 'F', s => 'f', default => 's' } });
is_deeply [ $u->names ], [ 'foo' ], 'own table';

done_testing;
