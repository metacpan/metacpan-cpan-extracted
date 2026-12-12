package SimpleDNSPlus::Operations::DNSSEC;

use 5.014;
use strict;
use warnings;

use JSON::PP ();

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Operations;

our $VERSION = '4.00';

# Only the API v. 2 has anything about DNSSEC.
SimpleDNSPlus::Operations->declare(
  create_dnssec_key => { v2 => '8.0' },
  delete_dnssec_key => { v2 => '8.0' },
  dnssec_ds         => { v2 => '8.0' },
  dnssec_key        => { v2 => '8.0' },
  dnssec_keys       => { v2 => '8.0' },
  sign_zone         => { v2 => '8.0' },
  update_dnssec_key => { v2 => '8.0' },
);

my $CHECK = 'SimpleDNSPlus::Arguments';

# The ID of a key is chosen by whoever makes the key, and goes in the path of a request,
# where a server takes it as it is written: asked for a key called "my key", which has to
# be sent as "my%20key", it makes one called "my%20key". So an ID is made of what is
# written in a path as it is. Dots alone are a place in a path, and not a name.
my $KEY_ID = qr/\A(?![.]+\z)[[:alnum:]_.-]+\z/a;

my %IS_KEY_SETTING = map { $_    => 1 } qw(Type Algorithm KeySize Notes NoSign);
my %IS_KEY_CHANGE  = map { $_    => 1 } qw(Notes NoSign);
my %KEY_TYPE       = map { lc $_ => $_ } qw(KSK ZSK Simple);
my %IS_SIGN_OPTION = (expire => 1);
my %IS_DS_OPTION   = (digest => 1);

# The digests a server makes a DS record with: SHA-1, SHA-256 and SHA-384.
my %IS_DIGEST = map { $_ => 1 } 1, 2, 4;

# Left to itself, a server makes a key of 512 bits, which is no key at all.
my %NEW_KEY = (Type => 'ZSK', Algorithm => 'RSASHA256', KeySize => 2048);

sub dnssec_keys {
  my ($self, $name) = @_;
  return $self->_perform('dnssec_keys', $CHECK->zone_name($name));
}

sub dnssec_key {
  my ($self, $name, $id) = @_;
  return $self->_perform('dnssec_key', $CHECK->zone_name($name), _key_id($id));
}

sub create_dnssec_key {
  my ($self, $name, $id, %settings) = @_;
  my $zone = $CHECK->zone_name($name);
  return $self->_perform('create_dnssec_key', $zone, _key_id($id), _new_key(%settings));
}

sub update_dnssec_key {
  my ($self, $name, $id, %changes) = @_;
  my $zone = $CHECK->zone_name($name);
  return $self->_perform('update_dnssec_key', $zone, _key_id($id), _key_changes(%changes));
}

sub delete_dnssec_key {
  my ($self, $name, $id) = @_;
  return $self->_perform('delete_dnssec_key', $CHECK->zone_name($name), _key_id($id));
}

sub sign_zone {
  my ($self, $name, %options) = @_;
  my $zone = $CHECK->zone_name($name);
  $CHECK->refuse_unknown(\%options, \%IS_SIGN_OPTION);
  $CHECK->refuse('expire', q{'expire' is required: the days that the signatures are good for})
    if !defined $options{expire};
  my $days = $CHECK->number(expire => $options{expire}, 'a number of days');
  $CHECK->refuse('expire', q{'expire' must be one day at least}) if !$days;
  return $self->_perform('sign_zone', $zone, $days);
}

sub dnssec_ds {
  my ($self, $name, %options) = @_;
  my $zone = $CHECK->zone_name($name);
  $CHECK->refuse_unknown(\%options, \%IS_DS_OPTION);
  my $digest = $options{digest};
  $CHECK->refuse('digest', "'digest' must be 1 (SHA-1), 2 (SHA-256) or 4 (SHA-384): '$digest'")
    if defined $digest && (ref $digest || !$IS_DIGEST{$digest});
  return $self->_perform('dnssec_ds', $zone, $digest);
}

sub _key_id {
  my ($id) = @_;
  $CHECK->refuse('id', 'The ID of the key is required') if !defined $id;
  $CHECK->refuse('id',
    "The ID of a key is made of letters, digits, '-', '_' and '.', and not of dots alone: '$id'")
    if ref $id || $id !~ $KEY_ID;
  return $id;
}

# What a new key is made with. Everything that decides what the key is is always sent, so
# that nothing is left to what a server would choose.
sub _new_key {
  my (%settings) = @_;
  $CHECK->refuse_unknown(\%settings, \%IS_KEY_SETTING);
  my %given = map { $_ => $settings{$_} } grep { defined $settings{$_} } keys %settings;
  my %key   = (%NEW_KEY, %given);
  return {
    Type      => _key_type($key{Type}),
    Algorithm => _key_algorithm($key{Algorithm}),
    KeySize   => $CHECK->number(KeySize => $key{KeySize}, 'a number of bits'),
    %{ _notes_and_signing(%settings) },
  };
}

