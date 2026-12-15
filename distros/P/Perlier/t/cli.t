use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on

use Cwd ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Run3 qw(run3);
use Perlier ();
use Perlier::Cache ();

my $dir = tempdir(CLEANUP => 1);
# Runs here remember nothing in the user's cache
$ENV{XDG_CACHE_HOME} = tempdir(CLEANUP => 1);
delete $ENV{PERLIER_PRINT_WIDTH};
for my $f (qw(
  lib/A.pm lib/B/C.pm t/a.t bin/run.pl app.psgi README.md .git/hook.pl
  blib/lib/A.pm local/lib/X.pm
)) {
  make_path($dir . '/' . ($f =~ s{/?[^/]+\z}{}r));
  open my $fh, '>', "$dir/$f" or die;
  print {$fh} "my \$x=1;\n";
}

run3 [$^X, 'script/perlier', '-c', $dir], undef, \my $out, \my $err;
is(
  [$out, [split /\n/, $err], $? >> 8],
  [
    "Checking formatting...\n",
    [
      (
        map { "[warn] $dir/$_" } qw(
          app.psgi bin/run.pl lib/A.pm lib/B/C.pm t/a.t
        )
      ),
      '[warn] Code style issues found in 5 files. Run perlier --write to fix.',
    ],
    1,
  ],
  'a directory stands for its Perl files, without hidden directories and build output',
);

run3 [$^X, 'script/perlier', '--write', "$dir/lib"], undef, \$out, \$err;
run3 [$^X, 'script/perlier', '-w', "$dir/lib/A.pm"], undef, \my $again;
run3 [$^X, 'script/perlier', '-c', "$dir/lib"], undef, \my $checked;
is(
  [$out, $again, $checked],
  [
    "$dir/lib/A.pm\n$dir/lib/B/C.pm\n",
    "$dir/lib/A.pm (unchanged)\n",
    "Checking formatting...\nAll matched files use perlier code style!\n",
  ],
);

{
  # .gitignore and .perlierignore of the working directory
  open my $fh, '>', "$dir/.perlierignore" or die;
  print {$fh} "/lib/B/\n";
  open $fh, '>', "$dir/.gitignore" or die;
  print {$fh} "*.psgi\n";
  my $script = File::Spec->rel2abs('script/perlier');
  my $cwd = Cwd::getcwd();
  chdir $dir or die;
  run3 [$^X, $script, '--check', '.', 'lib/B/C.pm'], undef, \my $out, \my $err;
  run3 [$^X, $script, '--check', '--ignore-path', '.perlierignore', 'app.psgi'],
    undef,
    \my $only_git,
    \my $err2;
  chdir $cwd or die;
  is(
    [$err, $err2],
    [
      "[warn] ./bin/run.pl\n[warn] ./t/a.t\n" .
        "[warn] Code style issues found in 2 files. Run perlier --write to fix.\n",
      "[warn] app.psgi\n" .
        "[warn] Code style issues found in the above file. Run perlier --write to fix.\n",
    ],
    'ignored files are skipped, also when named',
  );
}

run3 [$^X, 'script/perlier', '-l', "$dir/t", "$dir/lib/A.pm"],
  undef,
  \my $listed,
  \my $quiet;
is(
  [$listed, $quiet, $? >> 8],
  ["$dir/t/a.t\n", '', 1],
  '--list-different: only the names of files not formatted',
);

{
  # As an editor calls it: configuration and ignore files of the path
  open my $fh, '>', "$dir/bin/.editorconfig" or die;
  print {$fh} "[*.pl]\nmax_line_length = 10\n";
  my $script = File::Spec->rel2abs('script/perlier');
  my $cwd = Cwd::getcwd();
  chdir $dir or die;
  my $code = "f(aaaa,bbbbb);\n";
  run3 [$^X, $script, '--stdin-filepath', 'bin/new.pl'], \$code, \my $out;
  my $status = $? >> 8;
  run3 [$^X, $script, '--stdin-filepath', 'lib/B/new.pm'], \$code, \my $kept;
  chdir $cwd or die;
  is(
    [$out, $status, $kept],
    ["f(\n  aaaa,\n  bbbbb,\n);\n", 0, $code],
    '--stdin-filepath: as if the code were that file; an ignored one stays',
  );
}

