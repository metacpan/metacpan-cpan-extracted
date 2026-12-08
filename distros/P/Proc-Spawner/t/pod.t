# The modules' documentation.  Every module has a page; each page is well-formed POD and sends no reader to the comments
# of the source; the pages name what the code has (the functions, the options of start, run and parse, the built-in
# commands, the environment variables), so that the POD stays the reference; and the examples of four SYNOPSIS sections
# are run.  prove -b t/pod.t
use strict; use warnings; no warnings 'once';
use FindBin; use lib map "$FindBin::Bin/../$_", 'lib', 'blib/arch';
use Test::More;
use File::Find (); use File::Spec (); use File::Temp qw(tempdir);
use Pod::Checker ();

my $lib = "$FindBin::Bin/../lib";
my (%pod, %code, %file);   # per package: its POD, the rest of its file, the file
File::Find::find({ no_chdir => 1, wanted => sub {
  return unless /\.(?:pm|pod)\z/;
  (my $pkg = substr $_, length($lib) + 1) =~ s{\.(?:pm|pod)\z}{}; $pkg =~ s{[/\\]}{::}g;
  open my $h, '<:raw', $_ or die "$_: $!"; my ($in, $p, $c) = (0, '', '');
  while (my $l = <$h>) { if ($l =~ /^=(\w+)/) { $in = $1 ne 'cut'; $p .= $l; next } $in ? ($p .= $l) : ($c .= $l) }
  @pod{$pkg} = $p; $code{$pkg} = $c; $file{$pkg} = $_ } }, $lib);
my @pm = sort grep $file{$_} =~ /\.pm\z/, keys %file;
cmp_ok scalar(@pm), '>=', 12, 'the modules are found';

# 1. a page per module, well-formed, with its first sections, and not pointing into the source for the reference
for my $pkg (sort keys %file) {
  open my $null, '>', File::Spec->devnull or die;
  my $c = Pod::Checker->new(-quiet => 1, -warnings => 0); $c->parse_from_file($file{$pkg}, $null);
  is $c->num_errors, 0, "$pkg: well-formed POD";
  like $pod{$pkg}, qr/^=head1 NAME\n\n\Q$pkg\E - \S/m, "$pkg: NAME";
  next unless $file{$pkg} =~ /\.pm\z/;
  like $pod{$pkg}, qr/^=head1 $_\n/m, "$pkg: $_" for qw(SYNOPSIS DESCRIPTION);
  unlike $pod{$pkg}, qr/described in the comments?|comments? (?:above|at the top)|see the comments?/i,
    "$pkg: the page does not send its reader to the source's comments" }

# 2. the functions of each page exist, and the interface is on the page (a new public function: add it here and there)
my %public = (
  'Proc::Spawner' => [qw(start spawn actions reaped __rlimits loop wait_until poll defer on_read on_write)],
  'Proc::Spawner::Graph' => [qw(new new_pipe file_end parent_end hold release start perl_read perl_write perl_read_now
                                perl_write_now perl_file_pos parse run to_dot)],
  'Proc::Spawner::Loop' => [qw(new read write child after defer wait_until poll pending queued pipe cancel)],
  'Proc::Spawner::Loop::POSIX' => [qw(new begin end read write child cancel wait pipe)],
  'Proc::ShellSpawn' => [qw(run wait_all sh_main)],
  'Proc::ShellSpawn::Programs' => [qw(echo printf test pwd true false help version)],
  'Proc::ShellSubset' => ['parse'], 'Proc::ShellSubset::Small' => ['parse'], 'Proc::ShellSubset::Large' => ['parse'],
);
for my $pkg (sort keys %public) {
  (my $f = "$pkg.pm") =~ s{::}{/}g;
  SKIP: {
    skip "$pkg: POSIX only", 2 if $pkg eq 'Proc::Spawner::Loop::POSIX' && $^O eq 'MSWin32';
    require $f;
    my @no = grep !$pkg->can($_) && !($_ eq '__rlimits' && $^O eq 'MSWin32'), @{$public{$pkg}};
    is "@no", '', "$pkg: the documented functions exist";
    my @undoc = grep { my $n = quotemeta; $pod{$pkg} !~ /^=head2 [^\n]*\b$n\b|^=item [^\n]*C<+ ?(?:\$\w+->)?$n\b/m } @{$public{$pkg}};
    is "@undoc", '', "$pkg: each has its entry (=head2 or =item) on the page" } }

