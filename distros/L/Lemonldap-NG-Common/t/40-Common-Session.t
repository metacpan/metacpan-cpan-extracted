use warnings;

# Before `make install' is performed this script should be runnable with
# `make test'. After `make install' it should work as `perl Lemonldap-NG-Manager.t'

#########################

# change 'tests => 1' to 'tests => last_test_to_print';

use Test::More tests => 9;
use File::Path;
BEGIN { use_ok('Lemonldap::NG::Common::Session') }

#########################

# Insert your test code below, the Test::More module is used here so read
# its man page ( perldoc Test::More ) for help writing this test script.

use File::Temp;
my $dir = File::Temp::tempdir();

my $sessionModule  = "Apache::Session::File";
my $sessionOptions = {
    Directory     => $dir,
    LockDirectory => $dir,
};

my $session = Lemonldap::NG::Common::Session->new( {
        storageModule        => $sessionModule,
        storageModuleOptions => $sessionOptions,
        kind                 => "TEST",
    }

);

ok( defined $session->id, "Creation of session" );

ok( $session->kind eq "TEST", "Store session kind" );

ok( $session->remove, 'Remove session' );

use_ok('Lemonldap::NG::Common::Apache::Session::Generate::SHA256');

$sessionOptions->{generateModule} =
  "Lemonldap::NG::Common::Apache::Session::Generate::SHA256";

my $session2 = Lemonldap::NG::Common::Session->new( {
        storageModule        => $sessionModule,
        storageModuleOptions => $sessionOptions,
        kind                 => "TEST",
    }
);

ok( length $session2->id == 64, "Use SHA256 generate module" );

ok( $session2->remove, 'Remove session' );

# Sessions that are not JSON fall back to Storable (#3951)
subtest 'JSON serializer: Storable fallback' => sub {
    require Storable;
    require MIME::Base64;
    my $class = 'Lemonldap::NG::Common::Apache::Session::Serialize::JSON';
    use_ok($class);
    my $data = { uid => 'dwho', groups => 'su' };

    # Returns the unserialized data, or undef if it dies
    my $read = sub {
        my ( $method, $serialized ) = @_;
        my $s = { serialized => $serialized };
        return eval { $class->can($method)->($s); $s->{data} };
    };

    is_deeply( $read->( 'unserialize', Storable::nfreeze($data) ),
        $data, 'Storable session read' );
    is_deeply(
        $read->(
            'unserializeBase64',
            MIME::Base64::encode_base64( Storable::nfreeze($data) )
        ),
        $data,
        'Base64 Storable session read'
    );
    my $s = { data => $data };
    $class->can('serialize')->($s);
    is_deeply( $read->( 'unserialize', $s->{serialized} ),
        $data, 'JSON session read' );
    is( $read->( 'unserialize', 'not a session' ),
        undef, 'Unreadable session rejected' );
    like( $@, qr/could not be unserialized/, 'Error message' );
};

# Storage errors must be reported: Apache::Session writes session data when
# the tied object is destroyed, where exceptions become mere warnings
{

    package t::FailingStore;
    use parent -norequire, 'Apache::Session::Store::File';
    sub update { die "update failed\n" }

    package t::FailingSession;
    use parent 'Apache::Session::File';

    sub populate {
        my $self = shift;
        $self->SUPER::populate(@_);
        $self->{object_store} = t::FailingStore->new($self);
        return $self;
    }
}

subtest 'Storage error on session creation' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $session = Lemonldap::NG::Common::Session->new( {
            storageModule        => 't::FailingSession',
            storageModuleOptions => $sessionOptions,
            kind                 => "TEST",
            info                 => { uid => 'dwho' },
        }
    );
    like( $session->error, qr/^Unable to save session: update failed/,
        'Error reported' );
    is( scalar(@warnings), 0, 'No warning' ) or diag(@warnings);
};

rmtree $dir;
