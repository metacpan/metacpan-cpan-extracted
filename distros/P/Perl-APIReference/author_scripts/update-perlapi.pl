#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use ExtUtils::Manifest qw(mkmanifest);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use Getopt::Long qw(GetOptions);

my $root = abs_path(File::Spec->catdir(dirname(__FILE__), '..'));
chdir $root or die "Cannot chdir to $root: $!";
unshift @INC, File::Spec->catdir($root, 'lib');

require Perl::APIReference;
require Perl::APIReference::Generator;

my $perl_git = -d File::Spec->catdir($root, '..', 'perl5', '.git')
  ? abs_path(File::Spec->catdir($root, '..', 'perl5'))
  : undef;
my $discover     = 0;
my $rebuild_only = 0;
my $keep_temp    = 0;
my $dry_run      = 0;
my $jobs         = _default_jobs();
my @versions_opt;

GetOptions(
  'perl-git=s'   => \$perl_git,
  'discover'     => \$discover,
  'versions=s'   => \@versions_opt,
  'rebuild-only' => \$rebuild_only,
  'jobs=i'       => \$jobs,
  'keep-temp'    => \$keep_temp,
  'dry-run'      => \$dry_run,
  'help|h'       => sub { _usage(); exit 0 },
) or die "Invalid options\n";

my @requested = map { split /,/ } @versions_opt;
push @requested, @ARGV;

if (!$rebuild_only) {
  my @targets = @requested;
  if ($discover) {
    push @targets, _discover_missing($perl_git);
  }
  my %seen;
  @targets = sort { _cmp_ver($a, $b) } grep { !$seen{$_}++ } @targets;

  if ($dry_run) {
    print "Missing/target Perl releases (" . scalar(@targets) . "):\n";
    print "  $_\n" for @targets;
    exit 0;
  }

  foreach my $ver (@targets) {
    my $xz_path = File::Spec->catfile('data', "perlapi.$ver.pod.xz");
    if (-e $xz_path && !@requested) {
      print "Skipping $ver ($xz_path already exists)\n";
      next;
    }
    print "=== Extracting perlapi.pod for Perl $ver ===\n";
    _extract_perlapi($ver, $xz_path, $perl_git, $jobs, $keep_temp);
  }
}

exit 0 if $dry_run;

_rebuild_distribution();

print "=== Running test suite ===\n";
system('prove', '-l', 't/') == 0 or die "Test suite failed!\n";
print "Done.\n";

sub _usage {
  print <<'EOF';
Usage: perl -Ilib author_scripts/update-perlapi.pl [OPTIONS] [VERSIONS...]

Options:
  --perl-git PATH   Path to local perl5 git checkout (default: ../perl5 if present)
  --discover        Find all stable Perl 5 releases missing from data/
  --versions LIST   Comma-separated Perl versions (e.g. 5.42.0,5.44.0)
  --rebuild-only    Regenerate Data.pm, shims, APIReference.pm, and MANIFEST only
  --jobs N          Parallel make jobs (default: nproc)
  --keep-temp       Keep temporary build directories on disk
  --dry-run         List target versions without building or modifying files
EOF
}

sub _default_jobs {
  my $n = `nproc 2>/dev/null`;
  chomp $n;
  return ($n && $n =~ /^\d+$/ && $n > 0) ? $n : 4;
}

sub _cmp_ver {
  my ($a, $b) = @_;
  my @a = split /\./, $a;
  my @b = split /\./, $b;
  return ($a[0] <=> $b[0]) || ($a[1] <=> $b[1]) || ($a[2] <=> $b[2]);
}

