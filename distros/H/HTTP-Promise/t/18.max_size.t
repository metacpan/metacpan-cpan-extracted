#!/usr/bin/perl
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    use Config;
    use IO::Socket::INET;
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;

BEGIN
{
    plan skip_all => 'These local HTTP fixtures require fork' unless( $Config{d_fork} && $^O ne 'MSWin32' );
};

BEGIN
{
    use_ok( 'HTTP::Promise' );
};

local $ENV{http_proxy};
local $ENV{HTTP_PROXY};
delete( @ENV{qw( http_proxy HTTP_PROXY )} );
my $crlf = "\015\012";
my $data = "a\0\xffbcdefg";
my $size = length( $data );

sub response
{
    my( $headers, $body, $status ) = @_;
    $status //= '200 OK';
    return( "HTTP/1.1 $status$crlf" . join( '', map { "$_$crlf" } @$headers ) . $crlf . $body );
}

sub chunked
{
    my( @chunks ) = @_;
    return( join( '', map { sprintf( '%x', length( $_ ) ) . $crlf . $_ . $crlf } @chunks ) . "0$crlf" . "X-Trailer: yes$crlf$crlf" );
}

sub read_request
{
    my $sock = shift( @_ );
    while( defined( my $line = <$sock> ) )
    {
        return(1) if( $line eq $crlf );
    }
    return(0);
}

sub fixture
{
    my( $wire, $opts, $check, $second ) = @_;
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Listen    => 5,
        ReuseAddr => 1,
        Proto     => 'tcp'
    ) or BAIL_OUT( "Cannot listen: $!" );
    my $url = 'http://127.0.0.1:' . $listener->sockport . '/';
    my $pid = fork;
    BAIL_OUT( "Cannot fork: $!" ) unless( defined( $pid ) );
    if( !$pid )
    {
        local $SIG{ALRM} = sub{ POSIX::_exit(91) };
        local $SIG{PIPE} = 'IGNORE';
        require POSIX;
        alarm(12);
        my $client = $listener->accept or POSIX::_exit(92);
        binmode( $client, ':raw' );
        $client->autoflush(1);
        read_request( $client ) or POSIX::_exit(93);
        print( $client $wire ) or POSIX::_exit(94);
        if( defined( $second ) )
        {
            # A truncated body must cause EOF, not a subsequent request on this socket.
            my $next = <$client>;
            POSIX::_exit(95) if( defined( $next ) );
            close( $client );
            $client = $listener->accept or POSIX::_exit(96);
            $client->autoflush(1);
            read_request( $client ) or POSIX::_exit(97);
            print( $client $second ) or POSIX::_exit(98);
        }
        close( $client );
        close( $listener );
        POSIX::_exit(0);
    }
    close( $listener );
    my $ua = HTTP::Promise->new(
        accept_encoding         => 'none',
        auto_switch_https       => 0,
        buffer_size             => 3,
        debug                   => $DEBUG,
        ext_vary                => 0,
        max_body_in_memory_size => 64,
        max_redirect            => 0,
        timeout                 => 3,
        use_promise             => 0,
        %$opts
    );
    if( !$ua )
    {
        kill( 'TERM', $pid );
        waitpid( $pid, 0 );
        BAIL_OUT( 'HTTP::Promise construction failed: ' . HTTP::Promise->error );
    }
    $check->( $ua, $url );
    waitpid( $pid, 0 );
    is( $?, 0, 'local fixture exited successfully' );
}

sub check_body
{
    my( $resp, $expected, $aborted, $file ) = @_;
    ok( defined( $resp ), 'response returned' ) or return;
    is( $resp->headers->exists( 'Client-Aborted' ) ? 1 : 0, $aborted, 'Client-Aborted presence' );
    is( '' . $resp->header( 'Client-Aborted' ), 'max_size', 'abort reason' ) if( $aborted );
    my $body = $resp->entity->body;
    ok( defined( $body ), 'body returned' ) or return;
    is( 0 + $body->length, length( $expected ), 'retained octets' );
    no warnings 'uninitialized';
    my $raw = $body->as_string( binmode => 'raw' );
    is( defined( $raw ) ? "$raw" : $raw, $expected, 'exact binary content' );
    if( defined( $file ) )
    {
        is( $body->isa( 'HTTP::Promise::Body::File' ) ? 1 : 0, $file, 'body storage' );
    }
    if( $body->isa( 'HTTP::Promise::Body::File' ) )
    {
        my $path = '' . $body->path;
        is( (stat( $path ))[2] & 0777, 0600, 'private file permissions' );
        $body->purge;
        ok( !-e $path, 'explicit purge removes body file' );
    }
}

