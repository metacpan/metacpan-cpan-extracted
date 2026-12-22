package WebService::OVHCloud::Resource::Domain;
$WebService::OVHCloud::Resource::Domain::VERSION = '0.001';
use v5.38;
use Object::Pad;

# ABSTRACT: /domain endpoints (registrar side)
# VERSION

class WebService::OVHCloud::Resource::Domain 0.001;

field $t :param;

method list                 { $t->request(GET => '/domain') }
method get ($d)             { $t->request(GET => "/domain/$d") }
method update ($d, $data)   { $t->request(PUT => "/domain/$d", json => $data) }

method name_server_ids ($d) { $t->request(GET => "/domain/$d/nameServer") }
method name_server ($d, $id){ $t->request(GET => "/domain/$d/nameServer/$id") }

method name_servers ($d) {
    [ map { $self->name_server($d, $_) } @{ $self->name_server_ids($d) } ];
}

# Replace all name servers: ('ns1.example.com', 'ns2.example.com')
method update_name_servers ($d, @hosts) {
    $t->request(POST => "/domain/$d/nameServers/update",
        json => { nameServers => [ map { { host => $_ } } @hosts ] });
}

# Switch to external DNS (needed before pointing at e.g. Cloudflare)
method set_name_server_type ($d, $type) { $self->update($d, { nameServerType => $type }) }

method auth_info ($d)        { $t->request(GET => "/domain/$d/authInfo") }
method lock ($d)             { $self->update($d, { transferLockStatus => 'locked' }) }
method unlock ($d)           { $self->update($d, { transferLockStatus => 'unlocked' }) }

1;

__END__

=head1 NAME

WebService::OVHCloud::Resource::Domain - /domain endpoints (registrar side)

=head1 SYNOPSIS

  my $ns = $ovh->domain->name_servers('example.com');
  $ovh->domain->set_name_server_type('example.com', 'external');
  $ovh->domain->update_name_servers('example.com', 'ada.ns.cloudflare.com', 'bob.ns.cloudflare.com');

=head1 METHODS

=head2 list

Arrayref of domain names.

=head2 get

  my $info = $ovh->domain->get($domain);

=head2 update

  $ovh->domain->update($domain, \%data);

=head2 name_server_ids

Arrayref of name server ids of a domain.

=head2 name_server

  my $ns = $ovh->domain->name_server($domain, $id);

=head2 name_servers

Arrayref with the details of every name server. Makes one request per server.

=head2 update_name_servers

  $ovh->domain->update_name_servers($domain, @hosts);

Replaces all the name servers. Returns the OVH task.

=head2 set_name_server_type

  $ovh->domain->set_name_server_type($domain, 'external');

=head2 auth_info

The transfer code of a domain. Treat it as a secret.

=head2 lock, unlock

Turn the transfer lock of a domain on or off.

=head1 AUTHOR

SeHarrys <listas@nurmol.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by SeHarrys.

This is free software, licensed under The Artistic License 2.0 (GPL Compatible).

=cut
