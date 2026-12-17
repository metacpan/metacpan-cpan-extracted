#!/usr/bin/env perl
use v5.16.0;
use strict;
use warnings;
use utf8;
use lib './lib';
use Test::More;
use JSON ();
use File::Temp ();

BEGIN
{
    use_ok( 'JSON::Schema::Validate' ) || BAIL_OUT( 'Cannot load JSON::Schema::Validate' );
};

for my $compile (0, 1)
{
    # NOTE: formats and recursion, compile=$compile
    subtest "formats and recursion, compile=$compile" => sub
    {
        for my $format ( qw( email idn-email ) )
        {
            my $js = JSON::Schema::Validate->new( { type => 'string', format => $format }, compile => $compile )->register_builtin_formats;
            for my $address ( 'a@example.org', 'a.b+tag@localhost', '"a@b"@example.org', 'a@[192.0.2.1]', 'a@[IPv6:2001:db8::1]' )
            {
                ok( $js->validate( $address ), "$format accepts a bare mailbox" ) or diag( $js->error );
            }
            for my $address ( '', 'a@@example.org', '.a@example.org', 'a..b@example.org', 'a.@example.org', 'Name <a@example.org>', 'a@example.org(comment)', "a\@example.org\r\n", "a\@example.org(\r\nBcc: b\@example.org\r\n)", "a\t\@example.org", "a\x{2028}\@example.org", '"a b"@example.org', 'a@-bad.example', 'a@bad..example', 'a@example.org.', 'a@[999.0.0.1]', 'a@[IPv6:::ffff:999.0.0.1]' )
            {
                ok( !$js->validate( $address ), "$format rejects malformed or unsafe mailbox" );
            }
            # A bounded test detects exponential matching without imposing a performance threshold.
            my( $rv, $error );
            {
                local $SIG{ALRM} = sub{ die( "Email validation exceeded the test deadline.\n" ); };
                local $@;
                $rv = eval
                {
                    alarm(5);
                    my $result = $js->validate( '(' . ( "\f" x 64 ) );
                    alarm(0);
                    $result;
                };
                $error = $@;
                alarm(0);
            }
            is( $error, '', "$format malformed comment terminates" );
            ok( !$rv, "$format malformed comment is rejected" );
            is( $js->validate( '名@example.org' ) ? 1 : 0, $format eq 'idn-email' ? 1 : 0, "$format respects ASCII/Unicode local-part policy" );
        }

        my $ip4 = JSON::Schema::Validate->new( { type => 'string', format => 'ipv4' }, compile => $compile )->register_builtin_formats;
        for my $address ( '0.0.0.0', '255.255.255.255', '192.0.2.1' )
        {
            ok( $ip4->validate( $address ), "valid IPv4: $address" );
        }
        for my $address ( '256.0.0.1', '01.0.0.1', '1.2.3', "1.2.3.4\n", "\x{661}.\x{661}.\x{661}.\x{661}" )
        {
            ok( !$ip4->validate( $address ), 'invalid IPv4 rejected' );
        }
        my $ip6 = JSON::Schema::Validate->new( { type => 'string', format => 'ipv6' }, compile => $compile )->register_builtin_formats;
        for my $address ( '::', '::1', '2001:db8::1', '1:2:3:4:5:6:7:8', '::ffff:192.0.2.1', '2001:db8::1:192.0.2.1', '1:2:3:4:5:6:192.0.2.1' )
        {
            ok( $ip6->validate( $address ), "valid IPv6: $address" );
        }
        for my $address ( '', '1:2:3:4:5:6:7', '1:2:3:4:5:6:7:8::', '1::2::3', '2001:::1', '::ffff:999.999.999.999', '::ffff:01.2.3.4', "::ffff:1.2.3.\x{661}", 'fe80::1%eth0', '1:2:3:4:5:6::192.0.2.1' )
        {
            ok( !$ip6->validate( $address ), 'invalid IPv6 rejected' );
        }

        # Detect the costly serialisation directly, without relying on timings.
        my $long_key = 'long-property-' . ( 'a' x 64000 );
        my $js = JSON::Schema::Validate->new( { type => 'object', additionalProperties => { type => 'array', items => { type => 'integer' } } }, compile => $compile );
        my $canon = \&JSON::Schema::Validate::_canon;
        my $encoded_path = 0;
        {
            no warnings 'redefine';
            local *JSON::Schema::Validate::_canon = sub
            {
                my( $value ) = @_;
                if( ref( $value ) eq 'ARRAY' && grep{ defined( $_ ) && !ref( $_ ) && index( $_, $long_key ) >= 0 } @$value )
                {
                    $encoded_path++;
                }
                return( $canon->( @_ ) );
            };
            ok( $js->validate({ $long_key => [ (1) x 100 ] }), 'long property with many scalar children validates' );
        }
        is( $encoded_path, 0, 'recursion guard does not serialise the long instance pointer' );
        ok( !$js->validate({ $long_key => [1, 'bad'] }), 'invalid child below long property is rejected' );
        is( $js->errors->[0]->path, "#/$long_key/1", 'error retains the complete instance pointer' );

        # Previously repaired active-recursion guard must still evaluate shared definitions.
        $js = JSON::Schema::Validate->new( { '$defs' => { A => { type => 'object', required => ['x'] } }, anyOf => [{ '$ref' => '#/$defs/A' }, { allOf => [{ '$ref' => '#/$defs/A' }] }] }, compile => $compile );
        ok( !$js->validate({}), 'shared failing definition is not skipped' );
        ok( $js->validate({ x => 1 }), 'shared successful definition remains valid' );
    };
}