sub _discover_missing {
  my ($git_dir) = @_;
  my %available;

  if (defined $git_dir && -d $git_dir) {
    open my $fh, '-|', 'git', '-C', $git_dir, 'tag', '-l', 'v5.*'
      or die "git tag failed: $!";
    while (my $tag = <$fh>) {
      chomp $tag;
      if ($tag =~ /^v(5\.(\d+)\.(\d+))$/) {
        my ($ver, $maj, $min) = ($1, $2, $3);
        next unless $maj >= 6 && $maj % 2 == 0;
        $available{$ver} = 1;
      }
    }
    close $fh;
  }
  else {
    open my $fh, '-|', 'curl', '-fsSL', 'https://www.cpan.org/src/5.0/'
      or die "Failed to fetch CPAN src index: $!";
    local $/;
    my $html = <$fh>;
    close $fh;
    while ($html =~ /perl-(5\.(\d+)\.(\d+))\.tar\.(?:xz|gz)/g) {
      my ($ver, $maj, $min) = ($1, $2, $3);
      next unless $maj >= 6 && $maj % 2 == 0;
      $available{$ver} = 1;
    }
  }

  my @missing;
  foreach my $ver (sort { _cmp_ver($a, $b) } keys %available) {
    my $xz_path = File::Spec->catfile('data', "perlapi.$ver.pod.xz");
    push @missing, $ver unless -e $xz_path;
  }
  return @missing;
}

sub _extract_perlapi {
  my ($ver, $xz_path, $git_dir, $j, $keep) = @_;
  my $work = tempdir(CLEANUP => !$keep);
  my $src_dir = $work;

  my $tag = "v$ver";
  my $got_git = 0;
  if (defined $git_dir && -d $git_dir) {
    my $check = system('git', '-C', $git_dir, 'rev-parse', '-q', '--verify', "refs/tags/$tag^{commit}");
    if ($check == 0) {
      print "  Exporting $tag from $git_dir...\n";
      my $cmd = "git -C \Q$git_dir\E archive --format=tar \Q$tag\E | tar -xf - -C \Q$work\E";
      system($cmd) == 0 or die "Failed to export $tag from $git_dir";
      $got_git = 1;
    }
  }

  if (!$got_git) {
    my $fetched = 0;
    for my $ext (qw(tar.xz tar.gz)) {
      my $url = "https://www.cpan.org/src/5.0/perl-$ver.$ext";
      my $tb  = File::Spec->catfile($work, "perl-$ver.$ext");
      print "  Trying $url...\n";
      if (system('curl', '-fsSL', '-o', $tb, $url) == 0) {
        my $tflag = $ext eq 'tar.xz' ? '-xJf' : '-xzf';
        system('tar', $tflag, $tb, '-C', $work) == 0 or die "Failed to unpack $tb";
        $src_dir = File::Spec->catdir($work, "perl-$ver");
        $fetched = 1;
        last;
      }
    }
    die "Could not acquire source for Perl $ver\n" unless $fetched;
  }

  my $log = File::Spec->catfile($work, 'build.log');
  my ($maj) = $ver =~ /^5\.(\d+)\./;

  # Fast path for older Perls whose autodoc.pl doesn't read config.h or require a newer Perl
  my $autodoc_path = File::Spec->catfile($src_dir, 'autodoc.pl');
  my $pod_path     = File::Spec->catfile($src_dir, 'pod', 'perlapi.pod');
  my $can_fast_autodoc = 0;
  if (-e $autodoc_path && open my $afh, '<', $autodoc_path) {
    local $/;
    my $ac = <$afh>;
    close $afh;
    if ($ac !~ /config\.h/ && $ac !~ /use\s+v?5\.4[1-9]/) {
      $can_fast_autodoc = 1;
    }
  }

  if ($can_fast_autodoc) {
    print "  Running $^X autodoc.pl directly (no config.h needed)...\n";
    my $fast_cmd = "cd \Q$src_dir\E && \Q$^X\E autodoc.pl >\Q$log\E 2>&1";
    if (system($fast_cmd) == 0 && -s $pod_path) {
      # Success via fast path
    }
    else {
      unlink $pod_path if -e $pod_path;
      $can_fast_autodoc = 0;
    }
  }

  if (!$can_fast_autodoc || !-s $pod_path) {
    my @cfg = ('sh', 'Configure', '-des', '-Dusedl=false',
      '-Accflags=-fpermissive -Wno-implicit-function-declaration -Wno-incompatible-pointer-types');
    push @cfg, '-Dusedevel' if $maj % 2 == 1;

    print "  Configuring and building miniperl + pod/perlapi.pod...\n";
    my $cfg_cmd = "cd \Q$src_dir\E && " . join(' ', map { quotemeta($_) } @cfg) . " >\Q$log\E 2>&1";
    my $ok = (system($cfg_cmd) == 0);
    if ($ok) {
      my $build_cmd = "cd \Q$src_dir\E && (make -j$j pod/perlapi.pod >>\Q$log\E 2>&1 || (make -j$j miniperl >>\Q$log\E 2>&1 && ./miniperl autodoc.pl >>\Q$log\E 2>&1))";
      $ok = (system($build_cmd) == 0);
    }
    if (!$ok || !-s $pod_path) {
      # Last-resort fallback: try running system perl on autodoc.pl
      my $fb_cmd = "cd \Q$src_dir\E && \Q$^X\E autodoc.pl >>\Q$log\E 2>&1";
      system($fb_cmd);
    }
    die "pod/perlapi.pod not generated for $ver (see $log)\n" unless -s $pod_path;
  }

  my $tmp_xz = "$xz_path.tmp.$$";
  system("xz -9e -c \Q$pod_path\E > \Q$tmp_xz\E") == 0
    or die "xz compression failed for $ver\n";
  rename $tmp_xz, $xz_path or die "rename $tmp_xz -> $xz_path failed: $!";
  print "  Wrote $xz_path (" . (-s $xz_path) . " bytes)\n";
  return;
}

