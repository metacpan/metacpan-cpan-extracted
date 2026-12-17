#!/usr/bin/perl
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    # Register the warning category before the runtime module load.
    warnings::register_categories( 'HTTP::Promise' );
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    use B ();
    use ExtUtils::MakeMaker ();
    use Scalar::Util qw( refaddr weaken isweak );
    use Storable ();
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;

# The third-party class is optional, but must remain untouched if installed.
my $foreign  = eval{ require HTTP::Headers; 1 };
my %original = $foreign ? map{ $_ => HTTP::Headers->can( $_ ) } qw( new header scan clear clone remove_header ) : ();
my $before   = $foreign ? HTTP::Headers->new( Location => '/page' ) : undef;
my $fast     = eval{ require HTTP::Headers::Fast; 1 };
my %fast_original = $fast ? map{ $_ => HTTP::Headers::Fast->can( $_ ) } qw( new header scan ) : ();

# Capture the foreign implementations before loading our header backend.
require_ok( 'HTTP::Promise::Headers' ) || BAIL_OUT( 'Unable to load HTTP::Promise::Headers' );
require_ok( 'HTTP::Promise::Message' ) || BAIL_OUT( 'Unable to load HTTP::Promise::Message' );
my $class = 'HTTP::Promise::Headers';
no warnings 'once';
local $HTTP::Promise::Headers::DEBUG = $DEBUG if( $DEBUG );
my $pure  = do{ no warnings 'once'; $HTTP::Promise::IsPurePerl };
my $cv    = B::svref_2object( $class->can( '_header_key' ) );
is( !!$cv->XSUB, !$pure, 'Selected backend is actually used' );
is( $pure, 1, 'Forced pure-Perl mode' ) if( $ENV{PERL_HTTP_PROMISE_PP} );
ok( !$pure, 'Native backend required' ) if( $ENV{PERL_HTTP_PROMISE_EXPECT_XS} );
ok( !$INC{'HTTP/XSHeaders.pm'}, 'HTTP::XSHeaders has not been loaded' );
is( MM->parse_version( 'lib/HTTP/Promise.pm' ), do{ no warnings 'once'; $HTTP::Promise::Loader::VERSION }, 'Shared library and distribution versions match' );
my $h = $class->new( Foo => '', Foo => '0', 'Content_Type' => 'text/plain' );
if( !isa_ok( $h, 'Module::Generic' ) )
{
    diag( "Error instantiating a $class object: ", $class->error );
}
is_deeply( [ $h->header( 'foo' ) ], [ '', '0' ], 'Empty and zero are separate values' );
is( scalar( $h->header( 'FOO' ) ), ', 0', 'Scalar joins even empty leading values' );
is( $h->header( 'content-type' ), 'text/plain', 'Case and underscore normalisation' );
is_deeply( [ $h->header_field_names ], [ 'Content-Type', 'Foo' ], 'Established field ordering' );
is_deeply( $h->psgi_flatten_without_sort, [ Foo => '', Foo => '0', 'Content-Type' => 'text/plain' ], 'Insertion order is retained' );
my @old = $h->header( Foo => [ 'a', 'b' ] );
is_deeply( \@old, [ '', '0' ], 'Setter returns previous values' );
$h->header( Foo => 'one', FOO => 'two' );
is_deeply( [ $h->header( 'foo' ) ], [ 'one', 'two' ], 'Repeated normalised names accumulate within a setter call' );
my @sparse;
$sparse[2] = 'x';
$sparse[4] = '0';
$h->header( Foo => \@sparse );
is_deeply( [ $h->header( 'Foo' ) ], [ 'x', '0' ], 'Sparse arrays are safe' );
$h->header( Foo => [ 'a', undef, 'b' ] );
is_deeply( [ $h->header( 'Foo' ) ], [ 'a', 'b' ], 'Undefined array members are ignored' );
my $cycle = [];
push( @$cycle, $cycle );
ok( !$h->header( Foo => $cycle ), 'Circular value arrays are rejected' );
is_deeply( [ $h->header( 'Foo' ) ], [ 'a', 'b' ], 'Failed update leaves existing field intact' );
@$cycle = ();
my $nested = 'value';
$nested = [$nested] for( 1..65 );
ok( !$h->push_header( Foo => $nested ), 'Excessively nested value array rejected' );
for my $bad ( "X\0Injected", "X\r\nInjected", 'two words', "\x{3042}" )
{
    no warnings 'HTTP::Promise';
    ok( !$h->header( $bad => 'x' ), 'Invalid name rejected by header' );
    ok( !$h->push_header( $bad => 'x' ), 'Invalid name rejected by push_header' );
    ok( !$h->init_header( $bad => 'x' ), 'Invalid name rejected by init_header' );
    local $SIG{__WARN__} = sub{};
    ok( !defined( $class->new( $bad => 'x' ) ), 'Invalid name rejected by constructor' );
}

