#!/usr/local/bin/perl
##----------------------------------------------------------------------------
## Mail Builder - t/14_inline_security.t
## Mail Builder: CVE-2026-149784 regression tests
##----------------------------------------------------------------------------
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    use Digest::SHA ();
    use Digest::MD5 ();
    use IO::Socket::INET ();
    use Module::Generic::File qw( tempdir );
    use POSIX ();
    use URI ();
    use URI::file ();
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;

BEGIN
{
    plan( skip_all => 'No supported HTML parser installed' ) unless( eval{ require HTML::Object::DOM; 1 } || eval{ require HTML::TreeBuilder; 1 } );
}

BEGIN
{
    use_ok( 'Mail::Make' ) or BAIL_OUT( 'Unable to load Mail::Make' );
};

no warnings 'Mail::Make';

sub inline_count
{
    my $mail = shift( @_ );
    return( scalar( grep{ $_->headers->get( 'Content-ID' ) } @{$mail->{_parts}} ) );
}

my $dir = tempdir( cleanup => 1 );
my $root = $dir->child( 'root' );
my $outside = $dir->child( 'root-other' );
mkdir( "$root", 0700 )    || BAIL_OUT( "Cannot create test directory: $!" );
mkdir( "$outside", 0700 ) || BAIL_OUT( "Cannot create test directory: $!" );
my $secret     = $outside->child( 'secret.txt' );
$secret->save( 'PRIVATE-TEST-DATA' ) || BAIL_OUT( 'Cannot create test fixture' );
my $file       = $root->child( 'asset.txt' );
$file->save( 'public' ) || BAIL_OUT( 'Cannot create test fixture' );
my $file_uri   = URI::file->new( "$file" )->as_string;
my $secret_uri = URI::file->new( "$secret" )->as_string;
my $base       = URI::file->new( "$root/" )->as_string;
my $page       = $root->child( 'page.html' );
$page->save( '<img src="asset.txt">' ) || BAIL_OUT( 'Cannot create test page' );
my $page_uri   = URI::file->new( "$page" )->as_string;

