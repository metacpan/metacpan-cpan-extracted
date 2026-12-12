# Before `make install' is performed this script should be runnable with
# `make test'. After `make install' it should work as `perl Ceph-Rados.t'

#########################

# change 'tests => 2' to 'tests => last_test_to_print';

use strict;
use warnings;

use Test::More tests => 11;
BEGIN { use_ok('Ceph::Rados') };


my $fail = 0;
foreach my $constname (qw(
        CEPH_OSD_TMAP_CREATE CEPH_OSD_TMAP_HDR CEPH_OSD_TMAP_RM CEPH_OSD_TMAP_SET
         LIBRADOS_SUPPORTS_WATCH LIBRADOS_VERSION_CODE
        LIBRADOS_VER_EXTRA LIBRADOS_VER_MAJOR LIBRADOS_VER_MINOR)) {
    next if (eval "my \$a = Ceph::Rados::$constname(); 1");
    if ($@ =~ /^Your vendor has not defined Ceph::Rados macro $constname/) {
        print "# pass: $@";
    } else {
        print "# fail: $@";
        $fail = 1;
    }
}

ok( $fail == 0 , 'Constants' );

is( $Ceph::Rados::IO::VERSION, $Ceph::Rados::VERSION, 'IO version matches' );
is( $Ceph::Rados::List::VERSION, $Ceph::Rados::VERSION, 'List version matches' );

my $warning = '';
{
    local $SIG{__WARN__} = sub { $warning .= shift };
    Ceph::Rados::IO::remove('not an object', 'oid');
}
like( $warning, qr/not a "Ceph::Rados::IO" object/, 'Type warning names the class' );

SKIP: {
    skip 'Constants not generated', 1
        unless -e 'lib/Ceph/Rados/Constants/C/Symbols.pm';
    ok( scalar @Ceph::Rados::EXPORT, 'Generated constants installed' );
}
is_deeply( [ grep { !main->can($_) } @Ceph::Rados::EXPORT ], [],
    'Declared constants exported' );
eval { Ceph::Rados->import('no_such_symbol') };
like( $@, qr/"no_such_symbol" is not exported/, 'Unknown import refused' );

eval { Ceph::Rados->conect };
like( $@, qr/^Can't locate object method "conect" via package "Ceph::Rados"/,
    'Unknown method reported as such' );
eval { Ceph::Rados::NO_SUCH_CONSTANT() };
like( $@, qr/^NO_SUCH_CONSTANT is not a valid Ceph::Rados macro/,
    'Unknown constant reported as such' );

SKIP: {
    my ($name) = @Ceph::Rados::EXPORT
        or skip 'No constants generated', 1;
    Ceph::Rados->can($name)->();
    is( prototype "Ceph::Rados::$name", '', 'Loaded constant keeps its prototype' );
}
#########################

# Insert your test code below, the Test::More module is use()ed here so read
# its man page ( perldoc Test::More ) for help writing this test script.

