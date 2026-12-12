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

# A new directory tree per subtest; resolved, as perlier reports it
my $root;
sub fresh () {
  $root = Cwd::abs_path(tempdir(CLEANUP => 1));
}
fresh();

sub put ($path, $text) {
  my $file = "$root/$path";
  make_path($file =~ s{/[^/]+\z}{}r);
  open my $fh, '>', $file or die "$file: $!";
  print {$fh} $text;
  close $fh;
  return $file;
}

put('.prettierrc', <<~'YAML');
  # shared with the JavaScript of the project
  tabWidth: 4
  semi: false
  bracketSpacing: false
  overrides:
    - files: "*.t"
      options:
        useTabs: true
    - files: ["script/**", "bin/*"]
      excludeFiles: "bin/keep"
      options:
        printWidth: 100
  YAML
put('lib/.perlierrc.json', '{ "printWidth": 120, "trailingComma": "none" }');
put($_, '')
  for qw(x.pl t/a.t lib/A.pm lib/A/B.pm script/sub/run bin/run bin/keep);

is(
  {
    map {
      $_ => Perlier::Config::for_file("$root/$_")
    } qw(x.pl t/a.t lib/A.pm lib/A/B.pm script/sub/run bin/run bin/keep),
  },
  {
    'x.pl' => { tab_width => 4, bracket_spacing => !!0 },
    't/a.t' => { tab_width => 4, bracket_spacing => !!0, use_tabs => !!1 },
    'lib/A.pm' => {
      tab_width => 4,
      bracket_spacing => !!0,
      print_width => 120,
      trailing_comma => 'none',
    },
    'lib/A/B.pm' => {
      tab_width => 4,
      bracket_spacing => !!0,
      print_width => 120,
      trailing_comma => 'none',
    },
    'script/sub/run' => {
      tab_width => 4,
      bracket_spacing => !!0,
      print_width => 100,
    },
    'bin/run' => { tab_width => 4, bracket_spacing => !!0, print_width => 100 },
    'bin/keep' => { tab_width => 4, bracket_spacing => !!0 },
  },
  '.perlierrc on top of .prettierrc, each the nearest; overrides by glob',
);

is(
  Perlier::Config::for_file("$root/lib/../t/a.t"),
  { tab_width => 4, bracket_spacing => !!0, use_tabs => !!1 },
  'the directory a file is really in counts, not the path to it',
);

subtest 'globs as minimatch reads them' => sub {
  fresh();
  put('g/.perlierrc', <<~'YAML');
    overrides:
      - files: "[ab].pm"
        options: { tabWidth: 3 }
      - files: "{x,y}/*.t"
        options: { tabWidth: 5 }
      - files: "\\[z].pm"
        options: { tabWidth: 7 }
    YAML
  put($_, '') for qw(g/a.pm g/c.pm g/x/1.t g/[z].pm);
  is(
    [
      map {
        Perlier::Config::for_file("$root/g/$_")
      } qw(a.pm c.pm x/1.t [z].pm),
    ],
    [{ tab_width => 3 }, {}, { tab_width => 5 }, { tab_width => 7 }],
  );
  put(
    'u/.perlierrc',
    "overrides:\n  - files: '{a,b'\n    options: { tabWidth: 3 }\n",
  );
  put('u/a', '');
  like(
    dies { Perlier::Config::for_file("$root/u/a") },
      qr/unbalanced braces in '\{a,b'/,
  );
};

subtest 'YAML and JSON true and false reach Perlier->new as perl booleans' => sub {
  fresh();
  put('b/.perlierrc', "useTabs: true\nbracketSpacing: false\n");
  put('b/x.pl', '');
  put('j/.perlierrc.json', '{"useTabs": false, "bracketSpacing": true}');
  put('j/x.pl', '');
  put('c/.perlierrc', "# nothing yet\n");
  put('c/x.pl', '');
  is(
    [map { Perlier->for_file("$root/$_/x.pl")->options } qw(b j c)],
    [
      { %Perlier::Config::DEFAULTS, use_tabs => !!1, bracket_spacing => !!0 },
      { %Perlier::Config::DEFAULTS, use_tabs => !!0, bracket_spacing => !!1 },
      { %Perlier::Config::DEFAULTS },
    ],
  );
  is(Perlier->new(use_tabs => 'false')->options->{use_tabs}, !!0);
};

subtest 'invalid values name the file and the option' => sub {
  fresh();
  my $file = put('bad/.perlierrc', '{ "tabWidth": 0 }');
  like(
    dies { Perlier::Config::for_file("$root/bad/x.pl") },
      qr/^\Q$file\E: tabWidth: not a positive integer/,
  );
  put('cr/.perlierrc', 'endOfLine: cr');
  like(
    dies { Perlier::Config::for_file("$root/cr/x.pl") },
      qr/endOfLine: one of: lf, crlf, auto/,
  );
};

done_testing;
