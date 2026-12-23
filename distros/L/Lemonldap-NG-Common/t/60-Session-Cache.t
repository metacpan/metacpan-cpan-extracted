use warnings;

use Apache::Session::File;
use Cache::FileCache;
use File::Find;
use File::Path;
use File::Temp;
use JSON;
use Test::More;

BEGIN {
    use_ok('Lemonldap::NG::Common::Apache::Session');
    use_ok('Lemonldap::NG::Common::Session');
}

my $dir         = File::Temp::tempdir( CLEANUP => 1 );
my $sessionsdir = "$dir/sessions";
my $cachedir    = "$dir/cache";

mkdir $sessionsdir;
mkdir "$sessionsdir/lock";
mkdir $cachedir;

my %session;

my $cacheOpts = {
    namespace            => 'llng',
    cache_root           => $cachedir,
    allow_cache_for_root => 1,
};

my $args = {
    localStorage        => 'Cache::FileCache',
    localStorageOptions => $cacheOpts,
    backend             => 'Apache::Session::File',
    Directory           => $sessionsdir,
    LockDirectory       => "$sessionsdir/lock",
};

ok( tie( %session, 'Lemonldap::NG::Common::Apache::Session', undef, $args ),
    'Create session' );
my $id;
ok( $id = $session{_session_id}, "Get session id $id" );

$session{aa} = 'bb';
untie %session;

my $cache = Cache::FileCache->new($cacheOpts);
my $cacheData;

# Cache corruption
$cache->set( $id, '{"a":k' );
ok( tie( %session, 'Lemonldap::NG::Common::Apache::Session', $id, $args ),
    'Get session' );
ok( $session{aa} eq 'bb', 'Session is restored' );

$session{bb} = 'cc';
untie %session;

# Cache deletion
rmtree $cachedir;
mkdir $cachedir;
chmod 0555, $cachedir;

ok( tie( %session, 'Lemonldap::NG::Common::Apache::Session', $id, $args ),
    'Get session' );
ok( $session{bb} eq 'cc', 'Session is restored' );
untie %session;

chmod 0755, $cachedir;

ok( tie( %session, 'Lemonldap::NG::Common::Apache::Session', $id, $args ),
    'Get session' );
untie %session;

ok( unlink("$sessionsdir/$id"), 'Drop session' );

ok( tie( %session, 'Lemonldap::NG::Common::Apache::Session', $id, $args ),
    'get session from cache' );
ok( $session{bb} eq 'cc', 'cached session is valid' );
untie %session;

rmtree $cachedir;
mkdir $cachedir;

eval { tie( %session, 'Lemonldap::NG::Common::Apache::Session', $id, $args ) };
ok( $@, 'Error when session and cache are inexitent' );

# A cache module that counts its constructions and reads
package CountingCache;
our ( $new, $get, %data ) = ( 0, 0 );
sub new    { $new++; bless {}, shift }
sub get    { $get++; $data{ $_[1] } }
sub set    { $data{ $_[1] } = $_[2] }
sub remove { delete $data{ $_[1] } }

package main;
use Scalar::Util 'refaddr';

subtest 'One cache object per process and options (#3937)' => sub {
    my $cache_for = \&Lemonldap::NG::Common::Apache::Session::Store::cache_for;
    is(
        refaddr( $cache_for->( 'Cache::FileCache', {%$cacheOpts} ) ),
        refaddr( $cache_for->( 'Cache::FileCache', $cacheOpts ) ),
        'Equal options give the same object'
    );
    isnt(
        refaddr(
            $cache_for->(
                'Cache::FileCache', { %$cacheOpts, namespace => 'x' }
            )
        ),
        refaddr( $cache_for->( 'Cache::FileCache', $cacheOpts ) ),
        'Other options give another object'
    );
    my $opts = { cb => sub { } };
    my ( $c1, $c2 );
    ok(
        eval { $c1 = $cache_for->( 'CountingCache', $opts ) },
        'Options that JSON cannot encode are accepted'
    ) or diag $@;
    $c2 = $cache_for->( 'CountingCache', $opts );
    isnt( refaddr($c1), refaddr($c2), '... and are not shared' );
};

my %countingOpts = (
    %$args,
    localStorage        => 'CountingCache',
    localStorageOptions => { allow_cache_for_root => 1 },
);

sub countTies {
    my ($args) = @_;
    my %s;
    tie( %s, 'Lemonldap::NG::Common::Apache::Session', undef, $args );
    my $id = $s{_session_id};
    $s{aa} = 'bb';
    untie %s;
    ( $CountingCache::new, $CountingCache::get ) = ( 0, 0 );
    for ( 1 .. 2 ) {
        tie( %s, 'Lemonldap::NG::Common::Apache::Session', $id, $args );
        is( $s{aa}, 'bb', 'Session is restored' );
        untie %s;
    }
    return ( $CountingCache::new, $CountingCache::get );
}

