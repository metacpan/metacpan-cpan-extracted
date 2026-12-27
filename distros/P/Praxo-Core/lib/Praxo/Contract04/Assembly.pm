package Praxo::Contract04::Assembly;

use strict;
use warnings;
use Praxo::Errors ();

my $revision = 0;

sub new {
    my ($class, $runner, $report, $leases, $timeout) = @_;
    return bless { runner => $runner, report => $report, leases => $leases,
        revision => ++$revision, pins => 0, released => 0, timeout => $timeout }, $class;
}

sub report {
    my ($self) = @_;
    return Praxo::Json::parse(Praxo::Json::stringify($self->{report}));
}

sub revision { $_[0]->{revision} }

sub run {
    my ($self, @args) = @_;
    Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'assembly released') if $self->{released};
    $self->{pins}++;
    my ($result, $error);
    eval { $result = $self->{runner}->run(@args); 1 } or $error = $@;
    $self->{pins}--;
    $self->_finish_release if $self->{released};
    die $error if $error;
    return $result;
}

sub release {
    my ($self) = @_;
    $self->{released} = 1;
    $self->_finish_release;
}

sub _finish_release {
    my ($self) = @_;
    return if $self->{pins} || $self->{closed};
    $self->{closed} = 1;
    $self->{cleanup_errors} = _close($self->{leases}, $self->{timeout});
}

sub _close {
    my ($leases, $timeout) = @_;
    my @errors;
    for my $lease (reverse @$leases) {
        next unless $lease->{owned} && !$lease->{closed}++;
        next unless $lease->{close};
        eval {
            local $SIG{ALRM} = sub { die "cleanup deadline\n" };
            alarm($timeout);
            eval { $lease->{close}->($lease->{resource}); 1 } or do {
                my $error = $@;
                alarm(0);
                die $error;
            };
            alarm(0);
            1;
        } or push @errors, 'CONFIG_CLEANUP_FAILED';
    }
    return \@errors;
}

sub cleanup_errors { [@{ $_[0]->{cleanup_errors} // [] }] }

1;
