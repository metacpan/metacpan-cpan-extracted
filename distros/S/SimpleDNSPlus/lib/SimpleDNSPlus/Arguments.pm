package SimpleDNSPlus::Arguments;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::Error::Invalid;

our $VERSION = '4.00';

my $HIGHEST_BYTE = 255;
my $IPV6_GROUPS  = 8;
my $KEEP_EMPTY   = -1;

# These are class methods, not functions to import: the classes that use them are the
# parents of SimpleDNSPlus, and whatever they imported would be a method of every client.

sub refuse {
  my ($class, $argument, $message) = @_;
  return SimpleDNSPlus::Error::Invalid->throw(message => $message, argument => $argument);
}

sub refuse_unknown {
  my ($class, $given, $is_known) = @_;
  my ($unknown) = grep { !$is_known->{$_} } sort keys %{$given};
  $class->refuse($unknown, "Unknown argument '$unknown'") if defined $unknown;
  return;
}

# The API v. 2 does not check the name of a zone: it takes what it is given, drops the
# characters it does not like and makes a zone of the rest. So a name with a space in it,
# which can only be a mistake, is stopped here.
sub zone_name {
  my ($class, $name) = @_;
  return $class->_domain_name(zone => 'zone', $name);
}

# A host is named as a zone is, and what cannot be in the name of one cannot be in the
# other's.
sub host_name {
  my ($class, $name) = @_;
  return $class->_domain_name(name => 'host', $name);
}

sub _domain_name {
  my ($class, $argument, $what, $name) = @_;
  $class->refuse($argument, "The name of the $what is required") if !defined $name || !length $name;
  $class->refuse($argument, "The name of the $what must be a text") if ref $name;
  $class->refuse($argument, "The name of a $what has no spaces or control characters: '$name'")
    if $name =~ /[\s\p{Cntrl}]/;
  $class->refuse($argument, "The name of a $what has no '/': '$name'") if $name =~ m{/};
  return $name =~ s/[.]\z//r;
}

sub number {
  my ($class, $argument, $value, $what) = @_;
  $class->refuse($argument, "'$argument' must be $what: '$value'")
    if ref $value || $value !~ /\A\d+\z/;
  return 0 + $value;
}

# Checked here because of what a server does with something else: see "Requests that stop
# the server" in docs/api-by-version.md.
sub address {
  my ($class, $argument, $value) = @_;
  $class->refuse($argument, "'$argument' must be an IP address: '$value'")
    if ref $value || !(_is_ipv4($value) || _is_ipv6($value));
  return $value;
}

sub _is_ipv4 {
  my ($text) = @_;
  my @numbers = $text =~ /\A(\d{1,3})[.](\d{1,3})[.](\d{1,3})[.](\d{1,3})\z/;
  return @numbers && !grep { $_ > $HIGHEST_BYTE } @numbers;
}

sub _is_ipv6 {
  my ($text) = @_;
  return 0 if $text !~ /\A[[:xdigit:]:.]*:[[:xdigit:]:.]*\z/;

  # "::" stands for the groups that are zero, once.
  my @sides = split /::/, $text, $KEEP_EMPTY;
  return 0 if @sides > 2;
  my @groups = map { split /:/, $_, $KEEP_EMPTY } @sides;

  # The last two groups can be written as an IPv4 address.
  my $count = @groups;
  if (@groups && $groups[-1] =~ /[.]/) {
    return 0 if !_is_ipv4(pop @groups);
    $count++;
  }
  return 0 if grep { !/\A[[:xdigit:]]{1,4}\z/ } @groups;
  return @sides == 2 ? $count < $IPV6_GROUPS : $count == $IPV6_GROUPS;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Arguments - Checks of what a caller gave, shared by the operations

=head1 SYNOPSIS

  my $check = 'SimpleDNSPlus::Arguments';

  my $zone = $check->zone_name($name);
  $check->refuse_unknown(\%settings, { Type => 1, Group => 1 });
  my $address = $check->address(PrimaryIP => $given);
  $check->refuse('Type', "'Type' must be 'Primary' or 'Secondary'") if $is_wrong;

=head1 DESCRIPTION

Every operation of L<SimpleDNSPlus> checks its arguments before anything is sent, and
refuses the ones that cannot be right with a L<SimpleDNSPlus::Error::Invalid> that names
the argument. The checks that several operations share are here. It is for the module's
own use.

They are class methods, to be called on the class and not imported.

=head1 METHODS

=head2 refuse

  SimpleDNSPlus::Arguments->refuse($argument, $message);

Dies with a L<SimpleDNSPlus::Error::Invalid> with that message, for that argument.

=head2 refuse_unknown

  SimpleDNSPlus::Arguments->refuse_unknown(\%given, \%is_known);

Dies in the same way when C<%given> has a key that C<%is_known> does not have, naming the
first of them in alphabetical order.

=head2 zone_name

  my $zone = SimpleDNSPlus::Arguments->zone_name($name);

The name of a zone, as given, without a dot at the end. It dies when there is none, and
when it has a space, a control character or a C</>: the server would not refuse such a
name, it would make a zone out of what is left of it.

=head2 host_name

  my $host = SimpleDNSPlus::Arguments->host_name($name);

The name of a host, checked in the same way. What it refuses names the argument C<name>.

=head2 number

  my $group = SimpleDNSPlus::Arguments->number(Group => $value, 'the number of a zone group');

The value as a number. It dies, naming the argument and saying what it must be, unless it
is made of digits.

=head2 address

  my $address = SimpleDNSPlus::Arguments->address(PrimaryIP => $value);

The value, when it is an IPv4 or an IPv6 address. It dies, naming the argument, when it is
anything else. One version of the server stops altogether when it is given something else
where it expects an address, so none is sent without this.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
