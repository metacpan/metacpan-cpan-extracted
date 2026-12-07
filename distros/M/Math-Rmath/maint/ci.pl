#!/usr/bin/env perl
# Author: Dr Suman Khanal
use v5.36;
use Config;
use Text::ParseWords qw(shellwords);
use JSON::PP qw(decode_json);
use Cwd qw(getcwd abs_path);
use File::Temp qw(tempdir tempfile);
use Archive::Tar;
use CPAN::Meta::Validator;
use version ();

# Run from the distribution root. No additional CPAN dependencies are needed.
# The toolchain must match the running Perl, especially on Windows.
my @make = shellwords($Config{make});
die 'Perl has no configured make tool' unless @make;
my $dist = @ARGV == 1 && $ARGV[0] eq '--dist';
my $install = @ARGV == 1 && $ARGV[0] eq '--install-test';
my $existing = @ARGV == 2 && $ARGV[0] eq '--archive' ? abs_path($ARGV[1]) : undef;
die "Archive must be an existing regular file\n"
    if @ARGV == 2 && $ARGV[0] eq '--archive' && (!defined($existing) || !-f $existing);
die "Usage: perl maint/ci.pl [--dist | --archive FILE.tar.gz | --install-test]\n"
    if @ARGV && !$dist && !$install && !defined($existing);

sub run (@command) {
    say '+ ', join(' ', @command);
    my $status = system(@command);
    die "Could not execute $command[0]: $!\n" if $status == -1;
    die "Command failed (status $status): @command\n" if $status != 0;
}

sub read_file ($path) {
    open my $fh, '<', $path or die "$path: $!";
    local $/;
    return <$fh>;
}

sub in_directory ($directory,$code) {
    my $previous=getcwd() // die "Cannot determine current directory: $!";
    chdir $directory or die "chdir $directory: $!";
    my $ok=eval { $code->(); 1 };
    my $error=$@;
    chdir $previous or die "Cannot restore directory $previous: $!\n$error";
    die $error unless $ok;
}

say "OS: $^O; Perl: $]; compiler: $Config{cc}; make: @make";
run($^X,'maint/update-docs.pl','--check');
if ($dist || defined($existing)) {
    if ($dist) {
        die "Configure first with perl Makefile.PL\n" unless -f 'Makefile';
        run(@make, 'dist', 'COMPRESS=gzip --best --force');
    }
    my $source = read_file('lib/Math/Rmath.pm');
    $source =~ /^our \$VERSION = '([^']+)';/m or die 'Cannot find module version';
    my $expected_version = $1;
    my $name = 'Math-Rmath-' . $expected_version;
    my $archive_path = $existing // abs_path("$name.tar.gz");
    my $archive = Archive::Tar->new($archive_path, 1);
    die 'Could not read distribution archive' unless $archive;
    require './maint/archive-check.pl';
    validate_rmath_archive($archive,$name);
    my $release_meta = decode_json($archive->get_content("$name/META.json")
        // die 'Distribution archive has no META.json');
    my $validator = CPAN::Meta::Validator->new($release_meta);
    die "Invalid archive CPAN metadata: ".join('; ',$validator->errors)
        unless $validator->is_valid;
    die 'Archive metadata has the wrong distribution name or version'
        unless $release_meta->{name} eq 'Math-Rmath' &&
               $release_meta->{version} eq $expected_version;
    my $temporary = tempdir('rmath-distcheck-XXXXXX', TMPDIR => 1, CLEANUP => 1);
    in_directory($temporary,sub {
        $archive->extract or die 'Could not extract distribution archive';
        chdir $name or die "chdir $name: $!";
        # Keep the original archive META separate: MakeMaker generates MYMETA
        # dynamically, so inspecting only MYMETA could hide a wrong dzil META.
        my $packaged_meta = read_file('META.json');
        run($^X, 'maint/ci.pl', '--install-test');
        my $configured = decode_json(read_file('MYMETA.json'));
        require './maint/archive-check.pl';
        validate_rmath_metadata(decode_json($packaged_meta),$configured);
    });
    say "Source archive verified: $archive_path";
    exit;
}

my $install_base = $install ? tempdir('rmath-install-XXXXXX', TMPDIR=>1,CLEANUP=>1) : undef;
run($^X, 'Makefile.PL',defined($install_base) ? ("INSTALL_BASE=$install_base") : ());
run(@make);
# Linux x86 compilers support the standalone -mlong-double-64 probe. Require
# that coverage here rather than silently skipping it if detection regresses.
# This changes only test policy, never flags for Perl, XS, or vendored Mathlib.
local $ENV{RMATH_REQUIRE_NARROW_REDUCTIONS} = 1
    if $^O eq 'linux' && $Config{archname} =~ /(?:x86_64|amd64|i[3-6]86)/i;
run(@make, 'test');
run($^X, '-Mblib', 'examples/EXAMPLES.pl');

my $meta = decode_json(read_file('MYMETA.json'));
die 'Incorrect distribution author' unless
    @{$meta->{author}} == 1 && $meta->{author}[0] eq 'Dr Suman Khanal';
my $source = read_file('lib/Math/Rmath.pm');
$source =~ /our \$VERSION = '([^']+)'/ or die 'Cannot find module version';
my $version = $1;
die 'Metadata version differs from module version'
    unless $meta->{version} eq $version;
die 'Changes has no entry for module version'
    unless read_file('Changes') =~ /^\Q$version\E(?:\s|$)/m;
die 'Removed duplicate RNG class is still packaged'
    if -f 'lib/Rmath/RNG.pm' || -f 'blib/lib/Rmath/RNG.pm';
say "Distribution metadata verified: Math::Rmath $version, Dr Suman Khanal";
if ($install) {
    run(@make,'install');
    # Ensure the smoke check resolves the installed module, not this build.
    in_directory($install_base,sub {
        my ($smoke_fh,$smoke_path)=tempfile('installed smoke-XXXXXX',
            DIR=>$install_base,SUFFIX=>'.pl',UNLINK=>1);
        binmode $smoke_fh;
        print {$smoke_fh} <<'PERL' or die "write installed smoke test: $!";
use v5.36;
use Math::Rmath ();
use Cwd qw(abs_path);
use File::Spec;
my $loaded=abs_path($INC{'Math/Rmath.pm'}) // die 'missing installed module';
my $library=abs_path('lib/perl5') // die 'missing installation library';
my $relative=File::Spec->abs2rel($loaded,$library);
die "wrong installation: $loaded" if File::Spec->file_name_is_absolute($relative)
    || $relative =~ m{(?:\A|[\\/])\.\.(?:[\\/]|$)};
die 'wrong value' unless Math::Rmath::pnorm(0)->to_scalar == .5;
my $rng=Math::Rmath::RNG->new(seed=>42);
die 'RNG' unless Math::Rmath::rnorm(3,rng=>$rng)->length == 3;
die 'native header' unless -f Math::Rmath::include_dir().'/Native.h';
print "Installed module and native extension verified\n";
PERL
        close $smoke_fh or die "close installed smoke test: $!";
        run($^X,'-Ilib/perl5',"-Ilib/perl5/$Config{archname}",$smoke_path);
    });
}
