use strict;
use warnings;
use utf8;

use Test::More;

my @modules = qw(
    Text::MediaWiki::Parser
    Text::MediaWiki::Parser::Builder
    Text::MediaWiki::Parser::Contexts
    Text::MediaWiki::Parser::Definitions
    Text::MediaWiki::Parser::Entities
    Text::MediaWiki::Parser::Token
    Text::MediaWiki::Parser::Tokenizer
    Text::MediaWiki::Parser::Wikicode
    Text::MediaWiki::Parser::Node
    Text::MediaWiki::Parser::Node::Argument
    Text::MediaWiki::Parser::Node::Attribute
    Text::MediaWiki::Parser::Node::Comment
    Text::MediaWiki::Parser::Node::ExternalLink
    Text::MediaWiki::Parser::Node::HTMLEntity
    Text::MediaWiki::Parser::Node::Heading
    Text::MediaWiki::Parser::Node::Parameter
    Text::MediaWiki::Parser::Node::Tag
    Text::MediaWiki::Parser::Node::Template
    Text::MediaWiki::Parser::Node::Text
    Text::MediaWiki::Parser::Node::Wikilink
    Text::MediaWiki::Parser::NodeList
);

for my $module (@modules) {
    use_ok($module) or BAIL_OUT("cannot load $module");
}

done_testing();
