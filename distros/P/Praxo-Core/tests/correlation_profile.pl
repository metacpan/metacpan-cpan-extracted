use strict;
use warnings;
use FindBin;
use File::Spec;
use Cwd qw(abs_path);
use Praxo::ExecutionCorrelation ();
use Praxo::Correlation::Model ();
use Praxo::Errors ();
use Praxo::Json ();
use Test::More ();

my $PERL_ROOT = abs_path(File::Spec->catdir($FindBin::Bin, '..', '..'));
my $SPEC_ROOT = $ENV{PRAXO_SPEC_ROOT};
if (!defined $SPEC_ROOT || $SPEC_ROOT eq '') {
    $SPEC_ROOT = File::Spec->catdir($FindBin::Bin, '..', '..', '..', 'spec');
}
my $SPEC05 = File::Spec->catdir($SPEC_ROOT, 'contract-0.5.0');

sub _read_json {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "read $path: $!\n";
    local $/;
    my $text = <$fh>;
    close $fh;
    return Praxo::Json::parse($text);
}

sub _call_code {
    my ($fun) = @_;
    my $ok = eval { $fun->(); 1 };
    return 'ok' if $ok;
    my $error = $@;
    my $code = Praxo::Errors::error_code($error);
    return $code || "$error";
}

sub _run_case {
    my ($case) = @_;
    my $op = $case->{op};
    my $data = $case->{input};
    my $actual;
    my $ok = eval {
        my $result = _dispatch($op, $data);
        $actual = {
            ok => Praxo::Correlation::Model::bool_value(1),
            result => $result,
        };
        1;
    };
    if (!$ok) {
        my $error = $@;
        $actual = {
            ok => Praxo::Correlation::Model::bool_value(0),
            code => Praxo::Errors::error_code($error),
        };
    }
    my $expected = $case->{expect};
    Test::More::ok(
        Praxo::Json::equals($actual, $expected),
        "$case->{id}",
    );
    unless (Praxo::Json::equals($actual, $expected)) {
        require Data::Dumper;
        Test::More::diag('expected ' . Data::Dumper::Dumper($expected));
        Test::More::diag('actual ' . Data::Dumper::Dumper($actual));
    }
}

