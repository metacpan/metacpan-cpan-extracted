use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker 6.31;
use Config;
use File::Spec;
use File::Temp ();

# Minimum libpcre2-8 version: pcre2_code_copy() is needed for thread cloning.
my ($MIN_MAJOR, $MIN_MINOR) = (10, 22);
$| = 1;

my $prefix;
for my $arg (@ARGV) {
  # PREFIX=/path: lib and include prefix if installed locally (ie. travis)
  $prefix = $1 if $arg =~ /^-?-?PREFIX=(.*)/i;
}
$prefix =~ s{^~(?=/|$)}{$ENV{HOME}} if defined $prefix and defined $ENV{HOME};

# fixup darwin macports usr vs opt precedence. /usr/local/include vs /usr/local/lib
my $ccflags = $Config{ccflags};
my $ldflags = $Config{ldflags};
my $lddlflags = $Config{lddlflags};
if ($lddlflags =~ m| -L/opt/local/lib| and $ccflags =~ m| -I/opt/local/include|) {
    # opt first?
    if ($lddlflags =~ m| -L/opt/local/lib.*-L/usr/local/lib|
        and $ccflags =~ m| -I/usr/local/include.*-I/opt/local/include|)
    {
        warn("Your perl has corrupt /opt/local vs /usr/local precedence!\n");
        warn("include prefers /usr/local, but lib /opt/local\n");
        warn("Fixing it up for you...\n");
        $lddlflags =~ s|(-L/opt/local/lib.*)(-L/usr/local/lib)|$2 $1|;
        if ($ldflags =~ m| -L/opt/local/lib.*-L/usr/local/lib|) {
            $ldflags =~ s|(-L/opt/local/lib.*)(-L/usr/local/lib)|$2 $1|;
        }
    }
}

# Find libpcre2-8, in this order:
#   PREFIX=/path, pkg-config libpcre2-8, pcre2-config, the compiler's default
#   paths (Devel::CheckLib), an already installed Alien::PCRE2.
# Every candidate is probed: header and library version (>= 10.22, and both
# from the same installation), unicode support, and that it can be linked
# into and loaded from a shared object (a static libpcre2-8.a without -fPIC
# cannot). The first candidate passing all checks is used.
# Without a usable library no Makefile is written (exit 0, NA for cpantesters).
my (@failed, %seen);
my $use;
if (defined $prefix and length $prefix) {
  my $inc = File::Spec->catdir($prefix, 'include');
  my ($libdir) = grep { has_libpcre2($_) }
    map { File::Spec->catdir($prefix, $_) } qw(lib lib64);
  if (!-f File::Spec->catfile($inc, 'pcre2.h')) {
    not_found("PREFIX=$prefix: $inc/pcre2.h not found.");
  }
  if (!$libdir) {
    not_found("PREFIX=$prefix: no libpcre2-8 library found in $prefix/lib or $prefix/lib64.");
  }
  $use = try_candidate("PREFIX=$prefix", "-I$inc", "-L$libdir -lpcre2-8");
}
else {
  $use = try_pkg_config() || try_pcre2_config() || try_checklib() || try_alien();
  if (!$use and !$INC{'Alien/PCRE2.pm'} and is_interactive()) {
    print "No usable libpcre2-8 found.\n";
    my $ans = prompt("Install Alien::PCRE2 (builds a private libpcre2-8) from CPAN now?", "n");
    if ($ans =~ /^y/i) {
      system($^X, '-MCPAN', '-e', 'install Alien::PCRE2');
      $use = try_alien();
    }
  }
}
if (!$use) {
  not_found(@failed ? () : "libpcre2-8 was not found by pkg-config, pcre2-config,"
            ." the compiler's default paths, nor via Alien::PCRE2.");
}

print "Using libpcre2-8 $use->{libversion} via $use->{label}\n",
      "  cflags: '$use->{cflags}'\n  libs:   '$use->{libs}'\n",
      "  unicode: yes, JIT: ", ($use->{jit} ? "yes" : "no"), "\n";
