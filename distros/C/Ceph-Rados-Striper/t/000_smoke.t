# Before 'make install' is performed this script should be runnable with
# 'make test'. After 'make install' it should work as 'perl Ceph-Rados-Striper.t'

#########################

# change 'tests => 2' to 'tests => last_test_to_print';

use strict;
use warnings;

use Test::More tests => 6;
BEGIN { use_ok('Ceph::Rados::Striper') };


my $fail = 0;
foreach my $constname (qw(
	LIBRADOSSTRIPER_VERSION_CODE LIBRADOSSTRIPER_VER_EXTRA
	LIBRADOSSTRIPER_VER_MAJOR LIBRADOSSTRIPER_VER_MINOR)) {
  next if (eval "my \$a = $constname; 1");
  if ($@ =~ /^Your vendor has not defined Ceph::Rados::Striper macro $constname/) {
    print "# pass: $@";
  } else {
    print "# fail: $@";
    $fail = 1;
  }

}

ok( $fail == 0 , 'Constants' );

my $warning = '';
{
    local $SIG{__WARN__} = sub { $warning .= shift };
    Ceph::Rados::Striper::_remove('not an object', 'soid');
    Ceph::Rados::Striper::create('not an object');
}
like( $warning, qr/not a "Ceph::Rados::Striper" object/, 'Striper type warning names the class' );
like( $warning, qr/not a "Ceph::Rados::IO" object/, 'IO type warning names the class' );

eval { Ceph::Rados::Striper->creat };
like( $@, qr/^Can't locate object method "creat" via package "Ceph::Rados::Striper"/,
    'Unknown method reported as such' );
eval { Ceph::Rados::Striper::NO_SUCH_CONSTANT() };
like( $@, qr/^NO_SUCH_CONSTANT is not a valid Ceph::Rados::Striper macro/,
    'Unknown constant reported as such' );
#########################

# Insert your test code below, the Test::More module is use()ed here so read
# its man page ( perldoc Test::More ) for help writing this test script.

