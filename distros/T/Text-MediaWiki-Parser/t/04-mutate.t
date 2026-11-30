use strict;
use warnings;
use utf8;
use open ':std', ':encoding(UTF-8)';

use Test::More;

use Text::MediaWiki::Parser qw(parse);
use Text::MediaWiki::Parser::Node::Text;
use Text::MediaWiki::Parser::Node::Attribute;
use Text::MediaWiki::Parser::Node::Tag;

sub template {
    my ($text) = @_;
    return ( parse($text)->filter_templates )[0];
}

# --- template parameters ---------------------------------------------------

my $t = template('{{foo}}');
$t->add( 'bar', 'baz' );
is( $t->to_str, '{{foo|bar=baz}}', 'add a named parameter' );

$t = template('{{foo}}');
$t->add( '1', 'x' );
is( $t->to_str, '{{foo|x}}', 'add a positional parameter with a hidden key' );

$t = template('{{foo|a}}');
$t->add( '2', 'b' );
is( $t->to_str, '{{foo|a|b}}', 'add the next positional parameter' );

$t = template('{{foo|a}}');
$t->add( '1', 'b' );
is( $t->to_str, '{{foo|b}}', 'overwrite a positional parameter' );

$t = template('{{foo|a=1}}');
$t->add( 'a', '2' );
is( $t->to_str, '{{foo|a=2}}', 'overwrite a named parameter' );

$t = template('{{foo| a = 1 }}');
$t->add( 'a', '2' );
is( $t->to_str, '{{foo| a = 2 }}', 'keep spacing when overwriting' );

$t = template('{{foo| b }}');
$t->add( '1', 'x' );
is( $t->to_str, '{{foo|x}}', 'hidden keys do not get spacing' );

$t = template('{{foo|a|b}}');
$t->remove('1');
is( $t->to_str, '{{foo|2=b}}', 'removing a hidden key exposes the next one' );

$t = template('{{foo|a=1|b=2}}');
$t->remove('a');
is( $t->to_str, '{{foo|b=2}}', 'remove a named parameter' );

$t = template('{{foo|a=1|a=2}}');
$t->remove( 'a', keep_field => 1 );
is( $t->to_str, '{{foo|a=}}', 'keep the field and blank the value' );

$t = template('{{foo|a=1|a=2}}');
$t->remove('a');
is( $t->to_str, '{{foo}}', 'remove every duplicate' );

$t = template('{{foo|a=1|b=2}}');
$t->add( 'x', '1', before => 'b' );
is( $t->to_str, '{{foo|a=1|x=1|b=2}}', 'insert before a parameter' );

$t = template('{{foo|a=1|b=2}}');
$t->add( 'x', '1', after => 'b' );
is( $t->to_str, '{{foo|a=1|b=2|x=1}}', 'insert after a parameter' );

$t = template('{{foo}}');
$t->add( 'x', 'a|b' );
is( $t->to_str, '{{foo|x=a&#124;b}}', 'escape a pipe in the value' );

$t = template('{{foo}}');
$t->add( '1', 'a=b' );
is( $t->to_str, '{{foo|a&#61;b}}', 'escape an equal sign for a hidden key' );

$t = template('{{foo}}');
$t->add( 'x', 'a=b' );
is( $t->to_str, '{{foo|x=a=b}}', 'equal signs stay in named values' );

$t = template("{{foo\n | a = 1\n}}");
$t->add( 'x', '1' );
is( $t->to_str, "{{foo\n | a = 1\n| x = 1\n}}", 'follow the spacing convention' );

$t = template('{{foo| a = 1 }}');
$t->add( 'x', '1', preserve_spacing => 0 );
is( $t->to_str, '{{foo| a = 1 |x=1}}', 'spacing can be disabled' );

$t = template('{{foo|a=1|b=2}}');
ok( $t->has('a'), 'has() finds a parameter' );
ok( !$t->has('c'), 'has() rejects a missing parameter' );
is( $t->get('b')->value->to_str, '2', 'get() returns the last match' );
is( $t->get( 'c', default => 'none' ), 'none', 'get() accepts a default' );
my $first = $t->params->[0];
$t->remove($first);
is( $t->to_str, '{{foo|b=2}}', 'remove a parameter object' );

