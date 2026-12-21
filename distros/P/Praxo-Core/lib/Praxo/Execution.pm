package Praxo::Execution;

use strict;
use warnings;
use Exporter 'import';
use Time::HiRes ();
use Scalar::Util qw(blessed);
use Praxo::Errors ();

our @EXPORT_OK = qw(
    outcome metric_labels metric_label_allowed effect_certainties
    with_deadline_scope current_deadline remaining_time deadline_expired
    deadline_owned check_deadline validate_outcome_record
    outcome_record record_outcome
);

our @STATES = qw(succeeded failed cancelled);
our @EFFECT_CERTAINTIES = qw(committed no-effect unknown);
our @METRIC_LABEL_FIELDS = qw(code category operation);

our $_DEADLINE;
our $_DEADLINE_OWNED = 0;

sub effect_certainties { return @EFFECT_CERTAINTIES }

sub with_deadline_scope {
    my ($timeout, $code) = @_;
    my $deadline = Time::HiRes::time() + ($timeout > 0 ? $timeout : 0);
    local $_DEADLINE = $deadline;
    local $_DEADLINE_OWNED = 1;
    return $code->();
}

sub current_deadline { return $_DEADLINE }
sub remaining_time {
    return undef unless defined $_DEADLINE;
    my $remaining = $_DEADLINE - Time::HiRes::time();
    return $remaining > 0 ? $remaining : 0;
}
sub deadline_expired {
    return defined($_DEADLINE) && Time::HiRes::time() >= $_DEADLINE;
}
sub deadline_owned {
    return defined($_DEADLINE) && $_DEADLINE_OWNED ? 1 : 0;
}
sub check_deadline {
    Praxo::Errors::praxo_error(
        'AGENT_DEADLINE_EXCEEDED', 'agent: execution deadline exceeded',
    ) if deadline_expired();
}

sub outcome {
    my (%args) = @_;
    my $state = $args{state} // '';
    my $certainty = $args{effect_certainty} // 'unknown';
    die "invalid execution state: $state\n"
        unless grep { $_ eq $state } @STATES;
    die "invalid effect certainty: $certainty\n"
        unless grep { $_ eq $certainty } @EFFECT_CERTAINTIES;
    my $verified = $args{effect_verified} ? 1 : 0;
    my $safe = $args{retry_safe} ? 1 : 0;
    return {
        state => $state,
        reason => $args{reason},
        effect_certainty => $certainty,
        retry_authorized => ($verified && $safe && $certainty ne 'unknown')
            ? 1 : 0,
    };
}

sub validate_outcome_record {
    my ($record) = @_;
    die "execution: outcome record required\n" unless ref($record);
    my $run_id = $record->{run_id};
    my $state = $record->{state};
    my $reason = $record->{reason};
    my $certainty = $record->{effect_certainty};
    my $retry = $record->{retry_authorized};
    die "execution: outcome run id required\n"
        unless defined($run_id) && !ref($run_id) && $run_id ne '';
    die "execution: invalid state: " . ($state // '') . "\n"
        unless defined($state) && !ref($state)
            && grep { $_ eq $state } @STATES;
    die "execution: reason code required\n"
        unless defined($reason) && !ref($reason) && $reason ne '';
    die "execution: invalid effect certainty\n"
        unless defined($certainty) && !ref($certainty)
            && grep { $_ eq $certainty } @EFFECT_CERTAINTIES;
    die "execution: retry requires known effect certainty\n"
        if $retry && $certainty eq 'unknown';
    return $record;
}

sub outcome_record {
    my (%args) = @_;
    return Praxo::Execution::OutcomeRecord->new(%args);
}

sub record_outcome {
    my ($ledger, %args) = @_;
    return undef unless defined $ledger;
    my $record = outcome_record(%args);
    if (ref($ledger) eq 'CODE') {
        return $ledger->($record);
    }
    if (blessed($ledger) && $ledger->can('record_outcome')) {
        return $ledger->record_outcome($record);
    }
    if (blessed($ledger) && $ledger->can('recordOutcome')) {
        return $ledger->recordOutcome($record);
    }
    die "execution: outcome ledger requires record_outcome\n";
}

package Praxo::Execution::OutcomeRecord;

use strict;
use warnings;

sub new {
    my ($class, %args) = @_;
    return bless {
        run_id => $args{run_id} // '',
        session_id => $args{session_id} // '',
        state => $args{state} // '',
        reason => $args{reason} // '',
        effect_certainty => $args{effect_certainty} // 'unknown',
        retry_authorized => $args{retry_authorized} ? 1 : 0,
    }, $class;
}

sub run_id { $_[0]->{run_id} }
sub session_id { $_[0]->{session_id} }
sub state { $_[0]->{state} }
sub reason { $_[0]->{reason} }
sub effect_certainty { $_[0]->{effect_certainty} }
sub retry_authorized { $_[0]->{retry_authorized} }

package Praxo::Execution::MemoryOutcomeLedger;

use strict;
use warnings;
use Scalar::Util qw(blessed);

sub new {
    my ($class) = @_;
    return bless { records => {}, order => [] }, $class;
}

sub record_outcome {
    my ($self, $record) = @_;
    Praxo::Execution::validate_outcome_record($record);
    my $key = $record->{run_id};
    push @{ $self->{order} }, $key unless exists $self->{records}{$key};
    $self->{records}{$key} = $record;
    return $record;
}

sub load_outcome {
    my ($self, $run_id) = @_;
    return $self->{records}{$run_id};
}

sub all_records {
    my ($self) = @_;
    return [ map { $self->{records}{$_} } @{ $self->{order} } ];
}

package Praxo::Execution;

sub metric_label_allowed {
    my ($label) = @_;
    return 0 unless defined $label;
    return scalar grep { $_ eq $label } @METRIC_LABEL_FIELDS;
}

sub metric_labels {
    my (%args) = @_;
    my $extra = $args{extra} // {};
    die "metric labels must be a hash\n" unless ref($extra) eq 'HASH';
    for my $key (keys %$extra) {
        die "invalid metric label: $key\n" unless metric_label_allowed($key);
    }
    my %labels = (
        code => $args{code},
        category => $args{category},
        operation => $args{operation},
    );
    $labels{$_} = $extra->{$_} for keys %$extra;
    return \%labels;
}

1;
