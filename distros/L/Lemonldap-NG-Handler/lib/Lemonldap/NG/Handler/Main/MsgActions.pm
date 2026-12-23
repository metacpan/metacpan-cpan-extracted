package Lemonldap::NG::Handler::Main::MsgActions;

use strict;
use Exporter 'import';

our @EXPORT = qw(msgActions addMsgAction delMsgAction);

our $msgActions = {
    newConf => sub {
        my ( $class, $msg, $req ) = @_;
        unless ( $class->checkConf() ) {
            $class->logger->error("$class: No configuration found");
            $req->data->{noTry} = 1;
        }
    },
    unlog => sub {
        my ( $class, $msg, $req ) = @_;
        $class->localUnlog( $req, $msg->{id} );
    },
};

# Lifetime in seconds of the events of an action: publishEvent gives them an
# expiration time, and checkEvent skips them once expired. A number, or a sub
# that gets the handler class and returns a number or undef. An action
# without lifetime has events that never expire
our $msgLifetimes = {

    # unlog cleans the session caches: useless once their entries have
    # expired (see sessionStorageInit)
    unlog => sub { $_[0]->tsv->{unlogLifetime} },
};

sub msgActions { return $msgActions }

sub msgLifetime {
    my ( $class, $name ) = @_;
    my $lifetime = $msgLifetimes->{ $name // '' };
    return ref($lifetime) eq 'CODE' ? $lifetime->($class) : $lifetime;
}

# addMsgAction( $name, $sub, $lifetime ): $lifetime is optional, see
# $msgLifetimes (an action added again without lifetime has none). Whatever
# their action, identical events read together are run once (see checkEvent):
# an action must give the same result when run twice with the same event
sub addMsgAction {
    my ( $name, $sub, $lifetime ) = @_;
    $msgActions->{$name} = $sub;
    if ( defined $lifetime ) {
        $msgLifetimes->{$name} = $lifetime;
    }
    else {
        delete $msgLifetimes->{$name};
    }
}

sub delMsgAction {
    my ($name) = @_;
    delete $msgActions->{$name};
    delete $msgLifetimes->{$name};
}

1;
