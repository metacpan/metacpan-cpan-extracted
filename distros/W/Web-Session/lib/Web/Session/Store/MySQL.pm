package Web::Session::Store::MySQL;

use strict;

use Web::Session::Store::DBI;
use Apache::Session::Store::MySQL;

our @ISA =
  qw(Web::Session::Store::DBI Apache::Session::Store::MySQL);
our $VERSION = '1.2.0';

sub connection {
    my ( $self, $session ) = @_;

    # AutoCommit on: see "Why AutoCommit differs" in Store/DBI.pm
    $self->_connection( $session, 'Apache::Session::Store::MySQL',
        { RaiseError => 1, AutoCommit => 1 } );
    if ( $self->{dbh}->{Driver}->{Name} eq "mysql" ) {
        $self->{dbh}->{mysql_enable_utf8} = 1;
    }
}

# A new session is written once (see "New sessions written once" in
# Store/DBI.pm), unless the caller gives its own Handle
sub insert {
    my ( $self, $session ) = @_;
    return $self->SUPER::insert($session)
      if ( exists $session->{args}->{Handle} );
    $self->connection($session);
    return $self->_deferInsert($session);
}

sub update {
    my ( $self, $session ) = @_;
    return 1 if ( $self->_insertPending($session) );
    return $self->SUPER::update($session);
}

sub remove {
    my ( $self, $session ) = @_;
    return 1 if ( $self->_removePending );
    return $self->SUPER::remove($session);
}

sub DESTROY {
    my ($self) = @_;
    $self->_destroyPending;
    $self->SUPER::DESTROY;
}

1;

