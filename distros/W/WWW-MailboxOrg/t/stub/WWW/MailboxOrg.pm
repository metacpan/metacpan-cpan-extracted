package WWW::MailboxOrg;

# ABSTRACT: Stub des Clients, damit der CLI-Test ohne Netzzugriff laeuft

use strict;
use warnings;

our $VERSION = '0.100';

sub new {
    my ( $class, %args ) = @_;
    return bless { %args }, $class;
}

sub token { return $_[0]{token} }

sub login {
    my ($self) = @_;
    $self->{token} = 'stub-session';
    return { session => $self->{token} };
}

sub logout {
    my ($self) = @_;
    delete $self->{token};
    return;
}

sub account { return $_[0] }

sub list {
    my ($self) = @_;
    die "Mailbox.org API error: not authenticated\n" if !$self->{token};
    return {
        accounts => [
            { account => 'user@example.com', active => 1 },
        ],
    };
}

1;
