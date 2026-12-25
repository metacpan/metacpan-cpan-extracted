use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::DuckDB;
use Path::Tiny qw(path);

alien_ok 'Alien::DuckDB';

my $version = Alien::DuckDB->version;
ok defined($version), "version is defined: $version";

my $install_type = Alien::DuckDB->install_type;
ok defined($install_type), "install_type is defined: $install_type";

my $cflags = Alien::DuckDB->cflags;
ok defined($cflags), "cflags is defined: $cflags";

my $libs = Alien::DuckDB->libs;
ok defined($libs), "libs is defined: $libs";

my $inline = Alien::DuckDB->Inline('C');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{duckdb\.h}, 'Inline AUTO_INCLUDE includes header';

if ($install_type eq 'share') {
  my @dynamic_libs = Alien::DuckDB->dynamic_libs;
  ok @dynamic_libs > 0, 'dynamic_libs found for share install';
  ok -f $_, "library file exists: $_" for @dynamic_libs;

  my $inc = path(Alien::DuckDB->dist_dir, 'include');
  ok -f $inc->child('duckdb.h'), 'found duckdb.h in dist_dir/include';
}

done_testing;
