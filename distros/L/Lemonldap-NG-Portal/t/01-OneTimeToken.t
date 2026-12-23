use warnings;
use strict;
use Test::More;
use Time::Fake;

require 't/test-lib.pm';

my $res;

sub test {
    my ($client_opts) = @_;

    my $client = LLNG::Manager::Test->new(
        { ini => { portal => 'https://auth.example.com/', %$client_opts } } );
    my $ott;

    subtest "Create ::Lib::OneTimeToken instance" => sub {
        $ott =
          $client->p->loadModule('Lemonldap::NG::Portal::Lib::OneTimeToken');
        $ott->timeout(100);
        ok( $ott, "OTT instance successfully created" );
    };

    subtest "Get valid token and delete it" => sub {
        Time::Fake->offset(1000);
        my $id = $ott->createToken( { x => "1" } );
        ok( $id, "Token successfully created" );

        Time::Fake->offset(1090);
        my $token_data = $ott->getToken($id);
        is( $token_data->{_utime} + $client->p->conf->{timeout},
            1100, "Correct purge time" );
        is( $token_data->{x}, 1, "Correct data" );

        $token_data = $ott->getToken($id);
        ok( !$token_data, "Token id is no longer valid" );
    };

    subtest "Get expired token" => sub {
        Time::Fake->offset(1000);
        my $id = $ott->createToken( { x => "1" } );
        ok( $id, "Token successfully created" );

        Time::Fake->offset(1110);
        my $token_data = $ott->getToken($id);
        ok( !$token_data, "Token id is no longer valid" );
    };

    subtest "Get valid token without deleting it" => sub {
        Time::Fake->offset(1000);
        my $id = $ott->createToken( { x => "1" } );
        ok( $id, "Token successfully created" );

        Time::Fake->offset(1090);
        my $token_data = $ott->getToken( $id, 1 );
        is( $token_data->{_utime} + $client->p->conf->{timeout},
            1100, "Correct purge time" );
        is( $token_data->{x}, 1, "Correct data" );

        $token_data = $ott->getToken( $id, 1 );
        is( $token_data->{_utime} + $client->p->conf->{timeout},
            1100, "Correct purge time" );
        is( $token_data->{x}, 1, "Correct data" );

        Time::Fake->offset(1110);
        $token_data = $ott->getToken( $id, 1 );
        ok( !$token_data, "Token id is no longer valid" );
    };

    subtest "Update token" => sub {
        Time::Fake->offset(1000);
        my $id = $ott->createToken( { x => "1" } );
        ok( $id, "Token successfully created" );

        Time::Fake->offset(1090);
        my $token_data = $ott->getToken( $id, 1 );
        is( $token_data->{_utime} + $client->p->conf->{timeout},
            1100, "Correct purge time" );
        is( $token_data->{x}, 1, "Correct data" );

        is( $ott->updateToken( $id, 'x', 2 ),
            $id, "updateToken returns token id" );

        $token_data = $ott->getToken( $id, 1 );
        is( $token_data->{_utime} + $client->p->conf->{timeout},
            1100, "Correct purge time" );
        is( $token_data->{x}, 2, "Correct data" );

        Time::Fake->offset(1110);
        $token_data = $ott->getToken( $id, 1 );
        ok( !$token_data, "Token id is no longer valid" );
    };

    subtest "Update expired token" => sub {
        Time::Fake->offset(1000);
        my $id = $ott->createToken( { x => "1" } );
        ok( $id, "Token successfully created" );

        Time::Fake->offset(1110);
        ok( !$ott->updateToken( $id, 'x', 2 ), "updateToken returns undef" );

        my $token_data = $ott->getToken( $id, 1 );
        ok( !$token_data, "Token id is no longer valid" );
    };

    subtest "Token ids are unpredictable" => sub {
        Time::Fake->offset(1000);
        my $useCache = !$client_opts->{tokenUseGlobalStorage};
        my ( %seen, %random );
        my @ids = map { $ott->createToken( { x => $_ } ) } 1 .. 5;
        for my $id (@ids) {
            my $random;
            if ($useCache) {

                # _utime prefix (used to detect expired tokens) + random part
                like( $id, qr/^-?\d+_[0-9a-f]{64}$/,
                    "Token id has a 256-bit random part" );
                ($random) = $id =~ /_([0-9a-f]+)$/;
            }
            else {
                like( $id, qr/^[0-9a-f]{64}$/, "Token id is a session id" );
                $random = $id;
            }
            $seen{$id}++;
            $random{ $random // '' }++;
        }
        is( scalar( keys %seen ),   5, "All token ids differ" );
        is( scalar( keys %random ), 5, "All random parts differ" );

        my $id = $ids[0];
        ( my $wrong = $id ) =~ s/([0-9a-f])$/$1 eq '0' ? '1' : '0'/e;
        isnt( $wrong, $id, "Wrong id differs from the real one" );
        ok( !$ott->getToken( $wrong, 1 ),
            "Token with a wrong suffix is not found" );
        ok(
            !$ott->updateToken( $wrong, 'x', 2 ),
            "Token with a wrong suffix cannot be updated"
        );

        if ($useCache) {
            my ($prefix) = $id =~ /^(-?\d+)_/;
            ok( !$ott->getToken( "${prefix}_$_", 1 ),
                "Token with a 16-bit numeric suffix ($_) is not found" )
              for ( 0, 1, 65535 );
        }
        for my $i ( 0 .. $#ids ) {
            my $token_data = $ott->getToken( $ids[$i] );
            is( $token_data->{x}, $i + 1, "Token " . ( $i + 1 ) . " is valid" );
        }
    };
}

subtest "Test cache implementation" => sub {
    test( { tokenUseGlobalStorage => 0 } );
};

subtest "Test session implementation" => sub {
    test( { tokenUseGlobalStorage => 1 } );
};

clean_sessions();

done_testing();