# NOTE: Local files require an explicit root and remain confined
subtest 'Local files require an explicit root and remain confined' => sub
{
    foreach my $url ( $file_uri, $secret_uri, "file:$secret", "file://localhost$secret" )
    {
        my $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => qq{<img src="$url">} ), 'Blocked file is non-fatal' );
        is( inline_count( $mail ), 0, 'No file embedded without opt-in' );
    }
    my $mail = Mail::Make->new( debug => $DEBUG );
    ok( $mail->html_to_inline( html => '<img src="asset.txt">', base_url => $base, file_root => "$root" ), 'Relative local asset accepted' );
    is( inline_count( $mail ), 1, 'One authorised file embedded' );
    my $exact = Mail::Make->new( debug => $DEBUG );
    ok( $exact->html_to_inline( html => '<img src="asset.txt">', base_url => $base, file_root => "$root", max_bytes => 6 ), 'File exactly at byte limit accepted' );
    is( inline_count( $exact ), 1, 'Exact size limit is inclusive' );
    foreach my $url ( $secret_uri, '../root-other/secret.txt', '%2e%2e/root-other/secret.txt', "file://localhost$file", "$file_uri%00.txt" )
    {
        my $m = Mail::Make->new( debug => $DEBUG );
        ok( $m->html_to_inline( html => qq{<img src="$url">}, base_url => $base, file_root => "$root" ), 'Rejected asset is non-fatal' );
        is( inline_count( $m ), 0, 'Outside or invalid file not embedded' );
    }
    SKIP:
    {
        my $link = $root->child( 'link.txt' );
        skip( 'Symbolic links unavailable', 2 ) unless( symlink( "$secret", "$link" ) );
        my $m = Mail::Make->new( debug => $DEBUG );
        ok( $m->html_to_inline( html => '<img src="link.txt">', base_url => $base, file_root => "$root" ), 'Symlink escape is non-fatal' );
        is( inline_count( $m ), 0, 'Symlink outside root is rejected' );
    }
    my $m = Mail::Make->new( debug => $DEBUG );
    ok( $m->html_to_inline( html => qq{<img src="$file_uri">}, base_url => 'https://example.test/', file_root => "$root" ), 'Mixed scheme is non-fatal' );
    is( inline_count( $m ), 0, 'HTTP base cannot authorise a file' );
    my $short_uri = Mail::Make->new( debug => $DEBUG );
    ok( $short_uri->html_to_inline( html => qq{<img src="file:$file">}, file_root => "$root" ), 'Single-slash file URI accepted only with opt-in' );
    is( inline_count( $short_uri ), 1, 'Single-slash URI uses the same local policy' );
    ok( !defined( Mail::Make->new( debug => $DEBUG )->url_to_inline( url => $page_uri ) ), 'Initial file page also requires opt-in' );
    ok( Mail::Make->new( debug => $DEBUG )->url_to_inline( url => $page_uri, file_root => "$root" ), 'Initial file page accepted with opt-in' );
    ok( !defined( Mail::Make->new( debug => $DEBUG )->url_to_inline( url => $secret_uri, file_root => "$root" ) ), 'Initial page outside root rejected' );
    ok( !defined( Mail::Make->new( debug => $DEBUG )->html_to_inline( html => '<p>test</p>', file_root => '' ) ), 'Empty root rejected' );
    ok( !defined( Mail::Make->new( debug => $DEBUG )->url_to_inline( url => $page_uri, file_root => "$root", max_bytes => 4 ) ), 'Page byte limit enforced' );
    my $limited = Mail::Make->new( debug => $DEBUG );
    ok( $limited->html_to_inline( html => '<img src="asset.txt">', base_url => $base, file_root => "$root", max_bytes => 5 ), 'Oversized asset is non-fatal' );
    is( inline_count( $limited ), 0, 'Oversized file not embedded' );
    my $reuse = Mail::Make->new( debug => $DEBUG );
    ok( $reuse->html_to_inline( html => qq{<img src="$file_uri">}, file_root => "$root" ), 'First call authorised' );
    ok( $reuse->html_to_inline( html => qq{<img src="$file_uri">} ), 'Second call with no authorisation is non-fatal' );
    is( inline_count( $reuse ), 1, 'Previously fetched file not reused under a weaker policy' );
};

