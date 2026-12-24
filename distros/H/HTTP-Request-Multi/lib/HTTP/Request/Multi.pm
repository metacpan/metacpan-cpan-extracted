package HTTP::Request::Multi;

use strict;
use warnings;
use Carp qw(croak);
use MIME::Entity;
use MIME::Parser;
use HTTP::Request;
use HTTP::Response;
use URI;
use constant ID_FIELD => 'Multipart-Request-ID';

our $VERSION = '0.6';
our $TMP_DIR = undef;

=head1 NAME

HTTP::Request::Multi - send several HTTP requests as one

=head1 SYNOPSIS

    use HTTP::Request;
    use HTTP::Request::Multi;
    use LWP::UserAgent;

    my %requests = (
        1 => HTTP::Request->new(GET  => "http://example.com/"),
        2 => HTTP::Request->new(POST => "http://example.com/upload.cgi", [], "Testing"),
    );
    my $req = HTTP::Request::Multi->create_request("http://example.com/multi", \%requests);
    my $res = LWP::UserAgent->new->request($req);

    if ($res->is_success) {
        my %responses = HTTP::Request::Multi->parse_response($res);
        # $responses{1} is the response to the GET, $responses{2} to the POST
    }

=head1 DESCRIPTION

C<HTTP::Request::Multi> packs several HTTP requests into a single request
using MIME (with the type C<multipart/parallel>), and unpacks the
C<multipart/parallel> response that comes back.

This is useful for sending several REST API calls in one round trip to
avoid latency.

You will, however, need a server that understands the request, or a proxy
that splits it up, makes the sub-requests and puts the responses back
together. On the server side that looks something like this, where
C<$request> is the L<HTTP::Request> that came in and C<fetch> makes each
sub-request:

    my %requests  = HTTP::Request::Multi->parse_request($request);
    my %responses = map { $_ => fetch($requests{$_}) } keys %requests;
    my $response  = HTTP::Request::Multi->create_response(\%responses);

F<examples/proxy.psgi> in the distribution is a proxy that does this,
making the sub-requests at the same time with L<LWP::Parallel>.

=head1 SPECIFICATION

If you want to implement the protocol in another language, this is a
more formal description of it.

=head2 Request

The request must be an HTTP C<POST> request. Its C<Content-Type> must be
C<multipart/parallel> with a C<boundary> parameter, as described in
L<RFC 2046|https://www.rfc-editor.org/rfc/rfc2046#section-5.1>.

The body of the request contains one or more MIME parts. Each part has a
C<Content-Type> of C<application/http-request> and a
C<Multipart-Request-ID> header, which must be unique within the request.
The IDs can be any text and need not be in order. Each part's body is
the sub-request, as described by the HTTP specification, except that
the request line may leave out the HTTP version.

Each part's C<Content-Transfer-Encoding> is C<binary>, except that a
part whose body ends in a carriage return is C<base64> encoded, because
MIME counts the line ending before a boundary as part of the boundary.
Lines end in LF; a parser should accept CRLF as well.

An example request:

    POST http://example.com/multi HTTP/1.1
    Host: example.com
    Content-Length: 556
    Content-Type: multipart/parallel; boundary="----------=_1797729478-31191-0"

    This is a multi-part message in MIME format...

    ------------=_1797729478-31191-0
    Content-Type: application/http-request
    Content-Disposition: inline
    Content-Transfer-Encoding: binary
    MIME-Version: 1.0
    Multipart-Request-ID: 1

    GET http://example.com/1.html
    Accept: text/html


    ------------=_1797729478-31191-0
    Content-Type: application/http-request
    Content-Disposition: inline
    Content-Transfer-Encoding: binary
    MIME-Version: 1.0
    Multipart-Request-ID: 2

    POST http://example.com/upload.cgi
    Content-Type: text/plain

    Testing
    ------------=_1797729478-31191-0--

=head2 Response

If it succeeds, the response's status is C<207 Multi-Status>. Its
C<Content-Type> is C<multipart/parallel> with a C<boundary> parameter.

The body of the response contains a MIME part for each sub-request, in
any order. Each part has a C<Content-Type> of C<application/http-response>
and the C<Multipart-Request-ID> of the sub-request it answers. Each
part's body is the sub-response, as described by the HTTP specification,
except that the status line may leave out the HTTP version. Parts are
encoded in the same way as in the request.

