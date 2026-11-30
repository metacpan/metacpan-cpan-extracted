package Text::MediaWiki::Parser::Wikicode;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use Text::MediaWiki::Parser::Node::Text;
use Text::MediaWiki::Parser::NodeList;

our $VERSION = '0.003';

sub new {
    my ($class, $nodes) = @_;
    return bless { nodes => $nodes || [] }, $class;
}

# Wrap anything into a Wikicode: an existing one is returned as is, a list is
# wrapped, undef becomes an empty sequence and a plain string becomes a Text.
sub coerce {
    my ($class, $value) = @_;
    return $value if ref($value) && $value->isa(__PACKAGE__);
    return $class->new([]) unless defined $value;
    return $class->new($value) if ref($value) eq 'ARRAY';
    return $class->new([$value]) if ref $value;
    return $class->new([Text::MediaWiki::Parser::Node::Text->new($value)]);
}

sub nodes { $_[0]{nodes} }

sub to_str {
    my $self = shift;
    return join '', map { $_->to_str } @{ $self->{nodes} };
}

sub is_empty { !@{ $_[0]{nodes} } }

# Find the node list that holds I<$node>, searching this object and every node
# nested below it. Returns the list and the index inside it.
sub _locate {
    my ($self, $node) = @_;
    my $nodes = $self->{nodes};
    for my $i (0 .. $#$nodes) {
        return ($nodes, $i) if $nodes->[$i] == $node;
        for my $container (@{ $nodes->[$i]->containers }) {
            my ($list, $index) = $container->_locate($node);
            return ($list, $index) if defined $list;
        }
    }
    return;
}

# Like parse_anything() in the original: a Wikicode stays as is, a node is
# wrapped, and a string is parsed so that markup in a replacement is live.
sub _parse_anything {
    my ($self, $value) = @_;
    return $value if ref($value) && $value->isa(__PACKAGE__);
    return $self->new([$value]) if ref $value;
    require Text::MediaWiki::Parser;
    return Text::MediaWiki::Parser::parse($value);
}

sub replace {
    my ($self, $obj, $value) = @_;
    my ($list, $index) = $self->_locate($obj);
    return 0 unless defined $list;
    my $new = $self->_parse_anything($value);
    splice @$list, $index, 1, @{ $new->{nodes} };
    return 1;
}

sub remove {
    my ($self, $obj) = @_;
    my ($list, $index) = $self->_locate($obj);
    return 0 unless defined $list;
    splice @$list, $index, 1;
    return 1;
}

# Give this Wikicode a shared node list, so that the sections returned by
# get_sections() can change it. Returns the store and this list's offset.
sub _ensure_store {
    my $self = shift;
    my $view = tied @{ $self->{nodes} };
    return ( $view->{store}, $view->{start} )
      if $view && $view->isa('Text::MediaWiki::Parser::NodeList');

    my $store = { data => [ @{ $self->{nodes} } ], views => [] };
    my $len   = scalar @{ $store->{data} };
    tie @{ $self->{nodes} }, 'Text::MediaWiki::Parser::NodeList', $store, 0, $len;
    return ( $store, 0 );
}

sub _slice {
    my ($self, $store, $base, $start, $end) = @_;
    my $view = Text::MediaWiki::Parser::NodeList->make_view(
        $store, $base + $start, $end - $start );
    return __PACKAGE__->new($view);
}

sub _build_matcher {
    my ($matches, $flags) = @_;
    return sub { 1 } unless $matches;
    return $matches if ref $matches eq 'CODE';
    return sub { $_[0]->to_str =~ $matches } if ref $matches eq 'Regexp';

    my $pattern = "$matches";
    $flags = 'is' unless defined $flags;
    my $regex = $flags =~ /i/
      ? ( $flags =~ /s/ ? qr/$pattern/is : qr/$pattern/i )
      : ( $flags =~ /s/ ? qr/$pattern/s  : qr/$pattern/ );
    return sub { $_[0]->to_str =~ $regex };
}