# NOTE: HTTP origin, redirects, limits and persistent cache
subtest 'HTTP origin, redirects, limits and persistent cache' => sub
{
    SKIP:
    {
        unless( eval{ require LWP::UserAgent; require HTTP::Response; 1 } )
        {
            skip( 'LWP::UserAgent unavailable', 40 );
        }
        # This subtest mocks LWP specifically, even when HTTP::Promise is installed.
        my $load_class = Mail::Make->can( '_load_class' );
        no warnings qw( redefine once );
        local *Mail::Make::_load_class = sub
        {
            return if( $_[1] eq 'HTTP::Promise' );
            goto &$load_class;
        };
        my @requests;
        my @headers;
        my $cache_mode = 0;
        local *LWP::UserAgent::simple_request = sub
        {
            my( $ua, $req ) = @_;
            push( @requests, $req->uri->as_string );
            push( @headers, $req->headers->header( 'If-None-Match' ) );
            my $path = $req->uri->path;
            return( HTTP::Response->new( 302, 'Redirect', [ Location => 'https://other.test/private' ] ) ) if( $path eq '/cross' );
            return( HTTP::Response->new( 302, 'Redirect', [ Location => $file_uri ] ) ) if( $path eq '/file' );
            return( HTTP::Response->new( 302, 'Redirect', [ Location => '/loop' ] ) ) if( $path eq '/loop' );
            return( HTTP::Response->new( 302, 'Redirect', [ Location => '/sub/page.html' ] ) ) if( $path eq '/redirect' );
            return( HTTP::Response->new( 200, 'OK', [ 'Content-Type' => 'text/html' ], '<img src="image.txt">' ) ) if( $path eq '/sub/page.html' );
            return( HTTP::Response->new( 200, 'OK', [ 'Content-Type' => 'text/plain', 'Client-Aborted' => 'max_size' ], 'short' ) ) if( $path eq '/aborted' );
            return( HTTP::Response->new( 200, 'OK', [ 'Content-Type' => 'text/plain' ], '0123456789' ) ) if( $path eq '/large' );
            return( HTTP::Response->new( 200, 'OK', [ 'Content-Encoding' => 'gzip' ], 'encoded' ) ) if( $path eq '/encoded' );
            return( HTTP::Response->new( 404, 'Not found' ) ) if( $path eq '/missing' );
            return( HTTP::Response->new( 304, 'Not modified' ) ) if( $path eq '/cached.txt' && $cache_mode );
            return( HTTP::Response->new( 200, 'OK', [ 'Content-Type' => 'text/plain', ETag => '"fixture"' ], 'public' ) );
        };
        SKIP:
        {
            # Use an actual older installation rather than alter the HTTP::Promise namespace.
            skip( 'A loadable HTTP::Promise version older than v0.7.7 is required', 4 ) unless( eval{ require HTTP::Promise; 1 } && !eval{ HTTP::Promise->VERSION( 'v0.7.7' ); 1 } );
            local *Mail::Make::_load_class = $load_class;
            ok( exists( $INC{'HTTP/Promise.pm'} ), 'Obsolete HTTP::Promise already loaded' );
            my $old = Mail::Make->new( debug => $DEBUG );
            ok( $old->html_to_inline( html => '<img src="/asset">', base_url => 'https://example.test/' ), 'Obsolete loaded HTTP transport falls back to LWP' );
            is_deeply( \@requests, [ 'https://example.test/asset' ], 'LWP performs the request' );
            is( inline_count( $old ), 1, 'Asset retrieved through LWP' );
            @requests = ();
            @headers = ();
        }
        my $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => '<img src="https://example.test/asset">' ), 'HTTP without base is non-fatal' );
        is( scalar( @requests ), 0, 'No HTTP request without trusted base' );
        my $html = '<body background="//other.test/background"><img src="/asset"><img src="https://EXAMPLE.test:443/second"><img src="https://other.test/asset"><img src="http://example.test/downgrade"><img src="https://example.test:444/port"><img src="https://example.test@other.test/creds"><img src="ftp://example.test/asset"><img src="https://example.test.evil.test/asset"><link rel="stylesheet" href="//other.test/style.css"></body>';
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => $html, base_url => 'https://example.test/', embed_css => 1 ), 'Mixed origins processed' );
        is( scalar( @requests ), 2, 'Only matching scheme, host and port contacted' );
        is( inline_count( $mail ), 2, 'Only authorised assets embedded' );
        @requests = ();
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => '<img src="https://other.test/image">', base_url => 'https://example.test/', allowed_origins => [ 'https://other.test' ] ), 'Explicit CDN origin accepted' );
        is_deeply( \@requests, [ 'https://other.test/image' ], 'Explicit origin contacted' );
        @requests = ();
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => '<img src="/cross"><img src="/file">', base_url => 'https://example.test/', file_root => "$root" ), 'Forbidden redirects are non-fatal' );
        is_deeply( \@requests, [ 'https://example.test/cross', 'https://example.test/file' ], 'Neither forbidden redirect followed' );
        is( inline_count( $mail ), 0, 'No forbidden redirect content embedded' );
        @requests = ();
        ok( !defined( Mail::Make->new( debug => $DEBUG )->url_to_inline( url => 'https://example.test/cross', allowed_origins => [ 'https://other.test' ] ) ), 'Initial page cannot redirect to an additional asset origin' );
        is( scalar( @requests ), 1, 'Only initial page requested' );
        @requests = ();
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->url_to_inline( url => 'https://example.test/redirect' ), 'Same-origin page redirect succeeds' ) or diag( $mail->error );
        is_deeply( \@requests, [ 'https://example.test/redirect', 'https://example.test/sub/page.html', 'https://example.test/sub/image.txt' ], 'Relative asset uses final page URL' );
        @requests = ();
        ok( !defined( Mail::Make->new( debug => $DEBUG )->url_to_inline( url => 'https://example.test/loop' ) ), 'Redirect loop rejected' );
        is( scalar( @requests ), 6, 'Initial request and at most five redirects' );
        @requests = ();
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => '<img src="/missing"><img src="/missing"><img src="/asset"><img src="/asset"><img src="/third">', base_url => 'https://example.test/', max_assets => 2 ), 'Asset limit non-fatal' );
        is_deeply( \@requests, [ 'https://example.test/missing', 'https://example.test/asset' ], 'Failed and repeated URLs cannot bypass count limit' );
        is( inline_count( $mail ), 1, 'Duplicate asset shares one part' );
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => '<img src="/large"><img src="/aborted">', base_url => 'https://example.test/', max_bytes => 6 ), 'Oversized and aborted responses are non-fatal' );
        is( inline_count( $mail ), 0, 'Oversized or truncated content never embedded' );
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => '<img src="/encoded">', base_url => 'https://example.test/' ), 'Encoded response is non-fatal' );
        is( inline_count( $mail ), 0, 'Encoded response is not embedded' );
        ok( !defined( Mail::Make->new( debug => $DEBUG )->html_to_inline( html => '<p>test</p>', max_assets => 0 ) ), 'Invalid limit rejected' );
        ok( !defined( Mail::Make->new( debug => $DEBUG )->html_to_inline( html => '<p>test</p>', allowed_origins => [ 'https://other.test/path' ] ) ), 'Allowlist entries must be origins' );
        my $cache = $dir->child( 'cache' );
        mkdir( "$cache", 0700 ) || BAIL_OUT( "Cannot create cache: $!" );
        my $url = 'https://example.test/cached.txt';
        my $legacy = $cache->child( Digest::MD5::md5_hex( $url ) . '.txt' );
        $legacy->save( 'old unsafe cache' );
        $legacy->parent->child( $legacy->basename . '.json' )->unload_json( { etag => '"old"' } );
        my $old = $cache->child( 'hti-v1-' . Digest::SHA::sha256_hex( $url ) . '.txt' );
        $old->save( 'old response with unknown encoding' );
        $old->parent->child( $old->basename . '.json' )->unload_json( { etag => '"v1"' } );
        my $opts = { html => '<img src="/cached.txt">', base_url => 'https://example.test/', cache_dir => "$cache" };
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( $opts ), 'Direct response cached' );
        is( $headers[-1], undef, 'Legacy cache entry not consulted' );
        my $cached = $cache->child( 'hti-v2-' . Digest::SHA::sha256_hex( $url ) . '.txt' );
        ok( $cached->exists, 'New cache namespace used' );
        $cache_mode = 1;
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( $opts ), '304 uses authorised cache entry' );
        is( $headers[-1], '"fixture"', 'Conditional request uses new ETag' );
        is( inline_count( $mail ), 1, 'Cached body embedded' );
        @requests = ();
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( html => qq{<img src="$url">}, base_url => 'https://other.test/', cache_dir => "$cache" ), 'Forbidden cache lookup is non-fatal' );
        is( scalar( @requests ), 0, 'Unauthorised cached URL not requested' );
        is( inline_count( $mail ), 0, 'Unauthorised cached content not embedded' );
        $mail = Mail::Make->new( debug => $DEBUG );
        ok( $mail->html_to_inline( { %$opts, max_bytes => 5 } ), 'Oversized cached resource is non-fatal' );
        is( inline_count( $mail ), 0, 'Cached body obeys current byte limit' );
    }
};

