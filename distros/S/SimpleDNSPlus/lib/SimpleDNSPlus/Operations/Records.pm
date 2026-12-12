package SimpleDNSPlus::Operations::Records;

use 5.014;
use strict;
use warnings;

use JSON::PP ();

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Operations;
use SimpleDNSPlus::Record;
use SimpleDNSPlus::ZoneFile;

our $VERSION = '4.00';

SimpleDNSPlus::Operations->declare(
  add_record      => { v1 => '5.0', v2 => '8.0' },
  change_records  => { v1 => '5.0', v2 => '8.0' },
  records         => { v1 => '5.0', v2 => '8.0' },
  remove_records  => { v1 => '5.0', v2 => '8.0' },
  replace_records => { v1 => '5.0', v2 => '8.0' },
  set_records     => { v1 => '5.0', v2 => '8.0' },
);

my $CHECK = 'SimpleDNSPlus::Arguments';

my %IS_RECORDS_OPTION = (version => 1);
my %IS_RECORD_FIELD   = map { $_ => 1 } qw(Name Type TTL Data Comment);
my %IS_REMOVAL_FIELD  = map { $_ => 1 } qw(Remove Name Type Data);

# The fields of a record as SimpleDNSPlus::Record names them, and as they are named here.
# 'records' is all of them, which is what a zone without an SOA record is refused for.
my %GIVEN_AS = (
  name    => 'Name',
  type    => 'Type',
  ttl     => 'TTL',
  data    => 'Data',
  comment => 'Comment',
  records => 'records',
);

# A server stores the versions that a zone has had from 6.0 on.
my $FIRST_WITH_VERSIONS = '6.0';

# 5.0 does not keep the comment that comes with a record in a command: it writes one of
# its own, which says when the record was added.
my $FIRST_WITH_COMMENTS_IN_COMMANDS = '5.2';

# A record of a type that the server does not know, written as RFC 3597 has it, is kept by
# every version in a zone file, and none reads the data of one in a change to a record.
my $GENERIC_TYPE      = qr/\ATYPE\d+\z/;
my $NEEDS_A_ZONE_FILE = 'a zone file, which set_records and set_zone_file send';

# What stands in for the type and the data that a removal does not name, while the rest of
# it is checked as the fields of a record are.
my %ANY_RECORD = (type => 'A', data => q{-});

sub records {
  my ($self, $name, %options) = @_;
  my $zone = $CHECK->zone_name($name);
  $CHECK->refuse_unknown(\%options, \%IS_RECORDS_OPTION);
  my $version = $options{version};
  $version = $CHECK->number(version => $version, 'the serial number of a stored version')
    if defined $version;
  return $self->_perform('records', $zone, $version);
}

sub add_record {
  my ($self, $name, @fields) = @_;
  my $zone   = $CHECK->zone_name($name);
  my $record = _record_of($zone, _fields_of(@fields));
  return $self->_perform('add_record', $zone, $self->_addition_of('add_record', $record));
}

sub remove_records {
  my ($self, $name, @fields) = @_;
  my $zone = $CHECK->zone_name($name);
  return $self->_perform('remove_records', $zone,
    $self->_removal_of('remove_records', $zone, _fields_of(@fields)));
}

sub replace_records {
  my ($self, $name, @fields) = @_;
  my $zone   = $CHECK->zone_name($name);
  my $record = _record_of($zone, _fields_of(@fields));
  return $self->_perform('replace_records', $zone, $self->_addition_of('replace_records', $record));
}

sub change_records {
  my ($self, $name, @changes) = @_;
  my $zone = $CHECK->zone_name($name);
  $CHECK->refuse('changes', 'Which changes? None was given') if !@changes;
  return $self->_perform('change_records', $zone, map { $self->_change_of($zone, $_) } @changes);
}

sub set_records {
  my ($self, $name, @records) = @_;
  my $zone = $CHECK->zone_name($name);
  $CHECK->refuse('records', 'Which records? None was given') if !@records;
  my @given = map { _record_of($zone, _fields_in($_)) } @records;

  # Every record of a zone is its zone file, which is how both APIs are sent them: a zone
  # is given the same records in the same way whichever API it is reached through.
  my ($text) = _as_given(
    sub {
      my $file = SimpleDNSPlus::ZoneFile->new(zone => $zone, records => \@given);
      $self->_check_records('set_records', @given);
      return $file->as_string;
    }
  );
  return $self->_perform('set_records', $zone, $text);
}

