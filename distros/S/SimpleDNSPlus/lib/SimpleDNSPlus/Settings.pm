package SimpleDNSPlus::Settings;

use 5.014;
use strict;
use warnings;

use JSON::PP ();

use SimpleDNSPlus::Arguments;

our $VERSION = '4.00';

my $CHECK  = 'SimpleDNSPlus::Arguments';
my $JSON   = JSON::PP->new->allow_nonref;
my $NUMBER = qr/\A-?(?:\d+(?:[.]\d+)?)(?:[eE][-+]?\d+)?\z/;

# What JSON had for a value of the server. It is asked of the value as it was decoded: a
# number that has been used as a text since would be written as one.
my $NOTHING = 'nothing';
my $BOOLEAN = 'true or false';
my $NUMERIC = 'a number';
my $TEXT    = 'a text';
my $LIST    = 'a list';
my $OBJECT  = 'an object';

sub _kind {
  my ($value) = @_;
  return $NOTHING if !defined $value;
  return $BOOLEAN if JSON::PP::is_bool($value);
  return $LIST    if ref $value eq 'ARRAY';
  return $OBJECT  if ref $value eq 'HASH';
  return $JSON->encode($value) =~ /\A"/ ? $TEXT : $NUMERIC;
}

my %TYPED = (
  $BOOLEAN => \&_boolean,
  $NUMERIC => \&_number,
  $TEXT    => \&_text,
  $LIST    => \&_list,
  $OBJECT  => \&_object,
);

# The value that is given, in the JSON type of the one the server has in its place. Where
# the server has nothing to compare it with, it goes as it is given.
sub typed_like {
  my ($class, $has, $given, $name, $inside) = @_;

  # Where the value is: the setting itself, or a place inside it.
  my $path = defined $inside ? $inside : $name;
  $CHECK->refuse($name, "'$path' needs a value") if !defined $given;
  my $kind = _kind($has);
  return $given if $kind eq $NOTHING;
  return $TYPED{$kind}->($class, $has, $given, $name, $path);
}

sub _refuse_kind {
  my ($has, $given, $name, $path) = @_;
  my $shown = ref $given ? _kind($given) : "'$given'";
  return $CHECK->refuse($name, "'$path' is " . _kind($has) . " on the server, and not $shown");
}

sub _boolean {
  my ($class, $has, $given, @where) = @_;
  _refuse_kind($has, $given, @where) if ref $given && !JSON::PP::is_bool($given);
  return $given ? JSON::PP::true : JSON::PP::false;
}

sub _number {
  my ($class, $has, $given, @where) = @_;
  _refuse_kind($has, $given, @where) if ref $given || $given !~ $NUMBER;
  return 0 + $given;
}

sub _text {
  my ($class, $has, $given, @where) = @_;
  _refuse_kind($has, $given, @where) if ref $given;
  return "$given";
}

# The items of a list of the server are all of one kind, so the first is the model of any.
sub _list {
  my ($class, $has, $given, $name, $path) = @_;
  _refuse_kind($has, $given, $name, $path) if ref $given ne 'ARRAY';
  my @typed =
    map { $class->typed_like($has->[0], $given->[$_], $name, "$path\[$_]") } 0 .. $#{$given};
  return \@typed;
}

sub _object {
  my ($class, $has, $given, $name, $path) = @_;
  _refuse_kind($has, $given, $name, $path) if ref $given ne 'HASH';
  my %typed =
    map { $_ => $class->typed_like($has->{$_}, $given->{$_}, $name, "$path.$_") } keys %{$given};
  return \%typed;
}

# What the server has with the changes made: an object is changed key by key, and anything
# else is replaced whole. It is what a server does with a JSON merge patch (RFC 7396),
# for the requests that take everything or nothing.
sub merged {
  my ($class, $has, $changes) = @_;
  return $changes if ref $has ne 'HASH' || ref $changes ne 'HASH';
  my %merged = %{$has};
  $merged{$_} = $class->merged($has->{$_}, $changes->{$_}) for keys %{$changes};
  return \%merged;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Settings - Changes to settings, in the types the server has them in

=head1 SYNOPSIS

  use SimpleDNSPlus::Settings;

  # $has is what the server answered, as JSON was decoded
  my $typed = SimpleDNSPlus::Settings->typed_like($has->{Enabled}, 1, 'Enabled');    # true

  my $whole = SimpleDNSPlus::Settings->merged($has, { AutoBlock => { Enabled => $typed } });

=head1 DESCRIPTION

The API v. 2 of Simple DNS Plus has its settings in JSON, where C<true> is not C<1> and
C<"53"> is not C<53>, and what a server does with a value of the wrong type is not known
for every setting. The module gives its users C<1> and C<0> for true and false, and takes
them back: this class writes each value that is given in the type of the value the server
has in the same place, and refuses the ones that cannot be.

It is used by the operations of L<SimpleDNSPlus::Operations::Server>, and asks nothing of
a server.

=head1 METHODS

=head2 typed_like

  my $typed = SimpleDNSPlus::Settings->typed_like($has, $given, $name);

The value that is given, as it is to be sent in place of the one the server has:

=over

=item *

where the server has C<true> or C<false>, any plain value becomes one of them, as Perl
takes it for true or false;

=item *

where it has a number, a value that reads as a number becomes one;

=item *

where it has a text, a plain value becomes a text;

=item *

where it has a list, a list is expected, and each of its items is written like the first
item of the server's;

=item *

where it has an object, an object is expected, and each of its values is written like the
server's value of the same key.

=back

Where the server has nothing, or C<null>, the value goes as it is given.

Dies with a L<SimpleDNSPlus::Error::Invalid> that names C<$name> for a value of another
kind than the server's, such as a text where it has a number or a plain value where it has
a list, and for a value that is not defined.

=head2 merged

  my $whole = SimpleDNSPlus::Settings->merged($has, $changes);

What the server has with the changes made to it, for a request that replaces everything:
objects are merged key by key at any depth, and anything else in the changes replaces what
was there. Neither argument is changed.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