sub _rebuild_distribution {
  print "=== Rebuilding Data.pm, version shims, APIReference.pm, and MANIFEST ===\n";

  my @pod_files = sort {
    my ($a_ver) = $a =~ /perlapi\.(\d+\.\d+\.\d+)\.pod\.xz$/;
    my ($b_ver) = $b =~ /perlapi\.(\d+\.\d+\.\d+)\.pod\.xz$/;
    _cmp_ver($a_ver, $b_ver);
  } glob(File::Spec->catfile('data', 'perlapi.*.pod.xz'));

  die "No data/perlapi.*.pod.xz files found!\n" unless @pod_files;

  my (%indices, %by_major, @all_dotted);
  foreach my $f (@pod_files) {
    my ($dotted) = $f =~ /perlapi\.(\d+\.\d+\.\d+)\.pod\.xz$/ or next;
    my ($maj, $min) = $dotted =~ /^5\.(\d+)\.(\d+)$/;
    my $canon = sprintf("5.%03u%03u", $maj, $min);

    my $pod = `xz -dc \Q$f\E`;
    die "Failed to decompress $f\n" unless $? == 0 && length $pod;

    my ($fh, $tmp) = tempfile(UNLINK => 1, SUFFIX => '.pod');
    binmode $fh;
    print {$fh} $pod;
    close $fh;

    my $api = Perl::APIReference::Generator->parse(
      file         => $tmp,
      perl_version => $canon,
    );
    $indices{$canon} = $api->index;
    push @{ $by_major{$maj} }, $min;
    push @all_dotted, $dotted;
  }

  my $data_pm = File::Spec->catfile('lib', 'Perl', 'APIReference', 'Data.pm');
  Perl::APIReference::Generator->write_data_store(\%indices, $data_pm);
  print "  Wrote $data_pm (" . (-s $data_pm) . " bytes)\n";

  my $shim_dir = File::Spec->catdir('lib', 'Perl', 'APIReference');
  my %expected_shims;
  foreach my $canon (sort keys %indices) {
    my $path = Perl::APIReference::Generator->write_version_shim($canon, $shim_dir);
    $expected_shims{$path} = 1;
  }
  foreach my $existing (glob(File::Spec->catfile($shim_dir, 'V5_*.pm'))) {
    next if $expected_shims{$existing};
    print "  Removing obsolete shim $existing\n";
    unlink $existing or die "Cannot unlink $existing: $!";
  }

  my $newest_dotted = $all_dotted[-1];
  my ($nmaj, $nmin) = $newest_dotted =~ /^5\.(\d+)\.(\d+)$/;
  my $newest_canon = sprintf("5.%03u%03u", $nmaj, $nmin);
  my $newest_class = sprintf("Perl::APIReference::V5_%03u_%03u", $nmaj, $nmin);

  my $newest_stable_canon = $newest_canon;
  my $newest_stable_dotted = $newest_dotted;
  for my $d (reverse @all_dotted) {
    my ($mj, $mn) = $d =~ /^5\.(\d+)\.(\d+)$/;
    if ($mj % 2 == 0) {
      $newest_stable_canon  = sprintf("5.%03u%03u", $mj, $mn);
      $newest_stable_dotted = $d;
      last;
    }
  }

  my @perls_lines;
  foreach my $maj (sort { $b <=> $a } keys %by_major) {
    my @mins = sort { $a <=> $b } @{ $by_major{$maj} };
    my $is_range = (@mins > 1 && $mins[-1] - $mins[0] == $#mins);
    my $min_expr = $is_range ? "$mins[0]..$mins[-1]" : join(', ', @mins);
    push @perls_lines, sprintf("    [%-2d, %s],", $maj, $min_expr);
  }
  my $perls_block = join("\n", @perls_lines);

  my $generated = <<"END_GEN";
# BEGIN GENERATED VERSIONS
sub _par_loader_hint {
  require Perl::APIReference::Generator;
  require Perl::APIReference::Data;
  require $newest_class;
}

our %Perls;
SCOPE: {
  # Generate list of supported Perl versions from shorthand.
  my \@perls = (
$perls_block
  );

  foreach my \$p (\@perls) {
    my \$major = \$p->[0];
    foreach my \$minor (\@\$p[1..\$#\$p]) {
      my \$v = sprintf("V5_%03u_%03u", \$major, \$minor);
      my \$num = sprintf("5.%03u", \$major);
      \$num .= sprintf("%03u", \$minor) if \$minor > 0;
      \$Perls{\$num} = \$v;
      if (\$minor == 0) {
        \$Perls{sprintf("5.%03u000", \$major)} = \$v;
        \$Perls{sprintf("5.0%u", \$major / 10)} = \$v if \$major % 10 == 0;
      }
    }
  }
};

our \$NewestAPI       = '$newest_canon';
our \$NewestStableAPI = '$newest_stable_canon';
# END GENERATED VERSIONS
END_GEN
  chomp $generated;

  my $apiref_pm = File::Spec->catfile('lib', 'Perl', 'APIReference.pm');
  open my $in, '<', $apiref_pm or die "Cannot read $apiref_pm: $!";
  local $/;
  my $src = <$in>;
  close $in;

  $src =~ s/# BEGIN GENERATED VERSIONS.*?# END GENERATED VERSIONS/$generated/s
    or die "Could not find GENERATED VERSIONS markers in $apiref_pm\n";
  $src =~ s/(between 5\.6\.0 and )\d+\.\d+\.\d+( are supported)/$1$newest_stable_dotted$2/;

  open my $out, '>', $apiref_pm or die "Cannot write $apiref_pm: $!";
  print {$out} $src;
  close $out or die "Cannot close $apiref_pm: $!";

  local $ExtUtils::Manifest::Quiet = 1;
  mkmanifest();
  print "  Updated $apiref_pm (newest stable: $newest_stable_dotted) and MANIFEST\n";
  return;
}
