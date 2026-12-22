package Typesense::Client::Documents;
$Typesense::Client::Documents::VERSION = '0.002';
use v5.38;
use warnings;
use Object::Pad;

use Mojo::Promise;
use Mojo::JSON qw(encode_json decode_json);
use Scalar::Util qw(blessed);

use Typesense::Client::Error;

class Typesense::Client::Documents :strict(params) {
    field $client :param;

    ## Import batch size. 2,000 documents fit comfortably inside Typesense's
    ## default body limit and keep memory use flat on the Perl side.
    field $batch_size :param = 2000;

    method create ($collection, $doc) {
        $client->request(POST => $client->_path(collections => $collection, 'documents'),
                         json => $doc);
    }

    method upsert ($collection, $doc) {
        $client->request(POST => $client->_path(collections => $collection, 'documents')
                                 . '?action=upsert', json => $doc);
    }

    method get ($collection, $id) {
        $client->request(GET => $client->_path(collections => $collection, documents => $id));
    }

    ## PARTIAL update of a document: only the fields that are sent.
    method update ($collection, $id, $doc) {
        $client->request(PATCH => $client->_path(collections => $collection, documents => $id),
                         json => $doc);
    }

    method delete ($collection, $id) {
        $client->request(DELETE => $client->_path(collections => $collection, documents => $id),
                         ok_404 => 1);
    }

    ## Delete by filter. Returns { num_deleted => N }. %params passes through:
    ## batch_size, and truncate => 'true' (v28+) to empty the collection.
    method delete_by_filter ($collection, $filter_by, %params) {
        $client->request(DELETE => $client->_path(collections => $collection, 'documents')
                                   . '?' . $client->_qs({ %params, filter_by => $filter_by }));
    }

    ## Bulk load in JSONL.
    ##
    ## It is called import_docs and not import because `import` is the method
    ## Perl calls by itself on every `use`: a sub with that name would fire
    ## without anyone calling it.
    ##
    ## Typesense answers 200 even when documents are rejected - one JSON line
    ## per document, each with its own {success}. That is why the aggregated
    ## result matters more than the HTTP status.
    ##
    ## Returns { total, ok, failed, errors => [ up to max_errors ] }.
    ##
    ## If a batch fails outright, the batches before it are already indexed.
    ## The call still fails (dies, or undef in fail_open mode), but the error
    ## carries the summary of what did get through in ->partial.
    method import_docs ($collection, $docs, %opt) {
        my ($path, $batch, $max_errors) = $self->_import_setup($collection, %opt);
        Typesense::Client::Error->throw(message => 'batch_size must be a positive integer')
            unless defined $batch;

        my %sum = (total => scalar @$docs, ok => 0, failed => 0, errors => []);

        for (my $i = 0; $i < @$docs; $i += $batch) {
            my $end = $i + $batch - 1;
            $end    = $#$docs if $end > $#$docs;

            my $body = eval {
                $client->request(POST => $path, raw => _jsonl($docs, $i, $end),
                                 idempotent => _repeatable($docs, $i, $end, $opt{action}),
                                 bulk => 1, raw_response => 1);
            };
            my $died = $@;
            unless (defined $body) {
                my $err = $died || $client->last_error;
                _with_partial($err, \%sum);
                die $err if $died;
                return undef;    ## fail_open: no fake summary
            }
            _tally(\%sum, $body, $max_errors);
        }
        return \%sum;
    }

    ## Full dump in JSONL. Returns an array reference of hash references, or
    ## the raw text with raw => 1. Either way it is all in memory at once: for a
    ## large collection there is export_each.
    method export ($collection, %opt) {
        my $raw  = delete $opt{raw};
        my $body = $client->request(GET => $self->_export_path($collection, \%opt),
                                    bulk => 1, raw_response => 1);
        return undef unless defined $body;
        return $body if $raw;
        return $client->_sync(sub { _decode_jsonl($body) });
    }

