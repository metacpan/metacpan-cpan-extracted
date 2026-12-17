#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use File::Find qw(find);
use FindBin    qw($RealBin);
use File::Temp qw(tempdir);

my $dist = "$RealBin/..";

subtest 'Given the dist, when loaded, then its module loads' => sub {
    ok lives { require Math::RiceMath::Conv; }, 'module loads';
};

subtest 'Given the dist, when inventoried, then MANIFEST is exact' => sub {
    open my $manifest, '<', "$dist/MANIFEST";
    my @listed = <$manifest>;
    close $manifest;
    chomp @listed;
    s{\s.*}{}x for @listed;
    my @actual;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $_;
                my $name = $File::Find::name;
                $name =~ s{\A\Q$dist/\E}{}x;
                push @actual, $name;
            },
        },
        $dist,
    );
    my $built     = qr{\A(?:blib/|Makefile(?:\.old)?\z|pm_to_blib|MANIFEST\.bak\z)}x;
    my $meta      = qr{\A(?:MYMETA\.|META\.(?:yml|json)\z)}x;
    my $generated = qr{$built|$meta}x;
    @listed = grep { !/$generated/x } @listed;
    @actual = grep { !/$generated/x } @actual;
    is [ sort @listed ], [ sort @actual ], 'every file is listed exactly once';
    for my $name (@listed) {
        ok -f "$dist/$name", "$name exists";
    }
};

subtest 'Given Cargo.toml, when compared, then VERSION agrees' => sub {
    return ok 1, 'no Cargo.toml in a standalone tarball'
        if !-f "$dist/../Cargo.toml";
    open my $cargo, '<', "$dist/../Cargo.toml";
    my $version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\Aversion\s*=\s*"([^"]+)"/x ) {
            $version = $1;
            last;
        }
    }
    close $cargo;
    ok defined $version, 'Cargo version found';
    is $Math::RiceMath::Conv::VERSION =~ s/\Av//rx, $version, 'Perl and Cargo versions agree';
};

subtest 'Given the version, when checked, then it is a strict CPAN version' => sub {
    require version;
    ok version::is_strict($Math::RiceMath::Conv::VERSION), 'version::is_strict is true';
    is $Math::RiceMath::Conv::VERSION, 'v0.1.2', 'version is v0.1.2';
};

subtest 'Given the CPAN workflow, when inspected, then release uploads are tag-only' => sub {
    my $workflow = "$dist/../.github/workflows/cpan.yml";
    return ok 1, 'workflow checks run only in the repository'
        if !-f "$dist/../tools/gate.sh";
    ok -f $workflow, 'CPAN workflow exists';
    return if !-f $workflow;
    open my $handle, '<', $workflow;
    my $text = do { local $/ = undef; <$handle> };
    close $handle;

    like $text, qr{tags:\s*\[[^\]]*v\*[^\]]*perl-v\*}xs, 'v* and perl-v* tags trigger the workflow';
    like $text, qr{^\s*workflow_dispatch:\s*$}xm,        'manual runs are available';
    like $text, qr{environment:\s*cpan}x,                'publish uses the cpan environment';
    like $text, qr{fastapi\.metacpan\.org/v1/release/Math-RiceMath-Conv-}x,
        'publish checks MetaCPAN for duplicates';
    like $text,
        qr{if:\s*github\.event_name\s*==\s*'push'.*?cpan-upload}xs,
        'cpan-upload is inside a push-gated publish job';
    my $manual = qr{if:\s*github\.event_name\s*==\s*'workflow_dispatch'}x;
    unlike $text, qr{$manual.*?cpan-upload}xs, 'manual runs do not upload';
};

subtest 'Given missing Test2, when the gate checks prerequisites, then it fails with no SKIPPED' =>
    sub {
    return ok 1, 'no tools/gate.sh in a standalone tarball'
        if !-f "$dist/../tools/gate.sh";
    open my $gate, '<', "$dist/../tools/gate.sh";
    my $script = do { local $/ = undef; <$gate> };
    close $gate;
    my ($check) = $script =~ m{^(perl\s+-MTest2::V0\s+-e1[^\n]*)$}mx;
    ok defined $check, 'Test2 prerequisite check found';
    my ($fail) = $script =~ m{^(fail\(\)[^\n]*)$}mx;
    ok defined $fail, 'fail helper found';
    return if !defined $check || !defined $fail;

    my $bin     = tempdir( CLEANUP => 1 );
    my $wrapper = <<'SH';
#!/usr/bin/env bash
if [[ "$1" == '-MTest2::V0' ]]; then exit 1; fi
exec "$PERL_GATE_REAL_PERL" "$@"
SH
    open my $shim, '>', "$bin/perl";
    print {$shim} $wrapper;
    close $shim;
    chmod 0755, "$bin/perl";
    local $ENV{PATH}                = "$bin:$ENV{PATH}";
    local $ENV{PERL_GATE_REAL_PERL} = $^X;
    my $program = "set -euo pipefail\n$fail\n$check\necho reached-after-check\n";
    open my $output, '-|', 'bash', '-c', "{\n$program\n} 2>&1";
    my $text = do { local $/ = undef; <$output> };

    # The child must fail; bypass autodie to assert its exit status.
    my $closed = CORE::close $output;
    my $status = $?;
    ok !$closed, 'prerequisite check exits non-zero without Test2';
    is $status >> 8, 1, 'prerequisite check exits with status 1';
    like $text, qr/required\sPerl\smodule\sTest2::V0\sis\smissing/x,
        'required diagnostic is printed';
    unlike $text, qr/SKIPPED|reached-after-check/x, 'no SKIPPED output and no further step';
    };

done_testing;
