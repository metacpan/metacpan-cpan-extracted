#!/usr/bin/perl
# large-subset-runreport.pl (post4-0.04, 2026-11-05): compare what dash, bash --posix and Proc::ShellSpawn did with each
# corpus sample (large-subset-runcompare.pl's OUTDIR/run-*.jsonl).
# Usage: perl large-subset-runreport.pl [-l LIST.tsv] [-q QDIR] OUTDIR
#   prints a table per source; -l writes one line per sample where ShellSpawn differs: id, class, parts, verdict, text excerpt.
#   -q QDIR (large-subset-runcompare.pl -q's output): two tables more, for the samples where a program the subset runs in
#   place of a builtin (echo, printf, test, [, kill, pwd: "coreutils") is involved, and for the others.  Involved: ShellSpawn
#   handed it a call (QDIR's log; not a call that another program makes, such as xargs kill, the same in every shell), or the name stands where a command does in the text (this catches the calls ShellSpawn
#   answers itself in place of the program: K0, rule F, kill $$).
#   -x: also the atomic calls of external programs (not the coreutils ones): every sample that makes some, in the classes
#   of the main table (the calls compared as a sorted list); where dash and bash agree and ShellSpawn differs, call by call.
#   -b BASEDIR (post-0.09, X27): OUTDIR is a run with -env (large-subset-runcompare.pl), BASEDIR one of the same samples
#   without: a table of each sample's class in BASEDIR against its class in OUTDIR, and every sample whose class changed
#   or whose result changed (status, out, err, rec, files, in any of the three shells: "same class, other result").
#   -bl LIST.tsv -tag VARIANT [-noise BASE2DIR] (with -b; post-0.11): append every changed sample to LIST.tsv (made
#   with its header if missing), in the columns of large-subset-env-variants.tsv: VARIANT, id, base class, class, what
#   changed, noisy (1 if the sample's result also changed between BASEDIR and BASE2DIR, a second run of the base), text.
#   -c FILE: every sample's class, one line each (id, class).
#   -known FILE (post-0.12, the user, 2026-11-18): large-subset-match-known.tsv; a sample of class SHELLSPAWN that it names
#   chance for the base run (ENV * or base, RULE starting with "chance") is counted in the class chance instead: dash and
#   bash agreed in this run, but they are known to give other results in other runs (races, inode numbers, timing).
#   -shellspawn-from DIR (post-0.10; -ours-from, its name before post-0.13's rename, still works): take ShellSpawn's results from DIR (large-subset-runcompare.pl -shells shellspawn, best with
#   -workers-from OUTDIR and the same -env), for the samples DIR has; dash's and bash's stay OUTDIR's.  So after a change
#   of ours only ShellSpawn runs again.  Join runs of the same day: ls -l shows the date of what -env mtime does not fix.
#   -shellspawn-vs DIR (post-0.10; -ours-vs before post-0.13): ShellSpawn in OUTDIR (after -shellspawn-from) against ShellSpawn in DIR, sample by sample, compared as above
#   (rec sorted, err a multiset without the prefix): every sample whose ShellSpawn changed, with the parts, and "shells too"
#   where DIR has dash or bash and theirs changed as well (then the change is likely noise: process IDs, times, races).
# Before comparing, each shell's own prefix is taken off its messages ("dash: 1: ", "bash: line 1: ", "bash: ",
# "sh: 1: ", "sh: ", also after an absolute path, and for dash and bash also inside a line; X82: a word glued before the path stays): the wording after it is still
# compared, but as a multiset of characters, because the shells write a message of a pipeline element in several
# pieces, which mix with the other elements' (dash: "dash: 1: dash: 1: cannot open f: No such filecolumn: not found").
# So a different wording is seen; a different order of the same messages is not.  The parts compared: status, out, err, rec (the programs
# called, with their arguments, sorted: pipeline elements run at once), files (what the run's directory holds afterwards).
# Classes:  same      all three agree
#           msg=dash, msg=bash, msg-own: status, out, rec and files agree in all three, only the messages (err)
#                     differ: ShellSpawn are worded as dash's, as bash's, or as neither (dash and bash word many alike
#                     messages differently: "not found" / "command not found")
#           SHELLSPAWN dash and bash agree, ShellSpawn differs, beyond the messages (the work list for accepted samples)
#           chance    (with -known) as SHELLSPAWN, but the sample is named chance: in other runs the shells differ too
#           =dash, =bash, neither: dash and bash differ beyond the messages; ShellSpawn agrees with dash, with bash, or
#                     with neither (messages ignored here)
#           timeout   a shell ran out of time (5 s); not compared
use strict; use warnings; use JSON::PP; use Encode (); use Getopt::Long; binmode STDOUT, ':utf8';
sub ss { my $s = shift; $s->{shellspawn} //= delete $s->{ours} if ref $s eq 'HASH' && exists $s->{ours}; $s }   # records made before post-0.13's rename: ShellSpawn's result under the key ours
my ($LIST, $QD, $X, $BD, $CF, $OF, $OV, $BL, $TAG, $NOISE, $KNOWN, $SAVE, @LOAD); GetOptions('l=s' => \$LIST, 'q=s' => \$QD, 'x' => \$X, 'b=s' => \$BD, 'c=s' => \$CF,
  'shellspawn-from|ours-from=s' => \$OF, 'shellspawn-vs|ours-vs=s' => \$OV, 'bl=s' => \$BL, 'tag=s' => \$TAG, 'noise=s' => \$NOISE, 'known=s' => \$KNOWN,
  'save=s' => \$SAVE, 'load=s' => \@LOAD) && (@LOAD ? !@ARGV && !$BD && !$OV && !$OF : @ARGV == 1) && (!$BL || $BD && $TAG)
  or die "usage: $0 [-l LIST.tsv] [-q QDIR] [-x] [-b BASEDIR [-bl LIST.tsv -tag VARIANT [-noise BASE2DIR]]] [-c CLASSES.tsv] [-shellspawn-from DIR] [-shellspawn-vs DIR] [-known MATCH-KNOWN.tsv] [-save FILE] OUTDIR\n",
    "       $0 [-l LIST.tsv] [-x] [-c CLASSES.tsv] [-q QDIR] -load FILE ...\n";
# -save FILE (post-0.14): the counts and lists this run gives (with -x, its external calls' too), for -load.  -load FILE
# (repeatable): those of several parts of the corpus (doc/large-subset/tools/parts), added up, in place of reading OUTDIR
# and QDIR: the same tables and lists as from their runs joined (-q only says that the parts were made with it).
my %CHANCE;   # -known: sample id => 1 if named chance for the base run
if ($KNOWN) { open my $k, '<:utf8', $KNOWN or die "$KNOWN: $!\n";
  while (<$k>) { next if /^#/; chomp; my ($who, $env, $rule) = split /\t/; next unless defined $rule;
    $CHANCE{$who} = 1 if $who !~ /^(?:dep|does):/ && ($env eq '*' || $env eq 'base') && $rule =~ /^chance\b/ } }
my %SS;   # -shellspawn-from: sample id => ShellSpawn's result from that run
if ($OF) { for my $f (glob "$OF/run-*.jsonl") { open my $in, '<', $f or die;
    while (<$in>) { my $s = eval { ss(decode_json($_)) } or next; $SS{$s->{id}} = $s->{shellspawn} if $s->{shellspawn} } }
  %SS or die "-shellspawn-from $OF: no results of ShellSpawn there\n" }
sub sample { my $s = eval { ss(decode_json($_[0])) } or return; $s->{shellspawn} = $SS{$s->{id}} if $SS{$s->{id}}; $s }   # a line of OUTDIR
my %TOOL = map +($_ => 1), qw(echo printf test [ kill pwd);
my $CMD = qr/(?:^|[;&|({!`]\s*|\$\(\s*|\b(?:then|do|else|elif|command|exec|time|xargs|env)\s+|&&\s*|\|\|\s*)(?:echo|printf|test|\[|kill|pwd)(?=[\s;&|)`]|\z)/m;
my %INV;   # sample id => 1 if a coreutils tool is involved
if ($QD && !@LOAD) { for my $f (glob "$QD/run-*.jsonl") { open my $in, '<', $f or die;
  while (<$in>) { my $s = eval { ss(decode_json($_)) } or next;
    for (split /\n/, $s->{shellspawn}{rec} // '') { my $who = s/^([^\035\037]*)\035// ? $1 : 'perl';   # the caller (-q logs it)
      $INV{$s->{id}} = 1 if $who =~ /^perl/ && $TOOL{(split /[\036\037]/)[0] // ''} } } } }
my @P = qw(status out rec files);   # the messages (err) separately
my %PFX = (dash => qr/(?:\/\S*\/)?dash: \d+: /, bash => qr/(?:\/\S*\/)?bash: (?:line \d+: )?/, shellspawn => qr/(?:^|(?<=\n))sh: /);
sub norm { my ($r, $sh) = @_; my %n = %$r;
  $n{err} =~ s/$PFX{$sh}//g;                   # dash and bash: also inside a line, where pipeline elements' messages mixed
  $n{err} = join '', sort split //, $n{err} =~ s/\n//gr;   # so the messages compare as a multiset of characters
  $n{rec} = join "\n", sort split /\n/, ($n{rec} // '') =~ s/\n\z//r, -1;   # pipeline elements log in any order; empty lines kept (X117)
  \%n }
sub classify { my $s = shift;   # the class of one sample, and the parts that differ
  my ($d, $b, $o) = map norm($s->{$_}, $_), qw(dash bash shellspawn);
  my $diff = sub { my ($x, $y) = @_; grep $x->{$_} ne $y->{$_}, @P };
  my $cls; my @dp;
  if (grep { $_->{status} =~ /^(?:124|137)\z/ } $d, $b, $o) { $cls = 'timeout' }
  elsif (!$diff->($d, $b) && !$diff->($d, $o)) {
    $cls = $d->{err} eq $b->{err} && $d->{err} eq $o->{err} ? 'same' : $o->{err} eq $d->{err} ? 'msg=dash'
         : $o->{err} eq $b->{err} ? 'msg=bash' : 'msg-own' }
  elsif (!$diff->($d, $b)) { @dp = $diff->($d, $o); $cls = $CHANCE{$s->{id}} ? 'chance' : 'SHELLSPAWN' }
  else { $cls = !$diff->($o, $d) ? '=dash' : !$diff->($o, $b) ? '=bash' : 'neither'; @dp = $diff->($d, $b) }
  ($cls, @dp) }
my (%t, %parts, %srcs, @list, $total, %cls, %res);
my (%xn, %xcalls, @xodd);   # -x: the external calls, by sample, in the classes of the main table
for my $f (@LOAD ? () : glob "$ARGV[0]/run-*.jsonl") {
  open my $in, '<', $f or die;
  while (<$in>) {
    my $s = sample($_) or next; $total++;
    my ($cls, @dp) = classify($s); $cls{$s->{id}} = $cls; $res{$s->{id}} = $s if $BD;
    $t{$s->{src}}{$cls}++; $t{ALL}{$cls}++; $srcs{$s->{src}} = 1;
    if ($QD) { my $g = $INV{$s->{id}} || ($s->{text} // '') =~ $CMD ? 'coreutils involved' : 'no coreutils'; $t{"$g:$s->{src}"}{$cls}++; $t{"$g:ALL"}{$cls}++ }
    if ($cls =~ /^(?:SHELLSPAWN|chance|neither|msg-own)\z/) {
      $parts{$cls}{join '+', @dp}++;
      (my $x = $s->{text} // '') =~ s/\s+/ /g;
      push @list, join "\t", $s->{id}, $cls, join('+', @dp), $s->{verdict} // '', substr($x, 0, 120) } } }
if ($X && !@LOAD) {   # the external calls (not the coreutils ones), as the main table: by sample, in the same classes, with their calls
  my %Q = map +($_ => 1), qw(echo printf test [ kill pwd true false);
  for my $f (glob "$ARGV[0]/run-*.jsonl") { open my $in, '<', $f or die;
    while (<$in>) { my $s = sample($_) or next;
      my %L = map { my $sh = $_; ($sh => [sort grep { length && !$Q{(split /[\036\037]/)[0]} } split /\n/, $s->{$sh}{rec} // '']) } qw(dash bash shellspawn);
      next unless grep @{$L{$_}}, qw(dash bash shellspawn);
      my ($d, $b, $o) = map "@{$L{$_}}", qw(dash bash shellspawn);
      my $cls = (grep { $s->{$_}{status} =~ /^(?:124|137)\z/ } qw(dash bash shellspawn)) ? 'timeout'
              : $d eq $b ? ($o eq $d ? 'same' : 'SHELLSPAWN') : $o eq $d ? '=dash' : $o eq $b ? '=bash' : 'neither';
      my $g = $QD ? ($INV{$s->{id}} || ($s->{text} // '') =~ $CMD ? 'coreutils involved' : 'no coreutils') : 'all';
      $xn{$g}{$cls}++; $xn{'all '}{$cls}++ if $QD; $xcalls{$cls} += @{$L{dash}};
      if ($cls eq 'SHELLSPAWN') { my (%c, %oo); $c{$_}++ for @{$L{dash}}; $oo{$_}++ for @{$L{shellspawn}};
        for my $l (sort keys %c) { push @xodd, "missing\t$s->{id}\t" . ($l =~ tr/\037\036/ </r) for 1 .. $c{$l} - ($oo{$l} // 0) }
        for my $l (sort keys %oo) { push @xodd, "extra\t$s->{id}\t" . ($l =~ tr/\037\036/ </r) for 1 .. $oo{$l} - ($c{$l} // 0) } } } } }
for my $f (@LOAD) { open my $in, '<', $f or die "-load $f: $!\n"; local $/; my $r = JSON::PP->new->utf8->decode(<$in>);   # added up
  for my $k (keys %{$r->{t}}) { $t{$k}{$_} += $r->{t}{$k}{$_} for keys %{$r->{t}{$k}} }
  for my $k (keys %{$r->{parts}}) { $parts{$k}{$_} += $r->{parts}{$k}{$_} for keys %{$r->{parts}{$k}} }
  $srcs{$_} = 1 for @{$r->{srcs}}; push @list, @{$r->{list}}; $total += $r->{total}; @cls{keys %{$r->{cls}}} = values %{$r->{cls}};
  for my $g (keys %{$r->{xn} // {}}) { $xn{$g}{$_} += $r->{xn}{$g}{$_} for keys %{$r->{xn}{$g}} }
  $xcalls{$_} += $r->{xcalls}{$_} for keys %{$r->{xcalls} // {}}; push @xodd, @{$r->{xodd} // []} }
if ($SAVE) { open my $o, '>', $SAVE or die "-save $SAVE: $!\n";
  print $o JSON::PP->new->utf8->canonical->encode({ t => \%t, parts => \%parts, srcs => [sort keys %srcs], list => \@list, total => $total // 0,
    cls => \%cls, ($X ? (xn => \%xn, xcalls => \%xcalls, xodd => \@xodd) : ()) }), "\n"; close $o }
die "no results in " . (@LOAD ? "@LOAD" : $ARGV[0]) . "\n" unless $total;
my @C = (qw(same msg=dash msg=bash msg-own SHELLSPAWN), $KNOWN ? 'chance' : (), qw(=dash =bash neither timeout));
for my $g ('', $QD ? ('coreutils involved:', 'no coreutils:') : ()) {
  print "\n", $g =~ s/:$//r, ":\n" if $g;
  printf "%-20s %7s %s\n", 'source', 'n', join ' ', map sprintf('%8s', $_), @C;
  for my $src (sort(keys %srcs), 'ALL') { my $n = 0; $n += $_ for values %{$t{"$g$src"} // {}}; next unless $n;
    printf "%-20s %7d %s\n", $src, $n, join ' ', map sprintf('%8d', $t{"$g$src"}{$_} // 0), @C } }
for my $c ('SHELLSPAWN', $KNOWN ? 'chance' : (), 'neither') { print "\n$c, by the parts that differ", $c ne 'neither' ? " (ShellSpawn against both shells)" : " (dash against bash)", ":\n";
  printf "  %6d  %s\n", $parts{$c}{$_}, $_ for sort { $parts{$c}{$b} <=> $parts{$c}{$a} || $a cmp $b } keys %{$parts{$c} // {}} }
if ($X) {   # the external calls: the table (the counts: above)
  my (%n, %calls, @odd) = ();
  %n = %xn; %calls = %xcalls; @odd = sort @xodd;   # (sorted: the order of reading depends on how the runs were joined)
  my @X = qw(same SHELLSPAWN =dash =bash neither timeout);
  print "\nExternal calls (programs other than echo, printf, test, [, kill, pwd, true, false), by sample, compared as sorted\n",
    "lists of the calls with their arguments:\n"; printf "%-20s %7s %s\n", '', 'samples', join ' ', map sprintf('%8s', $_), @X;
  for my $g (grep $n{$_}, 'coreutils involved', 'no coreutils', 'all', 'all ') { my $t = 0; $t += $_ for values %{$n{$g}};
    printf "%-20s %7d %s\n", $g, $t, join ' ', map sprintf('%8d', $n{$g}{$_} // 0), @X }
  printf "%-20s %7s %s\n", "dash's calls in them", '', join ' ', map sprintf('%8d', $calls{$_} // 0), @X;
  print "Where dash and bash agree and ShellSpawn differs, call by call:\n", map "  $_\n", @odd }
if ($LIST) { open my $o, '>', $LIST or die; print $o "id\tclass\tparts\tverdict\ttext\n", map "$_\n", sort @list }
if ($OV) {   # ShellSpawn here against ours in another run
  my %V; for my $f (glob "$OV/run-*.jsonl") { open my $in, '<', $f or die; while (<$in>) { my $s = eval { ss(decode_json($_)) } or next; $V{$s->{id}} = $s } }
  my ($n, @ch, $shells) = (0);
  for my $f (glob "$ARGV[0]/run-*.jsonl") { open my $in, '<', $f or die;
    while (<$in>) { my $s = sample($_) or next; my $v = $V{$s->{id}} or next; next unless $v->{shellspawn} && $s->{shellspawn}; $n++;
      my ($x, $y) = (norm($s->{shellspawn}, 'shellspawn'), norm($v->{shellspawn}, 'shellspawn'));
      my @d = grep $x->{$_} ne $y->{$_}, @P, 'err'; next unless @d;
      my $sh = grep { my $h = $_; $v->{$h} && $s->{$h} && grep { norm($s->{$h}, $h)->{$_} ne norm($v->{$h}, $h)->{$_} } @P, 'err' } qw(dash bash);
      $shells++ if $sh; (my $t = $s->{text} // '') =~ s/\s+/ /g;
      push @ch, join "\t", $s->{id}, join('+', @d), "$v->{shellspawn}{status}->$s->{shellspawn}{status}", $sh ? 'shells too' : '', substr($t, 0, 110) } }
  printf "\nShellSpawn against ShellSpawn in %s: %d samples in both, ShellSpawn changed in %d (dash or bash changed too in %d)\n", $OV, $n, scalar @ch, $shells // 0;
  print "  (id, parts, ShellSpawn's status there->here, shells too, text)\n", map "  $_\n", sort @ch }
if ($CF) { open my $o, '>', $CF or die; print $o "id\tclass\n", map "$_\t$cls{$_}\n", sort keys %cls }
if ($BD) {   # base run against this (-env) run, sample by sample
  my (%tr, @chg, $nb, @bl, %n2); my @C2 = (@C, 'not in base');
  if ($NOISE) { for my $f (glob "$NOISE/run-*.jsonl") { open my $in, '<', $f or die;   # -noise: the second base run
      while (<$in>) { my $b = eval { ss(decode_json($_)) } or next; $n2{$b->{id}} = { map +($_ => norm($b->{$_}, $_)), qw(dash bash shellspawn) } } } }
  for my $f (glob "$BD/run-*.jsonl") { open my $in, '<', $f or die;
    while (<$in>) { my $b = eval { ss(decode_json($_)) } or next; my $v = $res{$b->{id}} or next; $nb++;
      my ($bc) = classify($b); my $vc = $cls{$b->{id}};
      my %nb = map +($_ => norm($b->{$_}, $_)), qw(dash bash shellspawn); my %nv = map +($_ => norm($v->{$_}, $_)), qw(dash bash shellspawn);
      my @what = grep { my $p = $_; grep { $nb{$_}{$p} ne $nv{$_}{$p} } qw(dash bash shellspawn) } @P, 'err';   # as compared: rec sorted, err a multiset
      $tr{$bc}{$vc}++; delete $res{$b->{id}};
      (my $x = $v->{text} // '') =~ s/\s+/ /g;
      push @chg, join "\t", $b->{id}, $bc, $vc, join('+', @what), substr($x, 0, 120) if $bc ne $vc || @what;
      if ($BL && ($bc ne $vc || @what)) { my $n = $n2{$b->{id}};
        my $noisy = $n && grep({ my $p = $_; grep { $nb{$_}{$p} ne $n->{$_}{$p} } qw(dash bash shellspawn) } @P, 'err') ? 1 : 0;
        push @bl, join "\t", $TAG, $b->{id}, $bc, $vc, join('+', @what), $noisy, substr(Encode::encode_utf8($x), 0, 100) } } }   # 100 bytes
  if ($BL) { my $new = !-e $BL; open my $o, '>>', $BL or die "$BL: $!"; print $o <<'H' if $new; print $o map "$_\n", sort @bl }
# large-subset-env-variants.tsv (post-0.09, 2026-11-08; known issue X27): every sample whose result changed when the run's
# environment changed (large-subset-runcompare.pl -env VARIANT, on the samples whose code in large-subset-provenance.tsv the
# variant is for), against a base run of the same samples (large-subset-runreport.pl -b).  How it was made and what it says:
# large-subset-environment.md, section 9.  Columns: variant; snippet ID; class in the base run; class in the variant's run;
# what changed, as compared (status, out, rec, files, err), in any of the three shells; noisy: 1 if the sample's result also
# changed between two runs of the base environment (time, chance), so the change need not be the variant's; the text, cut.
# The stand-in variants fail, output and mtime ran with the defaults (STANDIN_STATUS=1, STANDIN_OUTPUT="one  two\n*\n\nlast",
# FIXTURE_MTIME=1577836800) against base runs of their own 1,248 samples; the others against base runs of 7,003.
variant	id	base	variant_class	changed	noisy	text
H

  $tr{'not in base'}{$cls{$_}}++ for keys %res;
  print "\nAgainst the base run $BD ($nb samples in both): rows the base run's class, columns this run's\n";
  printf "%-12s %s\n", '', join ' ', map sprintf('%8s', $_), @C;
  for my $r (grep $tr{$_}, @C2) { printf "%-12s %s\n", $r, join ' ', map sprintf('%8d', $tr{$r}{$_} // 0), @C }
  print "\nChanged (id, base class, class, what changed in any shell, text):\n", map "  $_\n", sort @chg }
