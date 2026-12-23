
package Lemonldap::NG::Common::Apache::Session::Store;

use strict;
use JSON;

our $VERSION = '2.24.0';

# Cache objects of this process, see cache_for()
our %CACHES;

sub new {
    my $class = shift;
    return bless {}, $class;
}

# The backend is written first, then the cache gets what it stored: a store
# may replace $session->{serialized} (merge of concurrent updates). If the
# backend dies, the cache entry is removed, whatever updateCache says, and the
# error is raised again. Only a die is a failure: stores return anything
# (Apache::Session doesn't specify it), a false value included. So a session
# deleted while it was tied (logout, revocation, purge on another node) stops
# being served from this cache only if the store dies when it refuses to
# write it back (Web::Session's Redis and SQL stores do); with the others, only
# the order changes. A write that fails because the backend is unreachable
# also stops serving the session from this cache.
sub insert {
    my ( $self, $session ) = @_;
    $self->{args} = $session->{args};
    my $res = $self->_writeBackend( 'insert', $session );

    # Set replaces the entry: no read nor removal first
    $self->storeInCache( $session->{data}->{_session_id},
        $session->{serialized} );
    return $res;
}

sub update {
    my ( $self, $session ) = @_;
    $self->{args} = $session->{args};
    my $mode = _cacheMode($session);
    my $id   = $session->{data}->{_session_id};

    return $self->storeInCache( $id, $session->{serialized} )
      if ( $mode == 2 );
    my $res = $self->_writeBackend( 'update', $session );
    $self->storeInCache( $id, $session->{serialized} ) unless ( $mode == -1 );
    return $res;
}

sub _writeBackend {
    my ( $self, $method, $session ) = @_;
    my $res;
    return $res if ( eval { $res = $self->module->$method($session); 1 } );
    my $err = $@;
    $self->removeFromCache( $session->{data}->{_session_id} );
    die $err;
}

# updateCache: -1 for the backend only, 2 for the cache only, otherwise both
sub _cacheMode {
    my ($session) = @_;
    return $session->{args}->{updateCache} // 0;
}

sub materialize {
    my $self    = shift;
    my $session = shift;
    $self->{args} = $session->{args};

    # Get session from cache
    my $id = $session->{data}->{_session_id};
    my $cached;
    if ( !$self->{args}->{noCache} and $cached = $self->getFromCache($id) ) {

        # one read of the cache entry, then its check
        $session->{serialized} = $cached;
        eval { JSON::from_json( $session->{serialized} ); };
        if ($@) {
            print STDERR "Local data corrupted, ignore cached session\n";
            $session->{serialized} = undef;
        }
        else {
            return;
        }
    }

    # Get session from backend
    $self->module->materialize($session);

    # Store session in cache
    $self->storeInCache( $id, $session->{serialized} );

    return;
}

sub remove {
    my $self    = shift;
    my $session = shift;
    $self->{args} = $session->{args};

    unless ( _cacheMode($session) == -1 ) {

        # Remove session from cache (removing a missing entry does nothing:
        # no read first)
        my $id = $session->{data}->{_session_id};
        $self->removeFromCache($id);
    }

    unless ( _cacheMode($session) == 2 ) {

        # Remove session from backend
        return $self->module->remove($session);
    }
}

sub close {
    my $self    = shift;
    my $session = shift;
    $self->{args} = $session->{args};

    return $self->module->close;
}

sub module {
    my $self = shift;
    return $self->{args}->{object_store};
}

# One cache object per process and per (module, options), shared by every
# tied session and by the lock: populate() builds a new Store and a new Lock
# for each tie, and each used to compile "use $module" in a string eval and
# construct its own cache object (a Cache::FileCache is only its options:
# every get or set reads or writes its files). The object is kept as long as
# the options are the same, a configuration reload included; other options
# get another object. Options that JSON cannot encode (code, objects) get a
# new object at each call, as before.
sub cache_for {
    my ( $module, $options ) = @_;
    my $key = eval {
        $module . "\0"
          . ( $options ? JSON->new->canonical->encode($options) : '' );
    };
    return _new_cache( $module, $options ) unless defined $key;
    return $CACHES{$key} //= _new_cache( $module, $options );
}

sub _new_cache {
    my ( $module, $options ) = @_;
    eval "use $module;";
    return $module->new($options);
}

sub cache {
    my $self = shift;

    return $self->{cache} if $self->{cache};

    $self->{cache} = cache_for( $self->{args}->{localStorage},
        $self->{args}->{localStorageOptions} );

    return $self->{cache};
}

sub storeInCache { _cache_call( 'set', @_ ); }

sub getFromCache { _cache_call( 'get', @_ ); }

sub removeFromCache { _cache_call( 'remove', @_ ); }

sub _cache_call {
    my ( $sub, $self, @args ) = @_;
    my $res = eval { $self->cache->$sub(@args); };
    print STDERR "Unable to use cache: $@\n" if $@;
    return $res;
}

1;