$h->clear;
$h->push_header( A => [ ( 'x' ) x 65537 ] );
is( scalar( $h->remove_header( 'A' ) ), 65537, 'More than 65535 values safely stored and removed' );
$h->push_header( map{ ( "X-$_", $_ ) } 1..65537 );
is( scalar( $h->header_field_names ), 65537, 'More than 65535 distinct fields safely stored' );
$h->clear;
is( scalar( $h->header_field_names ), 0, 'Large store released' );

for my $operation (qw( clear remove replace undef ))
{
    my $obj = bless( {}, 'Local::HeaderValue' );
    my $weak = $obj;
    weaken( $weak );
    $h->header( A => $obj );
    undef( $obj );
    ok( defined( $weak ), "$operation: value retained while stored" );
    if( $operation eq 'clear' )
    {
        $h->clear;
    }
    elsif( $operation eq 'remove' )
    {
        $h->remove_header( 'A' );
    }
    elsif( $operation eq 'replace' )
    {
        $h->header( A => 'new' );
    }
    else
    {
        $h->header( A => undef );
    }
    ok( !defined( $weak ), "$operation: removed value released" );
}
{
    my $obj = bless( {}, 'Local::HeaderValue' );
    my $weak = $obj;
    weaken( $weak );
    $h->header( A => $obj );
    undef( $obj );
    my @removed = $h->remove_header( 'A' );
    ok( defined( $weak ), 'Returned value survives removal' );
    @removed = ();
    ok( !defined( $weak ), 'Returned value released by caller' );
}

$h->clear;
$h->header( A => "one\r\n\r\ntwo", B => "\rthree", C => '' );
is( $h->as_string, "A: one\r\n two\r\nB: \r\n three\r\nC: \r\n", 'No injected empty line; normalise bare CR' );
$h->header( A => "\x{3042}" );
my $wire = $h->as_string;
ok( !utf8::is_utf8( $wire ), 'Wire format is bytes' );
like( $wire, qr/\xe3\x81\x82/, 'Unicode value encoded once' );
$h->header( A => "a\0b" );
ok( !$h->as_string, 'NUL is rejected rather than silently truncated' );
$h->clear;
$h->header( A => 1, B => 2 );
my @seen;
$h->scan(sub{ push( @seen, @_ ); $h->clear });
is_deeply( \@seen, [ A => 1, B => 2 ], 'Reentrant scan uses a snapshot' );

my $shared = bless( { a => 1 }, 'Local::HeaderValue' );
$h->header( A => $shared );
$h->{shared_test} = $shared;
$h->{weak_test} = $h;
weaken( $h->{weak_test} );
my $copy = $h->clone;
ok( defined( $copy ), 'Clone succeeds' );
is( refaddr( $copy->header( 'A' ) ), refaddr( $copy->{shared_test} ), 'Header and attribute aliases preserved by clone' );
isnt( refaddr( $copy->header( 'A' ) ), refaddr( $shared ), 'Clone owns an independent referent' );
is( refaddr( $copy->{weak_test} ), refaddr( $copy ), 'Clone weak self-reference points to clone' );
ok( isweak( $copy->{weak_test} ), 'Weak reference remains weak' );
$copy->header( A => 3 );
is( refaddr( $h->header( 'A' ) ), refaddr( $shared ), 'Original unaffected by mutation' );
$h = $class->new( Z => 1, Location => '/page', Foo => [ 2, 3 ] );
$h->default_type( 'text/plain' );
my $restored = Storable::thaw( Storable::freeze( $h ) );
is_deeply( $restored->psgi_flatten_without_sort, $h->psgi_flatten_without_sort, 'Storable round-trip preserves fields and insertion order' );
is( $restored->default_type, 'text/plain', 'Storable round-trip preserves attributes' );
my( $saved_class, $saved_attrs ) = $h->FREEZE( 'CBOR' );
ok( !exists( $saved_attrs->{_header_fields} ), 'Serialised data does not contain internal store' );
my $legacy = $class->THAW( 'CBOR', $class, { _headers_to_restore => [ A => [ 1, 2 ] ], default_type => 'text/html' } );
is_deeply( [ $legacy->header( 'A' ) ], [ 1, 2 ], 'Old wire representation accepted' );
is( $legacy->default_type, 'text/html', 'Old Perl attributes restored' );
$h->content_type( 'text/plain; charset=utf-8' );
is( scalar( $h->content_type_charset ), 'UTF-8', 'Charset accessor retains its scalar contract' );
is_deeply( [ $h->content_type_charset ], [ 'text/plain', 'UTF-8' ], 'Charset accessor retains its list contract' );

