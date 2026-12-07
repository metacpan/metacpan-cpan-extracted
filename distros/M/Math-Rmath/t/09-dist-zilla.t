use v5.36;
use Test::More;
use JSON::PP qw(decode_json);
use File::Temp qw(tempdir);
use Archive::Tar;
use version ();
use IPC::Open3;
use Symbol qw(gensym);
use File::Basename qw(dirname);
use Math::Rmath ();
require './maint/archive-check.pl';

sub contents ($path) {
    open my $fh,'<',$path or die "$path: $!";
    local $/;
    return <$fh>;
}
my (%config,$section);
for my $line (split /\n/,contents('dist.ini')) {
    next if $line =~ /^\s*(?:;|#|$)/;
    if ($line =~ /^\[([^\]]+)\]$/) { $section=$1; $config{$section}//={}; next }
    $line =~ /^([^=]+?)\s*=\s*(.*?)\s*$/ or die "Bad dist.ini line: $line";
    push @{$config{$section // ''}{$1}},$2;
}
my $source=contents('Makefile.PL');
for my $spec ([author=>'AUTHOR'],[license=>'LICENSE']) {
    my ($key,$field)=@$spec;
    $source =~ /\b\Q$field\E\s*=>\s*'([^']+)'/ or die "Missing $field";
    my $expected=$1;
    $expected='GPL_2' if $key eq 'license';
    is($config{''}{$key}[0],$expected,"dzil $key matches build");
}
ok(exists $config{VersionFromModule},'module remains sole version provider');
ok(exists $config{'MakeMaker::Custom'},'custom XS Makefile retained');
for my $plugin (qw(@Basic MakeMaker AutoVersion RewriteVersion NextRelease UploadToCPAN Git::Tag Git::Push)) {
    ok(!exists $config{$plugin},"no conflicting/external-action plugin $plugin");
}
ok(!exists $config{''}{version},'no duplicate dist.ini version');

my %expected;
my %phase=(PREREQ_PM=>'runtime',CONFIGURE_REQUIRES=>'configure',
           BUILD_REQUIRES=>'build',TEST_REQUIRES=>'test');
for my $key (keys %phase) {
    $source =~ /\b\Q$key\E\s*=>\s*\{([^}]+)\}/s or die "Missing literal $key";
    my $body=$1;
    while ($body =~ /\G\s*'?([\w:]+)'?\s*=>\s*'?([\d.]+)'?\s*,?/gc) {
        $expected{$phase{$key}}{requires}{$1}=$2;
    }
    $body =~ /\G\s*\z/gc or die "Update prerequisite parser for nonliteral $key";
}
$source =~ /MIN_PERL_VERSION\s*=>\s*'([^']+)'/ or die 'Missing minimum Perl';
$expected{runtime}{requires}{perl}=$1;
my %actual;
for my $key (keys %config) {
    next unless $key =~ /^Prereqs /;
    my $phase=$config{$key}{'-phase'}[0];
    my $relationship=$config{$key}{'-relationship'}[0];
    for my $module (keys %{$config{$key}}) {
        next if $module =~ /^-/;
        $actual{$phase}{$relationship}{$module}=$config{$key}{$module}[0];
    }
}
my $reference={name=>'Math-Rmath',version=>$Math::Rmath::VERSION,author=>['Dr Suman Khanal'],
    license=>['gpl_2'],prereqs=>\%expected,no_index=>{directory=>[qw(t inc examples maint docs vendor)]}};
my $candidate=decode_json(JSON::PP->new->encode($reference));
$candidate->{prereqs}=\%actual;
$candidate->{no_index}{directory}=$config{MetaNoIndex}{directory};
ok(validate_rmath_metadata($candidate,$reference),'dzil prerequisite phases/versions match literal Makefile source');
for my $module (qw(Dist::Zilla Dist::Zilla::Plugin::MakeMaker::Custom Dist::Zilla::Plugin::VersionFromModule)) {
    ok(exists $actual{develop}{requires}{$module},"$module is maintainer-only");
}
if (-f 'META.json') {
    my $packaged=decode_json(contents('META.json'));
    $reference->{version}=decode_json(contents('MYMETA.json'))->{version};
    ok(validate_rmath_metadata($packaged,$reference),'actual archive META matches independent Makefile requirements');
}
my $bad=decode_json(JSON::PP->new->encode($candidate));
delete $bad->{prereqs}{runtime}{requires}{Exporter};
ok(!eval {validate_rmath_metadata($bad,$reference);1},'missing runtime prerequisite rejected');
$bad=decode_json(JSON::PP->new->encode($candidate));
$bad->{prereqs}{configure}{requires}{'Dist::Zilla'}=6;
ok(!eval {validate_rmath_metadata($bad,$reference);1},'maintainer tool leaking into configure rejected');
$candidate->{prereqs}{runtime}{requires}{perl}='5.036000';
ok(validate_rmath_metadata($candidate,$reference),'equivalent Perl version spelling accepted');

