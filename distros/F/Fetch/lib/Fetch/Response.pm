package Fetch::Response;

use strict;
use warnings;

our $VERSION = '0.30';

require Fetch;

1;

__END__

=head1 NAME

Fetch::Response - an HTTP response from L<Fetch>

=head1 SYNOPSIS

    my $res = $ua->get($url)->get;
    if ($res->is_success) {
        print $res->status, "\n";
        print $res->header('Content-Type'), "\n";
        print $res->content;
    }

=head1 METHODS

=head2 status

The numeric HTTP status code.

=head2 headers

The response headers as a L<Fetch::Headers> object, in the order received. It
is itself a blessed C<[ key, value, key, value, ... ]> arrayref, so older code
that dereferenced C<< @{$res->headers} >> still works, while C<get>/C<get_all>
give case-insensitive and multi-valued access (C<get_all('set-cookie')>).

=head2 header($name)

The value of a single header, matched case-insensitively (first occurrence).

=head2 trailers

    my $t = $res->trailers;                      # undef, or a Fetch::Headers
    my $status = $t && $t->get('grpc-status');

The fields the server sent B<after> the body, as a L<Fetch::Headers> in
arrival order, or C<undef> when there were none, which is true of most
responses. They are not merged into L</headers>, because arriving after the
body is the point: a gRPC client learns the outcome of its call from the
C<grpc-status> trailer and from nothing else, the HTTP status being 200
either way, and it has to know which fields were trailers.

=over 4

=item * B<HTTP/2>: the trailing C<HEADERS> frame, with names in lower case
as HTTP/2 requires.

=item * B<HTTP/1.1>: the trailer section of a chunked body, with names in
the case the server used (C<get> matches case-insensitively) and values
trimmed. A server sends a trailer section only to a client that asked for
one:

    my $res = $ua->get($url, headers => { TE => 'trailers' })->get;

=back

A trailer section may run to 64KB. A response whose section grows past that
fails rather than being buffered indefinitely.

=head2 content

The response body as bytes.

=head2 json

    my $data = $res->json;

Decode the response body as JSON into a Perl data structure. C<true>/C<false>
become L<JSON::PP::Boolean> values and C<null> becomes C<undef>. Dies if the
body is not valid JSON. Uses L<Cpanel::JSON::XS> when installed, falling back to
core L<JSON::PP>.

=head2 is_success / is_redirect

True for 2xx / 3xx status codes respectively.

=head1 AUTHOR

LNATION C<< <email@lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION. This is free software, licensed
under the Artistic License 2.0.

=cut
