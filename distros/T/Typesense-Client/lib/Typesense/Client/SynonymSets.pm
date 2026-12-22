package Typesense::Client::SynonymSets;
$Typesense::Client::SynonymSets::VERSION = '0.002';
use v5.38;
use warnings;
use Object::Pad;

## Synonym sets: Typesense v30 and later. They replace the per-collection
## /collections/{c}/synonyms endpoints, which v30 removed.

class Typesense::Client::SynonymSets :strict(params) {
    field $client :param;

    method list { $client->request(GET => '/synonym_sets') }

    method get ($name) { $client->request(GET => $client->_path(synonym_sets => $name)) }

    ## $body: { items => [ {...}, ... ] }. Replaces the whole set.
    method put ($name, $body) {
        $client->request(PUT => $client->_path(synonym_sets => $name), json => $body);
    }

    method delete ($name) {
        $client->request(DELETE => $client->_path(synonym_sets => $name), ok_404 => 1);
    }

    method list_items ($name) {
        $client->request(GET => $client->_path(synonym_sets => $name, 'items'));
    }

    method get_item ($name, $id) {
        $client->request(GET => $client->_path(synonym_sets => $name, items => $id));
    }

    method put_item ($name, $id, $body) {
        $client->request(PUT => $client->_path(synonym_sets => $name, items => $id), json => $body);
    }

    method delete_item ($name, $id) {
        $client->request(DELETE => $client->_path(synonym_sets => $name, items => $id), ok_404 => 1);
    }

    ## Non-blocking counterparts.
    method list_p { $client->request_p(GET => '/synonym_sets') }

    method get_p ($name) { $client->request_p(GET => $client->_path(synonym_sets => $name)) }

    method put_p ($name, $body) {
        $client->request_p(PUT => $client->_path(synonym_sets => $name), json => $body);
    }

    method delete_p ($name) {
        $client->request_p(DELETE => $client->_path(synonym_sets => $name), ok_404 => 1);
    }

    method list_items_p ($name) {
        $client->request_p(GET => $client->_path(synonym_sets => $name, 'items'));
    }

    method get_item_p ($name, $id) {
        $client->request_p(GET => $client->_path(synonym_sets => $name, items => $id));
    }

    method put_item_p ($name, $id, $body) {
        $client->request_p(PUT => $client->_path(synonym_sets => $name, items => $id), json => $body);
    }

    method delete_item_p ($name, $id) {
        $client->request_p(DELETE => $client->_path(synonym_sets => $name, items => $id), ok_404 => 1);
    }
}

1;

__END__

=head1 NAME

Typesense::Client::SynonymSets - Synonym sets (Typesense v30+)

=head1 SYNOPSIS

    my $sets = $ts->synonym_sets;

    $sets->put('products-es', { items => [
        { id => 'speakers', synonyms => [ 'speaker', 'loudspeaker', 'pa' ] },
    ] });
    $sets->put_item('products-es', 'dj', { synonyms => [ 'dj', 'deejay' ] });

    ## link the set to a collection (or pass synonym_sets per search)
    $ts->collections->update('products', { synonym_sets => [ 'products-es' ] });

=head1 DESCRIPTION

A synonym set is a named list of synonym rules that one or more collections use, either linked in the collection schema (C<synonym_sets>) or named per search (the C<synonym_sets> search parameter).

Typesense v30 removed the per-collection C</collections/{c}/synonyms>
endpoints; on a v30 server L<Typesense::Client::Synonyms> fails with an error that points
here. Upgrading migrates the old synonyms into one set per collection, named
C<{collection}_synonyms_index> - provided a snapshot was taken first: see
L<Typesense::Client/UPGRADING TO TYPESENSE V30>.

API keys need the new actions (C<synonym_sets:*>); keys scoped to C<synonyms:*>
are refused on these endpoints.

=head1 METHODS

Each method has a C<_p> counterpart that returns a L<Mojo::Promise>.

=head2 list

C<GET /synonym_sets>. Returns an array reference of sets.

=head2 get

C<GET /synonym_sets/{name}>.

=head2 put

C<PUT /synonym_sets/{name}>. Creates or replaces the whole set; the body is
C<< { items => [...] } >>, passed through unchanged.

=head2 delete

C<DELETE /synonym_sets/{name}>. A set that does not exist returns
C<< { not_found => 1 } >>; see L<Typesense::Client/DELETING WHAT IS NOT THERE>.

=head2 list_items, get_item, put_item, delete_item

C</synonym_sets/{name}/items> and C</synonym_sets/{name}/items/{id}>: one item at a
time. C<delete_item> on an absent item returns C<< { not_found => 1 } >>.

=head1 SEE ALSO

L<Typesense::Client>, L<https://typesense.org/docs/30.0/api/synonyms.html>

=head1 AUTHOR

SeHarrys

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by SeHarrys.

This is free software; you can redistribute it and/or modify it under the terms
of the Artistic License 2.0.

=cut
