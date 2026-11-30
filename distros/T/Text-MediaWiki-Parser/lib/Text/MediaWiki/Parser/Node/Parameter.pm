package Text::MediaWiki::Parser::Node::Parameter;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use Text::MediaWiki::Parser::Wikicode;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        name    => Text::MediaWiki::Parser::Wikicode->coerce($args{name}),
        value   => Text::MediaWiki::Parser::Wikicode->coerce($args{value}),
        showkey => $args{showkey} ? 1 : 0,
    }, $class;
}

sub name {
    my $self = shift;
    $self->{name} = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] )
      if @_;
    return $self->{name};
}

sub value {
    my $self = shift;
    $self->{value} = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] )
      if @_;
    return $self->{value};
}

sub showkey {
    my $self = shift;
    if (@_) {
        my $flag = $_[0] ? 1 : 0;
        die "parameter key '" . $self->{name}->to_str . "' cannot be hidden\n"
          if !$flag && !$self->can_hide_key( $self->{name} );
        $self->{showkey} = $flag;
    }
    return $self->{showkey};
}

sub can_hide_key {
    my ($class, $key) = @_;
    my $text = ref $key ? $key->to_str : "$key";
    $text =~ s/\A\s+//;
    $text =~ s/\s+\z//;
    return $text =~ /\A[1-9][0-9]*\z/ ? 1 : 0;
}

sub containers { return [ $_[0]{name}, $_[0]{value} ] }

sub to_str {
    my $self = shift;
    return $self->{value}->to_str unless $self->{showkey};
    return $self->{name}->to_str . '=' . $self->{value}->to_str;
}

sub children {
    my $self = shift;
    my @nodes = $self->{showkey} ? @{ $self->{name}->nodes } : ();
    push @nodes, @{ $self->{value}->nodes };
    return \@nodes;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Parameter - A template parameter

=head1 DESCRIPTION

In C<{{foo|bar|baz=qux}}> the first parameter has the name C<1> and a hidden
key, the second has the name C<baz> and a visible one. C<showkey> records
which of the two forms was written.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
