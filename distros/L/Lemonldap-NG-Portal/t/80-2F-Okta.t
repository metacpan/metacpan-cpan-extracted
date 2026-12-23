use warnings;
use Test::More;
use strict;
use IO::String;
use Data::Dumper;

require 't/test-lib.pm';
my $debug = 'error';
my @issued;

subtest "Choose Okta SMS" => sub {

    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel             => $debug,
                authentication       => 'Demo',
                userDB               => 'Same',
                okta2fActivation     => 1,
                okta2fAdminURL       => 'https://fake/',
                okta2fApiKey         => 'fake',
                okta2fLoginAttribute => "uid",
                restSessionServer    => 1,
            }
        }
    );

    my $res;
    ok( $res = $client->_get( '/', accept => 'text/html' ), 'Get Portal', );
    my ( $host, $url, $query ) =
      expectForm( $res, '#', undef, 'user', 'password' );

    $query =~ s/user=/user=dwho/;
    $query =~ s/password=/password=dwho/;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Auth query'
    );

    ( $host, $url, $query ) = expectForm( $res, undef, '/okta2fchoice' );

    $query .= '&sf=sms2gt8gzgEBPUWBIFHN';
    ok(
        $res = $client->_post(
            '/okta2fchoice',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Choose SMS'
    );

    ( $host, $url, $query ) =
      expectForm( $res, undef, '/okta2fcheck?skin=bootstrap' );

    $query =~ s/extcode=/extcode=1234/;
    ok(
        $res = $client->_post(
            '/okta2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Send code'
    );
    my $id   = expectCookie($res);
    my $attr = expectSessionAttributes(
        $client, $id,
        _auth => "Demo",
        _2f   => "okta",
    );
    $client->logout($id);
};

subtest "Choose Okta Push" => sub {

    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel             => $debug,
                authentication       => 'Demo',
                userDB               => 'Same',
                okta2fActivation     => 1,
                okta2fAdminURL       => 'https://fake/',
                okta2fApiKey         => 'fake',
                okta2fLoginAttribute => "uid",
                restSessionServer    => 1,
            }
        }
    );

    my $res;
    ok( $res = $client->_get( '/', accept => 'text/html' ), 'Get Portal', );
    my ( $host, $url, $query ) =
      expectForm( $res, '#', undef, 'user', 'password' );

    $query =~ s/user=/user=msmith/;
    $query =~ s/password=/password=msmith/;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Auth query'
    );

    ( $host, $url, $query ) = expectForm( $res, undef, '/okta2fchoice' );

    $query .= '&sf=opf9xr59yyB0t7RL9417';
    ok(
        $res = $client->_post(
            '/okta2fchoice',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Choose SMS'
    );

    ( $host, $url, $query ) = expectForm( $res, undef, '/okta2fcheck' );

    $query =~ s/extcode=/extcode=1234/;
    ok(
        $res = $client->_post(
            '/okta2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Send code'
    );
    my $id   = expectCookie($res);
    my $attr = expectSessionAttributes(
        $client, $id,
        _auth => "Demo",
        _2f   => "okta",
    );
    $client->logout($id);
};

subtest "Reject a factor id that was not listed for the user" => sub {

    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel             => $debug,
                authentication       => 'Demo',
                userDB               => 'Same',
                okta2fActivation     => 1,
                okta2fAdminURL       => 'https://fake/',
                okta2fApiKey         => 'fake',
                okta2fLoginAttribute => "uid",
                restSessionServer    => 1,
            }
        }
    );

    my $res;
    ok( $res = $client->_get( '/', accept => 'text/html' ), 'Get Portal', );
    my ( $host, $url, $query ) =
      expectForm( $res, '#', undef, 'user', 'password' );

    $query =~ s/user=/user=dwho/;
    $query =~ s/password=/password=dwho/;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Auth query'
    );

    ( $host, $url, $query ) = expectForm( $res, undef, '/okta2fchoice' );

    foreach my $sf (
        '..%2F..%2FoktaID0fTheFakeUsermsmith%2Flifecycle%2Freset_factors%23',
        'sms9i0k87tZuc9aoU417', 'ostf2gsyictRQDSGTDZE', '' )
    {
        @issued = ();
        my $forged = "$query&sf=$sf";
        ok(
            $res = $client->_post(
                '/okta2fchoice',
                IO::String->new($forged),
                length => length($forged),
                accept => 'text/html',
            ),
            "Choose forged factor '$sf'"
        );
        expectPortalError( $res, 24 );
        is( scalar @issued, 0, 'Okta API was not called' )
          or explain \@issued;
    }

    # A listed factor is still accepted with the same token
    @issued = ();
    $query .= '&sf=sms2gt8gzgEBPUWBIFHN';
    ok(
        $res = $client->_post(
            '/okta2fchoice',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Choose SMS'
    );
    expectForm( $res, undef, '/okta2fcheck?skin=bootstrap' );
    is_deeply(
        \@issued,
        [ [ 'oktaID0fTheFakeUserdwho', 'sms2gt8gzgEBPUWBIFHN' ] ],
        'Listed factor was issued'
    );
};