SKIP:
{
    my( $node ) = grep{ -x "$_/node" } split( /:/, $ENV{PATH} || '' );
    skip( 'Node.js is not available', 1 ) unless( defined( $node ) );
    $node .= '/node';
    # NOTE: generated JavaScript safely handles schema property names
    subtest 'generated JavaScript safely handles schema property names' => sub
    {
        my $json = JSON->new->allow_nonref(1)->ascii(1)->canonical(1);
        my $name = "x' + (global.__jsv_test_marker = 1) + '\\" . "\n\x{2028}\x{2029}";
        my $schema = { type => 'array', uniqueKeys => [[$name, 'id']] };
        my $js = JSON::Schema::Validate->new( $schema, unique_keys => 1 );
        my $code = $js->compile_js;
        my $fh = File::Temp->new( SUFFIX => '.js' );
        binmode( $fh, ':encoding(UTF-8)' );
        print( $fh "global.__jsv_test_marker = 0;\n", $code, "\n" );
        my $duplicate = [{ $name => '__proto__', id => 1 }, { $name => '__proto__', id => 1 }];
        my $different = [{ $name => 'hasOwnProperty', id => 1 }, { $name => 'hasOwnProperty', id => 2 }];
        print( $fh 'var a = module.exports.validate(JSON.parse(', $json->encode( $json->encode( $duplicate ) ), "));\n" );
        print( $fh 'var b = module.exports.validate(JSON.parse(', $json->encode( $json->encode( $different ) ), "));\n" );
        print( $fh "console.log(JSON.stringify([global.__jsv_test_marker, a, b]));\n" );
        close( $fh ) || die( "Cannot close JavaScript test file: $!" );
        open( my $pipe, '-|', $node, "$fh" ) || die( "Cannot execute Node.js: $!" );
        my $result = do{ local $/; <$pipe> };
        ok( close( $pipe ), 'generated ES5 validator executes successfully' );
        my $out = eval{ JSON->new->utf8(1)->decode( $result ) };
        ok( ref( $out ) eq 'ARRAY', 'validator returns structured test results' ) || return;
        is( $out->[0], 0, 'schema key is not executed as JavaScript' );
        is( $out->[1]->[0]->{keyword}, 'uniqueKeys', 'duplicate composite key is rejected' );
        like( $out->[1]->[0]->{message}, qr/\Q$name\E/, 'diagnostic preserves the literal schema key' );
        is_deeply( $out->[2], [], 'distinct composite keys are accepted' );

        # Exercise a single key as well as the composite-key code path.
        $name = "x' + (global.__jsv_test_marker = 1) + '";
        $js = JSON::Schema::Validate->new( { type => 'array', uniqueKeys => [[$name]] }, unique_keys => 1 );
        $fh = File::Temp->new( SUFFIX => '.js' );
        binmode( $fh, ':encoding(UTF-8)' );
        print( $fh "global.__jsv_test_marker = 0;\n", $js->compile_js, "\nvar counts = [];\n" );
        for my $value ( '__proto__', 'hasOwnProperty' )
        {
            my $items = [{ $name => $value }, { $name => $value }];
            print( $fh 'counts.push(module.exports.validate(JSON.parse(', $json->encode( $json->encode( $items ) ), ")).length);\n" );
        }
        print( $fh "console.log(JSON.stringify([global.__jsv_test_marker, counts]));\n" );
        close( $fh ) || die( "Cannot close JavaScript test file: $!" );
        open( $pipe, '-|', $node, "$fh" ) || die( "Cannot execute Node.js: $!" );
        $result = do{ local $/; <$pipe> };
        ok( close( $pipe ), 'single-key validator executes successfully' );
        is_deeply( $json->decode( $result ), [0, [1,1]], 'single key is inert and prototype-like values cannot bypass duplicate detection' );

        # Previously repaired comment escaping remains effective.
        $js = JSON::Schema::Validate->new( { properties => { "a\nglobal.__jsv_test_marker=1\x{2028}" => { type => 'string' } } } );
        $fh = File::Temp->new( SUFFIX => '.js' );
        binmode( $fh, ':encoding(UTF-8)' );
        print( $fh "global.__jsv_test_marker = 0;\n", $js->compile_js, "\nconsole.log(global.__jsv_test_marker);\n" );
        close( $fh ) || die( "Cannot close JavaScript test file: $!" );
        open( $pipe, '-|', $node, "$fh" ) || die( "Cannot execute Node.js: $!" );
        $result = do{ local $/; <$pipe> };
        ok( close( $pipe ), 'schema comment containing line terminators compiles' );
        is( $result, "0\n", 'schema comment does not execute code' );
    };
}

done_testing;

__END__
