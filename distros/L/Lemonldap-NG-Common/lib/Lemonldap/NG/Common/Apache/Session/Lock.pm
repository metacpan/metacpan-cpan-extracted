
package Lemonldap::NG::Common::Apache::Session::Lock;

use strict;
use Lemonldap::NG::Common::Apache::Session::Store;

our $VERSION = '2.24.0';

sub new {
    my $class   = shift;
    my $session = shift;

    my $self = {};
    $self->{args} = $session->{args};
    bless $self, $class;
    return $self;
}

sub module {
    my $self = shift;
    return $self->{args}->{lock_manager};
}

sub cache {
    my $self = shift;

    return $self->{cache} if $self->{cache};

    # the cache object of the store (one per process and options)
    $self->{cache} = Lemonldap::NG::Common::Apache::Session::Store::cache_for(
        $self->{args}->{localStorage},
        $self->{args}->{localStorageOptions} );

    return $self->{cache};
}

sub acquire_read_lock {
    my $self    = shift;
    my $session = shift;

    # A Null lock manager (Browseable PgJSON, Redis...) locks nothing: no
    # read of the cache entry to decide whether to skip it, as the store
    # reads that entry right after (Apache::Session::restore: the lock, then
    # materialize)
    return $self->module->acquire_read_lock($session)
      if $self->module->isa('Apache::Session::Lock::Null');

    # Get session from cache
    my $id = $session->{data}->{_session_id};
    if ( $self->cache->get($id) ) {

        # got session from cache, no need to ask for locks
    }
    else {
        $self->module->acquire_read_lock($session);
    }
}

sub acquire_write_lock {
    my $self    = shift;
    my $session = shift;

    $self->module->acquire_write_lock($session);
}

sub release_write_lock {
    my $self    = shift;
    my $session = shift;

    $self->module->release_write_lock($session);
}

sub release_all_locks {
    my $self    = shift;
    my $session = shift;

    $self->module->release_all_locks($session);
}

1;