# --- links found by filter_wikilinks ---------------------------------------

my $code  = parse('a [[A|b]] c');
my @links = $code->filter_wikilinks;
is( scalar @links, 1, 'filter_wikilinks finds the link' );
$links[0]->title('X');
$links[0]->text('Y');
is( $code->to_str, 'a [[X|Y]] c', 'link title and text can be edited' );
$code->remove( $links[0] );
is( $code->to_str, 'a  c', 'a link can be removed' );

$code = parse('[[A]]');
( $code->filter_wikilinks )[0]->text('B');
is( $code->to_str, '[[A|B]]', 'text can be added to a bare link' );

# --- sections --------------------------------------------------------------

my $page = parse("# lead\n== A ==\na\n=== B ===\nb\n== C ==\nc\n");

my @sections = $page->get_sections;
is( scalar @sections, 4, 'default sections are lead, A, B and C' );
is( $sections[0]->to_str, "# lead\n", 'lead section' );
is( $sections[1]->to_str, "== A ==\na\n=== B ===\nb\n",
    'A section includes its subsection' );
is( $sections[2]->to_str, "=== B ===\nb\n", 'B section' );
is( $sections[3]->to_str, "== C ==\nc\n", 'C section' );

my @flat = parse("# lead\n== A ==\na\n=== B ===\nb\n== C ==\nc\n")
    ->get_sections( flat => 1 );
is_deeply(
    [ map { $_->to_str } @flat ],
    [ "# lead\n", "== A ==\na\n", "=== B ===\nb\n", "== C ==\nc\n" ],
    'flat sections stop at the next heading'
);

my @level2 = parse("# lead\n== A ==\na\n=== B ===\nb\n== C ==\nc\n")
    ->get_sections( levels => [2] );
is_deeply(
    [ map { $_->to_str } @level2 ],
    [ "== A ==\na\n=== B ===\nb\n", "== C ==\nc\n" ],
    'levels select headings and exclude the lead'
);

my @no_headings = parse("# lead\n== A ==\na\n=== B ===\nb\n== C ==\nc\n")
    ->get_sections( include_headings => 0 );
is_deeply(
    [ map { $_->to_str } @no_headings ],
    [ "# lead\n", "\na\n=== B ===\nb\n", "\nb\n", "\nc\n" ],
    'headings can be left out of their sections'
);

my @matched = parse("# lead\n== A ==\na\n=== B ===\nb\n== C ==\nc\n")
    ->get_sections( matches => 'A' );
is( scalar @matched, 1, 'matches filters by heading title' );
is( $matched[0]->to_str, "== A ==\na\n=== B ===\nb\n",
    'matched section contains its subsection' );

my @with_lead = parse("# lead\n== A ==\na\n=== B ===\nb\n== C ==\nc\n")
    ->get_sections( levels => [2], include_lead => 1 );
is( scalar @with_lead, 3, 'the lead can be added to a level filter' );
is( $with_lead[0]->to_str, "# lead\n", 'explicit lead section' );

my @inner = parse("== A ==\na\n=== B ===\nb\n")->get_sections;
is( scalar @inner, 3, 'sections can be taken from a section' );
is( $inner[0]->to_str, '', 'a page that starts with a heading has an empty lead' );

# Edits through a section must reach the page and move the other sections.
my $edit = $sections[1];
$edit->replace( $edit->nodes->[0], "== A2 ==\n" );
is(
    $page->to_str,
    "# lead\n== A2 ==\n\na\n=== B ===\nb\n== C ==\nc\n",
    'editing a section edits the page'
);
is( $edit->to_str, "== A2 ==\n\na\n=== B ===\nb\n",
    'the edited section follows its new length' );
is( $sections[3]->to_str, "== C ==\nc\n",
    'later sections stay correct after the edit' );

my $append = parse("# lead\n== A ==\na\n=== B ===\nb\n== C ==\nc\n");
my $a      = ( $append->get_sections( levels => [2] ) )[0];
push @{ $a->nodes }, Text::MediaWiki::Parser::Node::Text->new('tail');
is(
    $append->to_str,
    "# lead\n== A ==\na\n=== B ===\nb\ntail== C ==\nc\n",
    'appending a node to a section appends it to the page'
);

# --- filter_* options ------------------------------------------------------