subtest "Okta API URLs and body are escaped" => sub {
    my @requests;
    my $fake = bless {
        conf => { okta2fAdminURL => 'https://fake' },
        ua   => bless( { requests => \@requests }, 'FakeOktaUA' ),
      },
      'FakeOktaLib';

    Lemonldap::NG::Portal::Lib::Okta::issueFactor( $fake, 'u1',
        '../../u2/lifecycle/reset_factors#' );
    is(
        $requests[0]->uri->as_string,
        'https://fake/api/v1/users/u1/factors/'
          . '..%2F..%2Fu2%2Flifecycle%2Freset_factors%23/verify',
        'Factor id is escaped in issueFactor URL'
    );

    Lemonldap::NG::Portal::Lib::Okta::verifyFactor( $fake, 'u1/../u2', 'f1',
        '12"}, "x": "y' );
    is(
        $requests[1]->uri->as_string,
        'https://fake/api/v1/users/u1%2F..%2Fu2/factors/f1/verify',
        'User id is escaped in verifyFactor URL'
    );
    is_deeply(
        JSON::from_json( $requests[1]->content ),
        { passCode => '12"}, "x": "y' },
        'passCode is JSON-encoded'
    );
};

clean_sessions();

done_testing();

# Override Okta API
# Sample data from https://developer.okta.com/docs/reference/core-okta-api/
# dwho -> SMS
# msmith -> PUSH

no warnings 'redefine';

sub Lemonldap::NG::Portal::2F::Okta::searchProfile {
    my ( $self, $okta_login ) = @_;
    return '[
  {
    "id": "oktaID0fTheFakeUser' . $okta_login . '",
    "status": "ACTIVE",
    "created": "2013-06-24T16:39:18.000Z",
    "activated": "2013-06-24T16:39:19.000Z",
    "statusChanged": "2013-06-24T16:39:19.000Z",
    "lastLogin": "2013-06-24T17:39:19.000Z",
    "lastUpdated": "2013-07-02T21:36:25.344Z",
    "passwordChanged": "2013-07-02T21:36:25.344Z",
    "profile": {
      "firstName": "Isaac",
      "lastName": "Brock",
      "email": "isaac.brock@example.com",
      "login": "isaac.brock@example.com",
      "mobilePhone": "555-415-1337"
    },
    "credentials": {
      "password": {},
      "recovery_question": {
        "question": "Who iss a major player in the cowboy scene?"
      },
      "provider": {
        "type": "OKTA",
        "name": "OKTA"
      }
    },
    "_links": {
      "self": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser"
      }
    }
  }
]';

}

