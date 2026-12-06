use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

my $dir = Fixture::dist(
    'lib/Object/Proto.pm' => Fixture::module('Object::Proto', '1.04'),
    'funclist.txt'        => "# the names\nfirst_name\n\n  second_name  \n#third_name\n",
    'include/object_types.h' => "\n",
);

sub args {
    my ($os, @more) = @_;
    local $ExtUtils::Configure::OS = $os;
    local $ExtUtils::Configure::CONFIG = { %Config, lddlflags => '-shared', gccversion => '8.3.0' };
    return Fixture::in_dir($dir, sub { return ExtUtils::Configure::arguments(NAME => 'Object::Proto', @more) });
}

{
    my $args = args('linux', exports => [ 'object_register_type_xs', 'object_get_registered_type' ]);
    is_deeply($args->{FUNCLIST}, [ 'object_register_type_xs', 'object_get_registered_type' ], 'a list is FUNCLIST');
    is_deeply($args->{DL_FUNCS}, { 'Object::Proto' => [] }, 'and DL_FUNCS names the package');
    ok(!exists $args->{LDDLFLAGS}, 'and a list alone writes nothing on the link line');
}

{
    my $args = args('linux', exports => 'funclist.txt');
    is_deeply($args->{FUNCLIST}, [ 'first_name', 'second_name' ], 'a file of names: one a line, blank lines and # lines passed over');
}

{
    my $args = args('MSWin32', exports => { all => 1, names => ['one'], file => 'funclist.txt' }, DL_FUNCS => { 'Object::Proto' => ['boot_extra'] });
    is_deeply($args->{FUNCLIST}, [ 'one', 'first_name', 'second_name' ], 'names and a file together');
    is($args->{LDDLFLAGS}, '-shared -Wl,--export-all-symbols', 'with all beside them, as Object-Proto has both today');
    is_deeply($args->{DL_FUNCS}, { 'Object::Proto' => ['boot_extra'] }, 'and a DL_FUNCS the file gave is left');
}

ok(!eval { args('linux', exports => 'no-such-list.txt'); 1 }, 'a file that is not there dies');
like($@, qr/exports names the file 'no-such-list\.txt'/, 'and is named');

Fixture::in_dir($dir, sub {
    ExtUtils::Configure::arguments(NAME => 'Object::Proto', VERSION => '1.04', exports => 'all', provides => ['include/object_types.h']);
});
like(Fixture::read_file("$dir/Install/Configure.txt"), qr/^link 1$/m, 'exports sets link 1 in the record');

my $no_headers = Fixture::dist('lib/Object/Proto.pm' => Fixture::module('Object::Proto', '1.04'));
Fixture::in_dir($no_headers, sub { ExtUtils::Configure::arguments(NAME => 'Object::Proto', VERSION => '1.04', exports => 'all') });
like(Fixture::read_file("$no_headers/Install/Configure.txt"), qr/^link 1$/m, 'and a record is written for a dist that exports and gives no header');

done_testing;