sub _key_type {
  my ($type) = @_;
  $CHECK->refuse('Type', "The type of a key is KSK, ZSK or Simple: '$type'")
    if ref $type || !$KEY_TYPE{ lc $type };
  return $KEY_TYPE{ lc $type };
}

# A server refuses the number of an algorithm, and says only that the key could not be
# made.
sub _key_algorithm {
  my ($algorithm) = @_;
  $CHECK->refuse('Algorithm',
    "The algorithm of a key is given by its name, such as $NEW_KEY{Algorithm}: '$algorithm'")
    if ref $algorithm || $algorithm !~ /\A[[:alpha:]][[:alnum:]-]*\z/a;
  return $algorithm;
}

# What a key is cannot be changed once it is made, and a server that is asked to does not
# say so: it answers that all is well and changes nothing of it.
sub _key_changes {
  my (%changes) = @_;
  for my $fixed (grep { $IS_KEY_SETTING{$_} && !$IS_KEY_CHANGE{$_} } sort keys %changes) {
    $CHECK->refuse($fixed, "The $fixed of a key cannot be changed: only its Notes and NoSign can");
  }
  $CHECK->refuse_unknown(\%changes, \%IS_KEY_CHANGE);
  my $said = _notes_and_signing(%changes);
  $CHECK->refuse('changes', 'Nothing to change was given: it can be Notes or NoSign') if !%{$said};
  return $said;
}

# The two things about a key that can be said again once it is made.
sub _notes_and_signing {
  my (%settings) = @_;
  my %changes;
  if (defined $settings{Notes}) {
    $CHECK->refuse('Notes', 'The notes of a key are a text') if ref $settings{Notes};
    $changes{Notes} = "$settings{Notes}";
  }
  if (defined $settings{NoSign}) {
    $CHECK->refuse('NoSign', q{'NoSign' is true or false})
      if ref $settings{NoSign} && !JSON::PP::is_bool($settings{NoSign});
    $changes{NoSign} = $settings{NoSign} ? JSON::PP::true : JSON::PP::false;
  }
  return \%changes;
}

#
# Through the API v. 2
#

sub _key_path {
  my ($zone, $id) = @_;
  return ['zones', $zone, 'dnsseckeys', $id];
}

sub _v2_dnssec_keys {
  my ($self, $zone) = @_;
  my @keys = $self->_v2->list(['zones', $zone, 'dnsseckeys']);
  return @keys;
}

sub _v2_dnssec_key {
  my ($self, $zone, $id) = @_;
  return $self->_v2->object(_key_path($zone, $id));
}

# A server that is asked to make a key with an ID that is taken changes the notes of the
# key that is there, leaves the rest of it as it was, and answers that all is well. So the
# ID is looked for first.
sub _v2_create_dnssec_key {
  my ($self, $zone, $id, $key) = @_;
  my $path = _key_path($zone, $id);
  $CHECK->refuse('id', "The zone '$zone' has a key '$id' already") if $self->_v2->look_up($path);
  return $self->_v2->put($path, $key);
}

# The request that changes a key is the one that makes one, so a key that is not there
# would be made, as the server chooses. The key is read first, which fails when it is
# not there, and is sent back as it is with the changes.
sub _v2_update_dnssec_key {
  my ($self, $zone, $id, $changes) = @_;
  my $path = _key_path($zone, $id);
  my $key  = $self->_v2->exact_object($path);
  my %sent = map { $_ => $key->{$_} } grep { defined $key->{$_} } sort keys %IS_KEY_SETTING;
  return $self->_v2->put($path, { %sent, %{$changes} });
}

sub _v2_delete_dnssec_key {
  my ($self, $zone, $id) = @_;
  $self->_v2->request(DELETE => _key_path($zone, $id));
  return;
}

sub _v2_sign_zone {
  my ($self, $zone, $days) = @_;
  $self->_v2->request(POST => ['zones', $zone, 'dnssecsign'], query => [expire => $days]);
  return;
}