foreach my $transport ( qw( LWP HTTP::Promise ) )
{
    # NOTE: Actual $transport transport on loopback
    subtest "Actual $transport transport on loopback" => sub
    {
        SKIP:
        {
            if( $transport eq 'HTTP::Promise' )
            {
                unless( eval{ require HTTP::Promise; HTTP::Promise->VERSION( 'v0.7.7' ); 1 } )
                {
                    skip( 'HTTP::Promise v0.7.7 unavailable', 14 );
                }
            }
            else
            {
                unless( eval{ require LWP::UserAgent; 1 } )
                {
                    skip( 'LWP::UserAgent unavailable', 14 );
                }
            }
            my $load_class = Mail::Make->can( '_load_class' );
            no warnings qw( redefine once );
            local *Mail::Make::_load_class = sub
            {
                return if( $transport eq 'LWP' && $_[1] eq 'HTTP::Promise' );
                # A successful preferred-transport test must not silently use LWP.
                return if( $transport eq 'HTTP::Promise' && $_[1] eq 'LWP::UserAgent' );
                goto &$load_class;
            };
            local $ENV{http_proxy} = 'http://127.0.0.1:1';
            local $ENV{HTTP_PROXY} = $ENV{http_proxy};
            local $ENV{no_proxy} = '';
            local $ENV{NO_PROXY} = '';
            my $server = IO::Socket::INET->new(
                LocalAddr   => '127.0.0.1',
                LocalPort   => 0,
                Listen      => 5,
                ReuseAddr   => 1,
            );
            unless( $server )
            {
                skip( "Loopback socket unavailable: $!", 14 );
            }
            my $origin = 'http://127.0.0.1:' . $server->sockport;
            my $pid = fork();
            if( !defined( $pid ) )
            {
                skip( "fork unavailable: $!", 14 );
            }
            if( !$pid )
            {
                local $SIG{ALRM} = sub{ POSIX::_exit(1); };
                local $SIG{PIPE} = 'IGNORE';
                alarm(15);
                while( my $client = $server->accept )
                {
                    my $request = <$client> // '';
                    my $etag;
                    while( my $line = <$client> )
                    {
                        last if( $line =~ /\A\r?\n\z/ );
                        $etag = $1 if( $line =~ /\AIf-None-Match:[ \t]*(.*?)\r?\n\z/i );
                    }
                    my( $path ) = $request =~ /\AGET (\S+) HTTP\//;
                    $path //= '';
                    my( $status, $headers, $body ) = ( '200 OK', 'Content-Type: text/plain', 'public' );
                    if( $path eq '/chunked' )
                    {
                        print $client "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n6\r\npublic\r\n0\r\n\r\n";
                        close( $client );
                        next;
                    }
                    if( $path eq '/redirect' )
                    {
                        ( $status, $headers, $body ) = ( '302 Found', 'Location: /page', '' );
                    }
                    elsif( $path eq '/page' )
                    {
                        ( $headers, $body ) = ( 'Content-Type: text/html', '<img src="/asset">' );
                    }
                    elsif( $path eq '/large' )
                    {
                        $body = 'x' x 131072;
                    }
                    elsif( $path eq '/encoded' )
                    {
                        ( $headers, $body ) = ( "Content-Type: text/plain\r\nContent-Encoding: gzip", 'encoded' );
                    }
                    elsif( $path eq '/cached.txt' )
                    {
                        if( defined( $etag ) && $etag eq '"loopback"' )
                        {
                            ( $status, $headers, $body ) = ( '304 Not Modified', 'ETag: "loopback"', '' );
                        }
                        else
                        {
                            ( $headers, $body ) = ( "Content-Type: text/plain\r\nETag: \"loopback\"", 'public' );
                        }
                    }
                    elsif( $path eq '/cross' )
                    {
                        ( $status, $headers, $body ) = ( '302 Found', 'Location: http://127.0.0.1:1/forbidden', '' );
                    }
                    print $client "HTTP/1.1 $status\r\n$headers\r\nContent-Length: " . length( $body ) . "\r\nConnection: close\r\n\r\n$body";
                    close( $client );
                }
                POSIX::_exit(0);
            }
            close( $server );
            my $mail = Mail::Make->new( debug => $DEBUG );
            my @body_warnings;
            {
                local $SIG{__WARN__} = sub
                {
                    push( @body_warnings, @_ ) if( $_[0] =~ /uninitialized value.*in string.*Mail\/Make\.pm/ );
                    warn( @_ );
                };
                ok( $mail->url_to_inline( url => "$origin/redirect" ), 'Real same-origin redirect and page retrieval succeed' ) or diag( $mail->error );
            }
            is( scalar( @body_warnings ), 0, 'Empty redirect body does not produce a stringification warning' );
            is( inline_count( $mail ), 1, 'Real HTTP asset embedded' );
            $mail = Mail::Make->new( debug => $DEBUG );
            ok( $mail->html_to_inline( html => '<img src="/large"><img src="/cross">', base_url => "$origin/", max_bytes => 64 ), 'Real oversized body and cross-port redirect are non-fatal' );
            is( inline_count( $mail ), 0, 'Neither oversized body nor cross-port redirect is embedded' );
            $mail = Mail::Make->new( debug => $DEBUG );
            ok( $mail->html_to_inline( html => '<img src="/chunked">', base_url => "$origin/", max_bytes => 6 ), 'Real chunked body retrieved' );
            is( inline_count( $mail ), 1, 'Chunked body at the limit embedded' );
            $mail = Mail::Make->new( debug => $DEBUG );
            ok( $mail->html_to_inline( html => '<img src="/chunked">', base_url => "$origin/", max_bytes => 5 ), 'Oversized chunked body is non-fatal' );
            is( inline_count( $mail ), 0, 'Oversized chunked body not embedded' );
            $mail = Mail::Make->new( debug => $DEBUG );
            ok( $mail->html_to_inline( html => '<img src="/encoded">', base_url => "$origin/" ), 'Real encoded response is non-fatal' );
            is( inline_count( $mail ), 0, 'Real encoded response is not embedded' );
            my $cache = $dir->child( $transport eq 'LWP' ? 'cache-lwp' : 'cache-promise' );
            mkdir( "$cache", 0700 ) || BAIL_OUT( "Cannot create test cache: $!" );
            my $policy = { base_url => "$origin/", cache_dir => "$cache" };
            $mail = Mail::Make->new( debug => $DEBUG );
            $mail->_hti_policy( $policy ) || BAIL_OUT( $mail->error );
            my $first = $mail->_hti_fetch( "$origin/cached.txt", $policy );
            is( defined( $first ) ? $first->{data} : undef, 'public', 'Real response cached' ) or diag( $mail->error );
            my $cache_file = $cache->child( 'hti-v2-' . Digest::SHA::sha256_hex( "$origin/cached.txt" ) . '.txt' );
            # Change only the authorised cache body to distinguish a 304 from a fresh 200 response.
            $cache_file->save( 'cached' ) || BAIL_OUT( 'Cannot update test cache fixture' );
            my $second = $mail->_hti_fetch( "$origin/cached.txt", $policy );
            is( defined( $second ) ? $second->{data} : undef, 'cached', 'Real conditional request reuses the cached body' ) or diag( $mail->error );
            my $meta = $cache->child( $cache_file->basename . '.json' )->load_json;
            is( defined( $meta ) ? $meta->{etag} : undef, '"loopback"', 'Real ETag retained in cache metadata' );
            kill( 'TERM', $pid );
            waitpid( $pid, 0 );
        }
    };
}

done_testing();

__END__
