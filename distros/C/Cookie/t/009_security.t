#!perl
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    use HTTP::Request;
    use HTTP::Response;
    use Module::Generic::File qw( tempdir );
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
    $DEBUG ||= 4 if( exists( $ENV{AUTOMATED_TESTING} ) );
};

BEGIN
{
    use_ok( 'Cookie' ) || BAIL_OUT( 'Unable to load Cookie' );
    use_ok( 'Cookie::Domain' ) || BAIL_OUT( 'Unable to load Cookie::Domain' );
    use_ok( 'Cookie::Jar' ) || BAIL_OUT( 'Unable to load Cookie::Jar' );
};

use strict;
use warnings;

my $dir = tempdir( cleanup => ( $DEBUG ? 0 : 1 ) );

sub receive
{
    my( $jar, $uri, $header, @extra ) = @_;
    my $resp = HTTP::Response->new( 200, 'OK', [ 'Set-Cookie' => $header, @extra ] );
    $resp->request( HTTP::Request->new( GET => $uri ) );
    return( $jar->extract( $resp ) );
}

sub request_cookie
{
    my( $jar, $uri ) = @_;
    my $req = HTTP::Request->new( GET => $uri );
    $jar->add_request_header( $req ) || die( $jar->error );
    return( $req->header( 'Cookie' ) // '' );
}

# NOTE: CVE-2026-149851: cookie prefixes
subtest 'CVE-2026-149851: cookie prefixes' => sub
{
    my $c = Cookie->new( name => '__Host-sid', value => 'v', path => '/' );
    is( $c->as_string, '__Host-sid=v; Path=/; Secure', 'Host prefix is preserved' );
    $c->domain( 'example.com' );
    ok( !defined( $c->as_string ), 'Host prefix forbids an explicit domain' );
    my $j = Cookie::Jar->new( autosave => 0 );
    ok( receive( $j, 'https://app.example.com/', '__Host-sid=bad; Path=/' ), 'Reject invalid prefixed cookie' );
    is( $j->length, 0, 'Missing Secure attribute' );
    ok( receive( $j, 'https://app.example.com/', '__Host-sid=good; Path=/; Secure; HttpOnly' ), 'Accept valid prefixed cookie' );
    is( request_cookie( $j, 'https://app.example.com/' ), '__Host-sid=good', 'Correct cookie name on the wire' );
    is( request_cookie( $j, 'http://app.example.com/' ), '', 'Secure cookie not sent over HTTP' );
};

# NPTE: CVE-2026-149852, 149853 and 149854: authenticated cookie encryption
subtest 'CVE-2026-149852, 149853 and 149854: authenticated cookie encryption' => sub
{
    plan skip_all => 'CryptX is not installed' unless( eval { require Cookie::Crypto; 1 } );
    my $key = 'K' x 32;
    my $c = Cookie->new( name => 'sid', value => 'private', encrypt => 1, sign => 1, key => $key, iv => 'I' x 16 );
    my $wire = $c->as_string;
    like( $wire, qr/^sid=C1\./, 'Sign and encrypt use the authenticated format' );
    unlike( $wire, qr/private/, 'No plaintext' );
    isnt( $c->as_string, $wire, 'Fresh randomness on each serialisation' );
    my( $value ) = $wire =~ /^sid=([^;]+)/;
    my $in = Cookie->new( name => 'sid', value => $value, encrypt => 1, key => $key, iv => 'J' x 16 );
    is( $in->decrypt, 'private', 'Caller-supplied IV is ignored' );
    ok( $in->is_valid, 'Authentication succeeds' );
    substr( $value, 12, 1 ) = substr( $value, 12, 1 ) eq 'A' ? 'B' : 'A';
    $in->value( $value );
    ok( !defined( $in->decrypt ), 'Modified ciphertext rejected' );
    ok( !$in->is_valid, 'Modified ciphertext is invalid' );
    $in->value( 'legacy' );
    ok( !defined( $in->decrypt ), 'Legacy data rejected' );
    isa_ok( scalar( $in->error ), 'Module::Generic::Exception' );
    my $bad = Cookie->new( name => 'sid', value => 'private', encrypt => 1, key => 'short' );
    my $result = $bad->as_string;
    ok( !defined( $result ), 'Failed encryption cannot emit a cookie' );
    isa_ok( scalar( $bad->error ), 'Module::Generic::Exception' );
    foreach my $plain ( '', '0' )
    {
        my $out = Cookie->new( name => 'sid', value => $plain, encrypt => 1, key => $key );
        my( $encrypted ) = $out->as_string =~ /^sid=([^;]+)/;
        my $incoming = Cookie->new( name => 'sid', value => $encrypted, encrypt => 1, key => $key );
        is( $incoming->decrypt, $plain, 'False but defined plaintext survives encryption' );
        ok( $incoming->is_valid, 'False but defined plaintext authenticates' );
    }
};

# NOTE: CVE-2026-149855: encrypted autosave and automatic loading
subtest 'CVE-2026-149855: encrypted autosave and automatic loading' => sub
{
    plan skip_all => 'CryptX is not installed' unless( eval { require Cookie::Crypto; 1 } );
    foreach my $format ( qw( json lwp ) )
    {
        my $file = "$dir/$format";
        my $key = 'K' x 32;
        {
            my $j = Cookie::Jar->new( file => $file, type => $format, encrypt => 1, secret => $key );
            ok( receive( $j, 'https://app.example.com/', 'sid=PRIVATE; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=86400' ), "$format extraction" );
        }
        open( my $fh, '<:raw', $file ) || die( "$file: $!" );
        my $raw = do { local $/; <$fh> };
        close( $fh );
        like( $raw, qr/\AC1\./, "$format encrypted on destruction" );
        unlike( $raw, qr/PRIVATE/, "$format contains no plaintext" );
        my $j = Cookie::Jar->new( file => $file, type => $format, encrypt => 1, secret => $key, autosave => 0 );
        ok( $j, "$format reload" ) || next;
        is( request_cookie( $j, 'https://app.example.com/' ), 'sid=PRIVATE', "$format round trip" );
        is( request_cookie( $j, 'https://child.app.example.com/' ), '', "$format retains exact host scope" );
        is( request_cookie( $j, 'http://app.example.com/' ), '', "$format retains Secure" );
        my $c = $j->get( 'sid', 'app.example.com', '/' );
        ok( $c && $c->http_only, "$format retains HttpOnly" );
        my $wrong = Cookie::Jar->new( file => $file, type => $format, encrypt => 1, secret => 'X' x 32 );
        ok( !defined( $wrong ), "$format wrong key rejected" );
        open( $fh, '<:raw', $file ) || die( "$file: $!" );
        is( do { local $/; <$fh> }, $raw, "$format failed load preserves existing file" );
        close( $fh );
        my $saved = $format eq 'json' ? $j->save( $file, encrypt => 1, key => 'short' ) : $j->save_as_lwp( $file, encrypt => 1, key => 'short' );
        ok( !defined( $saved ), "$format encryption failure is reported" );
        isa_ok( scalar( $j->error ), 'Module::Generic::Exception' );
        open( $fh, '<:raw', $file ) || die( "$file: $!" );
        is( do { local $/; <$fh> }, $raw, "$format failed save preserves existing file" );
        close( $fh );
    }
};

# NOTE: CVE-2026-149856, 149864 and 149865: domain isolation
subtest 'CVE-2026-149856, 149864 and 149865: domain isolation' => sub
{
    my $j = Cookie::Jar->new( autosave => 0 );
    ok( receive( $j, 'https://app.example.com/', 'sid=first; Path=/; Secure' ), 'Host-only cookie stored' );
    ok( receive( $j, 'https://other.example.com/', 'sid=second; Path=/; Secure' ), 'Sibling cookie stored separately' );
    is( request_cookie( $j, 'https://app.example.com/' ), 'sid=first', 'Sibling cannot overwrite host-only cookie' );
    is( request_cookie( $j, 'https://third.example.com/' ), '', 'Sibling does not receive host-only cookies' );
    ok( receive( $j, 'https://app.example.com/', 'shared=v; Domain=example.com; Path=/' ), 'Explicit parent domain accepted' );
    is( request_cookie( $j, 'https://third.example.com/' ), 'shared=v', 'Explicit domain cookie reaches sibling' );
    ok( receive( $j, 'https://other.example.net/', 'sid=foreign; Path=/', Host => 'bank.example.com' ), 'Response Host ignored' );
    unlike( request_cookie( $j, 'https://bank.example.com/' ), qr/sid=/, 'Response cannot select another host' );
    ok( receive( $j, 'https://www.bank-co.uk/', 'sid=foreign; Domain=bank.co.uk; Path=/' ), 'Invalid domain discarded' );
    is( request_cookie( $j, 'https://www.bank.co.uk/' ), '', 'Literal domain matching' );
    ok( receive( $j, 'https://www.example.co.uk/', 'sid=foreign; Domain=co.uk; Path=/' ), 'Public suffix rejected' );
    is( request_cookie( $j, 'https://www.other.co.uk/' ), '', 'Public suffix cannot set a cookie for another site' );
    my $c = Cookie->new( name => 'sid', value => 'v', domain => 'bank.co.uk' );
    ok( !$c->match_host( 'www.bank-co.uk' ), 'Public match_host uses literal matching' );
    ok( $c->match_host( 'www.bank.co.uk' ), 'Domain cookie matches a genuine subdomain' );
    $c->implicit(1);
    ok( !$c->match_host( 'www.bank.co.uk' ), 'Host-only match_host requires exact host' );
};

# NOTE: CVE-2026-149858: unsafe LWP fields
subtest 'CVE-2026-149858: unsafe LWP fields' => sub
{
    my $j = Cookie::Jar->new( autosave => 0 );
    ok( $j->add( name => 'sid', value => "line\nnext", domain => 'example.com', path => '/' ), 'Cookie with a line break' );
    my $file = "$dir/unsafe.lwp";
    ok( $j->add( name => 'safe', value => 'retained', domain => 'example.org', path => '/' ), 'Safe cookie added after unsafe record' );
    ok( $j->save_as_lwp( $file ), 'Unsafe record does not prevent saving the jar' );
    my $loaded = Cookie::Jar->new( autosave => 0 );
    ok( $loaded->load_as_lwp( $file ), 'Saved jar can be reloaded' );
    ok( !$loaded->get( 'sid' ), 'Unsafe record was not exported' );
    is( '' . $loaded->get( 'safe' )->value, 'retained', 'Safe record retained' );
    $file = "$dir/unsafe.netscape";
    ok( !defined( $j->save_as_netscape( file => $file ) ), 'Netscape export also rejects unsafe fields' );
    ok( !-e $file, 'No partial Netscape output is created' );
};

# NOTE: CVE-2026-149860: public suffix cache
subtest 'CVE-2026-149860: public suffix cache' => sub
{
    my $file = "$dir/suffix.json";
    my $d = Cookie::Domain->new( json_file => $file );
    ok( $d && -f $file, 'Explicit cache created' );
    is( ( stat( $file ) )[2] & 0777, 0600, 'Private cache mode' );
    chmod( 0666, $file ) || die( "$file: $!" );
    ok( !defined( Cookie::Domain->new( json_file => $file ) ), 'Writable cache rejected' );
    my $default = Cookie::Domain->new;
    ok( $default && !$default->json_file, 'Default does not use a shared file' );
    is( '' . $default->stat( 'www.example.co.uk' )->domain, 'example.co.uk', 'Bundled list remains available' );
};

# NOTE: CVE-2026-149861: header attribute validation
subtest 'CVE-2026-149861: header attribute validation' => sub
{
    my $c = Cookie->new( name => 'sid', value => 'v', path => '/x; Domain=other.example' );
    ok( !defined( $c->as_string ), 'Path cannot inject an attribute' );
    $c = Cookie->new( name => 'sid', value => 'v', domain => "example.com\r\nX-Test: 1" );
    ok( !defined( $c->as_string ), 'Domain cannot inject a header' );
    $c = Cookie->new( name => 'sid', value => 'v', same_site => "Lax\r\nX-Test: 1" );
    unlike( $c->as_string // '', qr/[\r\n]/, 'Invalid SameSite cannot inject a header' );
};

# NOTE: CVE-2026-149862: zero cookie name
subtest 'CVE-2026-149862: zero cookie name' => sub
{
    my $j = Cookie::Jar->new( autosave => 0 );
    ok( $j->fetch( string => '0=x; sid=abc' ), 'Fetch succeeds' );
    is( '' . $j->get( '0' )->value, 'x', 'Zero is a valid name' );
    is( '' . $j->get( 'sid' )->value, 'abc', 'Other cookies remain available' );
};

# NOTE: Mozilla database round trip and temporary file cleanup
subtest 'Mozilla database round trip and temporary file cleanup' => sub
{
    plan skip_all => 'DBI and DBD::SQLite are not installed' unless( eval { require DBI; require DBD::SQLite; 1 } );
    my $j = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
    my $value = "alpha|beta'\nend";
    ok( $j->add( name => 'sid', value => $value, domain => 'app.example.com', implicit => 1, path => '/', expires => '+1d' ), 'Cookie stored' );
    my $file = "$dir/mozilla.sqlite";
    diag( "Saving cookie sid to SQLite cookie file $file ..." ) if( $DEBUG );
    ok( $j->save_as_mozilla( $file, use_dbi => 1 ), 'DBI export succeeds' );
    my $loaded = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
    # Redirect temporary directory creation to the test directory so that
    # cleanup can be verified on both successful and failed imports.
    local $ENV{TMPDIR} = $dir;
    my @before = sort glob( "$dir/*" );
    diag( "Files found under directory '$dir' are: ", join( ', ', @before ) ) if( $DEBUG );
    diag( "Now, retrieving the stored sid cookie... " ) if( $DEBUG );
    ok( $loaded->load_as_mozilla( $file, use_dbi => 1 ), 'DBI import succeeds' );
    my $c = $loaded->get( 'sid' );
    SKIP:
    {
        if( !isa_ok( $c => 'Cookie', 'Cookie sid retrieved is a Cookie instance' ) )
        {
            diag( "Unable to retrieve cookie 'sid': ", $loaded->error ) if( $DEBUG );
            skip( "get( 'sid' ) returned false", 2 );
        }
        is( '' . $c->value, $value, 'Delimiters remain part of the value' );
        ok( $c->host_only, 'Mozilla retains host scope' );
    };
    is_deeply( [sort glob( "$dir/*" )], \@before, 'Temporary copy is cleaned up' );

    my $broken = "$dir/broken.sqlite";
    diag( "Testing with broken SQLite cookie file $broken ..." ) if( $DEBUG );
    open( my $fh, '>:raw', $broken ) || die( "$broken: $!" );
    print( $fh 'not an SQLite database' );
    close( $fh );
    @before = sort glob( "$dir/*" );
    diag( "Files found under directory '$dir' are: ", join( ', ', @before ) ) if( $DEBUG );
    ok( !defined( $loaded->load_as_mozilla( $broken, use_dbi => 1 ) ), 'DBI import error' );
    is_deeply( [sort glob( "$dir/*" )], \@before, 'Temporary copy cleaned up on DBI failure' );
    SKIP:
    {
        require File::Which;
        my $sqlite = File::Which::which( 'sqlite3' );
        skip( 'sqlite3 executable is not installed', 14 ) if( !$sqlite );
        my $cli_file = "$dir/mozilla-cli.sqlite";
        diag( "Saving cookies to SQLite cookie file $cli_file ..." ) if( $DEBUG );
        ok( $j->save_as_mozilla( $cli_file, sqlite => $sqlite ), 'CLI export succeeds' );
        my $cli = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
        @before = sort glob( "$dir/*" );
        ok( $cli->load_as_mozilla( $cli_file, sqlite => $sqlite ), 'CLI import succeeds' );
        $c = $cli->get( 'sid' );
        SKIP:
        {
            if( !isa_ok( $c => 'Cookie', 'Cookie sid retrieved is a Cookie instance' ) )
            {
                diag( "Unable to retrieve cookie 'sid': ", $cli->error ) if( $DEBUG );
                skip( "get( 'sid' ) returned false", 2 );
            }
            is( '' . $c->value, $value, 'CLI preserves delimiters and quotes' );
            ok( $c->host_only, 'CLI retains host scope' );
        };
        is_deeply( [sort glob( "$dir/*" )], \@before, 'CLI temporary copy is cleaned up' );
        my $from_cli = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
        ok( $from_cli->load_as_mozilla( $cli_file, use_dbi => 1 ), 'DBI reads CLI output' );
        $c = $from_cli->get( 'sid' );
        SKIP:
        {
            if( !isa_ok( $c => 'Cookie', 'Cookie sid retrieved is a Cookie instance' ) )
            {
                diag( "Unable to retrieve cookie 'sid': ", $from_cli->error ) if( $DEBUG );
                skip( "get( 'sid' ) returned false", 1 );
            }
            is( '' . $c->value, $value, 'CLI export retains original data in database' );
        };
        my $from_dbi = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
        ok( $from_dbi->load_as_mozilla( $file, sqlite => $sqlite ), 'CLI reads DBI output' );
        $c = $from_dbi->get( 'sid' );
        SKIP:
        {
            if( !isa_ok( $c => 'Cookie', 'Cookie sid retrieved is a Cookie instance' ) )
            {
                diag( "Unable to retrieve cookie 'sid': ", $from_dbi->error ) if( $DEBUG );
                skip( "get( 'sid' ) returned false", 1 );
            }
            is( '' . $c->value, $value, 'CLI import retains original data in database' );
        };
        @before = sort glob( "$dir/*" );
        ok( !defined( $from_dbi->load_as_mozilla( $broken, sqlite => $sqlite ) ), 'CLI import error' );
        is_deeply( [sort glob( "$dir/*" )], \@before, 'Temporary copy cleaned up on CLI failure' );
    }
};

done_testing();

__END__