my @rules=@{$config{GatherDir}{exclude_match}};
sub gathered ($name) { !grep {$name =~ /$_/} @rules }
for my $name (qw(dist.ini Makefile.PL Rmath.xs README.md MANIFEST.SKIP
    .github/workflows/perl-rmath.yml vendor/R/src/nmath/dnorm.c
    vendor/R/src/nmath/Makefile.in include/Native.h maint/configure.pl
    t/09-dist-zilla.t docs/DIST_ZILLA.md)) {
    ok(gathered($name),"gather includes $name");
}
for my $name (qw(MANIFEST META.json MYMETA.json Makefile Makefile.old Rmath.c
    Rmath.o Rmath.obj .git/config .env .pause .netrc .build/x build/config.h
    blib/arch/Rmath.so Math-Rmath-0.80.tar.gz Math-Rmath-0.80/lib/Math/Rmath.pm
    t/native.dll vendor/build/dnorm.o maint/session.log maint/.env
    generated-artifacts/token unrelated-secret.txt)) {
    ok(!gathered($name),"gather excludes $name");
}
# Never execute a payload to discover a wrong distribution identity.
my $tmp=tempdir(CLEANUP=>1);
my $tar=Archive::Tar->new;
my $root="Math-Rmath-$Math::Rmath::VERSION";
my $marker="$tmp/executed";
(my $quoted=$marker) =~ s/([\\'])/\\$1/g;
$tar->add_data("$root/maint/ci.pl","open my \$fh,'>','$quoted' or die \$!; print {\$fh} 'executed'; die 'payload must not execute';");
$tar->add_data("$root/META.json",JSON::PP->new->encode({
    %$reference,name=>'Wrong-Distribution','meta-spec'=>{version=>2,url=>'https://metacpan.org/pod/CPAN::Meta::Spec'},
    abstract=>'fixture',release_status=>'stable',dynamic_config=>1,generated_by=>'test',
}));
my $archive="$tmp/bad.tar.gz";
$tar->write($archive,1) or die 'write fixture';
my $status=system($^X,'maint/ci.pl','--archive',$archive);
ok($status != 0 && $status != -1 && ($status & 127)==0,'wrong metadata archive rejected without a signal');
ok(!-e $marker,'wrong identity is rejected before executing archive code');

# A valid-identity archive whose child fails must report the original error
# and leave cwd before File::Temp removes its extraction directory.
my $failing=Archive::Tar->new;
$failing->add_data("$root/maint/ci.pl",
    "use Cwd qw(getcwd); print 'Fixture archive cwd: ',getcwd(),\"\\n\"; die \"intentional archive child failure\\n\";");
$failing->add_data("$root/META.json",JSON::PP->new->encode({
    %$reference,'meta-spec'=>{version=>2,url=>'https://metacpan.org/pod/CPAN::Meta::Spec'},
    abstract=>'fixture',release_status=>'stable',dynamic_config=>1,generated_by=>'test',
}));
my $failed_archive="$tmp/failing-child.tar.gz";
$failing->write($failed_archive,1) or die 'write failing-child fixture';
my $stderr=gensym;
my $pid=open3(undef,my $stdout,$stderr,$^X,'maint/ci.pl','--archive',$failed_archive);
# These fixture diagnostics are deliberately small; neither pipe can fill.
my $diagnostics=(do {local $/; <$stdout>} // '').(do {local $/; <$stderr>} // '');
waitpid($pid,0);
my $failed_status=$?;
ok($failed_status != 0 && $failed_status != -1 && ($failed_status & 127)==0,
    'archive child failure remains a normal nonzero exit');
like($diagnostics,qr/intentional archive child failure/,'original archive child error retained');
unlike($diagnostics,qr/cannot remove path when cwd/i,'cleanup does not run inside extraction directory');
my ($archive_cwd)=$diagnostics =~ /^Fixture archive cwd: ([^\r\n]+)/m;
ok(defined($archive_cwd),'fixture actually reached the extracted child') or diag($diagnostics);
ok(defined($archive_cwd) && !-d dirname($archive_cwd),
    'failed archive verification removes its extraction directory');
done_testing;
