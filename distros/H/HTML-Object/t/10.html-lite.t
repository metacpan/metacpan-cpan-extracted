#!perl
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    use Encode ();
    use File::Temp qw( tempfile );
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

BEGIN
{
    use_ok( 'HTML::Lite' ) || BAIL_OUT( 'Unable to load HTML::Lite' );
};

use strict;
use warnings;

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

my $source = qq{<!DOCTYPE html>\r\n<!-- préambule 日本語 -->\n<div ID='facture' class="one two" data-empty checked data-label="東京 &amp; café">左<img id="qr" SRC='old.png' alt="日本語"/> <span id="amount">¥100 &amp; 200</span><b>😀</b><!-- ignored -->右</div>\n};
my $template = HTML::Lite->compile( $source );
my $doc = $template->document;
is( $doc->as_string, $source, 'Untouched source is preserved exactly' );
is( $template->checksum, HTML::Lite->checksum( $source ), 'Checksum is based on the original UTF-8 bytes' );
isnt( $template->checksum, HTML::Lite->checksum( $source . ' ' ), 'Source changes alter the checksum' );

my $div = $doc->querySelector( 'div#facture.one[data-label="東京 & café"]' );
isa_ok( $div, 'HTML::Lite::Element' );
is( $div->tag, 'div', 'Compound selector matches an element' );
is( $div->getAttribute( 'DATA-LABEL' ), '東京 & café', 'Unicode and entity decoding of attributes' );
ok( $div->hasAttribute( 'checked' ), 'Boolean attribute is present' );
is( $div->getAttribute( 'checked' ), '', 'Boolean attribute has an empty DOM value' );
is( $div->getAttribute( 'unknown' ), undef, 'Unknown attribute is absent' );
is( $div->textContent, '左 ¥100 & 200😀右', 'Descendant text, Unicode and entities are decoded' );
is( scalar( @{ $doc->querySelectorAll( '*' ) } ), 4, 'All elements are found in document order' );
is( scalar( @{ $doc->querySelectorAll( '.two' ) } ), 1, 'Class matching uses whole whitespace-separated tokens' );
is( scalar( @{ $doc->querySelectorAll( '[data-empty]' ) } ), 1, 'Attribute presence selector' );
is( $doc->querySelector( '.tw' ), undef, 'Class substring is not a match' );
is( $doc->querySelector( 'does-not-exist' ), undef, 'No match returns undef' );

my $qr = $doc->getElementById( 'qr' );
is( $qr->parentNode->getAttribute('id'), 'facture', 'Parent index is correct' );
$qr->setAttribute( src => "https://example.test/日本語?a=1&b=2" )->setAttribute( title => 'a "quote" & < >' );
$div->setAttribute( id => 'invoice' )->removeAttribute( 'checked' );
my $amount = $doc->querySelector( '#amount' );
$amount->textContent( '日本 & <€> 😀' );
is( $doc->getElementById('facture'), undef, 'Changing id invalidates its original lookup' );
is( $doc->getElementById('invoice')->tag, 'div', 'Changed id works with the cached id index' );
is( $doc->querySelector( '[checked]' ), undef, 'Removed attributes are invisible to selectors' );
is( $doc->querySelector( 'img[title]' )->getAttribute('src'), 'https://example.test/日本語?a=1&b=2', 'Selectors see newly added attributes' );
is( $amount->textContent, '日本 & <€> 😀', 'Text getter sees pending replacement' );
is( $div->textContent, '左 日本 & <€> 😀😀右', 'Ancestor text sees descendant replacement' );

