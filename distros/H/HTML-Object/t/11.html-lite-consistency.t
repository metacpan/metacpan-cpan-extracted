#!perl
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

BEGIN
{
    use_ok( 'HTML::Lite' )   || BAIL_OUT( 'Unable to load HTML::Lite' );
    use_ok( 'HTML::Parser' ) || BAIL_OUT( 'Unable to load HTML::Parser' );
};

use strict;
use warnings;
use utf8;

# Errors should be reported on the receiver without raising an exception.
sub fails
{
    my( $owner, $code, $message, $name ) = @_;
    my( $value, @warnings );
    local $SIG{__WARN__} = sub { push( @warnings, @_ ); };
    my $completed = eval { $value = $code->(); 1 };
    ok( $completed, "$name: no exception" ) or diag( $@ );
    ok( !defined( $value ), "$name: undefined result" );
    my $err = $owner->error;
    like( $err ? $err->message : '', $message, "$name: recorded error" );
    my @unexpected = grep { $_ !~ $message } @warnings;
    is( scalar( @unexpected ), 0, "$name: no unexpected warnings" ) or diag( @unexpected );
}

# The independent oracle uses HTML::Parser's decoded attribute and text events,
# never the offset or patch implementation of HTML::Lite.
my $source = "<p id='a' x='&notit; &ampx &copy; &amp'>日本 &notit; &ampx &copy; &amp;</p>";
my( $expected_attr, $expected_text );
my $p = HTML::Parser->new(
    api_version => 3,
    start_h => [ sub { $expected_attr = $_[0]->{x} }, 'attr' ],
    text_h => [ sub { $expected_text .= $_[0] }, 'dtext' ],
);
$p->parse( $source )->eof;
my $doc = HTML::Lite->new->parse_data( $source );
is( $doc->getElementById('a')->getAttribute('x'), $expected_attr, 'Attribute entity semantics agree with parser' );
is( $doc->getElementById('a')->textContent, $expected_text, 'Text entity prefixes agree with parser' );

my $bom = "\x{FEFF}前<div id='a'>後</div>";
my $bd = HTML::Lite->new->parse_data( $bom );
$bd->getElementById('a')->textContent('😀');
is( $bd->as_string, "\x{FEFF}前<div id='a'>😀</div>", 'BOM and Unicode source preceding a modified element are preserved' );
fails( 'HTML::Lite', sub { HTML::Lite->compile("<p>\0</p>") }, qr/NUL is not supported/, 'NUL in source is rejected' );
my $bn = $bd->getElementById('a');
fails( $bn, sub { $bn->setAttribute('x', "\0") }, qr/NUL is not supported/, 'NUL in modification is rejected' );

# Deterministic combinations exercise edits on different original offsets,
# including changed ids, duplicate attributes, empty strings and Unicode.
my @values = ('', '0', '日本語', 'é😀', '<>&"\'', 'line' . "\n" . 'break', '&amp; &notit;', "e\x{301}");
my $fixture = '<div id="root"><p id="p0" title="old">one</p><p id="p1" title="old">two</p><p id="p2">three</p></div>';
my $template = HTML::Lite->compile( $fixture );
srand( 84913 );
foreach my $trial ( 1 .. 100 )
{
    my $d = $template->document;
    my @ids = qw( p0 p1 p2 );
    my @text = qw( one two three );
    my @title = ('old', 'old', undef);
    for( 1 .. 12 )
    {
        my $i = int( rand(3) );
        my $n = $d->getElementById( $ids[$i] );
        my $op = int( rand(4) );
        my $value = $values[int( rand( @values ) )];
        if( $op == 0 )
        {
            $n->textContent( $value );
            $text[$i] = $value;
        }
        elsif( $op == 1 )
        {
            $n->setAttribute( title => $value );
            $title[$i] = $value;
        }
        elsif( $op == 2 )
        {
            $n->removeAttribute('title');
            $title[$i] = undef;
        }
        else
        {
            $ids[$i] = 'new-' . $i . '-' . int( rand(10000) );
            $n->setAttribute( id => $ids[$i] );
        }
    }
    my( @seen, $current );
    my $parser = HTML::Parser->new(
        api_version => 3,
        start_h => [ sub
        {
            my( $tag, $attr ) = @_;
            if( $tag eq 'p' )
            {
                $current = [ $attr->{id}, $attr->{title}, '' ];
                push( @seen, $current );
            }
        }, 'tagname,attr' ],
        text_h => [ sub { $current->[2] .= $_[0] if( $current ) }, 'dtext' ],
        end_h => [ sub { $current = undef if( $_[0] eq 'p' ) }, 'tagname' ],
    );
    $parser->parse( $d->as_string )->eof;
    is_deeply( \@seen, [ map { [ $ids[$_], $title[$_], $text[$_] ] } 0 .. 2 ], "Oracle agrees with edit sequence $trial" );
    is( $d->getElementById('root')->textContent, join( '', @text ), "Pending ancestor text agrees with sequence $trial" );
}
is( $template->document->as_string, $fixture, 'Template is unmodified after 100 independent documents' );

done_testing();

__END__
