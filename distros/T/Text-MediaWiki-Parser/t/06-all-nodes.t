use strict;
use warnings;
use utf8;

use Test::More;

use Text::MediaWiki::Parser qw(parse);
use Text::MediaWiki::Parser::Node::Attribute;
use Text::MediaWiki::Parser::Node::Heading;

my $code = parse(
    qq{== H ==\n{{outer}} {{inner}} <ref name="a">x</ref> [[Target|label]]\n} );

my @templates = $code->filter_templates;
my $seq = 0;
for my $template (@templates) {
    $seq++;
    $template->name("T$seq");
    my $param = "__edit_$seq";
    $template->add( $param, 'yes' );
    $template->remove($param);
}

for my $tag ( grep { !defined $_->wiki_markup } $code->filter_tags ) {
    push @{ $tag->attrs },
      Text::MediaWiki::Parser::Node::Attribute->new(
        name => 'data-test', value => 'yes', pad_first => ' ' );
    $tag->tag('span');
}

for my $heading (
    grep { $_->isa('Text::MediaWiki::Parser::Node::Heading') }
    @{ $code->nodes }
  )
{
    $heading->title('New');
    $heading->level(3);
}

for my $link ( $code->filter_wikilinks ) {
    $link->title('New target');
    $link->text('new label');
}

my $expected = qq{===New===\n}
  . qq{{{T1}} {{T2}} <span name="a" data-test="yes">x</span> }
  . qq{[[New target|new label]]\n};

is( $code->to_str, $expected, 'all node types are editable' );
is( parse( $code->to_str )->to_str, $expected, 'edited page reparses exactly' );

done_testing();
