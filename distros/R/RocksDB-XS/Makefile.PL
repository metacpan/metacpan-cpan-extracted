# Copyright (C) 2026, Sebastian Riedel.
#
# This program is free software, you can redistribute it and/or modify it under the terms of the Artistic License
# version 2.0.

use 5.016;
use strict;
use warnings;
use Config;
use ExtUtils::MakeMaker;
use File::Spec;
use File::Temp qw(tempdir);
use version;

# RocksDB::XS binds the C API of a system-installed RocksDB (headers and shared library). Nothing is bundled.
#
# Discovery order:
#   1. ROCKSDB_INC / ROCKSDB_LIB (directories) or ROCKSDB_PREFIX (install prefix)
#   2. pkg-config rocksdb (ROCKSDB_STATIC=1 asks pkg-config for static linking flags)
#   3. common install prefixes
#
# If no usable RocksDB is found we exit 0 without writing a Makefile, which CPAN Testers reports as NA, not FAIL.

my $MIN_VERSION = '9.6.0';

my @candidates;
if ($ENV{ROCKSDB_INC} || $ENV{ROCKSDB_LIB} || $ENV{ROCKSDB_PREFIX}) {
  my $prefix = $ENV{ROCKSDB_PREFIX};
  my $inc    = $ENV{ROCKSDB_INC} // ($prefix ? "$prefix/include"                                      : undef);
  my $lib    = $ENV{ROCKSDB_LIB} // ($prefix ? (-d "$prefix/lib64" ? "$prefix/lib64" : "$prefix/lib") : undef);
  push @candidates, candidate('environment', $inc, $lib);
}
else {
  push @candidates, pkg_config();
  for my $prefix (qw(/usr /usr/local /opt/homebrew /opt/local /usr/pkg)) {
    for my $libdir ("$prefix/lib64", "$prefix/lib", "$prefix/lib/$Config{archname}", multiarch_dirs($prefix)) {
      next unless -d $libdir && -e "$prefix/include/rocksdb/c.h";
      push @candidates, candidate($prefix, "$prefix/include", $libdir);
    }
  }
}

my ($found, @problems);
for my $c (grep {defined} @candidates) {
  my $version = header_version($c->{incdirs});
  unless ($version) {
    push @problems, "$c->{source}: rocksdb/version.h not found";
    next;
  }
  if (version->declare($version) < version->declare($MIN_VERSION)) {
    push @problems, "$c->{source}: RocksDB $version is too old, $MIN_VERSION or newer is required";
    next;
  }
  if (my $error = link_probe($c)) {
    push @problems, "$c->{source}: test program did not build ($error)";
    next;
  }
  $found = {%$c, version => $version};
  last;
}

unless ($found) {
  print STDERR "\nRocksDB::XS needs RocksDB $MIN_VERSION or newer, with its development headers.\n\n";
  print STDERR "  $_\n" for @problems ? @problems : ('no RocksDB installation found');
  print STDERR <<'EOF';

Install it with your package manager, for example:

  zypper install rocksdb-devel        # openSUSE
  apt install librocksdb-dev          # Debian, Ubuntu
  dnf install rocksdb-devel           # Fedora
  brew install rocksdb                # macOS

Or point to an installation with ROCKSDB_PREFIX=/path (or ROCKSDB_INC and ROCKSDB_LIB).

EOF
  exit 0;
}

print "Using RocksDB $found->{version} ($found->{source})\n";

# pthread_atfork lives in libpthread on older C libraries
my $libs = $found->{libs};
$libs .= " -lpthread" unless $^O eq "darwin" || $^O eq "MSWin32" || $libs =~ /-l?pthread/;