    ## The same dump, one document at a time as it arrives, so the size of the
    ## collection does not matter. $cb gets the decoded document, or the JSONL
    ## line with raw => 1. Returns how many there were.
    ##
    ## If $cb dies it is not called again, and its exception is rethrown when
    ## the response ends. Never retried: $cb would see documents twice.
    method export_each ($collection, $cb, %opt) {
        my ($on_read, $finish) = _line_reader($cb, delete $opt{raw});
        my $done = $client->request(GET => $self->_export_path($collection, \%opt),
                                    bulk => 1, raw_response => 1, retries => 0,
                                    on_read => $on_read);
        return undef unless defined $done;
        return $client->_sync($finish);
    }

    ## ---- non-blocking counterparts ----------------------------------------

    method create_p ($collection, $doc) {
        $client->request_p(POST => $client->_path(collections => $collection, 'documents'),
                           json => $doc);
    }

    method upsert_p ($collection, $doc) {
        $client->request_p(POST => $client->_path(collections => $collection, 'documents')
                                   . '?action=upsert', json => $doc);
    }

    method get_p ($collection, $id) {
        $client->request_p(GET => $client->_path(collections => $collection, documents => $id));
    }

    method update_p ($collection, $id, $doc) {
        $client->request_p(PATCH => $client->_path(collections => $collection, documents => $id),
                           json => $doc);
    }

    method delete_p ($collection, $id) {
        $client->request_p(DELETE => $client->_path(collections => $collection, documents => $id),
                           ok_404 => 1);
    }

    method delete_by_filter_p ($collection, $filter_by, %params) {
        $client->request_p(DELETE => $client->_path(collections => $collection, 'documents')
                                     . '?' . $client->_qs({ %params, filter_by => $filter_by }));
    }

    ## Batches go one after another, never in parallel: the server indexes
    ## them in order and a failure stops the rest, as in import_docs.
    method import_docs_p ($collection, $docs, %opt) {
        my ($path, $batch, $max_errors) = $self->_import_setup($collection, %opt);
        return Mojo::Promise->reject(Typesense::Client::Error->new(
            message => 'batch_size must be a positive integer')) unless defined $batch;

        my %sum   = (total => scalar @$docs, ok => 0, failed => 0, errors => []);
        my $chain = Mojo::Promise->resolve;
        for (my $i = 0; $i < @$docs; $i += $batch) {
            my ($start, $end) = ($i, $i + $batch - 1);
            $end = $#$docs if $end > $#$docs;
            $chain = $chain->then(sub {
                return $client->request_p(POST => $path, raw => _jsonl($docs, $start, $end),
                                          idempotent => _repeatable($docs, $start, $end, $opt{action}),
                                          bulk => 1, raw_response => 1)->then(
                    sub ($body) { _tally(\%sum, $body, $max_errors) },
                    sub ($err) {
                        _with_partial($err, \%sum);
                        return Mojo::Promise->reject($err);
                    },
                );
            });
        }
        return $chain->then(sub { \%sum });
    }

    method export_p ($collection, %opt) {
        my $raw = delete $opt{raw};
        return $client->request_p(GET => $self->_export_path($collection, \%opt),
                                  bulk => 1, raw_response => 1)->then(sub ($body) {
            return $body if $raw;
            return _decode_jsonl($body);
        });
    }

    method export_each_p ($collection, $cb, %opt) {
        my ($on_read, $finish) = _line_reader($cb, delete $opt{raw});
        return $client->request_p(GET => $self->_export_path($collection, \%opt),
                                  bulk => 1, raw_response => 1, retries => 0,
                                  on_read => $on_read)->then(sub { $finish->() });
    }

    ## ---- shared by both flavours ------------------------------------------