for my $framing (qw( fixed close chunked ))
{
    for my $limit ( undef, 0, $size - 1, $size, $size + 1 )
    {
        for my $threshold ( 2, 64 )
        {
            my $label = defined( $limit ) ? $limit : 'unlimited';
            # NOTE: $framing limit=$label threshold=$threshold
            subtest "$framing limit=$label threshold=$threshold" => sub
            {
                my @h = ( 'Content-Type: text/plain', 'Connection: close' );
                push( @h, "Content-Length: $size" ) if( $framing eq 'fixed' );
                push( @h, 'Transfer-Encoding: Chunked' ) if( $framing eq 'chunked' );
                my $wire = $framing eq 'chunked' ? chunked( substr( $data, 0, 2 ), substr( $data, 2, 3 ), substr( $data, 5 ) ) : $data;
                my $expected = defined( $limit ) && $limit < $size ? substr( $data, 0, $limit ) : $data;
                my $aborted = length( $expected ) < $size ? 1 : 0;
                fixture( response( \@h, $wire ), { max_size => $limit, max_body_in_memory_size => $threshold }, sub
                {
                    my( $ua, $url ) = @_;
                    no warnings 'HTTP::Promise';
                    my $resp = $ua->get( $url );
                    diag( '' . $ua->error ) unless( defined( $resp ) );
                    my $file = $framing eq 'chunked' || length( $expected ) > $threshold ? 1 : 0;
                    check_body( $resp, $expected, $aborted, $file );
                    is( '' . $resp->header( 'Content-Length' ), "$size", 'original Content-Length preserved' ) if( defined( $resp ) && $framing eq 'fixed' );
                });
            };
        }
    }
}

for my $framing (qw( fixed close chunked ))
{
    my @h = ( 'Content-Type: text/plain', 'Connection: close' );
    push( @h, 'Content-Length: 0' ) if( $framing eq 'fixed' );
    push( @h, 'Transfer-Encoding: chunked' ) if( $framing eq 'chunked' );
    fixture( response( \@h, $framing eq 'chunked' ? chunked() : '' ), { max_size => 0, use_content_file => 1 }, sub
    {
        my( $ua, $url ) = @_;
        check_body( $ua->get( $url ), '', 0, 1 );
    });
}

# The advertised chunk is large, but only the permitted prefix is transmitted.
fixture( response( ['Content-Type: text/plain', 'Transfer-Encoding: chunked', 'Connection: close'], "1000000$crlf" . 'abcd' ), { max_size => 4 }, sub
{
    my( $ua, $url ) = @_;
    check_body( $ua->get( $url ), 'abcd', 1, 1 );
});

for my $case (
    [ ['Content-Length: 10'],               'abc' ],
    [ ['Content-Length: invalid'],          'abc' ],
    [ ['Transfer-Encoding: chunked'],       "5$crlf" . 'abc' ],
    [ ['Transfer-Encoding: chunked'],       "3${crlf}abcXX0$crlf$crlf" ],
    [ ['Transfer-Encoding: chunked'],       "Z$crlf" ],
    [ ['Transfer-Encoding: chunked'],       "3${crlf}abc$crlf" ],
    [ ['Transfer-Encoding: chunked'],       "0${crlf}X-Trailer: yes$crlf" ],
    [ ['Transfer-Encoding: gzip, chunked'], "0$crlf$crlf" ],
)
{
    fixture( response( ['Content-Type: text/plain', 'Connection: close', @{$case->[0]}], $case->[1] ), { max_size => 100 }, sub
    {
        my( $ua, $url ) = @_;
        no warnings 'HTTP::Promise';
        ok( !defined( $ua->get( $url ) ), 'malformed or incomplete response fails' );
        ok( $ua->error, 'actual error propagated' );
    });
}

fixture( response( ['Content-Type: text/plain', 'Content-Length: 9', 'Connection: keep-alive'], $data ), { max_size => 4, connection_header => 'keep-alive' }, sub
{
    my( $ua, $url ) = @_;
    check_body( $ua->get( $url ), substr( $data, 0, 4 ), 1, 0 );
    ok( !$ua->_pool->host_port, 'aborted socket not pooled' );
    check_body( $ua->get( $url ), 'next', 0, 0 );
}, response( ['Content-Type: text/plain', 'Content-Length: 4', 'Connection: close'], 'next' ));

for my $status ( '200 OK', '204 No Content', '304 Not Modified' )
{
    fixture( response( ['Content-Type: text/plain', 'Content-Length: 99', 'Connection: close'], '', $status ), { max_size => 0 }, sub
    {
        my( $ua, $url ) = @_;
        my $resp = $status eq '200 OK' ? $ua->head( $url ) : $ua->get( $url );
        ok( defined( $resp ), 'bodyless response returned' );
        ok( !$resp->headers->exists( 'Client-Aborted' ), 'bodyless response not marked aborted' ) if( defined( $resp ) );
    });
}

fixture( response( ['Content-Type: text/plain', 'Content-Length: 9', 'Location: /other', 'Connection: close'], $data, '302 Found' ), { max_size => 4, max_redirect => 7 }, sub
{
    my( $ua, $url ) = @_;
    my $resp = $ua->get( $url );
    check_body( $resp, substr( $data, 0, 4 ), 1, 0 );
    is( 0 + $resp->code, 302, 'truncated redirect is not followed' ) if( defined( $resp ) );
});

