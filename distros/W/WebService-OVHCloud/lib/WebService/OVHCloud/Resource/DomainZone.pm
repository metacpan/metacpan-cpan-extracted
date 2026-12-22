package WebService::OVHCloud::Resource::DomainZone;
$WebService::OVHCloud::Resource::DomainZone::VERSION = '0.001';
use v5.38;
use Object::Pad;

# ABSTRACT: /domain/zone endpoints (DNS zones hosted at OVH)
# VERSION

class WebService::OVHCloud::Resource::DomainZone 0.001;

field $t :param;

method list         { $t->request(GET => '/domain/zone') }
method get ($z)     { $t->request(GET => "/domain/zone/$z") }
method export ($z)  { $t->request(GET => "/domain/zone/$z/export") }   # BIND text
method refresh ($z) { $t->request(POST => "/domain/zone/$z/refresh") }

method import_zone ($z, $bind_text) {
    $t->request(POST => "/domain/zone/$z/import", json => { zoneFile => $bind_text });
}

# Filters: fieldType => 'MX', subDomain => 'www'
method record_ids ($z, %filter) {
    $t->request(GET => "/domain/zone/$z/record", (%filter ? (query => \%filter) : ()));
}
method record ($z, $id) { $t->request(GET => "/domain/zone/$z/record/$id") }

method records ($z, %filter) {
    [ map { $self->record($z, $_) } @{ $self->record_ids($z, %filter) } ];
}

# { fieldType => 'A', subDomain => 'www', target => '1.2.3.4', ttl => 3600 }
method create_record ($z, $rec)       { $t->request(POST   => "/domain/zone/$z/record", json => $rec) }
method update_record ($z, $id, $rec)  { $t->request(PUT    => "/domain/zone/$z/record/$id", json => $rec) }
method delete_record ($z, $id)        { $t->request(DELETE => "/domain/zone/$z/record/$id") }

1;

__END__

=head1 NAME

WebService::OVHCloud::Resource::DomainZone - /domain/zone endpoints (DNS zones hosted at OVH)

=head1 SYNOPSIS

  my $bind = $ovh->zone->export('example.com');
  my $mx   = $ovh->zone->records('example.com', fieldType => 'MX');

  $ovh->zone->create_record('example.com',
      { fieldType => 'A', subDomain => 'www', target => '192.0.2.1', ttl => 3600 });
  $ovh->zone->refresh('example.com');

Changes to records only go live after L</refresh>.

=head1 METHODS

=head2 list

Arrayref of zone names.

=head2 get

  my $info = $ovh->zone->get($zone);

=head2 export

The zone as BIND text.

=head2 import_zone

  $ovh->zone->import_zone($zone, $bind_text);

Imports a zone from BIND text. Returns the OVH task.

=head2 refresh

Applies the pending changes of a zone.

=head2 record_ids

  my $ids = $ovh->zone->record_ids($zone, fieldType => 'MX', subDomain => 'www');

Arrayref of record ids. The filters are optional.

=head2 record

  my $record = $ovh->zone->record($zone, $id);

=head2 records

Same arguments as L</record_ids>, but returns the full records. Makes one
request per record.

=head2 create_record

  my $record = $ovh->zone->create_record($zone, \%record);

=head2 update_record

  $ovh->zone->update_record($zone, $id, \%changes);

=head2 delete_record

  $ovh->zone->delete_record($zone, $id);

=head1 AUTHOR

SeHarrys <listas@nurmol.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by SeHarrys.

This is free software, licensed under The Artistic License 2.0 (GPL Compatible).

=cut
