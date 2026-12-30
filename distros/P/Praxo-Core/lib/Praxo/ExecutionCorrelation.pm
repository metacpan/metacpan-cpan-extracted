package Praxo::ExecutionCorrelation;

use strict;
use warnings;
use Hash::Util qw(lock_hash);

our $current;

sub current {
    return $current;
}

sub _run_scope {
    my ($run_id, $session_id, $code) = @_;
    my $parent = $current;
    my $root_run_id = $run_id;
    my $parent_run_id = '';
    if (defined $parent) {
        $parent_run_id = $parent->{run_id} // '';
        $root_run_id = (defined($parent->{root_run_id}) && $parent->{root_run_id} ne '')
            ? $parent->{root_run_id}
            : $parent->{run_id};
    }
    my $correlation = {
        run_id => $run_id,
        root_run_id => $root_run_id,
        parent_run_id => $parent_run_id,
        session_id => $session_id // '',
    };
    lock_hash(%$correlation);
    return _with_value($correlation, $code);
}

sub _with_value {
    my ($correlation, $code) = @_;
    local $current = $correlation;
    return $code->();
}

1;
