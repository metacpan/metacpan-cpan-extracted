package Typesense::Client::Overrides;
$Typesense::Client::Overrides::VERSION = '0.002';
use v5.38;
use warnings;
use Object::Pad;

## Typesense v29 and earlier. v30 removed these endpoints in favour of
## curation_sets: there each call fails with an error that says so, rather than a
## bare 404 (which a delete would otherwise report as "not found").
class Typesense::Client::Overrides :strict(params) {
    field $client :param;

    method list ($collection) {
        $client->request(GET => $client->_path(collections => $collection, 'overrides'), legacy => 'curation_sets');
    }

    method get ($collection, $id) {
        $client->request(GET => $client->_path(collections => $collection, overrides => $id), legacy => 'curation_sets');
    }

    method put ($collection, $id, $body) {
        $client->request(PUT => $client->_path(collections => $collection, overrides => $id),
                         json => $body, legacy => 'curation_sets');
    }

    method delete ($collection, $id) {
        $client->request(DELETE => $client->_path(collections => $collection, overrides => $id),
                         ok_404 => 1, legacy => 'curation_sets');
    }

    ## Non-blocking counterparts.
    method list_p ($collection) {
        $client->request_p(GET => $client->_path(collections => $collection, 'overrides'), legacy => 'curation_sets');
    }

    method get_p ($collection, $id) {
        $client->request_p(GET => $client->_path(collections => $collection, overrides => $id), legacy => 'curation_sets');
    }

    method put_p ($collection, $id, $body) {
        $client->request_p(PUT => $client->_path(collections => $collection, overrides => $id),
                           json => $body, legacy => 'curation_sets');
    }

    method delete_p ($collection, $id) {
        $client->request_p(DELETE => $client->_path(collections => $collection, overrides => $id),
                           ok_404 => 1, legacy => 'curation_sets');
    }
}

1;

__END__

=head1 NAME

Typesense::Client::Overrides - curation: pinning and hiding results

=head1 SYNOPSIS

    # For "black friday", put document 1024 first and hide 512.
    $ts->overrides->put('products', 'bf-promo', {
        rule            => { query => 'black friday', match => 'exact' },
        includes        => [ { id => '1024', position => 1 } ],
        excludes        => [ { id => '512' } ],
        effective_from_ts => 1793491200,
        effective_to_ts   => 1793923200,
    });

=head1 DESCRIPTION

B<Typesense v29 and earlier.> v30 removed these endpoints; there, every method
of this class fails with an error that names L<Typesense::Client::CurationSets>, the
replacement. A C<delete> in particular does not report C<< { not_found => 1 } >>
on v30: nothing was deleted. See L<Typesense::Client/UPGRADING TO TYPESENSE V30>.

An override is a merchandising rule: for a given query, force certain documents
to certain positions, or remove them. It applies on top of the ranking, so the
rest of the results keep their normal order.

The window fields C<effective_from_ts> and C<effective_to_ts> make a campaign
expire on its own, which is what you want for anything seasonal - nobody has to
remember to take it down.

=head1 METHODS

=head2 list

C<GET /collections/{c}/overrides>.

=head2 get

C<GET /collections/{c}/overrides/{id}>.

=head2 put

C<PUT /collections/{c}/overrides/{id}>. Creates or replaces. The body holds
C<rule> (with C<query> and C<match>, or C<filter_by>), plus C<includes>,
C<excludes>, C<filter_by>, C<sort_by>, C<replace_query> and the two
C<effective_*_ts> fields.

=head2 delete

C<DELETE /collections/{c}/overrides/{id}>. Not an error if absent.

=head1 SEE ALSO

L<Typesense::Client>

=head1 AUTHOR

SeHarrys

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by SeHarrys.

This is free software; you can redistribute it and/or modify it under the terms
of the Artistic License 2.0.

=cut