my $rendered = $doc->as_string;
like( $rendered, qr/\Q<!DOCTYPE html>\E\r\n\Q<!-- préambule 日本語 -->\E/, 'Unmodified prefix including CRLF is preserved' );
like( $rendered, qr{\QSRC="https://example.test/日本語?a=1&amp;b=2"\E}, 'Attribute edits are escaped and preserve original name case' );
like( $rendered, qr/\Qtitle="a &quot;quote&quot; &amp; &lt; &gt;"\E/, 'Quotes and HTML delimiters are escaped' );
like( $rendered, qr/\Q日本 &amp; &lt;€&gt; 😀\E/, 'Text content is escaped without losing Unicode' );
is( $doc->as_string, $rendered, 'Rendering is repeatable' );
my $parsed = HTML::Lite->new->parse_data( $rendered );
is( $parsed->getElementById('invoice')->textContent, $div->textContent, 'Rendered document matches edited text after re-indexing' );
is( $parsed->getElementById('qr')->getAttribute('title'), $qr->getAttribute('title'), 'Rendered document matches edited attribute after re-indexing' );
is( $template->document->as_string, $source, 'New document sharing a compiled template is independent' );

# Replacing a parent removes its descendants from lookup and their edits
# from the final document, even if the descendants were edited first.
$div->textContent( '親' );
is( $doc->getElementById('qr'), undef, 'Descendant id is hidden after replacing parent text' );
is( scalar( @{ $doc->querySelectorAll('*') } ), 1, 'Descendant nodes are hidden' );
fails( $qr, sub { $qr->getAttribute('src') }, qr/removed by a text replacement/, 'Existing handle to removed node' );
fails( $amount, sub { $amount->setAttribute(class => 'x') }, qr/removed by a text replacement/, 'Removed node cannot be modified' );
like( $doc->as_string, qr/>親<\/div>/, 'Parent replacement supersedes descendant modifications' );
unlike( $doc->as_string, qr/example\.test/, 'Superseded attribute edits are excluded' );
$div->textContent( '再' );
is( $div->textContent, '再', 'Last text replacement wins' );

my $old = $div;
$doc->parse_data('<p></p><p>tail</p>');
fails( $old, sub { $old->tag }, qr/earlier document/, 'Reparsing invalidates old handles' );
my $empty = $doc->querySelector('p');
$empty->textContent('first')->setAttribute(id => 'new');
is( $doc->as_string, '<p id="new">first</p><p>tail</p>', 'Adjacent zero-width text insertion and attribute edit are safe' );
fails( $doc, sub { $doc->parse_data('<div><span></div>') }, qr/Unexpected closing/, 'Mismatched HTML is rejected' );
is( $doc->querySelector('#new')->textContent, 'first', 'Failed parse leaves the previous document intact' );

my $attrs = HTML::Lite->new->parse_data( q{<input a=one A='two' disabled data-empty="" b= >} );
my $input = $attrs->querySelector('input');
is( $input->getAttribute('a'), 'one', 'First duplicate attribute wins' );
$input->setAttribute( a => 'new' )->removeAttribute('disabled')->setAttribute( b => '' )->setAttribute( data_zero => '0' );
my $again = HTML::Lite->new->parse_data( $attrs->as_string )->querySelector('input');
is( $again->getAttribute('a'), 'new', 'Replacing duplicate attribute does not expose stale value' );
is( $again->getAttribute('b'), '', 'Explicit empty unquoted value is edited safely' );
is( $again->getAttribute('data_zero'), '0', 'Zero is not mistaken for undef' );
ok( !$again->hasAttribute('disabled'), 'Boolean attribute can be removed' );
$input->removeAttribute('a');
ok( !HTML::Lite->new->parse_data( $attrs->as_string )->querySelector('input')->hasAttribute('a'), 'All occurrences of removed duplicate attribute disappear' );

my $ids = HTML::Lite->new->parse_data('<p id="same"></p><p id="same"></p><p></p>');
is( scalar( @{ $ids->querySelectorAll('#same') } ), 2, 'Duplicate IDs preserve document order' );
$ids->querySelector('#same')->removeAttribute('id');
is( scalar( @{ $ids->querySelectorAll('#same') } ), 1, 'Duplicate ID index accounts for removal' );
$ids->querySelector('p')->setAttribute( id => 'same' );
is( scalar( @{ $ids->querySelectorAll('#same') } ), 2, 'ID index accounts for addition' );