my $tree = parse('{{a|{{b}}}} <ref>{{c}}</ref> {{d}}');
my @all_templates = $tree->filter_templates;
is( scalar @all_templates, 4, 'filter_templates is recursive by default' );
is( join( ',', map { $_->name->to_str } @all_templates ),
    'a,b,c,d', 'filter_templates walks the tree in pre-order' );

my @top_templates = $tree->filter_templates( recursive => 0 );
is( scalar @top_templates, 2, 'recursive => 0 sees only immediate templates' );
is( join( ',', map { $_->name->to_str } @top_templates ),
    'a,d', 'non-recursive templates keep their order' );

my @matched_tpl = $tree->filter_templates( matches => qr/^\{\{d\}\}$/ );
is( scalar @matched_tpl, 1, 'matches accepts a qr// object' );
is( $matched_tpl[0]->name->to_str, 'd', 'the qr// matched the right template' );

my @coderef = $tree->filter_templates(
    matches => sub { $_[0]->name->to_str eq 'c' } );
is( scalar @coderef, 1, 'matches accepts a coderef' );
is( $coderef[0]->name->to_str, 'c', 'the coderef matched the right template' );

my @refs = $tree->filter_tags( matches => '^<REF', recursive => 0 );
is( scalar @refs, 1, 'filter_tags matches case-insensitively by default' );
is( $refs[0]->tag->to_str, 'ref', 'filter_tags found the ref tag' );

my @text_tree = parse('x<ref>y</ref>z')->filter_text( recursive => 0 );
is( join( '', map { $_->to_str } @text_tree ), 'xz',
    'recursive => 0 skips text inside tags' );
my @nested_text = parse('x<ref>y</ref>z')->filter_text;
is( join( '', map { $_->to_str } @nested_text ), 'xrefyrefz',
    'recursive text includes nested nodes' );

my @link = parse('[[A]] [[b|B]]')->filter_wikilinks( matches => '^\[\[A' );
is( scalar @link, 1, 'filter_wikilinks accepts matches' );
is( $link[0]->title->to_str, 'A', 'the matched wikilink is the right one' );

my @case_sensitive = parse('<ref>x</ref>')->filter_tags(
    matches => '^<REF', flags => '' );
is( scalar @case_sensitive, 0, 'flags can disable the default case folding' );

# --- template names and tag attributes -------------------------------------

my $renamed = template('{{old|x}}');
is( $renamed->name->to_str, 'old', 'template name is readable' );
is( $renamed->name('new')->to_str, 'new', 'name setter returns the new name' );
is( $renamed->to_str, '{{new|x}}', 'template name is writable' );

my $tag = ( parse('<ref name="a">x</ref>')->filter_tags )[0];
is( scalar @{ $tag->attrs }, 1, 'attrs returns the attribute list' );

$tag->attrs([]);
is( $tag->to_str, '<ref>x</ref>', 'attrs can clear the attribute list' );

my $id = Text::MediaWiki::Parser::Node::Attribute->new(
    name => 'id', value => 'b', pad_first => ' ' );
$tag->attributes( [$id] );
is( $tag->to_str, '<ref id="b">x</ref>',
    'attributes alias sets the attribute list' );

push @{ $tag->attrs },
  Text::MediaWiki::Parser::Node::Attribute->new(
    name => 'class', value => 'note', pad_first => ' ' );
is( $tag->to_str, '<ref id="b" class="note">x</ref>',
    'attrs list remains mutable in place' );

# --- tag names and headings ------------------------------------------------

my $source_tag = ( parse('<span id="x">z</span>')->filter_tags )[0];
my $target_tag = ( parse('<ref>z</ref>')->filter_tags )[0];
$target_tag->attrs( $source_tag->attrs );
is( $target_tag->to_str, '<ref id="x">z</ref>',
    'attrs accepts a list of parsed attributes from another tag' );

my $renamed_tag = ( parse('<ref name="a">x</ref>')->filter_tags )[0];
$renamed_tag->tag('span');
is( $renamed_tag->to_str, '<span name="a">x</span>',
    'tag setter renames both tag names' );
is( $renamed_tag->closing_tag->to_str, 'span',
    'tag setter also updates closing_tag' );

