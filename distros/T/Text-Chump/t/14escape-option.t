use strict;
use warnings;
use Test::More;
use Text::Chump;

my $tc = Text::Chump->new( { escape => 1 } );

is( $tc->chump(q{<b>[<i>x</i>|http://a.com/?a=1&b=2]</b>}),
    q{&lt;b&gt;<a href='http://a.com/?a=1&amp;b=2' >&lt;i&gt;x&lt;/i&gt;</a>&lt;/b&gt;},
    'text, labels and URLs are escaped' );
is( $tc->chump(q{see http://a.com/?a=1&b=2 <now>}),
    q{see <a href='http://a.com/?a=1&amp;b=2' >http://a.com/?a=1&amp;b=2</a> &lt;now&gt;},
    'bare URLs and the text around them are escaped' );
is( $tc->chump(q{+[it's "it"|http://a.com/i.png]}),
    q{<img src='http://a.com/i.png' alt='it&#39;s &quot;it&quot;' title='it&#39;s &quot;it&quot;' border='0' />},
    'alt text is escaped' );
unlike( $tc->chump(q{[x|http://a.com/' onmouseover='y]}), qr/' onmouseover/, 'no breaking out of an attribute' );
is( $tc->chump( q{[<x>|http://a.com]}, { links => 0 } ), q{[&lt;x&gt;|http://a.com]}, 'unprocessed markup is escaped' );
is( Text::Chump->new( { escape => 1, target => q{a'b} } )->chump('[x|http://a.com]'),
    q{<a href='http://a.com'  target='a&#39;b'>x</a>}, 'the target is escaped' );
is( $tc->chump( q{<b>}, { escape => 0 } ), q{<b>}, 'chump() can turn it off' );

my $plain = Text::Chump->new;
is( $plain->chump(q{<b>[x|http://a.com/?a=1&b=2]}), q{<b><a href='http://a.com/?a=1&b=2' >x</a>}, 'off by default' );
is( $plain->chump( q{<b>}, { escape => 1 } ), q{&lt;b&gt;}, 'chump() can turn it on' );
is( $plain->escape_html(q{<a href="x">'&'</a>}), q{&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;},
    'escape_html, for plugins' );

done_testing;
