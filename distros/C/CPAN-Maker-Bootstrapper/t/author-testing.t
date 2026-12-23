#!/usr/bin/env perl

use strict;
use warnings;

use Cwd qw(abs_path getcwd);
use English qw(-no_match_vars);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use Test::More;

########################################################################
sub write_file {
########################################################################
  my ( $file, $content ) = @_;

  open my $fh, '>', $file
    or die "$file: $ERRNO";

  print {$fh} $content;
  close $fh
    or die "$file: $ERRNO";

  return;
}

########################################################################
sub read_file {
########################################################################
  my ($file) = @_;

  open my $fh, '<', $file
    or die "$file: $ERRNO";

  local $INPUT_RECORD_SEPARATOR;
  my $content = <$fh>;
  close $fh;

  return $content // q{};
}

my ($test_mk) = map { abs_path($_) } grep { -f $_ } qw(.includes/test.mk share/test.mk share/.includes/test.mk test.mk);

BAIL_OUT('Cannot locate test.mk')
  if !$test_mk;

my $cwd = getcwd();
my $dir = tempdir( CLEANUP => 1 );

chdir $dir
  or die "$dir: $ERRNO";

make_path( 'xt/author/database', 'lib', 'bin' );

write_file( 'Makefile', <<"MAKEFILE" );
SHELL := /bin/bash
.SHELLFLAGS := -e -o pipefail -c
NO_ECHO := @
SCANDEPS := ./bin/scanner
BOOTSTRAPPER := ./bin/bootstrapper
CPAN_MAKER := ./bin/maker
CPAN_INSTALLER := cpm
PERLINCLUDE := -I lib
SOURCE_FILES := lib/Example.pm
include $test_mk
lib/Example.pm: lib/Example.pm.in
\tcp \$< \$@
MAKEFILE

write_file( 'build-mirrors', q{} );
write_file( 'lib/Example.pm.in', "1;\n" );

foreach my $file (qw(xt/author/root.t xt/author/database/nested.t xt/author/database/Helper.pm xt/author/database/helper.pl)) {
  write_file( $file, "1;\n" );
}

write_file( 'bin/scanner', <<'BASH' );
#!/bin/bash
set -e
while [ "$#" -gt 0 ]; do
  case "$1" in
    --file-list) cp "$2" scan.log; shift ;;
    --requires-file) output="$2"; shift ;;
  esac
  shift
done
test -z "$FAIL_SCAN"
cat > "$output" <<'REQUIRES'
Local::Provided 0
Auto::Root 0
Auto::Nested 1
Auto::Helper 0
Include::Me 0
Exclude::Me 0
REQUIRES
BASH

write_file( 'bin/bootstrapper', <<'BASH' );
#!/bin/bash
case "$1" in
  provides) echo Local::Provided ;;
  deps-filter) cat "$2" ;;
  *) exit 1 ;;
esac
BASH

# Record the effective dependency list passed to create-cpanfile.
write_file( 'bin/maker', <<'BASH' );
#!/bin/bash
set -e
test "$1 $2 $3 $5" = 'create-cpanfile --dependency-type requires -o'
cp "$4" "$6"
BASH

write_file( 'bin/cpm', <<'BASH' );
#!/bin/bash
printf '%s\n' "$@" > install.log
BASH

write_file( 'bin/prove', <<'BASH' );
#!/bin/bash
printf '%s\n' "$@" > prove.log
BASH

foreach my $script (qw(scanner bootstrapper maker cpm prove)) {
  chmod oct '0700', "bin/$script"
    or die "$script: $ERRNO";
}

local $ENV{PATH} = "$dir/bin:$ENV{PATH}";

subtest 'dependency discovery' => sub {
  write_file( 'author-test-requires', <<'REQUIRES' );
+Include::Me 3.0
-Exclude::Me
+Manual::Only 2
-Manual::Exclude
Stale::Module 1
REQUIRES

  is system( 'make', '-s', 'author-test-requires', 'AUTHOR_TESTS=xt/author/root.t' ), 0, 'scan succeeds';

  is_deeply [ split /\n/, read_file('scan.log') ], [
    qw(xt/author/database/Helper.pm xt/author/database/helper.pl xt/author/database/nested.t xt/author/root.t)
  ], 'all Perl author sources scanned';

  my $expected = <<'REQUIRES';
+Include::Me 3.0
+Manual::Only 2
-Exclude::Me
-Manual::Exclude
Auto::Helper undef
Auto::Nested 1
Auto::Root undef
REQUIRES

  is read_file('author-test-requires'), $expected, 'directives retained and automatic entries regenerated';

  is system( 'make', '-s', 'author-local', 'AUTHOR_TESTS=' ), 0, 'empty selection does not disable installation';
  is read_file('author-test-requires.cpanfile'), <<'REQUIRES', 'excluded modules not passed to cpanfile generator';
+Include::Me 3.0
+Manual::Only 2
Auto::Helper undef
Auto::Nested 1
Auto::Root undef
REQUIRES

  like read_file('install.log'), qr/--cpanfile\nauthor-test-requires[.]cpanfile\n/xsm, 'author installer invoked';

{
  local $ENV{FAIL_SCAN} = 1;

  isnt system('make -s author-test-requires 2>scan-error.log'), 0, 'scan failure reported';
  like read_file('scan-error.log'), qr/author-test-requires.*Error/xsmi, 'error reported';
  is read_file('author-test-requires'), $expected, 'failed scan preserves dependency list';
}

  done_testing;
};

subtest 'test selection' => sub {
  is system( 'make', '-s', 'test-author' ), 0, 'default author tests';
  ok -f 'lib/Example.pm', 'author tests update generated sources';
  is read_file('prove.log'), "-I\nlib\nxt/author/root.t\n", 'default selection is nonrecursive';

  is system( 'make', '-s', 'test-author', 'AUTHOR_TESTS=xt/author/database/nested.t' ), 0, 'explicit author test';
  is read_file('prove.log'), "-I\nlib\nxt/author/database/nested.t\n", 'nested test selected';

  unlink 'lib/Example.pm';

  is system( 'make', '-s', 'test-smoke', 'SMOKE_TESTS=xt/author/root.t' ), 0, 'smoke test';
  ok !-e 'lib/Example.pm', 'smoke test does not regenerate sources';
  is read_file('prove.log'), "-I\nlib\nxt/author/root.t\n", 'smoke selection';

  done_testing;
};

subtest 'no author sources' => sub {
  remove_tree('xt');

  write_file( 'author-test-requires', "Manual::Module 2\n-Exclude::Me\n" );
  is system( 'make', '-s', 'author-local' ), 0, 'manual list without tests';
  is read_file('author-test-requires'), "Manual::Module 2\n-Exclude::Me\n", 'manual list preserved';
  is read_file('author-test-requires.cpanfile'), "Manual::Module 2\n", 'manual dependency installed';

  unlink 'install.log';

  write_file( 'author-test-requires', "-Exclude::Me\n+Exclude::Me 3\n" );
  is system( 'make', '-s', 'author-local' ), 0, 'exclusion takes precedence';
  is read_file('author-test-requires.cpanfile'), q{}, 'empty effective dependency list';
  ok !-e 'install.log', 'nothing installed';

  unlink 'author-test-requires';

  is system( 'make', '-s', 'author-local' ), 0, 'no author dependencies';
  ok !-e 'author-test-requires.cpanfile', 'stale cpanfile removed';
  ok !-e 'install.log', 'installer not invoked';

  done_testing;
};

chdir $cwd
  or die "$cwd: $ERRNO";

done_testing;

1;