{
  # The line width: --print-width, else PERLIER_PRINT_WIDTH, else
  # .editorconfig, else 80
  my $d = Cwd::abs_path(tempdir(CLEANUP => 1));
  my $put = sub ($path, $text) {
    make_path("$d/$path" =~ s{/[^/]+\z}{}r);
    open my $fh, '>', "$d/$path" or die;
    print {$fh} $text;
  };
  $put->('.editorconfig', "root = true\n[*]\nmax_line_length = 30\n");
  $put->('plain/.editorconfig', "root = true\n");
  my $code =
    "my \$x = f(aaaa, bbbbbbbbbb, cccccccccc) + g(dddddddddd, eeeeeeeeee);\n";
  my $run = sub ($file, @args) {
    run3 [$^X, 'script/perlier', '--stdin-filepath', "$d/$file", @args],
      \$code,
      \my $out;
    return $out;
  };
  my @got = ($run->('x.pl'), $run->('x.pl', '--print-width', 40));
  {
    local $ENV{PERLIER_PRINT_WIDTH} = 20;
    push @got, $run->('x.pl'), $run->('x.pl', '--print-width', 40);
  }
  push @got, $run->('plain/x.pl');
  # As Prettier: a directory that does not exist holds no configuration
  push @got, $run->('no/such/x.pl'), $run->('plain/no/such/../x.pl');
  # Each width lays the code out differently
  my %at = map {
    (
      $_ => (Perlier->new(print_width => $_, verify => 0)->format_text(
        $code,
      ))[0],
    );
  } 20, 30, 40, 80;
  is(
    [@got, scalar keys %{{ reverse %at }}],
    [@at{30, 40, 20, 40, 80, 30, 80}, 4],
    'command line, environment, nearest .editorconfig, default',
  );

  # A tab a range keeps is as wide as .editorconfig has it: 24 columns with
  # tabs of 2, 30 of 8
  $put->('tabs/.editorconfig', "[*]\ntab_width = 8\n");
  my $call = "sub f {\n\tg(aaaaaaaa, bbbbbbbb);\n}\n";
  my $in_range = sub ($file) {
    run3
      [
        $^X,
        'script/perlier',
        '--stdin-filepath',
        "$d/$file",
        '--print-width',
        26,
        '--range-start',
        10,
        '--range-end',
        10,
      ],
      \$call,
      \my $out;
    return $out;
  };
  is(
    [$in_range->('x.pl'), $in_range->('tabs/x.pl')],
    [$call, "sub f {\n\tg(\n\t  aaaaaaaa,\n\t  bbbbbbbb,\n\t);\n}\n"],
    'a kept tab measured with tab_width of .editorconfig',
  );

  # A broken PERLIER_PRINT_WIDTH that --print-width overrides does not stop
  # a run
  $put->('d.pl', "f(1);\n");
  local $ENV{PERLIER_PRINT_WIDTH} = 'wide';
  run3 [$^X, 'script/perlier', '--check', '--print-width', '80', "$d/d.pl"],
    undef,
    \my $out,
    \my $err;
  is([$err, $? >> 8], ['', 0]);

  # A bad width stops the run before any file
  my @bad;
  for my $width ('99999999999999999999', '10001', '-1', '0') {
    run3 [$^X, 'script/perlier', '--check', '--print-width', $width, "$d/d.pl"],
      undef,
      \my $out,
      \my $err;
    push @bad, [$out, $err, $? >> 8];
    local $ENV{PERLIER_PRINT_WIDTH} = $width;
    run3 [$^X, 'script/perlier', '--check', "$d/d.pl"], undef, \$out, \$err;
    push @bad, [$out, $err, $? >> 8];
  }
  my $bad = 'not a whole number from 1 to 10000';
  my $see = "[error] See perlier --help for the options.\n";
  is(
    \@bad,
    [
      (
        ['', "[error] --print-width: $bad\n$see", 2],
        ['', "[error] PERLIER_PRINT_WIDTH: $bad\n", 2],
      ) x 4,
    ],
    'a width out of bounds is an error of the call',
  );

  # An .editorconfig perlier cannot read stops the run before any file
  SKIP: {
    delete local $ENV{PERLIER_PRINT_WIDTH};
    $put->('locked/.editorconfig', "[*]\nmax_line_length = 30\n");
    $put->('locked/a.pl', "f( 1 );\n");
    chmod 0, "$d/locked/.editorconfig" or die;
    skip 'root reads any file', 1 if -r "$d/locked/.editorconfig";
    my @got;
    for my $args (
      ['--write', "$d/locked"],
      ['--stdin-filepath', "$d/locked/b.pl"],
    ) {
      my $code = "f( 1 );\n";
      run3 [$^X, 'script/perlier', '--no-cache', @$args],
        \$code,
        \my $out,
        \my $err;
      push @got, [$out, $err, $? >> 8];
    }
    my $locked = "[error] $d/locked/.editorconfig: Permission denied\n";
    is(
      [@got, slurp("$d/locked/a.pl")],
      [['', $locked, 2], ['', $locked, 2], "f( 1 );\n"],
      'an unreadable .editorconfig is an error of the call',
    );
  }
}