# Split the node list into sections at its headings. The returned Wikicode
# objects are views: an edit through one is an edit of the page itself.
sub get_sections {
    my ($self, %opts) = @_;

    require Text::MediaWiki::Parser::Node::Heading;

    my $levels   = $opts{levels};
    my $matches  = $opts{matches};
    my $flat     = $opts{flat} ? 1 : 0;
    my $headings = exists $opts{include_headings} ? $opts{include_headings} : 1;

    my %level_set;
    if ($levels) {
        my @list = ref $levels eq 'ARRAY' ? @$levels : ($levels);
        $level_set{$_} = 1 for @list;
    }
    my $has_levels = %level_set ? 1 : 0;

    my $title_matcher = _build_matcher( $matches, $opts{flags} );
    my $matcher = sub {
        my ($heading) = @_;
        return 0 if $has_levels && !$level_set{ $heading->level };
        return $title_matcher->( $heading->title ) ? 1 : 0;
    };

    my ( $store, $base ) = $self->_ensure_store;
    my @nodes = @{ $self->{nodes} };
    my $count = scalar @nodes;

    my @found;
    for my $i ( 0 .. $count - 1 ) {
        push @found, [ $i, $nodes[$i] ]
          if $nodes[$i]->isa('Text::MediaWiki::Parser::Node::Heading');
    }

    my @sections;
    my $include_lead = exists $opts{include_lead}
      ? $opts{include_lead}
      : ( !$matches && !$has_levels );
    if ($include_lead) {
        my $first = @found ? $found[0][0] : $count;
        push @sections, [ 0, $first ];
    }

    my @open;
    for my $item (@found) {
        my ( $i, $heading ) = @$item;

        my @just_closed;
        if ($flat) {
            @just_closed = @open;
            @open        = ();
        }
        else {
            my $closed_start = scalar @open;
            for my $j ( 0 .. $#open ) {
                if ( $heading->level <= $open[$j][1]->level ) {
                    $closed_start = $j;
                    last;
                }
            }
            @just_closed = splice @open, $closed_start;
        }
        for my $closed (@just_closed) {
            push @sections, [ $closed->[0], $i ]
              if $matcher->( $closed->[1] );
        }

        my $start = $headings ? $i : $i + 1;
        push @open, [ $start, $heading ];
    }

    for my $open (@open) {
        push @sections, [ $open->[0], $count ] if $matcher->( $open->[1] );
    }

    my @ordered = sort { $a->[0] <=> $b->[0] } @sections;
    return map { $self->_slice( $store, $base, $_->[0], $_->[1] ) } @ordered;
}

sub _collect {
    my ( $class, $nodes, $out, $matcher, $recursive ) = @_;
    for my $node (@$nodes) {
        push @$out, $node
          if $node->isa($class) && $matcher->($node);
        next unless $recursive;
        next if $recursive eq 'RECURSE_OTHERS' && $node->isa($class);
        _collect( $class, $node->children, $out, $matcher, $recursive );
    }
    return;
}

sub _filter {
    my ( $self, $class, %opts ) = @_;
    my $matcher = _build_matcher( $opts{matches}, $opts{flags} );
    my $recursive = exists $opts{recursive} ? $opts{recursive} : 1;
    my @out;
    _collect( $class, $self->{nodes}, \@out, $matcher, $recursive );
    return @out;
}

sub filter_arguments {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::Argument', %opts);
}

sub filter_comments {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::Comment', %opts);
}

sub filter_external_links {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::ExternalLink', %opts);
}

sub filter_headings {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::Heading', %opts);
}

sub filter_html_entities {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::HTMLEntity', %opts);
}

sub filter_templates {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::Template', %opts);
}

sub filter_tags {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::Tag', %opts);
}

sub filter_text {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::Text', %opts);
}

