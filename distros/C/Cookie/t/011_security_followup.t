#!perl
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use Test::More;
    use Config;
    use Digest::SHA qw( hmac_sha256 );
    use File::Temp qw( tempdir );
    use HTTP::Request;
    use HTTP::Response;
    use LWP::UserAgent ();
    use MIME::Base64 qw( encode_base64 );
    use URI::Escape ();
};

BEGIN
{
    use_ok( 'Cookie' ) || BAIL_OUT( 'Unable to load Cookie' );
    use_ok( 'Cookie::Domain' ) || BAIL_OUT( 'Unable to load Cookie::Domain' );
    use_ok( 'Cookie::Jar' ) || BAIL_OUT( 'Unable to load Cookie::Jar' );
};

use strict;
use warnings;

my $dir = tempdir( CLEANUP => 1 );

sub receive
{
    my( $jar, $uri, $header ) = @_;
    my $resp = HTTP::Response->new( 200, 'OK', [ 'Set-Cookie' => $header ] );
    $resp->request( HTTP::Request->new( GET => $uri ) );
    return( $jar->extract( $resp ) );
}

sub request_cookie
{
    my( $jar, $uri ) = @_;
    my $req = HTTP::Request->new( GET => $uri );
    $jar->add_request_header( $req ) || BAIL_OUT( $jar->error );
    return( $req->header( 'Cookie' ) // '' );
}

sub read_file
{
    my( $file, $mode ) = @_;
    open( my $fh, $mode || '<:raw', $file ) || BAIL_OUT( "$file: $!" );
    my $data = do{ local $/; <$fh> };
    close( $fh ) || BAIL_OUT( "$file: $!" );
    return( $data );
}

# Report items 1 and 3: literal cookie names on every HTTP parsing path.
# NOTE: Literal names and value decoding
subtest 'Literal names and value decoding' => sub
{
    my $j = Cookie::Jar->new( autosave => 0 );
    ok( $j->fetch( string => '%5F%5FHost-sid=other; __Host-sid=legit; 0=x' ), 'Fetch literal names' );
    is( '' . $j->get( '__Host-sid' )->value, 'legit', 'The protected name is not shadowed' );
    is( '' . $j->get( '%5F%5FHost-sid' )->value, 'other', 'Encoded-looking name remains distinct' );
    is( '' . $j->get( '0' )->value, 'x', 'Zero remains a valid name' );
    my $client = Cookie::Jar->new( autosave => 0 );
    ok( receive( $client, 'https://www.example.com/', 's%69d=a%2520b; Path=/' ), 'Extract literal Set-Cookie name' );
    ok( receive( $client, 'https://www.example.com/', 'sid=legit; Path=/' ), 'Store second distinct name' );
    is( '' . $client->get( 's%69d' )->value, 'a%20b', 'Value decoded exactly once' );
    is( '' . $client->get( 'sid' )->value, 'legit', 'Literal names do not merge' );
    my $header = request_cookie( $client, 'https://www.example.com/' );
    like( $header, qr/(?:\A|; )s%69d=a%2520b(?:;|\z)/, 'Literal percent sent without re-encoding' );
    like( $header, qr/(?:\A|; )sid=legit(?:;|\z)/, 'Other name retained' );
    my $c = $client->extract_one( 'a%62=%2525; Path=/' );
    is( '' . $c->name, 'a%62', 'extract_one preserves name' );
    is( '' . $c->value, '%25', 'extract_one decodes only the value' );
    $c = $client->add( 'b%63=a%2520b; Path=/' );
    is( '' . $c->name, 'b%63', 'add preserves name' );
    is( '' . $c->value, 'a%20b', 'add decodes only the value' );
    $c = Cookie->new( name => 'a%20b', value => '0' );
    is( $c->as_string, 'a%20b=0', 'Valid token is emitted literally' );
    $c = Cookie->new( name => 'a b', value => '0' );
    ok( !defined( $c->as_string ), 'Invalid name is not encoded into a different identity' );
    my @rv = $c->as_string;
    is( scalar( @rv ), 0, 'Invalid name returns an empty list' );
    ok( !defined( $client->extract_one( 'a b=1; Path=/' ) ), 'Invalid incoming token rejected' );
};

# Report item 2 and the original CVE-2026-149858.
# NOTE: LWP skips only unsafe records
subtest 'LWP skips only unsafe records' => sub
{
    my $j = Cookie::Jar->new( autosave => 0 );
    ok( receive( $j, 'https://www.example.com/', 'sid=first; Path=/' ), 'First safe cookie' );
    ok( receive( $j, 'https://other.example.org/', 'unsafe=a%3Bb; Path=/' ), 'Unrepresentable cookie' );
    ok( receive( $j, 'https://www.example.net/', 'sid=last; Path=/' ), 'Last safe cookie' );
    ok( $j->add( name => 'injection', value => "x\nSet-Cookie3: injected=1", domain => 'example.org', path => '/' ), 'Unrepresentable line break' );
    for my $encrypted ( 0, 1 )
    {
        my $file = "$dir/mixed-$encrypted.lwp";
        my $key = 'K' x 32;
        ok( $j->save_as_lwp( $file, encrypt => $encrypted, key => $key ), 'Mixed jar saved' ) || diag( $j->error );
        my $loaded = Cookie::Jar->new( autosave => 0 );
        ok( $loaded->load_as_lwp( $file, decrypt => $encrypted, key => $key ), 'Mixed jar reloaded' ) || diag( $loaded->error );
        is( $loaded->length, 2, 'Only the two safe cookies survive' );
        is( request_cookie( $loaded, 'https://www.example.com/' ), 'sid=first', 'First site preserved' );
        is( request_cookie( $loaded, 'https://www.example.net/' ), 'sid=last', 'Later site preserved' );
        is( request_cookie( $loaded, 'https://other.example.org/' ), '', 'Unsafe cookie absent' );
        ok( !$loaded->get( 'injected' ), 'No injected cookie' );
    }
};

# Report item 4.
# NOTE: Literal path boundary and default path
subtest 'Literal path boundary and default path' => sub
{
    my $j = Cookie::Jar->new( autosave => 0 );
    ok( receive( $j, 'https://example.com/admin/', 'adm=1; Path=/admin' ), 'Store path-scoped cookie' );
    for my $path ( '/admin', '/admin/', '/admin/users' )
    {
        is( request_cookie( $j, "https://example.com$path" ), 'adm=1', "Match $path" );
        ok( $j->get( 'adm', 'example.com', $path ), "Lookup matches $path" );
    }
    for my $path ( '/administrator', '/admin-old', '/admin%2Fusers', '/%61dmin', '/' )
    {
        is( request_cookie( $j, "https://example.com$path" ), '', "Reject $path" );
        ok( !$j->get( 'adm', 'example.com', $path ), "Lookup rejects $path" );
    }
    ok( receive( $j, 'https://example.com/a/b', 'default=1' ), 'Derive default path' );
    is( '' . $j->get( 'default' )->path, '/a', 'Default directory path' );
    is( '' . $j->extract_one( 'default=1', path => '/a/' )->path, '/a', 'Trailing slash excluded from default directory' );
    is( '' . $j->extract_one( 'default=1; Path=relative', path => '/a' )->path, '/', 'Invalid explicit path uses default' );
};

# Report item 5.
# NOTE: Max-Age precedence
subtest 'Max-Age precedence' => sub
{
    my $j = Cookie::Jar->new( autosave => 0 );
    my $uri = 'https://example.com/';
    ok( receive( $j, $uri, 'sid=old; Path=/; Max-Age=3600' ), 'Store existing cookie' );
    ok( receive( $j, $uri, 'sid=; Path=/; Max-Age=0; Expires=Fri, 01 Jan 2100 00:00:00 GMT' ), 'Max-Age=0 removes cookie despite future Expires' );
    is( $j->length, 0, 'Cookie removed from the jar' );
    is( request_cookie( $j, $uri ), '', 'Deleted cookie not sent' );
    ok( receive( $j, $uri, 'sid=new; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=3600; Path=/' ), 'Positive Max-Age overrides expired Expires' );
    is( request_cookie( $j, $uri ), 'sid=new', 'Positive Max-Age keeps cookie' );
    ok( receive( $j, $uri, 'sid=; Path=/; Max-Age=invalid; Expires=Thu, 01 Jan 1970 00:00:00 GMT' ), 'Invalid Max-Age falls back to Expires' );
    is( $j->length, 0, 'Expires fallback removes cookie' );
    my $c = $j->extract_one( 'sid=x; Max-Age=-1; Expires=Fri, 01 Jan 2100 00:00:00 GMT' );
    ok( $c->is_expired, 'extract_one gives Max-Age precedence' );
};

# Report item 6.
# NOTE: Name-bound versioned signatures
subtest 'Name-bound versioned signatures' => sub
{
    my $key = 'K' x 32;
    my $j = Cookie::Jar->new( autosave => 0 );
    for my $value ( '', '0', 'a.b', 'value%25', "A\0\xffB", '"quoted"' )
    {
        my $c = Cookie->new( name => 'theme', value => $value, sign => 1, key => $key );
        my $wire = $c->as_string;
        my $parsed = $j->parse( $wire )->[0]->{value};
        my $tag = encode_base64( hmac_sha256( 'Cookie signature S1' . pack( 'N', 5 ) . 'theme' . $value, $key ), '' );
        $tag =~ tr,+/,-_,;
        $tag =~ s/=+\z//;
        is( $parsed, "$value.S1-$tag", 'Independent HMAC calculation agrees' );
        my $in = Cookie->new( name => 'theme', value => $parsed, sign => 1, key => $key );
        ok( $in->is_valid, 'Valid signature accepted' );
        $in->name( 'session' );
        ok( !$in->is_valid, 'Same value and key cannot authenticate a different name' );
        $in->name( 'theme' );
        ok( !$in->is_valid( key => 'X' x 32 ), 'Wrong key rejected' );
        $in->value( 'x' . $parsed );
        ok( !$in->is_valid, 'Changed value rejected' );
        my $legacy = "$value." . encode_base64( hmac_sha256( $value, $key ), '' );
        $in->value( $legacy );
        ok( !$in->is_valid, 'Legacy value-only MAC rejected' );
    }
};

# Report items 7 and 8.
# NOTE: IDN errors and UTC fallback
subtest 'IDN errors and UTC fallback' => sub
{
    my $d = Cookie::Domain->new;
    my $bad = "b\x{fffe}d.example.com";
    my $rv;
    my $ok = eval{ $rv = $d->stat( $bad ); 1 };
    ok( $ok, 'Invalid IDN does not throw' );
    ok( !defined( $rv ), 'Invalid IDN returns undef' );
    isa_ok( scalar( $d->error ), 'Module::Generic::Exception' );
    my @rv = $d->stat( $bad );
    is( scalar( @rv ), 0, 'Invalid IDN returns empty list' );
    my $j = Cookie::Jar->new( autosave => 0 );
    $ok = eval{ $rv = $j->extract_one( 'a=1; Path=/', host => $bad ); 1 };
    ok( $ok && !defined( $rv ), 'extract_one propagates IDN error' );
    my $new = DateTime::Lite::TimeZone->can( 'new' );
    {
        no warnings 'redefine';
        local *DateTime::Lite::TimeZone::new = sub
        {
            my( $class, %args ) = @_;
            return if( ( $args{name} // '' ) eq 'local' );
            return( $new->( @_ ) );
        };
        ok( $d->save_as_json( "$dir/utc.json" ), 'Public suffix cache uses DateTime::Lite UTC fallback' ) || diag( $d->error );
        ok( $j->save( "$dir/utc-jar.json" ), 'Jar uses the same UTC fallback' ) || diag( $j->error );
    }
};

# Report item 9: complete file replacement and fork ownership.
# NOTE: Atomic snapshots and fork ownership
subtest 'Atomic snapshots and fork ownership' => sub
{
    for my $format ( 'json', 'lwp' )
    {
        my $file = "$dir/atomic.$format";
        my $j = Cookie::Jar->new( autosave => 0 );
        my $c = $j->add( name => 'sid', value => 'first', domain => 'example.com', path => '/' );
        my $save = $format eq 'json' ? 'save' : 'save_as_lwp';
        ok( $j->$save( $file ), "$format first snapshot saved" ) || diag( $j->error );
        is( ( stat( $file ) )[2] & 0777, 0600, "$format private permissions" );
        open( my $old, '<:raw', $file ) || BAIL_OUT( "$file: $!" );
        my $original = read_file( $file );
        $c->value( 'second' );
        ok( $j->$save( $file ), "$format replacement saved" ) || diag( $j->error );
        is( do{ local $/; <$old> }, $original, 'Already open reader sees complete old snapshot' );
        close( $old );
        isnt( read_file( $file ), $original, 'New readers see replacement' );
        my $before = read_file( $file );
        ok( !defined( $j->$save( $file, encrypt => 1, key => 'short' ) ), 'Failed encryption leaves snapshot intact' );
        is( read_file( $file ), $before, 'Existing bytes unchanged after failure' );
        SKIP:
        {
            skip( 'fork not available', 4 ) if( !$Config{d_fork} );
            my $parent = Cookie::Jar->new( autosave => 1, file => $file, type => $format );
            my $pid = fork();
            BAIL_OUT( "fork: $!" ) if( !defined( $pid ) );
            if( $pid == 0 )
            {
                $parent->get( 'sid' )->value( 'child' );
                # The inherited object must not save during destruction or END.
                undef( $parent );
                exit(0);
            }
            is( waitpid( $pid, 0 ), $pid, 'Child reaped' );
            is( $?, 0, 'Child exited normally' );
            is( read_file( $file ), $before, 'Child destruction cannot overwrite parent snapshot' );
            $parent->get( 'sid' )->value( 'parent' );
            ok( $parent->_autosave, 'Original process can autosave' );
        };
    }
};

# Report item 10. No network service is required.
# NOTE: Public suffix download validation
subtest 'Public suffix download validation' => sub
{
    my $file = "$dir/public_suffix_list.txt";
    my $valid = read_file( 'lib/Cookie/public_suffix_list.txt', '<:encoding(UTF-8)' );
    open( my $fh, '>:encoding(UTF-8)', $file ) || BAIL_OUT( "$file: $!" );
    print( $fh $valid );
    close( $fh );
    my $d = Cookie::Domain->new( file => Module::Generic::File::file( $file ) );
    my $original = read_file( $file );
    my $body;
    my $headers = {};
    no warnings 'redefine';
    local *LWP::UserAgent::get = sub
    {
        my $resp = HTTP::Response->new( 200, 'OK', [ 'Content-Type' => 'text/plain; charset=UTF-8', %$headers ], $body );
        $resp->request( HTTP::Request->new( GET => Cookie::Domain::URL() ) );
        return( $resp );
    };
    require Encode;
    for my $bad ( '<html>login</html>', '// ===BEGIN ICANN DOMAINS===', substr( $valid, 0, length( $valid ) - 40 ), $valid =~ s/^org$/org\nnot a valid rule/mr )
    {
        $body = Encode::encode( 'UTF-8', $bad );
        ok( !defined( $d->cron_fetch ), 'Invalid or incomplete list rejected' );
        is( read_file( $file ), $original, 'Live suffix list unchanged' );
        is( '' . $d->stat( 'www.example.co.uk' )->domain, 'example.co.uk', 'In-memory list unchanged' );
    }
    $body = Encode::encode( 'UTF-8', $valid );
    $headers = { 'Client-Aborted' => 'max_size' };
    ok( !defined( $d->cron_fetch ), 'Aborted response rejected' );
    is( read_file( $file ), $original, 'Aborted response leaves old list intact' );
    $headers = { ETag => '"valid-update"' };
    $body = Encode::encode( 'UTF-8', $valid . "\n// Regression test update\n" );
    ok( $d->cron_fetch, 'Complete valid list accepted' ) || diag( $d->error );
    like( read_file( $file ), qr/Regression test update/, 'Validated file published' );
    is( $d->meta->{etag}, 'valid-update', 'ETag updated after publication' );
    is( '' . $d->stat( 'www.example.co.uk' )->domain, 'example.co.uk', 'Updated list is usable' );
};

done_testing();

__END__
