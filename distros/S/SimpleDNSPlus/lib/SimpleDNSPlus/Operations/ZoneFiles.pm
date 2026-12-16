package SimpleDNSPlus::Operations::ZoneFiles;

use 5.014;
use strict;
use warnings;

use Scalar::Util qw(blessed);

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Error::Parse;
use SimpleDNSPlus::Operations;
use SimpleDNSPlus::XML;
use SimpleDNSPlus::ZoneFile;

our $VERSION = '4.01';

SimpleDNSPlus::Operations->declare(
  set_zone_file => { v1 => '5.0', v2 => '8.0' },
  zone_file     => { v1 => '5.0', v2 => '8.0' },
);

my $CHECK = 'SimpleDNSPlus::Arguments';

# The version that brought the status of one zone, and suspending with it.
my $FIRST_WITH_ZONE_STATUS = '5.1';

my $FIRST_WITH_VERSIONS = '6.0';
my $NEEDS_VERSIONS      = "Simple DNS Plus $FIRST_WITH_VERSIONS";

my %IS_ZONE_FILE_OPTION = (version => 1);

sub zone_file {
  my ($self, $name, %options) = @_;
  my $zone = $CHECK->zone_name($name);
  $CHECK->refuse_unknown(\%options, \%IS_ZONE_FILE_OPTION);
  my $version = $options{version};
  $version = $CHECK->number(version => $version, 'the serial number of a stored version')
    if defined $version;

  my $text = $self->_perform('zone_file', $zone, $version);
  return SimpleDNSPlus::ZoneFile->parse(zone => $zone, text => $text);
}

sub set_zone_file {
  my ($self, $name, $file) = @_;
  my $zone      = $CHECK->zone_name($name);
  my $zone_file = _zone_file_for($zone, $file);

  # What is sent is the one layout every version was seen to take, whatever the layout of
  # the text that was given: a server drops the lines it does not understand and says
  # nothing of it.
  my $text = $zone_file->as_string;
  $self->_check_records('set_zone_file', $zone_file->records);
  return $self->_perform('set_zone_file', $zone, $text);
}