# 3. options: every one that the code reads is named on the page, as C<< NAME => ... >> or C<NAME>
sub body { my ($pkg, $sub) = @_; $code{$pkg} =~ /^sub \Q$sub\E \{(.*?)^(?=sub |# -{20}|\S+;\n\n|package )/ms ? $1 : '' }
sub named { my ($pkg, @n) = @_; grep { my $n = quotemeta; $pod{$pkg} !~ /C<+ ?$n(?: =>|>)/ } @n }
{ my $b = body('Proc::Spawner', 'start'); my %o = map +($_ => 1), $b =~ /\$o\{(\w+)\}/g;
  $o{$_} = 1 for map split(' '), $b =~ /qw\(([^)]*)\)/g;
  cmp_ok scalar(keys %o), '>=', 20, "start's options are found in its code (" . scalar(keys %o) . ')';
  is join(' ', named('Proc::Spawner', sort keys %o)), '', "Proc::Spawner: every option of start is on the page" }
{ my %o = map +($_ => 1), body('Proc::ShellSpawn', 'run') =~ /\$o\{(\w+)\}/g;
  cmp_ok scalar(keys %o), '>=', 6, "run's options are found in its code (" . scalar(keys %o) . ')';
  is join(' ', named('Proc::ShellSpawn', sort keys %o)), '', "Proc::ShellSpawn: every option of run is on the page" }
{ my %base = map +($_ => 1), $code{'Proc::ShellSubset'} =~ /\$O\{(\w+)\}/g;
  cmp_ok scalar(keys %base), '>=', 14, "the base parser's options are found in its code (" . scalar(keys %base) . ')';
  is join(' ', named('Proc::ShellSubset', sort keys %base)), '', "Proc::ShellSubset: every option of parse is on the page";
  my %large = map +($_ => 1), $code{'Proc::ShellSubset::Large'} =~ /\$[oO]\{(\w+)\}/g;
  my @own = grep !$base{$_}, sort keys %large;
  is join(' ', named('Proc::ShellSubset::Large', @own)), '', "Proc::ShellSubset::Large: every option of its own (@own) is on the page" }

# 4. environment variables: each that some module reads is on the page of Proc::ShellSpawn, and on its own module's
{ my %seen;
  for my $pkg (@pm) { for my $v ($code{$pkg} =~ /\$ENV\{(PROC_\w+)\}/g) { next if $seen{"$pkg $v"}++;
    like $pod{'Proc::ShellSpawn'}, qr/C<\Q$v\E>/, "$v (read by $pkg): on the page of Proc::ShellSpawn";
    like $pod{$pkg}, qr/C<\Q$v\E/, "$v: on the page of $pkg" unless $pkg eq 'Proc::ShellSpawn' } }
  cmp_ok scalar(keys %seen), '>=', 8, 'the environment variables are found in the code' }

# 5. the built-in commands: every name in the executor's tables is on the page of Proc::ShellSpawn
{ require Proc::ShellSubset::Large; require Proc::ShellSpawn; Proc::ShellSpawn::a4();
  my %n = map +($_ => 1), 'cd', @Proc::ShellSpawn::INPROC, (grep $_ ne 'func', keys %Proc::ShellSpawn::KIND),
                          map keys %$_, @Proc::ShellSpawn::CMDS;
  cmp_ok scalar(keys %n), '>=', 60, 'the built-in commands are found in the tables (' . scalar(keys %n) . ')';
  my @no = grep $pod{'Proc::ShellSpawn'} !~ /C<\Q$_\E>/, sort keys %n;
  is "@no", '', 'Proc::ShellSpawn: every built-in command is on the page' }

# 6. the examples: the SYNOPSIS of these pages runs as written, and gives what its comments say
SKIP: {
  my @need = ('/bin/ls', '/bin/echo', '/usr/bin/echo', '/usr/bin/tr', '/usr/bin/wc', '/bin/sh', '/tmp');
  skip 'the examples need a POSIX system with ls, echo, tr, wc and sh', 8
    if $^O eq 'MSWin32' || grep(!-e, @need) || $Proc::Spawner::PRIMITIVE ne 'posix_spawn';
  my $tmp = tempdir(CLEANUP => 1);
  my %want = ('Proc::Spawner' => qr/\Als ended with exit status 0\n\z/, 'Proc::Spawner::Graph' => qr/\AHELLO\nHELLO\na ended with 0\nb ended with 0\n\z/,
              'Proc::ShellSpawn' => qr/\A2\nx\nexit status 0\n\z/, 'Proc::ShellSpawn::Programs' => qr/\A\z/);
  for my $pkg (sort keys %want) {
    my ($syn) = $pod{$pkg} =~ /^=head1 SYNOPSIS\n(.*?)^=head1 /ms; my $src = join '', map s/^  //r, grep /^(?:  |\n)/, split /^/, $syn;
    my $out = "$tmp/out.txt"; open my $save, '>&', \*STDOUT or die; open STDOUT, '>', $out or die;
    my $ok = eval "package Proc::Spawner::T::Synopsis$$; no warnings; my \$unique_$$ = 1; $src; 1"; my $err = $@;
    { local $| = 1; print '' } open STDOUT, '>&', $save or die;
    ok $ok, "$pkg: its SYNOPSIS runs" or diag $err;
    open my $h, '<', $out or die; my $got = do { local $/; <$h> } // '';
    like $got, $want{$pkg}, "$pkg: its SYNOPSIS prints what it says" } }

done_testing;