warn "Warning: libpcre2-8 was built without JIT support (--enable-jit).\n"
    ."  re::engine::PCRE2 will work, but matching will be much slower.\n"
  unless $use->{jit};

{
  my ($Lflags, $rpath) = lib_dirs($use->{libs});
  $ccflags   = "$use->{cflags} $ccflags" if length $use->{cflags};
  # prepend, to take precedence over the -L in perl's own lddlflags
  $lddlflags = join(' ', @$Lflags, @$rpath, $lddlflags);
  $ldflags   = join(' ', @$Lflags, $ldflags);
}
my @req = $use->{alien} ? ('Alien::PCRE2' => 0) : ();

my %WriteMakefileArgs = (
  'NAME'         => 're::engine::PCRE2',
  'VERSION_FROM' => 'PCRE2.pm',
  'ABSTRACT'     => 'PCRE2 regular expression engine with jit',
  'AUTHOR'       => 'Reini Urban <rurban@cpan.org>',
  'PREREQ_PM' => { @req },
  'BUILD_REQUIRES' => {
    @req,
    'Devel::CheckLib' => '1.00',
    'Data::Dumper' => '0',
    'Test::More'   => '0.88',
    ($ENV{RELEASE_TESTING}
     ? ('Test::Kwalitee'    => 0,
        'Class::XSAccessor' => 0,
        'Text::CSV_XS'      => 0,
        'List::MoreUtils'   => 0,
        'Pod::Spell::CommonMistakes' => 0,
        'Test::Pod'           => '1.00',
        'Test::Pod::Coverage' => '1.04',
        'Test::Spelling'      => 0)
     : ()),
  },
  'CONFIGURE_REQUIRES' => {
    'Devel::CheckLib'     => '1.00',
    'ExtUtils::MakeMaker' => '6.31'
  },
  'dist' => {
    PREOP	=> 'pod2markdown $(VERSION_FROM) | tee README.md >$(DISTVNAME)/README.md;'
                  .' chmod -R u=rwX,go=rX . ;',
    COMPRESS	=> 'gzip -9v',
    SUFFIX	=> '.gz',
  },
  'EXE_FILES' => [],
  'CCFLAGS'   => $ccflags,
  'LDDLFLAGS' => $lddlflags,
  'LDFLAGS'   => $ldflags,
  'LIBS'    => [ $use->{libs} ],
  'LICENSE' => 'perl_5',
  'META_MERGE' => {
    resources => {
        license     => 'http://dev.perl.org/licenses/',
        bugtracker  => 'https://github.com/rurban/re-engine-PCRE2/issues',
        repository  => 'https://github.com/rurban/re-engine-PCRE2/',
    },
  },
  'test'    => {
    'TESTS' => 't/*.t t/perl/*.t'
  },
  'SIGN'    => 1,
);


