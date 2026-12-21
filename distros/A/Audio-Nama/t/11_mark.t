use Test2::Bundle::More;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

use Audio::Nama::Mark;
$ENV{NAMA_VERBOSE_TEST_OUTPUT} and diag ("TESTING $0\n");
my $mark  = Audio::Nama::Mark->new( name => 'thebeginning');

ok( $mark isa 'Audio::Nama::Mark', "Object creation");

done_testing();
__END__