An example response:

    HTTP/1.1 207 Multi-Status
    Content-Length: 565
    Content-Type: multipart/parallel; boundary="----------=_1797729478-31191-1"

    This is a multi-part message in MIME format...

    ------------=_1797729478-31191-1
    Content-Type: application/http-response
    Content-Disposition: inline
    Content-Transfer-Encoding: binary
    MIME-Version: 1.0
    Multipart-Request-ID: 1

    200 OK
    Content-Type: text/html

    <p>Hello</p>

    ------------=_1797729478-31191-1
    Content-Type: application/http-response
    Content-Disposition: inline
    Content-Transfer-Encoding: binary
    MIME-Version: 1.0
    Multipart-Request-ID: 2

    404 Not Found
    Content-Type: text/plain

    http://example.com/upload.cgi not found
    ------------=_1797729478-31191-1--

=head2 Older versions

Version 0.5 used C<message/http-request> and C<message/http-response> as
the parts' types, and its request and response were HTTP/1.0 with no
C<Host> header. This version reads messages in that format too.

=head1 METHODS

=cut

=head2 create_request $url, \%requests

=head2 create_request $url, $headers, \%requests

Returns an L<HTTP::Request> that C<POST>s the requests in C<%requests>
to C<$url>. The keys of C<%requests> are the IDs of the requests, and its
values are L<HTTP::Request> objects.

C<$headers> are any extra headers for the request, as an array
reference or an L<HTTP::Headers> object. The C<Content-Type>,
C<Content-Length> and C<Host> headers are set for you.

=cut
sub create_request {
    my $class = shift;
    my $url   = shift;
    croak "You must pass in a URL" unless defined $url && length $url;
    my ($headers, $requests) = @_;

    if (!defined $requests) {
        $requests = $headers;
        $headers  = [];
    }

    my $msg = $class->_create_msg('application/http-request', %$requests);
    my $req = HTTP::Request->new(POST => $url, $headers, join("", @{$msg->body}));
    $req->protocol('HTTP/1.1');
    $req->header('Content-Type' => _content_type($msg));
    my $host = _host($url);
    $req->header('Host' => $host) if defined $host;
    $req->content_length(_byte_length($req->content));
    return $req;
}

# The Host header for a URL: its authority without any user name or
# password, or undef if it has none (such as a relative URL)
sub _host {
    my $url  = shift;
    my $host = eval { URI->new($url)->authority };
    return undef unless defined $host;
    $host =~ s/^.*\@//;
    return length $host ? $host : undef;
}

sub _byte_length {
    use bytes;
    return length shift;
}

# MIME::Head gives back header values with their line ending
sub _content_type {
    my $msg = shift;
    my $type = $msg->head->get('Content-Type');
    $type =~ s/\r?\n[ \t]+/ /g;
    $type =~ s/\s+\z//;
    return $type;
}

sub _create_msg {
    my $class = shift;
    my $type  = shift;
    my %parts = @_;
    my $msg  = MIME::Entity->build( Type => 'multipart/parallel', 'X-Mailer' => undef );
    # Sort so that the same parts always give the same message
    foreach my $key (sort keys %parts) {
        # Passing a line ending to as_string stops it adding a newline
        # to content which doesn't end in one
        my $data = $parts{$key}->as_string("\n");
        # MIME treats the CRLF before a boundary as part of the boundary,
        # so a part ending in CR can't be sent as binary
        my $tmp  = MIME::Entity->build(
                      'Type'     => $type,
                      'Encoding' => ($data =~ /\r\z/ ? 'base64' : 'binary'),
                      'Data'     => $data,
                      'X-Mailer' => undef,
        );
        $tmp->head->replace( ID_FIELD() => $key );
        $msg->add_part($tmp);
    }
    return $msg;
}

=head2 create_response \%responses

=head2 create_response $headers, \%responses

Returns an L<HTTP::Response> with the status C<207 Multi-Status>
containing the responses in C<%responses>. The keys of C<%responses>
are the IDs of the requests they answer, and its values are
L<HTTP::Response> objects.

C<$headers> are any extra headers for the response, as with
L</create_request>.

=cut
sub create_response {
    my $class     = shift;
    my ($headers, $responses) = @_;
    if (!defined $responses) {
        $responses = $headers;
        $headers   = undef;
    }
    my $msg  = $class->_create_msg('application/http-response', %$responses);
    my $res  = HTTP::Response->new(207 => 'Multi-Status', $headers, join("", @{$msg->body}));
    $res->header('Content-Type' => _content_type($msg));
    $res->protocol('HTTP/1.1');
    $res->content_length(_byte_length($res->content));
    return $res;
}

