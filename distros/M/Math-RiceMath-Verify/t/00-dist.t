package main;

use 5.020;
use strict;
use warnings;

use Carp               qw(croak);
use English            qw(-no_match_vars $CHILD_ERROR);
use ExtUtils::Manifest qw(maniread);
use File::Find         qw(find);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
require Test2::V0;
Test2::V0->import;

my $dist = File::Spec->catdir( $Bin, q{..} );

sub read_lines {
    my ($path) = @_;
    open my $input, q{<}, $path or croak "Cannot open $path: $!";
    my @lines = <$input>;
    close $input or croak "Cannot close $path: $!";
    return @lines;
}

# Given the source dist, when its manifest is read, then both file sets agree.
my @manifest = grep { !/\A(?:MY)?META[.](?:json|yml)\z/msx }
    keys %{ maniread( File::Spec->catfile( $dist, q{MANIFEST} ) ) };
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $relative = join q{/},
                File::Spec->splitdir( File::Spec->abs2rel( $File::Find::name, $dist ) );
            return if $relative =~ m{\Ablib/}msx;
            return if $relative =~ /\A(?:Makefile|pm_to_blib)\z/msx;
            return if $relative =~ /\A(?:MY)?META[.](?:json|yml)\z/msx;
            push @files, $relative;
        },
    },
    $dist,
);
is( [ sort @files ], [ sort @manifest ], q{MANIFEST lists every distribution file} );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

# Given the module, when loaded, then its version equals the Cargo package version.
require Math::RiceMath::Verify;
pass(q{Module loads});
my $cargo = File::Spec->catfile( $dist, q{..}, q{Cargo.toml} );
if ( -f $cargo ) {
    my @cargo = read_lines($cargo);
    my ($version) = map { /^version\s*=\s*"([^"]+)"/msx ? $1 : () } @cargo;
    ok( defined $version, q{Cargo package version is present} );
    my $perl_version = $Math::RiceMath::Verify::VERSION;
    $perl_version =~ s/\Av//msx;
    is( $perl_version, $version, q{Perl and Cargo versions agree} );
}
if ( !-e File::Spec->catfile( $dist, q{..}, q{.git} ) ) {
    done_testing();
    exit 0;
}

# Given the CPAN workflow, when its release rules are inspected, then only version tags can upload.
my @workflow
    = read_lines( File::Spec->catfile( $dist, q{..}, q{.github}, q{workflows}, q{cpan.yml} ) );
my $workflow_text = join q{}, @workflow;
ok( -f File::Spec->catfile( $dist, q{..}, q{.github}, q{workflows}, q{cpan.yml} ),
    q{CPAN workflow exists} );
