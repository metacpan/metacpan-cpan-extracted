package SimpleDNSPlus::Operations::ZoneVersions;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Operations;

our $VERSION = '4.00';

SimpleDNSPlus::Operations->declare(zone_versions => { v1 => '6.0', v2 => '8.0' });

my $CHECK = 'SimpleDNSPlus::Arguments';

sub zone_versions {
  my ($self, $name) = @_;
  return $self->_perform('zone_versions', $CHECK->zone_name($name));
}

# What this API says of each version, in the words of the API v. 2.
sub _v1_zone_versions {
  my ($self, $zone) = @_;
  my @versions =
    map { _v1_version($_) } $self->_v1->xml('zoneversions', zone => $zone)->children('version');
  return @versions;
}

sub _v1_version {
  my ($element) = @_;
  return {
    Serial      => 0 + $element->attribute('serial'),
    TimeUTC     => $element->attribute('timeutc'),
    Current     => $element->attribute('current') eq 'true' ? 1 : 0,
    Description => $element->attribute('description'),
  };
}

sub _v2_zone_versions {
  my ($self, $zone) = @_;
  return $self->_v2->list(['zones', $zone, 'versions']);
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::ZoneVersions - The stored versions of a zone

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  for my $version ($dns->zone_versions('example.com')) {
    say "$version->{Serial}  $version->{TimeUTC}  $version->{Description}";
  }

  # The zone as it was at one of them
  my @records   = $dns->records('example.com', version => 2026010101);
  my $zone_file = $dns->zone_file('example.com', version => 2026010101);

=head1 DESCRIPTION

The method of L<SimpleDNSPlus> that lists the versions of a zone that the server keeps. It
is part of that class: this is not a class to make objects of, and its method is called on
a L<SimpleDNSPlus> object, as above.

What L<SimpleDNSPlus/OPERATIONS> says of every operation applies to it.

From 6.0 on, Simple DNS Plus stores a zone as it was each time it is changed, and names each
of those versions by the serial number the zone had. On a server before 6.0,
L</zone_versions> dies with a L<SimpleDNSPlus::Error::Unsupported> and sends nothing.
L<SimpleDNSPlus/supports> tells beforehand.

A stored version is read as records, with
L<SimpleDNSPlus::Operations::Records/records>, or as a zone file, with
L<SimpleDNSPlus::Operations::ZoneFiles/zone_file>: both take C<< version => $serial >>. The
HTTP API has no request that takes a zone back to one of them. What was read can be sent
again, with L<SimpleDNSPlus::Operations::ZoneFiles/set_zone_file> or
L<SimpleDNSPlus::Operations::Records/set_records>, which is a change like any other and
leaves a new version.

=head1 OPERATIONS

=head2 zone_versions

  my @versions = $dns->zone_versions('example.com');

The versions of a zone that the server has stored, from the first to the last, each as a
hash reference:

  {
    Serial      => 2026010102,
    TimeUTC     => '2026-01-02T11:30:00',
    Current     => 1,
    Description => 'Zone updated through HTTP API (v. 2)',
  }

C<Serial> is the serial number of the zone in that version, which is what names it.
C<TimeUTC> is when it was stored. C<Current> is 1 for the version that the zone is at, and 0
for the others. C<Description> is what the server wrote about the change that made the
version, in its own words, which are not the same in every version of Simple DNS Plus.

A zone that was just made has one version. A suspended zone has its versions as any other.
A zone that is not there is a L<SimpleDNSPlus::Error::HTTP> with the status 404.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
