package Praxo::Execution;

use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = qw(outcome metric_labels metric_label_allowed effect_certainties);

our @STATES = qw(succeeded failed cancelled);
our @EFFECT_CERTAINTIES = qw(committed no-effect unknown);
our @METRIC_LABEL_FIELDS = qw(code category operation);

sub effect_certainties { return @EFFECT_CERTAINTIES }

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
