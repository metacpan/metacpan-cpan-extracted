# Before `make install' is performed this script should be runnable with
# `make test'. After `make install' it should work as `perl Lemonldap-NG-Handler-SharedConf.t'

#########################

# change 'tests => 1' to 'tests => last_test_to_print';

use strict;
use Test::More tests => 35;
require 't/test.pm';
BEGIN { use_ok('Lemonldap::NG::Handler::Main::Jail') }

#########################

# Insert your test code below, the Test::More module is used here so read
# its man page ( perldoc Test::More ) for help writing this test script.
my $res;

ok(
    my $jail = Lemonldap::NG::Handler::Main::Jail->new(
        'jail'                 => undef,
        'useSafeJail'          => 1,
        'multiValuesSeparator' => '; ',
    ),
    'new jail object'
);

# Fresh cipher, as in a new handler process (#4027)
require Lemonldap::NG::Common::Crypto;
Lemonldap::NG::Handler::Main->tsv->{cipher} =
  Lemonldap::NG::Common::Crypto->new('lemonldap-ng-key');
$jail->build_jail('Lemonldap::NG::Handler::Test');

my $sub   = "sub { return( basic('login','password') ) }";
my $basic = $jail->jail_reval($sub);
ok( ( defined($basic) ), 'basic extended function is defined' );

$sub = "sub { return ( encode_base64('test','') ) }";
my $code = $jail->jail_reval($sub);
ok(
    ( defined($code) and ref($code) eq 'CODE' ),
    'encode_base64 function is defined'
);
ok( $res = &$code,      "Function works" );
ok( $res eq 'dGVzdA==', 'Get good result' );

$sub  = "sub { return ( listMatch('ABC; DEF; GHI','abc',1) ) }";
$code = $jail->jail_reval($sub);
ok( ( defined($code) and ref($code) eq 'CODE' ),
    'listMatch function is defined' );
ok( &$code eq '1', 'Get good result' );

$sub  = "sub { return ( listMatch('ABC; DEF; GHI','ab',1) ) }";
$code = $jail->jail_reval($sub);
ok( ( defined($code) and ref($code) eq 'CODE' ),
    'listMatch function is defined' );
ok( &$code eq '0', 'Get good result' );

$sub  = "sub { return(checkDate('20000101000000','21000101000000')) }";
$code = $jail->jail_reval($sub);
ok(
    ( defined($code) and ref($code) eq 'CODE' ),
    'checkDate extended function is defined'
);
ok( $res = &$code, "Function works" );
ok( $res == 1,     'Get good result' );

$sub = "sub { return(checkDate('20000101000000+0100','21000101000000+0100')) }";
$code = $jail->jail_reval($sub);
ok(
    ( defined($code) and ref($code) eq 'CODE' ),
    'checkDate extended function is defined'
);
ok( $res = &$code, "Function works" );
ok( $res == 1,     'Get good result' );

$sub  = "sub { return(has2f_internal(\$_[0],\$_[1])) }";
$code = $jail->jail_reval($sub);
ok(
    ( defined($code) and ref($code) eq 'CODE' ),
    'checkDate extended function is defined'
);
is(
    $code->( {
            _2fDevices =>
"[{\"name\":\"MyTOTP\",\"_secret\":\"g5fsxwf4d34biemlojsbbvhgtskrssos\",\"epoch\":1602173208,\"type\":\"TOTP\"}]"
        },
        "TOTP"
    ),
    1,
    "Function works"
);
is(
    $code->( {
            _2fDevices =>
"[{\"name\":\"MyTOTP\",\"_secret\":\"g5fsxwf4d34biemlojsbbvhgtskrssos\",\"epoch\":1602173208,\"type\":\"TOTP\"}]"
        },
        "UBK"
    ),
    0,
    "Function works"
);
is(
    $code->( {
            _2fDevices =>
"[{\"name\":\"MyTOTP\",\"_secret\":\"g5fsxwf4d34biemlojsbbvhgtskrssos\",\"epoch\":1602173208,\"type\":\"TOTP\"}]"
        },
    ),
    1,
    "Function works"
);

# Regression #3793: an invalid _2fDevices must not leave a stale $@ that
# Safe::wrap_code_ref() re-throws after the rule returns
for my $devices ( 'not json', '["not an object"]' ) {
    my $res = eval { $code->( { _2fDevices => $devices }, "TOTP" ) };
    is( $@, '', "has2f does not die on _2fDevices = $devices" ) or diag $@;
    is( $res, 0, "has2f is false on _2fDevices = $devices" );
}

$sub  = "sub { return()";
$code = $jail->jail_reval($sub);
ok( ( not defined($code) ), 'Syntax error yields undef result' );
like(
    $jail->error,
    qr/(?:Missing right curly or square bracket|Syntax error)/i,
    'Found correct error message'
);

$sub  = "sub { return(subjectid(\@_)) }";
$code = $jail->jail_reval($sub);
ok(
    ( defined($code) and ref($code) eq 'CODE' ),
    'subjectid extended function is defined'
);
is(
    $code->( "abc", "def" ),
    "xj4bnp4pahh6uqkbidpf3lrceoyagyndsylxvhfucd7wd4qacwwq\@def",
    "subjectid works as expected"
);

is(
    $code->( "abc", "def", "salt" ),
    "c2ntukyjo7v64lvr7u4sy2veocrsqhkdt7zs6if25jzqtv7ub3wa\@def",
    "subjectid works as expected"
);

is(
    $code->("abc"),
    "xj4bnp4pahh6uqkbidpf3lrceoyagyndsylxvhfucd7wd4qacwwq",
    "subjectid works as expected"
);

# validationJail helper (shared by Manager and CheckDevOps)
my $vjail = Lemonldap::NG::Handler::Main::Jail->validationJail;
isa_ok( $vjail, 'Safe', 'validationJail returns a Safe object' );
is( $vjail->reval("encode_base64('a','')"), 'YQ==', 'encode_base64 shared' );
is( $vjail->reval("ipInSubnet('10.0.0.1','10.0.0.0/8')"),
    1, 'Safelib function shared' );

# decrypt() in the jail reads legacy values and new ones (#4027)
$code = $jail->jail_reval("sub { return decrypt(\$_[0]) }");
is(
    $code->(
'fxrrXpFMrXpOy8mOYig9TtDG6Vr+C22Xok0lydrTwr3Mb30Tv4O3J7J2BMXxjLJ95rGtHK+xv4GUPySBOB6UjQ=='
    ),
    'legacy secret',
    'Legacy value is decrypted in the jail'
);
$code = $jail->jail_reval("sub { return decrypt(encrypt('abc')) }");
is( $code->(), 'abc', 'New value is decrypted in the jail' );