# An empty zone file is never sent: it stops the whole service of an 8.0. See "Requests
# that stop the server" in docs/api-by-version.md.
sub _zone_file_for {
  my ($zone, $file) = @_;
  $CHECK->refuse('file', 'The zone file is required') if !defined $file;
  my $is_zone_file = blessed $file && $file->isa('SimpleDNSPlus::ZoneFile');
  $CHECK->refuse('file', 'A zone file is given as text or as a SimpleDNSPlus::ZoneFile')
    if ref $file && !$is_zone_file;

  my $zone_file =
    $is_zone_file ? $file : SimpleDNSPlus::ZoneFile->parse(zone => $zone, text => $file);
  $CHECK->refuse('file', q{The zone file is for '} . $zone_file->zone . "', not for '$zone'")
    if lc $zone_file->zone ne lc $zone;
  $CHECK->refuse('file', 'A zone file with no records is not sent') if !$zone_file->records;
  return $zone_file;
}

# The records of a secondary zone are the ones of its primary. Sent a zone file for one, v2
# refuses it, but v1 answers that all is well and makes the zone a primary one: both are
# asked what the zone is first, and neither is sent this.
sub _refuse_secondary {
  my ($zone) = @_;
  return $CHECK->refuse('zone',
    "The zone '$zone' is a secondary zone: its records come from its primary");
}

#
# Through the API v. 1
#

sub _v1_zone_file {
  my ($self, $zone, $version) = @_;
  return $self->_v1->ask('getzone', zone => $zone)->text if !defined $version;
  $self->_refuse_unsupported('zone_file', 'version', $NEEDS_VERSIONS)
    if !$self->_server_has($FIRST_WITH_VERSIONS);
  return $self->_v1->ask('getzoneversion', zone => $zone, serial => $version)->text;
}

# The command that takes a zone file is the one that makes a zone, so a zone that is not
# there is made, as the other API does. 5.2 resumes a suspended zone that is sent its
# records, where 5.1 and the versions from 6.0 on leave it suspended, so such a zone is
# suspended again.
sub _v1_set_zone_file {
  my ($self, $zone, $text) = @_;
  my %found = $self->_v1_zone_as_found($zone);
  _refuse_secondary($zone) if $found{is_secondary};
  $self->_v1->change('updatezone', zone => $zone, data => $text);
  $self->_v1->change('suspendzone', zone => $zone) if $found{is_suspended};
  return;
}

# What has to be known of a zone before its records are replaced. A zone that is not there
# is neither secondary nor suspended. 5.0 has no command that tells about one zone, and
# suspends none: there the names of the secondary zones are asked for.
sub _v1_zone_as_found {
  my ($self, $zone) = @_;
  if (!$self->_server_has($FIRST_WITH_ZONE_STATUS)) {
    my @secondary = split q{ }, $self->_v1->ask('zonelist', listtype => 'secondary')->text;
    return (is_secondary => scalar grep { lc $_ eq lc $zone } @secondary);
  }
  my $answer = $self->_v1->look_up('zonestatus', zone => $zone);
  return if !$answer;
  my $status = SimpleDNSPlus::XML->parse($answer->bytes);
  return (
    is_secondary => ($status->attribute('type')      // q{}) eq 'secondary',
    is_suspended => ($status->attribute('suspended') // 'false') eq 'true',
  );
}

#
# Through the API v. 2
#

sub _v2_zone_file {
  my ($self, $zone, $version) = @_;
  my $path = ['zones', $zone, 'masterfile'];
  return $self->_v2->request(GET => $path, query => [version => $version])->text;
}

# This request makes the zone when it is not there, and leaves the settings of one that is
# as they are.
sub _v2_set_zone_file {
  my ($self, $zone, $text) = @_;
  my $settings = $self->_v2->look_up(['zones', $zone]);

  # Nothing is sent to a zone that cannot be told from a secondary one.
  SimpleDNSPlus::Error::Parse->throw(
    message => "The answer to GET /v2/zones/$zone is not an object")
    if defined $settings && ref $settings ne 'HASH';
  _refuse_secondary($zone) if $settings && ($settings->{Type} // q{}) eq 'Secondary';
  $self->_v2->request(PUT => ['zones', $zone, 'masterfile'], text => $text);
  return;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::ZoneFiles - A zone as a zone file

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  # Read a zone
  my $zone_file = $dns->zone_file('example.com');
  for my $record ($zone_file->records) {
    say join q{ }, $record->name, $record->ttl, $record->type, $record->data;
  }
  print {$backup} $zone_file;    # the text, as the server gave it

  # Replace a zone, or make it
  $dns->set_zone_file('example.com', $text);
  $dns->set_zone_file('example.com', $zone_file);

  # A version the server has stored
  my $earlier = $dns->zone_file('example.com', version => 2026010101);

=head1 DESCRIPTION

The methods of L<SimpleDNSPlus> that deal with all the records of a zone at once, as a
zone file: the text form of a zone, in the master file format of RFC 1035. They are part of
that class: this is not a class to make objects of, and its methods are called on a
L<SimpleDNSPlus> object.

The name of a zone is given as to the methods of L<SimpleDNSPlus::Operations::Zones>.
L<SimpleDNSPlus::ZoneFile> is the class that reads and writes the text.

=head1 OPERATIONS

=head2 zone_file

  my $zone_file = $dns->zone_file($name);
  my $zone_file = $dns->zone_file($name, version => $serial);

The records of a zone, as a L<SimpleDNSPlus::ZoneFile>. Used as text, the object is the
zone file exactly as the server gave it; its C<records> are L<SimpleDNSPlus::Record>
objects with full names, in the terms of the HTTP API v. 2.

The layout of the text depends on the server. 6.0 and later write every zone in a layout of
their own. 5.0 to 5.3 give back the zone file they were sent, comments and all, until a
record of the zone is changed in some other way, and their own layout from then on.

A secondary zone that was never transferred has no records: its zone file is an object
with none, which is the empty text. A suspended zone is read like any other.

With C<version>, the zone file is the one of a version of the zone that the server has
stored, named by its serial number. Simple DNS Plus stores versions from 6.0 on: before
that it is a L<SimpleDNSPlus::Error::Unsupported>. A version the server does not have is
its own error 404, as a L<SimpleDNSPlus::Error::HTTP>, like a zone it does not have.

=head2 set_zone_file

  $dns->set_zone_file($name, $text);
  $dns->set_zone_file($name, $zone_file);

Replaces every record of a zone with the ones of a zone file, given as text or as a
L<SimpleDNSPlus::ZoneFile>. It returns nothing.

B<A zone that is not there is made>, as a primary zone in no group: this is what both APIs
do with a zone file for a zone they do not have, and it is the way to make a zone with its
records in one step. The settings of a zone that is there stay as they are, its group and
its being suspended included.

The zone file is read here and written again before it is sent, in the one layout that
every version from 5.0 to 9.1 was seen to take: what the server gets is what
L<SimpleDNSPlus::ZoneFile/as_string> gives. A server drops the lines of a zone file that it
does not understand and still answers that all went well, so nothing is sent that this
module did not understand first. Comments on lines of their own, which are not part of any
record, are not sent. A text that cannot be read is a L<SimpleDNSPlus::Error::Parse>, with
the number of the line.

These are refused before anything is sent, because of what a server does with them:

=over

=item *

A zone file with no records, and one for a zone of another name, with a
L<SimpleDNSPlus::Error::Invalid>. An empty zone file stops the whole service of Simple DNS
Plus 8.0. A zone file needs an SOA record.

=item *

A zone file for a secondary zone, with a L<SimpleDNSPlus::Error::Invalid>: its records come
from its primary.

=item *

A record of a type that the version of the server does not keep, with a
L<SimpleDNSPlus::Error::Unsupported>: the server would drop it and say nothing.
L<SimpleDNSPlus::RecordTypes> has the table. Every version keeps a record in the generic
form of RFC 3597 (C<TYPE65534 \# 4 0A000001>).

=item *

A record with characters outside ASCII in its name or in its data, with a
L<SimpleDNSPlus::Error::Invalid>. Every version stores a C<?> for each such character of
the data, and loses the record or its name when they are in the name. An international
name is sent in its C<xn--> form, and in a text the bytes of a character can be written as
C<\DDD>, their numbers in decimal, which every version keeps as written.

=item *

A comment with characters outside ASCII, on a server before 6.0, with a
L<SimpleDNSPlus::Error::Unsupported>: those versions store a C<?> there too. From 6.0 on a
comment keeps its text.

=back

To send a zone file as it is, without any of this, use L<SimpleDNSPlus/request>.

The serial number is the one of the SOA record of the zone file, when it is higher than the
one the zone has. When it is not, the server chooses another; which one depends on its
version.

On a server with only the HTTP API v. 1 this takes two requests, one to see what the zone
is and one to replace it, and a third for a zone that is suspended: 5.2 resumes a suspended
zone that is sent its records, so the zone is suspended again, and for the moment in
between it is not. Through the HTTP API v. 2 it takes two requests.

=head1 SEE ALSO

L<SimpleDNSPlus::ZoneFile>, L<SimpleDNSPlus::Record>, L<SimpleDNSPlus::RecordTypes>,
L<SimpleDNSPlus::Operations::Zones>.

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