    ## Returns (path, batch size, max errors); batch size is undef when it is
    ## not a positive integer - 0 would loop forever.
    ## batch_size and max_errors are ours; every other option is a Typesense
    ## import parameter and goes in the query string as it is (action,
    ## dirty_values, return_id, return_doc, remote_embedding_batch_size...).
    method _import_setup ($collection, %opt) {
        my $batch      = delete $opt{batch_size} // $batch_size;
        my $max_errors = delete $opt{max_errors} // 10;
        $opt{action} //= 'upsert';
        my $path  = $client->_path(collections => $collection, documents => 'import')
                  . '?' . $client->_qs(\%opt);
        return ($path, ($batch =~ /\A[1-9][0-9]*\z/ ? $batch : undef), $max_errors);
    }

    method _export_path ($collection, $params) {
        my $qs = $client->_qs($params);
        return $client->_path(collections => $collection, documents => 'export')
             . ($qs ? "?$qs" : '');
    }

    sub _jsonl ($docs, $from, $to) { join "\n", map { encode_json($_) } @{$docs}[$from .. $to] }

    ## Whether a batch can be sent twice. Without an id Typesense makes one up,
    ## and a second attempt would index the document again under another.
    sub _repeatable ($docs, $from, $to, $action) {
        return 0 if ($action // 'upsert') eq 'create';
        for my $i ($from .. $to) { return 0 unless defined $docs->[$i]{id} }
        return 1;
    }

    sub _decode_jsonl ($body) { [ map { _decode_line($_) } grep { /\S/ } split /\n/, $body ] }

    sub _decode_line ($line) {
        return eval { decode_json($line) } // Typesense::Client::Error->throw(
            message => 'the export contains a line that is not JSON');
    }

    ## Splits a stream of chunks into lines for $cb. Returns two subs: one to
    ## feed it, one to call at the end, which gives the count or rethrows. The
    ## exception waits until then because a die inside a read event would be
    ## swallowed by the event loop.
    sub _line_reader ($cb, $raw) {
        my ($buffer, $count, $failed, $err) = ('', 0, 0, undef);
        my $line = sub ($text) {
            return if $failed || $text !~ /\S/;
            return $count++ if eval { $cb->($raw ? $text : _decode_line($text)); 1 };
            ($failed, $err) = (1, $@);
        };
        my $on_read = sub ($bytes) {
            return if $failed;
            my @lines = split /\n/, $buffer . $bytes, -1;
            $buffer = pop @lines // '';
            $line->($_) for @lines;
        };
        my $finish = sub {
            $line->($buffer);
            die $err if $failed;
            return $count;
        };
        return ($on_read, $finish);
    }

    sub _tally ($sum, $body, $max_errors) {
        for my $line (split /\n/, $body) {
            if ($line =~ /"success"\s*:\s*true/) { $sum->{ok}++ }
            else {
                $sum->{failed}++;
                push @{ $sum->{errors} }, $line if @{ $sum->{errors} } < $max_errors;
            }
        }
    }

    ## A copy, so later batches (there are none after a failure, but still)
    ## cannot change what the error reports.
    sub _with_partial ($err, $sum) {
        return unless blessed $err && $err->isa('Typesense::Client::Error');
        $err->_set_partial({ %$sum, errors => [ @{ $sum->{errors} } ] });
    }
}
1;

__END__

=head1 NAME

Typesense::Client::Documents - indexing, updating and bulk loading documents

=head1 SYNOPSIS

    my $d = $ts->documents;

    $d->upsert('products', { id => '42', name => 'Laptop 14', price => 999.0 });
    $d->update('products', '42', { price => 899.0 });       # partial
    $d->delete('products', '42');
    $d->delete_by_filter('products', 'stock:=0');

    my $r = $d->import_docs('products', \@docs);            # JSONL, batched
    warn "@{$r->{errors}}" if $r->{failed};

    my $all = $d->export('products');

=head1 METHODS

=head2 create

C<POST /collections/{c}/documents>. Fails if the id already exists; use
L</upsert> unless you want that.

=head2 upsert

Same endpoint with C<action=upsert>. Creates or replaces.

