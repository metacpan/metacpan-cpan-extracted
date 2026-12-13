use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on

use File::Path qw(make_path);
use File::Temp qw(tempdir);

use Perlier;
use Perlier::Config;

use Cwd ();

delete $ENV{PERLIER_PRINT_WIDTH};

# A new directory tree per subtest; resolved, as perlier reports it. Its
# own .editorconfig is the root: none above it counts.
my $root;
sub fresh($top = "root = true\n") {
  $root = Cwd::abs_path(tempdir(CLEANUP => 1));
  put('.editorconfig', $top);
}

sub put($path, $text) {
  my $file = "$root/$path";
  make_path($file =~ s{/[^/]+\z}{}r);
  open my $fh, '>', $file or die "$file: $!";
  print {$fh} $text;
  close $fh;
  return $file;
}

sub widths(@files) {
  return {
    map {
      put($_, '');
      ($_ => Perlier::Config::editorconfig_width("$root/$_"));
    } @files,
  };
}

subtest 'max_line_length of the sections that match, the later winning' => sub {
  fresh(<<~'INI');
    # shared with the other languages
    root = true

    [*]
    indent_style = space
    max_line_length = 100

    [*.{pm,pl,t}]
    max_line_length = 90

    [lib/**.pm]
    max_line_length = 120

    [/script/*]
    max_line_length = 70

    [Makefile]
    max_line_length = off
    INI
  is(
    widths(qw(
      x.js x.pl t/a.t lib/A.pm lib/A/B.pm t/lib/C.pm script/run script/sub/run
      Makefile sub/Makefile
    )),
    {
      'x.js' => 100,
      'x.pl' => 90,
      't/a.t' => 90,
      'lib/A.pm' => 120,
      'lib/A/B.pm' => 120,
      't/lib/C.pm' => 90,
      'script/run' => 70,
      'script/sub/run' => 100,
      Makefile => undef,
      'sub/Makefile' => undef,
    },
    'a glob without a slash matches at any depth; off means the default',
  );
};

subtest 'the nearest file first, up to root = true' => sub {
  fresh("[*]\nmax_line_length = 60\n");
  put('p/.editorconfig', "root = true\n[*.pm]\nmax_line_length = 100\n");
  put(
    'p/a/.editorconfig',
    "[*.pm]\nmax_line_length = 90\n[lib/*.pm]\nmax_line_length = 70\n",
  );
  put('p/a/b/.editorconfig', "[*.t]\nmax_line_length = 80\n");
  put('p/a/b/c/.editorconfig', "[*]\nmax_line_length = unset\n");
  # root only counts before the first section
  put('q/.editorconfig', "[*.pm]\nroot = true\n");
  put('p/a/b/c/d/.editorconfig', "[*]\nindent_size = 4\n");
  is(
    widths(qw(
      p/A.pm p/x.pl p/a/lib/A.pm p/a/b/lib/A.pm p/a/b/A.pm p/a/b/x.t
      p/a/b/c/A.pm p/a/b/c/d/A.pm q/A.pm
    )),
    {
      'p/A.pm' => 100,
      'p/x.pl' => undef,
      'p/a/lib/A.pm' => 70,
      'p/a/b/lib/A.pm' => 90,
      'p/a/b/A.pm' => 90,
      'p/a/b/x.t' => 80,
      'p/a/b/c/A.pm' => undef,
      'p/a/b/c/d/A.pm' => undef,
      'q/A.pm' => 60,
    },
    'a closer unset wins over a farther width; a glob with a slash starts ' .
      'at its file; nothing above a root counts',
  );
  is(
    Perlier::Config::editorconfig_width("$root/p/a/../A.pm"),
    100,
    'the directory a file is really in counts, not the path to it',
  );
};

subtest 'what EditorConfig would not read is skipped' => sub {
  fresh(<<~"INI");
    \x{EF}\x{BB}\x{BF}ROOT = TRUE
    [*]
    MAX_LINE_LENGTH = 100\r
    ; a comment
    [*.pm]
    max_line_length = wide
    [*.pl]
    max_line_length = 0
    [{a,b.t]
    max_line_length = 50
    [*.t]
    max_line_length=OFF
    [huge.pl]
    max_line_length = 99999999999999999999
    [wide.pl]
    max_line_length = 10001
    [widest.pl]
    max_line_length = 10000
    [half.pl]
    max_line_length = 80.5
    INI
  is(
    widths(qw(A.pm x.pl a.t huge.pl wide.pl widest.pl half.pl)),
    {
      'A.pm' => 100,
      'x.pl' => 100,
      'a.t' => undef,
      'huge.pl' => 100,
      'wide.pl' => 100,
      'widest.pl' => 10_000,
      'half.pl' => 100,
    },
    'case, a byte order mark and \r\n do not matter; bad values and globs are skipped',
  );
};

subtest 'PERLIER_PRINT_WIDTH wins over .editorconfig; arguments over both' => sub {
  fresh("root = true\n[*]\nmax_line_length = 100\n");
  put('x.pl', '');
  my $file = "$root/x.pl";
  my @got = (Perlier::Config::for_file($file));
  {
    local $ENV{PERLIER_PRINT_WIDTH} = 60;
    push @got,
      Perlier::Config::for_file($file),
      Perlier->for_file($file)->options,
      Perlier->for_file($file, print_width => 50)->options;
  }
  {
    local $ENV{PERLIER_PRINT_WIDTH} = '';
    push @got, Perlier::Config::for_file($file);
  }
  is(\@got, [
    { print_width => 100 },
    { print_width => 60 },
    { print_width => 60 },
    { print_width => 50 },
    { print_width => 100 },
  ]);
  is(
    [
      map {
        local $ENV{PERLIER_PRINT_WIDTH} = $_;
        dies { Perlier::Config::for_file($file) };
      } 'wide', '99999999999999999999', '10001',
    ],
    [("PERLIER_PRINT_WIDTH: not a whole number from 1 to 10000\n") x 3],
  );
  local $ENV{PERLIER_PRINT_WIDTH} = 'wide';
  is(
    Perlier->for_file($file, print_width => 50)->options,
    { print_width => 50 },
    'a width given looks nothing up',
  );
};

subtest 'nothing set: the default' => sub {
  fresh();
  is(Perlier->for_file("$root/x.pl")->options, { print_width => 80 });
};

subtest 'a changed .editorconfig is read again' => sub {
  fresh("root = true\n[*]\nmax_line_length = 100\n");
  put('a/x.pl', '');
  my $first = Perlier::Config::editorconfig_width("$root/a/x.pl");
  put('.editorconfig', "root = true\n[*]\nmax_line_length = 1000\n");
  put('a/.editorconfig', "[*]\nmax_line_length = 90\n");
  my $second = Perlier::Config::editorconfig_width("$root/a/x.pl");
  Perlier::Config::clear_cache();
  is(
    [$first, $second, Perlier::Config::editorconfig_width("$root/a/x.pl")],
    [100, 1000, 90],
    'changed files at once, new ones after clear_cache',
  );
};

subtest 'tab_width: else a numeric indent_size, else 2' => sub {
  fresh(<<~'INI');
    root = true

    [*]
    indent_size = 4

    [*.t]
    tab_width = 8

    [tabs/*]
    indent_size = tab

    [unset/*]
    tab_width = 3
    tab_width = unset

    [bad/*]
    tab_width = wide

    [huge/*]
    tab_width = 99999999999999999999
    INI
  put('own/.editorconfig', "[*.pm]\ntab_width = 6\n");
  put('near/.editorconfig', "[*.t]\ntab_width = 5\n");
  put('other/.editorconfig', "root = true\n[*.pl]\nmax_line_length = 90\n");
  my @files = qw(
    x.pl x.t tabs/x.pl unset/x.pl bad/x.pl huge/x.pl own/x.pm own/x.t near/x.t
    other/x.pl
  );
  is(
    {
      map {
        put($_, '');
        ($_ => Perlier::Config::tab_width("$root/$_"));
      } @files,
    },
    {
      'x.pl' => 4,
      'x.t' => 8,
      'tabs/x.pl' => 2,
      'unset/x.pl' => 4,
      'bad/x.pl' => 4,
      'huge/x.pl' => 4,
      'own/x.pm' => 6,
      'own/x.t' => 8,
      'near/x.t' => 5,
      'other/x.pl' => 2,
    },
  );
};

subtest '.prettierrc and .perlierrc are not read' => sub {
  fresh();
  put('.prettierrc', "printWidth: 100\n");
  put('.perlierrc.json', '{"printWidth": 100}');
  is(Perlier::Config::for_file("$root/x.pl"), {});
};

is(
  [
    map { dies { Perlier->new($_ => 1) } } qw(
      tab_width use_tabs trailing_comma bracket_spacing end_of_line
    ),
  ],
  [
    map { match(qr/^unknown option '$_'/) } qw(
      tab_width use_tabs trailing_comma bracket_spacing end_of_line
    ),
  ],
  'Perlier->new takes only the width',
);
is(
  [map { dies { Perlier->new(print_width => $_) } } 0, 1e20, '1e3', 10_001],
  [("print_width: not a whole number from 1 to 10000\n") x 4],
  'Perlier->new takes only a width',
);

done_testing;
