package SimpleDNSPlus::XML::Element;

use 5.014;
use strict;
use warnings;

our $VERSION = '4.00';

# The parts are copied so that the element owns what it holds.
sub new {
  my ($class, %parts) = @_;
  my $self = {
    name       => $parts{name},
    attributes => { %{ $parts{attributes} // {} } },
    children   => [@{ $parts{children}    // [] }],
    text       => $parts{text} // q{},
  };
  return bless $self, $class;
}

sub name { return $_[0]{name} }
sub text { return $_[0]{text} }

sub attribute {
  my ($self, $name) = @_;
  return $self->{attributes}{$name};
}

sub attributes {
  my ($self) = @_;
  return { %{ $self->{attributes} } };
}

sub children {
  my ($self, $name) = @_;
  my @children = @{ $self->{children} };
  @children = grep { $_->{name} eq $name } @children if defined $name;
  return @children;
}

sub child {
  my ($self, $name) = @_;
  my ($first) = $self->children($name);
  return $first;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::XML::Element - One element of an XML answer

=head1 SYNOPSIS

  use SimpleDNSPlus::XML;

  my $config = SimpleDNSPlus::XML->parse($bytes);

  say $config->name;                    # config
  say $config->attribute('Version');    # 8.0.110.0

  my $filtering = $config->child('DNS')->child('ResponseFiltering');
  say $_->text for $filtering->child('Trusted')->children('ip');

=head1 DESCRIPTION

L<SimpleDNSPlus::XML> turns an XML answer of the server into a tree of these objects, one
for each element, and gives back the one at the root. An element cannot be changed once it
is built.

Names are compared exactly as written: XML tells upper case from lower case, and the server
uses both (C<name> in a zone list, C<Version> in the configuration). A prefix such as the
C<a:> of C<a:zone> is part of the name: namespaces are not interpreted.

=head1 METHODS

=head2 new

  my $element = SimpleDNSPlus::XML::Element->new(
    name       => 'zone',
    attributes => {name => 'example.com', type => 'primary'},
    children   => [],
    text       => q{},
  );

Builds an element. C<name> is the name of the element; C<attributes> is a hash of attribute
values by name, C<children> a list of elements in their order and C<text> the text of the
element, all three empty when left out. It is the reader that calls this; it is of use
elsewhere to build an element for a test.

=head2 name

The name of the element.

=head2 attribute

  my $type = $zone->attribute('type');

The value of the attribute of that name, or C<undef> if the element has no such attribute.
An attribute that is there with nothing in it gives an empty string.

=head2 attributes

A hash reference with the value of every attribute by its name. It is a copy: changing it
does not change the element. The order the attributes were written in is not kept.

=head2 children

  my @all   = $zones->children;
  my @zones = $zones->children('zone');

The elements directly inside this one, in the order they were written. With a name, only
those of that name. An empty list if there are none; their number when called in scalar
context.

=head2 child

  my $general = $config->child('General');

The first element of that name directly inside this one, or C<undef> if there is none.
Without a name, the first element inside this one.

=head2 text

The text directly inside the element, in one piece and exactly as written, spaces and line
breaks included; an empty string if there is none. The text of the elements inside this one
is not part of it, so an element that only holds other elements gives the white space that
separates them, if any.

=head1 SEE ALSO

L<SimpleDNSPlus::XML>, which builds these.

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
