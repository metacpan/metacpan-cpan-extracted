#!/usr/bin/perl
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    use Test::More;
    use HTTP::Promise::Headers;
    use Scalar::Util qw( refaddr );
};

use strict;
use warnings;

my $class = 'HTTP::Promise::Headers';
my $h = $class->new( A => 'original', { debug => 0 } );
BAIL_OUT( $class->error ) if( !defined( $h ) );
my $options = { debug => 1, default_type => 'text/plain' };
my $configured = $class->new( $options );
is( $configured->default_type, 'text/plain', 'Constructor applies non-header options' );
is( $configured->debug, 1, 'Constructor applies debug option' );
is_deeply( $options, { debug => 1, default_type => 'text/plain' }, 'Constructor does not modify caller options' );

for my $field (qw( Clear Clone Error Debug Fatal Default-Type Request-Timeout ))
{
    is( refaddr( $h->replace( $field => '0' ) ), refaddr( $h ), "replace $field returns self" );
    is( $h->header( lc( $field ) ), '0', "$field is an ordinary HTTP field" );
    is( $h->header( 'A' ), 'original', 'Unrelated field survives' );
}
is( $h->replace( Foo => '' )->header( 'Foo' ), '', 'Empty replacement succeeds' );
is( $h->replace( Foo => undef )->exists( 'Foo' ), 0, 'Removal succeeds' );
is( $h->replace( Foo => undef )->exists( 'Foo' ), 0, 'Removing an absent field succeeds' );
is( $h->header( Z => '0' ), undef, 'First insertion still returns undef' );
is( $h->header( Z => 'new' ), '0', 'Previous zero preserved' );
is( $h->header( Z => 'last', Y => 'new' ), undef, 'Return value belongs to last field' );
$h->header( '0' => '0' );
ok( $h->exists( '0' ), 'Zero is a valid header name' );
is( $h->max_age(0), 0, 'Set zero max-age' );
is( $h->header( 'Access-Control-Max-Age' ), 0, 'max_age writes a field' );
is( $h->max_age, 0, 'max_age reads zero' );
is( $h->x( 'Spip-Cache' => 3600 ), 3600, 'Set extension header' );
is( $h->x( 'spip-cache' ), 3600, 'Read extension header case-insensitively' );
is( $h->header( 'X-Spip-Cache' ), 3600, 'Getter does not overwrite the field' );
$h->x( 'SPIP-CACHE' => undef );
ok( !$h->exists( 'X-Spip-Cache' ), 'Remove extension header' );

my $cached = $class->new( Accept => 'text/html', 'Content-Type' => 'text/plain; charset=utf-8' );
is( "" . $cached->acceptables, 'text/html', 'Accept cache populated' );
$cached->replace( Accept => 'application/json' );
is( "" . $cached->acceptables, 'application/json', 'Accept cache invalidated by replacement' );
$cached->remove_header( 'Accept' );
ok( !defined( $cached->acceptables ), 'Accept cache invalidated by removal' );
is( $cached->charset, 'utf-8', 'Charset cache populated' );
$cached->replace( 'CONTENT_TYPE' => 'text/plain; charset=iso-8859-1' );
is( $cached->charset, 'iso-8859-1', 'Charset cache invalidated by replacement' );
$cached->type( 'text/html' );
is( $cached->type, 'text/html', 'Typed setter preserves type after invalidation' );
$cached->remove_header( 'Content-Type' );
ok( !defined( $cached->type ), 'Removed Content-Type does not return cached type' );
$cached->content_type( 'multipart/form-data; boundary=first' );
is( $cached->boundary, 'first', 'Boundary cache populated' );
$cached->replace( 'Content-Type' => 'multipart/form-data; boundary=second' );
is( $cached->boundary, 'second', 'Boundary cache invalidated by replacement' );
is( $cached->boundary( 'third' ), 'third', 'Boundary setter still works' );
is( $cached->multipart_boundary, 'third', 'Boundary setter updates wire field' );
$cached->content_type( 'text/plain' );
is( $cached->charset( 'utf-8' ), 'utf-8', 'Charset setter still works' );
is( $cached->content_type_charset, 'UTF-8', 'Charset setter updates wire field' );

{
    no warnings 'HTTP::Promise';
    my $bad = $class->new;
    my $rv = $bad->replace( 'Bad Name' => 1 );
    ok( !defined( $rv ), 'Invalid replacement returns undef' );
    like( $bad->error->message, qr/Invalid HTTP header field name/, 'Invalid replacement records an error' );
    my @rv = $bad->replace( 'Bad Name' => 1 );
    is_deeply( \@rv, [], 'Invalid replacement returns an empty list' );
    $rv = $bad->x( 'Bad Name' => 1 );
    ok( !defined( $rv ), 'Invalid extension name fails' );
    like( $bad->error->message, qr/Invalid HTTP header field name/, 'Invalid extension records an error' );
    my $cycle = [];
    push( @$cycle, $cycle );
    $bad->header( 'X-Example' => 'before' );
    $rv = $bad->x( Example => $cycle );
    ok( !defined( $rv ), 'Accessor propagates invalid value' );
    like( $bad->error->message, qr/Circular HTTP header value array/, 'Accessor records the actual error' );
    is( $bad->header( 'X-Example' ), 'before', 'Failed accessor leaves existing field unchanged' );
    $rv = $bad->init_header( Other => $cycle );
    ok( !defined( $rv ), 'Invalid init_header value returns undef' );
    like( $bad->error->message, qr/Circular HTTP header value array/, 'init_header records the actual error' );
    @$cycle = ();
    $bad->header( Bad => "a\0b" );
    my $wire = '';
    open( my $fh, '>', \$wire ) or BAIL_OUT( $! );
    $rv = $bad->print( $fh );
    ok( !defined( $rv ), 'Invalid wire data is not printed' );
    like( $bad->error->message, qr/Invalid control character/, 'Serialisation error preserved' );
    close( $fh );
    is( $wire, '', 'No header bytes written on failure' );
}

done_testing();

__END__