{
  # --write keeps a file's permissions, and a symbolic link: in a directory
  # it is skipped, named it changes the file it points to
  my $d = tempdir(CLEANUP => 1);
  make_path("$d/lib", "$d/elsewhere");
  for my $f ('bin.pl', 'elsewhere/T.pm') {
    open my $fh, '>', "$d/$f" or die;
    print {$fh} "my \$x=1;\n";
  }
  chmod 0755, "$d/bin.pl" or die;
  symlink '../elsewhere/T.pm', "$d/lib/T.pm" or die;
  run3 [$^X, 'script/perlier', '-w', "$d/lib"], undef, \my $in_dir;
  my $kept = -l "$d/lib/T.pm" && slurp("$d/elsewhere/T.pm");
  run3 [$^X, 'script/perlier', '-w', "$d/bin.pl", "$d/lib/T.pm"],
    undef,
    \my $named;
  is(
    [
      $in_dir,
      $kept,
      (stat "$d/bin.pl")[2] & 07777,
      -l "$d/lib/T.pm",
      slurp("$d/elsewhere/T.pm"),
    ],
    ['', "my \$x=1;\n", 0755, T(), "my \$x = 1;\n"],
    'permissions and symbolic links survive --write',
  );
}

SKIP: {
  # --write keeps the inode, so hardlinks and file watchers see the result;
  # a shorter result leaves nothing of the old one behind
  my $d = tempdir(CLEANUP => 1);
  open my $fh, '>', "$d/a.pl" or die;
  print {$fh} "my \$x      =      1;\n";
  close $fh or die;
  chmod 0640, "$d/a.pl" or die;
  skip "no hardlinks here: $!", 1 if !eval { link "$d/a.pl", "$d/b.pl" };
  my @before = (stat "$d/a.pl")[0, 1];
  run3 [$^X, 'script/perlier', '-w', "$d/a.pl"], undef, \my $out;
  my $formatted = "my \$x = 1;\n";
  is(
    [
      $out,
      [(stat "$d/a.pl")[0, 1]],
      (stat "$d/a.pl")[2] & 07777,
      slurp("$d/a.pl"),
      slurp("$d/b.pl"),
    ],
    ["$d/a.pl\n", \@before, 0640, $formatted, $formatted],
    '--write writes in place: inode, hardlink and permissions stay',
  );
}