for my $type ( 'multipart/form-data; boundary=x', 'application/x-www-form-urlencoded' )
{
    fixture( response( ["Content-Type: $type", "Content-Length: $size", 'Connection: close'], $data ), { max_size => $size, raw_response => 1 }, sub
    {
        my( $ua, $url ) = @_;
        check_body( $ua->get( $url ), $data, 0, 0 );
    });
    fixture( response( ["Content-Type: $type", "Content-Length: $size", 'Connection: close'], $data ), { max_size => 2 }, sub
    {
        my( $ua, $url ) = @_;
        check_body( $ua->get( $url ), substr( $data, 0, 2 ), 1, 0 );
    });
}

my $ua = HTTP::Promise->new( use_promise => 0, debug => $DEBUG );
ok( !defined( $ua->max_size ), 'unlimited default' );
$ua->max_size(0);
is( 0 + $ua->max_size, 0, 'zero is a valid limit' );
for my $invalid ( -1, 'abc', 1.5, '4294967296', '123abc', '01', '4,294,967,296', '', '+1', "1\n" )
{
    no warnings 'HTTP::Promise';
    ok( !defined( $ua->max_size( $invalid ) ), 'invalid limit rejected' );
    is( 0 + $ua->max_size, 0, 'invalid setting did not change limit' );
}
ok( defined( $ua->max_size( 4_294_967_295 ) ), 'Maximum unsigned long integer accepted' );
is( 0 + $ua->max_size, 4_294_967_295, 'Maximum limit stored correctly' );
my( $valid, $limit ) = $ua->_max_size_limit;
ok( $valid, 'Maximum limit passes defensive validation' );
is( $limit, 4_294_967_295, 'Validated limit is correct' );
ok( !ref( $limit ), 'Validated limit is a plain scalar' );
# A caller can modify the numeric object returned by the accessor.
my $number = $ua->max_size;
$number += 1;
is( 0 + $ua->max_size, 4_294_967_296, 'Numeric object was modified without calling the setter' );
{
    no warnings 'HTTP::Promise';
    my @result = $ua->_max_size_limit;
    ok( !@result, 'Defensive validation rejects a mutated limit' );
    like( "" . $ua->error, qr/Invalid max_size/, 'Defensive validation records an error' );
}
$ua->max_size( undef );
ok( !defined( $ua->max_size ), 'reset to unlimited' );
( $valid, $limit ) = $ua->_max_size_limit;
ok( $valid && !defined( $limit ), 'Unlimited mode passes defensive validation' );

for my $framing ( qw( fixed chunked ) )
{
    my $wire = $framing eq 'fixed'
        ? response( [ 'Content-Type: text/plain', "Content-Length: $size", 'Connection: close' ], $data )
        : response( [ 'Content-Type: text/plain', 'Transfer-Encoding: chunked', 'Connection: close' ], chunked( $data ) );
    fixture( $wire, { max_size => 4_294_967_295 }, sub
    {
        my( $ua, $url ) = @_;
        my $number = $ua->max_size;
        $number += 1;
        no warnings 'HTTP::Promise';
        ok( !defined( $ua->get( $url ) ), "$framing reader rejects a mutated limit" );
        like( "" . $ua->error, qr/Invalid max_size/, 'Reader propagates the validation error' );
    });
}

# A rejected field must not become a successful request with missing headers.
# NOTE: Header errors propagate through the client
subtest 'Header errors propagate through the client' => sub
{
    require IO::Select;
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Listen    => 1,
        Proto     => 'tcp'
    ) or BAIL_OUT( "Cannot listen: $!" );
    my $url = 'http://127.0.0.1:' . $listener->sockport . '/';
    my $client = HTTP::Promise->new(
        accept_encoding   => 'none',
        auto_switch_https => 0,
        ext_vary          => 0,
        proxy             => undef,
        timeout           => 2,
        use_promise       => 0,
    ) || BAIL_OUT( HTTP::Promise->error );
    no warnings 'HTTP::Promise';
    my $req = $client->prepare( GET => $url, Clear => 'value' );
    ok( defined( $req ), 'Ordinary field matching a method name is accepted' );
    is( $req->header( 'Clear' ), 'value', 'Field is not interpreted as a method' );
    ok( $req->headers->exists( 'Host' ), 'Default headers survive replacement' );
    $req = $client->prepare( GET => $url, 'Bad Name' => 'value' );
    ok( !defined( $req ), 'Invalid field name prevents request construction' );
    like( $client->error->message, qr/Invalid HTTP header field name/, 'Construction error reaches client' );
    my $resp = $client->get( $url, 'X-Bad' => "a\0b" );
    ok( !defined( $resp ), 'Invalid header value prevents sending the request' );
    like( $client->error->message, qr/Invalid control character/, 'Serialisation error reaches client' );
    # If the connection was opened, it must have been closed without sending any bytes.
    if( IO::Select->new( $listener )->can_read(0) )
    {
        my $peer = $listener->accept || BAIL_OUT( "Cannot accept: $!" );
        my $received = IO::Select->new( $peer )->can_read(1) ? sysread( $peer, my $bytes, 4096 ) : undef;
        is( $received, 0, 'Peer receives EOF without request bytes' );
        close( $peer );
    }
    else
    {
        pass( 'No connection was opened' );
    }
    close( $listener );
};

done_testing();

__END__