$renamed_tag->closing_tag('div');
is( $renamed_tag->to_str, '<span name="a">x</div>',
    'closing_tag setter changes only the closing name' );

my $heading = parse('== Old ==')->nodes->[0];
isa_ok( $heading, 'Text::MediaWiki::Parser::Node::Heading' );
$heading->title('New');
is( $heading->to_str, '==New==', 'heading title is writable' );
$heading->level(3);
is( $heading->to_str, '===New===', 'heading level is writable' );

my $level_ok = eval { $heading->level(7); 1 };
ok( !$level_ok, 'heading level above six is rejected' );
like( $@, qr/between 1 and 6/, 'level error explains the valid range' );
is( $heading->level, 3, 'the failed level change leaves the heading intact' );

my $wiki_tag = Text::MediaWiki::Parser::Node::Tag->new(
    tag => 'ref', contents => 'x' );
$wiki_tag->wiki_markup('*');
is( $wiki_tag->to_str, '*x*', 'wiki_markup is writable' );
$wiki_tag->wiki_markup(undef);
is( $wiki_tag->to_str, '<ref>x</ref>', 'wiki_markup can be cleared' );

$wiki_tag->self_closing(1);
is( $wiki_tag->to_str, '<ref/>', 'self_closing is writable' );
$wiki_tag->self_closing(0);
is( $wiki_tag->to_str, '<ref>x</ref>', 'self_closing can be turned off' );

my $flag_tag = Text::MediaWiki::Parser::Node::Tag->new(
    tag => 'br', self_closing => 1 );
$flag_tag->implicit(1);
is( $flag_tag->to_str, '<br>', 'implicit is writable' );
$flag_tag->padding(' ');
is( $flag_tag->to_str, '<br >', 'padding is writable' );
$flag_tag->invalid(1);
is( $flag_tag->invalid, 1, 'invalid is writable' );
is( $flag_tag->to_str, '</br >', 'invalid changes the opening marker' );
my $bad_padding = eval { $flag_tag->padding('x'); 1 };
ok( !$bad_padding, 'non-whitespace padding is rejected' );
like( $@, qr/whitespace/, 'padding error mentions whitespace' );
is( $flag_tag->padding, ' ', 'failed padding change leaves the old value' );

# --- remaining filters and RECURSE_OTHERS ----------------------------------

my $extra = parse(<<'WIKI');
== Heading ==
{{outer|{{inner}}}} {{{arg|{{{nested}}}}}} <!-- c --> [https://e.org L] &amp;
WIKI

my @arguments = $extra->filter_arguments;
is( join( '|', map { $_->to_str } @arguments ),
    '{{{arg|{{{nested}}}}}}|{{{nested}}}',
    'filter_arguments finds nested arguments' );

my @arg_others = $extra->filter_arguments( recursive => 'RECURSE_OTHERS' );
is( scalar @arg_others, 1, 'RECURSE_OTHERS stops at a matching argument' );
is( $arg_others[0]->to_str, '{{{arg|{{{nested}}}}}}',
    'the outer argument is still returned' );

my @comments = $extra->filter_comments;
is( scalar @comments, 1, 'filter_comments finds comments' );
is( $comments[0]->to_str, '<!-- c -->', 'the comment is intact' );

my @external = $extra->filter_external_links;
is( scalar @external, 1, 'filter_external_links finds links' );
is( $external[0]->url->to_str, 'https://e.org', 'the URL is intact' );

my @extra_headings = $extra->filter_headings( matches => 'Heading' );
is( scalar @extra_headings, 1, 'filter_headings accepts matches' );
is( $extra_headings[0]->to_str, '== Heading ==',
    'the heading is intact' );

my @entities = $extra->filter_html_entities;
is( scalar @entities, 1, 'filter_html_entities finds entities' );
is( $entities[0]->to_str, '&amp;', 'the entity is intact' );

my @tpl_others = $extra->filter_templates( recursive => 'RECURSE_OTHERS' );
is( scalar @tpl_others, 1, 'RECURSE_OTHERS stops at a matching template' );
is( $tpl_others[0]->to_str, '{{outer|{{inner}}}}',
    'the outer template is still returned' );

is( scalar( $extra->filter_templates ), 2,
    'normal recursive filtering still enters templates' );

done_testing();