{
  # A statement that fails verification stays as written, with a warning;
  # the rest is written, and --check then finds nothing to change
  my $d = tempdir(CLEANUP => 1);
  my $match = 'say 2+3;';
  open my $fh, '>', "$d/m.pl" or die;
  print {$fh} "use v5.26;\nuse Perlier::Test::Tight;\nmy \$v=1;\n$match\n";
  close $fh;
  my $warn = "[warn] $d/m.pl:4: left as written: op tree differs\n";
  my @runs = map {
    run3 [$^X, 'script/perlier', '--no-cache', @$_, "$d/m.pl"],
      undef,
      \my $out,
      \my $err;
    [$out, $err, $? >> 8];
  } ['--check'], ['--write'], ['--check'];
  is(
    [@runs, slurp("$d/m.pl")],
    [
      [
        "Checking formatting...\n",
        $warn .
          "[warn] $d/m.pl\n" .
          "[warn] Code style issues found in the above file. Run perlier --write to fix.\n",
        1,
      ],
      ["$d/m.pl\n", $warn, 0],
      [
        "Checking formatting...\nAll matched files use perlier code style!\n",
        $warn,
        0,
      ],
      "use v5.26;\nuse Perlier::Test::Tight;\nmy \$v = 1;\n$match\n",
    ],
    'statements left as written: a warning each, the rest formatted',
  );
}

{
  # A POD example that is not Perl stays, with a warning that leaves the
  # exit code alone; it comes again from the cache
  my $d = tempdir(CLEANUP => 1);
  open my $fh, '>', "$d/p.pm" or die;
  print {$fh} "1;\n__END__\n\n=pod\n\n  f( 1 );\n\nOr:\n\n  make test\n";
  close $fh;
  my $warn =
    "[warn] $d/p.pm:10: POD block is not Perl; mark it with " .
    "=for highlighter language=...\n";
  my @runs = map {
    run3 [$^X, 'script/perlier', @$_, "$d/p.pm"], undef, \my $out, \my $err;
    [$out, $err, $? >> 8];
  } ['--check'], ['--write'], ['--check'], ['--check'];
  my $passes =
    "Checking formatting...\nAll matched files use perlier code style!\n";
  is(
    [@runs, slurp("$d/p.pm")],
    [
      [
        "Checking formatting...\n",
        $warn .
          "[warn] $d/p.pm\n" .
          "[warn] Code style issues found in the above file. Run perlier --write to fix.\n",
        1,
      ],
      ["$d/p.pm\n", $warn, 0],
      ([$passes, $warn, 0]) x 2,
      "1;\n__END__\n\n=pod\n\n  f(1);\n\nOr:\n\n  make test\n",
    ],
    'POD examples: formatted, or a warning for what is not Perl',
  );
}

{
  # A .pod file is POD alone: its Perl examples change, nothing else; a
  # directory has it, and stdin may stand for one
  my $d = tempdir(CLEANUP => 1);
  my $pod = "Intro f( 1 )\n\n=head1 X\n\n  f( 1 );\n\n=cut\n\n  g( 2 );\n";
  open my $fh, '>', "$d/m.pod" or die;
  print {$fh} $pod;
  close $fh;
  my $formatted = $pod =~ s/  f\( 1 \)/  f(1)/r;
  run3 [$^X, 'script/perlier', '--stdin-filepath', 'x.pod'], \$pod, \my $out;
  my @runs = map {
    run3 [$^X, 'script/perlier', @$_, $d], undef, \my $o, \my $err;
    [$o, $err, $? >> 8];
  } ['--write'], ['--check'];
  is(
    [$out, @runs, slurp("$d/m.pod")],
    [
      $formatted,
      ["$d/m.pod\n", '', 0],
      [
        "Checking formatting...\nAll matched files use perlier code style!\n",
        '',
        0,
      ],
      $formatted,
    ],
    '.pod files: only the Perl examples change',
  );

  # The same bytes as Perl are not formatted: the cache keeps them apart
  my $code = "my  \$z = 1;\n";
  for my $name ('c.pod', 'c.pm') {
    open my $fh, '>', "$d/$name" or die;
    print {$fh} $code;
  }
  my @checks = map {
    run3 [$^X, 'script/perlier', '--check', "$d/$_"], undef, \my $o, \my $e;
    $? >> 8;
  } 'c.pod', 'c.pod', 'c.pm';
  is(\@checks, [0, 0, 1], 'the cache tells a .pod file from a .pm one');
}

