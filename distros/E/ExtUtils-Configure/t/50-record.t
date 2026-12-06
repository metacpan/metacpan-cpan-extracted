use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Provider ();

my $dir = Fixture::dist();
my $file = "$dir/Install/Configure.txt";

my %fields = (
    name     => 'Shared::Arena',
    version  => '0.17',
    headers  => [ 'sa_abi.h', 'sa_extra.h' ],
    requires => { 'Struct::Codec' => '0.05', 'Frozen' => '0.07', 'No::Floor' => undef },
    link     => 1,
    libs     => '-lz -lm',
);
ExtUtils::Configure::Provider::write_record($file, %fields);

is(Fixture::read_file($file), <<'TXT', 'the record as it is written');
ExtUtils::Configure 1
name Shared::Arena
version 0.17
header sa_abi.h
header sa_extra.h
requires Frozen 0.07
requires No::Floor 0
requires Struct::Codec 0.05
link 1
libs -lz -lm
TXT

my $read = ExtUtils::Configure::Provider::read_record($file);
is($read->{format}, 1, 'read back: the format');
is($read->{name}, 'Shared::Arena', 'the name');
is($read->{version}, '0.17', 'the version');
is_deeply($read->{headers}, [ 'sa_abi.h', 'sa_extra.h' ], 'the headers');
is_deeply($read->{requires}, { 'Frozen' => '0.07', 'Struct::Codec' => '0.05', 'No::Floor' => 0 }, 'the dependencies and floors');
is($read->{link}, 1, 'link');
is($read->{libs}, '-lz -lm', 'libs');
unlike(Fixture::read_file($file), qr/\Q$dir\E/, 'and it holds no path');

ExtUtils::Configure::Provider::write_record($file, name => 'Plain::One', version => '1');
$read = ExtUtils::Configure::Provider::read_record($file);
is_deeply([ @$read{qw(headers requires link libs)} ], [ [], {}, 0, '' ], 'a record with nothing but a name');

for my $libs ('-L/usr/lib -lz', '-lz -I/usr/include', '-L"C:/perl/site/lib/auto/File/Raw" -lRaw') {
    ok(!eval { ExtUtils::Configure::Provider::write_record($file, name => 'X', libs => $libs); 1 },
        "libs of '$libs' is refused");
    like($@, qr/holds a path/, 'and the sentence says why');
}

Fixture::write_file($file, "ExtUtils::Configure 1\nname X\nversion 2\ncolour blue\nheader x.h\n\nlink 0\nlibs\n");
$read = ExtUtils::Configure::Provider::read_record($file);
is_deeply($read->{headers}, ['x.h'], 'a key that is not known is passed over, and the rest is read');
ok(!exists $read->{colour}, 'and is not kept');

Fixture::write_file($file, "ExtUtils::Configure 1\r\nname X\r\nversion 2\r\nheader x.h\r\n");
is(ExtUtils::Configure::Provider::read_record($file)->{name}, 'X', 'a record that met CRLF on the way is still read');

Fixture::write_file($file, "ExtUtils::Configure 2\nname X\n");
ok(!eval { ExtUtils::Configure::Provider::read_record($file); 1 }, 'format 2 is refused');
like($@, qr/format 2 .* reads format 1: a newer ExtUtils::Configure is needed/, 'with both numbers');

Fixture::write_file($file, "package X::Install::Files;\n1;\n");
ok(!eval { ExtUtils::Configure::Provider::read_record($file); 1 }, 'a file that is not a record is refused');
like($@, qr/is not a record/, 'and said to be none');

is(ExtUtils::Configure::Provider::module_path('A::B::C'), 'A/B/C', 'module_path');
is(ExtUtils::Configure::Provider::dist_name('A::B::C'), 'A-B-C', 'dist_name');

done_testing;
