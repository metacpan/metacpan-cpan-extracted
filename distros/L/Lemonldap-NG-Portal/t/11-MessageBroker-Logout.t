use strict;
use Test::More;
use IO::String;
use Time::Fake;
require 't/test-lib.pm';

my $client = LLNG::Manager::Test->new( { ini => {} } );

my $pub = Lemonldap::NG::Common::MessageBroker::NoBroker->new( {
        checkTime       => 5,
        eventQueueName  => 'llng_events',
        statusQueueName => 'llng_status',
    }
);

my $id = $client->login('dwho');

$pub->publish( 'llng_events', { action => 'logout', id => $id } );
Time::Fake->offset('+6s');
my $res = $client->_get( '/', cookie => "lemonldap=$id" );
ok( $res->[0] >= 400, 'Logout done' ) or explain( $res, '400 or 401' );

subtest 'publishEvent runs the event at once and skips its echo (#3933)' =>
  sub {
    my $handler = 'Lemonldap::NG::Handler::PSGI::Main';
    my $req     = Lemonldap::NG::Common::PSGI::Request->new(
        { PATH_INFO => "", REQUEST_URI => "" } );
    my @runs;
    Lemonldap::NG::Handler::Main::MsgActions::addMsgAction( 'test',
        sub { die "test failure\n" if $_[1]->{die}; push @runs, $_[1]->{n} } );

    $pub->publish( 'llng_events', { action => 'test', n => 'other' } );
    $handler->publishEvent( $req, { action => 'test', n => 'own' } );
    is_deeply( \@runs, ['own'], 'Own event run at once, queue not read' );

    $handler->checkEvent($req);
    is_deeply(
        \@runs,
        [ 'own', 'other' ],
        'Then the event of another process is run, not the echo'
    );
    Lemonldap::NG::Handler::Main::MsgActions::delMsgAction('test');
  };

# A broker that reports a reconnection once
package LostBroker;
our @ISA  = ('Lemonldap::NG::Common::MessageBroker::NoBroker');
our $lost = 0;
sub lostMessages { my $l = $lost; $lost = 0; return $l }

package main;

subtest 'Broker reconnection: configuration checked (#3940)' => sub {
    my $handler = 'Lemonldap::NG::Handler::PSGI::Main';
    my $reader  = $handler->tsv->{msgBrokerReader};
    my $class   = ref $reader;
    bless $reader, 'LostBroker';
    my $checks = 0;
    no warnings 'redefine';
    my $orig = \&Lemonldap::NG::Handler::Main::checkConf;
    local *Lemonldap::NG::Handler::Main::checkConf =
      sub { $checks++; $orig->(@_) };
    my $req = Lemonldap::NG::Common::PSGI::Request->new(
        { PATH_INFO => '/', REQUEST_URI => '/' } );

    $handler->checkEvent($req);
    is( $checks, 0, 'No reconnection: no configuration check' );
    $LostBroker::lost = 1;
    $handler->checkEvent($req);
    is( $checks, 1, 'Reconnection: configuration checked' );
    $handler->checkEvent($req);
    is( $checks, 1, 'Reported once' );
    bless $reader, $class;
};

subtest 'Expired and repeated events are skipped' => sub {
    my $handler = 'Lemonldap::NG::Handler::PSGI::Main';
    my $req     = Lemonldap::NG::Common::PSGI::Request->new(
        { PATH_INFO => '/', REQUEST_URI => '/' } );
    my ( @unlogs, @runs, $checks );
    no warnings 'redefine';
    local *Lemonldap::NG::Handler::Main::localUnlog =
      sub { push @unlogs, $_[2] };
    my $orig = \&Lemonldap::NG::Handler::Main::checkConf;
    local *Lemonldap::NG::Handler::Main::checkConf =
      sub { $checks++; $orig->(@_) };
    Lemonldap::NG::Handler::Main::MsgActions::addMsgAction( 'test',
        sub { die "test failure\n" if $_[1]->{die}; push @runs, $_[1]->{n} } );
    my $run = sub {
        @unlogs = @runs = ();
        $checks = 0;
        $pub->publish( 'llng_events', $_ ) foreach @_;
        $handler->checkEvent($req);
    };

    my $now = time;
    $run->(
        { action => 'unlog',   id      => 'old',    expires => $now - 1 },
        { action => 'unlog',   id      => 'recent', expires => $now + 100 },
        { action => 'newConf', expires => $now + 100 },
        { action => 'unlog',   id      => 'recent', expires => $now + 200 },
        { action => 'unlog',   id      => 'noexp' },
        { action => 'unlog',   id      => 'badexp', expires => 'abc' },
        { action => 'newConf' },
        { action => 'unlog', id  => 'other', origin  => 'host:1:1' },
        { action => 'test',  n   => 'old',   expires => $now - 1 },
        { action => 'test',  n   => 1 },
        { action => 'test',  die => 1 },
        { action => 'test',  n   => 2 },
        { action => 'test',  n   => 1 },
    );
    is_deeply(
        \@unlogs,
        [ 'recent', 'noexp', 'badexp', 'other' ],
        'unlog: expired one skipped, identical ones run once, without'
          . ' readable expiration run'
    );
    is( $checks, 1, 'Identical newConf events run once' );
    is_deeply(
        \@runs,
        [ 1, 2 ],
        'Other actions: expired and repeated ones, an event that dies'
    );
    Lemonldap::NG::Handler::Main::MsgActions::delMsgAction('test');
};