my $literal = HTML::Lite->new->parse_data('<script>let x = "<p>&amp;";</script><textarea>&amp; 日本</textarea>');
is( $literal->querySelector('script')->textContent, 'let x = "<p>&amp;";', 'Raw script text is not entity-decoded' );
is( $literal->querySelector('p'), undef, 'Fake tags inside script are not indexed' );
is( $literal->querySelector('textarea')->textContent, '& 日本', 'RCDATA is decoded' );
$literal->querySelector('textarea')->textContent('</textarea><script>');
unlike( $literal->as_string, qr/<textarea><\/textarea><script>/, 'Textarea replacement escapes markup' );
my $script = $literal->querySelector('script');
foreach my $case (
    [ $script, sub { $script->textContent('x') }, qr/Cannot replace text/ ],
    [ $input, sub { $input->textContent('x') }, qr/Cannot replace text/ ],
    [ $input, sub { $input->setAttribute('x y', 'x') }, qr/Unsupported attribute/ ],
    [ $input, sub { $input->setAttribute('x', undef) }, qr/Expected a decoded/ ],
    [ $doc, sub { $doc->querySelector('div span') }, qr/Unsupported selector/ ],
    [ $doc, sub { $doc->querySelector('p:first-child') }, qr/Unsupported selector/ ],
    [ $doc, sub { $doc->querySelector('p,span') }, qr/Unsupported selector/ ],
    [ 'HTML::Lite', sub { HTML::Lite->compile('<p>') }, qr/Unclosed element/ ],
    [ 'HTML::Lite', sub { HTML::Lite->compile('<div/>') }, qr/Non-void element/ ],
    [ 'HTML::Lite', sub { HTML::Lite->compile('<svg></svg>') }, qr/Foreign content/ ],
    [ 'HTML::Lite', sub { HTML::Lite->compile('<img src=foo/>') }, qr/Ambiguous unquoted/ ],
)
{
    fails( @$case, 'Unsupported or unsafe operation' );
}
is( HTML::Lite->new->parse_data('')->as_string, '', 'Empty source is permitted' );
is( HTML::Lite->new->parse_data('<br/>')->as_string, '<br/>', 'Explicit void closing slash is preserved' );
is( HTML::Lite->new->parse_data('<br />')->querySelector('br')->textContent, '', 'Void element has no text' );

my( $fh, $file ) = tempfile( UNLINK => 1 );
binmode( $fh );
print $fh Encode::encode('UTF-8', $source);
close( $fh );
is( HTML::Lite->new->parse_file( $file )->as_string, $source, 'parse_file uses strict UTF-8 decoding' );
my( $bad, $bad_file ) = tempfile( UNLINK => 1 );
binmode( $bad );
print $bad "\xFF";
close( $bad );
my $file_doc = HTML::Lite->new;
fails( $file_doc, sub { $file_doc->parse_file( $bad_file ) }, qr/Invalid UTF-8/, 'Malformed UTF-8 is rejected' );

