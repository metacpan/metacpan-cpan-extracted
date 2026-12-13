package Perlier::Config;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# The one setting perlier has, the line width: PERLIER_PRINT_WIDTH, else
# max_line_length from .editorconfig, as EditorConfig reads it, else 80.
# .editorconfig is what editors already read for the width, so a project
# keeps it in one place for all its languages. The width of a tab comes
# from there too, but only measures: perlier writes no tabs.

use Cwd ();
use File::Basename qw(basename dirname);
use File::Spec;
use Perlier::Glob qw(glob_regex);
use Time::HiRes ();

my %DEFAULTS = (print_width => 80);

# Wider than any screen: more is a mistake, and past 64 bits a float to
# perl, such as 1e+20
my $MAX_WIDTH = 10_000;

# Files of a project share their configuration: what exists where is looked
# up once per directory, as Prettier does. A changed file is read again;
# clear_cache forgets which exist.
my (%exists, %read);

sub clear_cache() {
  %exists = %read = ();
  return;
}

# All layout options, the defaults where %opt has none; dies on others
sub layout(%opt) {
  for my $key (sort keys %opt) {
    die "unknown option '$key'\n" if !exists $DEFAULTS{$key};
    $opt{$key} = valid_width($key, $opt{$key});
  }
  return (%DEFAULTS, %opt);
}

# The options for $file, from the environment and its .editorconfig
sub for_file($file) {
  my $env = from_env();
  return $env if %$env;
  my $width = editorconfig_width($file);
  return defined $width ? { print_width => $width } : {};
}

sub from_env() {
  my $width = $ENV{PERLIER_PRINT_WIDTH};
  return {} if !defined $width || $width eq '';
  return { print_width => valid_width('PERLIER_PRINT_WIDTH', $width) };
}

# max_line_length for $file in .editorconfig (see _editorconfig)
sub editorconfig_width($file) {
  return _editorconfig($file, 'max_line_length');
}

# How wide a tab is in $file, as EditorConfig has it: tab_width, else a
# numeric indent_size, else 2. perlier writes no tabs; this only measures
# those a range keeps where it starts.
sub tab_width($file) {
  return (
    _editorconfig($file, 'tab_width') //
    _editorconfig($file, 'indent_size') //
    2
  );
}

# The value of $key in the .editorconfig sections that match $file: the
# nearest file's last matching section wins, up to a file with
# `root = true`. Undef where none sets it, or it is `unset` or not a width.
sub _editorconfig($file, $key) {
  my $path = _real_path($file);
  for my $config (_found('.editorconfig', dirname($path))) {
    my $ec = _read($config);
    my $rel = File::Spec->abs2rel($path, dirname($config));
    for my $setting (reverse @{$ec->{settings}}) {
      my ($re, $k, $value) = @$setting;
      return $value || undef if $k eq $key && $rel =~ $re;
    }
    last if $ec->{root};
  }
  return undef;
}

# The file's path with its directory resolved: `..` and symbolic links.
# A directory that does not exist, as --stdin-filepath may name, holds no
# configuration: as with Prettier, the search starts at the nearest one
# that exists. Missing directories are no links, so their `..` is textual.
sub _real_path($file) {
  my $dir = dirname(File::Spec->rel2abs($file));
  my (@missing, $real);
  until (defined($real = Cwd::abs_path($dir))) {
    unshift @missing, basename($dir);
    $dir = dirname($dir);
  }
  for (@missing) {
    $real = $_ eq '..' ? dirname($real) : File::Spec->catdir($real, $_);
  }
  return File::Spec->catfile($real, basename($file));
}

# The files called $name in $dir and above it, nearest first
sub _found($name, $dir) {
  return grep {
    # -f is undef for a missing file, which //= would not keep
    $exists{$_} //= !!-f $_;
  }
    map { File::Spec->catfile($_, $name) }
    _ancestors($dir);
}

sub _ancestors($dir) {
  my @dirs = ($dir);
  while ((my $up = dirname($dirs[-1])) ne $dirs[-1]) {
    push @dirs, $up;
  }
  return @dirs;
}

sub _read($file) {
  my $stamp = join ',', (Time::HiRes::stat($file))[1, 7, 9];
  my $cached = $read{$file};
  return $cached->[1] if $cached && $cached->[0] eq $stamp;
  my $data = _parse_editorconfig(_read_text($file));
  $read{$file} = [$stamp, $data];
  return $data;
}

sub _read_text($file) {
  open my $fh, '<:raw', $file or die "$file: $!\n";
  local $/;
  return scalar(<$fh>) // '';
}

# The words each key takes besides a width; they mean the
# default, as `unset` does
my %WORDS = (
  max_line_length => ['off'],
  tab_width => [],
  indent_size => ['tab'],
);

# { root => whether the search stops here, settings => [[regex of the
# paths its section matches, relative to the file; key; value, 0 for a
# word]] }, of the keys of %WORDS. What EditorConfig would not read, an
# invalid value or glob, is skipped, as editors skip it.
sub _parse_editorconfig($text) {
  my %ec = (root => !!0, settings => []);
  my $section;
  for (split /\r?\n/, $text =~ s/\A\x{EF}\x{BB}\x{BF}//r) {
    next if /\A\s*(?:[#;]|\z)/;
    if (/\A\s*\[(.*)\]\s*\z/) {
      $section = $1;
      next;
    }
    my ($key, $value) = /\A\s*([^=]*?)\s*=\s*(.*?)\s*\z/ or next;
    ($key, $value) = (lc $key, lc $value);
    if (!defined $section) {
      $ec{root} = $value eq 'true' if $key eq 'root';
      next;
    }
    my $words = $WORDS{$key} or next;
    my $n = (grep { $_ eq $value } 'unset', @$words) ? 0 : _width($value);
    my $re = _section_regex($section);
    push @{$ec{settings}}, [$re, $key, $n] if defined $n && $re;
  }
  return \%ec;
}

# A glob without a slash matches the file name in any directory; with one,
# the path from the .editorconfig's directory. Unlike EditorConfig, `{a}`
# is a group, not literal, and `{1..3}` is not a range: rare in sections.
sub _section_regex($glob) {
  $glob = $glob =~ m{/} ? $glob =~ s{\A/}{}r : "**/$glob";
  return eval { glob_regex($glob) };
}

# $v as a number of columns, undef if it is none perlier takes
sub _width($v) {
  return undef if !defined $v || ref $v || $v !~ /\A[1-9][0-9]*\z/;
  return $v <= $MAX_WIDTH ? 0 + $v : undef;
}

# $v as a number of columns; dies, naming it $what, if it is none
sub valid_width($what, $v) {
  return _width($v) // die "$what: not a whole number from 1 to $MAX_WIDTH\n";
}

1;
