package Typesense::Client::CurationSets;
$Typesense::Client::CurationSets::VERSION = '0.002';
use v5.38;
use warnings;
use Object::Pad;

## Curation sets: Typesense v30 and later. They replace the per-collection
## /collections/{c}/overrides endpoints, which v30 removed.

class Typesense::Client::CurationSets :strict(params) {
    field $client :param;

    method list { $client->request(GET => '/curation_sets') }

    method get ($name) { $client->request(GET => $client->_path(curation_sets => $name)) }

    ## $body: { items => [ {...}, ... ] }. Replaces the whole set.
    method put ($name, $body) {
        $client->request(PUT => $client->_path(curation_sets => $name), json => $body);
    }

    method delete ($name) {
        $client->request(DELETE => $client->_path(curation_sets => $name), ok_404 => 1);
    }

    method list_items ($name) {
        $client->request(GET => $client->_path(curation_sets => $name, 'items'));
    }

    method get_item ($name, $id) {
        $client->request(GET => $client->_path(curation_sets => $name, items => $id));
    }

    method put_item ($name, $id, $body) {
        $client->request(PUT => $client->_path(curation_sets => $name, items => $id), json => $body);
    }

    method delete_item ($name, $id) {
        $client->request(DELETE => $client->_path(curation_sets => $name, items => $id), ok_404 => 1);
    }

    ## Non-blocking counterparts.
    method list_p { $client->request_p(GET => '/curation_sets') }

    method get_p ($name) { $client->request_p(GET => $client->_path(curation_sets => $name)) }

    method put_p ($name, $body) {
        $client->request_p(PUT => $client->_path(curation_sets => $name), json => $body);
    }

    method delete_p ($name) {
        $client->request_p(DELETE => $client->_path(curation_sets => $name), ok_404 => 1);
    }

    method list_items_p ($name) {
        $client->request_p(GET => $client->_path(curation_sets => $name, 'items'));
    }

    method get_item_p ($name, $id) {
        $client->request_p(GET => $client->_path(curation_sets => $name, items => $id));
    }

    method put_item_p ($name, $id, $body) {
        $client->request_p(PUT => $client->_path(curation_sets => $name, items => $id), json => $body);
    }

    method delete_item_p ($name, $id) {
        $client->request_p(DELETE => $client->_path(curation_sets => $name, items => $id), ok_404 => 1);
    }
}

1;

__END__

=head1 NAME

Typesense::Client::CurationSets - Curation sets (Typesense v30+)

=head1 SYNOPSIS

    my $sets = $ts->curation_sets;

    $sets->put('promos', { items => [
        { id   => 'pin-mixer',
          rule => { query => 'mixer', match => 'exact' },
          includes => [ { id => '422', position => 1 } ] },
    ] });

    ## link the set to a collection
    $ts->collections->update('products', { curation_sets => [ 'promos' ] });

=head1 DESCRIPTION

A curation set is a named list of curation rules (pinned, hidden or filtered results for given queries) that collections link in their schema (C<curation_sets>). In v30 a rule with C<match> must also carry C<query>, and the search parameter C<override_tags> is now C<curation_tags>.

Typesense v30 removed the per-collection C</collections/{c}/overrides>
endpoints; on a v30 server L<Typesense::Client::Overrides> fails with an error that points
here. Upgrading migrates the old overrides into one set per collection, named
C<{collection}_curations_index> - provided a snapshot was taken first: see
L<Typesense::Client/UPGRADING TO TYPESENSE V30>.

API keys need the new actions (C<curation_sets:*>); keys scoped to C<overrides:*>
are refused on these endpoints.

=head1 METHODS

Each method has a C<_p> counterpart that returns a L<Mojo::Promise>.

=head2 list

C<GET /curation_sets>. Returns an array reference of sets.

=head2 get

C<GET /curation_sets/{name}>.

=head2 put

C<PUT /curation_sets/{name}>. Creates or replaces the whole set; the body is
C<< { items => [...] } >>, passed through unchanged.

=head2 delete

C<DELETE /curation_sets/{name}>. A set that does not exist returns
C<< { not_found => 1 } >>; see L<Typesense::Client/DELETING WHAT IS NOT THERE>.

=head2 list_items, get_item, put_item, delete_item

C</curation_sets/{name}/items> and C</curation_sets/{name}/items/{id}>: one item at a
time. C<delete_item> on an absent item returns C<< { not_found => 1 } >>.

=head1 SEE ALSO

L<Typesense::Client>, L<https://typesense.org/docs/30.0/api/curation.html>

=head1 AUTHOR

SeHarrys

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by SeHarrys.

This is free software; you can redistribute it and/or modify it under the terms
of the Artistic License 2.0.

=cut
