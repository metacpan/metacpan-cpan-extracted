use strict;
use warnings;
use Test::More tests => 5;
use Text::Chump;

my $tc = Text::Chump->new;

ok( !eval { $tc->install(); 1 }, 'install with no arguments dies' );
like( $@, qr/name/, '... saying a name is needed' );
ok( !eval { $tc->install('link'); 1 }, 'install without a coderef dies' );
ok( !eval { $tc->install( 'link', 'not code' ); 1 }, 'install with something that is not code dies' );
is( $tc->chump('[foo|http://a.com]'), "<a href='http://a.com' >foo</a>",
    'and the default handler is still in place' );