isa_ok( $template, 'Module::Generic' );
isa_ok( $doc, 'Module::Generic' );
isa_ok( $input, 'Module::Generic' );
my $unparsed = HTML::Lite->new;
fails( $unparsed, sub { $unparsed->as_string }, qr/No HTML document/, 'Serialising an unparsed document' );
fails( $unparsed, sub { $unparsed->getElementById('x') }, qr/No HTML document/, 'ID lookup before parsing' );
fails( $unparsed, sub { $unparsed->querySelector('p') }, qr/No HTML document/, 'Selector before parsing' );
fails( $unparsed, sub { $unparsed->querySelectorAll('p') }, qr/No HTML document/, 'Selector list before parsing' );
fails( $unparsed, sub { $unparsed->parse_file(undef) }, qr/A file name is required/, 'Missing filename' );
fails( $unparsed, sub { $unparsed->parse_file( "$bad_file/not-a-file" ) }, qr/Unable to open/, 'Unable to open file' );
fails( 'HTML::Lite', sub { HTML::Lite->new({}) }, qr/Expected an HTML::Lite::Template/, 'Wrong template type' );
my $invalid_template = bless( [] => 'HTML::Lite::Template' );
fails( 'HTML::Lite', sub { HTML::Lite->new( $invalid_template ) }, qr/Expected an HTML::Lite::Template/, 'Reject non-hash template' );
my $uncompiled = HTML::Lite::Template->new;
fails( $uncompiled, sub { $uncompiled->document }, qr/No HTML template/, 'Uncompiled template' );
fails( $uncompiled, sub { $uncompiled->checksum }, qr/No HTML template/, 'Checksum of uncompiled template' );
fails( 'HTML::Lite', sub { HTML::Lite->new( $uncompiled ) }, qr/Expected an HTML::Lite::Template/, 'Reject uncompiled template' );
my $unbound = HTML::Lite::Element->new;
fails( $unbound, sub { $unbound->tag }, qr/No HTML document/, 'Unbound element' );

my $check = HTML::Lite->new->parse_data('<p id="x">0</p><p id="y"></p>');
my $x = $check->getElementById('x');
my $y = $check->getElementById('y');
my $before = $check->as_string;
my $invalid = chr(0xD800);
fails( $check, sub { $check->parse_data( $invalid ) }, qr/Invalid Unicode/, 'Invalid Unicode in parse_data' );
is( $check->as_string, $before, 'Failed Unicode parse preserves document' );
fails( $x, sub { $x->setAttribute( x => $invalid ) }, qr/Invalid Unicode/, 'Invalid Unicode in attribute edit' );
ok( !$y->error, 'A separate element does not inherit the error' );
fails( $x, sub { $x->textContent( $invalid ) }, qr/Invalid Unicode/, 'Invalid Unicode in text edit' );
is( $check->as_string, $before, 'Failed Unicode edits preserve document' );
is( $x->textContent, '0', 'Zero text is not treated as failure' );
ok( !$x->error, 'Successful getter clears previous error' );
is( $y->textContent, '', 'Empty text is not treated as failure' );
fails( $x, sub { $x->hasAttribute('bad name') }, qr/Unsupported attribute/, 'Invalid attribute name in hasAttribute' );
is( $x->hasAttribute('unknown'), 0, 'Absent attribute returns false rather than failure' );
ok( !$x->error, 'Absent attribute is not an error' );
fails( $check, sub { $check->querySelectorAll('p,span') }, qr/Unsupported selector/, 'Invalid selector list' );
is_deeply( $check->querySelectorAll('span'), [], 'Successful empty selection after failure' );
ok( !$check->error, 'Empty selection clears previous error' );
is( $check->getElementById('missing'), undef, 'Missing ID is not an error' );
ok( !$check->error, 'Missing ID does not set error' );
is( HTML::Lite->new->parse_data('0')->as_string, '0', 'Source containing only zero is permitted' );
is( HTML::Lite->compile('')->checksum, HTML::Lite->checksum(''), 'Empty source checksum' );
fails( $check, sub { $check->compile('<p>') }, qr/Unclosed element/, 'Compile using an instance' );
isa_ok( $check->compile('<p></p>'), 'HTML::Lite::Template' );
ok( !$check->error, 'Successful instance compilation clears previous error' );
fails( $check, sub { $check->checksum( $invalid ) }, qr/Invalid Unicode/, 'Invalid Unicode in checksum' );
is( $check->checksum('0'), HTML::Lite->checksum('0'), 'Successful instance checksum' );
ok( !$check->error, 'Successful instance checksum clears previous error' );

done_testing();

__END__