{
  # --range-start/--range-end: only the statements the range touches
  my $d = tempdir(CLEANUP => 1);
  my $code = "my  \$a=1;\nmy  \$b=2;\nmy  \$c=3;\n";
  my ($start, $end) = (index($code, '$b'), index($code, '$b') + 1);
  my @range = ('--no-cache', '--range-start', $start, '--range-end', $end);
  my $formatted = "my  \$a=1;\nmy \$b = 2;\nmy  \$c=3;\n";
  open my $fh, '>', "$d/r.pl" or die;
  print {$fh} $code;
  close $fh;
  my $run = sub ($in, @args) {
    run3 [$^X, 'script/perlier', @range, @args], $in, \my $out, \my $err;
    return [$out, $err, $? >> 8];
  };
  is(
    [
      $run->(undef, "$d/r.pl"),
      $run->(\$code, '--stdin-filepath', "$d/new.pl"),
      $run->(undef, '--check', "$d/r.pl"),
      $run->(undef, '--write', "$d/r.pl"),
      slurp("$d/r.pl"),
      $run->(undef, '--check', "$d/r.pl"),
      $run->(undef, '--range-start', 1, '--range-end', 0, "$d/r.pl")->[2],
      $run->(\$code, '--range-start', 0, '--stdin-filepath', "$d/new.pl")->[2],
      $run->(
        \$code,
        '--range-start',
        0,
        '--range-end',
        3,
        '--stdin-filepath',
        "$d/new.pl",
      )->[0],
      $run->(undef, "$d/r.pl", "$d/r.pl")->[2],
    ],
    [
      [$formatted, '', 0],
      [$formatted, '', 0],
      [
        "Checking formatting...\n",
        "[warn] $d/r.pl\n" .
          "[warn] Code style issues found in the above file. Run perlier --write to fix.\n",
        1,
      ],
      ["$d/r.pl\n", '', 0],
      $formatted,
      [
        "Checking formatting...\nAll matched files use perlier code style!\n",
        '',
        0,
      ],
      2,
      2,
      "my \$a = 1;\nmy \$b = 2;\nmy  \$c=3;\n",
      2,
    ],
    'a range formats its statements, also from stdin, for --check and --write; ' .
      'several pair up, and with one file only',
  );
  run3 [$^X, 'script/perlier', '--help'], undef, \my $help;
  like(
    $help,
    qr/--range-start .*may be given\s+more than once/s,
    '--help names --range-start, which may be given more than once',
  );
}

sub slurp($file) {
  open my $fh, '<', $file or die "$file: $!";
  local $/;
  return scalar <$fh>;
}

run3 [$^X, 'script/perlier', '--version'], undef, \my $version;
is($version, "$Perlier::VERSION\n", '--version');

# A ^C reaches the perl that verifies too, and run3, like system, ignores
# it meanwhile: perlier must stop all the same, not report a refusal
is(
  do {
    run3
      [
        $^X,
        (map { "-I$_" } @INC),
        '-MPerlier::Verify',
        '-e',
        'Perlier::Verify::_run([$^X, "-e", "kill INT => \\$\\$"], \\"", \\my $o, \\my $e);' .
          ' print "went on"',
      ],
      \undef,
      \my $out,
      \my $err;
    [$? & 127, $out];
  },
  [2, ''],
  'an interrupted verification interrupts perlier',
);

