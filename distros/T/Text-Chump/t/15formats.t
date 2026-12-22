use strict;
use warnings;
use Test::More;
use Text::Chump;

my $text = q{see [the site|http://a.com] and http://b.com, +[a pic|http://a.com/i.png] }
    . q{and +[logo|http://c.com|http://a.com/l.png]};

my $md = Text::Chump->new( { format => 'markdown' } );
is( $md->chump($text),
    q{see [the site](http://a.com) and <http://b.com>, ![a pic](http://a.com/i.png) }
        . q{and [![logo](http://a.com/l.png)](http://c.com)},
    'markdown' );
is( $md->chump(q{[a [b] c|http://a.com/x_(y)]}), q{[a \[b\] c](http://a.com/x_%28y%29)},
    'markdown escapes brackets in labels and parentheses in URLs' );
is( $md->chump('[http://a.com]'), '<http://a.com>', 'a link labelled with its URL' );

my $txt = Text::Chump->new( { format => 'text' } );
is( $txt->chump($text),
    q{see the site (http://a.com) and http://b.com, a pic (http://a.com/i.png) }
        . q{and logo (http://a.com/l.png) (http://c.com)},
    'plain text' );
is( $txt->chump('[http://a.com]'), 'http://a.com', 'a link labelled with its URL' );

my $html = Text::Chump->new;
is( $html->chump( '[x|http://a.com]', { format => 'markdown' } ), '[x](http://a.com)', 'chump() can choose a format' );
is( $html->chump('[x|http://a.com]'), q{<a href='http://a.com' >x</a>}, 'html is the default' );

ok( !eval { Text::Chump->new( { format => 'rtf' } ); 1 }, 'an unknown format in new() dies' );
ok( !eval { $html->chump( 'x', { format => 'rtf' } ); 1 }, 'an unknown format in chump() dies' );

done_testing;
