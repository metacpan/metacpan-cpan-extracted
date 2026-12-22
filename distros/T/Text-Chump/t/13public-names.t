use strict;
use warnings;
use Test::More;
use Text::Chump;

my $tc = Text::Chump->new;

for my $name (qw(chump_link chump_image chump_url make_link is_url)) {
    can_ok( $tc, $name, "_$name" );
}

is( $tc->chump_link( {}, 'http://a.com', 'a' ), "<a href='http://a.com' >a</a>", 'chump_link' );
is( $tc->chump_image( { border => '' }, 'http://a.com/i.png', 'i' ),
    "<img src='http://a.com/i.png' alt='i' title='i'  />", 'chump_image' );
is( $tc->chump_url( { urls => 1 }, 'see http://a.com' ), "see <a href='http://a.com' >http://a.com</a>", 'chump_url' );
is( $tc->make_link( 'http://a.com', 'a', { target => '_top' } ), "<a href='http://a.com'  target='_top'>a</a>", 'make_link' );
ok( $tc->is_url('http://a.com') && !$tc->is_url('a http://a.com'), 'is_url' );

# The old names still work.
is( $tc->_chump_link( {}, 'http://a.com', 'a' ), $tc->chump_link( {}, 'http://a.com', 'a' ), '_chump_link is an alias' );

# A plugin can call a default handler by its public name.
$tc->install( 'link', sub { my ( $opts, $url, $label ) = @_; '*' . $tc->chump_link( $opts, $url, $label ) . '*' } );
is( $tc->chump('[a|http://a.com]'), "*<a href='http://a.com' >a</a>*", 'a plugin can wrap chump_link' );

# Overriding a public method in a subclass changes chump()'s output.
{
    package My::Chump;
    our @ISA = ('Text::Chump');
    sub make_link { my ( $self, $link, $text ) = @_; "<$text -> $link>" }
}
my $sub = My::Chump->new;
is( $sub->chump('[a|http://a.com] http://b.com'), '<a -> http://a.com> <http://b.com -> http://b.com>',
    'a subclass can override make_link' );

done_testing;