# A crash is a failed verification, not a reason to stop
is(
  do {
    run3
      [
        $^X,
        (map { "-I$_" } @INC),
        '-MPerlier::Verify',
        '-e',
        'Perlier::Verify::_run([$^X, "-e", "kill SEGV => \\$\\$"], \\"", \\my $o, \\my $e);' .
          ' print "went on"',
      ],
      \undef,
      \my $out,
      \my $err;
    [$? & 127, $out];
  },
  [0, 'went on'],
  'a crashed verification lets perlier go on',
);

subtest 'the cache: formatted contents are not formatted again' => sub {
  my $d = tempdir(CLEANUP => 1);
  my $cache = "$d/cache";
  my $put = sub ($file, $code) {
    open my $fh, '>', "$d/$file" or die;
    print {$fh} $code;
    close $fh;
  };
  my $run = sub (@args) {
    run3 [$^X, 'script/perlier', '--cache-location', $cache, @args],
      undef,
      \my $out,
      \my $err;
    return [$out, $err, $? >> 8];
  };
  my $entries = sub () {
    my @files = glob "$cache/*.cache";
    return [map { scalar keys %{Perlier::Cache::_read($_)} } @files];
  };
  my $file = "$d/a.pl";

  $put->('a.pl', "my \$x=1;\n");
  my $unformatted = $run->('--check', $file);
  is($entries->(), [], 'a file that is not formatted is not remembered');

  # Formatted and unformatted files, refused and missing ones, in order,
  # in parallel and one by one
  $put->('a.pl', "my \$x = 1;\n");
  $put->('b.pl', "my \$y=2;\n");
  $put->('c.pl', "f(\n");
  $put->("d$_.pl", "f($_);\n") for 1 .. 5;
  my @files = (map("$d/$_.pl", qw(a b c), map("d$_", 1 .. 5)), "$d/none.pl");
  my @modes = ([], ['--check'], ['--list-different'], ['-j1', '--check']);
  my @fresh = map { $run->('--no-cache', @$_, @files) } @modes;
  is($entries->(), [], '--no-cache writes nothing');
  $run->('--check', @files);
  is($entries->(), [6], 'each formatted content is remembered once');
  is(
    [map { $run->(@$_, @files) } @modes],
    \@fresh,
    'what the cache knows is reported as without it',
  );
  is(
    [$run->('--write', $file), $run->('--no-cache', '--write', $file)],
    [map { ["$file (unchanged)\n", '', 0] } 1 .. 2],
    'and written as without it',
  );

  $put->('a.pl', "my \$x=1;\n");
  is($run->('--check', $file), $unformatted, 'changed contents are formatted');
  $put->('a.pl', "f(aaaa, bbbbb);\n");
  $run->('--check', $file);
  is(
    $run->('--check', '--print-width', '10', $file)->[2],
    1,
    'other options are another profile',
  );

  for my $f (glob "$cache/*.cache") {
    open my $fh, '>', $f or die;
    print {$fh} 'garbage';
  }
  $run->('--check', $file);
  is(
    [grep { $_ >= 0 } @{$entries->()}],
    [1],
    'a damaged cache file is written anew, the other one left alone',
  );

  # Statements left as written: the warnings come from the cache, for the
  # same library paths. Without the module, the file would not even compile
  # for a verification.
  my $match = 'say 2+3;';
  $put->(
    'm.pl',
    "use v5.26;\nuse Perlier::Test::Tight;\nmy \$v = 1;\n$match\n",
  );
  make_path("$d/inc/Perlier/Test", "$d/other");
  my $module = "$d/inc/Perlier/Test/Tight.pm";
  $put->('inc/Perlier/Test/Tight.pm', slurp('t/lib/Perlier/Test/Tight.pm'));
  my $warn = "[warn] $d/m.pl:4: left as written: op tree differs\n";
  my $script = File::Spec->rel2abs('script/perlier');
  my $cwd = Cwd::getcwd();
  chdir $d or die;
  my $in = sub ($inc, @args) {
    run3
      [$^X, $script, '--cache-location', $cache, '-I', $inc, @args, "$d/m.pl"],
      undef,
      \my $out,
      \my $err;
    return [$out, $err, $? >> 8];
  };
  my $first = $in->("$d/inc", '--check');
  unlink $module or die;
  my @again = map { $in->("$d/inc", @$_) } ['--check'], ['--write'];
  my $other = $in->("$d/other", '--check');
  chdir $cwd or die;
  my $passes =
    "Checking formatting...\nAll matched files use perlier code style!\n";
  is(
    [$first, @again, $other->[2]],
    [
      [$passes, $warn, 0],
      [$passes, $warn, 0],
      ["$d/m.pl (unchanged)\n", $warn, 0],
      2,
    ],
    'a file with statements left as written is remembered with them, ' .
      'for its library paths',
  );

  # A long list of them fits a record
  my $big = Perlier::Cache->new(dir => "$d/big");
  my @kept = map { ['op tree differs', $_, $_] } 1 .. 5000;
  my @notes = (['POD block is not Perl', 3, 4]);
  $big->add('p' x 64, 'd' x 32, ["$d/inc"], \@kept, \@notes);
  $big->save;
  is(
    Perlier::Cache->new(dir => "$d/big")->known('p' x 64, 'd' x 32, ["$d/inc"]),
    { kept => \@kept, notes => \@notes },
    'all of a long list of statements left as written is remembered, ' .
      'apart from the notes on POD',
  );
};

