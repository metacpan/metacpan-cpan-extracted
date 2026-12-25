#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

use DBD::Patroni;

# ---- _extract_host_port ----------------------------------------------------

my ( $h, $p );

( $h, $p ) = DBD::Patroni::_extract_host_port('dbname=test');
is( $h, undef, 'no host in DSN -> undef' );
is( $p, undef, 'no port in DSN -> undef' );

( $h, $p ) = DBD::Patroni::_extract_host_port('dbname=test;host=192.168.3.4');
is( $h, '192.168.3.4', 'host extracted' );
is( $p, undef,         'no port specified' );

( $h, $p ) =
  DBD::Patroni::_extract_host_port('host=10.0.0.1;dbname=test;port=5433');
is( $h, '10.0.0.1', 'host at start extracted' );
is( $p, '5433',     'port extracted' );

( $h, $p ) = DBD::Patroni::_extract_host_port(
    'dbname=test;sslmode=require;host=db.example.com;port=5432');
is( $h, 'db.example.com', 'host extracted alongside other params' );
is( $p, '5432',           'port extracted alongside other params' );

( $h, $p ) = DBD::Patroni::_extract_host_port(undef);
is( $h, undef, 'undef DSN -> undef host' );
is( $p, undef, 'undef DSN -> undef port' );

# Make sure "hostname" or similar keys are not matched as "host"
( $h, $p ) = DBD::Patroni::_extract_host_port('dbname=test;hostname=foo');
is( $h, undef, 'hostname=foo is not matched as host=' );

# hostaddr= is the fallback host when host= is absent (port logic unchanged)
( $h, $p ) =
  DBD::Patroni::_extract_host_port('dbname=test;hostaddr=10.1.1.1;port=5433');
is( $h, '10.1.1.1', 'hostaddr used when host is absent' );
is( $p, '5433',     'port extracted with hostaddr' );

( $h, $p ) = DBD::Patroni::_extract_host_port('hostaddr=10.1.1.1;dbname=test');
is( $h, '10.1.1.1', 'hostaddr at start' );
is( $p, undef,      'no port with hostaddr' );

( $h, $p ) = DBD::Patroni::_extract_host_port(
    'dbname=test;hostaddr=10.1.1.1;host=db.example.com');
is( $h, 'db.example.com', 'host wins over hostaddr' );

( $h, $p ) = DBD::Patroni::_extract_host_port('dbname=test;myhostaddr=10.1.1.1');
is( $h, undef, 'myhostaddr= is not matched as hostaddr=' );

# The fallback DSN built from a hostaddr-only DSN has no hostaddr left
is(
    DBD::Patroni::_build_dsn( 'dbname=test;hostaddr=10.1.1.1', '10.1.1.1', 5432 ),
    'dbname=test;host=10.1.1.1;port=5432',
    'fallback DSN from hostaddr'
);

# ---- _connect_fallback ------------------------------------------------------
#
# Mock DBI->connect so we can drive _connect_fallback without a live PG.

my @connect_args;
my $mock_in_recovery;
my $mock_dbh;
{
    no warnings 'redefine';
    *DBI::connect = sub {
        my ( $class, $dsn, $user, $pass, $attr ) = @_;
        push @connect_args, { dsn => $dsn, user => $user, attr => $attr };
        return $mock_dbh;
    };
}

# Helper to fabricate a tiny DBI-like handle whose selectrow_array returns
# our mocked pg_is_in_recovery() value.
sub make_mock_dbh {
    my ($in_recovery) = @_;
    my $h = {
        AutoCommit       => 1,
        _mock_in_recovery => $in_recovery,
    };
    bless $h, 'TestMockDbh';
    return $h;
}

{
    package TestMockDbh;
    sub selectrow_array {
        my $self = shift;
        return if $self->{_mock_fail};
        return ( $self->{_mock_in_recovery} );
    }
    sub err { return $_[0]{_mock_fail} ? 7 : undef }
}

# (a) Falls back to user-supplied host, detects leader role
@connect_args    = ();
$mock_dbh        = make_mock_dbh(0);    # not in recovery -> leader
my $warn = '';
{
    local $SIG{__WARN__} = sub { $warn .= $_[0] };
    my ( $fb_dbh, $role ) = DBD::Patroni::_connect_fallback(
        'dbname=test;host=192.168.3.4',
        '192.168.3.4', undef,
        'u', 'p', {},
        'http://patroni/cluster',
    );
    is( $role,   'leader',  'pg_is_in_recovery=0 -> leader role' );
    ok( $fb_dbh,            'fallback handle returned' );
}
like( $warn, qr/falling back to DSN host 192\.168\.3\.4 as leader/,
    'warn emitted with role and host' );
is( scalar(@connect_args), 1, 'one DBI->connect call' );
like( $connect_args[0]{dsn},
    qr/^dbi:Pg:.*host=192\.168\.3\.4/,
    'DBI connect uses fallback host'
);
like( $connect_args[0]{dsn}, qr/port=5432/, 'default port 5432 applied' );

# (b) Detects replica role when pg_is_in_recovery()=1
@connect_args = ();
$mock_dbh     = make_mock_dbh(1);
$warn         = '';
{
    local $SIG{__WARN__} = sub { $warn .= $_[0] };
    my ( undef, $role ) = DBD::Patroni::_connect_fallback(
        'dbname=test;host=10.0.0.2;port=5433',
        '10.0.0.2', 5433,
        'u', 'p', {},
        'http://patroni/cluster',
    );
    is( $role, 'replica', 'pg_is_in_recovery=1 -> replica role' );
}
like( $warn, qr/as replica/, 'warn mentions replica role' );
like( $connect_args[0]{dsn}, qr/port=5433/, 'explicit port preserved' );

# (b2) The role probe fails -> role 'unknown' (not 'leader')
@connect_args = ();
$mock_dbh     = make_mock_dbh(0);
$mock_dbh->{_mock_fail} = 1;
$warn = '';
{
    local $SIG{__WARN__} = sub { $warn .= $_[0] };
    my ( $fb_dbh, $role ) = DBD::Patroni::_connect_fallback(
        'dbname=test;host=10.0.0.3', '10.0.0.3', undef,
        'u', 'p', {}, 'http://patroni/cluster',
    );
    ok( $fb_dbh, 'fallback handle returned even if the probe fails' );
    is( $role, 'unknown', 'failed pg_is_in_recovery() probe -> unknown role' );
}
like( $warn, qr/as unknown/, 'warn mentions the unknown role' );

# (c) No fallback host -> returns nothing
@connect_args = ();
$mock_dbh     = undef;
my @r = DBD::Patroni::_connect_fallback( 'dbname=test', undef, undef,
    'u', 'p', {}, 'http://patroni/cluster' );
is( scalar(@r),            0, 'no host -> empty list' );
is( scalar(@connect_args), 0, 'no DBI->connect attempted' );

# (d) DBI->connect failure -> returns nothing
@connect_args = ();
$mock_dbh     = undef;            # simulate connect failure
@r = DBD::Patroni::_connect_fallback( 'dbname=test;host=1.2.3.4',
    '1.2.3.4', undef, 'u', 'p', {}, 'http://patroni/cluster' );
is( scalar(@r),            0, 'connect failure -> empty list' );
is( scalar(@connect_args), 1, 'DBI->connect attempted once' );

done_testing();