sub _dispatch {
    my ($op, $data) = @_;
    my $C = 'Praxo::ExecutionCorrelation';
    return Praxo::ExecutionCorrelation::validate_snapshot($data->{snapshot}, $data->{untrusted} ? 1 : 0)
        if $op eq 'validate';
    return Praxo::ExecutionCorrelation::start_run($data->{parent}, $data->{run_id}, $data->{session_id}, $data->{host})
        if $op eq 'start_run';
    return Praxo::ExecutionCorrelation::start_action($data->{snapshot}, $data->{action_id})
        if $op eq 'start_action';
    return Praxo::ExecutionCorrelation::start_attempt($data->{snapshot}, $data->{attempt_id})
        if $op eq 'start_attempt';
    return Praxo::ExecutionCorrelation::authorize_retry($data) if $op eq 'authorize_retry';
    return Praxo::ExecutionCorrelation::resume_run($data->{previous}, $data->{new_run_id},
        $data->{checkpoint_ref},
        defined($data->{relation}) ? $data->{relation} : 'resume-of',
        $data->{host_scope_ref}) if $op eq 'resume_run';
    return Praxo::ExecutionCorrelation::add_causal_link($data->{snapshot}, $data->{link},
        $data->{untrusted} ? 1 : 0) if $op eq 'add_causal_link';
    return Praxo::ExecutionCorrelation::add_domain_ref($data->{snapshot}, $data->{ref},
        $data->{untrusted} ? 1 : 0) if $op eq 'add_domain_ref';
    return Praxo::ExecutionCorrelation::resolve_context($data->{explicit}, $data->{ambient},
        $data->{untrusted_explicit} ? 1 : 0) if $op eq 'resolve_context';
    return Praxo::ExecutionCorrelation::project($data->{snapshot},
        $data->{include_scope_ref} ? 1 : 0,
        $data->{include_domain_refs} ? 1 : 0) if $op eq 'project';
    return Praxo::ExecutionCorrelation::validate_traceparent($data) if $op eq 'validate_traceparent';
    return Praxo::ExecutionCorrelation::validate_tracestate($data) if $op eq 'validate_tracestate';
    return Praxo::ExecutionCorrelation::encode_observation($data) if $op eq 'encode_observation';
    return Praxo::ExecutionCorrelation::decode_observation($data) if $op eq 'decode_observation';
    return Praxo::ExecutionCorrelation::encode_envelope($data->{snapshot}) if $op eq 'encode_envelope';
    return Praxo::ExecutionCorrelation::decode_envelope($data) if $op eq 'decode_envelope';
    return Praxo::ExecutionCorrelation::encode_worker($data->{snapshot}) if $op eq 'encode_worker';
    return Praxo::ExecutionCorrelation::decode_worker($data->{payload}) if $op eq 'decode_worker';
    return Praxo::ExecutionCorrelation::encode_mcp_meta($data->{snapshot}) if $op eq 'encode_mcp_meta';
    return Praxo::ExecutionCorrelation::decode_mcp_meta($data) if $op eq 'decode_mcp_meta';
    return Praxo::ExecutionCorrelation::adopt_worker_context($data->{payload}, $data->{local_run_id},
        $data->{session_id}, $data->{host_scope_ref})
        if $op eq 'adopt_worker_context';
    return Praxo::ExecutionCorrelation::adopt_mcp_context($data->{meta}, $data->{local_run_id},
        $data->{session_id}, $data->{host_scope_ref})
        if $op eq 'adopt_mcp_context';
    return Praxo::ExecutionCorrelation::map_ref($data->{product}, $data->{kind}, $data->{record},
        $data->{trusted} ? 1 : 0) if $op eq 'map_ref';
    return Praxo::ExecutionCorrelation::map_nomivela_evidence($data->{record})
        if $op eq 'map_nomivela_evidence';
    return Praxo::ExecutionCorrelation::map_eidovela_context($data->{record}, $data->{profile})
        if $op eq 'map_eidovela_context';
    return Praxo::ExecutionCorrelation::map_symbivela_record($data->{record})
        if $op eq 'map_symbivela_record';
    return Praxo::ExecutionCorrelation::map_rheovela_record($data->{record})
        if $op eq 'map_rheovela_record';
    return Praxo::ExecutionCorrelation::map_aegivela_record($data->{record})
        if $op eq 'map_aegivela_record';
    return Praxo::ExecutionCorrelation::map_harmovela_envelope($data->{record})
        if $op eq 'map_harmovela_envelope';
    return Praxo::ExecutionCorrelation::map_ontovela_assertion($data->{record})
        if $op eq 'map_ontovela_assertion';
    return Praxo::ExecutionCorrelation::map_ontovela_effect($data->{record})
        if $op eq 'map_ontovela_effect';
    return Praxo::ExecutionCorrelation::map_kelivela_record($data->{record})
        if $op eq 'map_kelivela_record';
    die "unknown vector op: $op\n";
}

sub correlation_profile_tests {
    if (!-d $SPEC05) {
        Test::More::ok(1, 'perl correlation profile skipped: fixtures unavailable');
        return;
    }
    my $total = 0;
    for my $name (qw(correlation.json propagation.json mapping.json)) {
        my $fixture = _read_json(File::Spec->catfile($SPEC05, $name));
        Test::More::is($fixture->{specVersion}, '0.5.0', "$name specVersion");
        my $cases = $fixture->{cases};
        Test::More::ok(ref($cases) eq 'ARRAY' && @$cases, "$name cases");
        _run_case($_) for @$cases;
        $total += scalar @$cases;
    }
    Test::More::is($total, 56, 'perl 56 correlation vectors');
}

1;