{
  # What is wrong with the call, in one line each, before any file
  my $d = tempdir(CLEANUP => 1);
  my $run = sub ($in, @args) {
    run3 [$^X, 'script/perlier', '--no-cache', @args], $in, \my $out, \my $err;
    return [$out, $err, $? >> 8];
  };
  my $code = "f();\n";
  my $see = "[error] See perlier --help for the options.\n";
  is(
    [
      $run->(undef, '--range-start', 1, "$d/a.pl", "$d/b.pl"),
      $run->(
        undef,
        '--range-start',
        1,
        '--range-start',
        2,
        '--range-end',
        3,
        "$d/a.pl",
      ),
      $run->(undef, '--range-start', 2, '--range-end', 1, "$d/a.pl"),
      $run->(undef, '--bogus', "$d/a.pl"),
      $run->(undef, '-c', '-w', "$d/a.pl"),
      $run->(undef, '--check'),
      $run->(\$code, '--stdin-filepath', "$d/a.pl", '--write'),
      $run->(\$code, '--stdin-filepath', "$d/a.pl", "$d/b.pl"),
    ],
    [
      ['', "[error] a range takes one file or stdin\n$see", 2],
      ['', "[error] 2 --range-start and 1 --range-end do not pair up\n$see", 2],
      [
        '',
        "[error] --range-start must be 0 or more and at most its --range-end\n$see",
        2,
      ],
      ['', "[error] Unknown option: bogus\n$see", 2],
      [
        '',
        "[error] use only one of --check, --list-different and --write\n$see",
        2,
      ],
      ['', "[error] no files given\n$see", 2],
      ['', "[error] --write cannot write to stdin\n$see", 2],
      [
        '',
        "[error] --stdin-filepath reads the code from stdin, not from files\n$see",
        2,
      ],
    ],
    'an error of the call says what is wrong and exits 2',
  );
  is(
    [
      $run->(undef, '/nonexistent/dir/x.pl'),
      $run->(\$code, '--stdin-filepath', '/nonexistent/dir/x.pl'),
    ],
    [
      ['', "[error] /nonexistent/dir/x.pl: No such file or directory\n", 2],
      [$code, '', 0],
    ],
    'a file in a missing directory is missing; stdin named so is formatted',
  );
}

done_testing;