like(
    $workflow_text,
    qr/tags:[ ]\['v\*',[ ]'perl-v\*'\]/msx,
    q{workflow watches both release tag patterns}
);
like( $workflow_text, qr/^[ ]{2}workflow_dispatch:/msx, q{workflow supports manual test runs} );
my ($publish_job) = $workflow_text =~ /^[ ]{2}publish:\n(.*)\z/msx;
ok( defined $publish_job, q{workflow has a publish job} );
like( $publish_job, qr/^[ ]{4}environment:[ ]cpan$/msx, q{publish uses the cpan environment} );
like( $publish_job, qr/fastapi[.]metacpan[.]org/msx,    q{publish checks MetaCPAN for duplicates} );
like(
    $publish_job,
    qr/^[ ]{4}if:[ ]github[.]event_name[ ]==[ ]'push'/msx,
    q{publish job requires a tag push}
);
like( $publish_job, qr/startsWith\(github[.]ref,[ ]'refs\/tags\/v'/msx, q{publish accepts v tags} );
like(
    $publish_job,
    qr/startsWith\(github[.]ref,[ ]'refs\/tags\/perl-v'/msx,
    q{publish accepts perl-v tags}
);
like(
    $publish_job,
    qr/^[ ]{8}run:[ ]cpan-upload[ ]-u[ ]/msx,
    q{CPAN uploader runs inside the tag-only publish job}
);

my $gate = join q{}, read_lines( File::Spec->catfile( $dist, q{..}, q{tools}, q{gate.sh} ) );

sub gate_step {
    my ($name) = @_;
    my $start  = qr/^step[ ]"Perl:[ ]\Q$name\E"\n/msx;
    my $end    = qr/^step[ ]|^printf[ ]'\\nGATE[ ]GREEN/msx;
    my ($body) = $gate =~ /$start (.*?) (?=$end)/msx;
    croak "Missing Perl gate step: $name" if !defined $body;
    return $body;
}

sub run_shell {
    my ($script) = @_;
    open my $output, q{-|}, q{bash}, q{-c}, "exec 2>&1\nset -euo pipefail\n$script"
        or croak "Cannot start shell: $!";
    my @lines = <$output>;
    my $text  = join q{}, @lines;
    close $output;
    return [ $CHILD_ERROR >> 8, $text ];
}

# Given Error.pm, when POD is clean, then its name causes no failure.
my $syntax    = gate_step(q{perl -c and podchecker (perl/)});
my $pod_setup = "PERL_FILES=perl/Error.pm\nperl() { :; }\n";
is( run_shell( $pod_setup . "podchecker() { echo 'perl/Error.pm pod syntax OK.'; }\n" . $syntax ),
    [ 0, q{} ],
    q{POD success is judged by diagnostics rather than the filename},
);
for my $kind (qw(ERROR WARNING)) {
    my $result
        = run_shell( $pod_setup . "podchecker() { echo '*** $kind: invalid POD'; }\n" . $syntax );
    is( $result->[0], 1, "POD $kind fails even with zero exit status" );
}
is( run_shell( $pod_setup . "podchecker() { return 2; }\n" . $syntax )->[0],
    1, q{A nonzero POD checker status fails},
);

# Given absent required tools or modules, when the gate runs, then it fails.
my $critic          = gate_step(q{perlcritic severity 3 with perl/.perlcriticrc});
my $tidy            = gate_step(q{perltidy -st shows no change});
my $tests           = gate_step(q{tests under prove});
my ($prerequisites) = $gate =~ /(^fail\(\).*?)(?=^step[ ]"gate[ ]prerequisite)/msx;
croak q{Missing gate prerequisites} if !defined $prerequisites;
my $available = "rustup() { printf '%s\\n' thumbv7em-none-eabihf wasm32-unknown-unknown; }\n"
    . "perl() { :; }\npython3() { :; }\ncargo() { :; }\n";
for my $case ( [ perlcritic => $critic ], [ perltidy => $tidy ] ) {
    my $missing_tool = "command() { [[ \"\$2\" != '$case->[0]' ]]; }\n";
    is( run_shell( $available . $missing_tool . $prerequisites . $case->[1] ),
        [ 1, "gate: ERROR: required tool $case->[0] is not installed\n" ],
        "Missing $case->[0] fails before its step",
    );
}
for my $module (qw(FFI::Platypus Test2::V0)) {
    my $script = $available . "command() { :; }\n" . "perl() { [[ \"\$1\" != '-M$module' ]]; }\n";
    is( run_shell( $script . $prerequisites . $tests . "printf '\\nGATE GREEN\\n'\n" ),
        [ 1, "gate: ERROR: required Perl module $module is missing\n" ],
        "Missing $module fails before Perl tests",
    );
}

# Given a lint exception, when the lint step runs, then its syntax is checked.
my ( $exception, $exception_path ) = tempfile( UNLINK => 1 );
print {$exception} q{## no} . " critic\n" or croak "Cannot write exception: $!";
close $exception                          or croak "Cannot close exception: $!";
my $exception_setup = "perlcritic() { :; }\nPERL_FILES='$exception_path'\n";
isnt( run_shell( $exception_setup . $critic )->[0], 0, q{An unrestricted lint exception fails} );
open $exception, q{>}, $exception_path or croak "Cannot reopen exception: $!";
print {$exception} q{## no} . " critic (Policy::Name) -- explained\n"
    or croak "Cannot write exception: $!";
close $exception or croak "Cannot close exception: $!";
is( run_shell( $exception_setup . $critic )->[0], 0, q{A named and explained exception passes} );

# Given an explicit installed library, when the standalone gate runs, then it tests the built library.
{
    local $ENV{RICEMATH_VERIFY_LIB} = $exception_path;
    my $standalone = gate_step(q{standalone CPAN tarball smoke test});
    my $setup
        = "mktemp() { printf '.'; }\ncp() { :; }\ncd() { :; }\ntar() { :; }\n"
        . "perl() { if [[ \"\$1\" != Makefile.PL ]]; then command perl \"\$@\"; fi; }\n"
        . "make() { if [[ \"\${*: -1}\" == test ]]; then printf '%s' \"\$RICEMATH_VERIFY_LIB\"; fi; }\n";
    my ($name) = Math::RiceMath::Verify::platform_libraries($^O);
    my $built = File::Spec->rel2abs( File::Spec->catfile( q{target}, q{release}, $name ) );
    is( run_shell( $setup . $standalone ),
        [ 0, $built ],
        q{Standalone tests use this build even with an installed override}
    );
}

done_testing();

1;