subtest 'Store and lock share the cache object (#3937)' => sub {
    my ( $new, $get ) = countTies( \%countingOpts );
    is( $new, 0, 'No cache object built for the next ties' );
    is( $get, 4, 'Real lock manager: the lock and the store read the cache' );
};

subtest 'Null lock manager: one read of the cache per tie (#3937)' => sub {
    my ( $new, $get ) = countTies( {
            %countingOpts,
            backend   => 'Apache::Session::Flex',
            Store     => 'File',
            Lock      => 'Null',
            Generate  => 'MD5',
            Serialize => 'Storable',
        }
    );
    is( $new, 0, 'No cache object built for the next ties' );
    is( $get, 2, 'Only the store reads the cache' );
};

# A backend store whose behaviour each test sets
package FakeStore;
our @seen;

sub new { my ( $class, %o ) = @_; bless {%o}, $class }

sub _call {
    my ( $self, $session ) = @_;

    # What the cache holds while the backend writes
    push @seen, $CountingCache::data{ $session->{data}->{_session_id} };
    die $self->{die}                         if ( $self->{die} );
    $session->{serialized} = $self->{merged} if ( $self->{merged} );
    return $self->{ret};
}
sub insert { $_[0]->_call( $_[1] ) }
sub update { $_[0]->_call( $_[1] ) }

package main;

subtest 'Backend written first, the cache gets what it stored (#3953)' => sub {
    my $store = Lemonldap::NG::Common::Apache::Session::Store->new;
    my $run   = sub {
        my ( $method, $backend, %args ) = @_;
        %CountingCache::data = ( id1 => 'old' );
        @FakeStore::seen     = ();
        my $session = {
            args => {
                localStorage        => 'CountingCache',
                localStorageOptions => { allow_cache_for_root => 1 },
                object_store        => FakeStore->new(%$backend),
                %args,
            },
            data       => { _session_id => 'id1' },
            serialized => 'new',
        };
        my $res = eval { $store->$method($session) };
        return ( $res, $@ );
    };
    my $cached = sub { $CountingCache::data{id1} };

    my ( $res, $err ) = $run->( 'update', { ret => 1 } );
    is_deeply( \@FakeStore::seen, ['old'], 'update: backend written first' );
    is( $cached->(), 'new', 'update: new version cached after' );
    is( $res,        1,     'update: value of the backend returned' );

    ( $res, $err ) = $run->( 'update', { ret => undef } );
    is( $err,        '',    'update: a false value is not a failure' );
    is( $cached->(), 'new', 'update: false value, version cached' );
    is( $res,        undef, 'update: false value returned' );

    $run->( 'update', { ret => 1, merged => 'merged' } );
    is( $cached->(), 'merged', 'update: the version stored is cached' );

    ( $res, $err ) = $run->( 'update', { die => "deleted\n" } );
    is( $err, "deleted\n", 'update: the error of the backend is raised' );
    ok( !exists $CountingCache::data{id1}, 'update: entry removed' );

    $run->( 'update', { ret => 1 }, updateCache => 1 );
    is_deeply( \@FakeStore::seen, ['old'], 'updateCache 1: backend first' );
    is( $cached->(), 'new', 'updateCache 1: then the cache' );

    $run->( 'update', { ret => 1 }, updateCache => -1 );
    is_deeply( \@FakeStore::seen, ['old'], 'updateCache -1: backend written' );
    is( $cached->(), 'old', 'updateCache -1: cache untouched' );

    ( $res, $err ) =
      $run->( 'update', { die => "deleted\n" }, updateCache => -1 );
    is( $err, "deleted\n", 'updateCache -1: error raised' );
    ok( !exists $CountingCache::data{id1},
        'updateCache -1: entry removed on failure too' );

    ( $res, $err ) =
      $run->( 'update', { die => "not called\n" }, updateCache => 2 );
    is_deeply( \@FakeStore::seen, [], 'updateCache 2: backend not called' );
    is( $cached->(), 'new', 'updateCache 2: cache only' );
    is( $res,        'new', 'updateCache 2: value of the cache returned' );

    ( $res, $err ) = $run->( 'insert', { ret => 1 } );
    is_deeply( \@FakeStore::seen, ['old'], 'insert: backend written first' );
    is( $cached->(), 'new', 'insert: cached after' );
    is( $res,        1,     'insert: value of the backend returned' );

    $run->( 'insert', { ret => 1, merged => 'merged' } );
    is( $cached->(), 'merged', 'insert: the version stored is cached' );

    ( $res, $err ) = $run->( 'insert', { die => "exists\n" } );
    is( $err, "exists\n", 'insert: the error of the backend is raised' );
    ok( !exists $CountingCache::data{id1}, 'insert: entry removed' );
};

rmtree $dir;
done_testing();