# The fields of one record or of one removal, given as a list of names and values.
sub _fields_of {
  my (@fields) = @_;
  $CHECK->refuse('record', 'A record is given as names and their values, such as Name and Type')
    if !@fields || @fields % 2;
  return _plain_fields({@fields});
}

# The same, given as a reference to a hash.
sub _fields_in {
  my ($fields) = @_;
  $CHECK->refuse('record',
    'Each record is given as a reference to a hash, with Name, Type and Data')
    if ref $fields ne 'HASH';
  return _plain_fields($fields);
}

# A reference would be sent as the text that Perl makes of it. Remove is only true or
# false, and so can be what JSON has for those.
sub _plain_fields {
  my ($fields)    = @_;
  my ($reference) = grep { $_ ne 'Remove' && ref $fields->{$_} } sort keys %{$fields};
  $CHECK->refuse($reference, "'$reference' is a text or a number, and not a reference")
    if defined $reference;
  return $fields;
}

# A record is checked as SimpleDNSPlus::Record names its fields, in small letters, and the
# refusal names the field as it is given here. Any other failure is passed on as it is.
sub _as_given {
  my ($check) = @_;
  my @checked;
  return @checked if eval { @checked = $check->(); 1 };
  my $error = $@;
  $CHECK->refuse($GIVEN_AS{ $error->argument }, $error->message)
    if ref $error eq 'SimpleDNSPlus::Error::Invalid';
  die $error;    ## no critic (ErrorHandling::RequireCarping)
}

sub _record_of {
  my ($zone, $fields) = @_;
  $CHECK->refuse_unknown($fields, \%IS_RECORD_FIELD);
  my ($record) = _as_given(
    sub {
      return SimpleDNSPlus::Record->new(
        name    => $fields->{Name},
        type    => $fields->{Type},
        ttl     => $fields->{TTL},
        data    => $fields->{Data},
        comment => $fields->{Comment},
      );
    }
  );
  _refuse_outside($zone, $record->name);
  return $record;
}

# Both APIs want the whole name of a record, and each answers one that is not in the zone
# in its own way: the API v. 1 takes a name with no dot at its end as the beginning of one
# and makes "www.example.com.example.com" of it.
sub _refuse_outside {
  my ($zone, $name) = @_;
  $CHECK->refuse('Name',
    "'$name' is not a name of the zone '$zone': a record is named in full, as in 'www.$zone'")
    if lc $name ne lc $zone && $name !~ /[.]\Q$zone\E\z/i;
  return;
}

# What says which records to remove: every one of a name, every one of a name and type, or
# the one with a name, a type and data.
sub _removal_of {
  my ($self, $operation, $zone, $fields) = @_;
  $CHECK->refuse_unknown($fields, \%IS_REMOVAL_FIELD);
  my %named = map { lc $_ => $fields->{$_} } grep { defined $fields->{$_} } qw(Name Type Data);
  $CHECK->refuse('Type', 'Records are removed by their data only with their type as well')
    if defined $named{data} && !defined $named{type};
  my ($record) = _as_given(sub { return SimpleDNSPlus::Record->new(%ANY_RECORD, %named) });
  _refuse_outside($zone, $record->name);
  _refuse_to_remove_soa($zone, $record->name, defined $named{type} ? $record->type : undef);
  $self->_refuse_generic_data($operation, $record) if defined $named{data};

  my %removal = (Remove => JSON::PP::true, Name => _text($record->name));
  $removal{Type} = $record->type        if defined $named{type};
  $removal{Data} = _text($record->data) if defined $named{data};
  return \%removal;
}

