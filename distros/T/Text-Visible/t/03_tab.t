use v5.26;
use warnings;
use utf8;
use open IO => ':utf8', ':std';
use Test::More;
use Text::Visible;

my $v = Text::Visible->new->reset->set(ht => 1);
is $v->convert("a\tbc\tdef\n"), "a╺──────bc╺─────def\n", 'needle, tabstop 8';
is $v->convert("日本\tx"), "日本╺───x", 'wide characters count two';
is $v->convert("\e[1ma\e[m\tb"), "\e[1ma\e[m╺──────b", 'colors count zero';
is(Text::Visible->new->reset->set(ht => 's')->convert("a\tb"), "a\x{2409}b", 'ht=s');
is(Text::Visible->new->convert("a\tb c"), "a╺──────b\x{b7}c", 'default: expand, then the others');

my $w = Text::Visible->new->reset->set(ht => 1)->tabstop(4)->tabstyle('dot');
isnt $w->convert("a\tb"), $v->convert("a\tb"), 'tab options';
is $v->convert("a\tb"), "a╺──────b", 'other object keeps its tab style';
is(Text::Visible->new->reset->set(ht => 1)->tabhead('X')->tabspace('LOW LINE')->convert("a\tb"),
   "aX______b", 'tabhead and tabspace');
is(Text::Visible->new->reset->convert("a\tb"), "a\tb", 'ht=0');
eval { $v->tabhead('NO SUCH CHARACTER NAME') };
like $@, qr/invalid name/, 'invalid name';
is(Text::Visible->new->repeat("np")->convert("a\tb\fc\n"), "a╺──────b⎘\fc⏎", q(form feed after a tab));
ok((grep { $_ eq 'needle' } Text::Visible::tabstyles()), 'tabstyles');

my $star = eval { Text::Visible->new->reset->set(ht => 1)->tabhead('black star')->convert("a\tb") } // $@;
is $star, "a\x{2605}" . ("\x{2500}" x 6) . "b", 'loose name for tabhead';
is(Text::Visible->new->set(ht => 1)->tabstyle(q(emspace))->convert("a\tb"), "a" . ("\x{2003}" x 7) . "b", q(the tab style is not converted));
is(Text::Visible->new->reset->set(ht => 1, esc => 1)->convert("\e[1mx\tb"), "\x{241B}[1mx\x{257A}\x{2500}\x{2500}b", q(symbols are counted when tabs are expanded));
eval { Text::Visible->new->tabstyle(q(nosuch)) }; like $@, qr/^nosuch: unknown tab style/, q(unknown tab style at once);

done_testing;
