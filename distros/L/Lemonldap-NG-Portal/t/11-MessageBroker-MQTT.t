use strict;
use Test::More;
use IO::String;
use Time::Fake;

our $noMqtt;
our $started;

BEGIN {
    require 't/test-lib.pm';
    eval {
        require Lemonldap::NG::Common::MessageBroker::MQTT;
        require 't/activemq/activemq.pm';
    };
    if ($@) {
        $noMqtt = $@;
    }
}

# Records the calls instead of sending them
package FakeMqtt;
our @calls;
sub publish { shift; push @calls, [ 'publish', @_ ] }
sub retain  { shift; push @calls, [ 'retain',  @_ ] }

package main;

SKIP: {
    skip( "One dep is missing: $noMqtt", 1 ) if $noMqtt;
    subtest 'Only newConf is retained' => sub {
        my $broker = bless { mqtt => bless( {}, 'FakeMqtt' ) },
          'Lemonldap::NG::Common::MessageBroker::MQTT';
        $broker->publish( 'llng_events', { action => 'newConf' } );
        $broker->publish( 'llng_events', { action => 'unlog', id => 'x' } );
        is( $FakeMqtt::calls[0]->[0], 'retain', 'newConf is retained' );
        is( $FakeMqtt::calls[0]->[1], 'llng/llng_events', 'on its topic' );
        is( $FakeMqtt::calls[1]->[0], 'publish', 'unlog is not retained' );
    };
}

SKIP: {
    skip( "LLNGTESTMQTT isn't set",      1 ) unless $ENV{LLNGTESTMQTT};
    skip( "One dep is missing: $noMqtt", 1 ) if $noMqtt;
    eval { &startActiveMq };
    skip( $@, 1 ) if $@;
    $started++;
    my $client = LLNG::Manager::Test->new( {
            ini => {
                messageBroker        => '::MQTT',
                messageBrokerOptions => &MQTT_PARAMS,
            }
        }
    );
    my $pub = Lemonldap::NG::Common::MessageBroker::MQTT->new( {
            messageBrokerOptions => &MQTT_PARAMS,
        }
    );

    # Simple test to verify that unlog is well propagated inside portal
    subtest "Simple login/logout" => sub {
        my $id = $client->login('dwho');

        # Real wait time needed here since ActiveMQ is asynchronous
        sleep 1;
        $client->logout($id);
    };

    # Test to verify that cache is cleaned when an unlog event is read
    # from pub/sub
    subtest "External logout" => sub {
        my $id = $client->login('dwho');
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . "/$id"
            ),
            'Delete session from global storage'
        );
        my $sd = $client->ini->{globalStorageOptions}->{Directory};
        note "Push unlog event";
        $pub->publish( 'llng_events', { action => 'unlog', id => $id } );

        # Real wait time needed here since ActiveMQ is asynchronous
        sleep 1;
        Time::Fake->offset('+6s');
        my $res;
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Try / after 6 seconds' );
        expectReject($res);
    };

    # Test to verify that:
    #  - unlog event only unlog the good id
    #  - session destroyed without event still exist in cache
    subtest "External logout with 2 ids" => sub {
        my $id  = $client->login('dwho');
        my $id2 = $client->login('french');
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . "/$id"
            ),
            'Delete session from global storage'
        );
        my $sd = $client->ini->{globalStorageOptions}->{Directory};
        note "Push unlog event";
        $pub->publish( 'llng_events', { action => 'unlog', id => $id } );

        # Real wait time needed here since ActiveMQ is asynchronous
        sleep 1;

        # 6+6 because time already updated to +6
        Time::Fake->offset('+12s');
        my $res;
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Try / after 6 seconds' );
        expectReject($res);
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . "/$id2"
            ),
            'Delete session from global storage'
        );
        Time::Fake->offset('+18s');
        ok(
            $res = $client->_get( '/', cookie => "lemonldap=$id2" ),
            'Try with unlogged user without event (still in cache)'
        );
        expectOK($res);
    };

    # A process that subscribes after a newConf (new or reconnected one)
    # receives it from the server
    subtest 'Retained newConf sent to a new subscriber' => sub {
        $pub->publish( 'llng_events', { action => 'newConf' } );
        $pub->publish( 'llng_events', { action => 'unlog', id => 'x' } );

        # Real wait time needed here since ActiveMQ is asynchronous
        sleep 1;
        my $sub = Lemonldap::NG::Common::MessageBroker::MQTT->new( {
                messageBrokerOptions => &MQTT_PARAMS,
            }
        );
        $sub->subscribe('llng_events');
        my @msgs;
        for ( 1 .. 5 ) {
            while ( my $msg = $sub->getNextMessage( 'llng_events', 1 ) ) {
                push @msgs, $msg;
            }
            last if @msgs;
        }
        is( scalar @msgs,       1,         'One message received' );
        is( $msgs[0]->{action}, 'newConf', 'It is the newConf' );
    };
}

eval { &stopActiveMq } if $started;

clean_sessions();
done_testing();