# A zone is never left without its SOA record, which is replaced and not removed. Every
# record of the name of the zone would take it too.
sub _refuse_to_remove_soa {
  my ($zone, $name, $type) = @_;
  $CHECK->refuse('Type',
    'The SOA record of a zone is not removed: replace_records gives the zone another')
    if ($type // q{}) eq 'SOA';
  $CHECK->refuse('Type',
    "The records of the name of the zone are removed by their type: '$name' has its SOA record")
    if !defined $type && lc $name eq lc $zone;
  return;
}

sub _change_of {
  my ($self, $zone, $change) = @_;
  my $fields = _fields_in($change);
  return $self->_removal_of('change_records', $zone, $fields) if $fields->{Remove};
  my %added = %{$fields};
  delete $added{Remove};
  return $self->_addition_of('change_records', _record_of($zone, \%added));
}

# A record that is to be added, once it is known that the server keeps all of it.
sub _addition_of {
  my ($self, $operation, $record) = @_;
  _as_given(sub { return $self->_check_records($operation, $record) });
  $self->_refuse_generic_data($operation, $record);
  $self->_refuse_unsupported($operation, 'a comment',
    "Simple DNS Plus $FIRST_WITH_COMMENTS_IN_COMMANDS")
    if defined $record->comment && !$self->_server_has($FIRST_WITH_COMMENTS_IN_COMMANDS);
  return _addition($record);
}

sub _refuse_generic_data {
  my ($self, $operation, $record) = @_;
  my $type = $record->type;
  $self->_refuse_unsupported($operation, "the data of a $type record", $NEEDS_A_ZONE_FILE)
    if $type =~ $GENERIC_TYPE;
  return;
}

# A record as the API v. 2 takes and gives one, which is how each API is told what to add
# and how the records that are read through the other are returned.
sub _addition {
  my ($record) = @_;
  my %addition =
    (Name => _text($record->name), Type => $record->type, Data => _text($record->data));
  $addition{TTL}     = $record->ttl            if defined $record->ttl;
  $addition{Comment} = _text($record->comment) if defined $record->comment;
  return \%addition;
}

# What was given as a number would go as one in JSON, where the name, the data and the
# comment of a record are texts.
sub _text {
  my ($value) = @_;
  return q{} . $value;
}

#
# Through the API v. 1
#

# This API has no list of records: the zone file is read, which gives them in the same
# terms. A record that is read from a zone file always has a TTL.
sub _v1_records {
  my ($self, $zone, $version) = @_;
  $self->_refuse_unsupported('records', 'version', "Simple DNS Plus $FIRST_WITH_VERSIONS")
    if defined $version && !$self->_server_has($FIRST_WITH_VERSIONS);
  my $command = defined $version ? 'getzoneversion' : 'getzone';
  my $text    = $self->_v1->ask($command, zone => $zone, serial => $version)->text;
  my @described =
    map { _addition($_) } SimpleDNSPlus::ZoneFile->parse(zone => $zone, text => $text)->records;
  return @described;
}

# One command for each change, in the order they were given: what one of them fails at
# leaves the ones before it done.
sub _v1_change_records {
  my ($self, $zone, @changes) = @_;
  for my $change (@changes) {
    if ($change->{Remove}) { $self->_v1_remove($zone, $change) }
    else                   { $self->_v1->change('addrecord', _v1_record($zone, $change)) }
  }
  return;
}

sub _v1_add_record {
  my ($self, $zone, $record) = @_;
  return $self->_v1_change_records($zone, $record);
}

sub _v1_remove_records {
  my ($self, $zone, $removal) = @_;
  return $self->_v1_change_records($zone, $removal);
}

sub _v1_set_records {
  my ($self, $zone, $text) = @_;
  return $self->_v1_set_zone_file($zone, $text);
}

sub _v1_replace_records {
  my ($self, $zone, $record) = @_;
  $self->_v1->change('updaterecord', _v1_record($zone, $record));
  return;
}

# The command that removes records wants their type, so the types that a name has are
# read from the zone first when none was given.
sub _v1_remove {
  my ($self, $zone, $removal) = @_;
  my @types =
    defined $removal->{Type} ? $removal->{Type} : $self->_v1_types_of($zone, $removal->{Name});
  for my $type (@types) {
    $self->_v1->change('removerecord', _v1_record($zone, { %{$removal}, Type => $type }));
  }
  return;
}

sub _v1_types_of {
  my ($self, $zone, $name) = @_;
  my %is_there =
    map { $_->{Type} => 1 } grep { lc $_->{Name} eq lc $name } $self->_v1_records($zone);
  my @types = sort keys %is_there;
  return @types;
}

# A name with a dot at its end is the whole name for this API, and one without is taken
# as the beginning of a name of the zone. What a record or a removal does not have is not
# sent.
sub _v1_record {
  my ($zone, $record) = @_;
  return (
    zone    => $zone,
    name    => "$record->{Name}.",
    type    => $record->{Type},
    data    => $record->{Data},
    ttl     => $record->{TTL},
    comment => $record->{Comment},
  );
}

#
# Through the API v. 2
#

sub _records_path {
  my ($zone) = @_;
  return ['zones', $zone, 'records'];
}

sub _v2_records {
  my ($self, $zone, $version) = @_;
  return $self->_v2->list(_records_path($zone), version => $version);
}

# One request for all the changes, which the server makes together or not at all.
sub _v2_change_records {
  my ($self, $zone, @changes) = @_;
  $self->_v2->request(PATCH => _records_path($zone), json => \@changes);
  return;
}

sub _v2_add_record {
  my ($self, $zone, $record) = @_;
  return $self->_v2_change_records($zone, $record);
}

sub _v2_remove_records {
  my ($self, $zone, $removal) = @_;
  return $self->_v2_change_records($zone, $removal);
}

sub _v2_set_records {
  my ($self, $zone, $text) = @_;
  return $self->_v2_set_zone_file($zone, $text);
}

# This API has no request that replaces: the records of the name and type are removed and
# the new one is added, in one request.
sub _v2_replace_records {
  my ($self, $zone, $record) = @_;
  my %those = (Remove => JSON::PP::true, Name => $record->{Name}, Type => $record->{Type});
  return $self->_v2_change_records($zone, \%those, $record);
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::Records - The records of a zone, one by one

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  for my $record ($dns->records('example.com')) {
    say "$record->{Name} $record->{TTL} $record->{Type} $record->{Data}";
  }

  $dns->add_record('example.com', Name => 'www.example.com', Type => 'A', Data => '192.0.2.1');
  $dns->add_record(
    'example.com',
    Name    => 'example.com',
    Type    => 'MX',
    Data    => '10 mail.example.com.',
    TTL     => 300,
    Comment => 'Moved in March',
  );

  # The one address that www is to have from now on, whatever it had
  $dns->replace_records('example.com', Name => 'www.example.com', Type => 'A', Data => '192.0.2.2');

  $dns->remove_records('example.com', Name => 'old.example.com');
  $dns->remove_records('example.com', Name => 'example.com', Type => 'TXT');
  $dns->remove_records('example.com', Name => 'www.example.com', Type => 'A', Data => '192.0.2.1');

  # Several changes in one call
  $dns->change_records(
    'example.com',
    { Name   => 'new.example.com', Type => 'A', Data => '192.0.2.3' },
    { Remove => 1, Name => 'old.example.com', Type => 'A' },
  );

=head1 DESCRIPTION

The methods of L<SimpleDNSPlus> that deal with the records of a zone: listing them,
adding, replacing and removing some, and setting them all. They are part of that class:
this is not a class to make objects of, and its methods are called on a L<SimpleDNSPlus>
object, as above.

What L<SimpleDNSPlus/OPERATIONS> says of every operation applies to these. All of them
are on every version of the server, from 5.0 on, and through both of its APIs.

A record is described as the API v. 2 of the server describes one, whichever API the
server is reached through:

=over

=item C<Name>

The whole name of the record, as in C<www.example.com>, and the name of the zone for a
record of the zone itself. A dot at its end is allowed and changes nothing. A name that is
not whole, such as C<www>, is refused and not completed: see L</WHAT THE MODULE REFUSES>.

=item C<Type>

The type of the record, such as C<A> or C<MX>, in capitals or not. Which types a version of
the server keeps is in L<SimpleDNSPlus::RecordTypes>.

=item C<Data>

What the record says, written as it is on one line of a zone file: C<192.0.2.1> for an
C<A> record, C<10 mail.example.com.> for an C<MX> record, C<"v=spf1 -all"> for a C<TXT>
record. A domain name in it has a dot at its end; one that has none is completed with the
name of the zone by the server, as it would be in a zone file.

=item C<TTL>

The seconds that the record may be kept by those who ask for it. It can be left out of a
record that is given: see L</THE TTL OF A RECORD>.

=item C<Comment>

A note that the server keeps with the record, and that is no part of what it answers to a
DNS query. Only a record that has one has a C<Comment>.

=back

The operations that change something return nothing. What a server answers when it does
not make a change is passed on as it is: see L</ERRORS>.

=head1 OPERATIONS

=head2 records

  my @records = $dns->records('example.com');
  my @records = $dns->records('example.com', version => 2026010101);

The records of a zone, each as a hash reference:

  {
    Name    => 'www.example.com',
    Type    => 'A',
    TTL     => 3600,
    Data    => '192.0.2.1',
    Comment => 'The web server',
  }

Every record has its C<TTL>, and a C<Comment> when there is one. The names are whole and
have no dot at their end. The SOA record of the zone is among them, with its data on one
line. The order is the one of the server, which is not the same on every version.

The API v. 1 has no list of records: there the zone file is read and its records are
returned in the same terms, so the result is the same through either API.

A suspended zone gives its records as any other.

With C<version>, the records are the ones of a version of the zone that the server has
stored, named by its serial number:
L<SimpleDNSPlus::Operations::ZoneVersions/zone_versions> lists them. Simple DNS Plus stores
versions from 6.0 on: before that it is a L<SimpleDNSPlus::Error::Unsupported>. A version
the server does not have is its own error 404, as a L<SimpleDNSPlus::Error::HTTP>, like a
zone it does not have.

=head2 add_record

  $dns->add_record('example.com', Name => 'www.example.com', Type => 'A', Data => '192.0.2.1');
  $dns->add_record($zone, Name => $name, Type => $type, Data => $data, TTL => 300);
  $dns->add_record($zone, Name => $name, Type => $type, Data => $data, Comment => $note);

Adds one record to a zone. C<Name>, C<Type> and C<Data> are required. The records that the
name has already stay, so this is how a name is given a second address.

A record that is there already, with the same name, type and data, is a failure of the
server and not a success.

=head2 replace_records

  $dns->replace_records('example.com', Name => 'www.example.com', Type => 'A', Data => '192.0.2.2');

Takes the same as L</add_record>, and leaves the record that is given as the only one of
its name and type: the others of that name and type are removed, however many there are,
and the records of other types that the name has are left alone. Where there is none, the
record is added. The new record has the TTL and the comment that it is given, and not the
ones of the records it replaces: see L</THE TTL OF A RECORD> for what it gets with no
C<TTL>.

This is also how a zone is given another SOA record, which is never removed. A server may
put a serial number of its own in it when the one that is given is not higher than the one
the zone has.

=head2 remove_records

  $dns->remove_records('example.com', Name => 'old.example.com');
  $dns->remove_records('example.com', Name => 'example.com', Type => 'TXT');
  $dns->remove_records('example.com', Name => 'www.example.com', Type => 'A', Data => '192.0.2.1');

Removes the records of a zone that have what is given: every record of a name, every
record of a name and type, or the one with a name, a type and data. C<Data> is only taken
with C<Type>.

The server reads the data as it does that of a record to add, so a record is found by what
its data means and not by how it is written: C<2001:DB8:0:0:0:0:0:1> removes the record
that L</records> lists as C<2001:db8::1>.

Removing what is not there is no failure, on any version.

The command of the API v. 1 that removes records wants their type. For every record of a
name, the module reads the zone, finds the types that the name has, and sends one command
for each.

=head2 change_records

  $dns->change_records(
    'example.com',
    { Name   => 'new.example.com', Type => 'A', Data => '192.0.2.3', TTL => 300 },
    { Remove => 1, Name => 'old.example.com' },
    { Remove => 1, Name => 'www.example.com', Type => 'A', Data => '192.0.2.1' },
  );

Makes several changes to the records of a zone. Each change is a hash reference: one with a
true C<Remove> says what to remove, as L</remove_records> takes it, and any other is a
record to add, as L</add_record> takes it. They are made in the order they are given.

All of them are checked before the first is sent, so nothing is changed when the module
refuses one. What happens when the B<server> refuses one depends on the API:

=over

=item *

The API v. 2 takes them all in one request, and makes all of them or none.

=item *

The API v. 1 has one command for each, and they are sent one after the other. When the
server refuses one, the changes before it are done, the ones after it are not sent, and
the method dies with that refusal. With these three changes, where the second cannot be
made,

  $dns->change_records(
    'example.com',
    { Name => 'one.example.com',   Type => 'A', Data => '192.0.2.1' },
    { Name => 'two.example.com',   Type => 'A', Data => 'not an address' },
    { Name => 'three.example.com', Type => 'A', Data => '192.0.2.3' },
  );

a zone that is reached through the API v. 1 is left with the record of C<one>, and one that
is reached through the API v. 2 with none of the three.

=back

L<SimpleDNSPlus/api> tells which of the two a client uses. L</set_records> changes a zone
in one step through either.

=head2 set_records

  my $soa = 'ns1.example.com. hostmaster.example.com. 2026010101 7200 900 1209600 3600';
  $dns->set_records(
    'example.com',
    { Name => 'example.com',     Type => 'SOA', Data => $soa },
    { Name => 'example.com',     Type => 'NS',  Data => 'ns1.example.com.' },
    { Name => 'ns1.example.com', Type => 'A',   Data => '192.0.2.53' },
    { Name => 'www.example.com', Type => 'A',   Data => '192.0.2.1', TTL => 300 },
  );

  # Every record of a zone but the ones of a name
  my @kept = grep { $_->{Name} ne 'old.example.com' } $dns->records('example.com');
  $dns->set_records('example.com', @kept);

Gives a zone the records that are given and no other: the ones it has are replaced, all at
once. Each record is a hash reference, as L</records> returns them, and one of them is the
SOA record of the zone.

The records are sent as a zone file, through either API, in the way of
L<SimpleDNSPlus::Operations::ZoneFiles/set_zone_file>, and what is said there applies: a
zone that is not there is made, the settings of one that is there are left as they are, and
a secondary zone is refused. A record with no C<TTL> takes the one of the SOA record, and
the last number of that record when it has none either.

=head1 THE TTL OF A RECORD

A record that is added with no C<TTL> is given one by the server, and not the same by every
version. Through the API v. 1, 5.0 to 8.0 gave such a record the TTL that the zone file of
the zone begins with, its C<$TTL>. Through the API v. 2, 8.0 and 9.1 gave it the
C<DefaultTTL> of the settings of the zone, which was 10800 seconds for a zone made of a zone
file, whatever the C<$TTL> of that file. Give a C<TTL> where it matters.

The records of one name and type are meant to have the same TTL, and a server answers a DNS
query with one TTL for all of them whatever each was given: 5.0 to 8.0 were seen to answer
with the lowest, and 9.1 with the one of the first record. The zone file that 6.0 and later
write has only one TTL for them, so L</records> through the API v. 1, which reads that
file, can return another TTL than the one a record was added with. Through the API v. 2, it
returns what each record was given.

So give the records of a name and type the same TTL, which is what the DNS expects.

=head1 WHAT THE MODULE REFUSES

These are refused before anything is sent, with a L<SimpleDNSPlus::Error::Invalid> whose
C<argument> is the name of the field at fault, as it was given: C<Name>, C<Type>, C<TTL>,
C<Data> or C<Comment>.

=over

=item *

A name that is not a name of the zone. The two APIs do not read a name in the same way:
the API v. 1 takes one with no dot at its end as the beginning of a name, and would make
C<www.example.com.example.com> of C<www.example.com>. The module takes whole names only,
and sends each API what it reads as that name.

=item *

A name or data with characters outside ASCII, which no version keeps as they are. An
international name is given in its C<xn--> form.

=item *

Removing the SOA record of a zone, and removing every record of the name of the zone, which
would take the SOA record too: the records of that name are removed by their type.

=item *

Removing records by their C<Data> without their C<Type>.

=item *

A field that a record does not have, a value that is a reference, a TTL that is not a
whole number of seconds, and a line break in any value.

=back

These are refused with a L<SimpleDNSPlus::Error::Unsupported>, because the server would
take them and not keep what was sent:

=over

=item *

A record of a type that the version of the server does not keep, as
L<SimpleDNSPlus::RecordTypes> has them.

=item *

A comment for a record that is added to or replaced on a 5.0, which writes a comment of its
own on such a record, with the date, and drops the one it is sent. L</set_records> keeps
the comments on that version too.

=item *

A comment with characters outside ASCII on a server before 6.0.

=item *

The data of a record of a type that the server has no name for, written as RFC 3597 has it
(C<TYPE65534> with C<\# 4 0A000001>), in anything but L</set_records>. Every version keeps
such a record in a zone file, and none reads its data in a change to one record. It can be
removed by its name and type.

=back

=head1 ERRORS

A L<SimpleDNSPlus::Error::Invalid> or a L<SimpleDNSPlus::Error::Unsupported> for what the
module refuses, as above.

What the server refuses is a L<SimpleDNSPlus::Error::HTTP> with its status and its words,
which are not the same through the two APIs. A record that is there already, and data that
is not the data of a record of its type, are a 406 through the API v. 1 and a 400 through
the API v. 2. A zone that is not there is a 404 when its records are read, through both,
and when they are changed a 406 through the API v. 1 and a 404 through the API v. 2.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

L<SimpleDNSPlus::Operations::ZoneFiles>, for a zone as a whole, and L<SimpleDNSPlus::Record>
and L<SimpleDNSPlus::ZoneFile>, for records and zone files as objects.

=cut