sub _v2_dnssec_ds {
  my ($self, $zone, $digest) = @_;
  my @records = $self->_v2->list(['zones', $zone, 'dnssecds'], digest => $digest);
  return @records;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::DNSSEC - The DNSSEC keys and signatures of a zone

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  $dns->create_dnssec_key('example.com', 'ksk-2026', Type => 'KSK');
  $dns->create_dnssec_key('example.com', 'zsk-2026');
  $dns->sign_zone('example.com', expire => 30);

  # What the parent zone needs
  say $_->{MasterFileData} for $dns->dnssec_ds('example.com');

  for my $key ($dns->dnssec_keys('example.com')) {
    say "$key->{ID}: $key->{Type}, $key->{Algorithm}, $key->{KeySize} bits";
  }

  # A key that is kept, and signs nothing from now on
  $dns->update_dnssec_key('example.com', 'zsk-2025', NoSign => 1, Notes => 'rolled');
  $dns->delete_dnssec_key('example.com', 'zsk-2024');

=head1 DESCRIPTION

The methods of L<SimpleDNSPlus> that deal with the DNSSEC keys of a zone and with its
signing. They are part of that class: this is not a class to make objects of, and its
methods are called on a L<SimpleDNSPlus> object, as above.

What L<SimpleDNSPlus/OPERATIONS> says of every operation applies to these. All of them
are only in the API v. 2, which came with Simple DNS Plus 8.0: on an earlier server, and
on a client that was told to use the API v. 1, each dies with a
L<SimpleDNSPlus::Error::Unsupported> and sends nothing. L<SimpleDNSPlus/supports> tells
beforehand.

A zone is signed with keys that the server makes and keeps: no request gives or takes the
private part of one. Each key of a zone has an ID, which is chosen by whoever makes the
key and is how every other method names it. Its letters are kept as they are written, and
found whatever their case: with a key called C<ksk-2026>, C<KSK-2026> is that same key.

An ID is made of ASCII letters, digits, C<->, C<_> and C<.>, and not of dots alone.
Anything else is refused before it is sent, because of what a server does with it: see
L</WHAT THE MODULE REFUSES>.

=head1 OPERATIONS

=head2 dnssec_keys

  my @keys = $dns->dnssec_keys('example.com');

The keys of a zone, each as a hash reference:

  {
    ID        => 'ksk-2026',
    Type      => 'KSK',
    Algorithm => 'RSASHA256',
    KeySize   => 2048,
    KeyTag    => 5659,
    Created   => '2026-12-11T03:25:22',
    Notes     => 'Made for the new registrar',
  }

C<Type> is C<KSK> for a key that signs the keys of the zone, which is the one a parent
zone refers to, C<ZSK> for a key that signs the rest of it, and C<Simple> for a key that
does both. C<Notes> is only there for a key that has any, and C<NoSign>, as 1, for a key
that is in the zone without signing anything, as a key is before it comes into use and
after it goes out of it. A zone that has no keys gives an empty list.

=head2 dnssec_key

  my $key = $dns->dnssec_key('example.com', 'ksk-2026');

One key of a zone, as L</dnssec_keys> gives each of them. A key that is not there is a
L<SimpleDNSPlus::Error::HTTP> with the status 404.

=head2 create_dnssec_key

  my $key = $dns->create_dnssec_key('example.com', 'zsk-2026');
  my $key = $dns->create_dnssec_key($zone, $id, %settings);

  my $key = $dns->create_dnssec_key(
    'example.com', 'ksk-2026',
    Type    => 'KSK',
    KeySize => 4096,
    Notes   => 'Made for the new registrar',
  );

Has the server make a key for a zone, and returns the key as L</dnssec_keys> gives it,
which is how to learn its C<KeyTag>. The settings are:

=over

=item C<Type>

C<KSK>, C<ZSK> or C<Simple>, in any case. A C<ZSK> when it is not given.

=item C<Algorithm>

The name of the algorithm, as the server writes it. C<RSASHA256> when it is not given.
A server that was tried, 9.1, also made keys with C<RSASHA1> and C<RSASHA512>, and
refused C<ECDSAP256SHA256> and C<ED25519>. The number of an algorithm is not a name, and
is refused by this module because the servers refuse it without saying why.

=item C<KeySize>

The size of the key in bits. 2048 when it is not given.

=item C<Notes>

A text to keep with the key.

=item C<NoSign>

True for a key that is to be in the zone without signing anything yet.

=back

The type, the algorithm and the size are always sent, given or not. A server that is left
to choose makes a key of 512 bits, which is far too small to be of any use, so nothing
about what a key is is left to it.

Dies with a L<SimpleDNSPlus::Error::Invalid> that names C<id> when the zone has a key
with that ID, with the key left as it was. See L</WHAT A CHANGE SENDS>. A key that the
server cannot make, such as one with an algorithm it does not have, is a
L<SimpleDNSPlus::Error::HTTP> with the status 400.

=head2 update_dnssec_key

  my $key = $dns->update_dnssec_key('example.com', 'zsk-2025', NoSign => 1);
  my $key = $dns->update_dnssec_key($zone, $id, Notes => $text, NoSign => $boolean);

Changes what can be changed of a key, which is its C<Notes> and its C<NoSign>, and
returns the key as it is afterwards. What is not given stays as it is. An empty text
removes the notes, and a false C<NoSign> has the key sign again.

What a key is cannot be changed once it is made: C<Type>, C<Algorithm> and C<KeySize> are
refused with a L<SimpleDNSPlus::Error::Invalid>, where a server would answer that all is
well and change nothing. Make another key instead.

A key that is not there is a L<SimpleDNSPlus::Error::HTTP> with the status 404, and is
not made.

=head2 delete_dnssec_key

  $dns->delete_dnssec_key('example.com', 'zsk-2024');

Deletes a key of a zone. A key that is not there is a L<SimpleDNSPlus::Error::HTTP> with
the status 404.

No request brings a key back. Deleting a key changes nothing in the zone: the signatures
that were made with it, and the record that publishes it, stay there until the zone is
signed again.

=head2 sign_zone

  $dns->sign_zone('example.com', expire => 30);

Signs a zone with its keys, with signatures that are good for a number of days. C<expire>
is required and is one day at least: the API has no number of days of its own, so the
module does not make one up.

The signatures go into the zone as records, with the keys and what proves that a name is
not there: L<SimpleDNSPlus::Operations::ZoneFiles/zone_file> shows them, as C<RRSIG>,
C<DNSKEY> and C<NSEC> records. A zone that is signed again has its signatures replaced.
With a C<KSK> or a C<Simple> key among its keys, that is every one of those records, so
the keys that were deleted leave the zone then. The documentation of Simple DNS Plus says
that with nothing but C<ZSK> keys the C<DNSKEY> records and their signatures are left as
they are.

Signing needs a C<ZSK> or a C<Simple> key that is not set to C<NoSign>. A zone without
one, and a secondary zone, are a L<SimpleDNSPlus::Error::HTTP> with the status 400 and
the reason the server gives.

=head2 dnssec_ds

  my @records = $dns->dnssec_ds('example.com');
  my @records = $dns->dnssec_ds('example.com', digest => 4);

The DS records that the parent zone needs to point at the keys of this one. There is one
for each C<KSK> or C<Simple> key that is in the zone, as a hash reference:

  {
    KeyTag            => 5659,
    Algorithm         => 'RSA/SHA-256',
    AlgorithmNumeric  => 8,
    DigestType        => 'SHA-256',
    DigestTypeNumeric => 2,
    Digest            => 'D1993364E4C8...',
    MasterFileData    => '5659 8 2 D1993364E4C8...',
  }

C<MasterFileData> is the record as a zone file writes it, after the name and the type,
which is what most registrars ask for.

The records are made from the keys that are in the zone as it was last signed, and not
from the list of L</dnssec_keys>. A key that was made since has none until the zone is
signed, a key that was deleted since still has one, and a zone that was never signed
gives an empty list.

C<digest> is the number of the digest to make the records with: 1 for SHA-1, 2 for
SHA-256 and 4 for SHA-384. Without it the server uses SHA-256. Anything else is refused
before it is sent.

=head1 WHAT A CHANGE SENDS

The API has one request to make a key and to change one, and it does not tell them apart
by what it is sent. Asked to make a key with an ID that is taken, a server changes the
notes of the key that is there and whether it signs, leaves its type, algorithm and size
as they were, and answers that all is well. Asked to change a key that is not there, it
makes one. So this module asks first:

=over

=item *

C<create_dnssec_key> looks for the ID, and refuses when a key has it.

=item *

C<update_dnssec_key> reads the key, which fails when it is not there, and sends it back
as it is with the changes.

=back

That is two requests for each, and it is not atomic: a key that something else makes or
deletes on the same zone between the two can be changed where one was to be made, or made
where one was to be changed. Do not change the keys of one zone from two places at once.

The other operations are one request each.

=head1 WHAT THE MODULE REFUSES

An ID with anything but ASCII letters, digits, C<->, C<_> and C<.> is refused before it
is sent, by every one of these methods.

The ID of a key travels in the address of a request, where a space or a letter outside
ASCII has to be written in another way: C<my key> is sent as C<my%20key>. Neither 8.0
nor 9.1 undoes that. Asked to make a key called C<my key>, the server makes
one called C<my%20key>, which no later request with the same ID finds. A key that was
given such an ID in the program of Simple DNS Plus itself, where an ID can be anything,
is out of the reach of these methods for the same reason.

An ID made of dots alone is refused because C<.> and C<..> are places in an address, and
not names: the request would be about the zone and not about a key of it.

=head1 ERRORS

Besides the errors of every operation, which L<SimpleDNSPlus/ERRORS> describes,
C<create_dnssec_key> and C<update_dnssec_key> die with a L<SimpleDNSPlus::Error::Parse>
when a server answers with something that is not a key, which no version was seen to do.
The key may have been made or changed all the same: L</dnssec_key> tells.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
