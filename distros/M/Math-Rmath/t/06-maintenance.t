use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Basename qw(dirname);
use Cwd qw(abs_path);
use IPC::Open3;
use Symbol qw(gensym);
use Digest::SHA qw(sha256_hex);

my $source = abs_path('.');
sub read_bytes ($path) {
    open my $f,'<:raw',$path or die "$path: $!";
    local $/; return <$f> // '';
}
sub write_bytes ($path,$text) {
    make_path(dirname($path));
    open my $f,'>:raw',$path or die "$path: $!";
    print {$f} $text or die "$path: $!";
    close $f or die "$path: $!";
}
sub fixture ($monorepo = 0,$force_crlf = 0) {
    my $base = tempdir(CLEANUP=>1);
    my $root = $monorepo ? "$base/perl/Math-Rmath" : $base;
    my @paths = qw(Makefile.PL Changes MANIFEST README.md CONTRIBUTION.md
        lib/Math/Rmath.pm vendor/R/VERSION docs/API.md docs/DESIGN.md
        docs/RELEASING.md docs/VERIFICATION.md
        maint/ReleaseTools.pm maint/update-docs.pl maint/prepare-release.pl
        .github/workflows/perl-rmath.yml);
    find(sub {
        push @paths,$File::Find::name if -f $_;
    },'maint/templates');
    for my $path (@paths) {
        make_path(dirname("$root/$path"));
        copy("$source/$path","$root/$path") or die "copy $path: $!";
    }
    # Keep fixture versions fixed even after the real distribution is bumped.
    my $module = read_bytes("$root/lib/Math/Rmath.pm");
    $module =~ s/^our \$VERSION = '[^']+';\r?$/our \$VERSION = '0.80';/m or die 'fixture version';
    write_bytes("$root/lib/Math/Rmath.pm",$module);
    write_bytes("$root/Changes","Unreleased\n    Fixture feature with real notes.\n\n".
        "0.80  2026-12-05\n    Baseline evidence.\n\n0.01\n    Initial baseline.\n");
    write_bytes("$root/docs/RELEASE-0.80.md","Historical fixture evidence: do not rewrite.\n");
    if ($force_crlf) {
        for my $path (@paths,'Changes','docs/RELEASE-0.80.md') {
            my $text=read_bytes("$root/$path");
            $text =~ s/\r?\n/\r\n/g;
            write_bytes("$root/$path",$text);
        }
    }
    my ($status,$output) = invoke($root,'update-docs.pl');
    die "fixture generation: $output" if $status;
    if ($monorepo) {
        write_bytes("$base/pnpm-workspace.yaml","packages: []\n");
        write_bytes("$base/.github/workflows/perl-rmath.yml","stale workflow\n");
    }
    return abs_path($root);
}
sub invoke ($root,$script,@args) {
    my $err = gensym;
    my $pid = open3(my $in,my $out,$err,$^X,"$root/maint/$script",@args);
    close $in;
    my $stdout = do { local $/; <$out> // '' };
    my $stderr = do { local $/; <$err> // '' };
    waitpid($pid,0);
    return ($?,$stdout.$stderr);
}
sub snapshot ($root) {
    my %files;
    find(sub {
        return unless -f $_;
        $files{$File::Find::name} = sha256_hex(read_bytes($File::Find::name));
    },$root);
    return \%files;
}
sub rejected ($root,$label,@args) {
    my $before = snapshot($root);
    my ($status,$output) = invoke($root,'prepare-release.pl',@args);
    ok($status,$label) or diag($output);
    is_deeply(snapshot($root),$before,"$label leaves files unchanged");
}

my ($status,$output) = invoke($source,'update-docs.pl','--check');
is($status,0,'actual generated docs and workflow mirrors are fresh') or diag($output);
my $root = fixture();
($status,$output) = invoke($root,'update-docs.pl','--check');
is($status,0,'standalone checkout needs no workspace parents') or diag($output);
my $baseline = snapshot($root);
($status,$output) = invoke($root,'update-docs.pl');
is($status,0,'generation succeeds');
is_deeply(snapshot($root),$baseline,'generation is idempotent');
write_bytes("$root/README.md",read_bytes("$root/README.md")."\nstale\n");
my $stale = snapshot($root);
($status,$output) = invoke($root,'update-docs.pl','--check');
ok($status,'stale README fails --check');
like($output,qr/README\.md/,'check names stale output');
is_deeply(snapshot($root),$stale,'check mode never writes');
($status,$output) = invoke($root,'update-docs.pl');
is($status,0,'README can be regenerated from its template');
is_deeply(snapshot($root),$baseline,'generation restores canonical README');
unlink "$root/README.md" or die $!;
($status,$output) = invoke($root,'update-docs.pl');
is($status,0,'README can be generated when absent') or diag($output);
is_deeply(snapshot($root),$baseline,'missing README restored exactly');

my $before = snapshot($root);
($status,$output) = invoke($root,'prepare-release.pl',
    '--version','0.81','--date','2026-12-05','--dry-run');
is($status,0,'valid release dry run');
like($output,qr/0\.80 -> 0\.81/,'dry run displays source and target');
is_deeply(snapshot($root),$before,'dry run creates no files or directories with files');
for my $target ('0.80','0.8','0.79','0.81_01','v0.81.0','garbage','../1.00') {
    rejected($root,"reject target $target",'--version',$target);
}
for my $date ('2026-02-30','2026-02-29','2026-13-01','not-a-date') {
    rejected($root,"reject date $date",'--version','0.81','--date',$date);
}
my $old_changes = read_bytes("$root/Changes");
write_bytes("$root/Changes",$old_changes =~ s/\AUnreleased.*?(?=^0\.80)/Unreleased\n\n/msr);
rejected($root,'reject empty notes','--version','0.81');
write_bytes("$root/Changes",$old_changes);
write_bytes("$root/docs/RELEASE-0.81.md","existing evidence\n");
rejected($root,'reject existing target checklist','--version','0.81');
unlink "$root/docs/RELEASE-0.81.md" or die $!;
my $api = read_bytes("$root/docs/API.md");
write_bytes("$root/docs/API.md",$api =~ s/BEGIN RMATH:release/BROKEN RMATH:release/r);
rejected($root,'reject missing managed marker before writing','--version','0.81');
write_bytes("$root/docs/API.md",$api);
my $template = read_bytes("$root/maint/templates/README.md.in");
write_bytes("$root/maint/templates/README.md.in",$template."\n{{UNKNOWN_TOKEN}}\n");
rejected($root,'reject unknown template token before writing','--version','0.81');
write_bytes("$root/maint/templates/README.md.in",$template);
write_bytes("$root/Changes",$old_changes."\n2.00  2026-12-01\n    Later historical version.\n");
rejected($root,'target must exceed every recorded version','--version','0.81');
write_bytes("$root/Changes",$old_changes);

my $old_checklist = read_bytes("$root/docs/RELEASE-0.80.md");
my $old_verification = read_bytes("$root/docs/VERIFICATION.md");
my $old_vendor = read_bytes("$root/vendor/R/VERSION");
($status,$output) = invoke($root,'prepare-release.pl','--version','0.81','--date','2026-12-05');
is($status,0,'prepare next decimal release') or diag($output);
like(read_bytes("$root/lib/Math/Rmath.pm"),qr/our \$VERSION = '0\.81';/,'authoritative version changed');
like(read_bytes("$root/Changes"),qr/\AUnreleased\n\n0\.81  2026-12-05\n/,'notes promoted with chosen date');
my ($history) = $old_changes =~ /(^0\.80.*)\z/ms;
ok(index(read_bytes("$root/Changes"),$history) >= 0,'old changelog history unchanged');
is(read_bytes("$root/docs/RELEASE-0.80.md"),$old_checklist,'old checklist evidence untouched');
my $verification = read_bytes("$root/docs/VERIFICATION.md");
for ($verification,$old_verification) {
    s/<!-- BEGIN RMATH:release -->.*?<!-- END RMATH:release -->//s;
}
is($verification,$old_verification,'historical verification prose untouched');
is(read_bytes("$root/vendor/R/VERSION"),$old_vendor,'no upstream version bump');
like(read_bytes("$root/docs/RELEASE-0.81.md"),qr/not tested, tagged or uploaded/,'new checklist invents no success');
my $manifest = read_bytes("$root/MANIFEST");
is(scalar(() = $manifest =~ /^docs\/RELEASE-0\.81\.md\r?$/mg),1,'new checklist added once to MANIFEST');
like(read_bytes("$root/docs/RELEASING.md"),qr/Math-Rmath-0\.81\.tar\.gz/,'live archive commands updated');
($status,$output) = invoke($root,'update-docs.pl','--check');
is($status,0,'prepared release has fresh generated outputs') or diag($output);
rejected($root,'repeat preparation fails without changes','--version','0.81');
my $next_changes = read_bytes("$root/Changes");
write_bytes("$root/Changes",$next_changes =~ s/\AUnreleased\n/Unreleased\n    Major API migration described here.\n/r);
($status,$output) = invoke($root,'prepare-release.pl','--version','1.00','--date','2028-02-29');
is($status,0,'major release and valid leap day supported') or diag($output);
like(read_bytes("$root/lib/Math/Rmath.pm"),qr/our \$VERSION = '1\.00';/,'major release retains two decimals');
like(read_bytes("$root/README.md"),qr/--version 1\.01/,'next incremental example follows major version');

my $crlf = fixture();
for my $path (qw(README.md Makefile.PL lib/Math/Rmath.pm docs/API.md
                 docs/DESIGN.md CONTRIBUTION.md docs/RELEASING.md docs/VERIFICATION.md)) {
    my $text = read_bytes("$crlf/$path");
    $text =~ s/\r?\n/\r\n/g;
    write_bytes("$crlf/$path",$text);
}
my $crlf_before = snapshot($crlf);
($status,$output) = invoke($crlf,'update-docs.pl','--check');
is($status,0,'Windows-style CRLF checkout passes freshness check') or diag($output);
is_deeply(snapshot($crlf),$crlf_before,'check preserves CRLF bytes');

my $mono = fixture(1);
($status,$output) = invoke($mono,'update-docs.pl');
is($status,0,'monorepo root workflow mirror generated') or diag($output);
is(read_bytes("$mono/../../.github/workflows/perl-rmath.yml"),
    read_bytes("$mono/.github/workflows/perl-rmath.yml"),'root and bundled workflows identical');
($status,$output) = invoke($mono,'update-docs.pl','--check');
is($status,0,'monorepo freshness passes') or diag($output);
my $workflow = read_bytes("$mono/.github/workflows/perl-rmath.yml");
like($workflow,qr/^on:\r?\n  push:\r?\n  pull_request:\r?\n  workflow_dispatch:\r?$/m,
    'workflow triggers on every push and pull request without path or ref filters');
like($workflow,qr/ubuntu-latest, macos-latest, windows-latest/,'three operating systems');
like($workflow,qr/perl: \['5\.36', '5'\]/,'two Perl versions form six jobs');
like($workflow,qr/-f 'lib\/Math\/Rmath\.pm' \? '\.' : 'perl\/Math-Rmath'/,'workflow detects both repository layouts');
like($workflow,qr/system\(\$\^X,'maint\/fp-format\.pl'\) == 0/,
    'native matrix jobs require the actual floating-point format report');
($status,$output) = invoke($source,'fp-format.pl');
is($status,0,'native floating-point diagnostics compile and run') or diag($output);
like($output,qr/not the reduction-only narrow probe/,'native report is labelled separately from emulation');
like($output,qr/FLT_RADIX=\d+ FLT_EVAL_METHOD=-?\d+/,'native evaluation format is reported');
like($output,qr/double: sizeof=\d+ DBL_MANT_DIG=\d+ DBL_MIN_EXP=-?\d+ DBL_MAX_EXP=\d+/,
    'double storage, precision and exponent range are reported');
like($output,qr/long double: sizeof=\d+ LDBL_MANT_DIG=\d+ LDBL_MIN_EXP=-?\d+ LDBL_MAX_EXP=\d+/,
    'long-double storage, precision and exponent range are reported');
my ($double_digits) = $output =~ /\bDBL_MANT_DIG=(\d+)/;
my ($long_double_digits) = $output =~ /\bLDBL_MANT_DIG=(\d+)/;
my $equal = defined($double_digits) && defined($long_double_digits) &&
    $double_digits == $long_double_digits ? 'yes' : 'no';
like($output,qr/LDBL_MANT_DIG == DBL_MANT_DIG: $equal\b/,
    'equal-width label agrees with the compiled mantissa diagnostics');

# Reproduce a complete Windows-style checkout even on Unix CI. Templates,
# historical documents and the bundled workflow must all participate.
my $windows=fixture(1,1);
my $windows_readme=read_bytes("$windows/README.md");
($status,$output)=invoke($windows,'update-docs.pl');
is($status,0,'full CRLF checkout regenerates monorepo mirror') or diag($output);
is(read_bytes("$windows/../../.github/workflows/perl-rmath.yml"),
    read_bytes("$windows/.github/workflows/perl-rmath.yml"),
    'CRLF root and bundled workflow bytes agree');
write_bytes("$windows/README.md",$windows_readme."\nstale\n");
($status,$output)=invoke($windows,'update-docs.pl');
is($status,0,'stale CRLF README can be regenerated') or diag($output);
is(read_bytes("$windows/README.md"),$windows_readme,'CRLF README restored byte-for-byte');
unlink "$windows/README.md" or die $!;
($status,$output)=invoke($windows,'update-docs.pl');
is($status,0,'missing CRLF README can be regenerated') or diag($output);
is(read_bytes("$windows/README.md"),$windows_readme,'missing README follows template line endings');
my $windows_history=read_bytes("$windows/docs/VERIFICATION.md");
($status,$output)=invoke($windows,'prepare-release.pl','--version','0.81','--date','2026-12-05');
is($status,0,'release preparation supports full CRLF checkout') or diag($output);
my $windows_verification=read_bytes("$windows/docs/VERIFICATION.md");
for ($windows_verification,$windows_history) {
    s/<!-- BEGIN RMATH:release -->.*?<!-- END RMATH:release -->//s;
}
is($windows_verification,$windows_history,'CRLF historical evidence stays byte-for-byte unchanged');
done_testing;
