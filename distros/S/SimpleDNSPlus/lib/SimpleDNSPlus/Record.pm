package SimpleDNSPlus::Record;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::Error::Invalid;

our $VERSION = '4.00';

# The largest TTL a DNS record can carry (RFC 2181, section 8).
my $MAX_TTL = 2**31 - 1;

my %IS_FIELD = map { $_ => 1 } qw(name type ttl data comment);

sub new {
  my ($class, %fields) = @_;
  for my $field (sort keys %fields) {
    _refuse($field, "A record has no '$field'") if !$IS_FIELD{$field};
  }
  my $self = bless {}, $class;
  $self->{name}    = _name($fields{name});
  $self->{type}    = _type($fields{type});
  $self->{ttl}     = _ttl($fields{ttl});
  $self->{data}    = _data($fields{data});
  $self->{comment} = _comment($fields{comment});
  return $self;
}

sub name    { return $_[0]{name} }
sub type    { return $_[0]{type} }
sub ttl     { return $_[0]{ttl} }
sub data    { return $_[0]{data} }
sub comment { return $_[0]{comment} }

sub _refuse {
  my ($field, $message) = @_;
  return SimpleDNSPlus::Error::Invalid->throw(message => $message, argument => $field);
}

# Kept the way the v2 API gives it: the full name with no dot at the end. A final dot that is
# escaped belongs to the last label and stays.
sub _name {
  my ($name) = @_;
  _refuse('name', 'A record needs a name') if !defined $name || !length $name;
  _refuse('name', "A record name cannot have spaces or line breaks: '$name'") if $name =~ /\s/;
  return $name if $name eq q{.};
  return $name =~ s/(?<!\\)((?:\\\\)*)[.]\z/$1/r;
}

sub _type {
  my ($type) = @_;
  _refuse('type', 'A record needs a type')           if !defined $type || !length $type;
  _refuse('type', "'$type' cannot be a record type") if $type !~ /\A[A-Za-z][A-Za-z0-9-]*\z/;
  return uc $type;
}

sub _ttl {
  my ($ttl) = @_;
  return if !defined $ttl;
  _refuse('ttl', "A TTL is a whole number of seconds from 0 to $MAX_TTL, not '$ttl'")
    if $ttl !~ /\A\d+\z/ || $ttl > $MAX_TTL;
  return $ttl + 0;
}

sub _data {
  my ($data) = @_;
  _refuse('data', 'A record needs data') if _is_blank($data);
  _refuse('data', 'The data of a record cannot have line breaks') if $data =~ /[\r\n]/;
  return $data =~ s/\A\s+|\s+\z//gr;
}

sub _comment {
  my ($comment) = @_;
  return if _is_blank($comment);
  _refuse('comment', 'The comment of a record cannot have line breaks') if $comment =~ /[\r\n]/;
  return $comment =~ s/\A\s+|\s+\z//gr;
}

sub _is_blank {
  my ($text) = @_;
  return !defined $text || $text !~ /\S/;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Record - One DNS record of a zone

=head1 SYNOPSIS

  use SimpleDNSPlus::Record;

  my $record = SimpleDNSPlus::Record->new(
    name    => 'www.example.com',
    type    => 'A',
    data    => '192.0.2.10',
    ttl     => 300,
    comment => 'web server',
  );

  printf "%s %s %s\n", $record->name, $record->type, $record->data;

=head1 DESCRIPTION

A record as Simple DNS Plus describes one in its HTTP API v. 2: a name, a type, a TTL, the
data and an optional comment. The same form is used for every server version, whichever API
the server speaks.

A record does not change once it is built. To have a different record, build a new one.

The data is the text a zone file has after the record type, such as C<10 mail.example.com.>
for an MX record. It is not checked against the type: the server does that.

=head1 METHODS

=head2 new

  my $record = SimpleDNSPlus::Record->new(name => $name, type => $type, data => $data);

Builds a record from named values:

=over

=item name

The full name of the record, such as C<www.example.com>, and not the part before the zone
name. A dot at the end is accepted and removed. Required.

=item type

The record type, such as C<A> or C<MX>. It is kept in upper case. A type the server has no
name for can be given as C<TYPE> and its number, with the data in the generic form of
RFC 3597. Required.

=item data

The data of the record in the form a zone file has it, on one line. Host names in it should
be complete and end with a dot, which is how the server gives them. Required.

=item ttl

The time to live in seconds. Without it the record takes the default TTL of its zone.

=item comment

A note the server keeps with the record. It cannot have line breaks.

=back

A missing or unusable value, and a name that is not one of these, is refused with a
L<SimpleDNSPlus::Error::Invalid>.

=head2 name

The full name of the record, without a dot at the end.

=head2 type

The record type, in upper case.

=head2 ttl

The time to live in seconds, or C<undef> when the record takes the default of its zone.

=head2 data

The data of the record.

=head2 comment

The comment of the record, or C<undef> when it has none.

=head1 SEE ALSO

L<SimpleDNSPlus::ZoneFile>, which reads records from a zone file and writes them to one.

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
