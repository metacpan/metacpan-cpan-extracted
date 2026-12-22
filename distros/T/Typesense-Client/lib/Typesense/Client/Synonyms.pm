package Typesense::Client::Synonyms;
$Typesense::Client::Synonyms::VERSION = '0.002';
use v5.38;
use warnings;
use Object::Pad;

## Typesense v29 and earlier. v30 removed these endpoints in favour of
## synonym_sets: there each call fails with an error that says so, rather than a
## bare 404 (which a delete would otherwise report as "not found").
class Typesense::Client::Synonyms :strict(params) {
    field $client :param;

    method list ($collection) {
        $client->request(GET => $client->_path(collections => $collection, 'synonyms'), legacy => 'synonym_sets');
    }

    method get ($collection, $id) {
        $client->request(GET => $client->_path(collections => $collection, synonyms => $id), legacy => 'synonym_sets');
    }

    ## $body: { synonyms => [...] }           multi-way
    ##        { root => 'x', synonyms => [] } one-way: only x -> the others
    method put ($collection, $id, $body) {
        $client->request(PUT => $client->_path(collections => $collection, synonyms => $id),
                         json => $body, legacy => 'synonym_sets');
    }

    method delete ($collection, $id) {
        $client->request(DELETE => $client->_path(collections => $collection, synonyms => $id),
                         ok_404 => 1, legacy => 'synonym_sets');
    }

    ## Non-blocking counterparts.
    method list_p ($collection) {
        $client->request_p(GET => $client->_path(collections => $collection, 'synonyms'), legacy => 'synonym_sets');
    }

    method get_p ($collection, $id) {
        $client->request_p(GET => $client->_path(collections => $collection, synonyms => $id), legacy => 'synonym_sets');
    }

    method put_p ($collection, $id, $body) {
        $client->request_p(PUT => $client->_path(collections => $collection, synonyms => $id),
                           json => $body, legacy => 'synonym_sets');
    }

    method delete_p ($collection, $id) {
        $client->request_p(DELETE => $client->_path(collections => $collection, synonyms => $id),
                           ok_404 => 1, legacy => 'synonym_sets');
    }
}

1;

__END__

=head1 NAME

Typesense::Client::Synonyms - query synonyms

=head1 SYNOPSIS

    # multi-way: any of these finds the others
    $ts->synonyms->put('products', 'laptop', {
        synonyms => [qw(laptop notebook computer)],
    });

    # one-way: "laptop" also finds "ultrabook", but not the reverse
    $ts->synonyms->put('products', 'laptop-narrow', {
        root     => 'laptop',
        synonyms => [qw(ultrabook netbook)],
    });

=head1 DESCRIPTION

B<Typesense v29 and earlier.> v30 removed these endpoints; there, every method
of this class fails with an error that names L<Typesense::Client::SynonymSets>, the
replacement. A C<delete> in particular does not report C<< { not_found => 1 } >>
on v30: nothing was deleted. See L<Typesense::Client/UPGRADING TO TYPESENSE V30>.

Synonyms belong to a B<collection>, not to the server. A collection built from
scratch starts with none - so a reindex that creates a new collection and moves
an alias onto it must re-push the synonyms, or the site silently loses them.

=head2 One-way versus multi-way

Without C<root>, every term finds every other. With C<root>, only the root
expands: that is what you want when a general term should also reach the
narrower ones - C<laptop> finding C<ultrabook> - without a search for the
narrow term dragging the whole general set into its results.

=head1 METHODS

=head2 list

C<GET /collections/{c}/synonyms>.

=head2 get

C<GET /collections/{c}/synonyms/{id}>.

=head2 put

C<PUT /collections/{c}/synonyms/{id}>. Creates or replaces. C<$body> is
C<< { synonyms => [...] } >> or C<< { root => '...', synonyms => [...] } >>.

=head2 delete

C<DELETE /collections/{c}/synonyms/{id}>. Not an error if it does not exist.

=head1 SEE ALSO

L<Typesense::Client>

=head1 AUTHOR

SeHarrys

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by SeHarrys.

This is free software; you can redistribute it and/or modify it under the terms
of the Artistic License 2.0.

=cut