sub filter_wikilinks {
    my ( $self, %opts ) = @_;
    return $self->_filter('Text::MediaWiki::Parser::Node::Wikilink', %opts);
}

# Rendered text without templates, tags and other unprintable markup. Mirrors
# Wikicode.strip_code() in the original, including the newline collapsing.
sub strip_code {
    my ($self, %opts) = @_;
    $opts{normalize} = 1 unless exists $opts{normalize};
    $opts{collapse}  = 1 unless exists $opts{collapse};

    my $out = '';
    for my $node (@{ $self->{nodes} }) {
        my $stripped = $node->strip_code(%opts);
        next unless defined $stripped;
        next unless length $stripped;
        $out .= $stripped;
    }

    if ($opts{collapse}) {
        $out =~ s/\A\n+//;
        $out =~ s/\n+\z//;
        $out =~ s/\n{3,}/\n\n/g;
    }
    return $out;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Wikicode - A sequence of parsed nodes

=head1 SYNOPSIS

    my $code = Text::MediaWiki::Parser::parse("'''Foo''' is a [[bar]]");

    print $code->to_str;                       # the original wikicode
    print $code->strip_code;                   # "Foo is a bar"

    for my $tpl ($code->filter_templates) { ... }

=head1 DESCRIPTION

A C<Wikicode> behaves like the string it was parsed from: C<to_str> rebuilds
the original text exactly, while C<strip_code> returns what a reader would
see. Templates, tags and links are traversable through the C<filter_*>
methods, which walk the tree in pre-order.

=head2 Methods

=over 4

=item B<new>(I<\@nodes>)

Wraps a list of nodes.

=item B<coerce>(I<$value>)

Class method. Returns I<$value> unchanged if it is already a C<Wikicode>,
wraps array references, turns C<undef> into an empty sequence and a plain
string into a single text node.

=item B<nodes>

The array reference holding the nodes.

=item B<to_str>

The wikicode as a string.

=item B<filter_arguments>(I<%options>), B<filter_comments>, B<filter_external_links>, B<filter_headings>, B<filter_html_entities>, B<filter_tags>, B<filter_templates>, B<filter_text>, B<filter_wikilinks>

Return the nodes of the given type. Options: I<recursive> (default true) walks
the whole tree; when false only immediate nodes are considered. With
C<recursive =E<gt> 'RECURSE_OTHERS'>, matching nodes are returned but not
entered, so nested matches of the same type are not visited. I<matches> is a
coderef receiving the node, a C<qr//>, or a regex string matched against the
node's string form (Python's default case-insensitive, dot-all search);
I<flags> sets the regex flags as a string, default C<is>.

=item B<replace>(I<$old>, I<$new>)

Replaces the first occurrence of the node I<$old> anywhere in the tree with
I<$new>, which may be a node, a C<Wikicode> or a string that is parsed. Returns
true if the node was found.

=item B<remove>(I<$node>)

Removes the first occurrence of I<$node> anywhere in the tree. Returns true if
it was found.

=item B<get_sections>(I<%options>)

Returns the sections of the page as C<Wikicode> objects that share their nodes
with the parent, so an edit through a section edits the whole page. Options:
I<levels> (array reference of heading levels), I<matches> (a coderef, a
C<qr//> or a regex string matched against the heading title), I<flags> (regex
flags as a string, default C<is>), I<flat>, I<include_lead> and
I<include_headings>.

=item B<strip_code>(I<%options>)

Returns the rendered text. I<normalize> (default true) converts HTML entities
to characters, I<collapse> (default true) squeezes runs of newlines.

=back

=head1 EXAMPLES

    use Text::MediaWiki::Parser qw(parse);

    my $code = parse('{{foo}}[[bar]]');
    my ($template) = $code->filter_templates;
    my ($link)     = $code->filter_wikilinks;

    $code->replace($template, '{{baz}}');   # {{baz}}[[bar]]
    $code->remove($link);                   # {{baz}}

    print $code->to_str;

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
