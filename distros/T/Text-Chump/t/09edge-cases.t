use strict;
use warnings;
use Test::More tests => 17;
use Scalar::Util qw(weaken);
use Text::Chump;

my $tc = Text::Chump->new;

# "0" is a label and a text like any other.
is(
    $tc->chump('[0|http://x.com]'),
    "<a href='http://x.com' >0</a>",
    'a link labelled 0 keeps its label'
);
is( $tc->chump('0'), '0', 'chump("0") returns "0"' );
is(
    $tc->chump('+[0|http://x.com/i.png]'),
    "<img src='http://x.com/i.png' alt='0' title='0' border='0' />",
    'an image with alt text 0 keeps it'
);
{
    my $t = Text::Chump->new;
    $t->install( 'link', sub { '0' }, '^n$' );
    is( $t->chump('[n|x]'), '0', 'a plugin that returns 0 is used' );
}

# Only a part that is a URL, not one that contains a URL, is taken as the URL.
is(
    $tc->chump('[see http://a.com|http://b.com]'),
    "<a href='http://b.com' >see http://a.com</a>",
    'a label containing a URL is not taken for the link'
);

# The default handlers can be called before chump() has been.
{
    my $t = Text::Chump->new;
    is(
        eval { $t->_chump_image( {}, 'http://i/x.png', 'alt', 'http://l' ) },
        "<a href='http://l' ><img src='http://i/x.png' alt='alt' title='alt'  /></a>",
        '_chump_image works before any chump() call'
    ) or diag $@;
    is(
        eval { $t->_chump_url( { urls => 1 }, 'go to http://a.com now' ) },
        "go to <a href='http://a.com' >http://a.com</a> now",
        '_chump_url works before any chump() call'
    ) or diag $@;
}

# Objects are freed when they go out of scope.
{
    my $weak;
    {
        my $t = Text::Chump->new;
        $t->chump('[foo|http://a.com] http://b.com');
        $weak = $t;
        weaken($weak);
    }
    ok( !defined $weak, 'a Text::Chump object is freed after use' );
}

# New types with any one-character marker that isn't a letter or digit.
{
    my $t = Text::Chump->new;
    $t->new_type( 'star', '*', sub { "STAR($_[2])" } );
    is( $t->chump('*[foo|http://a.com]'),
        'STAR(foo)', 'a type marked with a regexp metacharacter works' );
    is(
        $t->chump('x[foo|http://a.com]'),
        "x<a href='http://a.com' >foo</a>",
        'other characters are not taken as markers'
    );
    ok(
        !eval {
            $t->new_type( 'dee', 'D', sub { 'D' } );
            1;
        },
        'a letter is refused as a marker'
    );
    ok(
        !eval {
            $t->new_type( 'long', '**', sub { 'L' } );
            1;
        },
        'a marker longer than one character is refused'
    );
}

# A plugin that dies is reported.
{
    my $t = Text::Chump->new;
    $t->install( 'link', sub { die "plugin broke\n" } );
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    is( $t->chump('[foo|http://a.com]'),
        '[foo|http://a.com]', 'the text is left alone when a plugin dies' );
    like( "@warnings", qr/plugin broke/, 'and the error is passed on as a warning' );
}

# The options hashes passed in are not changed.
{
    my %new  = ( border => 1 );
    my %opts = ( border => 2 );
    my $t    = Text::Chump->new( \%new );
    $t->chump( '[+foo|http://a.com/i.png]', \%opts );
    is_deeply( \%opts, { border => 2 }, "chump() leaves the caller's options alone" );
    is_deeply( \%new,  { border => 1 }, "new() leaves the caller's options alone" );
}

# As the documentation advises, escaping the input first makes the output safe.
{
    my $escape = sub {
        my $s = shift;
        $s =~ s/&/&amp;/g;
        $s =~ s/</&lt;/g;
        $s =~ s/>/&gt;/g;
        $s =~ s/"/&quot;/g;
        $s =~ s/'/&#39;/g;
        $s;
    };
    my $out = $tc->chump( $escape->(q{[<script>x</script>|http://a.com/' onmouseover='y]}) );
    unlike(
        $out,
        qr/<script|' onmouseover/,
        'escaped input gives no markup or attribute injection'
    );
}