unless ( eval { ExtUtils::MakeMaker->VERSION(6.56) } ) {
  my $br = delete $WriteMakefileArgs{BUILD_REQUIRES};
  my $pp = $WriteMakefileArgs{PREREQ_PM} ||= {};
  for my $mod ( keys %$br ) {
    if ( exists $pp->{$mod} ) {
      $pp->{$mod} = $br->{$mod} if $br->{$mod} > $pp->{$mod};
    }
    else {
      $pp->{$mod} = $br->{$mod};
    }
  }
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
  unless eval { ExtUtils::MakeMaker->VERSION(6.52) };
delete $WriteMakefileArgs{META_MERGE}
  unless eval { ExtUtils::MakeMaker->VERSION(6.46) };

WriteMakefile(%WriteMakefileArgs);

# ---- libpcre2-8 detection helpers ----

sub install_hints {
  return <<"EOT";
re::engine::PCRE2 needs libpcre2-8 >= $MIN_MAJOR.$MIN_MINOR with unicode support,
headers and library from the same installation. Install it with e.g.:
  Debian/Ubuntu:  apt install libpcre2-dev
  Fedora/RHEL:    dnf install pcre2-devel
  openSUSE:       zypper install pcre2-devel
  macOS:          brew install pcre2   (or: port install pcre2)
  FreeBSD:        pkg install pcre2
  OpenBSD:        pkg_add pcre2
or let CPAN build a private copy:
  cpan Alien::PCRE2
or use a local installation (with include/pcre2.h and lib/libpcre2-8.*):
  perl Makefile.PL PREFIX=/path/to/pcre2
EOT
}

sub failures {
  return map { "$_->{label}:\n  $_->{error}\n" } @failed;
}

# Not usable: explain and exit 0 without a Makefile (cpantesters NA).
sub not_found {
  my @msg = @_;
  print STDERR map({ "$_\n" } @msg), failures(), "\n", install_hints(),
    "No 'Makefile' created.\n";
  exit 0;
}

sub is_interactive {
  return 0 if $ENV{PERL_MM_USE_DEFAULT} or $ENV{AUTOMATED_TESTING}
           or $ENV{NONINTERACTIVE_TESTING};
  return -t STDIN && (-t STDOUT || !(-f STDOUT || -c STDOUT));
}

sub has_libpcre2 {
  my $dir = shift;
  opendir(my $dh, $dir) or return;
  my @l = grep { /^(?:lib)?pcre2-8(?:\.|-\d|$)/ } readdir $dh;
  closedir $dh;
  return scalar @l;
}

sub trim {
  my $s = shift;
  $s = '' unless defined $s;
  $s =~ s/^\s+//;
  $s =~ s/\s+$//;
  return $s;
}

# stdout of a command, stderr discarded. undef if it failed.
sub backtick {
  my $cmd = shift;
  my $out = `$cmd 2>${\ File::Spec->devnull}`;
  return $? == 0 ? $out : undef;
}

# -L dirs of the libs, and rpath flags for those not in the default linker
# search path on ELF, so the found library is also the one loaded at runtime.
sub lib_dirs {
  my @L = grep { /^-L./ } split ' ', shift;
  my %sys = map { $_ => 1 } split ' ', $Config{libpth};
  my @rpath;
  if ($Config{gccversion}
      and $^O =~ /^(?:linux|gnu\w*|\w*bsd|dragonfly)$/)
  {
    @rpath = map { "-Wl,-rpath,$_" }
             grep { !$sys{$_} } map { substr($_, 2) } @L;
  }
  return (\@L, \@rpath);
}

sub try_pkg_config {
  my $pc = $ENV{PKG_CONFIG} || 'pkg-config';
  my $version = backtick("$pc --modversion libpcre2-8");
  return unless defined $version;
  my $cflags = backtick("$pc --cflags libpcre2-8");
  my $libs = backtick("$pc --libs libpcre2-8");
  return unless defined $cflags and defined $libs;
  return try_candidate("pkg-config libpcre2-8 ".trim($version), $cflags, $libs);
}

sub try_pcre2_config {
  my $version = backtick("pcre2-config --version");
  return unless defined $version;
  my $cflags = backtick("pcre2-config --cflags");
  my $libs = backtick("pcre2-config --libs8");
  return unless defined $cflags and defined $libs;
  return try_candidate("pcre2-config ".trim($version), $cflags, $libs);
}

sub try_checklib {
  if (eval { require Devel::CheckLib; 1 }) {
    return unless Devel::CheckLib::check_lib(
      lib => 'pcre2-8', header => 'pcre2.h',
      ccflags => '-DPCRE2_CODE_UNIT_WIDTH=8');
  }
  return try_candidate("default compiler paths", '', '-lpcre2-8');
}

sub try_alien {
  return unless eval { require Alien::PCRE2; 1 };
  my $r = try_candidate("Alien::PCRE2 ".Alien::PCRE2->VERSION." ("
                        .Alien::PCRE2->install_type." install)",
                        Alien::PCRE2->cflags, Alien::PCRE2->libs);
  $r->{alien} = 1 if $r;
  return $r;
}

# Probe one cflags/libs combination; returns the result hash if usable,
# otherwise records the failure in @failed.
sub try_candidate {
  my ($label, $cflags, $libs) = @_;
  ($cflags, $libs) = (trim($cflags), trim($libs));
  return if $seen{"$cflags\0$libs"}++;
  print "Checking libpcre2-8 from $label ...\n";
  # same compiler and flags as the Makefile, not $ENV{CC}, $ENV{CFLAGS}, ...
  # (ExtUtils::CBuilder uses them if they exist, even if undef)
  my %env;
  for (qw(CC CFLAGS CXX CXXFLAGS LD LDFLAGS)) {
    $env{$_} = delete $ENV{$_} if exists $ENV{$_};
  }
  my $r = probe($cflags, $libs);
  @ENV{keys %env} = values %env;
  $r->{label} = $label;
  if ($r->{error}) {
    push @failed, $r;
    return;
  }
  return $r;
}

sub log_tail {
  my $log = shift;
  open(my $fh, '<', $log) or return '';
  my @l = <$fh>;
  close $fh;
  splice(@l, 0, @l - 12) if @l > 12;
  return join('', map { "    $_" } @l);
}

# Run $code with STDOUT and STDERR appended to $log.
sub quietly {
  my ($log, $code) = @_;
  open(my $oldout, '>&', \*STDOUT) or die "Cannot dup STDOUT: $!";
  open(my $olderr, '>&', \*STDERR) or die "Cannot dup STDERR: $!";
  open(STDOUT, '>>', $log) or die "Cannot write $log: $!";
  open(STDERR, '>&', \*STDOUT) or die "Cannot dup STDERR: $!";
  my $ok = eval { $code->(); 1 };
  my $err = $@;
  open(STDOUT, '>&', $oldout) or die "Cannot restore STDOUT: $!";
  open(STDERR, '>&', $olderr) or die "Cannot restore STDERR: $!";
  if (!$ok and !-s $log and open(my $fh, '>>', $log)) {
    print $fh $err;
    close $fh;
  }
  return $ok;
}

sub link_error {
  my ($log, $what, $libs) = @_;
  open(my $fh, '<', $log) or return "Cannot link $what with libs '$libs'.";
  my @l = <$fh>;
  close $fh;
  my ($pic) = grep { /recompile with -fPI[CE]|can ?not be used when making a (?:shared|PIE) object/ } @l;
  return "Cannot link $what with libs '$libs':\n".log_tail($log) unless $pic;
  return "libpcre2-8 ($libs) seems to be a static library compiled without -fPIC,\n"
        ."  which cannot be linked into the shared object re::engine::PCRE2 needs:\n    $pic"
        ."  Install the shared library, or rebuild pcre2 with CFLAGS=-fPIC or --enable-shared.";
}

# Best effort: which pcre2.h does the compiler pick up?
sub header_path {
  my ($dir, $cflags) = @_;
  my $c = File::Spec->catfile($dir, 'pcre2hdr.c');
  open(my $fh, '>', $c) or return 'unknown path';
  print $fh "#define PCRE2_CODE_UNIT_WIDTH 8\n#include <pcre2.h>\n";
  close $fh;
  my $out = backtick("$Config{cpprun} $ccflags $cflags \"$c\"");
  return $1 if defined $out
    and $out =~ /^#\s*(?:line\s+)?\d+\s+"([^"]*pcre2\.h)"/m;
  return 'unknown path';
}

# Best effort: which libpcre2-8 does the probe binary load?
sub lib_path {
  my ($exe, $libs) = @_;
  my $out = $^O eq 'darwin' ? backtick("otool -L \"$exe\"")
          : $^O ne 'MSWin32' ? backtick("ldd \"$exe\"") : undef;
  if (defined $out) {
    return $1 if $out =~ m{=>\s*(\S*libpcre2-8\S*)} or $out =~ m{^\s*(\S*libpcre2-8\S*)}m;
  }
  return "libs '$libs'";
}

sub probe {
  my ($cflags, $libs) = @_;
  my %r = (cflags => $cflags, libs => $libs);
  require ExtUtils::CBuilder;
  my ($Lflags, $rpath) = lib_dirs($libs);
  my $cb = ExtUtils::CBuilder->new(quiet => 1, config => {
    ccflags   => $ccflags,
    lddlflags => join(' ', @$Lflags, @$rpath, $lddlflags),
  });
  my $dir = File::Temp::tempdir('pcre2probeXXXXX', TMPDIR => 1, CLEANUP => 1);
  my $log = File::Spec->catfile($dir, 'probe.log');
  my $src = File::Spec->catfile($dir, 'pcre2ver.c');
  my $exe = File::Spec->catfile($dir, "pcre2ver$Config{_exe}");
  open(my $fh, '>', $src) or die "Cannot write $src: $!";
  print $fh <<'EOC';
#define PCRE2_CODE_UNIT_WIDTH 8
#include <stdio.h>
#include <pcre2.h>
int main(void) {
  char version[64] = "";
  uint32_t unicode = 0, jit = 0;
  pcre2_config(PCRE2_CONFIG_VERSION, version);
  pcre2_config(PCRE2_CONFIG_UNICODE, &unicode);
  pcre2_config(PCRE2_CONFIG_JIT, &jit);
  printf("header=%d.%d\nlib=%s\nunicode=%u\njit=%u\n",
         PCRE2_MAJOR, PCRE2_MINOR, version, (unsigned)unicode, (unsigned)jit);
  return 0;
}
EOC
  close $fh;
  my $obj;
  if (!quietly($log, sub { $obj = $cb->compile(source => $src, extra_compiler_flags => $cflags) })) {
    $r{error} = "Cannot compile a program including <pcre2.h> with cflags '$cflags':\n"
      .log_tail($log);
    return \%r;
  }
  if (!quietly($log, sub {
        $cb->link_executable(objects => [$obj], exe_file => $exe,
                             extra_linker_flags => join(' ', @$rpath, $libs)) }))
  {
    $r{error} = link_error($log, 'a program', $libs);
    return \%r;
  }
  my $out = `"$exe" 2>&1`;
  if ($? != 0 or $out !~ /^header=(\d+)\.(\d+)$/m) {
    $r{error} = "Cannot run a program linked with libs '$libs' (status $?).\n"
      ."  Is the library directory in the runtime library path (LD_LIBRARY_PATH)?\n"
      ."    $out";
    return \%r;
  }
  my ($hmaj, $hmin) = ($1, $2);
  my ($lmaj, $lmin) = $out =~ /^lib=(\d+)\.(\d+)/m;
  my $libversion = $out =~ /^lib=(\S+)/m ? $1 : 'unknown';
  $r{libversion} = $libversion;
  $r{jit} = $out =~ /^jit=([1-9])/m ? 1 : 0;
  my $unicode = $out =~ /^unicode=([1-9])/m ? 1 : 0;
  if ($hmaj < $MIN_MAJOR or ($hmaj == $MIN_MAJOR and $hmin < $MIN_MINOR)) {
    $r{error} = "pcre2.h version $hmaj.$hmin (".header_path($dir, $cflags)
      .") is too old, need >= $MIN_MAJOR.$MIN_MINOR.";
    return \%r;
  }
  if (!defined $lmaj) {
    $r{error} = "Unknown libpcre2-8 version '$libversion' (".lib_path($exe, $libs).").";
    return \%r;
  }
  if ($lmaj != $hmaj or $lmin != $hmin) {
    $r{error} = "pcre2.h version $hmaj.$hmin (".header_path($dir, $cflags)
      .")\n  does not match libpcre2-8 version $libversion (".lib_path($exe, $libs)
      .").\n  Headers and library must come from the same pcre2 installation.";
    return \%r;
  }
  if (!$unicode) {
    $r{error} = "libpcre2-8 $libversion (".lib_path($exe, $libs).") was built without"
      ." unicode support.\n  Rebuild pcre2 with --enable-unicode (the default).";
    return \%r;
  }

  # Can it be linked into, and loaded from, a shared object like PCRE2.so?
  # Taking the addresses forces the symbols to be resolved at load time.
  $src = File::Spec->catfile($dir, 'pcre2probe.c');
  my $so = File::Spec->catfile($dir, "pcre2probe.$Config{dlext}");
  open($fh, '>', $src) or die "Cannot write $src: $!";
  print $fh <<'EOC';
#define PCRE2_CODE_UNIT_WIDTH 8
#include <pcre2.h>
typedef void (*pcre2probe_fn)(void);
static pcre2probe_fn pcre2probe_syms[] = {
  (pcre2probe_fn)pcre2_compile, (pcre2probe_fn)pcre2_code_copy,
  (pcre2probe_fn)pcre2_match, (pcre2probe_fn)pcre2_jit_compile,
  (pcre2probe_fn)pcre2_get_ovector_count, (pcre2probe_fn)pcre2_code_free
};
pcre2probe_fn pcre2probe_sym(int i) { return pcre2probe_syms[i]; }
void boot_pcre2probe(void) { }
EOC
  close $fh;
  if (!quietly($log, sub {
        $obj = $cb->compile(source => $src, extra_compiler_flags => $cflags);
        $cb->link(objects => [$obj], module_name => 'pcre2probe',
                  lib_file => $so, extra_linker_flags => $libs) }))
  {
    $r{error} = link_error($log, 'a shared object', $libs);
    return \%r;
  }
  if ($Config{usedl}) {
    require DynaLoader;
    my $h = DynaLoader::dl_load_file($so, 0);
    if (!$h) {
      $r{error} = "Cannot load a shared object linked with libs '$libs':\n    "
        .DynaLoader::dl_error();
      return \%r;
    }
    DynaLoader::dl_unload_file($h) if defined &DynaLoader::dl_unload_file;
  }
  return \%r;
}

package MY;

sub top_targets {
  local $_ = shift->SUPER::top_targets(@_);
  s/\$\(FIRST_MAKEFILE\) blibdirs/\$(FIRST_MAKEFILE\) blibdirs README.md/;
  $_
}

sub depend {
  "
README : \$(VERSION_FROM)
	pod2text \$(VERSION_FROM) > README

README.md : \$(VERSION_FROM)
	pod2markdown \$(VERSION_FROM) > \$@

xtest :: test
	RELEASE_TESTING=1 \$(MAKE) test TEST_FILES=t/z_*.t

release : xtest dist
	if test \"\$(shell git rev-parse --abbrev-ref HEAD)\" != \"master\" || \\
           test \"\$(shell git diff --raw)\" != \"\" || \\
           test \"\$(shell git diff --cached --raw)\" != \"\" ; then \\
          echo 'You are not on a clean master branch, aborting.'; \\
          exit 1; \\
	fi
	-git tag -f \$(VERSION)
	cpan-upload \$(DISTVNAME).tar\$(SUFFIX)
	git push
	git push --tags

test_cover :: pure_all
	\$(RM_RF) cover_db
	\$(PERLRUNINST) -S cover -test
test_coveralls :: pure_all
	\$(PERLRUNINST) -S cover -test -report coveralls

gcov : \$(BASEEXT).c.gcov \$(BASEEXT).gcov cover_db/\$(BASEEXT)-xs.html

\$(BASEEXT).c.gcov \$(BASEEXT).xs.gcov : \$(BASEEXT).xs
	\$(MAKE) CCFLAGS=\"\$(CCFLAGS) -fprofile-arcs -ftest-coverage\" LDDLFLAGS=\"\$(LDDLFLAGS) -fprofile-arcs -ftest-coverage\"
	gcov \$(BASEEXT).c \$(BASEEXT).xs

cover_db/\$(BASEEXT)-xs.html : \$(BASEEXT).xs.gcov
	PERL5OPT=-MDevel::Cover make test
	-$^X -S gcov2perl \$(BASEEXT).c.gcov \$(BASEEXT).xs.gcov
	$^X -S cover

gprof :
	\$(MAKE) CCFLAGS=\"\$(CCFLAGS) -pg\" LDDLFLAGS=\"\$(LDDLFLAGS) -pg\"
"
}
