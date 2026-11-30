package Text::MediaWiki::Parser::Node::Heading;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use parent 'Text::MediaWiki::Parser::Node';
use Text::MediaWiki::Parser::Wikicode;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        title => Text::MediaWiki::Parser::Wikicode->coerce($args{title}),
        level => $args{level},
    }, $class;
}

sub title {
    my $self = shift;
    $self->{title} = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] )
      if @_;
    return $self->{title};
}

sub level {
    my $self = shift;
    if (@_) {
        my $level = int( $_[0] );
        die "heading level must be between 1 and 6\n"
          if $level < 1 || $level > 6;
        $self->{level} = $level;
    }
    return $self->{level};
}
sub containers { [ $_[0]{title} ] }
sub to_str  { ('=' x $_[0]{level}) . $_[0]{title}->to_str . ('=' x $_[0]{level}) }
sub children { [ @{ $_[0]{title}->nodes } ] }
sub strip_code { my $self = shift; return $self->{title}->strip_code(@_) }

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Heading - A section heading

=head1 DESCRIPTION

A heading such as C<== Foo ==>. Levels run from 1 to 6; the title is a
L<Text::MediaWiki::Parser::Wikicode> so it may contain further markup.

=head2 Methods

=over 4

=item B<title>(I<$value>)

The heading title as a C<Wikicode>. With an argument, replaces it; the value
is parsed as wikicode.

=item B<level>(I<$value>)

The heading level, from 1 to 6. With an argument, replaces it and dies if the
value is outside that range.

=back

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