=head2 parse_request $request

Takes an L<HTTP::Request> made by L</create_request> (or anything else
that follows the L</SPECIFICATION>) and returns a list of IDs and the
L<HTTP::Request>s they belong to, to put in a hash.

It croaks if C<$request> isn't C<multipart/parallel>, or if a part has
no ID, has the same ID as another part, or doesn't contain an HTTP
message.

=cut
sub parse_request {
    my $class   = shift;
    my $request = shift;
    return $class->_parse_message($request, 'HTTP::Request');
}

=head2 parse_response $response

Takes an L<HTTP::Response> made by L</create_response> and returns a list
of IDs and the L<HTTP::Response>s for the requests with those IDs, to put
in a hash.

It croaks in the same cases as L</parse_request>, so check that the
response was a success before you call it: an error page won't be
C<multipart/parallel>.

=cut
sub parse_response {
    my $class    = shift;
    my $response = shift;
    return $class->_parse_message($response, 'HTTP::Response');
}

sub _parse_message {
    my $class     = shift;
    my $message   = shift;
    my $ret_class = shift;

    my $type = $message->header('Content-Type');
    croak "Can't parse a $ret_class that is not multipart/parallel (it has no Content-Type)"
        unless defined $type && length $type;
    croak "Can't parse a $ret_class that is not multipart/parallel (it's ".$message->content_type.")"
        unless lc($message->content_type) eq 'multipart/parallel';

    my $parser = $class->_parser;
    my ($map, $error);
    eval {
        my $mime = $parser->parse_data("Content-Type: $type\n\n".$message->content);
        $map = $class->_map_parts($mime, $ret_class);
        1;
    } or $error = $@ || "Unknown error";
    # Remove any files the parser wrote, whether or not it worked
    $parser->filer->purge;
    die $error if defined $error;
    return %$map;
}

# Map each part's Request-ID to the HTTP message in it
sub _map_parts {
    my ($class, $mime, $ret_class) = @_;
    my %map;
    my $n = 0;
    foreach my $part ($mime->parts) {
        $n++;
        my $id = $part->head->get(ID_FIELD());
        $id = '' unless defined $id;
        $id =~ s/^\s+//;
        $id =~ s/\s+\z//;
        croak "Can't parse a $ret_class: part $n has no ".ID_FIELD()
            unless length $id;
        croak "Can't parse a $ret_class: more than one part has ".ID_FIELD()." $id"
            if exists $map{$id};
        my $body = $part->bodyhandle
            or croak "Can't parse a $ret_class: part $n is ".$part->mime_type.", not an HTTP message";
        $map{$id} = $ret_class->parse($body->as_string);
    }
    return \%map;
}

=head2 ID_FIELD

The name of the header holding each part's ID, C<Multipart-Request-ID>.

=head1 TEMPORARY FILES

By default C<HTTP::Request::Multi> parses messages in memory.

When dealing with large messages it may be better to use temporary
files. To do that, set C<$HTTP::Request::Multi::TMP_DIR> to a directory:

    use File::Temp qw(tempdir);
    $HTTP::Request::Multi::TMP_DIR = tempdir(CLEANUP => 1);

The files are removed after each message is parsed.

=cut
# A new parser every time, so that changes to $TMP_DIR are noticed
sub _parser {
    my $parser = MIME::Parser->new;
    if (defined $TMP_DIR && length $TMP_DIR) {
        $parser->output_dir($TMP_DIR);
        $parser->tmp_dir($TMP_DIR);
    } else {
        $parser->output_to_core(1);
    }
    # Name files ourselves, never from the (untrusted) message
    $parser->filer->ignore_filename(1);
    return $parser;
}

=head1 SOURCE AND BUGS

The source is at L<https://github.com/simonwistow/http-request-multi>.
Please report bugs at
L<https://github.com/simonwistow/http-request-multi/issues>.

=head1 AUTHORS

Simon Wistow <simon@thegestalt.org>

Martin Atkins <matkins@sixapart.com>

=head1 COPYRIGHT AND LICENSE

Except where otherwise noted, HTTP::Request::Multi is Copyright 2009 Simon
Wistow.

HTTP::Request::Multi is free software; you may redistribute it and/or
modify it under the same terms as Perl itself.

=cut
1;