subtest 'publishEvent sets the expiration of its events' => sub {
    my $handler = 'Lemonldap::NG::Handler::PSGI::Main';
    my $req     = Lemonldap::NG::Common::PSGI::Request->new(
        { PATH_INFO => '/', REQUEST_URI => '/' } );
    my $sent;
    no warnings 'redefine';
    local *Lemonldap::NG::Handler::Main::runEvent = sub { $sent = $_[2] };
    my $expires = sub {
        my $action = shift;
        $handler->publishEvent( $req, { action => $action, @_ } );
        return defined $sent->{expires} ? $sent->{expires} - time : undef;
    };
    my $near = sub { defined $_[0] and abs( $_[0] - $_[1] ) <= 1 };
    my $add  = \&Lemonldap::NG::Handler::Main::MsgActions::addMsgAction;

    # unlog: local cache entries expire after 600 s, plus the clock margin
    is( $handler->tsv->{unlogLifetime}, 660, 'Default lifetime of unlog' );
    ok( $near->( $expires->('unlog'), 660 ), 'unlog expires after 660 s' );
    {
        local $handler->tsv->{unlogLifetime} = undef;
        is( $expires->('unlog'), undef, 'unlog without lifetime' );
    }
    is( $expires->('newConf'), undef, 'newConf never expires' );

    # Other actions: only with a lifetime
    $add->( 'test', sub { } );
    is( $expires->('test'), undef, 'Action without lifetime: no expiration' );
    ok( $near->( $expires->( 'test', expires => time + 30 ), 30 ),
        'Caller: its own expiration' );
    $add->( 'test', sub { }, 120 );
    ok( $near->( $expires->('test'), 120 ), 'Action with a lifetime' );
    is( $expires->( 'test', expires => undef ),
        undef, 'Caller: no expiration' );
    $add->( 'test', sub { }, sub { 40 } );
    ok( $near->( $expires->('test'), 40 ), 'Lifetime given by a sub' );
    $add->( 'test', sub { } );
    is( $expires->('test'), undef, 'Action added again without lifetime' );
    Lemonldap::NG::Handler::Main::MsgActions::delMsgAction('test');

    # Lifetime computed from the configuration (the tsv is restored after)
    my %tsv  = %{ $handler->tsv };
    my %conf = (
        globalStorage        => 'Apache::Session::File',
        handlerInternalCache => 15,
        localSessionStorage  => 'Cache::FileCache',
    );
    my $lifetime = sub {
        $handler->sessionStorageInit( { %conf, @_ } );
        return $handler->tsv->{unlogLifetime};
    };
    is( $lifetime->(), 660, 'Default expiration of the local cache' );
    is(
        $lifetime->(
            localSessionStorageOptions => { default_expires_in => 300 }
        ),
        360,
        'Expiration in seconds'
    );
    is(
        $lifetime->(
            localSessionStorageOptions => { default_expires_in => '2 minutes' }
        ),
        180,
        'Expiration in Cache::Cache syntax'
    );
    is(
        $lifetime->(
            localSessionStorageOptions => { default_expires_in => 'never' }
        ),
        undef,
        'Cache without expiration: events neither'
    );
    is(
        $lifetime->(
            localSessionStorageOptions => { default_expires_in => 5 },
            handlerInternalCache       => 30
        ),
        90,
        'Internal cache longer than the local cache'
    );
    delete $handler->tsv->{sessionCacheModule};
    is( $lifetime->( localSessionStorage => '' ),
        75, 'No local cache: internal cache of the process' );
    %{ $handler->tsv } = %tsv;
};

subtest 'localUnlog removes the local cache entry' => sub {
    my $handler = 'Lemonldap::NG::Handler::PSGI::Main';
    my $req     = Lemonldap::NG::Common::PSGI::Request->new(
        { PATH_INFO => '/', REQUEST_URI => '/' } );
    my $cache = Lemonldap::NG::Common::Apache::Session::Store::cache_for(
        $handler->tsv->{sessionCacheModule},
        $handler->tsv->{sessionCacheOptions}
    );
    $cache->set( 'unlogtest', '{"_session_id":"unlogtest"}' );
    $handler->localUnlog( $req, 'unlogtest' );
    is( $cache->get('unlogtest'), undef, 'Local cache entry removed' );
    $handler->localUnlog( $req, 'unlogtest' );
    pass('Removing a missing entry does not fail');

    # Modules like Apache::Session::REST store the hashed id in the cache
    local $handler->tsv->{hashedSessionStore} = 1;
    my $hashed = Lemonldap::NG::Common::Session::id2storage('unlogtest');
    $cache->set( $_, '{"_session_id":"unlogtest"}' )
      foreach ( 'unlogtest', $hashed );
    $handler->localUnlog( $req, 'unlogtest' );
    is( $cache->get($_), undef, "hashedSessionStore: entry $_ removed" )
      foreach ( 'unlogtest', $hashed );
};

clean_sessions();
done_testing();