WriteMakefile(
  NAME             => 'RocksDB::XS',
  VERSION_FROM     => 'lib/RocksDB/XS.pm',
  ABSTRACT_FROM    => 'lib/RocksDB/XS.pm',
  AUTHOR           => 'Sebastian Riedel <s@kraih.com>',
  LICENSE          => 'artistic_2',
  MIN_PERL_VERSION => '5.016',

  INC    => join(' ', '-I.', $found->{cflags}),
  LIBS   => [$libs],
  DEFINE => qq{-DRDBX_ROCKSDB_VERSION=\\"$found->{version}\\"},
  OBJECT => '$(BASEEXT)$(OBJ_EXT) rocksdbxs$(OBJ_EXT)',
  depend => {'rocksdbxs$(OBJ_EXT)' => 'rocksdbxs.h', '$(BASEEXT)$(OBJ_EXT)' => 'rocksdbxs.h'},

  # Everything else is core since Perl 5.16
  CONFIGURE_REQUIRES => {'ExtUtils::MakeMaker' => '6.52', 'ExtUtils::CBuilder' => 0},

  META_MERGE => {
    'meta-spec'    => {version => 2},
    dynamic_config => 1,
    resources      => {
      license    => ['https://www.perlfoundation.org/artistic-license-20.html'],
      bugtracker => {web => 'https://github.com/kraih/rocksdb-xs/issues'},
      repository => {
        type => 'git',
        url  => 'https://github.com/kraih/rocksdb-xs.git',
        web  => 'https://github.com/kraih/rocksdb-xs'
      },
    },
    no_index       => {directory => ['t', 'xt']},
  },

  clean => {FILES => 'cover_db *.gcov *.gcda *.gcno'},
);

sub candidate {
  my ($source, $inc, $lib) = @_;
  return undef unless $inc && -d $inc;
  return {source => $source, incdirs => [$inc], cflags => "-I$inc", libs => ($lib ? "-L$lib " : '') . '-lrocksdb'};
}

sub pkg_config {
  my $pc = which('pkg-config') // which('pkgconf');
  return undef unless $pc;
  return undef unless system("$pc --exists rocksdb 2>/dev/null") == 0;
  chomp(my $cflags = `$pc --cflags rocksdb 2>/dev/null`                                           // '');
  chomp(my $libs   = `$pc --libs @{[$ENV{ROCKSDB_STATIC} ? '--static' : '']} rocksdb 2>/dev/null` // '');
  return undef unless $libs =~ /-lrocksdb/;
  my @incdirs = ($cflags =~ /-I\s*(\S+)/g);
  push @incdirs, '/usr/include', '/usr/local/include';    # pkg-config omits default include dirs
  return {source => 'pkg-config', incdirs => \@incdirs, cflags => $cflags, libs => $libs};
}

sub multiarch_dirs {
  my $prefix = shift;
  return grep {-d} glob("$prefix/lib/*-linux-gnu*");
}

sub which {
  my $cmd = shift;
  for my $dir (File::Spec->path) {
    my $path = File::Spec->catfile($dir, $cmd);
    return $path if -x $path;
  }
  return undef;
}

# rocksdb/version.h is a C++ header, so read the version instead of compiling it.
sub header_version {
  my $incdirs = shift;
  for my $dir (@$incdirs) {
    my $file = "$dir/rocksdb/version.h";
    next unless -e $file && -e "$dir/rocksdb/c.h";
    open my $fh, '<', $file or next;
    my %v;
    while (<$fh>) { $v{$1} = $2 if /^\s*#\s*define\s+ROCKSDB_(MAJOR|MINOR|PATCH)\s+(\d+)/ }
    return join '.', map { $v{$_} // 0 } qw(MAJOR MINOR PATCH) if defined $v{MAJOR};
  }
  return undef;
}

# Compile and link a tiny program against the C API, with the same compiler and flags as Perl itself.
sub link_probe {
  my $c = shift;
  require ExtUtils::CBuilder;
  my $b = ExtUtils::CBuilder->new(quiet => 1);
  return 'no working C compiler' unless $b->have_compiler;

  my $dir = tempdir(CLEANUP => 1);
  my $src = File::Spec->catfile($dir, 'probe.c');
  open my $fh, '>', $src or return "cannot write $src: $!";
  print {$fh} <<'EOF';
#include <rocksdb/c.h>
int main(void) {
  rocksdb_options_t *o = rocksdb_options_create();
  rocksdb_options_destroy(o);
  return 0;
}
EOF
  close $fh;

  my $ok = eval {
    my $obj = $b->compile(source => $src, extra_compiler_flags => $c->{cflags});
    $b->link_executable(objects => $obj, extra_linker_flags => $c->{libs});
    1;
  };
  return undef if $ok;
  my ($first) = split /\n/, $@;
  return $first // "unknown error";
}