sub Lemonldap::NG::Portal::2F::Okta::searchFactors {
    my ( $self, $okta_userid ) = @_;
    return '[
  {
    "id": "ufs2bysphxKODSZKWVCT",
    "factorType": "question",
    "provider": "OKTA",
    "vendorName": "OKTA",
    "status": "ACTIVE",
    "created": "2014-04-15T18:10:06.000Z",
    "lastUpdated": "2014-04-15T18:10:06.000Z",
    "profile": {
      "question": "favorite_art_piece",
      "questionText": "What is your favorite piece of art?"
    },
    "_links": {
      "questions": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/questions",
        "hints": {
          "allow": [
            "GET"
          ]
        }
      },
      "self": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/ufs2bysphxKODSZKWVCT",
        "hints": {
          "allow": [
            "GET",
            "DELETE"
          ]
        }
      },
      "user": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser",
        "hints": {
          "allow": [
            "GET"
          ]
        }
      }
    }
  },
  {
    "id": "ostf2gsyictRQDSGTDZE",
    "factorType": "token:software:totp",
    "provider": "OKTA",
    "status": "PENDING_ACTIVATION",
    "created": "2014-06-27T20:27:33.000Z",
    "lastUpdated": "2014-06-27T20:27:33.000Z",
    "profile": {
      "credentialId": "dade.murphy@example.com"
    },
    "_links": {
      "next": {
        "name": "activate",
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/ostf2gsyictRQDSGTDZE/lifecycle/activate",
        "hints": {
          "allow": [
            "POST"
          ]
        }
      },
      "self": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/ostf2gsyictRQDSGTDZE",
        "hints": {
          "allow": [
            "GET"
          ]
        }
      },
      "user": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser",
        "hints": {
          "allow": [
            "GET"
          ]
        }
      }
    },
    "_embedded": {
      "activation": {
        "timeStep": 30,
        "sharedSecret": "HE64TMLL2IUZW2ZLB",
        "encoding": "base32",
        "keyLength": 16
      }
    }
  },
  {
    "id": "sms2gt8gzgEBPUWBIFHN",
    "factorType": "sms",
    "provider": "OKTA",
    "status": "ACTIVE",
    "created": "2014-06-27T20:27:26.000Z",
    "lastUpdated": "2014-06-27T20:27:26.000Z",
    "profile": {
      "phoneNumber": "+1-555-415-1337"
    },
    "_links": {
      "verify": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/sms2gt8gzgEBPUWBIFHN/verify",
        "hints": {
          "allow": [
            "POST"
          ]
        }
      },
      "self": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/sms2gt8gzgEBPUWBIFHN",
        "hints": {
          "allow": [
            "GET",
            "DELETE"
          ]
        }
      },
      "user": {
        "href": "https://fake/api/v1/users/oktaID0fTheFakeUser",
        "hints": {
          "allow": [
            "GET"
          ]
        }
      }
    }
  }
]' if ( $okta_userid eq "oktaID0fTheFakeUserdwho" );

    return '[
   {
      "_links" : {
         "self" : {
            "hints" : {
               "allow" : [
                  "GET",
                  "DELETE"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/sms9i0k87tZuc9aoU417"
         },
         "user" : {
            "hints" : {
               "allow" : [
                  "GET"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417"
         },
         "verify" : {
            "hints" : {
               "allow" : [
                  "POST"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/sms9i0k87tZuc9aoU417/verify"
         }
      },
      "created" : "2023-10-13T13:10:41.000Z",
      "factorType" : "sms",
      "id" : "sms9i0k87tZuc9aoU417",
      "lastUpdated" : "2023-10-13T13:10:41.000Z",
      "profile" : {
         "phoneNumber" : "+33611223344"
      },
      "provider" : "OKTA",
      "status" : "ACTIVE",
      "vendorName" : "OKTA"
   },
   {
      "_links" : {
         "self" : {
            "hints" : {
               "allow" : [
                  "GET",
                  "DELETE"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/opf9xr59yyB0t7RL9417"
         },
         "user" : {
            "hints" : {
               "allow" : [
                  "GET"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417"
         },
         "verify" : {
            "hints" : {
               "allow" : [
                  "POST"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/opf9xr59yyB0t7RL9417/verify"
         }
      },
      "created" : "2023-11-10T14:52:42.000Z",
      "factorType" : "push",
      "id" : "opf9xr59yyB0t7RL9417",
      "lastUpdated" : "2023-11-10T14:52:42.000Z",
      "profile" : {
         "credentialId" : "fakeid",
         "deviceType" : "SmartPhone_Android",
         "keys" : [
            {
               "e" : "AQAB",
               "kid" : "default",
               "kty" : "RSA",
               "n" : "XXXX",
               "use" : "sig"
            }
         ],
         "name" : "Sonic screwdriver",
         "platform" : "ANDROID",
         "version" : "69:2023-01-01"
      },
      "provider" : "OKTA",
      "status" : "ACTIVE",
      "vendorName" : "OKTA"
   },
   {
      "_links" : {
         "self" : {
            "hints" : {
               "allow" : [
                  "GET",
                  "DELETE"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/ost9xr59yz67Ko0XE417"
         },
         "user" : {
            "hints" : {
               "allow" : [
                  "GET"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417"
         },
         "verify" : {
            "hints" : {
               "allow" : [
                  "POST"
               ]
            },
            "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/ost9xr59yz67Ko0XE417/verify"
         }
      },
      "created" : "2023-11-10T14:52:42.000Z",
      "factorType" : "token:software:totp",
      "id" : "ost9xr59yz67Ko0XE417",
      "lastUpdated" : "2023-11-10T14:52:42.000Z",
      "profile" : {
         "credentialId" : "fakeid"
      },
      "provider" : "OKTA",
      "status" : "ACTIVE",
      "vendorName" : "OKTA"
   }
]' if ( $okta_userid eq "oktaID0fTheFakeUsermsmith" );

}

sub Lemonldap::NG::Portal::2F::Okta::issueFactor {
    my ( $self, $okta_userid, $okta_factorid ) = @_;
    push @issued, [ $okta_userid, $okta_factorid ];
    return '{
    "factorResult": "CHALLENGE",
    "profile": {
        "phoneNumber": "+12532236986"
    },
    "_links": {
        "verify": {
            "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/smsszf1YNUtGWTx4j0g3/verify",
            "hints": {
                "allow": [
                    "POST"
                ]
            }
        },
        "factor": {
            "href": "https://fake/api/v1/users/oktaID0fTheFakeUser/factors/smsszf1YNUtGWTx4j0g3",
            "hints": {
                "allow": [
                    "GET",
                    "DELETE"
                ]
            }
        }
    }
}' if ( $okta_userid eq "oktaID0fTheFakeUserdwho" );
    return '{
   "_links" : {
      "cancel" : {
         "hints" : {
            "allow" : [
               "DELETE"
            ]
         },
         "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/opf9xr59yyB0t7RL9417/transactions/v2mst.vc7bYhbFSmSVHbiGwCsxqw"
      },
      "poll" : {
         "hints" : {
            "allow" : [
               "GET"
            ]
         },
         "href" : "https://fake/api/v1/users/00u9i07w7r7L9t2u3417/factors/opf9xr59yyB0t7RL9417/transactions/v2mst.vc7bYhbFSmSVHbiGwCsxqw"
      }
   },
   "expiresAt" : "2024-03-08T15:04:53.000Z",
   "factorResult" : "WAITING",
   "profile" : {
      "credentialId" : "fakeid",
      "deviceType" : "SmartPhone_Android",
      "keys" : [
         {
            "e" : "AQAB",
            "kid" : "default",
            "kty" : "RSA",
            "n" : "XXXX",
            "use" : "sig"
         }
      ],
      "name" : "Sonic Screwdriver",
      "platform" : "ANDROID",
      "version" : "69:2023-01-01"
   }
}' if ( $okta_userid eq "oktaID0fTheFakeUsermsmith" );
}

sub Lemonldap::NG::Portal::2F::Okta::pollFactor {
    return '{
  "factorResult": "SUCCESS"
}';

}

sub Lemonldap::NG::Portal::2F::Okta::verifyFactor {
    return '{
  "factorResult": "SUCCESS"
}';

}

package FakeOktaLib;
sub conf   { $_[0]->{conf} }
sub ua     { $_[0]->{ua} }
sub logger { $_[0] }
sub error  { }

package FakeOktaUA;
use HTTP::Response;

sub request {
    my ( $self, $request ) = @_;
    push @{ $self->{requests} }, $request;
    return HTTP::Response->new( 200, 'OK', [], '{}' );
}
