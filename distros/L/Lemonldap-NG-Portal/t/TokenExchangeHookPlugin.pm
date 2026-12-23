package t::TokenExchangeHookPlugin;

# Token exchange plugin answering only for its own subject_token: used to check
# that the other token exchange plugins let it handle its requests

use Mouse;
use JSON;
use Lemonldap::NG::Portal::Main::Constants qw(PE_OK PE_SENDRESPONSE);

extends 'Lemonldap::NG::Portal::Main::Plugin';

use constant hook => { oidcGotTokenExchange => 'tokenExchange' };

sub init { 1 }

sub tokenExchange {
    my ( $self, $req, $rp ) = @_;
    return PE_OK
      unless ( $req->param('subject_token') // '' ) eq 'custom-subject-token';
    $req->response( [
            200,
            [ 'Content-Type' => 'application/json' ],
            [ to_json( { handled_by => 'TokenExchangeHookPlugin' } ) ]
        ]
    );
    return PE_SENDRESPONSE;
}

1;
