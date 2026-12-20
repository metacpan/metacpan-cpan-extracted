use strict;
use warnings;
use Test::More;
use HTML::TreeBuilder::LibXML;

# https://github.com/tokuhirom/HTML-TreeBuilder-LibXML/issues/14
# as_HTML must not escape <, > and & inside <script> and <style>.

my $html = q{<div id="x"><script>var a = 5 > 3 && 2 < 1;</script><style>a > b { color: red }</style><p>x &amp; y &lt; z</p><script></script></div>};

my $tree = HTML::TreeBuilder::LibXML->new;
$tree->parse($html);
$tree->eof;

my ($div) = $tree->findnodes('//div');
my $expected = q{<div id="x"><script>var a = 5 > 3 && 2 < 1;</script><style>a > b { color: red }</style><p>x &amp; y &lt; z</p><script></script></div>};

is $div->as_HTML, $expected, 'raw text of script/style is not escaped';
is $div->as_HTML, $expected, 'the tree is restored after as_HTML';
like $tree->as_HTML, qr{<script>var a = 5 > 3 && 2 < 1;</script>}, 'whole tree';

my ($script) = $tree->findnodes('//script');
is $script->as_text, 'var a = 5 > 3 && 2 < 1;', 'script content is unchanged';

is $tree->disembowel->as_HTML, $expected, 'disembowel (the case in the issue)';

done_testing;