=head2 get

C<GET /collections/{c}/documents/{id}>.

=head2 update

C<PATCH /collections/{c}/documents/{id}>. B<Partial>: only the fields you send
are touched. This is the cheap way to move one number - a stock count, a price
- without rebuilding the document.

=head2 delete

C<DELETE /collections/{c}/documents/{id}>. Deleting something that is already
gone is not an error: it returns C<< { not_found => 1 } >>. See
L<Typesense::Client/DELETING WHAT IS NOT THERE>.

=head2 delete_by_filter

    $d->delete_by_filter('products', 'stock:=0', batch_size => 500);

C<DELETE /collections/{c}/documents?filter_by=...>. Returns
C<< { num_deleted => N } >>. Further parameters pass through: C<batch_size>,
and C<< truncate => 'true' >> (v28+) to empty the collection.

=head2 import_docs

    my $r = $d->import_docs($collection, \@docs, %opt);

Bulk load over C<POST .../documents/import>, in JSONL. C<%opt> takes
C<batch_size> and C<max_errors>, which are this client's; every other option is
a Typesense import parameter and goes in the query string as it is: C<action>
(C<upsert> by default, also C<create>, C<update>, C<emplace>), C<dirty_values>
(e.g. C<coerce_or_reject>), C<return_id>, C<return_doc>,
C<remote_embedding_batch_size>.

Returns C<< { total, ok, failed, errors } >>. B<Check C<failed>>: Typesense
answers 200 for the batch even when individual documents are rejected - it
returns one JSON line per document, each with its own C<success> flag. The HTTP
status tells you the batch arrived, not that it was indexed.

C<batch_size> must be a positive integer; anything else dies before a request
is made.

If a whole batch is refused - a timeout, a 503 while the server is lagging -
the batches before it are already indexed and the call stops there. It fails
like any other call (dies, or returns C<undef> in C<fail_open> mode), and the
L<Typesense::Client::Error> carries what did get through in C<partial>:

    my $r = eval { $d->import_docs('products', \@docs) };
    if (my $err = $@) {
        my $done = $err->partial;    # { total, ok, failed, errors }
        warn "stopped after $done->{ok} documents: $err";
    }

With C<retries> set on the client, a batch refused with a 503 or a failed
connection is sent again first, provided every document in it has an C<id> and
C<action> is not C<create>: otherwise a second attempt could duplicate documents.

In C<fail_open> mode read it from C<< $ts->last_error->partial >>.

The name is C<import_docs> and not C<import> because C<import> is the method
Perl calls by itself on every C<use>: a sub with that name would fire without
anyone calling it.

=head2 export

    my $docs = $d->export($collection, %opt);
    my $text = $d->export($collection, raw => 1);

C<GET /collections/{c}/documents/export>. Returns an array reference of
decoded documents, or with C<< raw => 1 >> the JSONL text as it arrived -
cheaper than decoding it, but still the whole collection in memory. For a large
one use L</export_each>.

C<%opt> also passes through Typesense's own C<filter_by>, C<include_fields> and
C<exclude_fields>.

=head2 export_each

    my $n = $d->export_each('products', sub ($doc) { ... }, %opt);

    # a backup, without decoding anything
    $d->export_each('products', sub ($line) { say {$fh} $line }, raw => 1);

The same export, calling back with each document as it arrives, so memory use
does not grow with the collection. Returns the number of documents. Takes the
options of L</export>.

If the callback dies it is not called again, and the call dies with that same
exception once the response ends. An export that breaks off half way fails, but
the callback has already seen the documents before the break. It is never
retried. Do not make other calls with the same client from inside a blocking
C<export_each>: its event loop is busy with the export.

=head1 SEE ALSO

L<Typesense::Client>

=head1 AUTHOR

SeHarrys

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by SeHarrys.

This is free software; you can redistribute it and/or modify it under the terms
of the Artistic License 2.0.

=cut