SKIP:
{
    skip( 'HTTP::Headers not installed', 16 ) if( !$foreign );
    for my $method ( sort( keys( %original ) ) )
    {
        is( refaddr( HTTP::Headers->can( $method ) ), refaddr( $original{$method} ), "Foreign $method unchanged" );
    }
    is( $before->header( 'Location' ), '/page', 'Foreign object created before load is intact' );
    my $after = HTTP::Headers->new( Location => '/next', 'Set-Cookie' => ['a=1','b=2'] );
    is( $after->header( 'Location' ), '/next', 'Foreign object created after load is intact' );
    my $converted = $class->new( $after );
    isa_ok( $converted, $class );
    is_deeply( [ $converted->header( 'Set-Cookie' ) ], [ 'a=1', 'b=2' ], 'Foreign multiple values copied' );
    $converted->header( Location => '/changed' );
    is( $after->header( 'Location' ), '/next', 'Foreign source not mutated' );
    is( ref( $after ), 'HTTP::Headers', 'Foreign class is not replaced' );
    my $msg = HTTP::Promise::Message->new( $after );
    isa_ok( $msg->headers, $class, 'Message constructor converts foreign headers' );
    is( $msg->headers->header( 'Location' ), '/next', 'Message constructor retains header value' );
    $msg->headers( $after );
    isa_ok( $msg->headers, $class, 'Message setter converts foreign headers' );
    is_deeply( [ $msg->headers->header( 'Set-Cookie' ) ], [ 'a=1', 'b=2' ], 'Message setter retains multiple values' );
}

SKIP:
{
    skip( 'HTTP::Headers::Fast not installed', 4 ) if( !$fast );
    foreach my $method ( sort( keys( %fast_original ) ) )
    {
        is( refaddr( HTTP::Headers::Fast->can( $method ) ), refaddr( $fast_original{$method} ), "Fast $method unchanged" );
    }
    is( HTTP::Headers::Fast->new( Location => '/fast' )->header( 'Location' ), '/fast', 'Fast headers still readable' );
}

SKIP:
{
    require Config;
    skip( 'Fork unavailable', 4 ) if( !$Config::Config{d_fork} );
    skip( 'LWP::UserAgent not installed', 4 ) if( !eval{ require LWP::UserAgent; 1 } );
    require IO::Socket::INET;
    require POSIX;
    my $server = IO::Socket::INET->new( LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, Proto => 'tcp' );
    skip( 'Loopback server unavailable', 4 ) if( !defined( $server ) );
    my $port = $server->sockport;
    my $pid = fork();
    if( !defined( $pid ) )
    {
        close( $server );
        skip( 'Fork failed', 4 );
    }
    if( !$pid )
    {
        local $SIG{ALRM} = sub{ POSIX::_exit(1) };
        alarm(10);
        my $sock = $server->accept;
        POSIX::_exit(1) if( !defined( $sock ) );
        while( defined( my $line = <$sock> ) ) { last if( $line =~ /\A\r?\n\z/ ); }
        print( $sock "HTTP/1.1 302 Found\r\nLocation: /next\r\nETag: \"fixture\"\r\nContent-Encoding: gzip\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" );
        close( $sock );
        close( $server );
        POSIX::_exit(0);
    }
    close( $server );
    my $ua = LWP::UserAgent->new( timeout => 5, max_redirect => 0, env_proxy => 0 );
    my $response = $ua->get( "http://127.0.0.1:$port/" );
    waitpid( $pid, 0 );
    is( $response->code, 302, 'Actual LWP request after header backend load' );
    is( $response->header( 'Location' ), '/next', 'Actual LWP Location readable' );
    is( $response->header( 'ETag' ), '"fixture"', 'Actual LWP ETag readable' );
    is( $response->header( 'Content-Encoding' ), 'gzip', 'Actual LWP Content-Encoding readable' );
}

{
    no warnings 'HTTP::Promise';
    my $msg = HTTP::Promise::Message->new;
    $msg->header( Bad => "a\0b" );
    my $wire = $msg->as_string;
    ok( !defined( $wire ), 'Invalid headers prevent message serialisation' );
    like( $msg->error->message, qr/Invalid control character/, 'Message propagates the header error' );
}

done_testing();

__END__
