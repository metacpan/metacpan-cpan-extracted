package Text::MediaWiki::Parser::Node::Comment;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use parent 'Text::MediaWiki::Parser::Node';

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    my $contents = $args{contents};
    $contents = $contents->to_str if ref $contents;
    return bless { contents => defined $contents ? "$contents" : '' }, $class;
}

sub contents { $_[0]{contents} }
sub to_str   { '<!--' . $_[0]{contents} . '-->' }

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Comment - An HTML comment

=head1 DESCRIPTION

A hidden comment such as C<< <!-- note --> >>. It never renders to visible
text, so L<strip_code> returns nothing for it.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
