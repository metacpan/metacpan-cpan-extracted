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
    use_ok( 'HTML::Lite' )   || BAIL_OUT( 'Unable to load HTML::Lite' );
};

use strict;
use warnings;
use utf8;

# Verify that invalid operations report an error on their receiver.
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

my $prefix = "\x{FEFF}<!DOCTYPE html>\r\n<!--#include virtual=\"/header.html\" -->\n";
my $suffix = "\n<!--#include virtual=\"/footer.html\" -->\r\n";
my $row_source = q{<tr id="template" class="item"><td class="name">Échantillon 日本語 &amp;</td><td class="price" data-price="0">0</td><!--#echo var="ROW" --></tr>};
my $source = $prefix . '<div id="outside"><span class="name">Hors tableau</span></div><table><tbody id="body">' .
    $row_source . '<tr id="total"><td>Total</td></tr></tbody></table>' . $suffix;
my $template = HTML::Lite->compile( $source );
my $doc = $template->document;
my $other = $template->document;
my $body = $doc->getElementById('body');
my $anchor = $body->querySelector('tr#template');
is( $anchor->outerHTML, $row_source, 'Extract original row without normalisation' );
is( $body->querySelector('.name')->textContent, 'Échantillon 日本語 &', 'Scoped selector excludes earlier element outside table' );
is( $anchor->querySelector('tr'), undef, 'Scoped selector excludes receiver' );
is( $anchor->querySelector('#total'), undef, 'Scoped ID selector excludes sibling' );
is( $anchor->querySelector('#body'), undef, 'Scoped ID selector excludes ancestor' );
is( scalar( @{ $anchor->querySelectorAll('*') } ), 2, 'Universal selector returns descendants only' );
is( $anchor->querySelectorAll('tr')->[0], undef, 'Empty scoped tag selection' );
ok( !$anchor->error, 'No match is not an error' );

my $row_template = HTML::Lite->compile( $anchor->outerHTML );
my @expected;
foreach my $entry (
    [ 'Café & thé', 'Café &amp; thé', '120' ],
    [ '東京 <商品> 😀', '東京 &lt;商品&gt; 😀', '250' ],
    [ '0', '0', '0' ],
)
{
    my( $label, $escaped, $amount ) = @$entry;
    my $row_doc = $row_template->document;
    my $row = $row_doc->querySelector('tr');
    ok( $row->removeAttribute('id'), 'Remove template ID from independent row' );
    ok( $row->querySelector('td.name')->textContent( $label ), 'Edit row label' );
    my $price = $row->querySelector('td.price');
    ok( $price->textContent( $amount )->setAttribute( 'data-price', $amount ), 'Edit row amount and attribute' );
    my $fragment = $row->outerHTML;
    my $expected = qq{<tr  class="item"><td class="name">$escaped</td><td class="price" data-price="$amount">$amount</td><!--#echo var="ROW" --></tr>};
    is( $fragment, $expected, 'Row outerHTML includes escaped dynamic data and preserves SSI' );
    ok( $anchor->insertHTMLBefore( $fragment ), 'Insert trusted, rendered row' );
    push( @expected, $expected );
    is( $anchor->outerHTML, $row_source, 'Anchor outerHTML never includes preceding siblings' );
    is( $row_template->document->as_string, $row_source, 'Row template is unchanged' );
}

is( scalar( @{ $body->querySelectorAll('tr.item') } ), 1, 'Inserted rows are opaque to scoped selectors' );
is( scalar( @{ $doc->querySelectorAll('tr.item') } ), 1, 'Inserted rows are opaque to document selectors' );
is( $body->textContent, 'Échantillon 日本語 &0Total', 'Inserted rows are opaque to textContent' );
my $initial_body = '<tbody id="body">' . join( '', @expected ) . $row_source . '<tr id="total"><td>Total</td></tr></tbody>';
is( $body->outerHTML, $initial_body, 'Parent outerHTML includes ordered insertions' );
my $original_cell = $anchor->querySelector('td.name');
ok( $anchor->remove, 'Remove only original row' );
is( $doc->getElementById('template'), undef, 'Removed original ID is not returned' );
is_deeply( $body->querySelectorAll('tr.item'), [], 'Removed row and opaque fragments are not selected' );
is( $body->textContent, 'Total', 'Removed original text is no longer visible' );
fails( $anchor, sub { $anchor->outerHTML }, qr/removed/, 'Removed row outerHTML' );
fails( $original_cell, sub { $original_cell->textContent }, qr/removed/, 'Removed descendant handle' );
fails( $anchor, sub { $anchor->insertHTMLBefore('<tr></tr>') }, qr/removed/, 'Cannot insert before removed anchor' );
fails( $anchor, sub { $anchor->remove }, qr/removed/, 'Cannot remove the same handle twice' );
my $final_body = '<tbody id="body">' . join( '', @expected ) . '<tr id="total"><td>Total</td></tr></tbody>';
my $expected_doc = $prefix . '<div id="outside"><span class="name">Hors tableau</span></div><table>' . $final_body . '</table>' . $suffix;
is( $body->outerHTML, $final_body, 'Inserted siblings survive removal of their original anchor' );
is( $doc->as_string, $expected_doc, 'Final invoice preserves all original non-edited bytes' );
is( $doc->as_string, $expected_doc, 'Serialisation is idempotent' );
is( $other->as_string, $source, 'Another document sharing the template is untouched' );
is( $template->document->as_string, $source, 'Template remains unchanged' );

my $reparsed = HTML::Lite->new->parse_data( $doc->as_string );
is( scalar( @{ $reparsed->querySelectorAll('tr.item') } ), 3, 'Explicit reparse indexes the inserted rows' );
is_deeply( [ map { $_->querySelector('td.name')->textContent } @{ $reparsed->querySelectorAll('tr.item') } ],
    ['Café & thé', '東京 <商品> 😀', '0'], 'Reparsed rows contain the expected data in the expected order' );

# Check scope boundaries with duplicate IDs, pending changes and empty elements.
my $scoped = HTML::Lite->new->parse_data('<div id="left"><p id="same">left</p></div><div id="root" class="match"><p id="same" class="match">one</p><p class="match">two<b>inner</b></p><br></div><div><p id="same">right</p></div>');
my $root = $scoped->getElementById('root');
my $one = $root->querySelector('#same');
my $two = $root->querySelectorAll('p')->[1];
is( $one->textContent, 'one', 'ID index respects scope and document order' );
is( scalar( @{ $root->querySelectorAll('#same') } ), 1, 'Duplicate ID lookup ignores outside scope' );
$two->setAttribute( id => 'same' );
is( scalar( @{ $root->querySelectorAll('p#same') } ), 2, 'Scoped ID lookup sees changed attributes' );
$one->setAttribute( id => 'other' );
is( $root->querySelector('#same')->textContent, 'twoinner', 'Scoped ID lookup sees renamed ID' );
is( scalar( @{ $root->querySelectorAll('.match') } ), 2, 'Class query excludes the matching receiver' );
is( scalar( @{ $root->querySelectorAll('*') } ), 4, 'Universal query includes nested and void descendants' );
is_deeply( $root->querySelector('br')->querySelectorAll('*'), [], 'Void element has no descendants' );
is( $two->querySelector('b')->textContent, 'inner', 'Nested scope finds inner element' );
fails( $root, sub { $root->querySelector('p b') }, qr/Unsupported selector/, 'Invalid scoped selector' );
is( $root->querySelector('img'), undef, 'No match after failed selector' );
ok( !$root->error, 'Successful query clears previous error' );
fails( $root, sub { $root->querySelectorAll(undef) }, qr/A selector is required/, 'Missing scoped selector' );
fails( $root, sub { $root->outerHTML('<p>new</p>') }, qr/read-only/, 'outerHTML setter is rejected' );

# Adjacent anchors, edits inside the removed subtree and an insertion at the
# same byte offset as its removal must not produce overlapping patches.
my $nested = HTML::Lite->new->parse_data('前<div id="a"><p id="b">old<i id="c">inner</i></p><img id="v"/><p id="d">end</p></div>後');
my $a = $nested->getElementById('a');
my $b = $a->querySelector('#b');
my $c = $b->querySelector('#c');
my $v = $a->querySelector('#v');
my $d = $a->querySelector('#d');
$a->insertHTMLBefore('<header>外</header>');
$b->insertHTMLBefore('<span>B1</span>')->insertHTMLBefore('<span>B2</span>');
$c->insertHTMLBefore('<b>C</b>');
$c->setAttribute( title => 'gone' )->textContent('gone');
$b->setAttribute( title => 'gone' );
$c->remove;
$b->remove;
$v->insertHTMLBefore('<hr>')->remove;
$d->textContent('終');
is( $a->outerHTML, '<div id="a"><span>B1</span><span>B2</span><hr><p id="d">終</p></div>', 'Nested removals suppress internal edits but preserve sibling insertions' );
is( $a->textContent, '終', 'Only remaining indexed text is visible' );
is( scalar( @{ $a->querySelectorAll('*') } ), 1, 'Removed nested and void elements are invisible' );
fails( $c, sub { $c->querySelectorAll('*') }, qr/removed/, 'Removed descendant scoped query' );
$a->remove;
is( $nested->as_string, '前<header>外</header>後', 'Ancestor removal suppresses all internal insertions and removals' );
is_deeply( $nested->querySelectorAll('*'), [], 'Remaining inserted root fragment is opaque' );

my $replace = HTML::Lite->new->parse_data('<div id="outer"><section id="parent"><p id="child">old</p></section><p id="next"></p></div>');
my $parent = $replace->getElementById('parent');
my $child = $parent->querySelector('p');
my $next = $replace->getElementById('next');
$parent->insertHTMLBefore('<aside>outside</aside>');
$child->insertHTMLBefore('<b>inside</b>')->textContent('edited')->remove;
$parent->textContent('親 & <');
$next->insertHTMLBefore('<hr>')->textContent('next');
is( $parent->outerHTML, '<section id="parent">親 &amp; &lt;</section>', 'Parent text replacement suppresses child insertions and removals' );
is( $replace->as_string, '<div id="outer"><aside>outside</aside><section id="parent">親 &amp; &lt;</section><hr><p id="next">next</p></div>', 'Replacement and adjacent insertions coexist' );
is( $replace->getElementById('outer')->textContent, '親 & <next', 'Parent text excludes opaque inserted markup' );
$parent->remove;
is( $replace->as_string, '<div id="outer"><aside>outside</aside><hr><p id="next">next</p></div>', 'Removal supersedes a previous text replacement' );

my $adjacent = HTML::Lite->new->parse_data('<div><b></b><i></i><img/></div>');
my $adj_b = $adjacent->querySelector('b');
my $adj_i = $adjacent->querySelector('i');
$adj_b->insertHTMLBefore('0')->remove;
$adj_i->insertHTMLBefore('<u>one</u>')->insertHTMLBefore('<u>two</u>')->setAttribute( class => 'x' )->textContent('0');
$adjacent->querySelector('img')->remove;
is( $adjacent->as_string, '<div>0<u>one</u><u>two</u><i class="x">0</i></div>', 'Adjacent ranges and zero-width text patches are safe' );
is( $adj_i->outerHTML, '<i class="x">0</i>', 'outerHTML excludes preceding fragments at its byte boundary' );

# A failed replacement or parse must not erase structural edits.
my $before = $adjacent->as_string;
fails( $adj_i, sub { $adj_i->insertHTMLBefore(undef) }, qr/Expected a decoded/, 'Undefined fragment' );
fails( $adj_i, sub { $adj_i->insertHTMLBefore([]) }, qr/Expected a decoded/, 'Reference fragment' );
fails( $adj_i, sub { $adj_i->insertHTMLBefore("x\0y") }, qr/NUL is not supported/, 'NUL in fragment' );
fails( $adj_i, sub { $adj_i->insertHTMLBefore( chr(0xD800) ) }, qr/Invalid Unicode/, 'Invalid Unicode in fragment' );
ok( $adj_i->insertHTMLBefore(''), 'Empty fragment is a successful no-op' );
ok( !$adj_i->error, 'Successful insertion clears previous error' );
is( $adjacent->as_string, $before, 'Invalid and empty fragments leave the document unchanged' );
fails( $adjacent, sub { $adjacent->parse_data('<p>') }, qr/Unclosed element/, 'Failed reparse with structural edits' );
is( $adjacent->as_string, $before, 'Failed parse preserves all structural edits' );
is( $adj_i->outerHTML, '<i class="x">0</i>', 'Failed parse preserves existing handles' );
ok( $adjacent->parse_data('<div><i>fresh</i></div>'), 'Successful reparse' );
is( $adjacent->as_string, '<div><i>fresh</i></div>', 'Successful parse resets structural edits' );
fails( $adj_i, sub { $adj_i->outerHTML }, qr/earlier document/, 'Successful parse invalidates old handles' );

# A controlled SSI source may supply the opening html tag externally.
# The default remains strict and only the specified terminal tag is allowed.
my $ssi = '<!--#include virtual="/header.html" -->' . "\r\n" . '<body><p id="a">日本 &amp;</p></body></html>' . "\r\n";
fails( 'HTML::Lite', sub { HTML::Lite->compile( $ssi ) }, qr/Unexpected closing tag/, 'Strict mode rejects unmatched html closing tag' );
my $opts = { allow_unmatched_html_end => 1 };
my $ssi_template = HTML::Lite->compile( $ssi, $opts );
isa_ok( $ssi_template, 'HTML::Lite::Template' );
my $ssi_doc = $ssi_template->document;
is( $ssi_doc->as_string, $ssi, 'SSI fragment mode preserves entire source' );
is( $ssi_doc->querySelector('html'), undef, 'External opening tag is not synthesised' );
$ssi_doc->getElementById('a')->textContent('親');
is( $ssi_doc->as_string, '<!--#include virtual="/header.html" -->' . "\r\n" . '<body><p id="a">親</p></body></html>' . "\r\n", 'SSI fragment mode preserves unmatched closing tag after edits' );
is( HTML::Lite->new->parse_data( $ssi, $opts )->as_string, $ssi, 'parse_data passes through compile options' );
my( $fh, $filename ) = tempfile( UNLINK => 1 );
binmode( $fh );
print $fh Encode::encode( 'UTF-8', $ssi );
close( $fh );
is( HTML::Lite->new->parse_file( $filename, $opts )->as_string, $ssi, 'parse_file passes through compile options' );
is( HTML::Lite->compile('<html><body></body></html>', $opts )->document->as_string, '<html><body></body></html>', 'Balanced html remains supported' );
foreach my $invalid (
    '<div></html></div>',
    '<body></body></html><p></p>',
    '<body></body></html></html>',
    '<html></html></html>',
    '<body></body></div>',
    '<body></body></html bogus>',
)
{
    fails( 'HTML::Lite', sub { HTML::Lite->compile( $invalid, $opts ) }, qr/Unexpected closing tag/, "SSI option rejects $invalid" );
}
fails( 'HTML::Lite', sub { HTML::Lite->compile( $ssi, [] ) }, qr/Expected a hash reference/, 'Invalid compile options' );
fails( 'HTML::Lite', sub { HTML::Lite->compile( $ssi, { unsupported => 1 } ) }, qr/Unsupported compile option/, 'Unknown compile option' );
fails( 'HTML::Lite', sub { HTML::Lite->compile( $ssi, { allow_unmatched_html_end => 2 } ) }, qr/must be 0 or 1/, 'Invalid SSI flag' );
fails( 'HTML::Lite', sub { HTML::Lite->compile( $ssi, { allow_unmatched_html_end => 0 } ) }, qr/Unexpected closing tag/, 'Explicitly disabled SSI option is strict' );

# Independent reference model for overlapping edits in two levels of nodes.
# It builds expected strings from logical values, not offsets or patch lists.
my $fixture = '<main id="root"><section id="s0"><p id="p0">old</p></section><section id="s1"><p id="p1">old</p></section><section id="s2"><p id="p2">old</p></section></main>';
my $model_template = HTML::Lite->compile( $fixture );
srand( 98471 );
foreach my $trial ( 1 .. 100 )
{
    my $test_doc = $model_template->document;
    my @model = map { { before => '', child_before => '', text => 'old', child_removed => 0, removed => 0, replaced => 0, attr => '' } } 0 .. 2;
    for( 1 .. 20 )
    {
        my $i = int( rand(3) );
        my $m = $model[$i];
        next if( $m->{removed} );
        my $section = $test_doc->getElementById( "s$i" );
        my $op = int( rand(7) );
        if( $op == 0 )
        {
            $section->insertHTMLBefore('<b>先</b>');
            $m->{before} .= '<b>先</b>';
        }
        elsif( $op == 1 )
        {
            $section->remove;
            $m->{removed} = 1;
        }
        elsif( $op == 2 )
        {
            $section->setAttribute( title => 'café' );
            $m->{attr} = ' title="café"';
        }
        elsif( $op == 3 )
        {
            $section->textContent('親');
            $m->{replaced} = 1;
        }
        elsif( !$m->{replaced} && !$m->{child_removed} )
        {
            my $p = $section->querySelector('p');
            if( $op == 4 )
            {
                $p->insertHTMLBefore('<i>前</i>');
                $m->{child_before} .= '<i>前</i>';
            }
            elsif( $op == 5 )
            {
                $p->remove;
                $m->{child_removed} = 1;
            }
            else
            {
                $p->textContent('日本');
                $m->{text} = '日本';
            }
        }
    }
    my( $expected, $expected_text ) = ('<main id="root">', '');
    foreach my $i ( 0 .. 2 )
    {
        my $m = $model[$i];
        $expected .= $m->{before};
        next if( $m->{removed} );
        $expected .= qq{<section id="s$i"$m->{attr}>};
        if( $m->{replaced} )
        {
            $expected .= '親';
            $expected_text .= '親';
        }
        else
        {
            $expected .= $m->{child_before};
            unless( $m->{child_removed} )
            {
                $expected .= qq{<p id="p$i">$m->{text}</p>};
                $expected_text .= $m->{text};
            }
        }
        $expected .= '</section>';
    }
    $expected .= '</main>';
    is( $test_doc->as_string, $expected, "Independent structural model agrees with sequence $trial" );
    is( $test_doc->getElementById('root')->outerHTML, $expected, "Root outerHTML agrees with sequence $trial" );
    is( $test_doc->getElementById('root')->textContent, $expected_text, "Indexed text agrees with sequence $trial" );
}
is( $model_template->document->as_string, $fixture, 'Shared template remains unchanged after 100 sequences' );

done_testing();

__END__
