#!/usr/bin/env perl

use strict;
use warnings;

# We must never replace someone's files unless they ask for it. The build
# is a stand-in for make, so that this doesn't need the network.

use CPAN::Maker::Bootstrapper::Role::Installer;
use Cwd qw(getcwd);
use English qw(-no_match_vars);
use File::Basename qw(dirname);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Test::More;

BEGIN {
  eval { require File::Copy::Recursive; 1 }
    or plan skip_all => 'File::Copy::Recursive is not installed';
}

my @log;

{
  package Local::Logger;

  foreach my $level (qw(debug info warn error)) {
    no strict 'refs';
    *{$level} = sub { push @log, "$level: $_[1]"; return; };
  }
}

{
  package Local::Installer;

  use Role::Tiny::With;

  with 'CPAN::Maker::Bootstrapper::Role::Installer';

  foreach my $name (
    qw(basedir debug dist_dir dry_run exclude force import import_file_listing installdir
    log_level module project_tarball resources stub syntax username email)
  ) {
    no strict 'refs';
    *{"get_$name"} = sub { return $_[0]->{$name}; };
    *{"set_$name"} = sub { return $_[0]->{$name} = $_[1]; };
  }

  sub get_logger { return bless {}, 'Local::Logger'; }
}

my $cwd = getcwd;
my $dir = tempdir( CLEANUP => 1 );

########################################################################
sub write_file {
########################################################################
  my ( $file, $content, $mode ) = @_;

  make_path( dirname($file) );

  open my $fh, '>', $file
    or die "$file: $OS_ERROR";

  print {$fh} $content;

  close $fh
    or die "$file: $OS_ERROR";

  if ($mode) {
    chmod $mode, $file;
  }

  return;
}

########################################################################
sub read_file {
########################################################################
  my ($file) = @_;

  open my $fh, '<', $file
    or return;

  local $INPUT_RECORD_SEPARATOR = undef;

  return scalar <$fh>;
}

########################################################################
# What is in a directory: the contents of each file, by name
########################################################################
sub contents {
########################################################################
  my ($root) = @_;

  my %contents;

  find( { no_chdir => 1, wanted => sub { -f && ( $contents{$_} = read_file($_) ); } }, $root );

  return \%contents;
}

########################################################################
sub cmb {
########################################################################
  my ( $root, %options ) = @_;

  @log = ();

  my $installer = bless {
    dist_dir   => "$dir/share",
    log_level  => 'info',
    installdir => $root,
    username   => 'me',
    email      => 'me@example.org',
    %options
    },
    'Local::Installer';

  # make has its own output
  open my $stdout, '>&', \*STDOUT or die $OS_ERROR;
  open my $stderr, '>&', \*STDERR or die $OS_ERROR;
  open STDOUT, '>', '/dev/null' or die $OS_ERROR;
  open STDERR, '>', '/dev/null' or die $OS_ERROR;

  my $rc = eval { $installer->cmd_install; };
  my $error = $EVAL_ERROR;

  open STDOUT, '>&', $stdout or die $OS_ERROR;
  open STDERR, '>&', $stderr or die $OS_ERROR;

  chdir $cwd;

  if ($error) {
    diag $error;
  }

  return $rc;
}

########################################################################
# The files that we said we would replace, or are replacing
########################################################################
sub listed {
########################################################################
  return [ sort map { /^(?:error:[ ]{3}|warn:[ ]replacing[ ])(\S+)$/xsm ? $1 : () } @log ];
}

write_file( "$dir/share/MANIFEST",            "Makefile.txt\nbuilder\ngitignore\nlocal.mk\n" );
write_file( "$dir/share/Makefile.txt",        "# our Makefile\n" );
write_file( "$dir/share/builder",             "# our builder\n" );
write_file( "$dir/share/gitignore",           "*.log\n**/*.pm\n" );
write_file( "$dir/share/local.mk",            "# our local.mk\n" );
write_file( "$dir/share/class-module.pm.tmpl", "# a stub\n" );

write_file( "$dir/bin/make", <<'END_OF_MAKE', 0755 );
#!/bin/sh
test -n "$MAKE_FAILS" && exit 2
test "$1" = clean && exit 0
echo "$@" > "$MAKE_ARGS"

for arg in "$@"; do
  case "$arg" in
    STUB=*) stub="${arg#STUB=}";;
  esac
done

mkdir -p lib/My
test -e lib/My/App.pm.in || cp "$stub" lib/My/App.pm.in
cp README.md.in README.md 2>/dev/null || echo "# from the POD" > README.md
echo "name: My::App" > buildspec.yml
echo "tarball" > My-App-1.0.0.tar.gz
END_OF_MAKE

local $ENV{PATH}      = "$dir/bin:$ENV{PATH}";
local $ENV{MAKE_ARGS} = "$dir/make-args";
delete local @ENV{qw(BUILD_MIRRORS LINT NO_ECHO SYNTAX_CHECKING)};

########################################################################
subtest 'a new project' => sub {
########################################################################
  my $root = "$dir/new/My-App";

  is( cmb($root), 0, 'created' ) or diag @log;
  is( read_file("$root/lib/My/App.pm.in"), "# a stub\n", 'has a stub' );
  is_deeply( listed(), [], 'nothing to replace' );

  done_testing;
};

########################################################################
foreach my $file (qw(lib/My/App.pm.in lib/My/App.pm Makefile config.mk buildspec.yml .includes/local.mk)) {
########################################################################
  subtest "your $file" => sub {
    my $root = "$dir/$file/My-App";

    write_file( "$root/$file",     "# mine\n" );
    write_file( "$root/notes.txt", "# mine\n" );

    my $before = contents($root);

    isnt( cmb($root), 0, 'we stop' );
    is_deeply( listed(), [$file], 'and say why' ) or diag join "\n", @log;
    is_deeply( contents($root), $before, 'nothing is changed' );

    {
      local $ENV{MAKE_FAILS} = 1;
      isnt( cmb( $root, force => 1 ), 0, 'the build fails with --force' );
      is_deeply( contents($root), $before, 'nothing is changed' );
    }

    is( cmb( $root, force => 1 ), 0, '--force' ) or diag @log;
    is_deeply( listed(), [$file], 'says what it replaces' );
    isnt( read_file("$root/$file") // q{}, "# mine\n", 'replaced' );
    is( read_file("$root/notes.txt"), "# mine\n", 'other files are kept' );

    done_testing;
  };
}

########################################################################
subtest 'do not wait for the build' => sub {
########################################################################
  my $root = "$dir/early/My-App";

  write_file( "$root/lib/My/App.pm.in", "# mine\n" );

  cmb($root);
  ok( !( grep {/creating\sdistribution/xsm} @log ), 'my module is found first' );

  done_testing;
};

########################################################################
subtest 'files that are the same' => sub {
########################################################################
  my $root = "$dir/same/My-App";

  write_file( "$root/Makefile",           "# our Makefile\n",  0444 );
  write_file( "$root/.includes/local.mk", "# our local.mk\n", 0444 );

  is( cmb($root), 0, 'are not a problem, even if they are read-only' ) or diag @log;
  ok( -e "$root/buildspec.yml", 'installed' );

  done_testing;
};

########################################################################
subtest '.gitignore' => sub {
########################################################################
  my $root = "$dir/gitignore/My-App";

  write_file( "$root/.gitignore", "# mine\n*.log\nsecret" );

  is( cmb($root), 0, 'does not stop us' ) or diag @log;
  is( read_file("$root/.gitignore"), "# mine\n*.log\nsecret\n**/*.pm\n", 'lines are added' );

  done_testing;
};

########################################################################
subtest 'README.md' => sub {
########################################################################
  my $root = "$dir/readme/My-App";

  write_file( "$root/README.md", "# mine\n", 0444 );

  is( cmb($root), 0, 'does not stop us' ) or diag join "\n", @log;
  is_deeply( listed(), [], 'nothing is replaced' );
  is( read_file("$root/README.md.in"), "# mine\n", 'mine is the source' );
  is( read_file("$root/README.md"),    "# mine\n", 'of README.md' );
  ok( ( grep {/README[.]md\sbecomes/xsm} @log ), 'and we say so' );

  # my README.md.in is used, and README.md is not made from the POD
  $root = "$dir/readme-in/My-App";

  write_file( "$root/README.md.in", "# mine\n" );

  is( cmb($root), 0, 'README.md.in' ) or diag join "\n", @log;
  is( read_file("$root/README.md"), "# mine\n", 'is used' );

  # a README.md that we created is not a source
  $root = "$dir/readme-pod/My-App";

  is( cmb($root), 0, 'a project without a README.md' );
  is( cmb( $root, force => 1 ), 0, 'created again' ) or diag join "\n", @log;
  is( read_file("$root/README.md"), "# from the POD\n", 'has one from the POD' );
  ok( !-e "$root/README.md.in", 'and no README.md.in' );

  done_testing;
};

########################################################################
subtest 'import README.md' => sub {
########################################################################
  my $source = "$dir/import-readme/source";

  write_file( "$source/lib/My/App.pm",     "package My::App;\n1;\n" );
  write_file( "$source/README.md",         "# theirs\n" );
  write_file( "$source/examples/README.md", "# not this one\n" );

  my $root = "$dir/import-readme/My-App";
  is( cmb( $root, import => [$source] ), 0, 'imported' ) or diag join "\n", @log;
  is( read_file("$root/README.md.in"), "# theirs\n", 'as README.md.in' );

  $root = "$dir/import-readme/both/My-App";
  write_file( "$root/README.md", "# mine\n" );

  isnt( cmb( $root, import => [$source] ), 0, 'we stop if there are two' );
  is_deeply( listed(), ['README.md'], 'and say why' ) or diag join "\n", @log;
  is( read_file("$root/README.md"), "# mine\n", 'nothing is changed' );

  # it has both, so README.md was created
  write_file( "$source/README.md.in", "# their source\n" );
  $root = "$dir/import-readme/in/My-App";

  is( cmb( $root, import => [$source] ), 0, 'imported' ) or diag join "\n", @log;
  is( read_file("$root/README.md.in"), "# their source\n", 'their README.md.in' );

  done_testing;
};

########################################################################
subtest 'convert a directory' => sub {
########################################################################
  my $root = "$dir/convert/My-App";

  my %mine = (
    'Makefile.builder'             => "# mine\n",
    'lambda.yml'                   => "# mine\n",
    'lib/My/App.pm'                => "package My::App;\n1;\n",
    'lib/My/App/Event.pm'          => "package My::App::Event;\n1;\n",
    'src/My/Other.pm'              => "package My::Other;\n1;\n",
    'Odd.pm'                       => "package Not::Odd;\n1;\n",
    'bin/run.pl'                   => "print 1;\n",
    'bin/run.sh'                   => "echo 1\n",
    'deploy.sh'                    => "echo 2\n",
    'share/words.dat'              => "words\n",
    't/data.dat'                   => "data\n",
    't/lib/Help.pm'                => "package Help;\n1;\n",
    't/one.t'                      => "1;\n",
    'local/lib/perl5/Try/Tiny.pm'  => "package Try::Tiny;\n1;\n",
    'blib/lib/My/App.pm'           => "package My::App;\n1;\n",
    'README.md'                    => "# mine\n",
  );

  my %new = (
    'lib/My/App.pm'       => 'lib/My/App.pm.in',
    'lib/My/App/Event.pm' => 'lib/My/App/Event.pm.in',
    'src/My/Other.pm'     => 'lib/My/Other.pm.in',
    'bin/run.pl'          => 'bin/run.pl.in',
    'bin/run.sh'          => 'bin/run.sh.in',
  );

  foreach my $file ( keys %mine ) {
    write_file( "$root/$file", $mine{$file} );
  }

  my $before = contents($root);

  isnt( cmb($root), 0, 'we stop without --import' );
  ok( ( grep {/use\s--import/xsm} @log ), 'and say what to do' );

  {
    local $ENV{MAKE_FAILS} = 1;
    isnt( cmb( $root, import => [$root] ), 0, 'the build fails' );
  }

  is_deeply( contents($root), $before, 'nothing is changed' );

  is( cmb( $root, import => [$root] ), 0, 'converted' ) or diag join "\n", @log;
  is_deeply( listed(), [], 'nothing is replaced' );

  foreach my $file ( sort keys %mine ) {
    if ( my $source = $new{$file} ) {
      is( read_file("$root/$source"), $mine{$file}, "$file is now $source" );
      ok( !-e "$root/$file", "there is no $file" );
      ok( ( grep { $_ eq "info: $file is now $source" } @log ), 'and we say so' );
    }
    else {
      is( read_file("$root/$file"), $mine{$file}, "$file is still there" );
    }
  }

  is( read_file("$root/README.md.in"),        "# mine\n",     'README.md.in' );
  is( read_file("$root/import-errors/Odd.pm"), $mine{'Odd.pm'}, 'a module that is not where it should be' );
  is_deeply( [ glob "$root/bin/*" ], [ map {"$root/bin/$_.in"} qw(run.pl run.sh) ], 'nothing else is in bin' );
  ok( !-e "$root/lib/Try", 'and nothing else is in lib' );

  # one directory of it
  $root = "$dir/convert-lib/My-App";
  write_file( "$root/lib/My/App.pm", $mine{'lib/My/App.pm'} );

  is( cmb( $root, import => ["$root/lib"] ), 0, 'only lib' ) or diag join "\n", @log;
  ok( -e "$root/lib/My/App.pm.in" && !-e "$root/lib/My/App.pm", 'converted' );

  # the source of an import is not ours to change
  my $source = "$dir/convert-other/source";
  $root = "$dir/convert-other/My-App";
  write_file( "$source/lib/My/App.pm", $mine{'lib/My/App.pm'} );

  is( cmb( $root, import => [$source] ), 0, 'another directory' ) or diag join "\n", @log;
  ok( -e "$source/lib/My/App.pm", 'is not changed' );

  isnt( cmb( "$source/new", import => [$source], force => 1 ), 0, 'a new project inside it is refused' );

  done_testing;
};

########################################################################
subtest 'import' => sub {
########################################################################
  my $root   = "$dir/import/My-App";
  my $source = "$dir/import/source";

  write_file( "$source/lib/My/App.pm", "package My::App;\n# theirs\n1;\n" );
  write_file( "$root/lib/My/App.pm.in", "package My::App;\n# mine\n1;\n" );

  isnt( cmb( $root, import => [$source] ), 0, 'we stop' );
  is_deeply( listed(), ['lib/My/App.pm.in'], 'and say why' ) or diag join "\n", @log;
  like( read_file("$root/lib/My/App.pm.in"), qr/mine/xsm, 'nothing is changed' );

  is( cmb( $root, import => [$source], force => 1 ), 0, '--force' ) or diag @log;
  like( read_file("$root/lib/My/App.pm.in"), qr/theirs/xsm, 'imported again' );

  is( cmb( $root, import => [$source] ), 0, 'the same module is not a problem' ) or diag join "\n", @log;

  done_testing;
};

########################################################################
subtest 'syntax checking' => sub {
########################################################################
  my $source = "$dir/syntax/source";
  write_file( "$source/lib/My/App.pm", "package My::App;\n1;\n" );

  my @tests = (
    [ 'a new project',      'on',  {} ],
    [ '--no-syntax',        'off', { syntax => 0 } ],
    [ 'an import',          'off', { import => [$source] } ],
    [ 'import with --syntax', 'on', { import => [$source], syntax => 1 } ],
  );

  my $n = 0;

  foreach my $test (@tests) {
    my ( $name, $expected, $options ) = @{$test};

    cmb( "$dir/syntax/" . $n++ . '/My-App', %{$options} );
    like( read_file("$dir/make-args"), qr/SYNTAX_CHECKING='$expected'/xsm, "$name: $expected" );
  }

  done_testing;
};

########################################################################
subtest 'author' => sub {
########################################################################
  is( cmb("$dir/author/one/My-App"), 0, 'we know who you are' );
  ok( !( grep {/WARNING/xsm} @log ), 'no warning' );

  is( cmb( "$dir/author/two/My-App", username => q{}, email => undef ), 0, 'we do not know' ) or diag @log;
  ok( ( grep {/git\sconfig\s--global\suser[.]name/xsm} @log ), 'and say what to do' );

  done_testing;
};

done_testing;

1;
